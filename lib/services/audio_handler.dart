import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import 'cache_manager.dart';
import 'media/media_contracts.dart';
import 'retry_helper.dart';
import 'storage_service.dart';

/// Background audio service handler backed by `just_audio` (ExoPlayer) for
/// direct HTTPS streaming, signed-URL expiry refresh, pre-resolution, and
/// Bluetooth AVRCP / lock-screen media controls.
class YTMusicAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  YTMusicAudioHandler({
    required MediaCatalogProvider catalogProvider,
    required StreamResolver streamResolver,
    required StorageService storage,
    void Function(void Function(String message) logger)? bindProviderLog,
  })  : _catalog = catalogProvider,
        _resolver = streamResolver,
        _storage = storage,
        _radioEnabled = storage.radioAutoQueue {
    bindProviderLog?.call(_addLog);
    _init();
  }

  final MediaCatalogProvider _catalog;
  final StreamResolver _resolver;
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
  CancellationToken? _activeLoadToken;
  String? _activeStatus;
  bool _refreshedForCurrent = false;
  Stopwatch? _loadStopwatch;
  bool _loggedConfirmedPlayback = false;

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
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  List<String> get diagnosticLogs => List<String>.unmodifiable(_diagnosticLogs);

  void _addLog(String message) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    final sanitized =
        message.replaceAll(RegExp(r'https?://[^\s]+'), '[redacted-url]');
    _diagnosticLogs.add('[$ts] $sanitized');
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

  bool get isPlaybackConfirmed =>
      _player.playing &&
      _player.processingState == ProcessingState.ready &&
      _player.position > Duration.zero;

  Track? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queueTracks.length)
          ? _queueTracks[_currentIndex]
          : null;

  void _setStatus(String? status) {
    if (_activeStatus == status) return;
    _activeStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  void _init() {
    _subscriptions.add(
      _player.playbackEventStream.listen(
        _broadcastState,
        onError: (Object error, StackTrace stackTrace) {
          _addLog('playbackEvent error: $error');
          _handlePlaybackError(error);
        },
      ),
    );

    _subscriptions.add(
      _player.processingStateStream.listen((state) {
        _addLog('processingState -> $state (playing=${_player.playing})');
        if (state == ProcessingState.completed) {
          _onTrackCompleted();
        }
      }),
    );

    _subscriptions.add(
      _player.positionStream.listen((pos) {
        if (_player.playing &&
            _player.processingState == ProcessingState.ready &&
            pos > Duration.zero) {
          if (!_loggedConfirmedPlayback) {
            _loggedConfirmedPlayback = true;
            final elapsed = _loadStopwatch?.elapsedMilliseconds;
            if (elapsed != null) {
              _addLog('Confirmed playback progression in ${elapsed}ms');
            }
          }
          _setStatus(null);
        }
      }),
    );

    _subscriptions.add(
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
      }),
    );

    _subscriptions.add(
      _player.androidAudioSessionIdStream.listen((sessionId) {
        if (sessionId != null) {
          unawaited(_restoreAudioEffects());
        }
      }),
    );

    unawaited(_configureAudioSession());
  }

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
      _subscriptions.add(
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
        }),
      );
      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) {
          unawaited(pause());
        }),
      );
    } catch (_) {}
  }

  Future<void> _restoreAudioEffects() async {
    try {
      await _player.setPitch(_storage.pitch);
      await _player.setSpeed(_storage.speed);
      await _applyLoudnessGain(_storage.loudnessGainDb);
      await _equalizer.setEnabled(_storage.eqEnabled);
      if (_storage.eqEnabled) {
        await applyEqPreset(_storage.eqPreset);
      }
    } catch (_) {
      // Audio effects are Android-only; ignore if unsupported on host.
    }
  }

  Future<void> _applyLoudnessGain(double userGainDb) async {
    await _loudnessEnhancer.setEnabled(userGainDb > 0.05);
    await _loudnessEnhancer.setTargetGain(userGainDb > 0.05 ? userGainDb : 0.0);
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
      await _applyLoudnessGain(gainDb);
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
  Future<void> onTaskRemoved() async {
    // Keep ongoing foreground playback alive when swiped away from Recent Apps.
    if (!_player.playing && _player.processingState == ProcessingState.idle) {
      await stop();
    }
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
    _activeLoadToken?.cancel();
    final token = CancellationToken();
    _activeLoadToken = token;

    if (!forceRefresh) {
      _retryCount = 0;
      _refreshedForCurrent = false;
    }
    _loggedConfirmedPlayback = false;
    final sw = Stopwatch()..start();
    _loadStopwatch = sw;

    mediaItem.add(track.toMediaItem());
    _setStatus('Resolving stream...');
    _addLog('Loading "${track.title}" (${track.id}) forceRefresh=$forceRefresh');
    _broadcastState(_player.playbackEvent);

    try {
      final AudioSource source;
      if (track.provider == MediaProviderId.local ||
          track.id.startsWith('local:')) {
        final filePath =
            track.id.startsWith('local:') ? track.id.substring(6) : track.id;
        if (!await File(filePath).exists()) {
          throw const StreamResolutionException(
            kind: StreamFailureKind.unavailable,
            message: 'Local audio file not found on device',
          );
        }
        _setStatus('Loading local file...');
        source = AudioSource.file(filePath);
      } else {
        var resolved = await _resolver.resolveStream(
          track.id,
          forceRefresh: forceRefresh,
          cancellationToken: token,
        );
        if (generation != _loadGeneration || token.isCancelled) return;
        _addLog('Resolved stream in ${sw.elapsedMilliseconds}ms');

        if (resolved.isExpired) {
          _addLog('Resolved URL expired, refreshing...');
          resolved = await _resolver.resolveStream(
            track.id,
            forceRefresh: true,
            cancellationToken: token,
          );
          if (generation != _loadGeneration || token.isCancelled) return;
          _addLog('Refreshed expired stream in ${sw.elapsedMilliseconds}ms');
        }

        _setStatus('Connecting...');
        _addLog(
          'Setting URI source (${resolved.mimeType}, range=${resolved.supportsRange})',
        );
        source = AudioSource.uri(
          resolved.url,
          headers: resolved.headers.isEmpty ? null : resolved.headers,
        );
      }

      final dur = await _player
          .setAudioSource(
            source,
            initialPosition: resumePosition ?? Duration.zero,
          )
          .timeout(const Duration(seconds: 12));
      if (generation != _loadGeneration || token.isCancelled) return;
      _addLog('setAudioSource returned in ${sw.elapsedMilliseconds}ms (dur=$dur)');

      // Restore full volume and audio normalization/EQ before play() starts so
      // the opening seconds of the next track are never ducked or quiet.
      await _player.setVolume(1.0);
      await _restoreAudioEffects();
      if (generation != _loadGeneration || token.isCancelled) return;

      _setStatus('Buffering audio stream...');
      unawaited(_player.play());
      _retryCount = 0;

      // Pre-resolve next track URLs in memory without writing audio files.
      _prebufferUpcoming();
    } on StreamResolutionException catch (e) {
      if (generation != _loadGeneration || e.kind == StreamFailureKind.cancelled) {
        return;
      }
      _addLog('StreamResolutionException: $e');
      await _handlePlaybackError(e);
    } catch (e) {
      if (generation != _loadGeneration || token.isCancelled) return;
      _addLog('_loadAndPlayCurrent catch: $e');
      await _handlePlaybackError(e);
    }
  }

  Future<void> _handlePlaybackError(Object error) async {
    if (_isRecovering || currentTrack == null) return;

    // Legacy YouTube IDs or unavailable tracks fail cleanly without deleting Hive data.
    if (error is StreamResolutionException &&
        (error.kind == StreamFailureKind.unavailable ||
            error.kind == StreamFailureKind.unauthorized ||
            error.kind == StreamFailureKind.unsupportedFormat ||
            error.kind == StreamFailureKind.invalidUri ||
            error.kind == StreamFailureKind.cancelled)) {
      final msg = error.kind == StreamFailureKind.unavailable
          ? 'Track unavailable on Audius'
          : friendlyErrorMessage(error);
      _setStatus('Error: $msg');
      _errorController.add('$msg: ${currentTrack!.title}');
      return;
    }

    // Allow a single signed-URL refresh on 403/expiry or ExoPlayer Source error.
    final isPossibleExpiredUrl = (error is StreamResolutionException &&
            error.kind == StreamFailureKind.forbidden) ||
        error.toString().toLowerCase().contains('source error');

    if (isPossibleExpiredUrl && _refreshedForCurrent) {
      final summary = friendlyErrorMessage(error);
      _setStatus('Error: $summary');
      _errorController.add('Playback failed ($summary): ${currentTrack!.title}');
      return;
    }

    if (!isPossibleExpiredUrl && (!isTransientError(error) || _retryCount >= 2)) {
      final summary = friendlyErrorMessage(error);
      _setStatus('Error: $summary');
      _errorController.add('Playback failed ($summary): ${currentTrack!.title}');
      return;
    }

    _isRecovering = true;
    _retryCount++;
    if (isPossibleExpiredUrl) {
      _refreshedForCurrent = true;
    }
    try {
      final resumePos = _player.position;
      final delay = computeRetryDelay(
        baseDelay: Duration(milliseconds: 300 * _retryCount),
        retryAfter: error is StreamResolutionException ? error.retryAfter : null,
      );
      await Future<void>.delayed(delay);
      await _loadAndPlayCurrent(
        forceRefresh: true,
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
      unawaited(
        _resolver.resolveStream(nextTrack.id).then<void>((_) {}, onError: (_) {}),
      );
    }
    final secondIndex = _currentIndex + 2;
    if (secondIndex < _queueTracks.length) {
      final secondTrack = _queueTracks[secondIndex];
      unawaited(
        _resolver
            .resolveStream(secondTrack.id)
            .then<void>((_) {}, onError: (_) {}),
      );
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
      final related = await _catalog.getRelatedTracks(seedTrack);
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
    _activeLoadToken?.cancel();
    _sleepTimer?.cancel();
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await AudioCacheManager.purgeSessionCache();
    await _sleepTimerController.close();
    await _statusController.close();
    await _radioEnabledController.close();
    await _shuffleController.close();
    await _repeatController.close();
    await _errorController.close();
    await _player.dispose();
  }
}
