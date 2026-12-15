# Cadence Music Player

A Flutter music player for Android, styled around the Cadence mobile design. It scans the phone's indexed audio library and keeps playlists, favorites, and listening history on the device.

## Install and try it

1. Open the [latest successful Android build](https://github.com/EdsonKusaya/Music-Player/actions/workflows/android-apk.yml).
2. Download the **music-player-debug-apk** artifact and extract the ZIP.
3. Open `app-debug.apk` on your Android phone. If prompted, allow installs from the app you used to open the file.
4. Launch Cadence and allow audio access. Allow microphone access when you first record vocals.

The APK artifact is available for 14 days after each build. Pushes to `main` create a fresh build automatically.

## Features

- Scans Android's audio library for MP3 and other audio formats that Android indexes.
- Refreshes on launch and when the app returns to the foreground. It also listens for Android media-library changes while open, so newly indexed songs appear automatically. Use the refresh button if a file has not appeared yet.
- Browse **Tracks**, **Playlists**, **Favorites**, and **Activity**. Activity includes recently played, most played, and recently added tracks.
- Create and edit playlists. Select multiple playlists and choose **Play combined** to play their songs in one queue.
- Saves playlists, favorites, play counts, and recent-play history on the phone. Music files are not uploaded.
- Shows embedded album artwork beside tracks and in the Now playing view.
- Search filters songs by title, artist, and album, and filters playlists by name.
- Now playing includes a seek bar with elapsed and remaining time, shuffle, repeat off/all/one, queue selection, and a sleep timer. Playback also appears in Android media notifications and on the lock screen with track details and playback controls.
- Identify nearby music by recording a short microphone sample and matching it through AudD. The shared test token supports up to 10 lookups per day; an optional personal AudD API token can be saved in encrypted storage. Audio samples are sent to AudD only when the user starts identification.
- Sound settings include the Android device equalizer with presets and frequency sliders, loudness enhancement, player volume, playback speed, and skip silence. Local tracks are played from their original files without app-level re-encoding.
- The **Create** area can generate full songs or 30-second previews with Google Gemini Lyria 3.5. Enter your Google AI Studio API key on your phone; it is stored in Android encrypted storage and never committed to this repository. Google currently lists these generations at $0.08 for a full song and $0.04 for a preview; confirm the live price before use in the [Gemini API pricing](https://ai.google.dev/gemini-api/docs/pricing).
- Write and save lyric drafts, pair them with a track from your library, record vocals, adjust backing and vocal levels, and mix them into a high-quality MP3 saved in **My creations**. Headphones help prevent the backing track from bleeding into the microphone.

## Run from source

Install Flutter with Android support and generate the Android project:

```sh
flutter create --platforms=android --project-name music_player .
```

Copy the Kotlin bridge from `tool/android/MainActivity.kt` over the generated `android/app/src/main/kotlin/com/example/music_player/MainActivity.kt`, and add these permissions just above `<application>` in `android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.READ_MEDIA_AUDIO" />
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.INTERNET" />
```

Then run:

```sh
flutter pub get
flutter run
```

The GitHub Actions workflow sets Android min SDK 24 for the audio-recording and mixing libraries, applies the permissions above, configures the Android media playback service, and builds the installable APK for you.
