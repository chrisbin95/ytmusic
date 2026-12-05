import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers/app_providers.dart';
import 'screens/home_shell.dart';
import 'services/audio_handler.dart';
import 'services/cache_manager.dart';
import 'services/media/audius_media_provider.dart';
import 'services/storage_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  final storageService = StorageService();
  await storageService.init();

  // Purge any residual session-scoped audio cache files from prior runs
  // without touching Hive user data (liked tracks, playlists, search history).
  await AudioCacheManager.purgeSessionCache();

  final audiusProvider = AudiusMediaProvider();
  final audioHandler = await AudioService.init(
    builder: () => YTMusicAudioHandler(
      catalogProvider: audiusProvider,
      streamResolver: audiusProvider,
      storage: storageService,
      bindProviderLog: (logger) => audiusProvider.onLog = logger,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.chrisbin95.ytmusic.channel.audio',
      androidNotificationChannelName: 'YT Music Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storageService),
        audiusMediaProvider.overrideWithValue(audiusProvider),
        audioHandlerProvider.overrideWithValue(audioHandler),
      ],
      child: const YTMusicApp(),
    ),
  );
}

class YTMusicApp extends StatelessWidget {
  const YTMusicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YT Music',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: AppTheme.dark(),
      home: const HomeShell(),
    );
  }
}
