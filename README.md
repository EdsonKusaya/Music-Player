# Music Player

A Flutter Android music player for audio files stored on your phone. Pick tracks through Android's system file picker, build a queue, and control playback.

## Get an installable APK

Every push to `main` builds a debug APK with GitHub Actions.

1. Open the repository's **Actions** tab and select **Build Android APK**.
2. Open the latest successful run.
3. Download the `music-player-debug-apk` artifact.
4. Extract it, open `app-debug.apk` on your Android phone, and allow installs from that source if Android asks.

You can also run the workflow manually from **Actions → Build Android APK → Run workflow**.

## Run from source

Install Flutter with Android support, then run:

```sh
flutter create --platforms=android --project-name music_player .
flutter pub get
flutter run
```

The app reads audio only after you select it in the Android system picker. It does not upload or scan your music library.
