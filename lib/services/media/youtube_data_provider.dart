import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/search_result.dart';
import '../../models/track.dart';
import '../retry_helper.dart';
import 'media_contracts.dart';

/// Official YouTube Data API v3 search provider for foreground embedded playback.
///
/// Requires a YouTube Data API v3 key passed via `--dart-define=YOUTUBE_API_KEY=...`.
/// Does not extract or separate audio streams; playback uses the official
/// YouTube IFrame embedded player in foreground mode.
class YouTubeDataProvider implements MediaSearchProvider {
  YouTubeDataProvider({
    http.Client? client,
    this.apiKey = const String.fromEnvironment('YOUTUBE_API_KEY'),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String apiKey;

  bool get isConfigured => apiKey.trim().isNotEmpty;

  @override
  Future<SearchResults> search(
    String query, {
    SearchCategory category = SearchCategory.all,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const SearchResults();

    if (!isConfigured) {
      throw const StreamResolutionException(
        kind: StreamFailureKind.unauthorized,
        message: 'YouTube API key not configured in build',
      );
    }

    final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', <String, String>{
      'part': 'snippet',
      'q': trimmed,
      'type': 'video',
      'videoCategoryId': '10', // Music
      'videoEmbeddable': 'true',
      'maxResults': '20',
      'key': apiKey.trim(),
    });

    return withRetry<SearchResults>(() async {
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 403 || res.statusCode == 429) {
        throw StreamResolutionException(
          kind: res.statusCode == 429
              ? StreamFailureKind.rateLimited
              : StreamFailureKind.forbidden,
          statusCode: res.statusCode,
          message: 'YouTube Data API quota or key restriction',
        );
      }
      if (res.statusCode != 200) {
        throw StreamResolutionException(
          kind: StreamFailureKind.serverError,
          statusCode: res.statusCode,
          message: 'YouTube search failed (${res.statusCode})',
        );
      }

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const SearchResults();
      final items = decoded['items'];
      if (items is! List) return const SearchResults();

      final tracks = <Track>[];
      for (final item in items.whereType<Map<String, dynamic>>()) {
        final idMap = item['id'];
        final videoId =
            idMap is Map<String, dynamic> ? (idMap['videoId'] as String?) : null;
        final snippet = item['snippet'];
        if (videoId == null ||
            videoId.isEmpty ||
            snippet is! Map<String, dynamic>) {
          continue;
        }

        final title = _decodeHtmlEntities(
          (snippet['title'] as String?)?.trim() ?? 'Unknown Track',
        );
        final channel = _decodeHtmlEntities(
          (snippet['channelTitle'] as String?)?.trim() ?? 'YouTube',
        );
        final thumbs = snippet['thumbnails'];
        var thumbLow = '';
        var thumbHigh = '';
        if (thumbs is Map<String, dynamic>) {
          thumbLow = ((thumbs['medium'] as Map<String, dynamic>?)?['url']
                  as String?) ??
              ((thumbs['default'] as Map<String, dynamic>?)?['url']
                  as String?) ??
              '';
          thumbHigh = ((thumbs['high'] as Map<String, dynamic>?)?['url']
                  as String?) ??
              thumbLow;
        }

        tracks.add(
          Track(
            id: videoId,
            title: title,
            artist: channel,
            album: 'YouTube',
            thumbnailUrl: thumbLow,
            highResThumbnailUrl: thumbHigh.isNotEmpty ? thumbHigh : null,
            duration: Duration.zero,
            providerId: MediaProviderId.youtube.id,
          ),
        );
      }
      return SearchResults(songs: tracks);
    });
  }

  static String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }

  void dispose() {
    _client.close();
  }
}
