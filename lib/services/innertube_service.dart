import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/home_feed.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import 'retry_helper.dart';

/// Lightweight YouTube Music InnerTube API client for categorized search
/// (Songs, Albums, Artists) and Radio / Up Next queue generation.
///
/// Heavy JSON traversal is isolated in background isolates via `compute()`
/// so the UI thread stays locked at 60/120fps.
class InnerTubeService {
  InnerTubeService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static const String _baseUrl = 'https://music.youtube.com/youtubei/v1';
  static const Map<String, String> _headers = <String, String>{
    'Content-Type': 'application/json',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
  };

  static const Map<String, dynamic> _context = <String, dynamic>{
    'client': <String, dynamic>{
      'clientName': 'WEB_REMIX',
      'clientVersion': '1.20240724.01.00',
      'hl': 'en',
      'gl': 'US',
    },
  };

  /// Searches YouTube Music for songs, albums, and artists.
  Future<SearchResults> search(
    String query, {
    SearchCategory category = SearchCategory.all,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SearchResults();

    final params = switch (category) {
      SearchCategory.all => null,
      SearchCategory.songs => 'EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D',
      SearchCategory.albums => 'EgWKAQIYAWoKEAMQBBAJEAoQBQ%3D%3D',
      SearchCategory.artists => 'EgWKAQIgAWoKEAMQBBAJEAoQBQ%3D%3D',
    };

    final payload = <String, dynamic>{
      'context': _context,
      'query': trimmed,
      if (params != null) 'params': params,
    };

    final response = await withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/search?prettyPrint=false'),
            headers: _headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 10)),
    );

    if (response.statusCode != 200) {
      throw Exception('InnerTube search failed (${response.statusCode})');
    }

    return compute(_parseSearchResponse, response.body);
  }

  /// Fetches YouTube Music home browse sections (`FEmusic_home`).
  Future<List<HomeFeedSection>> browseHomeFeed() async {
    final payload = <String, dynamic>{
      'context': _context,
      'browseId': 'FEmusic_home',
    };

    final response = await withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/browse?prettyPrint=false'),
            headers: _headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 10)),
    );

    if (response.statusCode != 200) {
      throw Exception('InnerTube home browse failed (${response.statusCode})');
    }

    return compute(_parseHomeBrowseResponse, response.body);
  }

  /// Fetches YouTube Music "Up Next / Radio" tracks for a given [videoId].
  Future<List<Track>> getRadioQueue(String videoId) async {
    final payload = <String, dynamic>{
      'context': _context,
      'videoId': videoId,
      'playlistId': 'RDAMVM$videoId',
      'isAudioOnly': true,
    };

    final response = await withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/next?prettyPrint=false'),
            headers: _headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 10)),
    );

    if (response.statusCode != 200) {
      throw Exception('InnerTube radio failed (${response.statusCode})');
    }

    return compute(_parseRadioResponse, response.body);
  }

  void dispose() {
    _client.close();
  }
}

// =============================================================================
// Top-level isolate parsers for `compute()`
// =============================================================================

SearchResults _parseSearchResponse(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) return const SearchResults();

  final songs = <Track>[];
  final albums = <AlbumSummary>[];
  final artists = <ArtistSummary>[];
  final seenSongIds = <String>{};
  final seenAlbumIds = <String>{};
  final seenArtistIds = <String>{};

  void visit(dynamic node) {
    if (node is List<dynamic>) {
      for (final item in node) {
        visit(item);
      }
      return;
    }
    if (node is! Map<String, dynamic>) return;

    final renderer = node['musicResponsiveListItemRenderer'];
    if (renderer is Map<String, dynamic>) {
      _extractListItemRenderer(
        renderer,
        songs: songs,
        albums: albums,
        artists: artists,
        seenSongIds: seenSongIds,
        seenAlbumIds: seenAlbumIds,
        seenArtistIds: seenArtistIds,
      );
      return;
    }

    for (final value in node.values) {
      if (value is Map<String, dynamic> || value is List<dynamic>) {
        visit(value);
      }
    }
  }

  visit(decoded);

  return SearchResults(
    songs: songs,
    albums: albums,
    artists: artists,
  );
}

