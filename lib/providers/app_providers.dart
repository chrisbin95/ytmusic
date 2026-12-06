import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator_plus/palette_generator_plus.dart';

import '../models/home_feed.dart';
import '../models/playlist.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import '../services/audio_handler.dart';
import '../services/cache_manager.dart';
import '../services/local_music_scanner.dart';
import '../services/media/audius_media_provider.dart';
import '../services/media/media_contracts.dart';
import '../services/media/youtube_data_provider.dart';
import '../services/retry_helper.dart';
import '../services/storage_service.dart';

// =============================================================================
// Core Service Providers
// =============================================================================

final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError(
    'storageServiceProvider must be overridden in ProviderScope',
  );
});

final audiusMediaProvider = Provider<AudiusMediaProvider>((ref) {
  final provider = AudiusMediaProvider();
  ref.onDispose(provider.dispose);
  return provider;
});

final mediaCatalogProvider = Provider<MediaCatalogProvider>(
  (ref) => ref.watch(audiusMediaProvider),
);

final mediaSearchProvider = Provider<MediaSearchProvider>(
  (ref) => ref.watch(audiusMediaProvider),
);

final streamResolverProvider = Provider<StreamResolver>(
  (ref) => ref.watch(audiusMediaProvider),
);

final youtubeDataProvider = Provider<YouTubeDataProvider>((ref) {
  final provider = YouTubeDataProvider();
  ref.onDispose(provider.dispose);
  return provider;
});

class ActiveSearchProviderNotifier extends Notifier<MediaProviderId> {
  @override
  MediaProviderId build() => MediaProviderId.audius;

  void select(MediaProviderId provider) {
    if (state != provider) {
      state = provider;
    }
  }
}

final activeSearchProviderProvider =
    NotifierProvider<ActiveSearchProviderNotifier, MediaProviderId>(
  ActiveSearchProviderNotifier.new,
);

class ActiveYouTubeTrackNotifier extends Notifier<Track?> {
  @override
  Track? build() => null;

  void select(Track track) => state = track;

  void clear() => state = null;
}

final activeYouTubeTrackProvider =
    NotifierProvider<ActiveYouTubeTrackNotifier, Track?>(
  ActiveYouTubeTrackNotifier.new,
);

final audioHandlerProvider = Provider<YTMusicAudioHandler>((ref) {
  throw UnimplementedError(
    'audioHandlerProvider must be overridden in ProviderScope',
  );
});

// =============================================================================
// Reactive Playback Streams
// =============================================================================

final playbackStateProvider = StreamProvider<PlaybackState>((ref) {
  return ref.watch(audioHandlerProvider).playbackState;
});

final currentTrackProvider = StreamProvider<Track?>((ref) {
  return ref
      .watch(audioHandlerProvider)
      .mediaItem
      .map((item) => item == null ? null : Track.fromMediaItem(item));
});

final queueProvider = StreamProvider<List<Track>>((ref) {
  return ref
      .watch(audioHandlerProvider)
      .queue
      .map((items) => items.map(Track.fromMediaItem).toList());
});

final positionProvider = StreamProvider<Duration>((ref) {
  return ref.watch(audioHandlerProvider).positionStream;
});

final bufferedPositionProvider = StreamProvider<Duration>((ref) {
  return ref.watch(audioHandlerProvider).bufferedPositionStream;
});

final durationProvider = StreamProvider<Duration?>((ref) {
  return ref.watch(audioHandlerProvider).durationStream;
});

final shuffleModeProvider = StreamProvider<bool>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.shuffleEnabled;
  yield* handler.shuffleEnabledStream;
});

final repeatModeProvider = StreamProvider<AudioServiceRepeatMode>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.repeatMode;
  yield* handler.repeatModeStream;
});

final radioEnabledProvider = StreamProvider<bool>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.radioEnabled;
  yield* handler.radioEnabledStream;
});

final playbackErrorProvider = StreamProvider<String>((ref) {
  return ref.watch(audioHandlerProvider).errorStream;
});

final playbackStatusProvider = StreamProvider<String?>((ref) {
  return ref.watch(audioHandlerProvider).statusStream;
});

