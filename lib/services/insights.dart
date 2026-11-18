import '../models/track.dart' show artistFromVideoTitle;
import 'own_lists.dart' show nameKey, isNameKey;
import 'play_log.dart' show PlayEvent;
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

class PlayStat {
  const PlayStat(this.videoId, this.title, this.artist, this.count, {this.seconds = 0});
  final String videoId;
  final String? title;
  final String? artist;

  /// A TRUE play count, from the play-event log.
  final int count;

  /// ESTIMATED listening seconds for this song — the sum of how long each of its
  /// plays ran, taken as the gap to the next play (capped so an idle gap isn't
  /// counted as listening). An estimate, not a stored duration, so it answers
  /// "which song did I spend the most TIME on" without inventing per-play data.
  final int seconds;
}

/// Everything the raw play-event log can tell us that the last-play history
/// cannot: real play counts, when you listen, and your sessions.
class PlayStats {
  const PlayStats({
    required this.plays,
    required this.topSongs,
    required this.topByMinutes,
    required this.topArtists,
    required this.hourly,
    required this.weekday,
    required this.sessions,
    required this.longestSessionMin,
    required this.avgSessionMin,
    required this.longestDayMs,
    required this.longestDayMinutes,
    required this.currentStreak,
    required this.longestStreak,
    required this.discoveries,
  });

  /// Total logged plays in the range.
  final int plays;

  /// Songs by TRUE play count (how many times you pressed play).
  final List<PlayStat> topSongs;

  /// Songs by ESTIMATED listening TIME — the song you spent the most minutes on,
  /// which can differ from the most-pressed-play one (a long song played a few
  /// times can outweigh a short one on repeat).
  final List<PlayStat> topByMinutes;

  /// Artists by TRUE play count (not distinct-songs like the history proxy).
  final List<ArtistCount> topArtists;

  /// Plays per hour of day, 24 buckets (0 = midnight).
  final List<int> hourly;

  /// Plays per weekday, 7 buckets (0 = Monday).
  final List<int> weekday;

  final int sessions;
  final int longestSessionMin;
  final int avgSessionMin;

  /// Your biggest listening day: the local day-start epoch ms with the most
  /// estimated listening time, and how many minutes that was. 0 when no data.
  final int longestDayMs;
  final int longestDayMinutes;

  /// Consecutive days (ending today or yesterday) with at least one play —
  /// all-time, not range-scoped, since a streak is a daily-consistency idea.
  final int currentStreak;
  final int longestStreak;

  /// Songs whose FIRST-EVER play falls inside the range — new songs discovered.
  final int discoveries;

  bool get hasData => plays > 0;

  int get favoriteHour {
    var best = 0;
    for (var h = 1; h < 24; h++) {
      if (hourly[h] > hourly[best]) best = h;
    }
    return best;
  }

  int get favoriteWeekday {
    var best = 0;
    for (var d = 1; d < 7; d++) {
      if (weekday[d] > weekday[best]) best = d;
    }
    return best;
  }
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
    this.plays,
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

  /// True play-count stats from the event log, when there are any. Null/empty
  /// on an older install whose log has not filled yet — the rest still shows.
  final PlayStats? plays;

  bool get isEmpty =>
      allTimeSongs == 0 && recentlyPlayed.isEmpty && likedCount == 0 && (plays?.hasData != true);

  /// Whether there is enough listening to show the Recap. The Recap builds its
  /// cards from the play log (newer and sparser than the all-time totals), so
  /// with fewer than [kRecapMinSongs] distinct played songs it reads as broken —
  /// a one-song "recap". Hidden until then, the way Spotify only offers Wrapped
  /// once you have listened enough. Matches web's recapReady.
  bool get recapReady => (plays?.topSongs.length ?? 0) >= kRecapMinSongs;
}

/// Distinct played songs needed before the Recap is offered. Matches web's
/// RECAP_MIN_SONGS so the two platforms agree.
const int kRecapMinSongs = 5;

/// The account's historical floor, frozen ONCE — see web lib/insights. The old
/// `totals` merged by MAX across devices, so every synced device holds roughly
/// the same inflated number and summing them would multiply it. Freezing that
/// once and counting only per-device deltas afterwards gives an exact combined
/// total without double-counting the shared history.
class DeviceBaseline {
  const DeviceBaseline({
    required this.seconds,
    required this.songs,
    required this.days,
    required this.since,
    required this.migratedAt,
  });
  final int seconds;
  final int songs;
  final int days;
  final int since;
  final int migratedAt;

