# YTMusic – Flutter Music Player

An open-source Android music player built with **Dart and Flutter**, featuring **Audius** background audio streaming and an **official YouTube foreground embedded player**.

- **Repository:** https://github.com/chrisbin95/ytmusic
- **Android Application ID:** `com.chrisbin95.ytmusic`

---

## Features

Implemented in the current codebase:

- **Dual-Provider Search & Discovery:** Switch between **Audius • Background** (full background audio, trending, Vibes, genres, and personalized *Suggested for you* recommendations) and **YouTube • Video** (official YouTube Data API v3 search + foreground IFrame playback).
- **Audio Playback & Queue Management:** Powered by `just_audio` (ExoPlayer) with direct HTTPS range streaming, signed-URL expiry refresh, seekable progress bar, shuffle, repeat (`none`, `all`, `one`), and an **Up Next** queue sheet.
- **Equalizer, Loudness, Pitch & Speed:** 5-band `AndroidEqualizer` presets, `+3.5 dB` baseline loudness normalization (`AndroidLoudnessEnhancer`, adjustable up to `+15 dB`), pitch/speed sliders, and Sleep Timer.
- **Background Play & Recent Apps Survival (Audius):** Foreground `mediaPlayback` service (`audio_service`, `android:stopWithTask="false"`, `onTaskRemoved()`) with Android lock-screen controls, notification controls, and Bluetooth AVRCP metadata/button support.
  > **Note for Xiaomi/Redmi (HyperOS/MIUI):** If the OS kills background playback after swiping away from Recent Apps, set **App Info → Battery saver** to **No restrictions** for YT Music.
- **YouTube Foreground Mode:** Plays YouTube tracks in-app via the official YouTube IFrame embedded player (`youtube_player_iframe`). Per YouTube policy, embedded playback pauses when backgrounded or when the screen locks.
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
| Foreground YouTube player | `youtube_player_iframe` + YouTube Data API v3 (`YouTubeDataProvider`) |
| Local persistence | Hive CE (`hive_ce`, `hive_ce_flutter`) |
| Image caching | `cached_network_image` |
| Typography | Bundled local `Poppins` + system fallback |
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
├── lib/
│   ├── models/
│   ├── providers/
│   ├── screens/
│   ├── services/
│   ├── theme/
│   ├── widgets/
│   └── main.dart
├── test/
│   └── models_test.dart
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

The workflow at [.github/workflows/build-apk.yml](.github/workflows/build-apk.yml) runs on pushes/PRs to `main` and `master`, as well as manual `workflow_dispatch`:

1. Sets up Java `17` and Flutter `3.29.3`.
2. Bootstraps the Android Gradle wrapper (`gradlew` / `gradle-wrapper.jar`) if absent.
3. Runs `flutter pub get`, `flutter analyze --no-fatal-infos`, and `flutter test`.
4. **On `push` / `workflow_dispatch`:**
   - Verifies that all 4 release signing secrets are present.
   - Decodes the keystore to `$RUNNER_TEMP/release-keystore.jks` and writes `android/key.properties`.
   - Builds the universal release APK (`flutter build apk --release`) and split-per-ABI APKs (`flutter build apk --release --split-per-abi`).
   - Uploads **`ytmusic-app-release-apk`** (`app-release.apk`) and **`ytmusic-app-split-apks`** (`app-*-release.apk`) with **30-day retention**.
5. **On `pull_request`:**
   - Skips signing secrets and artifact uploads, running a debug-signed release verification check (`ORG_GRADLE_PROJECT_allowDebugSigning=true`) so PRs never expose credentials.
6. Removes temporary signing files in an `if: always()` cleanup step.

---

## Release Signing

Release APKs for `com.chrisbin95.ytmusic` are signed persistently in CI so future releases can update existing device installations in-place.

### Required GitHub Repository Secrets

Configure these 4 secrets in **GitHub → Settings → Secrets and variables → Actions**:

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
- **Playback or search fails:** Check network connectivity; unofficial YouTube interfaces can experience temporary rate-limiting or upstream changes.

---

## Disclaimer

This is an **unofficial third-party project** and is **not affiliated with, endorsed by, or sponsored by Google or YouTube**.

- Music discovery and stream extraction rely on unofficial YouTube Music InnerTube endpoints and `youtube_explode_dart` rather than official Google/YouTube Data APIs.
- YouTube service behavior, availability, and stream formats may change or become unavailable without notice.
- Users and developers are responsible for reviewing and complying with applicable YouTube Terms of Service, copyright laws, and local regulations.

---

## License

Refer to the repository's license file, if provided, for applicable usage and distribution terms.
