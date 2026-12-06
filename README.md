# YTMusic – Flutter Music Player

An open-source Android music player built with **Dart and Flutter**, featuring **Audius** background audio streaming, **local device audio playback**, and an **official YouTube foreground embedded player**.

- **Repository:** https://github.com/chrisbin95/ytmusic
- **Android Application ID:** `com.chrisbin95.ytmusic`

---

## Features

Implemented in the current codebase:

- **Multi-Source Search & Discovery:** Scrollable provider tabs on the Search screen for **Audius** (full background audio, trending, Vibes, genres, and personalized *Suggested for you* recommendations), **YouTube** (official YouTube Data API v3 search with embeddable filtering + foreground IFrame playback), and **Local Music** (instant filterable list of scanned on-device audio files).
- **Audio Playback & Queue Management:** Powered by `just_audio` (ExoPlayer) with direct HTTPS range streaming, signed-URL expiry refresh, seekable progress bar, shuffle, repeat (`none`, `all`, `one`), and an **Up Next** queue sheet.
- **Equalizer, Loudness, Pitch & Speed:** 5-band `AndroidEqualizer` presets, optional manual Loudness & Bass Boost (`0.0 dB` device-default off, adjustable up to `+15 dB` via `AndroidLoudnessEnhancer`), pitch/speed sliders, and Sleep Timer.
- **Local Device Music Library:** Automatic and manual isolate-based scanning (`LocalMusicScanner` + `permission_handler`) across phone storage via **Search → Local Music**, **Your Library → Local Music**, and **Settings → Local Music Library** (*Auto-Scan Device Music* toggle & *Scan Phone Storage*), plus an optional manual file picker (`file_picker`), with full background, lock-screen, Bluetooth, and EQ support.
- **Background Play & Recent Apps Survival (Audius):** Foreground `mediaPlayback` service (`audio_service`, `android:stopWithTask="false"`, `onTaskRemoved()`) with Android lock-screen controls, notification controls, and Bluetooth AVRCP metadata/button support.
  > **Note for Xiaomi/Redmi (HyperOS/MIUI):** If the OS kills background playback after swiping away from Recent Apps, set **App Info → Battery saver** to **No restrictions** for YT Music.
- **YouTube Foreground Mode:** Plays YouTube tracks in-app via the official YouTube IFrame embedded player (`webview_flutter`). Per YouTube policy, embedded playback pauses when backgrounded or when the screen locks.
- **Personal Library:** Like/save tracks and organize them into custom local playlists persisted on-device via Hive CE.
- **Dark Material 3 UI:** Persistent Mini Player, Now Playing screen with dynamic album-art palette, song-title marquee, live visualizer, and bundled offline **Poppins** typography with multi-language fallback.

---

## Technology Stack

| Component | Technology |
| :--- | :--- |
| Application | Flutter `3.29.3` / Dart `3.7.2` |
| State management | `flutter_riverpod` (`Notifier` / `NotifierProvider`) |
| Audio playback | `just_audio` (ExoPlayer) + `audio_session` |
| Background & media session | `audio_service` |
| Primary background audio provider | Audius REST API v1 (`AudiusMediaProvider` + `HttpStreamValidator`) |
| Foreground YouTube player | `webview_flutter` + official YouTube IFrame API & Data API v3 (`YouTubeDataProvider`) |
| Local persistence | Hive CE (`hive_ce`, `hive_ce_flutter`) |
| Image caching | `cached_network_image` |
| Typography | Bundled local `Poppins` + system fallback |
| Local device music | `LocalMusicScanner` + `permission_handler` (`READ_MEDIA_AUDIO` / `READ_EXTERNAL_STORAGE`) + optional `file_picker` |
| Android build | Gradle `8.7` / AGP `8.5.2` / Kotlin `1.9.24` / Java `17` |
| CI/CD | GitHub Actions |

---

## Build Environment

| Tool / SDK | Version |
| :--- | :--- |
| Flutter SDK | `3.29.3` (`stable` channel) |
| Dart SDK | `3.7.2` |
| Java / JDK | `17` (`temurin`) |
| Android Gradle Plugin (AGP) | `8.5.2` |
| Gradle Wrapper | `8.7` |
| Kotlin Gradle Plugin | `1.9.24` |
| Android SDK | `compileSdk 35`, `targetSdk 35`, `minSdk 24` |

### Project Structure

```text
ytmusic-app/
├── .github/
│   └── workflows/
│       └── build-apk.yml
├── android/
│   ├── app/
│   │   ├── build.gradle
│   │   ├── proguard-rules.pro
│   │   └── src/main/
│   │       ├── AndroidManifest.xml
│   │       ├── kotlin/com/chrisbin95/ytmusic/MainActivity.kt
│   │       └── res/
│   ├── gradle/wrapper/gradle-wrapper.properties
│   ├── build.gradle
│   ├── gradle.properties
│   └── settings.gradle
├── assets/
│   └── fonts/
├── lib/
│   ├── models/
│   ├── providers/
│   ├── screens/
│   ├── services/
│   │   └── media/
│   ├── theme/
│   ├── widgets/
│   └── main.dart
├── test/
│   ├── audius_media_provider_test.dart
│   ├── hybrid_provider_test.dart
│   ├── media_validation_test.dart
│   ├── models_test.dart
│   └── retry_and_cache_test.dart
├── analysis_options.yaml
├── pubspec.yaml
└── README.md
```

---

## Local Development & Verification

```bash
git clone https://github.com/chrisbin95/ytmusic.git
cd ytmusic
flutter pub get
dart format --set-exit-if-changed .
flutter analyze --no-fatal-infos
flutter test
```

