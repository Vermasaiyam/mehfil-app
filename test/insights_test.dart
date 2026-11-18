import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/insights.dart';
import 'package:mehfil_app/services/play_log.dart';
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

  test('play events give true counts, hours and sessions', () {
    int ms(int h, [int m = 0]) => DateTime(2026, 8, 26, h, m).millisecondsSinceEpoch;
    final events = [
      PlayEvent(ms(9), 'a', 'Song A', 'Arijit'),
      PlayEvent(ms(9, 4), 'b', 'Song B', 'Arijit'),
      PlayEvent(ms(22), 'a', 'Song A', 'Arijit'), // 13h later → new session
    ];
    final r = computeInsights([], const Stats(), range: InsightsRange.all, now: now, events: events);
    final p = r.plays!;
    expect(p.plays, 3);
    expect(p.topSongs.first.videoId, 'a');
    expect(p.topSongs.first.count, 2); // 'a' played twice
    expect(p.topArtists.first.artist, 'Arijit'); // 3 plays by true count
    expect(p.topArtists.first.songs, 3);
    expect(p.hourly[9], 2);
    expect(p.hourly[22], 1);
    expect(p.sessions, 2); // the 13h gap splits them
    expect(p.favoriteHour, 9);
    expect(p.discoveries, 2); // two distinct songs first-seen (a, b)
    expect(p.currentStreak, 1); // all plays are today

    // Biggest listening day: all three plays are Aug 26. Durations = 4m (a→b),
    // 8m (b's 13h gap capped), 3.5m (a, the last play) = 15.5m → 15.
    expect(p.longestDayMs, DateTime(2026, 8, 26).millisecondsSinceEpoch);
    expect(p.longestDayMinutes, 15);
    // Minutes ≠ plays: 'a' was played more, but 'b' holds the 8-min capped gap,
    // so by TIME 'b' is the most-listened.
    expect(p.topByMinutes.first.videoId, 'b');
    expect(p.topSongs.first.videoId, 'a');
  });

  test('streaks count consecutive local days ending today', () {
    int day(int d) => DateTime(2026, 8, d, 10).millisecondsSinceEpoch;
    final events = [
      PlayEvent(day(20), 'x', 'X', 'A'),
      PlayEvent(day(24), 'a', 'A', 'A'),
      PlayEvent(day(25), 'b', 'B', 'A'),
      PlayEvent(day(26), 'c', 'C', 'A'), // today = Aug 26
    ];
    final p = computeInsights([], const Stats(),
            range: InsightsRange.all, now: now, events: events)
        .plays!;
    expect(p.currentStreak, 3); // 24-25-26
    expect(p.longestStreak, 3);
  });

  test('no events means no play stats, but the rest still computes', () {
    final r = computeInsights([song('a', 'A', played: ago(const Duration(hours: 1)))],
        const Stats(songs: 1), range: InsightsRange.all, now: now);
    expect(r.plays?.hasData ?? false, false);
    expect(r.songsInRange, 1);
  });

  group('mergeDeviceStats (combined multi-device)', () {
    test('sums device deltas onto the frozen baseline without double-counting', () {
      final baseline = DeviceBaseline(
          seconds: 3600, songs: 40, days: 5, since: 900, migratedAt: ago(const Duration(days: 10)));
      final r = mergeDeviceStats(baseline, [
        DeviceStatsDoc(dSeconds: 1800, dSongs: 10, since: 900, events: [
          PlayEvent(ago(const Duration(days: 1)), 'x', null, null),
        ]),
        DeviceStatsDoc(dSeconds: 600, dSongs: 4, since: 2000, events: [
          PlayEvent(ago(const Duration(days: 2)), 'y', null, null),
          PlayEvent(ago(const Duration(days: 1)), 'z', null, null),
        ]),
      ]);
      expect(r.stats.seconds, 3600 + 1800 + 600);
      expect(r.stats.songs, 40 + 10 + 4);
      expect(r.stats.since, 900);
      // baseline count + distinct post-baseline event days (3 events on 2 days).
      expect(r.stats.days, 5 + 2);
      expect(r.events.length, 3);
    });

    test('ignores negative deltas and empty devices', () {
      final baseline = DeviceBaseline(
          seconds: 100, songs: 2, days: 1, since: 0, migratedAt: ago(const Duration(days: 1)));
      final r = mergeDeviceStats(baseline, const [
        DeviceStatsDoc(dSeconds: -50, dSongs: -1, since: 0, events: []),
        DeviceStatsDoc(dSeconds: 0, dSongs: 0, since: 0, events: []),
      ]);
      expect(r.stats.seconds, 100); // a glitchy negative never subtracts
      expect(r.stats.songs, 2);
    });
  });

  group('recommendTracks (On Repeat)', () {
    PlayEvent pe(String v, int ts) => PlayEvent(ts, v, null, null);

    test('ranks heavy rotation first and drops only a STALE one-off', () {
      final events = <PlayEvent>[
        for (var i = 0; i < 5; i++) pe('a', ago(Duration(hours: i + 1))),
        for (var i = 0; i < 2; i++) pe('b', ago(Duration(days: i + 1))),
        pe('c', ago(const Duration(days: 20))), // once, 20 days ago — excluded
      ];
      final songs = [
        song('a', 'A'),
        song('b', 'B'),
        song('c', 'C'),
      ];
      final recs = recommendTracks(events, songs, now);
      expect(recs.map((r) => r.videoId).toList(), ['a', 'b']);
    });

    test('a recent single play is included so the mix still forms', () {
      final events = <PlayEvent>[
        pe('a', ago(const Duration(hours: 1))),
        pe('a', ago(const Duration(hours: 2))),
        pe('b', ago(const Duration(hours: 3))),
        pe('c', ago(const Duration(hours: 4))),
        pe('d', ago(const Duration(hours: 5))),
      ];
      final recs = recommendTracks(
          events, [song('a', 'A'), song('b', 'B'), song('c', 'C'), song('d', 'D')], now);
      expect(recs.length, 4);
      expect(recs.first.videoId, 'a');
    });

    test("today's repeats outweigh an equal-count stale song", () {
      final events = <PlayEvent>[
        for (var i = 0; i < 3; i++) pe('b', ago(Duration(hours: i + 1))), // today
        for (var i = 0; i < 3; i++) pe('a', ago(Duration(days: i + 5))), // stale
      ];
      final recs = recommendTracks(events, [song('a', 'A'), song('b', 'B')], now);
      expect(recs.first.videoId, 'b');
    });

    test('empty log yields no recommendations', () {
      expect(recommendTracks(const [], const [], now), isEmpty);
    });

    /// THE PHONE FOUND THIS. One song reaches On Repeat under two different
    /// identities — the play log only records a YouTube video id, while the
    /// synthetic events built from song history carry that entry's key, which
    /// is a `q:` name key whenever the YouTube match was refused. Keyed on the
    /// raw id, "Raabta" appeared twice, each copy with its own artwork.
    test('one song logged under both a video id and a name key is one row', () {
      final events = <PlayEvent>[
        PlayEvent(ago(const Duration(hours: 1)), 'vid1', 'Raabta', 'Pritam'),
        PlayEvent(ago(const Duration(hours: 2)), 'q:raabta|pritam', 'Raabta',
            'Pritam'),
        PlayEvent(ago(const Duration(hours: 3)), 'vid2', 'Kesariya', 'Pritam'),
      ];
      final recs = recommendTracks(events, const [], now);
      expect(recs.length, 2);
      expect(recs.where((r) => r.title == 'Raabta').length, 1);
      // and the row is playable: the real id wins over the name key.
      expect(recs.firstWhere((r) => r.title == 'Raabta').videoId, 'vid1');
    });

    test('a song only ever seen as a name key still appears', () {
      final events = <PlayEvent>[
        for (var i = 0; i < 2; i++)
          PlayEvent(ago(Duration(hours: i + 1)), 'q:raabta|pritam', 'Raabta',
              'Pritam'),
      ];
      final recs = recommendTracks(events, const [], now);
      expect(recs.length, 1);
      expect(recs.first.videoId, 'q:raabta|pritam');
    });

    test('two different songs sharing an artist stay separate', () {
      final events = <PlayEvent>[
        PlayEvent(ago(const Duration(hours: 1)), 'v1', 'Raabta', 'Pritam'),
        PlayEvent(ago(const Duration(hours: 2)), 'v2', 'Kesariya', 'Pritam'),
      ];
      expect(recommendTracks(events, const [], now).length, 2);
    });
  });
}
