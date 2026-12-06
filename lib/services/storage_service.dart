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
  static const String _localTracksBoxName = 'local_tracks';

  static const String _keyCacheLimitMb = 'cache_limit_mb';
  static const String _keyRadioAutoQueue = 'radio_auto_queue';
  static const String _keyHighQualityAudio = 'high_quality_audio';
  static const String _keyEqEnabled = 'eq_enabled';
  static const String _keyEqPreset = 'eq_preset';
  static const String _keyLoudnessGainDb = 'loudness_gain_db';
  static const String _keyPitch = 'playback_pitch';
  static const String _keySpeed = 'playback_speed';
  static const String _keyAutoScanLocalMusic = 'auto_scan_local_music';

  late Box<dynamic> _likedBox;
  late Box<dynamic> _playlistsBox;
  late Box<dynamic> _historyBox;
  late Box<dynamic> _settingsBox;
  late Box<dynamic> _localTracksBox;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    _likedBox = await Hive.openBox<dynamic>(_likedBoxName);
    _playlistsBox = await Hive.openBox<dynamic>(_playlistsBoxName);
    _historyBox = await Hive.openBox<dynamic>(_historyBoxName);
    _settingsBox = await Hive.openBox<dynamic>(_settingsBoxName);
    _localTracksBox = await Hive.openBox<dynamic>(_localTracksBoxName);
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

  bool get eqEnabled => (_settingsBox.get(_keyEqEnabled) as bool?) ?? false;

  Future<void> setEqEnabled(bool enabled) async {
    await _settingsBox.put(_keyEqEnabled, enabled);
  }

  String get eqPreset => (_settingsBox.get(_keyEqPreset) as String?) ?? 'Flat';

  Future<void> setEqPreset(String preset) async {
    await _settingsBox.put(_keyEqPreset, preset);
  }

  double get loudnessGainDb =>
      (_settingsBox.get(_keyLoudnessGainDb) as num?)?.toDouble() ?? 0.0;

  Future<void> setLoudnessGainDb(double db) async {
    await _settingsBox.put(_keyLoudnessGainDb, db.clamp(0.0, 15.0));
  }

  double get pitch => (_settingsBox.get(_keyPitch) as num?)?.toDouble() ?? 1.0;

  Future<void> setPitch(double value) async {
    await _settingsBox.put(_keyPitch, value.clamp(0.75, 1.25));
  }

  double get speed => (_settingsBox.get(_keySpeed) as num?)?.toDouble() ?? 1.0;

  Future<void> setSpeed(double value) async {
    await _settingsBox.put(_keySpeed, value.clamp(0.75, 1.5));
  }

  bool get autoScanLocalMusic =>
      (_settingsBox.get(_keyAutoScanLocalMusic) as bool?) ?? true;

  Future<void> setAutoScanLocalMusic(bool enabled) async {
    await _settingsBox.put(_keyAutoScanLocalMusic, enabled);
  }

  // ---------------------------------------------------------------------------
  // Local Device Tracks Cache
  // ---------------------------------------------------------------------------

  List<Track> getLocalTracks() {
    return _localTracksBox.values
        .whereType<Map<dynamic, dynamic>>()
        .map(Track.fromMap)
        .toList();
  }

  Future<void> saveLocalTracks(List<Track> tracks) async {
    await _localTracksBox.clear();
    final entries = <String, Map<String, dynamic>>{
      for (final track in tracks) track.id: track.toMap(),
    };
    if (entries.isNotEmpty) {
      await _localTracksBox.putAll(entries);
    }
  }
}
