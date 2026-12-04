# YTMusic – Flutter Music Player

A Flutter-based Android music player project exploring YouTube Music search, audio playback, background media controls, personal libraries and locally managed playlists.

**Repository:** https://github.com/chrisbin95/ytmusic

> **Development status:** Initial implementation committed. Flutter analysis and Android release build verification are in progress. Features should not be considered fully verified until tested on a physical Android device.

## Features

The application is designed to include:

- YouTube Music search.
- Song, album and artist discovery.
- Audio playback and queue management.
- Mini player and Now Playing screen.
- Background audio playback.
- Android notification and lock-screen media controls.
- Bluetooth media controls.
- Radio and related-track functionality.
- Liked songs and custom playlists.
- Search history.
- Local audio caching.
- Configurable cache limits.
- Dark Material 3-inspired interface.

Feature availability and reliability remain subject to testing and upstream service compatibility.

## Technology Stack

| Component | Technology |
|---|---|
| Application | Flutter / Dart |
| State management | Riverpod |
| Audio playback | just_audio |
| Background audio | audio_service |
| YouTube integration | youtube_explode_dart |
| Search integration | YouTube Music InnerTube |
| Local persistence | Hive CE |
| Image caching | cached_network_image |
| Artwork colors | palette_generator_plus |
| Android build | Gradle / Kotlin |
| CI/CD | GitHub Actions |

## Project Structure

```text
ytmusic-app/
├── .github/
│   └── workflows/
│       └── build-apk.yml
├── android/
│   ├── app/
│   ├── gradle/
│   └── ...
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

## Prerequisites

For local development:

- Flutter SDK.
- Dart SDK compatible with the selected Flutter version.
- Android Studio or Android SDK.
- Java Development Kit 17.
- Git.

## Installation

Clone the repository:

```bash
git clone https://github.com/chrisbin95/ytmusic.git
cd ytmusic
```

Install dependencies:

```bash
flutter pub get
```

Check the Flutter installation:

```bash
flutter doctor
```

## Running the Application

Connect an Android device or start an emulator.

Check available devices:

```bash
flutter devices
```

Run the application:

```bash
flutter run
```

## Testing and Code Analysis

Format Dart files:

```bash
dart format .
```

Run static analysis:

```bash
flutter analyze
```

Run unit tests:

```bash
flutter test
```

## Building an Android APK

Build a universal release APK:

```bash
flutter build apk --release
```

Build separate APKs for supported CPU architectures:

```bash
flutter build apk --release --split-per-abi
```

Generated APK files are located in:

```text
build/app/outputs/flutter-apk/
```

## GitHub Actions

The repository includes a GitHub Actions workflow:

`.github/workflows/build-apk.yml`

The workflow is configured to:

1. Set up Java 17.
2. Install Flutter.
3. Resolve project dependencies.
4. Run Flutter analysis.
5. Execute unit tests.
6. Build the universal release APK.
7. Build split-per-ABI APKs.
8. Upload APK files as downloadable artifacts.

To access builds:

1. Open the repository on GitHub.
2. Navigate to Actions.
3. Select Build Release APK.
4. Open a completed workflow run.
5. Download the APK artifacts.

A successful workflow run is required before considering the release build verified.

## Storage and Caching

The application uses Hive CE for local application data, including:

- Liked tracks.
- Custom playlists.
- Search history.
- Application settings.

Audio caching is managed separately through the application's cache service.

Cache usage and storage limits are configurable through Settings.

## YouTube Integration

The project currently uses two unofficial integration approaches:

- YouTube Music InnerTube endpoints for music discovery and metadata.
- youtube_explode_dart for extracting available audio stream information.

These are not official Google or YouTube Data API integrations.

Unofficial interfaces may change, become unavailable or be rate-limited without notice.

### Important limitations

This project is not affiliated with, endorsed by or sponsored by Google or YouTube.

Users and developers must review and comply with applicable YouTube Terms of Service, copyright requirements and other relevant laws.

In particular, unauthorized audio extraction, local caching, redistribution and background playback may be restricted. This project should not be used to bypass YouTube's access controls, subscriptions or licensing restrictions.

## Android Permissions

The Android configuration includes permissions and services related to:

- Internet connectivity.
- Foreground media playback.
- Wake locks.
- Notification controls.

Actual permission behavior depends on Android version and device configuration.

## Troubleshooting

**Dependency installation fails**

```bash
flutter clean
flutter pub get
```

**Static analysis reports errors**

```bash
flutter analyze
```

Resolve the reported issues before attempting a release build.

**APK build fails**

Check Flutter, Java, Android SDK and Gradle compatibility.

**Playback fails**

Check network connectivity and remember that unofficial YouTube interfaces can change independently of this application.

## Development Status

This project is under active development.

Builds, automated tests, playback functionality and Android compatibility are being verified progressively.

Do not treat an APK as production-ready until it has passed the relevant automated and physical-device tests.

## Contributing

Contributions and technical improvements are welcome.

Before submitting changes:

1. Review the existing architecture.
2. Follow Dart formatting conventions.
3. Run `flutter analyze`.
4. Run `flutter test`.
5. Document changes where appropriate.

## License

Refer to the repository's license file, if one is provided, for applicable usage and distribution terms.
