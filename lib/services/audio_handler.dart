import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'cache_manager.dart';
import 'retry_helper.dart';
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
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPlayer _player = AudioPlayer(
    audioPipeline: AudioPipeline(
      androidAudioEffects: <AndroidAudioEffect>[
        _equalizer,
        _loudnessEnhancer,
      ],
    ),
  );

  final List<Track> _queueTracks = <Track>[];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  AudioServiceRepeatMode _repeatMode = AudioServiceRepeatMode.none;
  bool _radioEnabled;
  bool _isFetchingRadio = false;
  bool _isRecovering = false;
  int _retryCount = 0;
  int _loadGeneration = 0;
  String? _lastResolvedClient;
  final Set<String> _excludedClientsForCurrent = <String>{};

  Timer? _sleepTimer;
  Duration? _sleepRemaining;
  bool _sleepAtEndOfTrack = false;

  final _radioEnabledController = StreamController<bool>.broadcast();
  final _shuffleController = StreamController<bool>.broadcast();
  final _repeatController =
      StreamController<AudioServiceRepeatMode>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _statusController = StreamController<String?>.broadcast();
  final _sleepTimerController = StreamController<Duration?>.broadcast();
  final List<String> _diagnosticLogs = <String>[];

  List<String> get diagnosticLogs => List<String>.unmodifiable(_diagnosticLogs);

  void _addLog(String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _diagnosticLogs.add('[$ts] $message');
    if (_diagnosticLogs.length > 40) {
      _diagnosticLogs.removeAt(0);
    }
  }

  Stream<bool> get radioEnabledStream => _radioEnabledController.stream;
  bool get radioEnabled => _radioEnabled;

  Stream<bool> get shuffleEnabledStream => _shuffleController.stream;
  bool get shuffleEnabled => _shuffleEnabled;

  Stream<AudioServiceRepeatMode> get repeatModeStream =>
      _repeatController.stream;
  AudioServiceRepeatMode get repeatMode => _repeatMode;

  Stream<String> get errorStream => _errorController.stream;
  Stream<String?> get statusStream => _statusController.stream;

  Stream<Duration?> get sleepTimerStream => _sleepTimerController.stream;
  Duration? get sleepRemaining => _sleepRemaining;
  bool get sleepAtEndOfTrack => _sleepAtEndOfTrack;

  AndroidEqualizer get equalizer => _equalizer;
  AndroidLoudnessEnhancer get loudnessEnhancer => _loudnessEnhancer;

  static const Map<String, List<double>> eqPresets = <String, List<double>>{
    'Flat': <double>[0.0, 0.0, 0.0, 0.0, 0.0],
    'Bass Boost': <double>[5.5, 3.5, 0.5, 0.0, 1.0],
    'Pop': <double>[-1.0, 2.5, 4.0, 2.0, -1.0],
    'Rock': <double>[4.0, 2.0, -1.0, 2.5, 4.5],
    'Electronic': <double>[4.5, 3.0, 0.0, 2.0, 4.0],
    'Vocal': <double>[-2.0, 0.0, 4.5, 3.5, 0.5],
  };

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  Track? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queueTracks.length)
          ? _queueTracks[_currentIndex]
          : null;

  void _init() {
    _yt.onLog = _addLog;
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object error, StackTrace stackTrace) {
        _addLog('playbackEvent error: $error');
        _handlePlaybackError(error);
      },
    );

    _player.processingStateStream.listen((state) {
      _addLog('processingState -> $state (playing=${_player.playing})');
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

    _player.androidAudioSessionIdStream.listen((sessionId) {
      if (sessionId != null) {
        unawaited(_restoreAudioEffects());
      }
    });

    unawaited(_configureAudioSession());
  }

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      session.interruptionEventStream.listen((event) {
        if (event.begin) {
          if (event.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume(0.3));
          } else {
            unawaited(pause());
          }
        } else {
          if (event.type == AudioInterruptionType.duck) {
            unawaited(_player.setVolume(1.0));
          }
        }
      });
      session.becomingNoisyEventStream.listen((_) {
        unawaited(pause());
      });
    } catch (_) {}
  }

  Future<void> _restoreAudioEffects() async {
    try {
      await _player.setPitch(_storage.pitch);
      await _player.setSpeed(_storage.speed);
      final gain = _storage.loudnessGainDb;
      await _loudnessEnhancer.setEnabled(gain > 0.05);
      await _loudnessEnhancer.setTargetGain(gain);
      await _equalizer.setEnabled(_storage.eqEnabled);
      if (_storage.eqEnabled) {
        await applyEqPreset(_storage.eqPreset);
      }
    } catch (_) {
      // Audio effects are Android-only; ignore if unsupported on host.
    }
  }

  // ---------------------------------------------------------------------------
  // Audio Effects & Sleep Timer
  // ---------------------------------------------------------------------------

  Future<void> setEqEnabled(bool enabled) async {
    await _storage.setEqEnabled(enabled);
    try {
      await _equalizer.setEnabled(enabled);
      if (enabled) {
        await applyEqPreset(_storage.eqPreset);
      }
    } catch (_) {}
  }

  Future<void> applyEqPreset(String presetName) async {
    await _storage.setEqPreset(presetName);
    final gains = eqPresets[presetName];
    if (gains == null) return;
    try {
      final params = await _equalizer.parameters;
      for (var i = 0; i < params.bands.length && i < gains.length; i++) {
        final clamped = gains[i].clamp(params.minDecibels, params.maxDecibels);
        await params.bands[i].setGain(clamped);
      }
    } catch (_) {}
  }

  Future<void> setBandGain(int bandIndex, double gainDb) async {
    try {
      final params = await _equalizer.parameters;
      if (bandIndex >= 0 && bandIndex < params.bands.length) {
        final clamped = gainDb.clamp(params.minDecibels, params.maxDecibels);
        await params.bands[bandIndex].setGain(clamped);
      }
    } catch (_) {}
  }

  Future<void> setLoudnessGain(double gainDb) async {
    await _storage.setLoudnessGainDb(gainDb);
    try {
      await _loudnessEnhancer.setEnabled(gainDb > 0.05);
      await _loudnessEnhancer.setTargetGain(gainDb);
    } catch (_) {}
  }

  Future<void> setPitch(double pitch) async {
    await _storage.setPitch(pitch);
    try {
      await _player.setPitch(pitch);
    } catch (_) {}
  }

  @override
  Future<void> setSpeed(double speed) async {
    await _storage.setSpeed(speed);
    try {
      await _player.setSpeed(speed);
    } catch (_) {}
  }

  void setSleepTimer(Duration? duration, {bool endOfTrack = false}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepAtEndOfTrack = endOfTrack;

    if (endOfTrack) {
      _sleepRemaining = null;
      _sleepTimerController.add(null);
      return;
    }

    if (duration == null || duration <= Duration.zero) {
      _sleepRemaining = null;
      _sleepTimerController.add(null);
      return;
    }

    _sleepRemaining = duration;
    _sleepTimerController.add(_sleepRemaining);

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final current = _sleepRemaining;
      if (current == null || current.inSeconds <= 1) {
        timer.cancel();
        _sleepTimer = null;
        _sleepRemaining = null;
        _sleepTimerController.add(null);
        unawaited(pause());
      } else {
        _sleepRemaining = current - const Duration(seconds: 1);
        _sleepTimerController.add(_sleepRemaining);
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
    bool useDownloadFallback = false,
    Duration? resumePosition,
  }) async {
    final track = currentTrack;
    if (track == null) return;

    final generation = ++_loadGeneration;
    if (!forceRefresh) {
      _retryCount = 0;
      _excludedClientsForCurrent.clear();
      _lastResolvedClient = null;
    }

    mediaItem.add(track.toMediaItem());
    _statusController.add('Resolving stream...');
    _addLog('Loading "${track.title}" (${track.id}) fallback=$useDownloadFallback');
    _broadcastState(_player.playbackEvent);

    try {
      final cacheFile = await AudioCacheManager.getCacheFileForTrack(track.id);
      if (generation != _loadGeneration) return;

      if (forceRefresh) {
        await _deleteCacheFiles(cacheFile);
      }

      final AudioSource source;
      if (!forceRefresh &&
          await cacheFile.exists() &&
          await cacheFile.length() > 16384) {
        source = AudioSource.file(cacheFile.path);
      } else {
        final resolved = await _yt.getAudioStream(
          track.id,
          forceRefresh: forceRefresh,
          excludedClients: _excludedClientsForCurrent,
        );
        if (generation != _loadGeneration) return;
        _lastResolvedClient = resolved.clientLabel;

        if (useDownloadFallback) {
          _statusController.add('Buffering audio stream...');
          _addLog('Downloading stream (${resolved.clientLabel}) to cache...');
          await _yt
              .downloadStreamToFile(resolved, cacheFile)
              .timeout(const Duration(seconds: 25));
          if (generation != _loadGeneration) return;
          _addLog('Downloaded ${await cacheFile.length()} bytes');
          source = AudioSource.file(cacheFile.path);
        } else {
          _statusController.add('Connecting...');
          _addLog(
            'Setting URI source (${resolved.clientLabel}, headers=${resolved.headers.keys.toList()})',
          );
          source = AudioSource.uri(
            resolved.url,
            headers: resolved.headers.isEmpty ? null : resolved.headers,
          );
        }
      }

      await _player.setVolume(1.0);

      final dur = await _player
          .setAudioSource(
            source,
            initialPosition: resumePosition ?? Duration.zero,
          )
          .timeout(const Duration(seconds: 12));
      if (generation != _loadGeneration) return;
      _addLog('setAudioSource ready (dur=$dur)');

      _statusController.add(null);
      unawaited(_player.play());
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
      _addLog('_loadAndPlayCurrent catch: $e');
      await _handlePlaybackError(e);
    }
  }

  Future<void> _deleteCacheFiles(File cacheFile) async {
    try {
      if (await cacheFile.exists()) {
        await cacheFile.delete();
      }
      final mimeFile = File('${cacheFile.path}.mime');
      if (await mimeFile.exists()) {
        await mimeFile.delete();
      }
      final partFile = File('${cacheFile.path}.part');
      if (await partFile.exists()) {
        await partFile.delete();
      }
    } catch (_) {}
  }

  Future<void> _handlePlaybackError(Object error) async {
    if (_isRecovering || currentTrack == null) return;
    if (_lastResolvedClient != null) {
      _excludedClientsForCurrent.add(_lastResolvedClient!);
      _addLog('Excluding failed client: $_lastResolvedClient');
    }

    if (_retryCount >= 3) {
      final summary = friendlyErrorMessage(error);
      _statusController.add('Error: $summary');
      _errorController.add('Playback failed ($summary): ${currentTrack!.title}');
      return;
    }

    _isRecovering = true;
    _retryCount++;
    try {
      final resumePos = _player.position;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _loadAndPlayCurrent(
        forceRefresh: true,
        // Try other clients via URI streaming first; fall back to file download last.
        useDownloadFallback: _retryCount >= 3,
        resumePosition: resumePos > Duration.zero ? resumePos : null,
      );
    } finally {
      _isRecovering = false;
    }
  }

  void _onTrackCompleted() {
    if (_sleepAtEndOfTrack) {
      _sleepAtEndOfTrack = false;
      _sleepTimerController.add(null);
      unawaited(pause());
      return;
    }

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
    _sleepTimer?.cancel();
    await _sleepTimerController.close();
    await _statusController.close();
    await _radioEnabledController.close();
    await _shuffleController.close();
    await _repeatController.close();
    await _errorController.close();
    await _player.dispose();
  }
}
