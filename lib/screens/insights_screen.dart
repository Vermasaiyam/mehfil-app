import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart' show songsService, playLog, statsService, syncService;
import '../services/insights.dart';
import '../services/play_log.dart';
import '../services/songs_service.dart';
import '../services/stats_service.dart';
import '../theme.dart';
import 'recap_screen.dart';

/// MEHFIL Insights — your listening summarised, any day. Built entirely from
/// data the app already keeps (see services/insights.dart); nothing invented.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  InsightsRange _range = InsightsRange.all;
  late Future<(List<SongEntry>, List<PlayEvent>, Stats)> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<(List<SongEntry>, List<PlayEvent>, Stats)> _load() async {
    final songs = await songsService.all();
    // Signed in: the ACCOUNT view — every device's listening summed and their
    // play logs unioned. Falls back to this device's own when signed out or the
    // read fails, so the screen is never blank.
    final combined = await syncService.fetchCombinedInsights();
    final events = combined?.events ?? await playLog.events();
    final totals = combined?.stats ?? await statsService.read();
    return (songs, events, totals);
  }

  // isNotEmpty, not `??`: a blank artUrl ("") isn't null, so `??` kept it and
  // the row showed no cover — fall through to the videoId thumbnail instead.
  static String _thumb(SongEntry s) => (s.artUrl != null && s.artUrl!.isNotEmpty)
      ? s.artUrl!
      : 'https://i.ytimg.com/vi/${s.videoId}/mqdefault.jpg';

  @override
  Widget build(BuildContext context) {
    // The combined account totals (from the future) when available; this
    // device's live figures until they land, and for a guest.
    final watchedStats = context.watch<StatsService>().stats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Insights'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      // top: false — the AppBar already clears the status bar; this keeps the
      // scrolling content off the bottom gesture bar / home indicator.
      body: SafeArea(
        top: false,
        child: FutureBuilder<(List<SongEntry>, List<PlayEvent>, Stats)>(
        future: _data,
        builder: (context, snap) {
          final songs = snap.data?.$1 ?? const <SongEntry>[];
          final events = snap.data?.$2 ?? const <PlayEvent>[];
          final stats = snap.data?.$3 ?? watchedStats;
          final data = computeInsights(songs, stats,
              range: _range, now: DateTime.now(), events: events);
          // The Recap is ALWAYS all-time (RecapScreen ignores the chip), so gate
          // its card on all-time readiness — otherwise narrowing the range to
          // "Today" hid an available Recap. Reuse `data` when already all-time.
          final recapReady = (_range == InsightsRange.all
                  ? data
                  : computeInsights(songs, stats,
                      range: InsightsRange.all, now: DateTime.now(), events: events))
              .recapReady;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              _rangeChips(),
              const SizedBox(height: 14),
              // Hidden until there is a real top-five to show — a one-song "recap"
              // reads as broken. Appears on its own once you have listened enough.
              if (recapReady) ...[
                GestureDetector(
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const RecapScreen())),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF2D55), Color(0xFF6A00F4)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 24),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('Play your Recap',
                              style: TextStyle(
                                  color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800)),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            color: Colors.white.withValues(alpha: 0.8), size: 22),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],
              if (data.isEmpty)
                _empty()
              else ...[
                _headline(data, loading: !snap.hasData),
                const SizedBox(height: 24),
                _overviewGrid(data),
                const SizedBox(height: 28),
                if (data.plays?.hasData == true) ...[
                  _patternCard(data.plays!, data.allTimeSeconds),
                  const SizedBox(height: 28),
                  if (data.plays!.topSongs.isNotEmpty) ...[
                    _sectionTitle('Top songs', data.range.label),
                    const SizedBox(height: 12),
                    ...data.plays!.topSongs.take(10).toList().asMap().entries.map(
                          (e) => _topSongRow(e.key + 1, e.value),
                        ),
                    const SizedBox(height: 28),
                  ],
                  _sectionTitle('When you listen', data.range.label),
                  const SizedBox(height: 12),
                  _hoursChart(data.plays!.hourly),
                  const SizedBox(height: 28),
                ],
                if (data.topArtists.isNotEmpty) ...[
                  _sectionTitle('Top artists', data.range.label),
                  const SizedBox(height: 12),
                  ...data.topArtists.take(10).toList().asMap().entries.map(
                        (e) => _artistRow(e.key + 1, e.value),
                      ),
                  const SizedBox(height: 28),
                ],
                if (data.recentlyPlayed.isNotEmpty) ...[
                  _sectionTitle('Recently played', data.range.label),
                  const SizedBox(height: 12),
                  ...data.recentlyPlayed.take(10).map((s) => _songRow(s)),
                  const SizedBox(height: 28),
                ],
                if (data.mostRecentLiked.isNotEmpty) ...[
                  _sectionTitle('Recently liked', data.range.label),
                  const SizedBox(height: 12),
                  ...data.mostRecentLiked.take(10).map((s) => _songRow(s)),
                  const SizedBox(height: 24),
                ],
              ],
              _footnote(),
            ],
          );
        },
      ),
      ),
    );
  }

  Widget _rangeChips() {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final r in InsightsRange.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(r.label),
                selected: _range == r,
                showCheckmark: false,
                labelStyle: TextStyle(
                  color: _range == r ? AppInk.c900 : Cream.c400,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
                selectedColor: Gold.c400,
                backgroundColor: AppInk.c600,
                side: BorderSide.none,
                onSelected: (_) => setState(() => _range = r),
              ),
            ),
        ],
      ),
    );
  }

  Widget _headline(Insights d, {required bool loading}) {
    // The one big number: total time listened, all-time (seconds cannot be
    // split by range — see insights.dart).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('You have listened for',
            style: TextStyle(color: Cream.c400, fontSize: 14)),
        const SizedBox(height: 4),
        // While the account-wide total is still loading, this device's own
        // (smaller) figure is all we have — and showing it, then jumping to the
        // combined total a beat later, read as a glitch. Hold a placeholder
        // until the real number lands; signed out / offline it resolves at once.
        if (loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text('· · ·',
                style: TextStyle(
                    color: Gold.c400.withValues(alpha: 0.5),
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                    height: 1.1)),
          )
        else ...[
          Text(StatsService.humanTime(d.allTimeSeconds),
              style: TextStyle(
                  color: Gold.c400,
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  height: 1.1)),
          const SizedBox(height: 2),
          Text('${d.allTimeSongs} songs · ${d.activeDays} days with Mehfil',
              style: TextStyle(color: Cream.c600, fontSize: 13)),
        ],
      ],
    );
  }

  Widget _overviewGrid(Insights d) {
    final label = d.range == InsightsRange.all ? 'all time' : d.range.label.toLowerCase();
    final tiles = [
      _stat('${d.songsInRange}', 'songs played', label),
      _stat('${d.uniqueArtists}', 'artists', label),
      _stat('${d.likedCount}', 'liked', label),
    ];
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          Expanded(child: tiles[i]),
          if (i < tiles.length - 1) const SizedBox(width: 12),
        ],
      ],
    );
  }

  Widget _stat(String value, String label, String sub) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
      decoration: BoxDecoration(
        color: AppInk.c600,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  color: Cream.c50, fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(color: Cream.c400, fontSize: 12)),
          Text(sub,
              textAlign: TextAlign.center,
              style: TextStyle(color: Cream.c600, fontSize: 10.5)),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, String range) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title,
            style: TextStyle(
                color: Cream.c50, fontSize: 18, fontWeight: FontWeight.w700)),
        Text(range, style: TextStyle(color: Cream.c600, fontSize: 12)),
      ],
    );
  }

  Widget _artistRow(int rank, ArtistCount a) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text('$rank',
                style: TextStyle(
                    color: rank <= 3 ? Gold.c400 : Cream.c600,
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(a.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: Cream.c50, fontSize: 15, fontWeight: FontWeight.w600)),
          ),
          Text('${a.songs} ${a.songs == 1 ? "song" : "songs"}',
              style: TextStyle(color: Cream.c400, fontSize: 12.5)),
        ],
      ),
    );
  }

  Widget _songRow(SongEntry s) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(_thumb(s),
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                    width: 44,
                    height: 44,
                    color: AppInk.c600,
                    child: Icon(Icons.music_note, color: Cream.c600, size: 20))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Cream.c50, fontSize: 14.5, fontWeight: FontWeight.w600)),
                if ((s.artist ?? '').isNotEmpty)
                  Text(s.artist!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Cream.c400, fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  static String _hourLabel(int h) {
    final ampm = h < 12 ? 'am' : 'pm';
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh$ampm';
  }

  /// "Sat, 23 Aug" for the biggest listening day.
  static String _dayLabel(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';
  }

  /// [allTimeSeconds] is the MEASURED listening total — the big number at the
  /// top of this screen. The figures in this card are ESTIMATES, worked out from
  /// the gaps between plays (see insights.dart), so on a short history they can
  /// overshoot it and the card then contradicted the number right above it
  /// ("you have listened for 22 min" over "your biggest day: 26 min"). Nothing
  /// here can be longer than everything ever listened to, so nothing here is
  /// allowed to claim it is.
  Widget _patternCard(PlayStats p, int allTimeSeconds) {
    final capMin = allTimeSeconds ~/ 60;
    final dayMin = min(p.longestDayMinutes, capMin);
    final sessionMin = min(p.longestSessionMin, capMin);
    final chips = <(String, String)>[
      ('${p.plays}', 'plays'),
      ('${p.sessions}', p.sessions == 1 ? 'session' : 'sessions'),
      if (sessionMin > 0) ('${sessionMin}m', 'longest'),
      if (p.discoveries > 0) ('${p.discoveries}', 'new songs'),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppInk.c600, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'You listen most on ${_days[p.favoriteWeekday]}s, around ${_hourLabel(p.favoriteHour)}.',
            style: TextStyle(color: Cream.c50, fontSize: 14.5, fontWeight: FontWeight.w600),
          ),
          if (p.longestDayMs > 0 && dayMin > 0) ...[
            const SizedBox(height: 6),
            Text(
              '📅 Your biggest day: ${_dayLabel(p.longestDayMs)} · $dayMin min of music',
              style: TextStyle(color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
          if (p.topByMinutes.isNotEmpty &&
              p.topByMinutes.first.seconds >= 60 &&
              capMin > 0) ...[
            const SizedBox(height: 6),
            Text(
              '🎧 Most time on one song: "${p.topByMinutes.first.title ?? 'a song'}" · ${min((p.topByMinutes.first.seconds / 60).round(), capMin)} min',
              style: TextStyle(color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (p.currentStreak > 0) ...[
            const SizedBox(height: 6),
            Text(
              '🔥 ${p.currentStreak}-day listening streak'
              '${p.longestStreak > p.currentStreak ? " · best ${p.longestStreak}" : ""}',
              style: TextStyle(color: Gold.c400, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [for (final c in chips) _miniStat(c.$1, c.$2)],
          ),
        ],
      ),
    );
  }

  Widget _miniStat(String v, String l) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(v, style: TextStyle(color: Gold.c400, fontSize: 20, fontWeight: FontWeight.w800)),
          Text(l, style: TextStyle(color: Cream.c400, fontSize: 11.5)),
        ],
      );

  Widget _topSongRow(int rank, PlayStat s) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text('$rank',
                style: TextStyle(
                    color: rank <= 3 ? Gold.c400 : Cream.c600,
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title ?? 'Unknown',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Cream.c50, fontSize: 14.5, fontWeight: FontWeight.w600)),
                if ((s.artist ?? '').isNotEmpty)
                  Text(s.artist!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Cream.c400, fontSize: 12.5)),
              ],
            ),
          ),
          Text('${s.count} ${s.count == 1 ? "play" : "plays"}',
              style: TextStyle(color: Cream.c400, fontSize: 12.5)),
        ],
      ),
    );
  }

  Widget _hoursChart(List<int> hourly) {
    final peak = hourly.fold<int>(1, (m, v) => v > m ? v : m);
    return Column(
      children: [
        SizedBox(
          height: 84,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Container(
                      height: (hourly[h] / peak * 78).clamp(2, 78).toDouble(),
                      decoration: BoxDecoration(
                        color: hourly[h] > 0 ? Gold.c400 : AppInk.c600,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final l in ['12am', '6am', '12pm', '6pm', '11pm'])
              Text(l, style: TextStyle(color: Cream.c600, fontSize: 10)),
          ],
        ),
      ],
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(Icons.insights_rounded, color: Cream.c600, size: 48),
          const SizedBox(height: 16),
          Text('Nothing to show yet',
              style: TextStyle(
                  color: Cream.c50, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text('Play a few songs and your listening will gather here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Cream.c400, fontSize: 14)),
        ],
      ),
    );
  }

  Widget _footnote() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        'Counted on your own device from your listening. Top artists are ranked '
        'by how many of their songs you have played.',
        style: TextStyle(color: Cream.c600, fontSize: 11.5, height: 1.4),
      ),
    );
  }
}
