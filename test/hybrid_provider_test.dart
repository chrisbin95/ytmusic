import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ytmusic_app/models/track.dart';
import 'package:ytmusic_app/services/media/media_contracts.dart';
import 'package:ytmusic_app/services/media/youtube_data_provider.dart';

void main() {
  group('Hybrid provider identity & Hive compatibility', () {
    test('legacy Track.fromMap without providerId defaults to youtube', () {
      final legacy = Track.fromMap(const <String, dynamic>{
        'id': 'dQw4w9WgXcQ',
        'title': 'Legacy Song',
        'artist': 'Artist',
        'thumbnailUrl': 'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
        'durationMs': 212000,
      });

      expect(legacy.provider, MediaProviderId.youtube);
      expect(legacy.capabilities.supportsBackgroundAudio, isFalse);
      expect(legacy.capabilities.requiresVisiblePlayer, isTrue);
    });

    test('Audius Track exposes background audio & EQ capabilities', () {
      const audiusTrack = Track(
        id: 'YmJWK',
        title: 'Audius Track',
        artist: 'omgkirby',
        thumbnailUrl: 'https://cdn.example.com/480.jpg',
        duration: Duration(minutes: 3),
        providerId: 'audius',
      );

      expect(audiusTrack.provider, MediaProviderId.audius);
      expect(audiusTrack.capabilities.supportsBackgroundAudio, isTrue);
      expect(audiusTrack.capabilities.supportsAudioEffects, isTrue);
      expect(audiusTrack.capabilities.requiresVisiblePlayer, isFalse);
    });

    test('Local device Track exposes background audio & EQ capabilities', () {
      const localTrack = Track(
        id: 'local:/storage/emulated/0/Music/song.mp3',
        title: 'song',
        artist: 'Local Storage',
        thumbnailUrl: '',
        duration: Duration.zero,
        providerId: 'local',
      );

      expect(localTrack.provider, MediaProviderId.local);
      expect(localTrack.capabilities.supportsBackgroundAudio, isTrue);
      expect(localTrack.capabilities.supportsAudioEffects, isTrue);
      expect(localTrack.capabilities.requiresVisiblePlayer, isFalse);
    });
  });

  group('YouTubeDataProvider', () {
    test('parses YouTube Data API v3 search results and decodes entities',
        () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'www.googleapis.com');
        expect(request.url.queryParameters['key'], 'test_key');
        expect(request.url.queryParameters['videoCategoryId'], '10');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': <String, dynamic>{'videoId': 'abc123'},
                'snippet': <String, dynamic>{
                  'title': 'Rock &amp; Roll &#39;Live&#39;',
                  'channelTitle': 'Official Channel',
                  'thumbnails': <String, dynamic>{
                    'medium': <String, dynamic>{
                      'url': 'https://i.ytimg.com/vi/abc123/mqdefault.jpg',
                    },
                    'high': <String, dynamic>{
                      'url': 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
                    },
                  },
                },
              },
            ],
          }),
          200,
        );
      });

      final provider = YouTubeDataProvider(client: client, apiKey: 'test_key');
      final res = await provider.search('rock');

      expect(res.songs.length, 1);
      final track = res.songs.first;
      expect(track.id, 'abc123');
      expect(track.title, "Rock & Roll 'Live'");
      expect(track.provider, MediaProviderId.youtube);
      expect(track.capabilities.requiresVisiblePlayer, isTrue);
    });

    test('fails cleanly when API key is missing or restricted (403)', () async {
      final unconfigured = YouTubeDataProvider(
        client: MockClient((_) async => http.Response('', 200)),
        apiKey: '',
      );
      await expectLater(
        () => unconfigured.search('pop'),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.unauthorized),
        ),
      );

      final forbidden = YouTubeDataProvider(
        client: MockClient((_) async => http.Response('Quota exceeded', 403)),
        apiKey: 'bad_key',
      );
      await expectLater(
        () => forbidden.search('pop'),
        throwsA(
          isA<StreamResolutionException>()
              .having((e) => e.kind, 'kind', StreamFailureKind.forbidden),
        ),
      );
    });
  });
}
