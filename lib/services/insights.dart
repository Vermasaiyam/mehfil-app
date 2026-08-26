import 'songs_service.dart' show SongEntry;
import 'stats_service.dart' show Stats;

/// MEHFIL Insights — your listening, summarised, any day.
///
/// Everything here is computed from data the app already keeps: the all-time
/// [Stats] totals (listening seconds, songs, active days) and the per-song
/// history ([SongEntry.playedAt] / [SongEntry.likedAt], up to the 500-song
/// cap). Nothing is invented — a figure the data cannot support is simply not
/// shown.
///
/// HONEST LIMITS of the current data, so the UI never overclaims:
///  - History keeps each song's LAST play time, not every play, so there are no
///    true per-song play counts. "Top artists" is therefore ranked by how many
///    distinct songs of theirs you have played — a fair proxy, labelled as such.
///  - Listening SECONDS is an all-time running total, so it cannot be split by
///    time range. Per-range views count songs/artists played in the range.
///  - Hourly patterns and sessions need per-play timestamps (a play-event log),
///    which is the next step; they are deliberately absent rather than faked.

/// The windows a listener can look at. `all` means everything on record.
enum InsightsRange { today, week, month, threeMonths, sixMonths, year, all }

extension InsightsRangeLabel on InsightsRange {
  String get label => switch (this) {
        InsightsRange.today => 'Today',
        InsightsRange.week => 'This week',
        InsightsRange.month => 'This month',
        InsightsRange.threeMonths => 'Last 3 months',
        InsightsRange.sixMonths => 'Last 6 months',
        InsightsRange.year => 'This year',
        InsightsRange.all => 'All time',
      };
}

class ArtistCount {
  const ArtistCount(this.artist, this.songs);
  final String artist;

  /// Distinct songs of theirs you have played (NOT a play count — see the file
  /// header). Used to rank artists.
  final int songs;
}

class Insights {
  const Insights({
    required this.range,
    required this.allTimeSeconds,
    required this.allTimeSongs,
    required this.activeDays,
    required this.since,
    required this.songsInRange,
    required this.uniqueArtists,
    required this.likedCount,
    required this.topArtists,
    required this.recentlyPlayed,
    required this.mostRecentLiked,
  });

  final InsightsRange range;

  // All-time (range-independent) headline figures.
  final int allTimeSeconds;
  final int allTimeSongs;
  final int activeDays;

  /// First-use epoch ms, 0 if unknown.
  final int since;

  // Range-scoped figures (all-time when range == all).
  final int songsInRange;
  final int uniqueArtists;
  final int likedCount;
  final List<ArtistCount> topArtists;
  final List<SongEntry> recentlyPlayed;
  final List<SongEntry> mostRecentLiked;

  bool get isEmpty => allTimeSongs == 0 && recentlyPlayed.isEmpty && likedCount == 0;
}

/// The earliest epoch-ms that still falls inside [range], measured from [now].
/// Local time, so "today"/"this week" match the listener's own clock.
int rangeStartMs(InsightsRange range, DateTime now) {
  DateTime start;
  switch (range) {
    case InsightsRange.today:
      start = DateTime(now.year, now.month, now.day);
    case InsightsRange.week:
      start = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    case InsightsRange.month:
      start = DateTime(now.year, now.month, 1);
    case InsightsRange.threeMonths:
      start = DateTime(now.year, now.month - 3, now.day);
    case InsightsRange.sixMonths:
      start = DateTime(now.year, now.month - 6, now.day);
    case InsightsRange.year:
      start = DateTime(now.year, 1, 1);
    case InsightsRange.all:
      return 0;
  }
  return start.millisecondsSinceEpoch;
}

String _artistKey(String? a) => (a ?? '').trim();

/// Build [Insights] for [range] from the raw song history + all-time [stats].
/// [now] is a parameter so this is testable without waiting for a clock.
Insights computeInsights(
  List<SongEntry> songs,
  Stats stats, {
  required InsightsRange range,
  required DateTime now,
}) {
  final startMs = rangeStartMs(range, now);

  // Songs played within the range (by their last-played time). For `all`,
  // startMs is 0, so everything with a play time qualifies.
  final playedInRange = songs
      .where((s) => (s.playedAt ?? 0) >= startMs && (s.playedAt ?? 0) > 0)
      .toList()
    ..sort((a, b) => (b.playedAt ?? 0).compareTo(a.playedAt ?? 0));

  // Artist ranking, by distinct songs played in the range (see file header).
  final byArtist = <String, int>{};
  for (final s in playedInRange) {
    final key = _artistKey(s.artist);
    if (key.isEmpty) continue;
    byArtist[key] = (byArtist[key] ?? 0) + 1;
  }
  final topArtists = byArtist.entries.map((e) => ArtistCount(e.key, e.value)).toList()
    ..sort((a, b) => b.songs.compareTo(a.songs));

  final likedInRange = songs
      .where((s) => s.liked && (s.likedAt ?? 0) >= startMs)
      .toList()
    ..sort((a, b) => (b.likedAt ?? 0).compareTo(a.likedAt ?? 0));

  return Insights(
    range: range,
    allTimeSeconds: stats.seconds,
    allTimeSongs: stats.songs,
    activeDays: stats.days,
    since: stats.since,
    songsInRange: playedInRange.length,
    uniqueArtists: byArtist.length,
    likedCount: likedInRange.length,
    topArtists: topArtists.take(20).toList(),
    recentlyPlayed: playedInRange.take(20).toList(),
    mostRecentLiked: likedInRange.take(20).toList(),
  );
}