final sleepTimerProvider = StreamProvider<Duration?>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.sleepRemaining;
  yield* handler.sleepTimerStream;
});

// =============================================================================
// Home / Discover Feed
// =============================================================================

final homeFeedProvider = FutureProvider<HomeFeedData>((ref) async {
  final catalog = ref.watch(mediaCatalogProvider);
  final storage = ref.read(storageServiceProvider);
  final liked = storage.getLikedTracks();
  final history = storage.getSearchHistory();

  return catalog.getHomeFeed(
    seedTrack: liked.isNotEmpty ? liked.first : null,
    recentQuery: history.isNotEmpty ? history.first : null,
  );
});

final suggestedForYouProvider = FutureProvider<List<Track>>((ref) async {
  final liked = ref.watch(likedTracksProvider);
  if (liked.isEmpty) return const <Track>[];
  final catalog = ref.watch(mediaCatalogProvider);
  return catalog.getSuggestedForLiked(liked);
});

// =============================================================================
// Dynamic Album-Art Color Extraction
// =============================================================================

final dynamicPaletteProvider =
    FutureProvider.family<Color, String?>((ref, imageUrl) async {
  const fallback = Color(0xFF1E1E2C);
  if (imageUrl == null || imageUrl.isEmpty) return fallback;

  try {
    final generator = await PaletteGenerator.fromImageProvider(
      ResizeImage(
        CachedNetworkImageProvider(imageUrl),
        width: 64,
        height: 64,
      ),
      maximumColorCount: 16,
    );
    return generator.darkVibrantColor?.color ??
        generator.vibrantColor?.color ??
        generator.dominantColor?.color ??
        fallback;
  } catch (_) {
    return fallback;
  }
});

// =============================================================================
// Liked Tracks & Local Playlists
// =============================================================================

class LikedTracksNotifier extends Notifier<List<Track>> {
  @override
  List<Track> build() => ref.watch(storageServiceProvider).getLikedTracks();

  Future<void> toggleLike(Track track) async {
    final storage = ref.read(storageServiceProvider);
    await storage.toggleLikeTrack(track);
    state = storage.getLikedTracks();
  }

  bool isLiked(String trackId) => state.any((t) => t.id == trackId);
}

final likedTracksProvider =
    NotifierProvider<LikedTracksNotifier, List<Track>>(LikedTracksNotifier.new);

class PlaylistsNotifier extends Notifier<List<LocalPlaylist>> {
  @override
  List<LocalPlaylist> build() => ref.watch(storageServiceProvider).getPlaylists();

  Future<LocalPlaylist> createPlaylist(String name) async {
    final storage = ref.read(storageServiceProvider);
    final now = DateTime.now();
    final playlist = LocalPlaylist(
      id: 'pl_${now.microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'My Playlist' : name.trim(),
      tracks: const <Track>[],
      createdAt: now,
      updatedAt: now,
    );
    await storage.savePlaylist(playlist);
    state = storage.getPlaylists();
    return playlist;
  }

  Future<void> addTrackToPlaylist(String playlistId, Track track) async {
    final idx = state.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;

    final existing = state[idx];
    if (existing.tracks.any((t) => t.id == track.id)) return;

    final updated = existing.copyWith(
      tracks: <Track>[...existing.tracks, track],
      updatedAt: DateTime.now(),
    );
    final storage = ref.read(storageServiceProvider);
    await storage.savePlaylist(updated);
    state = storage.getPlaylists();
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId,
  ) async {
    final idx = state.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;

    final existing = state[idx];
    final updated = existing.copyWith(
      tracks: existing.tracks.where((t) => t.id != trackId).toList(),
      updatedAt: DateTime.now(),
    );
    final storage = ref.read(storageServiceProvider);
    await storage.savePlaylist(updated);
    state = storage.getPlaylists();
  }

  Future<void> deletePlaylist(String playlistId) async {
    final storage = ref.read(storageServiceProvider);
    await storage.deletePlaylist(playlistId);
    state = storage.getPlaylists();
  }
}

