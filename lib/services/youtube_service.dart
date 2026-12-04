import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/search_result.dart';
import '../models/track.dart';
import 'innertube_service.dart';
import 'storage_service.dart';

class _CachedStreamUrl {
  const _CachedStreamUrl({
    required this.url,
    required this.expiresAt,
  });

  final Uri url;
  final DateTime expiresAt;

  bool get isExpired =>
      DateTime.now().isAfter(expiresAt.subtract(const Duration(minutes: 5)));
}

/// Facade combining YouTube Music InnerTube discovery with `youtube_explode_dart`
/// audio stream extraction, automatic URL expiry tracking, and fallback search.
class YouTubeService {
  YouTubeService({
    required StorageService storage,
    YoutubeExplode? yt,
    InnerTubeService? innerTube,
  })  : _storage = storage,
        _yt = yt ?? YoutubeExplode(),
        _innerTube = innerTube ?? InnerTubeService();

  final StorageService _storage;
  final YoutubeExplode _yt;
  final InnerTubeService _innerTube;

  final Map<String, _CachedStreamUrl> _streamCache = <String, _CachedStreamUrl>{};
  final Map<String, Future<Uri>> _inFlightStreams = <String, Future<Uri>>{};

  /// Searches YouTube Music (Songs, Albums, Artists) with fallback to
  /// `youtube_explode_dart` video search if InnerTube is unavailable.
  Future<SearchResults> search(
    String query, {
    SearchCategory category = SearchCategory.all,
  }) async {
    try {
      final results = await _innerTube.search(query, category: category);
      if (!results.isEmpty) return results;
    } catch (_) {
      // Fall back to youtube_explode_dart search below.
    }

    final searchList = await _yt.search.search(query);
    final rawPayload = searchList
        .take(25)
        .map(
          (v) => <String, dynamic>{
            'id': v.id.value,
            'title': v.title,
            'author': v.author,
            'thumbLow': v.thumbnails.lowResUrl,
            'thumbHigh': v.thumbnails.highResUrl,
            'durationMs': (v.duration ?? Duration.zero).inMilliseconds,
          },
        )
        .toList();

    final tracks = await compute(_normalizeExplodeVideos, rawPayload);
    return SearchResults(songs: tracks);
  }

  /// Fetches related/recommended tracks for "Start Radio" mode.
  Future<List<Track>> getRadioTracks(Track seedTrack) async {
    try {
      final radio = await _innerTube.getRadioQueue(seedTrack.id);
      final filtered = radio.where((t) => t.id != seedTrack.id).toList();
      if (filtered.isNotEmpty) return filtered;
    } catch (_) {
      // Fall back to youtube_explode_dart related videos.
    }

    try {
      final video = await _yt.videos.get(seedTrack.id);
      final related = await _yt.videos.getRelatedVideos(video);
      if (related == null || related.isEmpty) return const <Track>[];

      final rawPayload = related
          .take(20)
          .map(
            (v) => <String, dynamic>{
              'id': v.id.value,
              'title': v.title,
              'author': v.author,
              'thumbLow': v.thumbnails.lowResUrl,
              'thumbHigh': v.thumbnails.highResUrl,
              'durationMs': (v.duration ?? Duration.zero).inMilliseconds,
            },
          )
          .toList();
      return await compute(_normalizeExplodeVideos, rawPayload);
    } catch (_) {
      return const <Track>[];
    }
  }

  /// Resolves a playable audio-only stream [Uri] for [videoId].
  /// Uses an in-memory cache with automatic expiration detection and
  /// deduplicates concurrent requests for the same [videoId].
  Future<Uri> getAudioStreamUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _streamCache[videoId];
      if (cached != null && !cached.isExpired) {
        return cached.url;
      }
    } else {
      _streamCache.remove(videoId);
    }

    final existing = _inFlightStreams[videoId];
    if (existing != null) return existing;

    final future = _fetchAudioStreamUrl(videoId);
    _inFlightStreams[videoId] = future;
    try {
      return await future;
    } finally {
      _inFlightStreams.remove(videoId);
    }
  }

  Future<Uri> _fetchAudioStreamUrl(String videoId) async {
    final manifest = await _yt.videos.streamsClient.getManifest(videoId);
    final audioStreams = manifest.audioOnly.toList();
    if (audioStreams.isEmpty) {
      throw Exception('No audio-only streams available for $videoId');
    }

    audioStreams.sort(
      (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
    );

    final highQuality = _storage.highQualityAudio;
    final selected = highQuality
        ? audioStreams.last
        : audioStreams[audioStreams.length ~/ 2];

    final url = selected.url;
    final expiresAt = _extractExpiry(url);
    _streamCache[videoId] = _CachedStreamUrl(url: url, expiresAt: expiresAt);
    return url;
  }

  DateTime _extractExpiry(Uri url) {
    final expireParam = url.queryParameters['expire'];
    if (expireParam != null) {
      final epochSeconds = int.tryParse(expireParam);
      if (epochSeconds != null) {
        return DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
      }
    }
    return DateTime.now().add(const Duration(hours: 4));
  }

  void dispose() {
    _yt.close();
    _innerTube.dispose();
  }
}

List<Track> _normalizeExplodeVideos(List<Map<String, dynamic>> rawList) {
  return rawList
      .map(
        (m) => Track(
          id: m['id'] as String? ?? '',
          title: m['title'] as String? ?? 'Unknown Track',
          artist: m['author'] as String? ?? 'Unknown Artist',
          thumbnailUrl: m['thumbLow'] as String? ?? '',
          highResThumbnailUrl: m['thumbHigh'] as String?,
          duration: Duration(milliseconds: m['durationMs'] as int? ?? 0),
        ),
      )
      .where((t) => t.id.isNotEmpty)
      .toList();
}
