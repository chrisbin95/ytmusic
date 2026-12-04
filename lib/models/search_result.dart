import 'track.dart';

enum SearchCategory {
  all('All'),
  songs('Songs'),
  albums('Albums'),
  artists('Artists');

  const SearchCategory(this.label);
  final String label;
}

class AlbumSummary {
  const AlbumSummary({
    required this.id,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    this.year = '',
  });

  final String id;
  final String title;
  final String artist;
  final String thumbnailUrl;
  final String year;
}

class ArtistSummary {
  const ArtistSummary({
    required this.id,
    required this.name,
    required this.thumbnailUrl,
    this.subscribers = '',
  });

  final String id;
  final String name;
  final String thumbnailUrl;
  final String subscribers;
}

class SearchResults {
  const SearchResults({
    this.songs = const <Track>[],
    this.albums = const <AlbumSummary>[],
    this.artists = const <ArtistSummary>[],
  });

  final List<Track> songs;
  final List<AlbumSummary> albums;
  final List<ArtistSummary> artists;

  bool get isEmpty => songs.isEmpty && albums.isEmpty && artists.isEmpty;
}