> **Note:** Local `flutter build apk --release` requires `android/key.properties` with valid signing credentials (or `-PallowDebugSigning=true` for local debug-signed verification). Never commit `key.properties` or `.jks` files.

---

## GitHub Actions

The workflow at [.github/workflows/build-apk.yml](.github/workflows/build-apk.yml) runs on pushes/PRs to `main` and `master`, version tag pushes (`v*`), and manual `workflow_dispatch`:

1. Sets up Java `17` and Flutter `3.29.3`.
2. Bootstraps the Android Gradle wrapper (`gradlew` / `gradle-wrapper.jar`) if absent.
3. Runs `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter test`.
4. **On `push` / `workflow_dispatch`:**
   - Verifies that all 4 release signing secrets are present.
   - Decodes the keystore to `$RUNNER_TEMP/release-keystore.jks` and writes `android/key.properties`.
   - Builds the universal release APK (`flutter build apk --release --dart-define=YOUTUBE_API_KEY=...`) and split-per-ABI APKs (`flutter build apk --release --split-per-abi --dart-define=YOUTUBE_API_KEY=...`).
   - Uploads **`ytmusic-app-release-apk`** (`app-release.apk`) and **`ytmusic-app-split-apks`** (`app-*-release.apk`) with **30-day retention**.
   - **On `v*` tag push:** Automatically creates or updates the corresponding GitHub Release with all 4 signed release APKs attached.
5. **On `pull_request`:**
   - Skips signing secrets and artifact uploads, running a debug-signed release verification check (`ORG_GRADLE_PROJECT_allowDebugSigning=true`) so PRs never expose credentials.
6. Removes temporary signing files in an `if: always()` cleanup step.

---

## Release Signing

Release APKs for `com.chrisbin95.ytmusic` are signed persistently in CI so future releases can update existing device installations in-place.

### Required GitHub Repository Secrets

Configure these 5 secrets in **GitHub → Settings → Secrets and variables → Actions**:

| Secret Name | Description |
| :--- | :--- |
| `ANDROID_KEYSTORE_BASE64` | Base64-encoded `.jks` keystore file |
| `ANDROID_KEY_ALIAS` | Alias of the signing key inside the keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Password for the keystore |
| `ANDROID_KEY_PASSWORD` | Password for the signing key |
| `YOUTUBE_API_KEY` | YouTube Data API v3 key for in-app YouTube search (`--dart-define=YOUTUBE_API_KEY=...`) |

### Keystore Generation & Backup

Generate a PKCS12 keystore **outside** the repository directory:

```bash
keytool -genkeypair -v -keystore ytmusic-release.jks -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias ytmusic
```

Base64-encode it (PowerShell) and paste into `ANDROID_KEYSTORE_BASE64`:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("ytmusic-release.jks")) | Set-Clipboard
```

- **Never** commit `.jks`, `.keystore`, `.p12`, or `key.properties` files (all are excluded in `.gitignore`).
- Back up `ytmusic-release.jks`, the key alias, and both passwords in a secure offline/password-manager backup. Losing the keystore breaks in-place updates for existing installations.

---

## Distribution & Installation

- **Distribution channel:** GitHub Releases (with GitHub Actions artifacts for CI builds). **GitHub Packages and Google Play Store are not used.**
- **Installing an APK:**
  1. Download the APK from a GitHub Actions workflow run (under **Artifacts**) or a GitHub Release.
  2. On your Android device, open the `.apk` file and allow **Install unknown apps** for your browser or file manager if prompted.
- **Updating an existing installation:**
  - In-place updates require the **same application ID (`com.chrisbin95.ytmusic`)** and the **same release signing certificate**.
  - Changing the application ID or signing key requires uninstalling the previous version first (which clears local Hive data).

---

## Troubleshooting

- **CI fails at `Verify release signing secrets`:** Ensure all 4 secrets (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`) are set in repository Actions secrets.
- **`App not installed as package conflicts with an existing package`:** Uninstall any prior build signed with a different key (such as an earlier `com.example.ytmusic_app` or debug-signed build) before installing the release-signed APK.
- **Which split APK should I install?**
  - `app-arm64-v8a-release.apk`: Modern 64-bit Android phones/tablets (most devices).
  - `app-armeabi-v7a-release.apk`: Older 32-bit ARM devices.
  - `app-x86_64-release.apk`: x86_64 emulators / Chromebooks.
  - `app-release.apk` (universal): Works on all supported ABIs if unsure.
- **Audius playback or search fails:** Tap the status pill on **Now Playing** to view **Playback Diagnostics**. Temporary session issues (`429`/network) retry automatically; tracks opted out of API access or gated by creators are filtered cleanly.
- **YouTube foreground player shows `Error 101` / `Error 150` / `Error 152`:** YouTube search filters for embeddable videos (`videoEmbeddable=true`), but individual uploads restricted by their owner, region, or copyright policy cannot play in an embedded player. Pick another upload or switch to **Audius**.
- **YouTube search reports missing API key:** Ensure the `YOUTUBE_API_KEY` repository secret is configured (or pass `--dart-define=YOUTUBE_API_KEY=...` locally).

---

## Disclaimer

This is an independent open-source project and is **not affiliated with, endorsed by, or sponsored by Google, YouTube, or Audius**.

- Background audio streaming uses the **Audius REST API v1** (session-only buffering, respecting creator-controlled access and track licenses).
- In-app YouTube search and playback use the **official YouTube Data API v3** and the **official YouTube IFrame embedded player** (foreground-only per YouTube policy).
- Local storage playback operates strictly on-device using locally scanned or user-selected audio files, with no file uploads.
- Users and developers are responsible for complying with applicable platform Terms of Service, copyright laws, and local regulations.

---

## License

Refer to the repository's license file, if provided, for applicable usage and distribution terms.