  factory DeviceBaseline.fromJson(Map<String, dynamic> j) => DeviceBaseline(
        seconds: (j['seconds'] as num?)?.toInt() ?? 0,
        songs: (j['songs'] as num?)?.toInt() ?? 0,
        days: (j['days'] as num?)?.toInt() ?? 0,
        since: (j['since'] as num?)?.toInt() ?? 0,
        migratedAt: (j['migratedAt'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'seconds': seconds,
        'songs': songs,
        'days': days,
        'since': since,
        'migratedAt': migratedAt,
      };
}

/// One device's slot: its listening since the baseline, plus its capped log.
class DeviceStatsDoc {
  const DeviceStatsDoc({
    required this.dSeconds,
    required this.dSongs,
    required this.since,
    required this.events,
  });
  final int dSeconds;
  final int dSongs;
  final int since;
  final List<PlayEvent> events;

  factory DeviceStatsDoc.fromJson(Map<String, dynamic> j) => DeviceStatsDoc(
        dSeconds: (j['dSeconds'] as num?)?.toInt() ?? 0,
        dSongs: (j['dSongs'] as num?)?.toInt() ?? 0,
        since: (j['since'] as num?)?.toInt() ?? 0,
        events: (j['events'] as List?)
                ?.whereType<Map>()
                .map((m) => PlayEvent.fromJson(Map<String, dynamic>.from(m)))
                .toList() ??
            const [],
      );
}

/// The account's combined totals + unioned play log, across every device — the
/// twin of web's mergeDeviceStats. Sums device deltas onto the frozen baseline
/// (never double-counting on re-sync) and concatenates the logs for combined
/// top songs / hours / streaks. Active days = the pre-baseline count plus the
/// distinct days seen in events AFTER the baseline (no overlap to double-count).
({Stats stats, List<PlayEvent> events}) mergeDeviceStats(
  DeviceBaseline baseline,
  List<DeviceStatsDoc> docs,
) {
  var seconds = baseline.seconds;
  var songs = baseline.songs;
  var since = baseline.since > 0 ? baseline.since : 1 << 62;
  final events = <PlayEvent>[];

  for (final d in docs) {
    if (d.dSeconds > 0) seconds += d.dSeconds; // a glitchy negative never subtracts
    if (d.dSongs > 0) songs += d.dSongs;
    if (d.since > 0 && d.since < since) since = d.since;
    events.addAll(d.events);
  }

  final postDays = <int>{};
  for (final e in events) {
    if (e.ts > baseline.migratedAt) postDays.add(_dayIndexMs(e.ts));
  }

  return (
    stats: Stats(
      seconds: seconds,
      songs: songs,
      days: baseline.days + postDays.length,
      since: since == 1 << 62 ? 0 : since,
    ),
    events: events,
  );
}

int _dayIndexMs(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return DateTime(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
}

/// One song in the generated "On Repeat" mix.
class RecTrack {
  const RecTrack(this.videoId, this.title, this.artist, this.art);
  final String videoId;
  final String? title;
  final String? artist;
  final String? art;
}

class _RecAgg {
  int count = 0;
  int today = 0;
  int last = 0;
  String? t;
  String? a;
  /// A PLAYABLE id for this song, if any play ever resolved one. The bucket is
  /// keyed by name, which is not something that can be handed to a player.
  String? playable;
}

/// "On Repeat" — the songs you play the most, leaning toward today, built from
/// the play log (the twin of web's lib/recommend). Heavy rotation, NOT new-song
/// discovery (which needs data the app does not have). Play count is the main
/// signal; today's repeats are weighted, liked songs get a nudge, stale ones
/// fade, and one-offs are excluded. Pure and cheap — no storage, no network.
List<RecTrack> recommendTracks(
  List<PlayEvent> events,
  List<SongEntry> songs,
  DateTime now, {
  int limit = 40,
}) {
  if (events.isEmpty) return const [];
  final byId = {for (final s in songs) s.videoId: s};
  final todayStart = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;

  // ONE SONG, ONE ROW. The events arriving here do not agree on what a song is
  // called: the play log holds a YouTube video id (it only logs once one has
  // resolved), while the synthetic events built from song history hold that
  // entry's key, which is a `q:` NAME key for any song whose YouTube match was
  // refused. The same song reached both ways used to aggregate twice and show
  // up twice in On Repeat, each copy with its own artwork. Bucket by name —
  // the one identity both kinds of event can produce — and keep a real id for
  // the row to be played with. songs_service.keyFor does the same for history.
  final agg = <String, _RecAgg>{};
  for (final e in events) {
    if (e.videoId.isEmpty || e.ts <= 0) continue;
    final key = nameKey(e.title ?? '', e.artist) ?? e.videoId;
    final a = agg.putIfAbsent(key, () => _RecAgg()
      ..t = e.title
      ..a = e.artist);
    a.count++;
    if (e.ts >= todayStart) a.today++;
    if (e.ts > a.last) a.last = e.ts;
    a.t ??= e.title;
    a.a ??= e.artist;
    a.playable ??= isNameKey(e.videoId) ? null : e.videoId;
  }

  final nowMs = now.millisecondsSinceEpoch;
  final scored = <({String id, double score})>[];
  agg.forEach((id, a) {
    final entry = byId[a.playable ?? id] ?? byId[id];
    final liked = ((entry?.likedAt ?? 0) > 0) ? 1 : 0;
    // Drop only a STALE one-off (played once, not in a fortnight, not liked);
    // everything you actually return to makes the mix, and ranking floats your
    // heavy rotation to the top.
    final recent = (nowMs - a.last) <= 14 * 86400000;
    if (!(a.count >= 2 || a.today >= 1 || liked == 1 || recent)) return;
    final staleDays = ((nowMs - a.last) / 86400000).clamp(0.0, double.infinity);
    final score = a.count + a.today * 2 + liked * 3 - staleDays * 0.15;
    scored.add((id: id, score: score));
  });
  scored.sort((x, y) => y.score.compareTo(x.score));

  return [
    for (final s in scored.take(limit))
      () {
        final a = agg[s.id];
        // The playable id when a play ever resolved one, otherwise the name
        // key — which is what history files this song under, and what the
        // queue resolves on its own when it reaches the song.
        final id = a?.playable ?? s.id;
        final entry = byId[id] ?? byId[s.id];
        return RecTrack(
          id,
          entry?.title ?? a?.t,
          entry?.artist ?? a?.a,
          entry?.artUrl,
        );
      }(),
  ];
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
  List<PlayEvent> events = const [],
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
    plays: _computePlayStats(events, startMs, now),
  );
}

/// Streaks (all-time) + first-time discoveries (in range), from the event log.
/// Streaks: distinct LOCAL days with any play; current counts back from today.
({int current, int longest, int discoveries}) _streaksAndDiscoveries(
    List<PlayEvent> events, int startMs, DateTime now) {
  final firstSeen = <String, int>{};
  final daySet = <DateTime>{};
  for (final e in events) {
    if (e.ts <= 0) continue;
    final cur = firstSeen[e.videoId];
    if (cur == null || e.ts < cur) firstSeen[e.videoId] = e.ts;
    final d = DateTime.fromMillisecondsSinceEpoch(e.ts);
    daySet.add(DateTime(d.year, d.month, d.day));
  }
  final discoveries = firstSeen.values.where((ts) => ts >= startMs).length;

  final days = daySet.toList()..sort();
  var longest = days.isEmpty ? 0 : 1;
  var run = longest;
  for (var i = 1; i < days.length; i++) {
    run = days[i].difference(days[i - 1]).inDays == 1 ? run + 1 : 1;
    if (run > longest) longest = run;
  }
  final today = DateTime(now.year, now.month, now.day);
  var cursor = daySet.contains(today) ? today : today.subtract(const Duration(days: 1));
  var current = 0;
  while (daySet.contains(cursor)) {
    current++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return (current: current, longest: longest, discoveries: discoveries);
}

/// A single play counts for at most this long, so an idle gap (a break, an
/// overnight pause between two logged plays) is not read as continuous listening.
const int _playCapMs = 8 * 60 * 1000;

/// The last play in the log has no "next play" to measure against, so it is
/// credited a nominal song length (~3.5 min).
const int _typicalPlayMs = 210 * 1000;

/// Real play-count analytics from the event log, for events in the range.
PlayStats _computePlayStats(List<PlayEvent> events, int startMs, DateTime now) {
  final sd = _streaksAndDiscoveries(events, startMs, now);
  final inRange = events.where((e) => e.ts >= startMs && e.ts > 0).toList()
    ..sort((a, b) => a.ts.compareTo(b.ts));
  if (inRange.isEmpty) {
    return PlayStats(
      plays: 0,
      topSongs: const [],
      topByMinutes: const [],
      topArtists: const [],
      // Full-length zero buckets, not empty lists: favoriteHour/favoriteWeekday
      // index hourly[0..23]/weekday[0..6] and would RangeError on an empty log
      // if a caller ever read them without a hasData guard.
      hourly: List<int>.filled(24, 0),
      weekday: List<int>.filled(7, 0),
      sessions: 0,
      longestSessionMin: 0,
      avgSessionMin: 0,
      longestDayMs: 0,
      longestDayMinutes: 0,
      currentStreak: sd.current,
      longestStreak: sd.longest,
      discoveries: sd.discoveries,
    );
  }

  final songCounts = <String, PlayStat>{};
  final songSeconds = <String, int>{}; // estimated listening seconds per song
  final artistCounts = <String, int>{};
  final dayMs = <int, int>{}; // day-start epoch ms → estimated listening ms
  final hourly = List<int>.filled(24, 0);
  final weekday = List<int>.filled(7, 0);

  for (var i = 0; i < inRange.length; i++) {
    final e = inRange[i];
    final prev = songCounts[e.videoId];
    // Recover the real credit from a "Song | Artist | Show" title, so Recap
    // shows the singer even for plays logged with the uploader channel (e.g.
    // "T-Series") before this — the full title is stored, so it's fixable here.
    final artist =
        (e.title != null ? artistFromVideoTitle(e.title!, e.artist) : null) ??
            e.artist;
    // How long this play ran: the gap to the next play, capped so an idle gap
    // (a break, an overnight pause) isn't counted as listening; the last play
    // has no "next", so it gets a nominal song length.
    final int dur = i + 1 < inRange.length
        ? (inRange[i + 1].ts - e.ts).clamp(0, _playCapMs).toInt()
        : _typicalPlayMs;
    songSeconds[e.videoId] = (songSeconds[e.videoId] ?? 0) + dur ~/ 1000;
    songCounts[e.videoId] = PlayStat(
        e.videoId, e.title ?? prev?.title, artist ?? prev?.artist, (prev?.count ?? 0) + 1,
        seconds: songSeconds[e.videoId]!);
    final a = (artist ?? '').trim();
    if (a.isNotEmpty) artistCounts[a] = (artistCounts[a] ?? 0) + 1;
    final dt = DateTime.fromMillisecondsSinceEpoch(e.ts);
    final dayStart = DateTime(dt.year, dt.month, dt.day).millisecondsSinceEpoch;
    dayMs[dayStart] = (dayMs[dayStart] ?? 0) + dur;
    hourly[dt.hour] += 1;
    weekday[(dt.weekday - 1) % 7] += 1; // DateTime.weekday: Mon=1..Sun=7
  }

  final topSongs = songCounts.values.toList()..sort((a, b) => b.count.compareTo(a.count));
  final topByMinutes = songCounts.values.toList()..sort((a, b) => b.seconds.compareTo(a.seconds));
  final topArtists = artistCounts.entries.map((e) => ArtistCount(e.key, e.value)).toList()
    ..sort((a, b) => b.songs.compareTo(a.songs));

  // The biggest listening day: the day whose plays summed to the most time.
  var longestDayMs = 0, longestDayLen = 0;
  dayMs.forEach((day, ms) {
    if (ms > longestDayLen) {
      longestDayLen = ms;
      longestDayMs = day;
    }
  });

  // Sessions: a gap of more than 30 minutes starts a new one.
  const gapMs = 30 * 60 * 1000;
  var sessions = 1;
  var sessionStart = inRange.first.ts;
  var longest = 0;
  final lengths = <int>[];
  for (var i = 1; i < inRange.length; i++) {
    if (inRange[i].ts - inRange[i - 1].ts > gapMs) {
      final len = inRange[i - 1].ts - sessionStart;
      lengths.add(len);
      if (len > longest) longest = len;
      sessions += 1;
      sessionStart = inRange[i].ts;
    }
  }
  final lastLen = inRange.last.ts - sessionStart;
  lengths.add(lastLen);
  if (lastLen > longest) longest = lastLen;
  final avg = lengths.isEmpty ? 0 : lengths.reduce((a, b) => a + b) ~/ lengths.length;

  return PlayStats(
    plays: inRange.length,
    topSongs: topSongs.take(20).toList(),
    topByMinutes: topByMinutes.take(20).toList(),
    topArtists: topArtists.take(20).toList(),
    hourly: hourly,
    weekday: weekday,
    sessions: sessions,
    longestSessionMin: longest ~/ 60000,
    avgSessionMin: avg ~/ 60000,
    longestDayMs: longestDayMs,
    longestDayMinutes: longestDayLen ~/ 60000,
    currentStreak: sd.current,
    longestStreak: sd.longest,
    discoveries: sd.discoveries,
  );
}
