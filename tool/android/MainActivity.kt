package com.example.music_player

import android.Manifest
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : AudioServiceActivity() {
    private val methodChannelName = "music_player/library"
    private val eventChannelName = "music_player/library_changes"
    private val permissionRequestCode = 4107
    private var permissionResult: MethodChannel.Result? = null
    private var eventSink: EventChannel.EventSink? = null
    private var mediaObserver: ContentObserver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> requestAudioPermission(result)
                    "scan" -> {
                        if (!hasAudioPermission()) {
                            result.error("permission_denied", "Audio access has not been granted.", null)
                        } else {
                            result.success(scanTracks())
                        }
                    }
                    "loadArtwork" -> {
                        val albumId = call.argument<String>("albumId")?.toLongOrNull()
                        result.success(if (albumId == null) null else loadArtwork(albumId))
                    }
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    eventSink = sink
                    startWatchingMedia()
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                    stopWatchingMedia()
                }
            })
    }

    private fun requiredAudioPermission(): String =
        if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO
        else Manifest.permission.READ_EXTERNAL_STORAGE

    private fun hasAudioPermission(): Boolean =
        checkSelfPermission(requiredAudioPermission()) == PackageManager.PERMISSION_GRANTED

    private fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        permissionResult = result
        requestPermissions(arrayOf(requiredAudioPermission()), permissionRequestCode)
    }

    @Deprecated("Deprecated in Android API")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequestCode) {
            permissionResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            permissionResult = null
        }
    }

    private fun startWatchingMedia() {
        stopWatchingMedia()
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                eventSink?.success(true)
            }

            override fun onChange(selfChange: Boolean) {
                eventSink?.success(true)
            }
        }
        mediaObserver = observer
        contentResolver.registerContentObserver(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            true,
            observer
        )
    }

    private fun stopWatchingMedia() {
        mediaObserver?.let(contentResolver::unregisterContentObserver)
        mediaObserver = null
    }

    private fun scanTracks(): List<Map<String, Any?>> {
        val tracks = mutableListOf<Map<String, Any?>>()
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.DATE_ADDED,
            MediaStore.Audio.Media.MIME_TYPE
        )
        val selection = MediaStore.Audio.Media.MIME_TYPE + " LIKE ?"
        val selectionArgs = arrayOf("audio/%")
        val sortOrder = MediaStore.Audio.Media.DATE_ADDED + " DESC"

        val cursor: Cursor? = contentResolver.query(
            collection,
            projection,
            selection,
            selectionArgs,
            sortOrder
        )
        cursor?.use {
            val idColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val nameColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
            val titleColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val albumIdColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
            val durationColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val pathColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            val dateAddedColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
            val mimeColumn = it.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)

            while (it.moveToNext()) {
                val path = it.getString(pathColumn) ?: continue
                val id = it.getLong(idColumn).toString() + ":" + path
                tracks.add(
                    mapOf(
                        "id" to id,
                        "displayName" to (it.getString(nameColumn) ?: "Unknown audio"),
                        "title" to (it.getString(titleColumn) ?: ""),
                        "artist" to (it.getString(artistColumn) ?: "Unknown artist"),
                        "album" to (it.getString(albumColumn) ?: "Unknown album"),
                        "albumId" to it.getLong(albumIdColumn).toString(),
                        "durationMs" to it.getLong(durationColumn),
                        "path" to path,
                        "dateAddedMs" to it.getLong(dateAddedColumn) * 1000L,
                        "mimeType" to (it.getString(mimeColumn) ?: "audio/*")
                    )
                )
            }
        }
        return tracks
    }

    private fun loadArtwork(albumId: Long): ByteArray? {
        val artworkUri = Uri.parse("content://media/external/audio/albumart/" + albumId)
        return contentResolver.openInputStream(artworkUri)?.use { stream ->
            val source = stream.readBytes()
            val options = BitmapFactory.Options().apply { inSampleSize = 4 }
            val bitmap = BitmapFactory.decodeByteArray(source, 0, source.size, options)
                ?: return@use source
            ByteArrayOutputStream().use { output ->
                bitmap.compress(Bitmap.CompressFormat.JPEG, 84, output)
                bitmap.recycle()
                output.toByteArray()
            }
        }
    }

    override fun onDestroy() {
        stopWatchingMedia()
        super.onDestroy()
    }
}
