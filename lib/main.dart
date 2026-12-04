import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers/app_providers.dart';
import 'screens/home_shell.dart';
import 'services/audio_handler.dart';
import 'services/storage_service.dart';
import 'services/youtube_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  final storageService = StorageService();
  await storageService.init();

  final youtubeService = YouTubeService(storage: storageService);
  final audioHandler = await AudioService.init(
    builder: () => YTMusicAudioHandler(
      youtubeService: youtubeService,
      storage: storageService,
    ),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.ytmusic_app.channel.audio',
      androidNotificationChannelName: 'YT Music Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storageService),
        youtubeServiceProvider.overrideWithValue(youtubeService),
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
