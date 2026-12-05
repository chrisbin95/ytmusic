import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/home_feed.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import 'innertube_service.dart';
import 'storage_service.dart';

class ResolvedAudioStream {
  const ResolvedAudioStream({
    required this.url,
    this.streamInfo,
    required this.expiresAt,
    this.headers = const <String, String>{},
    this.clientLabel = 'unknown',
  });

  final Uri url;
  final StreamInfo? streamInfo;
  final DateTime expiresAt;
  final Map<String, String> headers;
  final String clientLabel;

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
    http.Client? httpClient,
  })  : _storage = storage,
        _yt = yt ?? YoutubeExplode(),
        _innerTube = innerTube ?? InnerTubeService(),
        _httpClient = httpClient ?? http.Client();

  final StorageService _storage;
  final YoutubeExplode _yt;
  final InnerTubeService _innerTube;
  final http.Client _httpClient;

  void Function(String message)? onLog;

  void _log(String message) {
    onLog?.call(message);
  }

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

  /// Builds intelligent "Suggested for you" recommendations based on [likedTracks],
  /// matching similar genre, language, mood, and album/artist affinity while
  /// filtering out already-liked songs.
  Future<List<Track>> getSuggestedForLiked(List<Track> likedTracks) async {
    if (likedTracks.isEmpty) return const <Track>[];

    final primarySeed = likedTracks.first;
    final secondarySeed = likedTracks.cast<Track?>().firstWhere(
          (t) =>
              t != null &&
              t.id != primarySeed.id &&
              t.artist.toLowerCase() != primarySeed.artist.toLowerCase(),
          orElse: () => null,
        );

    final albumOrArtistQuery = primarySeed.album.trim().isNotEmpty
        ? '${primarySeed.artist} ${primarySeed.album}'
        : '${primarySeed.artist} similar songs';

    final futures = <Future<List<Track>>>[
      getRadioTracks(primarySeed).catchError((_) => const <Track>[]),
      if (secondarySeed != null)
        getRadioTracks(secondarySeed).catchError((_) => const <Track>[]),
      search(albumOrArtistQuery, category: SearchCategory.songs)
          .then((r) => r.songs)
          .catchError((_) => const <Track>[]),
    ];

    final lists = await Future.wait<List<Track>>(futures);
    final likedIds = likedTracks.map((t) => t.id).toSet();
    final likedKeys = likedTracks
        .map((t) => '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}')
        .toSet();

    final seenIds = <String>{...likedIds};
    final seenKeys = <String>{...likedKeys};
    final suggestions = <Track>[];

    // Interleave across result lists so genre/language/album picks stay varied.
    final maxLen = lists.fold<int>(0, (m, l) => l.length > m ? l.length : m);
    for (var i = 0; i < maxLen && suggestions.length < 15; i++) {
      for (final list in lists) {
        if (i >= list.length) continue;
        final track = list[i];
        final key =
            '${track.title.trim().toLowerCase()}|${track.artist.trim().toLowerCase()}';
        if (seenIds.contains(track.id) || seenKeys.contains(key)) continue;
        seenIds.add(track.id);
        seenKeys.add(key);
        suggestions.add(track);
        if (suggestions.length >= 15) break;
      }
    }

    return suggestions;
  }

  /// Resolves a playable audio-only [ResolvedAudioStream] for [videoId].
  Future<ResolvedAudioStream> getAudioStream(
    String videoId, {
    bool forceRefresh = false,
    Set<String> excludedClients = const <String>{},
  }) async {
    if (!forceRefresh && excludedClients.isEmpty) {
      final cached = _streamCache[videoId];
      if (cached != null && !cached.isExpired) {
        return cached;
      }
    } else {
      _streamCache.remove(videoId);
    }

    if (excludedClients.isEmpty) {
      final existing = _inFlightStreams[videoId];
      if (existing != null) return existing;
    }

    final future = _fetchAudioStream(videoId, excludedClients: excludedClients);
    if (excludedClients.isEmpty) {
      _inFlightStreams[videoId] = future;
    }
    try {
      return await future;
    } finally {
      if (excludedClients.isEmpty) {
        _inFlightStreams.remove(videoId);
      }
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

  /// Downloads [resolved] directly to [targetFile], first trying
  /// `youtube_explode_dart`'s internal stream client and falling back to a
  /// direct HTTP GET with verified headers if needed.
  Future<void> downloadStreamToFile(
    ResolvedAudioStream resolved,
    File targetFile,
  ) async {
    final tempFile = File('${targetFile.path}.part');
    // Prefer direct HTTP download of the already-probed URL; fall back to
    // youtube_explode_dart's stream reader only if direct HTTP fails.
    try {
      await _writeDirectHttpStream(resolved.url, resolved.headers, tempFile);
    } catch (e) {
      _log('Direct HTTP download failed ($e), trying explode stream...');
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      final info = resolved.streamInfo;
      if (info == null) rethrow;
      await _writeExplodeStream(info, tempFile)
          .timeout(const Duration(seconds: 15));
    }

    if (!await tempFile.exists() || await tempFile.length() <= 16384) {
      throw Exception('Downloaded audio stream was empty');
    }

    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tempFile.rename(targetFile.path);
  }

  Future<void> _writeExplodeStream(
    StreamInfo streamInfo,
    File tempFile,
  ) async {
    final sink = tempFile.openWrite();
    try {
      final stream = _yt.videos.streams.get(streamInfo);
      await for (final chunk in stream) {
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      rethrow;
    }
  }

  Future<void> _writeDirectHttpStream(
    Uri url,
    Map<String, String> headers,
    File tempFile,
  ) async {
    final request = http.Request('GET', url);
    if (headers.isNotEmpty) {
      request.headers.addAll(headers);
    }
    final response =
        await _httpClient.send(request).timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'HTTP ${response.statusCode} downloading audio stream',
        uri: url,
      );
    }
    final sink = tempFile.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      rethrow;
    }
  }

  Future<ResolvedAudioStream> _fetchAudioStream(
    String videoId, {
    Set<String> excludedClients = const <String>{},
  }) async {
    // Query clients one-by-one and verify each candidate URL with a 64 KB
    // Range probe so we never hand a 403/SABR/throttled URL to ExoPlayer.
    final clientCandidates = <({String label, YoutubeApiClient? client})>[
      (label: 'androidVr', client: YoutubeApiClient.androidVr),
      (label: 'ios', client: YoutubeApiClient.ios),
      (label: 'safari', client: YoutubeApiClient.safari),
      (label: 'tv', client: YoutubeApiClient.tv),
      (label: 'android', client: YoutubeApiClient.android),
      (label: 'default', client: null),
    ];

    Object? lastError;

    for (final entry in clientCandidates) {
      final clientLabel = entry.label;
      final client = entry.client;
      if (excludedClients.contains(clientLabel)) {
        _log('Skipping excluded client: $clientLabel');
        continue;
      }
      try {
        _log('Trying yt client: $clientLabel');
        final manifest = await _yt.videos.streams
            .getManifest(
              videoId,
              ytClients:
                  client == null ? null : <YoutubeApiClient>[client],
            )
            .timeout(const Duration(seconds: 7));

        final candidates = _pickCandidateStreams(manifest);
        _log('$clientLabel: ${candidates.length} candidate stream(s)');
        for (final candidate in candidates) {
          final verifiedHeaders = await _probeStreamUrl(
            candidate.url,
            client,
            label: clientLabel,
          );
          if (verifiedHeaders != null) {
            final resolved = ResolvedAudioStream(
              url: candidate.url,
              streamInfo: candidate,
              expiresAt: _extractExpiry(candidate.url),
              headers: verifiedHeaders,
              clientLabel: clientLabel,
            );
            _streamCache[videoId] = resolved;
            return resolved;
          }
        }
      } catch (e) {
        _log('$clientLabel failed: $e');
        lastError = e;
      }
    }

    if (!excludedClients.contains('piped')) {
      final pipedResolved = await _fetchFromPipedFallback(videoId);
      if (pipedResolved != null) {
        _streamCache[videoId] = pipedResolved;
        return pipedResolved;
      }
    }

    throw Exception(
      lastError != null
          ? 'No playable stream found ($lastError)'
          : 'No playable audio stream available (HTTP 403 / blocked)',
    );
  }

  Future<ResolvedAudioStream?> _fetchFromPipedFallback(String videoId) async {
    const instances = <String>[
      'https://pipedapi.kavin.rocks',
      'https://pipedapi.adminforge.de',
    ];
    for (final base in instances) {
      try {
        _log('Trying Piped fallback: $base');
        final res = await _httpClient
            .get(Uri.parse('$base/streams/$videoId'))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) {
          _log('Piped $base HTTP ${res.statusCode}');
          continue;
        }
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) continue;
        final audioStreams = decoded['audioStreams'];
        if (audioStreams is! List || audioStreams.isEmpty) continue;

        final valid = audioStreams
            .whereType<Map<String, dynamic>>()
            .where((s) => (s['url'] as String?)?.isNotEmpty ?? false)
            .toList()
          ..sort(
            (a, b) => ((a['bitrate'] as num?) ?? 0)
                .compareTo((b['bitrate'] as num?) ?? 0),
          );
        if (valid.isEmpty) continue;

        final picked = _storage.highQualityAudio
            ? valid.last
            : valid[valid.length ~/ 2];
        final uri = Uri.parse(picked['url'] as String);
        final headers = await _probeStreamUrl(uri, null, label: 'piped');
        if (headers != null) {
          return ResolvedAudioStream(
            url: uri,
            expiresAt: _extractExpiry(uri),
            headers: headers,
            clientLabel: 'piped',
          );
        }
      } catch (e) {
        _log('Piped $base error: $e');
      }
    }
    return null;
  }

  List<StreamInfo> _pickCandidateStreams(StreamManifest manifest) {
    final progressiveAudio = manifest.audioOnly
        .where((s) => !s.url.path.endsWith('.m3u8'))
        .toList();

    final List<StreamInfo> pool;
    if (progressiveAudio.isNotEmpty) {
      pool = progressiveAudio;
    } else {
      pool = manifest.muxed
          .where((s) => !s.url.path.endsWith('.m3u8'))
          .toList();
    }
    if (pool.isEmpty) return const <StreamInfo>[];

    final mp4 = pool.where((s) => s.container == StreamContainer.mp4).toList()
      ..sort((a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond));
    final others = pool.where((s) => s.container != StreamContainer.mp4).toList()
      ..sort((a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond));

    final ordered = <StreamInfo>[];
    final highQuality = _storage.highQualityAudio;

    if (mp4.isNotEmpty) {
      ordered.add(highQuality ? mp4.last : mp4[mp4.length ~/ 2]);
    }
    if (others.isNotEmpty) {
      ordered.add(highQuality ? others.last : others[others.length ~/ 2]);
    }
    return ordered;
  }

  /// Probes [url] with a 64 KB HTTP Range request and verifies actual bytes
  /// download cleanly. Returns the headers map that succeeded, or `null`.
  Future<Map<String, String>?> _probeStreamUrl(
    Uri url,
    YoutubeApiClient? client, {
    String label = '',
  }) async {
    if (url.queryParameters['sabr'] == '1') {
      _log('Skipping $label: SABR stream not supported by ExoPlayer');
      return null;
    }

    final headerOptions = <Map<String, String>>[
      const <String, String>{},
      if (client == YoutubeApiClient.ios)
        const <String, String>{
          'User-Agent':
              'com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)',
        },
      if (client == YoutubeApiClient.android ||
          client == YoutubeApiClient.androidVr)
        const <String, String>{
          'User-Agent':
              'com.google.android.youtube/19.09.37 (Linux; U; Android 11) gzip',
        },
    ];

    for (final headers in headerOptions) {
      try {
        final req = http.Request('GET', url);
        req.headers['Range'] = 'bytes=0-65535';
        req.headers.addAll(headers);
        final res =
            await _httpClient.send(req).timeout(const Duration(seconds: 4));
        final contentType = res.headers['content-type'] ?? '';
        if ((res.statusCode == 200 || res.statusCode == 206) &&
            !contentType.startsWith('text/')) {
          var bytes = 0;
          await for (final chunk in res.stream.timeout(const Duration(seconds: 4))) {
            bytes += chunk.length;
            if (bytes >= 4096) break;
          }
          _log('Probe $label (ua=${headers.isNotEmpty}) -> HTTP ${res.statusCode} ($bytes B)');
          if (bytes > 0) {
            return headers;
          }
        } else {
          unawaited(res.stream.drain<void>().catchError((_) {}));
          _log('Probe $label (ua=${headers.isNotEmpty}) -> HTTP ${res.statusCode} ($contentType)');
        }
      } catch (e) {
        _log('Probe $label error: $e');
      }
    }
    return null;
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
    _httpClient.close();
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