void _extractListItemRenderer(
  Map<String, dynamic> renderer, {
  required List<Track> songs,
  required List<AlbumSummary> albums,
  required List<ArtistSummary> artists,
  required Set<String> seenSongIds,
  required Set<String> seenAlbumIds,
  required Set<String> seenArtistIds,
}) {
  final thumbs = _extractThumbnails(renderer);
  final thumbLow = thumbs.$1;
  final thumbHigh = thumbs.$2;

  final flexColumns = renderer['flexColumns'] as List<dynamic>? ?? const [];
  final title = _extractColumnText(flexColumns, 0);
  final subtitle = _extractColumnText(flexColumns, 1);

  if (title.isEmpty) return;

  // 1. Check if it is a playable song/video (has playlistItemData.videoId).
  final playlistItemData =
      renderer['playlistItemData'] as Map<String, dynamic>?;
  final videoId = playlistItemData?['videoId'] as String?;

  if (videoId != null && videoId.isNotEmpty) {
    if (seenSongIds.add(videoId)) {
      final parsed = _parseSongSubtitle(subtitle);
      songs.add(
        Track(
          id: videoId,
          title: title,
          artist: parsed.$1,
          album: parsed.$2,
          thumbnailUrl: thumbLow,
          highResThumbnailUrl: thumbHigh,
          duration: parsed.$3,
        ),
      );
    }
    return;
  }

  // 2. Otherwise inspect navigationEndpoint browseEndpoint for Album / Artist.
  final nav = renderer['navigationEndpoint'] as Map<String, dynamic>?;
  final browse = nav?['browseEndpoint'] as Map<String, dynamic>?;
  final browseId = browse?['browseId'] as String?;
  if (browseId == null || browseId.isEmpty) return;

  final pageType = browse?['browseEndpointContextSupportedConfigs']
          ?['browseEndpointContextMusicConfig']?['pageType'] as String? ??
      '';

  if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' || browseId.startsWith('MPREb_')) {
    if (seenAlbumIds.add(browseId)) {
      final parts = subtitle.split(' • ').map((s) => s.trim()).toList();
      final artistName = parts.length > 1 ? parts[1] : subtitle;
      final year = parts.length > 2 ? parts[2] : '';
      albums.add(
        AlbumSummary(
          id: browseId,
          title: title,
          artist: artistName.isNotEmpty ? artistName : 'Unknown Artist',
          thumbnailUrl: thumbHigh.isNotEmpty ? thumbHigh : thumbLow,
          year: year,
        ),
      );
    }
  } else if (pageType == 'MUSIC_PAGE_TYPE_ARTIST' ||
      browseId.startsWith('UC')) {
    if (seenArtistIds.add(browseId)) {
      artists.add(
        ArtistSummary(
          id: browseId,
          name: title,
          thumbnailUrl: thumbHigh.isNotEmpty ? thumbHigh : thumbLow,
          subscribers: subtitle,
        ),
      );
    }
  }
}

List<Track> _parseRadioResponse(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) return const <Track>[];

  final tracks = <Track>[];
  final seenIds = <String>{};

  void visit(dynamic node) {
    if (node is List<dynamic>) {
      for (final item in node) {
        visit(item);
      }
      return;
    }
    if (node is! Map<String, dynamic>) return;

    final panelRenderer = node['playlistPanelVideoRenderer'];
    if (panelRenderer is Map<String, dynamic>) {
      final videoId = panelRenderer['videoId'] as String?;
      if (videoId != null && videoId.isNotEmpty && seenIds.add(videoId)) {
        final title = _extractRunsText(panelRenderer['title']);
        final artist = _extractRunsText(panelRenderer['longBylineText'])
            .split(' • ')
            .first
            .trim();
        final durationStr = _extractRunsText(panelRenderer['lengthText']);
        final thumbs = _extractThumbnails(panelRenderer);

        if (title.isNotEmpty) {
          tracks.add(
            Track(
              id: videoId,
              title: title,
              artist: artist.isNotEmpty ? artist : 'YouTube Music',
              thumbnailUrl: thumbs.$1,
              highResThumbnailUrl: thumbs.$2,
              duration: _parseDuration(durationStr),
            ),
          );
        }
      }
      return;
    }

    for (final value in node.values) {
      if (value is Map<String, dynamic> || value is List<dynamic>) {
        visit(value);
      }
    }
  }

  visit(decoded);
  return tracks;
}