final playlistsProvider =
    NotifierProvider<PlaylistsNotifier, List<LocalPlaylist>>(
  PlaylistsNotifier.new,
);

// =============================================================================
// Local Device Music Library & Auto-Scan
// =============================================================================

class LocalMusicState {
  const LocalMusicState({
    this.tracks = const <Track>[],
    this.isScanning = false,
    this.permissionDenied = false,
    this.permanentlyDenied = false,
    this.hasScannedOnce = false,
    this.errorMessage,
  });

  final List<Track> tracks;
  final bool isScanning;
  final bool permissionDenied;
  final bool permanentlyDenied;
  final bool hasScannedOnce;
  final String? errorMessage;

  LocalMusicState copyWith({
    List<Track>? tracks,
    bool? isScanning,
    bool? permissionDenied,
    bool? permanentlyDenied,
    bool? hasScannedOnce,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LocalMusicState(
      tracks: tracks ?? this.tracks,
      isScanning: isScanning ?? this.isScanning,
      permissionDenied: permissionDenied ?? this.permissionDenied,
      permanentlyDenied: permanentlyDenied ?? this.permanentlyDenied,
      hasScannedOnce: hasScannedOnce ?? this.hasScannedOnce,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class LocalTracksNotifier extends Notifier<LocalMusicState> {
  @override
  LocalMusicState build() {
    final storage = ref.watch(storageServiceProvider);
    final saved = storage.getLocalTracks();
    if (storage.autoScanLocalMusic) {
      Future<void>.microtask(() => scanDevice(promptPermission: false));
    }
    return LocalMusicState(tracks: saved);
  }

  Future<void> scanDevice({bool promptPermission = true}) async {
    if (state.isScanning) return;
    state = state.copyWith(
      isScanning: true,
      permissionDenied: false,
      clearError: true,
    );

    try {
      var hasPerm = await LocalMusicScanner.hasAudioPermission();
      var permDeniedPermanent = false;
      if (!hasPerm && promptPermission) {
        final req = await LocalMusicScanner.requestAudioPermission();
        hasPerm = req.granted;
        permDeniedPermanent = req.permanentlyDenied;
      }

      if (!hasPerm) {
        state = state.copyWith(
          isScanning: false,
          permissionDenied: true,
          permanentlyDenied: permDeniedPermanent,
        );
        return;
      }

      final scanned = await LocalMusicScanner.scanDeviceAudio();
      await ref.read(storageServiceProvider).saveLocalTracks(scanned);
      state = state.copyWith(
        tracks: scanned,
        isScanning: false,
        permissionDenied: false,
        permanentlyDenied: false,
        hasScannedOnce: true,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        isScanning: false,
        hasScannedOnce: true,
        errorMessage: 'Scan failed: $e',
      );
    }
  }

  Future<void> addManualTracks(List<Track> additions) async {
    if (additions.isEmpty) return;
    final merged = <String, Track>{
      for (final t in state.tracks) t.id: t,
      for (final t in additions) t.id: t,
    }.values.toList()
      ..sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    await ref.read(storageServiceProvider).saveLocalTracks(merged);
    state = state.copyWith(tracks: merged);
  }
}

final localTracksProvider =
    NotifierProvider<LocalTracksNotifier, LocalMusicState>(
  LocalTracksNotifier.new,
);

// =============================================================================
// Search History & Debounced Search
// =============================================================================

class SearchHistoryNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => ref.watch(storageServiceProvider).getSearchHistory();

  Future<void> add(String query) async {
    final storage = ref.read(storageServiceProvider);
    await storage.addSearchQuery(query);
    state = storage.getSearchHistory();
  }

  Future<void> remove(String query) async {
    final storage = ref.read(storageServiceProvider);
    await storage.removeSearchQuery(query);
    state = storage.getSearchHistory();
  }

  Future<void> clear() async {
    await ref.read(storageServiceProvider).clearSearchHistory();
    state = const <String>[];
  }
}

final searchHistoryProvider =
    NotifierProvider<SearchHistoryNotifier, List<String>>(
  SearchHistoryNotifier.new,
);

class SearchState {
  const SearchState({
    this.query = '',
    this.category = SearchCategory.all,
    this.results = const SearchResults(),
    this.isLoading = false,
    this.errorMessage,
  });

  final String query;
  final SearchCategory category;
  final SearchResults results;
  final bool isLoading;
  final String? errorMessage;

  SearchState copyWith({
    String? query,
    SearchCategory? category,
    SearchResults? results,
    bool? isLoading,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SearchState(
      query: query ?? this.query,
      category: category ?? this.category,
      results: results ?? this.results,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SearchNotifier extends Notifier<SearchState> {
  Timer? _debounce;
  int _requestId = 0;

  @override
  SearchState build() {
    ref.onDispose(() => _debounce?.cancel());
    return const SearchState();
  }

  void onQueryChanged(String query) {
    _debounce?.cancel();
    final trimmed = query.trim();

    if (trimmed.isEmpty) {
      _requestId++;
      state = state.copyWith(
        query: '',
        results: const SearchResults(),
        isLoading: false,
        clearError: true,
      );
      return;
    }

    state = state.copyWith(query: query, isLoading: true, clearError: true);
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _executeSearch(trimmed, state.category, saveHistory: false);
    });
  }

  Future<void> submitSearch(String query) async {
    _debounce?.cancel();
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    state = state.copyWith(query: query, isLoading: true, clearError: true);
    await _executeSearch(trimmed, state.category, saveHistory: true);
  }

  Future<void> setCategory(SearchCategory category) async {
    if (state.category == category) return;
    state = state.copyWith(category: category);
    if (state.query.trim().isNotEmpty) {
      state = state.copyWith(isLoading: true, clearError: true);
      await _executeSearch(state.query.trim(), category, saveHistory: false);
    }
  }

  Future<void> _executeSearch(
    String query,
    SearchCategory category, {
    required bool saveHistory,
  }) async {
    final requestId = ++_requestId;
    try {
      if (saveHistory) {
        await ref.read(searchHistoryProvider.notifier).add(query);
      }
      final activeProvider = ref.read(activeSearchProviderProvider);
      if (activeProvider == MediaProviderId.local) {
        state = state.copyWith(isLoading: false, clearError: true);
        return;
      }
      final results = activeProvider == MediaProviderId.youtube
          ? await ref
              .read(youtubeDataProvider)
              .search(query, category: category)
          : await ref
              .read(mediaSearchProvider)
              .search(query, category: category);
      if (requestId != _requestId) return;
      state = state.copyWith(
        results: results,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      if (requestId != _requestId) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Search failed: ${friendlyErrorMessage(e)}',
      );
    }
  }
}

final searchControllerProvider =
    NotifierProvider<SearchNotifier, SearchState>(SearchNotifier.new);

// =============================================================================
// Settings & Temporary Cache Management
// =============================================================================

class SettingsState {
  const SettingsState({
    required this.cacheSizeBytes,
    required this.cacheLimitMb,
    required this.radioAutoQueue,
    required this.highQualityAudio,
    required this.eqEnabled,
    required this.eqPreset,
    required this.loudnessGainDb,
    required this.pitch,
    required this.speed,
    this.autoScanLocalMusic = true,
    this.isClearing = false,
  });

  final int cacheSizeBytes;
  final int cacheLimitMb;
  final bool radioAutoQueue;
  final bool highQualityAudio;
  final bool eqEnabled;
  final String eqPreset;
  final double loudnessGainDb;
  final double pitch;
  final double speed;
  final bool autoScanLocalMusic;
  final bool isClearing;

  SettingsState copyWith({
    int? cacheSizeBytes,
    int? cacheLimitMb,
    bool? radioAutoQueue,
    bool? highQualityAudio,
    bool? eqEnabled,
    String? eqPreset,
    double? loudnessGainDb,
    double? pitch,
    double? speed,
    bool? autoScanLocalMusic,
    bool? isClearing,
  }) {
    return SettingsState(
      cacheSizeBytes: cacheSizeBytes ?? this.cacheSizeBytes,
      cacheLimitMb: cacheLimitMb ?? this.cacheLimitMb,
      radioAutoQueue: radioAutoQueue ?? this.radioAutoQueue,
      highQualityAudio: highQualityAudio ?? this.highQualityAudio,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqPreset: eqPreset ?? this.eqPreset,
      loudnessGainDb: loudnessGainDb ?? this.loudnessGainDb,
      pitch: pitch ?? this.pitch,
      speed: speed ?? this.speed,
      autoScanLocalMusic: autoScanLocalMusic ?? this.autoScanLocalMusic,
      isClearing: isClearing ?? this.isClearing,
    );
  }
}

class SettingsNotifier extends Notifier<SettingsState> {
  @override
  SettingsState build() {
    final storage = ref.watch(storageServiceProvider);
    Future<void>.microtask(refreshCacheSize);
    return SettingsState(
      cacheSizeBytes: 0,
      cacheLimitMb: storage.cacheLimitMb,
      radioAutoQueue: storage.radioAutoQueue,
      highQualityAudio: storage.highQualityAudio,
      eqEnabled: storage.eqEnabled,
      eqPreset: storage.eqPreset,
      loudnessGainDb: storage.loudnessGainDb,
      pitch: storage.pitch,
      speed: storage.speed,
      autoScanLocalMusic: storage.autoScanLocalMusic,
    );
  }

  Future<void> refreshCacheSize() async {
    final bytes = await AudioCacheManager.getCacheSizeBytes();
    state = state.copyWith(cacheSizeBytes: bytes);
  }

  Future<void> clearCache() async {
    state = state.copyWith(isClearing: true);
    await AudioCacheManager.clearCache();
    final bytes = await AudioCacheManager.getCacheSizeBytes();
    state = state.copyWith(cacheSizeBytes: bytes, isClearing: false);
  }

  Future<void> setCacheLimitMb(int mb) async {
    await ref.read(storageServiceProvider).setCacheLimitMb(mb);
    state = state.copyWith(cacheLimitMb: mb);
    final activeId = ref.read(audioHandlerProvider).currentTrack?.id;
    await AudioCacheManager.enforceLimit(
      limitMb: mb,
      activeTrackId: activeId,
    );
    await refreshCacheSize();
  }

  Future<void> setRadioAutoQueue(bool enabled) async {
    await ref.read(audioHandlerProvider).setRadioEnabled(enabled);
    state = state.copyWith(radioAutoQueue: enabled);
  }

  Future<void> setHighQualityAudio(bool enabled) async {
    await ref.read(storageServiceProvider).setHighQualityAudio(enabled);
    state = state.copyWith(highQualityAudio: enabled);
  }

  Future<void> setAutoScanLocalMusic(bool enabled) async {
    await ref.read(storageServiceProvider).setAutoScanLocalMusic(enabled);
    state = state.copyWith(autoScanLocalMusic: enabled);
    if (enabled) {
      await ref
          .read(localTracksProvider.notifier)
          .scanDevice(promptPermission: true);
    }
  }

  Future<void> setEqEnabled(bool enabled) async {
    await ref.read(audioHandlerProvider).setEqEnabled(enabled);
    state = state.copyWith(eqEnabled: enabled);
  }

  Future<void> setEqPreset(String preset) async {
    await ref.read(audioHandlerProvider).applyEqPreset(preset);
    state = state.copyWith(eqPreset: preset);
  }

  Future<void> setLoudnessGainDb(double db) async {
    await ref.read(audioHandlerProvider).setLoudnessGain(db);
    state = state.copyWith(loudnessGainDb: db);
  }

  Future<void> setPitch(double value) async {
    await ref.read(audioHandlerProvider).setPitch(value);
    state = state.copyWith(pitch: value);
  }

  Future<void> setSpeed(double value) async {
    await ref.read(audioHandlerProvider).setSpeed(value);
    state = state.copyWith(speed: value);
  }

  Future<void> resetAudioEffects() async {
    await setEqEnabled(false);
    await setEqPreset('Flat');
    await setLoudnessGainDb(0.0);
    await setPitch(1.0);
    await setSpeed(1.0);
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, SettingsState>(SettingsNotifier.new);
