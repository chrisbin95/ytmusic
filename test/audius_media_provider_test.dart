import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ytmusic_app/models/search_result.dart';
import 'package:ytmusic_app/services/cache_manager.dart';
import 'package:ytmusic_app/services/media/audius_media_provider.dart';
import 'package:ytmusic_app/services/media/http_stream_validator.dart';
import 'package:ytmusic_app/services/media/media_contracts.dart';

void main() {
  group('AudiusMediaProvider search & eligibility', () {
    test('maps tracks, artists, and distinguishes albums from playlists',
        () async {
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/v1/tracks/search')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'trk_1',
                  'title': 'Allowed Track',
                  'duration': 185,
                  'genre': 'Electronic',
                  'mood': 'Energetic',
                  'license': 'CC BY 4.0',
                  'is_streamable': true,
                  'is_available': true,
                  'is_unlisted': false,
                  'stream_conditions': null,
                  'access': <String, dynamic>{'stream': true, 'download': false},
                  'user': <String, dynamic>{'name': 'Artist A'},
                  'artwork': <String, dynamic>{
                    '150x150': 'https://cdn.example.com/150.jpg',
                    '1000x1000': 'https://cdn.example.com/1000.jpg',
                  },
                },
                <String, dynamic>{
                  'id': 'trk_gated',
                  'title': 'Gated Track',
                  'duration': 120,
                  'is_streamable': true,
                  'stream_conditions': <String, dynamic>{'usdc_purchase': {}},
                  'user': <String, dynamic>{'name': 'Artist B'},
                },
                <String, dynamic>{
                  'id': 'trk_disabled',
                  'title': 'Opted Out Track',
                  'duration': 140,
                  'is_streamable': false,
                  'access': <String, dynamic>{'stream': false},
                  'user': <String, dynamic>{'name': 'Artist C'},
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/v1/playlists/search')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'alb_1',
                  'playlist_name': 'Real Album',
                  'is_album': true,
                  'release_date': '2025-04-01T00:00:00Z',
                  'user': <String, dynamic>{'name': 'Artist A'},
                  'artwork': <String, dynamic>{
                    '150x150': 'https://cdn.example.com/alb.jpg',
                  },
                },
                <String, dynamic>{
                  'id': 'pl_1',
                  'playlist_name': 'User Mix Playlist',
                  'is_album': false,
                  'user': <String, dynamic>{'name': 'Curator'},
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/v1/users/search')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'usr_1',
                  'name': 'Artist A',
                  'follower_count': 4200,
                  'profile_picture': <String, dynamic>{
                    '150x150': 'https://cdn.example.com/usr.jpg',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final provider = AudiusMediaProvider(client: client);
      final allResults = await provider.search('lofi', category: SearchCategory.all);

      expect(allResults.songs.length, 1);
      expect(allResults.songs.first.id, 'trk_1');
      expect(allResults.songs.first.artist, 'Artist A');
      expect(allResults.songs.first.thumbnailUrl, 'https://cdn.example.com/150.jpg');
      expect(allResults.songs.first.highResThumbnailUrl, 'https://cdn.example.com/1000.jpg');
      expect(provider.getTrackMeta('trk_1')?.license, 'CC BY 4.0');

      // Only `is_album: true` is mapped to AlbumSummary.
      expect(allResults.albums.length, 1);
      expect(allResults.albums.first.id, 'alb_1');
      expect(allResults.albums.first.title, 'Real Album');
      expect(allResults.albums.first.year, '2025');

      expect(allResults.artists.length, 1);
      expect(allResults.artists.first.name, 'Artist A');
    });
  });

  group('AudiusMediaProvider stream resolution, expiry & refresh', () {
    test('parses X-Amz-Date + X-Amz-Expires accurately', () {
      final uri = Uri.parse(
        'https://r2.example.com/obj?X-Amz-Date=20261205T110000Z&X-Amz-Expires=7200',
      );
      final expiry = AudiusMediaProvider.parseSignedUrlExpiry(uri);
      expect(expiry, DateTime.utc(2026, 12, 5, 13, 0, 0));
    });

    test('resolves no_redirect -> 307 -> validated 206 MP3 in single CDN pass',
        () async {
      var resolveCount = 0;
      var cdnRequestCount = 0;
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.contains('/v1/tracks/YmJWK/stream') &&
            url.contains('no_redirect=true')) {
          resolveCount++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': 'https://creatornode.audius.co/tracks/cidstream/abc',
            }),
            200,
          );
        }
        if (url.startsWith('https://creatornode.audius.co/tracks/cidstream/abc')) {
          return http.Response(
            '',
            307,
            headers: <String, String>{
              'location':
                  'https://r2.example.com/audio/abc?X-Amz-Date=20300101T000000Z&X-Amz-Expires=7200&X-Amz-Signature=sig$resolveCount',
            },
          );
        }
        if (url.startsWith('https://r2.example.com/audio/abc')) {
          cdnRequestCount++;
          return http.Response.bytes(
            List<int>.filled(4096, 0xFF),
            206,
            headers: <String, String>{
              'content-type': 'audio/mpeg',
              'content-length': '4096',
              'content-range': 'bytes 0-4095/1000000',
              'accept-ranges': 'bytes',
            },
          );
        }
        return http.Response('Not found', 404);
      });

      // Omit validator so AudiusMediaProvider shares `client` with HttpStreamValidator.
      final provider = AudiusMediaProvider(client: client);

      final first = await provider.resolveStream('YmJWK');
      expect(first.mimeType, 'audio/mpeg');
      expect(first.contentLength, 1000000);
      expect(first.supportsRange, isTrue);
      expect(first.expiresAt, DateTime.utc(2030, 1, 1, 2, 0, 0));
      expect(resolveCount, 1);
      expect(cdnRequestCount, 1);

      // Cached hit does not re-query.
      final cached = await provider.resolveStream('YmJWK');
      expect(cached.url, first.url);
      expect(resolveCount, 1);

      // forceRefresh issues a fresh signed URL.
      final refreshed = await provider.resolveStream('YmJWK', forceRefresh: true);
      expect(resolveCount, 2);
      expect(refreshed.url.toString(), contains('sig2'));
    });

    test('surfaces StreamFailureKind.unavailable for legacy YouTube IDs (404)',
        () async {
      final client = MockClient((_) async => http.Response('Not found', 404));
      final provider = AudiusMediaProvider(client: client);

      await expectLater(
        () => provider.resolveStream('dQw4w9WgXcQ'),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.unavailable),
        ),
      );
    });
  });

  group('Cancellation listener cleanup & session cache boundary', () {
    test('CancellationToken removes listeners after validation completes',
        () async {
      final client = MockClient((_) async {
        return http.Response.bytes(
          List<int>.filled(512, 0xAA),
          200,
          headers: <String, String>{'content-type': 'audio/mpeg'},
        );
      });
      final validator = HttpStreamValidator(client: client);
      final token = CancellationToken();

      await validator.validate(
        Uri.parse('https://cdn.example.com/track.mp3'),
        cancellationToken: token,
      );
      expect(token.listenerCount, 0);
    });

    test('purgeSessionCache clears audio_cache without touching sibling data',
        () async {
      final tempRoot = await Directory.systemTemp.createTemp('audius_sess_');
      try {
        final hiveSibling = File('${tempRoot.path}${Platform.pathSeparator}hive_box.hive');
        await hiveSibling.writeAsString('user-liked-tracks');

        final cached = await AudioCacheManager.getCacheFileForTrack(
          'trk_1',
          baseDirectory: tempRoot,
        );
        await cached.writeAsBytes(List<int>.filled(20000, 1));
        expect(await cached.exists(), isTrue);

        await AudioCacheManager.purgeSessionCache(baseDirectory: tempRoot);
        expect(await cached.exists(), isFalse);
        expect(await hiveSibling.exists(), isTrue);
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });
}
