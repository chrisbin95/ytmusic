import '../../models/home_feed.dart';
import '../../models/search_result.dart';
import '../../models/track.dart';

/// Supported media source identities.
enum MediaProviderId {
  audius('audius', 'Audius'),
  youtube('youtube', 'YouTube'),
  local('local', 'Local Device');

  const MediaProviderId(this.id, this.label);
  final String id;
  final String label;

  static MediaProviderId fromId(String? raw) {
    return switch (raw) {
      'youtube' => MediaProviderId.youtube,
      'local' => MediaProviderId.local,
      _ => MediaProviderId.audius,
    };
  }
}

/// Explicit playback capabilities for a [MediaProviderId].
class PlaybackCapabilities {
  const PlaybackCapabilities({
    required this.supportsBackgroundAudio,
    required this.supportsAudioEffects,
    required this.requiresVisiblePlayer,
  });

  final bool supportsBackgroundAudio;
  final bool supportsAudioEffects;
  final bool requiresVisiblePlayer;

  static const PlaybackCapabilities audius = PlaybackCapabilities(
    supportsBackgroundAudio: true,
    supportsAudioEffects: true,
    requiresVisiblePlayer: false,
  );

  static const PlaybackCapabilities youtubeEmbedded = PlaybackCapabilities(
    supportsBackgroundAudio: false,
    supportsAudioEffects: false,
    requiresVisiblePlayer: true,
  );
}

/// Cooperative cancellation token for async resolution, validation, and retries.
class CancellationToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = <void Function()>[];

  bool get isCancelled => _isCancelled;
  int get listenerCount => _listeners.length;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void throwIfCancelled() {
    if (_isCancelled) {
      throw const StreamResolutionException(
        kind: StreamFailureKind.cancelled,
        message: 'Operation cancelled',
      );
    }
  }
}

/// Classification of stream resolution and HTTP validation failures.
enum StreamFailureKind {
  unauthorized,
  forbidden,
  unavailable,
  rateLimited,
  rangeNotSatisfiable,
  serverError,
  invalidUri,
  unsupportedFormat,
  network,
  timeout,
  cancelled,
}

/// Typed failure surfaced by [StreamResolver] and [HttpStreamValidator]
/// without leaking sensitive URLs, signatures, or credentials.
class StreamResolutionException implements Exception {
  const StreamResolutionException({
    required this.kind,
    required this.message,
    this.statusCode,
    this.retryAfter,
  });

  final StreamFailureKind kind;
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  bool get isTransient => switch (kind) {
        StreamFailureKind.rateLimited ||
        StreamFailureKind.serverError ||
        StreamFailureKind.network ||
        StreamFailureKind.timeout =>
          true,
        StreamFailureKind.unauthorized ||
        StreamFailureKind.forbidden ||
        StreamFailureKind.unavailable ||
        StreamFailureKind.rangeNotSatisfiable ||
        StreamFailureKind.invalidUri ||
        StreamFailureKind.unsupportedFormat ||
        StreamFailureKind.cancelled =>
          false,
      };

  @override
  String toString() {
    final code = statusCode != null ? ' (HTTP $statusCode)' : '';
    return 'StreamResolutionException[$kind$code]: $message';
  }
}

/// Immutable, validated audio stream ready for playback by `just_audio`.
class ValidatedAudioSource {
  const ValidatedAudioSource({
    required this.url,
    required this.mimeType,
    this.codec,
    this.contentLength,
    required this.supportsRange,
    this.expiresAt,
    this.headers = const <String, String>{},
  });

  final Uri url;
  final String mimeType;
  final String? codec;
  final int? contentLength;
  final bool supportsRange;
  final DateTime? expiresAt;
  final Map<String, String> headers;

  bool get isExpired {
    final expiry = expiresAt;
    if (expiry == null) return false;
    return DateTime.now().isAfter(expiry.subtract(const Duration(minutes: 2)));
  }
}

/// Provider-independent contract for home discovery, trending, and track
/// recommendations.
abstract interface class MediaCatalogProvider {
  Future<HomeFeedData> getHomeFeed({
    Track? seedTrack,
    String? recentQuery,
  });

  Future<List<Track>> getTrending({int limit = 20});

  Future<List<Track>> getSuggestedForLiked(List<Track> likedTracks);

  Future<List<Track>> getRelatedTracks(Track seedTrack);
}

/// Provider-independent contract for searching tracks, albums, and artists.
abstract interface class MediaSearchProvider {
  Future<SearchResults> search(
    String query, {
    SearchCategory category = SearchCategory.all,
  });
}

/// Provider-independent contract for resolving and validating a playable
/// [ValidatedAudioSource] from a provider-specific track identifier.
abstract interface class StreamResolver {
  Future<ValidatedAudioSource> resolveStream(
    String trackId, {
    bool forceRefresh = false,
    CancellationToken? cancellationToken,
  });
}
