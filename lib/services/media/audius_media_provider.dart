import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../models/home_feed.dart';
import '../../models/search_result.dart';
import '../../models/track.dart';
import '../retry_helper.dart';
import 'http_stream_validator.dart';
import 'media_contracts.dart';

/// Metadata retained in-memory for Audius tracks (genre, mood, license)
/// without mutating existing Hive/UI [Track] persistence schemas.
class AudiusTrackMeta {
  const AudiusTrackMeta({
    this.genre = '',
    this.mood = '',
    this.license = '',
  });

  final String genre;
  final String mood;
  final String license;
}

/// Authorized Audius REST API v1 provider implementing [MediaCatalogProvider],
/// [MediaSearchProvider], and [StreamResolver].
class AudiusMediaProvider
    implements MediaCatalogProvider, MediaSearchProvider, StreamResolver {
  AudiusMediaProvider({
    http.Client? client,
    HttpStreamValidator? validator,
    this.baseUrl = 'https://api.audius.co',
    this.appName = 'ytmusic_app',
    this.apiKey = const String.fromEnvironment('AUDIUS_API_KEY'),
  })  : _client = client ?? http.Client(),
        _validator = validator ?? HttpStreamValidator(client: client);

  final http.Client _client;
  final HttpStreamValidator _validator;
  final String baseUrl;
  final String appName;
  final String apiKey;

  final Map<String, ValidatedAudioSource> _streamCache =
      <String, ValidatedAudioSource>{};
  final Map<String, Future<ValidatedAudioSource>> _inFlightStreams =
      <String, Future<ValidatedAudioSource>>{};
  final Map<String, AudiusTrackMeta> _trackMetaCache =
      <String, AudiusTrackMeta>{};

  void Function(String message)? onLog;

  void _log(String message) {
    onLog?.call(message);
  }

  AudiusTrackMeta? getTrackMeta(String trackId) => _trackMetaCache[trackId];

  Uri _buildApiUri(
    String path, [
    Map<String, String> extraQuery = const <String, String>{},
  ]) {
    final base = Uri.parse(baseUrl);
    final query = <String, String>{
      'app_name': appName,
      if (apiKey.trim().isNotEmpty) 'api_key': apiKey.trim(),
      ...extraQuery,
    };
    return base.replace(
      path: '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}$path',
      queryParameters: query,
    );
  }

  Future<dynamic> _getJson(
    Uri uri, {
    CancellationToken? cancellationToken,
  }) async {
    return withRetry<dynamic>(
      () async {
        cancellationToken?.throwIfCancelled();
        final response = await _client
            .get(
              uri,
              headers: const <String, String>{'Accept': 'application/json'},
            )
            .timeout(const Duration(seconds: 10));

        if (response.statusCode != 200) {
          throw HttpStreamValidator.classifyHttpStatus(
            response.statusCode,
            retryAfterHeader: response.headers['retry-after'],
          );
        }

        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded.containsKey('data')) {
          return decoded['data'];
        }
        return decoded;
      },
      cancellationToken: cancellationToken,
    );
  }

  // ---------------------------------------------------------------------------
  // MediaSearchProvider
  // ---------------------------------------------------------------------------

  @override
  Future<SearchResults> search(
    String query, {
    SearchCategory category = SearchCategory.all,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SearchResults();

    switch (category) {
      case SearchCategory.songs:
        final tracks = await _searchTracks(trimmed);
        return SearchResults(songs: tracks);
      case SearchCategory.albums:
        final albums = await _searchAlbums(trimmed);
        return SearchResults(albums: albums);
      case SearchCategory.artists:
        final artists = await _searchArtists(trimmed);
        return SearchResults(artists: artists);
      case SearchCategory.all:
        final results = await Future.wait<dynamic>(<Future<dynamic>>[
          _searchTracks(trimmed),
          _searchAlbums(trimmed).catchError((_) => const <AlbumSummary>[]),
          _searchArtists(trimmed).catchError((_) => const <ArtistSummary>[]),
        ]);
        return SearchResults(
          songs: results[0] as List<Track>,
          albums: results[1] as List<AlbumSummary>,
          artists: results[2] as List<ArtistSummary>,
        );
    }
  }

  Future<List<Track>> _searchTracks(String query, {int limit = 25}) async {
    final data = await _getJson(
      _buildApiUri('/v1/tracks/search', <String, String>{
        'query': query,
        'limit': '$limit',
      }),
    );
    return _parseTrackList(data);
  }

  Future<List<AlbumSummary>> _searchAlbums(String query, {int limit = 15}) async {
    final data = await _getJson(
      _buildApiUri('/v1/playlists/search', <String, String>{
        'query': query,
        'limit': '$limit',
      }),
    );
    if (data is! List) return const <AlbumSummary>[];

    final albums = <AlbumSummary>[];
    for (final item in data.whereType<Map<String, dynamic>>()) {
      // Distinguish Audius albums from user playlists via `is_album`.
      if (item['is_album'] != true) continue;
      final id = item['id']?.toString() ?? '';
      final title = (item['playlist_name'] as String?)?.trim() ?? '';
      if (id.isEmpty || title.isEmpty) continue;

      final user = item['user'] as Map<String, dynamic>?;
      final artist = (user?['name'] as String?)?.trim() ?? 'Unknown Artist';
      final artwork = _extractArtwork(item['artwork']);
      final releaseDate = item['release_date'] as String? ?? '';
      final year = releaseDate.length >= 4 ? releaseDate.substring(0, 4) : '';

      albums.add(
        AlbumSummary(
          id: id,
          title: title,
          artist: artist,
          thumbnailUrl: artwork.low,
          year: year,
        ),
      );
    }
    return albums;
  }

  Future<List<ArtistSummary>> _searchArtists(
    String query, {
    int limit = 15,
  }) async {
    final data = await _getJson(
      _buildApiUri('/v1/users/search', <String, String>{
        'query': query,
        'limit': '$limit',
      }),
    );
    if (data is! List) return const <ArtistSummary>[];

    final artists = <ArtistSummary>[];
    for (final item in data.whereType<Map<String, dynamic>>()) {
      final id = item['id']?.toString() ?? '';
      final name = (item['name'] as String?)?.trim() ?? '';
      if (id.isEmpty || name.isEmpty) continue;
      final followers = item['follower_count'];
      final subs = followers is int && followers > 0
          ? '$followers followers'
          : '';
      artists.add(
        ArtistSummary(
          id: id,
          name: name,
          thumbnailUrl: _extractArtwork(item['profile_picture']).low,
          subscribers: subs,
        ),
      );
    }
    return artists;
  }

  // ---------------------------------------------------------------------------
  // MediaCatalogProvider
  // ---------------------------------------------------------------------------

  @override
  Future<List<Track>> getTrending({int limit = 20}) async {
    final data = await _getJson(
      _buildApiUri('/v1/tracks/trending', <String, String>{
        'limit': '$limit',
      }),
    );
    return _parseTrackList(data);
  }

  @override
  Future<HomeFeedData> getHomeFeed({
    Track? seedTrack,
    String? recentQuery,
  }) async {
    final trendingFuture = getTrending(limit: 16).catchError((_) => const <Track>[]);
    final electronicFuture = _getTrendingByGenre('Electronic', limit: 12)
        .catchError((_) => const <Track>[]);
    final hipHopFuture = _getTrendingByGenre('Hip-Hop/Rap', limit: 12)
        .catchError((_) => const <Track>[]);

    final Future<List<Track>> madeForYouFuture;
    if (seedTrack != null) {
      madeForYouFuture =
          getRelatedTracks(seedTrack).catchError((_) => const <Track>[]);
    } else if (recentQuery != null && recentQuery.trim().isNotEmpty) {
      madeForYouFuture =
          _searchTracks(recentQuery, limit: 12).catchError((_) => const <Track>[]);
    } else {
      madeForYouFuture = _getTrendingByGenre('Pop', limit: 12)
          .catchError((_) => const <Track>[]);
    }

    final results = await Future.wait<List<Track>>(<Future<List<Track>>>[
      trendingFuture,
      electronicFuture,
      hipHopFuture,
      madeForYouFuture,
    ]);

    final data = HomeFeedData(
      quickPicks: results[0].take(12).toList(),
      latestHits: results[1].take(12).toList(),
      newAndNow: results[2].take(12).toList(),
      madeForYou: results[3].take(12).toList(),
    );

    if (data.isEmpty) {
      throw const StreamResolutionException(
        kind: StreamFailureKind.network,
        message: 'Unable to load Audius discovery feed. Check your connection.',
      );
    }
    return data;
  }

  Future<List<Track>> _getTrendingByGenre(
    String genre, {
    int limit = 12,
  }) async {
    final data = await _getJson(
      _buildApiUri('/v1/tracks/trending', <String, String>{
        'genre': genre,
        'limit': '$limit',
      }),
    );
    return _parseTrackList(data);
  }

  @override
  Future<List<Track>> getRelatedTracks(Track seedTrack) async {
    final meta = _trackMetaCache[seedTrack.id];
    final genre = meta?.genre ?? '';
    final query = genre.isNotEmpty ? '$genre ${seedTrack.artist}' : seedTrack.artist;

    final futures = <Future<List<Track>>>[
      if (genre.isNotEmpty)
        _getTrendingByGenre(genre, limit: 15).catchError((_) => const <Track>[]),
      _searchTracks(query, limit: 15).catchError((_) => const <Track>[]),
    ];

    final lists = await Future.wait<List<Track>>(futures);
    final seen = <String>{seedTrack.id};
    final related = <Track>[];
    for (final list in lists) {
      for (final track in list) {
        if (seen.add(track.id)) {
          related.add(track);
          if (related.length >= 20) return related;
        }
      }
    }
    return related;
  }

  @override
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

    final futures = <Future<List<Track>>>[
      getRelatedTracks(primarySeed).catchError((_) => const <Track>[]),
      if (secondarySeed != null)
        getRelatedTracks(secondarySeed).catchError((_) => const <Track>[]),
    ];

    final lists = await Future.wait<List<Track>>(futures);
    final seenIds = likedTracks.map((t) => t.id).toSet();
    final seenKeys = likedTracks
        .map(
          (t) =>
              '${t.title.trim().toLowerCase()}|${t.artist.trim().toLowerCase()}',
        )
        .toSet();

    final suggestions = <Track>[];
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

  // ---------------------------------------------------------------------------
  // StreamResolver
  // ---------------------------------------------------------------------------

  @override
  Future<ValidatedAudioSource> resolveStream(
    String trackId, {
    bool forceRefresh = false,
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();

    if (!forceRefresh) {
      final cached = _streamCache[trackId];
      if (cached != null && !cached.isExpired) {
        return cached;
      }
    } else {
      _streamCache.remove(trackId);
    }

    final existing = _inFlightStreams[trackId];
    if (existing != null) return existing;

    final future = _resolveStreamInternal(
      trackId,
      cancellationToken: cancellationToken,
    );
    _inFlightStreams[trackId] = future;
    try {
      return await future;
    } finally {
      _inFlightStreams.remove(trackId);
    }
  }

  Future<ValidatedAudioSource> _resolveStreamInternal(
    String trackId, {
    CancellationToken? cancellationToken,
  }) async {
    return withRetry<ValidatedAudioSource>(
      () async {
        cancellationToken?.throwIfCancelled();
        final encodedId = Uri.encodeComponent(trackId);
        final streamEndpoint = _buildApiUri(
          '/v1/tracks/$encodedId/stream',
          const <String, String>{'no_redirect': 'true'},
        );

        _log('Resolving Audius stream for $trackId');
        var currentUri = await _fetchNoRedirectTarget(
          streamEndpoint,
          cancellationToken: cancellationToken,
        );

        // Follow up to 4 HTTP redirects (e.g. creatornode 307 -> signed CDN URL)
        // without downloading the audio payload.
        currentUri = await _resolveRedirectChain(
          currentUri,
          cancellationToken: cancellationToken,
        );

        final expiresAt = parseSignedUrlExpiry(currentUri);
        _log(
          'Validating CDN stream ${redactUriForLog(currentUri)} '
          '(expires=${expiresAt?.toIso8601String() ?? "unknown"})',
        );

        final validated = await _validator.validate(
          currentUri,
          expiresAt: expiresAt,
          cancellationToken: cancellationToken,
        );

        _streamCache[trackId] = validated;
        return validated;
      },
      cancellationToken: cancellationToken,
    );
  }

  Future<Uri> _fetchNoRedirectTarget(
    Uri endpoint, {
    CancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final request = http.Request('GET', endpoint)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';

    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const StreamResolutionException(
        kind: StreamFailureKind.timeout,
        message: 'Timed out resolving Audius stream endpoint',
      );
    } on SocketException {
      throw const StreamResolutionException(
        kind: StreamFailureKind.network,
        message: 'Network unavailable resolving Audius stream',
      );
    }

    final status = response.statusCode;
    if (status >= 300 && status < 400) {
      final location = response.headers['location'];
      unawaited(response.stream.drain<void>().catchError((_) {}));
      if (location == null || location.trim().isEmpty) {
        throw const StreamResolutionException(
          kind: StreamFailureKind.unavailable,
          message: 'Audius redirect missing location header',
        );
      }
      return endpoint.resolve(location.trim());
    }

    final body = await response.stream.bytesToString().timeout(
          const Duration(seconds: 8),
        );
    if (status != 200) {
      throw HttpStreamValidator.classifyHttpStatus(
        status,
        retryAfterHeader: response.headers['retry-after'],
      );
    }

    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic> && decoded['data'] is String) {
      final target = (decoded['data'] as String).trim();
      final parsed = Uri.tryParse(target);
      if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
        throw const StreamResolutionException(
          kind: StreamFailureKind.invalidUri,
          message: 'Audius returned invalid stream URL',
        );
      }
      return parsed;
    }

    throw const StreamResolutionException(
      kind: StreamFailureKind.unavailable,
      message: 'Audius stream response missing data URL',
    );
  }

  Future<Uri> _resolveRedirectChain(
    Uri initialUri, {
    CancellationToken? cancellationToken,
  }) async {
    var current = initialUri;
    for (var hop = 0; hop < 4; hop++) {
      cancellationToken?.throwIfCancelled();
      final req = http.Request('GET', current)
        ..followRedirects = false
        ..headers['Range'] = 'bytes=0-1023';

      final http.StreamedResponse res;
      try {
        res = await _client.send(req).timeout(const Duration(seconds: 6));
      } on TimeoutException {
        throw const StreamResolutionException(
          kind: StreamFailureKind.timeout,
          message: 'Timed out following Audius stream redirect',
        );
      } on SocketException {
        throw const StreamResolutionException(
          kind: StreamFailureKind.network,
          message: 'Network unavailable following Audius stream redirect',
        );
      }

      unawaited(res.stream.drain<void>().catchError((_) {}));

      if (res.statusCode >= 300 && res.statusCode < 400) {
        final location = res.headers['location'];
        if (location == null || location.trim().isEmpty) {
          throw const StreamResolutionException(
            kind: StreamFailureKind.unavailable,
            message: 'Redirect response missing location header',
          );
        }
        current = current.resolve(location.trim());
        continue;
      }

      if (res.statusCode == 200 || res.statusCode == 206) {
        return current;
      }

      throw HttpStreamValidator.classifyHttpStatus(
        res.statusCode,
        retryAfterHeader: res.headers['retry-after'],
      );
    }
    return current;
  }

  /// Parses `X-Amz-Date` (`YYYYMMDDTHHMMSSZ`) + `X-Amz-Expires` (seconds)
  /// from a signed S3/R2 URL to determine exact UTC expiry.
  static DateTime? parseSignedUrlExpiry(Uri uri, {DateTime? now}) {
    final expiresRaw = uri.queryParameters['X-Amz-Expires'];
    final expiresSeconds =
        expiresRaw != null ? int.tryParse(expiresRaw.trim()) : null;
    if (expiresSeconds == null || expiresSeconds <= 0) return null;

    final amzDateRaw = uri.queryParameters['X-Amz-Date'];
    if (amzDateRaw != null) {
      final match = RegExp(
        r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$',
      ).firstMatch(amzDateRaw.trim());
      if (match != null) {
        final signedAt = DateTime.utc(
          int.parse(match.group(1)!),
          int.parse(match.group(2)!),
          int.parse(match.group(3)!),
          int.parse(match.group(4)!),
          int.parse(match.group(5)!),
          int.parse(match.group(6)!),
        );
        return signedAt.add(Duration(seconds: expiresSeconds));
      }
    }

    return (now ?? DateTime.now().toUtc())
        .add(Duration(seconds: expiresSeconds));
  }

  // ---------------------------------------------------------------------------
  // Mapping & Track Eligibility
  // ---------------------------------------------------------------------------

  List<Track> _parseTrackList(dynamic data) {
    if (data is! List) return const <Track>[];
    final tracks = <Track>[];
    for (final raw in data.whereType<Map<String, dynamic>>()) {
      if (!isTrackEligible(raw)) continue;
      final track = _mapTrack(raw);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  /// Enforces Audius creator-controlled access & track-level restrictions.
  /// Does not assume `is_streamable == true` alone grants unrestricted rights.
  static bool isTrackEligible(Map<String, dynamic> raw) {
    if (raw['is_streamable'] != true) return false;
    if (raw['is_available'] == false) return false;
    if (raw['is_unlisted'] == true) return false;
    if (raw['stream_conditions'] != null) return false;
    final access = raw['access'];
    if (access is Map<String, dynamic> && access['stream'] == false) {
      return false;
    }
    return true;
  }

  Track? _mapTrack(Map<String, dynamic> raw) {
    final id = raw['id']?.toString() ?? '';
    final title = (raw['title'] as String?)?.trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;

    final user = raw['user'] as Map<String, dynamic>?;
    final artist = (user?['name'] as String?)?.trim() ?? 'Unknown Artist';
    final durationSec = (raw['duration'] as num?)?.toInt() ?? 0;
    final artwork = _extractArtwork(raw['artwork']);
    final genre = (raw['genre'] as String?)?.trim() ?? '';
    final mood = (raw['mood'] as String?)?.trim() ?? '';
    final license = (raw['license'] as String?)?.trim() ?? '';

    _trackMetaCache[id] = AudiusTrackMeta(
      genre: genre,
      mood: mood,
      license: license,
    );

    return Track(
      id: id,
      title: title,
      artist: artist,
      album: genre,
      thumbnailUrl: artwork.low,
      highResThumbnailUrl: artwork.high.isNotEmpty ? artwork.high : null,
      duration: Duration(seconds: durationSec > 0 ? durationSec : 0),
    );
  }

  static ({String low, String high}) _extractArtwork(dynamic rawArtwork) {
    if (rawArtwork is! Map<String, dynamic>) {
      return (low: '', high: '');
    }
    final low = (rawArtwork['150x150'] as String?) ??
        (rawArtwork['480x480'] as String?) ??
        '';
    final high = (rawArtwork['1000x1000'] as String?) ??
        (rawArtwork['480x480'] as String?) ??
        low;
    return (low: low, high: high);
  }

  void dispose() {
    _client.close();
  }
}
