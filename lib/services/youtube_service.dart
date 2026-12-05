import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/home_feed.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import 'innertube_service.dart';
import 'retry_helper.dart';
import 'storage_service.dart';

class ResolvedAudioStream {
  const ResolvedAudioStream({
    required this.url,
    required this.streamInfo,
    required this.expiresAt,
  });

  final Uri url;
  final AudioOnlyStreamInfo streamInfo;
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

  final Map<String, ResolvedAudioStream> _streamCache =
      <String, ResolvedAudioStream>{};
  final Map<String, Future<ResolvedAudioStream>> _inFlightStreams =
      <String, Future<ResolvedAudioStream>>{};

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

  /// Builds a rich Discover home feed with Quick Picks, Latest Hits,
  /// New & Now Hits, Made For You, and InnerTube home shelves.
  Future<HomeFeedData> getHomeFeed({
    Track? seedTrack,
    String? recentQuery,
  }) async {
    final browseFuture = _innerTube
        .browseHomeFeed()
        .catchError((_) => const <HomeFeedSection>[]);

    final quickPicksFuture = search(
      'trending music hits',
      category: SearchCategory.songs,
    ).then((r) => r.songs).catchError((_) => const <Track>[]);

    final latestHitsFuture = search(
      'latest top hits 2026',
      category: SearchCategory.songs,
    ).then((r) => r.songs).catchError((_) => const <Track>[]);

    final newAndNowFuture = search(
      'new music releases hits',
      category: SearchCategory.songs,
    ).then((r) => r.songs).catchError((_) => const <Track>[]);

    final Future<List<Track>> madeForYouFuture;
    if (seedTrack != null) {
      madeForYouFuture = getRadioTracks(seedTrack);
    } else if (recentQuery != null && recentQuery.trim().isNotEmpty) {
      madeForYouFuture = search(
        recentQuery,
        category: SearchCategory.songs,
      ).then((r) => r.songs).catchError((_) => const <Track>[]);
    } else {
      madeForYouFuture = search(
        'chill pop vibes mix',
        category: SearchCategory.songs,
      ).then((r) => r.songs).catchError((_) => const <Track>[]);
    }

    final results = await Future.wait<dynamic>(<Future<dynamic>>[
      browseFuture,
      quickPicksFuture,
      latestHitsFuture,
      newAndNowFuture,
      madeForYouFuture,
    ]);

    final browseSections = results[0] as List<HomeFeedSection>;
    final quickPicks = results[1] as List<Track>;
    final latestHits = results[2] as List<Track>;
    final newAndNow = results[3] as List<Track>;
    final madeForYou = results[4] as List<Track>;

    final data = HomeFeedData(
      quickPicks: quickPicks.take(12).toList(),
      latestHits: latestHits.take(12).toList(),
      newAndNow: newAndNow.take(12).toList(),
      madeForYou: madeForYou.take(12).toList(),
      extraSections: browseSections.take(4).toList(),
    );

    if (data.isEmpty) {
      throw Exception('Unable to load discovery feed. Check your connection.');
    }
    return data;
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

  /// Resolves a playable audio-only [ResolvedAudioStream] for [videoId].
  Future<ResolvedAudioStream> getAudioStream(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _streamCache[videoId];
      if (cached != null && !cached.isExpired) {
        return cached;
      }
    } else {
      _streamCache.remove(videoId);
    }

    final existing = _inFlightStreams[videoId];
    if (existing != null) return existing;

    final future = _fetchAudioStream(videoId);
    _inFlightStreams[videoId] = future;
    try {
      return await future;
    } finally {
      _inFlightStreams.remove(videoId);
    }
  }

  /// Convenience wrapper returning just the stream [Uri].
  Future<Uri> getAudioStreamUrl(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final resolved = await getAudioStream(videoId, forceRefresh: forceRefresh);
    return resolved.url;
  }

  /// Downloads [streamInfo] directly via `youtube_explode_dart`'s internal
  /// HTTP client to [targetFile], bypassing ExoPlayer header/403 issues.
  Future<void> downloadStreamToFile(
    AudioOnlyStreamInfo streamInfo,
    File targetFile,
  ) async {
    final tempFile = File('${targetFile.path}.part');
    final sink = tempFile.openWrite();
    try {
      final stream = _yt.videos.streams.get(streamInfo);
      await for (final chunk in stream) {
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await tempFile.rename(targetFile.path);
    } catch (e) {
      await sink.close();
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<ResolvedAudioStream> _fetchAudioStream(String videoId) async {
    StreamManifest manifest;
    try {
      manifest = await withRetry(
        () => _yt.videos.streams.getManifest(
          videoId,
          ytClients: <YoutubeApiClient>[
            YoutubeApiClient.ios,
            YoutubeApiClient.androidVr,
          ],
        ),
      );
    } catch (_) {
      manifest = await withRetry(
        () => _yt.videos.streams.getManifest(videoId),
      );
    }

    final allAudio = manifest.audioOnly
        .where((s) => !s.url.path.endsWith('.m3u8'))
        .toList();
    if (allAudio.isEmpty) {
      throw Exception('No progressive audio streams available for $videoId');
    }

    // Prefer MP4/AAC streams for universal Android ExoPlayer & Bluetooth compatibility.
    final mp4Audio =
        allAudio.where((s) => s.container == StreamContainer.mp4).toList();
    final audioStreams = mp4Audio.isNotEmpty ? mp4Audio : allAudio;

    audioStreams.sort(
      (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond),
    );

    final highQuality = _storage.highQualityAudio;
    final selected = highQuality
        ? audioStreams.last
        : audioStreams[audioStreams.length ~/ 2];

    final url = selected.url;
    final expiresAt = _extractExpiry(url);
    final resolved = ResolvedAudioStream(
      url: url,
      streamInfo: selected,
      expiresAt: expiresAt,
    );
    _streamCache[videoId] = resolved;
    return resolved;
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
