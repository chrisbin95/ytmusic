import 'package:flutter_test/flutter_test.dart';
import 'package:ytmusic_app/models/playlist.dart';
import 'package:ytmusic_app/models/track.dart';

void main() {
  group('Track model', () {
    test('serializes and deserializes cleanly', () {
      const track = Track(
        id: 'abc123',
        title: 'Midnight City',
        artist: 'M83',
        album: 'Hurry Up, We\'re Dreaming',
        thumbnailUrl: 'https://example.com/thumb.jpg',
        highResThumbnailUrl: 'https://example.com/high.jpg',
        duration: Duration(minutes: 4, seconds: 3),
      );

      final map = track.toMap();
      final restored = Track.fromMap(map);

      expect(restored.id, track.id);
      expect(restored.title, track.title);
      expect(restored.artist, track.artist);
      expect(restored.album, track.album);
      expect(restored.formattedDuration, '4:03');
      expect(restored.toMediaItem().title, track.title);
    });

    test('LocalPlaylist serializes tracks', () {
      final now = DateTime(2026, 1, 1);
      final playlist = LocalPlaylist(
        id: 'pl_1',
        name: 'Roadtrip',
        tracks: const [
          Track(
            id: 't1',
            title: 'Song 1',
            artist: 'Artist 1',
            thumbnailUrl: '',
            duration: Duration(minutes: 3),
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );

      final restored = LocalPlaylist.fromMap(playlist.toMap());
      expect(restored.name, 'Roadtrip');
      expect(restored.tracks.length, 1);
      expect(restored.tracks.first.id, 't1');
    });
  });
}
