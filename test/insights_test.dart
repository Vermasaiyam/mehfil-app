import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/insights.dart';
import 'package:mehfil_app/services/songs_service.dart';
import 'package:mehfil_app/services/stats_service.dart';

SongEntry song(String id, String artist, {int? played, int? liked}) =>
    SongEntry(videoId: id, title: id, artist: artist, playedAt: played, likedAt: liked);

void main() {
  final now = DateTime(2026, 8, 26, 12);
  int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;

  test('all-time headline figures come straight from Stats', () {
    final s = computeInsights([], const Stats(songs: 42, seconds: 3600, days: 7),
        range: InsightsRange.all, now: now);
    expect(s.allTimeSongs, 42);
    expect(s.allTimeSeconds, 3600);
    expect(s.activeDays, 7);
    // Not empty: there are all-time songs to headline, even with no per-song
    // history rows.
    expect(s.isEmpty, false);
    // Truly empty only when there is nothing at all.
    final blank = computeInsights([], const Stats(), range: InsightsRange.all, now: now);
    expect(blank.isEmpty, true);
  });

  test('top artists rank by distinct songs played in the range', () {
    final songs = [
      song('a', 'Arijit Singh', played: ago(const Duration(hours: 1))),
      song('b', 'Arijit Singh', played: ago(const Duration(hours: 2))),
      song('c', 'The Weeknd', played: ago(const Duration(hours: 3))),
    ];
    final s = computeInsights(songs, const Stats(), range: InsightsRange.all, now: now);
    expect(s.topArtists.first.artist, 'Arijit Singh');
    expect(s.topArtists.first.songs, 2);
    expect(s.uniqueArtists, 2);
    expect(s.songsInRange, 3);
  });

  test('a range excludes songs played before its window', () {
    final songs = [
      song('today', 'A', played: ago(const Duration(hours: 2))),
      song('lastweek', 'B', played: ago(const Duration(days: 8))),
    ];
    final today = computeInsights(songs, const Stats(), range: InsightsRange.today, now: now);
    expect(today.songsInRange, 1);
    expect(today.recentlyPlayed.single.videoId, 'today');
  });

  test('liked count in range counts only positive, recent likes', () {
    final songs = [
      song('x', 'A', liked: ago(const Duration(hours: 1))), // liked
      song('y', 'B', liked: -ago(const Duration(hours: 1))), // an unlike tombstone
      song('z', 'C', liked: ago(const Duration(days: 40))), // liked, but old
    ];
    final month = computeInsights(songs, const Stats(), range: InsightsRange.month, now: now);
    expect(month.likedCount, 1); // only x: y is unliked, z is outside the month
  });
}
