import 'package:audio_service/audio_service.dart';

import '../services/media/media_contracts.dart';

/// Immutable representation of a playable audio track.
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    required this.duration,
    this.album = '',
    this.highResThumbnailUrl,
    this.providerId = 'audius',
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String thumbnailUrl;
  final String? highResThumbnailUrl;
  final Duration duration;
  final String providerId;

  MediaProviderId get provider => MediaProviderId.fromId(providerId);

  PlaybackCapabilities get capabilities => provider == MediaProviderId.youtube
      ? PlaybackCapabilities.youtubeEmbedded
      : PlaybackCapabilities.audius;

  String get artworkUrl => highResThumbnailUrl ?? thumbnailUrl;

  String get formattedDuration {
    final totalSeconds = duration.inSeconds;
    if (totalSeconds <= 0) return '0:00';
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final secStr = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:$secStr';
    }
    return '$minutes:$secStr';
  }

  MediaItem toMediaItem() {
    return MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: album.isNotEmpty
          ? album
          : (provider == MediaProviderId.youtube ? 'YouTube' : 'Audius'),
      duration: duration > Duration.zero ? duration : null,
      artUri: artworkUrl.isNotEmpty ? Uri.tryParse(artworkUrl) : null,
      extras: <String, dynamic>{
        'thumbnailUrl': thumbnailUrl,
        'highResThumbnailUrl': highResThumbnailUrl,
        'providerId': providerId,
      },
    );
  }

  factory Track.fromMediaItem(MediaItem item) {
    return Track(
      id: item.id,
      title: item.title,
      artist: item.artist ?? 'Unknown Artist',
      album: item.album ?? '',
      thumbnailUrl: (item.extras?['thumbnailUrl'] as String?) ??
          item.artUri?.toString() ??
          '',
      highResThumbnailUrl:
          (item.extras?['highResThumbnailUrl'] as String?) ??
              item.artUri?.toString(),
      duration: item.duration ?? Duration.zero,
      providerId: (item.extras?['providerId'] as String?) ?? 'audius',
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'thumbnailUrl': thumbnailUrl,
      'highResThumbnailUrl': highResThumbnailUrl,
      'durationMs': duration.inMilliseconds,
      'providerId': providerId,
    };
  }

  factory Track.fromMap(Map<dynamic, dynamic> map) {
    return Track(
      id: map['id'] as String? ?? '',
      title: map['title'] as String? ?? 'Unknown Track',
      artist: map['artist'] as String? ?? 'Unknown Artist',
      album: map['album'] as String? ?? '',
      thumbnailUrl: map['thumbnailUrl'] as String? ?? '',
      highResThumbnailUrl: map['highResThumbnailUrl'] as String?,
      duration: Duration(milliseconds: (map['durationMs'] as int?) ?? 0),
      // Legacy Hive records without providerId are preserved as YouTube tracks.
      providerId: (map['providerId'] as String?) ?? 'youtube',
    );
  }

  Track copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? thumbnailUrl,
    String? highResThumbnailUrl,
    Duration? duration,
    String? providerId,
  }) {
    return Track(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      highResThumbnailUrl: highResThumbnailUrl ?? this.highResThumbnailUrl,
      duration: duration ?? this.duration,
      providerId: providerId ?? this.providerId,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Track && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}
