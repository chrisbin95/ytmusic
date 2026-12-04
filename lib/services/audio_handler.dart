import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'cache_manager.dart';
import 'storage_service.dart';
import 'youtube_service.dart';

/// Background audio service handler backed by `just_audio` (ExoPlayer) and
/// `LockCachingAudioSource` for zero-jitter playback, automatic stream URL
/// refresh on transient network errors, pre-buffering, and Bluetooth AVRCP /
/// lock-screen media controls.
class YTMusicAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  YTMusicAudioHandler({
    required YouTubeService youtubeService,
    required StorageService storage,
  })  : _yt = youtubeService,
        _storage = storage,
        _radioEnabled = storage.radioAutoQueue {
    _init();
  }

  final YouTubeService _yt;
  final StorageService _storage;
  final AudioPlayer _player = AudioPlayer();

  final List<Track> _queueTracks = <Track>[];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  bool _radioEnabled;
  bool _isFetchingRadio = false;
  bool _isRecovering = false;
  int _retryCount = 0;
  int _loadGeneration = 0;

  final _radioEnabledController = StreamController<bool>.broadcast();
  final _shuffleController = StreamController<bool>.broadcast();
  final _repeatController =
      StreamController<AudioServiceRepeatMode>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  Stream<bool> get radioEnabledStream => _radioEnabledController.stream;
  bool get radioEnabled => _radioEnabled;

  Stream<bool> get shuffleEnabledStream => _shuffleController.stream;
  bool get shuffleEnabled => _shuffleEnabled;

  Stream<AudioServiceRepeatMode> get repeatModeStream =>
      _repeatController.stream;
  AudioServiceRepeatMode get repeatMode => _repeatMode;

  Stream<String> get errorStream => _errorController.stream;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  Track? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queueTracks.length)
          ? _queueTracks[_currentIndex]
          : null;

  void _init() {
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object error, StackTrace stackTrace) {
        _handlePlaybackError(error);
      },
    );

    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        _onTrackCompleted();
      }
    });

    _player.durationStream.listen((duration) {
      final track = currentTrack;
      if (track != null && duration != null && duration > Duration.zero) {
        if (track.duration != duration) {
          final updated = track.copyWith(duration: duration);
          _queueTracks[_currentIndex] = updated;
          mediaItem.add(updated.toMediaItem());
          queue.add(_queueTracks.map((t) => t.toMediaItem()).toList());
        }
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Public Playback API
  // ---------------------------------------------------------------------------

  Future<void> playTrack(Track track, {List<Track>? newQueue}) async {
    if (newQueue != null && newQueue.isNotEmpty) {
      _queueTracks
        ..clear()
        ..addAll(newQueue);
      final idx = _queueTracks.indexWhere((t) => t.id == track.id);
      _currentIndex = idx >= 0 ? idx : 0;
    } else {
      final existingIdx = _queueTracks.indexWhere((t) => t.id == track.id);
      if (existingIdx >= 0) {
        _currentIndex = existingIdx;
      } else {
        _queueTracks.add(track);
        _currentIndex = _queueTracks.length - 1;
      }
    }

    _syncQueue();
    await _loadAndPlayCurrent();

    if (_radioEnabled && _queueTracks.length - _currentIndex <= 2) {
      unawaited(_appendRadioTracks(track));
    }
  }

  Future<void> startRadioFromTrack(Track seedTrack) async {
    _radioEnabled = true;
    _radioEnabledController.add(true);
    await _storage.setRadioAutoQueue(true);

    _queueTracks
      ..clear()
      ..add(seedTrack);
    _currentIndex = 0;
    _syncQueue();

    await Future.wait(<Future<void>>[
      _loadAndPlayCurrent(),
      _appendRadioTracks(seedTrack),
    ]);
  }

  Future<void> addToQueue(Track track) async {
    if (_queueTracks.any((t) => t.id == track.id)) return;
    _queueTracks.add(track);
    _syncQueue();
    if (_currentIndex == -1) {
      _currentIndex = 0;
      await _loadAndPlayCurrent();
    } else {
      _prebufferUpcoming();
    }
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _queueTracks.length) return;
    final removingCurrent = index == _currentIndex;
    _queueTracks.removeAt(index);

    if (_queueTracks.isEmpty) {
      _currentIndex = -1;
      await stop();
      _syncQueue();
      return;
    }

    if (index < _currentIndex) {
      _currentIndex--;
    } else if (removingCurrent) {
      _currentIndex = _currentIndex.clamp(0, _queueTracks.length - 1);
      _syncQueue();
      await _loadAndPlayCurrent();
      return;
    }

    _syncQueue();
  }

  Future<void> setRadioEnabled(bool enabled) async {
    _radioEnabled = enabled;
    _radioEnabledController.add(enabled);
    await _storage.setRadioAutoQueue(enabled);

    final track = currentTrack;
    if (enabled &&
        track != null &&
        _queueTracks.length - _currentIndex <= 2) {
      unawaited(_appendRadioTracks(track));
    }
  }

  // ---------------------------------------------------------------------------
  // BaseAudioHandler Overrides (Lock screen & Bluetooth AVRCP controls)
  // ---------------------------------------------------------------------------

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queueTracks.length) return;
    _currentIndex = index;
    await _loadAndPlayCurrent();
  }

  @override
  Future<void> skipToNext() async {
    if (_queueTracks.isEmpty) return;

    if (_shuffleEnabled && _queueTracks.length > 1) {
      final rng = Random();
      var next = rng.nextInt(_queueTracks.length);
      if (next == _currentIndex) {
        next = (next + 1) % _queueTracks.length;
      }
      _currentIndex = next;
    } else if (_currentIndex + 1 < _queueTracks.length) {
      _currentIndex++;
    } else if (_repeatMode == AudioServiceRepeatMode.all) {
      _currentIndex = 0;
    } else {
      return;
    }

    await _loadAndPlayCurrent();
    _maybeTriggerRadio();
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queueTracks.isEmpty) return;

    // Standard player UX: restart current track if > 3 seconds in.
    if (_player.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }

    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (_repeatMode == AudioServiceRepeatMode.all) {
      _currentIndex = _queueTracks.length - 1;
    } else {
      await seek(Duration.zero);
      return;
    }

    await _loadAndPlayCurrent();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    _shuffleEnabled = shuffleMode != AudioServiceShuffleMode.none;
    _shuffleController.add(_shuffleEnabled);
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _repeatMode = repeatMode;
    _repeatController.add(repeatMode);
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  // ---------------------------------------------------------------------------
  // Internal Stream Loading, Caching, Pre-buffering & Recovery
  // ---------------------------------------------------------------------------

  Future<void> _loadAndPlayCurrent({
    bool forceRefresh = false,
    Duration? resumePosition,
  }) async {
    final track = currentTrack;
    if (track == null) return;

    final generation = ++_loadGeneration;
    _retryCount = forceRefresh ? _retryCount : 0;

    mediaItem.add(track.toMediaItem());
    _broadcastState(_player.playbackEvent);

    try {
      final streamUri = await _yt.getAudioStreamUrl(
        track.id,
        forceRefresh: forceRefresh,
      );

      // Abort if user already skipped to another track while resolving.
      if (generation != _loadGeneration) return;

      final cacheFile = await AudioCacheManager.getCacheFileForTrack(track.id);
      if (generation != _loadGeneration) return;

      if (forceRefresh && await cacheFile.exists()) {
        try {
          await cacheFile.delete();
        } catch (_) {}
      }

      // ignore: experimental_member_use
      final source = LockCachingAudioSource(
        streamUri,
        cacheFile: cacheFile,
      );

      await _player.setAudioSource(
        source,
        initialPosition: resumePosition ?? Duration.zero,
      );
      if (generation != _loadGeneration) return;

      await _player.play();
      _retryCount = 0;

      // Pre-buffer next track & enforce disk cache limit in background.
      _prebufferUpcoming();
      unawaited(
        AudioCacheManager.enforceLimit(
          limitMb: _storage.cacheLimitMb,
          activeTrackId: track.id,
        ),
      );
    } catch (e) {
      if (generation != _loadGeneration) return;
      await _handlePlaybackError(e);
    }
  }

  Future<void> _handlePlaybackError(Object error) async {
    if (_isRecovering || currentTrack == null) return;
    if (_retryCount >= 2) {
      _errorController.add('Playback failed: ${currentTrack!.title}');
      return;
    }

    _isRecovering = true;
    _retryCount++;
    try {
      final resumePos = _player.position;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _loadAndPlayCurrent(
        forceRefresh: true,
        resumePosition: resumePos > Duration.zero ? resumePos : null,
      );
    } finally {
      _isRecovering = false;
    }
  }

  void _onTrackCompleted() {
    if (_repeatMode == AudioServiceRepeatMode.one) {
      seek(Duration.zero).then((_) => play());
      return;
    }

    if (_currentIndex + 1 < _queueTracks.length ||
        _repeatMode == AudioServiceRepeatMode.all ||
        _shuffleEnabled) {
      skipToNext();
    } else if (_radioEnabled && currentTrack != null) {
      _appendRadioTracks(currentTrack!).then((_) {
        if (_currentIndex + 1 < _queueTracks.length) {
          skipToNext();
        }
      });
    }
  }

  void _prebufferUpcoming() {
    final nextIndex = _currentIndex + 1;
    if (nextIndex < _queueTracks.length) {
      final nextTrack = _queueTracks[nextIndex];
      unawaited(_yt.getAudioStreamUrl(nextTrack.id).catchError((_) => Uri()));
    }
    final secondIndex = _currentIndex + 2;
    if (secondIndex < _queueTracks.length) {
      final secondTrack = _queueTracks[secondIndex];
      unawaited(_yt.getAudioStreamUrl(secondTrack.id).catchError((_) => Uri()));
    }
  }

  void _maybeTriggerRadio() {
    final track = currentTrack;
    if (_radioEnabled &&
        track != null &&
        _queueTracks.length - _currentIndex <= 2) {
      unawaited(_appendRadioTracks(track));
    }
  }

  Future<void> _appendRadioTracks(Track seedTrack) async {
    if (_isFetchingRadio) return;
    _isFetchingRadio = true;
    try {
      final related = await _yt.getRadioTracks(seedTrack);
      final existingIds = _queueTracks.map((t) => t.id).toSet();
      final additions =
          related.where((t) => !existingIds.contains(t.id)).toList();

      if (additions.isNotEmpty) {
        _queueTracks.addAll(additions);
        _syncQueue();
        _prebufferUpcoming();
      }
    } catch (_) {
      // Silently ignore background radio fetch failures.
    } finally {
      _isFetchingRadio = false;
    }
  }

  void _syncQueue() {
    queue.add(_queueTracks.map((t) => t.toMediaItem()).toList());
  }

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: <MediaControl>[
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const <MediaAction>{
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: const <int>[0, 1, 2],
        processingState: const <ProcessingState, AudioProcessingState>{
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[_player.processingState]!,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
        shuffleMode: _shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        repeatMode: _repeatMode,
      ),
    );
  }

  Future<void> disposeHandler() async {
    await _radioEnabledController.close();
    await _shuffleController.close();
    await _repeatController.close();
    await _errorController.close();
    await _player.dispose();
  }
}
