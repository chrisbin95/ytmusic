import 'package:hive_ce_flutter/hive_flutter.dart';

import '../models/playlist.dart';
import '../models/track.dart';

/// Persistent local storage backed by Hive CE for liked tracks, playlists,
/// search history, and app preferences.
class StorageService {
  StorageService();

  static const String _likedBoxName = 'liked_tracks';
  static const String _playlistsBoxName = 'playlists';
  static const String _historyBoxName = 'search_history';
  static const String _settingsBoxName = 'settings';

  static const String _keyCacheLimitMb = 'cache_limit_mb';
  static const String _keyRadioAutoQueue = 'radio_auto_queue';
  static const String _keyHighQualityAudio = 'high_quality_audio';

  late Box<dynamic> _likedBox;
  late Box<dynamic> _playlistsBox;
  late Box<dynamic> _historyBox;
  late Box<dynamic> _settingsBox;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    _likedBox = await Hive.openBox<dynamic>(_likedBoxName);
    _playlistsBox = await Hive.openBox<dynamic>(_playlistsBoxName);
    _historyBox = await Hive.openBox<dynamic>(_historyBoxName);
    _settingsBox = await Hive.openBox<dynamic>(_settingsBoxName);
    _initialized = true;
  }

  // ---------------------------------------------------------------------------
  // Liked Tracks
  // ---------------------------------------------------------------------------

  List<Track> getLikedTracks() {
    return _likedBox.values
        .whereType<Map<dynamic, dynamic>>()
        .map(Track.fromMap)
        .toList()
        .reversed
        .toList();
  }

  bool isTrackLiked(String trackId) => _likedBox.containsKey(trackId);

  Future<void> toggleLikeTrack(Track track) async {
    if (_likedBox.containsKey(track.id)) {
      await _likedBox.delete(track.id);
    } else {
      await _likedBox.put(track.id, track.toMap());
    }
  }

  // ---------------------------------------------------------------------------
  // Local Playlists
  // ---------------------------------------------------------------------------

  List<LocalPlaylist> getPlaylists() {
    final items = _playlistsBox.values
        .whereType<Map<dynamic, dynamic>>()
        .map(LocalPlaylist.fromMap)
        .toList();
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return items;
  }

  Future<void> savePlaylist(LocalPlaylist playlist) async {
    await _playlistsBox.put(playlist.id, playlist.toMap());
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _playlistsBox.delete(playlistId);
  }

  // ---------------------------------------------------------------------------
  // Search History
  // ---------------------------------------------------------------------------

  List<String> getSearchHistory() {
    return _historyBox.values.whereType<String>().toList().reversed.toList();
  }

  Future<void> addSearchQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    // Deduplicate case-insensitively while moving latest query to the end.
    final existingKeys = <dynamic>[];
    for (final entry in _historyBox.toMap().entries) {
      if (entry.value is String &&
          (entry.value as String).toLowerCase() == trimmed.toLowerCase()) {
        existingKeys.add(entry.key);
      }
    }
    if (existingKeys.isNotEmpty) {
      await _historyBox.deleteAll(existingKeys);
    }

    await _historyBox.add(trimmed);

    // Keep at most 20 recent queries.
    if (_historyBox.length > 20) {
      final oldestKey = _historyBox.keys.first;
      await _historyBox.delete(oldestKey);
    }
  }

  Future<void> removeSearchQuery(String query) async {
    final keys = _historyBox
        .toMap()
        .entries
        .where((e) => e.value == query)
        .map((e) => e.key)
        .toList();
    if (keys.isNotEmpty) {
      await _historyBox.deleteAll(keys);
    }
  }

  Future<void> clearSearchHistory() async {
    await _historyBox.clear();
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  int get cacheLimitMb =>
      (_settingsBox.get(_keyCacheLimitMb) as int?) ?? 512;

  Future<void> setCacheLimitMb(int mb) async {
    await _settingsBox.put(_keyCacheLimitMb, mb.clamp(64, 4096));
  }

  bool get radioAutoQueue =>
      (_settingsBox.get(_keyRadioAutoQueue) as bool?) ?? true;

  Future<void> setRadioAutoQueue(bool enabled) async {
    await _settingsBox.put(_keyRadioAutoQueue, enabled);
  }

  bool get highQualityAudio =>
      (_settingsBox.get(_keyHighQualityAudio) as bool?) ?? true;

  Future<void> setHighQualityAudio(bool enabled) async {
    await _settingsBox.put(_keyHighQualityAudio, enabled);
  }
}