List<HomeFeedSection> _parseHomeBrowseResponse(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) return const <HomeFeedSection>[];

  final sections = <HomeFeedSection>[];

  void visit(dynamic node) {
    if (node is List<dynamic>) {
      for (final item in node) {
        visit(item);
      }
      return;
    }
    if (node is! Map<String, dynamic>) return;

    final shelf = node['musicCarouselShelfRenderer'];
    if (shelf is Map<String, dynamic>) {
      final headerTitle = _extractRunsText(
        shelf['header']?['musicCarouselShelfBasicHeaderRenderer']?['title'],
      );
      final contents = shelf['contents'] as List<dynamic>? ?? const <dynamic>[];
      final tracks = <Track>[];
      final seenIds = <String>{};

      for (final item in contents) {
        if (item is! Map<String, dynamic>) continue;
        final twoRow = item['musicTwoRowItemRenderer'];
        if (twoRow is Map<String, dynamic>) {
          final videoId = twoRow['navigationEndpoint']?['watchEndpoint']
              ?['videoId'] as String?;
          if (videoId != null && videoId.isNotEmpty && seenIds.add(videoId)) {
            final title = _extractRunsText(twoRow['title']);
            final subtitle = _extractRunsText(twoRow['subtitle'])
                .split(' • ')
                .first
                .trim();
            final thumbs = _extractThumbnails(twoRow);
            if (title.isNotEmpty) {
              tracks.add(
                Track(
                  id: videoId,
                  title: title,
                  artist: subtitle.isNotEmpty ? subtitle : 'YouTube Music',
                  thumbnailUrl: thumbs.$1,
                  highResThumbnailUrl: thumbs.$2,
                  duration: Duration.zero,
                ),
              );
            }
          }
        }
        final resp = item['musicResponsiveListItemRenderer'];
        if (resp is Map<String, dynamic>) {
          final tempSongs = <Track>[];
          _extractListItemRenderer(
            resp,
            songs: tempSongs,
            albums: <AlbumSummary>[],
            artists: <ArtistSummary>[],
            seenSongIds: seenIds,
            seenAlbumIds: <String>{},
            seenArtistIds: <String>{},
          );
          tracks.addAll(tempSongs);
        }
      }

      if (headerTitle.isNotEmpty && tracks.isNotEmpty) {
        sections.add(HomeFeedSection(title: headerTitle, tracks: tracks));
      }
      return;
    }

    for (final value in node.values) {
      if (value is Map<String, dynamic> || value is List<dynamic>) {
        visit(value);
      }
    }
  }

  visit(decoded);
  return sections;
}

String _extractColumnText(List<dynamic> flexColumns, int index) {
  if (index >= flexColumns.length) return '';
  final col = flexColumns[index];
  if (col is! Map<String, dynamic>) return '';
  final renderer = col['musicResponsiveListItemFlexColumnRenderer'];
  if (renderer is! Map<String, dynamic>) return '';
  return _extractRunsText(renderer['text']);
}

String _extractRunsText(dynamic textObj) {
  if (textObj is! Map<String, dynamic>) return '';
  final simple = textObj['simpleText'] as String?;
  if (simple != null) return simple;
  final runs = textObj['runs'] as List<dynamic>?;
  if (runs == null) return '';
  return runs
      .whereType<Map<String, dynamic>>()
      .map((r) => r['text'] as String? ?? '')
      .join();
}

(String, String) _extractThumbnails(Map<String, dynamic> renderer) {
  final thumbList = renderer['thumbnail']?['musicThumbnailRenderer']
          ?['thumbnail']?['thumbnails'] as List<dynamic>? ??
      renderer['thumbnail']?['thumbnails'] as List<dynamic>? ??
      const <dynamic>[];

  if (thumbList.isEmpty) return ('', '');
  final first = thumbList.first as Map<String, dynamic>? ?? const {};
  final last = thumbList.last as Map<String, dynamic>? ?? const {};
  final low = (first['url'] as String? ?? '').replaceFirst('http://', 'https://');
  var high = (last['url'] as String? ?? low).replaceFirst('http://', 'https://');

  // Upscale GoogleUserContent thumbnail if present for crisp album art.
  if (high.contains('googleusercontent.com') && high.contains('=w')) {
    high = high.replaceAll(RegExp(r'=w\d+-h\d+'), '=w544-h544');
  }
  return (low, high);
}

(String, String, Duration) _parseSongSubtitle(String subtitle) {
  if (subtitle.isEmpty) return ('Unknown Artist', '', Duration.zero);
  final parts = subtitle.split(' • ').map((e) => e.trim()).toList();
  var artist = 'Unknown Artist';
  var album = '';
  var duration = Duration.zero;

  final filtered = <String>[];
  for (final part in parts) {
    final parsedDur = _tryParseDuration(part);
    if (parsedDur != null) {
      duration = parsedDur;
    } else if (part.toLowerCase() != 'song' && part.toLowerCase() != 'video') {
      filtered.add(part);
    }
  }

  if (filtered.isNotEmpty) artist = filtered.first;
  if (filtered.length > 1) album = filtered[1];
  return (artist, album, duration);
}

Duration _parseDuration(String text) => _tryParseDuration(text) ?? Duration.zero;

Duration? _tryParseDuration(String text) {
  final trimmed = text.trim();
  if (!RegExp(r'^\d+:\d{2}(:\d{2})?$').hasMatch(trimmed)) return null;
  final parts = trimmed.split(':').map(int.tryParse).toList();
  if (parts.any((e) => e == null)) return null;
  if (parts.length == 2) {
    return Duration(minutes: parts[0]!, seconds: parts[1]!);
  }
  if (parts.length == 3) {
    return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
  }
  return null;
}
