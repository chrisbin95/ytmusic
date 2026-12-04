# YTMusic – Flutter Music Player

An unofficial, open-source Android music player built with **Dart and Flutter**, powered by YouTube Music discovery and audio streams.

- **Repository:** https://github.com/chrisbin95/ytmusic
- **Android Application ID:** `com.chrisbin95.ytmusic`

> **Development status:** Core application, CI build pipeline, permanent application ID (`com.chrisbin95.ytmusic`), and release-signing configuration have been implemented. Release-signed APKs and GitHub Releases have not yet been published, and physical Android device testing is pending.

---

## Features

Implemented in the current codebase:

- **YouTube Music Search & Discovery:** Debounced search returning categorized **Songs**, **Albums**, and **Artists**, plus persistent recent search history.
- **Audio Playback & Queue Management:** Powered by `just_audio` (ExoPlayer) with pre-buffering, seekable progress bar, shuffle, repeat (`none`, `all`, `one`), and an **Up Next** queue sheet (tap to jump, swipe to remove).
- **Radio Mode:** **Start Radio** / **Radio On** toggle automatically fetches related/recommended tracks and appends them seamlessly to the queue.
- **Background Play & Media Controls:** Foreground media playback service (`audio_service`) with Android lock-screen controls, notification controls, and Bluetooth AVRCP metadata/button support.
- **Zero-Jitter Caching & Recovery:** Temporary disk caching via `LockCachingAudioSource` with automatic stream URL expiry detection and retry on transient network drops.
- **Personal Library:** Like/save tracks and organize them into custom local playlists persisted on-device.
- **Storage & Settings:** View temporary audio cache size, clear the cache, configure the maximum cache limit (128 MB–2048 MB), and toggle Auto-Queue Radio and High-Quality Audio.
- **Dark Material 3 UI:** Persistent expandable Mini Player, full-screen Now Playing view with dynamic album-art color extraction, and smooth animations.

---

## Technology Stack

| Component | Technology |
| :--- | :--- |
| Application | Flutter `3.29.3` / Dart `3.7.2` |
| State management | `flutter_riverpod` (`Notifier` / `NotifierProvider`) |
| Audio playback | `just_audio` (ExoPlayer + `LockCachingAudioSource`) |
| Background & media session | `audio_service` |
| Stream & metadata extraction | `youtube_explode_dart` |
| Search & Radio discovery | YouTube Music InnerTube (`WEB_REMIX` with `compute()` isolate parsing) |
| Local persistence | Hive CE (`hive_ce`, `hive_ce_flutter`) |
| Image caching | `cached_network_image` |
| Dynamic artwork colors | `palette_generator_plus` |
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
