import 'track.dart';

class HomeFeedSection {
  const HomeFeedSection({
    required this.title,
    required this.tracks,
  });

  final String title;
  final List<Track> tracks;
}

class MoodGenreItem {
  const MoodGenreItem({
    required this.label,
    required this.query,
    required this.isMood,
  });

  final String label;
  final String query;
  final bool isMood;
}

class HomeFeedData {
  const HomeFeedData({
    required this.quickPicks,
    required this.latestHits,
    required this.newAndNow,
    required this.madeForYou,
    this.extraSections = const <HomeFeedSection>[],
  });

  final List<Track> quickPicks;
  final List<Track> latestHits;
  final List<Track> newAndNow;
  final List<Track> madeForYou;
  final List<HomeFeedSection> extraSections;

  bool get isEmpty =>
      quickPicks.isEmpty &&
      latestHits.isEmpty &&
      newAndNow.isEmpty &&
      madeForYou.isEmpty &&
      extraSections.isEmpty;

  static const List<MoodGenreItem> vibes = <MoodGenreItem>[
    MoodGenreItem(label: 'Chill', query: 'chill lo-fi beats mix', isMood: true),
    MoodGenreItem(label: 'Workout', query: 'workout hype hits', isMood: true),
    MoodGenreItem(label: 'Focus', query: 'deep focus instrumental', isMood: true),
    MoodGenreItem(label: 'Party', query: 'party dance hits', isMood: true),
    MoodGenreItem(label: 'Feel Good', query: 'feel good upbeat songs', isMood: true),
    MoodGenreItem(label: 'Late Night', query: 'late night r&b chill', isMood: true),
  ];

  static const List<MoodGenreItem> genres = <MoodGenreItem>[
    MoodGenreItem(label: 'Pop', query: 'top pop hits songs', isMood: false),
    MoodGenreItem(label: 'Hip-Hop', query: 'hip hop rap hits', isMood: false),
    MoodGenreItem(label: 'Rock', query: 'modern rock anthems', isMood: false),
    MoodGenreItem(label: 'Electronic', query: 'electronic edm hits', isMood: false),
    MoodGenreItem(label: 'Lo-Fi', query: 'lofi hip hop study', isMood: false),
    MoodGenreItem(label: 'Indie', query: 'indie alternative hits', isMood: false),
    MoodGenreItem(label: 'R&B', query: 'r&b soul hits', isMood: false),
    MoodGenreItem(label: 'Jazz', query: 'smooth jazz essentials', isMood: false),
  ];
}
