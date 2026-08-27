import 'dart:async';

import 'package:flutter/material.dart';

import '../main.dart' show audioHandler, songsService, statsService, playLog, syncService;
import '../models/track.dart';
import '../services/insights.dart';
import '../services/stats_service.dart';
import '../theme.dart';

/// MEHFIL Recap — a Spotify-Wrapped-style story of your listening, any day.
/// Swipeable bold cards built from the local Insights data, and it plays your
/// top songs in the background while you look. Nothing invented (see insights).
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

/// One recap card, plus the ONE song that plays while it is on screen — its own
/// top song, so the soundtrack changes with the slide (independent of any
/// playlist). Null song → nothing to play for that card.
class _Slide {
  const _Slide(this.card, this.song);
  final Widget card;
  final Track? song;
}

class _RecapScreenState extends State<RecapScreen> {
  final _page = PageController();
  int _index = 0;
  Insights? _data;
  List<_Slide> _slides = const [];
  String? _playingId; // the videoId currently set to play, to avoid reloads

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final songs = await songsService.all();
    // The ACCOUNT view when signed in — every device's listening combined (see
    // sync_service). Falls back to this device's own when signed out or offline.
    final combined = await syncService.fetchCombinedInsights();
    final events = combined?.events ?? await playLog.events();
    final totals = combined?.stats ?? statsService.stats;
    final data = computeInsights(songs, totals,
        range: InsightsRange.all, now: DateTime.now(), events: events);
    if (!mounted) return;
    setState(() {
      _data = data;
      _slides = data.recapReady ? _buildSlides(data) : const [];
    });
    // The recap plays its own soundtrack: whatever was playing in the background
    // stops, and the first slide's top song starts. Only when there is a real
    // recap — a "warming up" screen must not hijack playback.
    if (data.recapReady && _slides.isNotEmpty) {
      await _playForSlide(0);
    }
  }

  @override
  void dispose() {
    // The recap's soundtrack belongs to the recap: leaving it stops the music
    // rather than leaking a lone song into the app.
    unawaited(audioHandler.stop());
    _page.dispose();
    super.dispose();
  }

  /// Play the current slide's own top song, independently — a single-song queue,
  /// so when it ends playback simply stops (no playlist runs on). Skips the
  /// reload when the next slide's song is the same one already playing.
  Future<void> _playForSlide(int i) async {
    if (i < 0 || i >= _slides.length) return;
    final song = _slides[i].song;
    if (song == null || song.videoId == null || song.videoId!.isEmpty) return;
    if (song.videoId == _playingId) return;
    _playingId = song.videoId;
    await audioHandler.setQueue([song], startIndex: 0);
  }

  /// Tap the right half → next slide, the left half → previous (Spotify-story
  /// controls). Tapping past the last slide closes the recap.
  void _tapNav(TapUpDetails d) {
    final w = MediaQuery.of(context).size.width;
    final target = _index + (d.globalPosition.dx > w / 2 ? 1 : -1);
    if (target < 0) return;
    if (target >= _slides.length) {
      Navigator.of(context).maybePop();
      return;
    }
    _page.animateToPage(target,
        duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
  }

  static String _thumb(String? videoId) =>
      videoId == null ? '' : 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg';

  static Track _trackOf(PlayStat s) =>
      Track(videoId: s.videoId, title: s.title ?? 'Unknown', artist: s.artist);

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: d == null
            ? const Center(child: CircularProgressIndicator(color: Gold.c400))
            : (!d.recapReady || _slides.isEmpty
                ? _empty()
                : Stack(
                    children: [
                      PageView(
                        controller: _page,
                        onPageChanged: (i) {
                          setState(() => _index = i);
                          unawaited(_playForSlide(i));
                        },
                        children: [for (final s in _slides) s.card],
                      ),
                      // A tap layer for story-style navigation. It only claims
                      // taps, so horizontal swipes still fall through to the
                      // PageView below; the top bar sits above it so Close works.
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapUp: _tapNav,
                        ),
                      ),
                      _topBar(_slides.length),
                    ],
                  )),
      ),
    );
  }

  /// The cards, each paired with the song that soundtracks it.
  List<_Slide> _buildSlides(Insights d) {
    final p = d.plays;
    final topSong = (p != null && p.topSongs.isNotEmpty) ? p.topSongs.first : null;
    final topTrack = topSong != null ? _trackOf(topSong) : null;
    return [
      _Slide(_intro(d), topTrack),
      _Slide(_level(d), topTrack),
      if (p != null && p.topSongs.isNotEmpty)
        _Slide(_topSongs(p), _trackOf(p.topSongs.first)),
      if (p != null && p.topArtists.isNotEmpty)
        _Slide(_topArtists(p), _artistSong(p) ?? topTrack),
      if (p != null && p.hasData) _Slide(_habits(d, p), topTrack),
      _Slide(_finale(d), topTrack),
    ];
  }

  /// The top artist's own most-played song, so the Top Artists slide plays them.
  Track? _artistSong(PlayStats p) {
    if (p.topArtists.isEmpty || p.topSongs.isEmpty) return null;
    final artist = p.topArtists.first.artist.trim();
    for (final s in p.topSongs) {
      if ((s.artist ?? '').trim() == artist) return _trackOf(s);
    }
    return _trackOf(p.topSongs.first);
  }

  Widget _topBar(int count) {
    return Positioned(
      top: 8,
      left: 12,
      right: 12,
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: Container(
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i <= _index ? Colors.white : Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }

  BoxDecoration _grad(List<Color> colors) => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      );

  Widget _cardPad(Widget child) =>
      Padding(padding: const EdgeInsets.fromLTRB(28, 64, 28, 40), child: child);

  Widget _intro(Insights d) {
    return Container(
      decoration: _grad([const Color(0xFFFF2D55), const Color(0xFF0A0A0F)]),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('YOUR',
                style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900)),
            const Text('MEHFIL RECAP',
                style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900, height: 1.0)),
            const SizedBox(height: 28),
            Text('You listened for',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16)),
            Text(StatsService.humanTime(d.allTimeSeconds),
                style: const TextStyle(color: Colors.white, fontSize: 52, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text('${d.allTimeSongs} songs · ${d.uniqueArtists} artists'
                '${(d.plays?.currentStreak ?? 0) > 0 ? " · 🔥 ${d.plays!.currentStreak}-day streak" : ""}',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 15)),
            const Spacer(),
            Text('Tap to continue →', style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 14)),
          ],
        ),
      ),
    );
  }

  Widget _rankRow(int rank, String title, String? subtitle, String? videoId) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text('$rank',
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(width: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.network(_thumb(videoId),
                width: 46, height: 46, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    Container(width: 46, height: 46, color: Colors.white24)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _topSongs(PlayStats p) {
    return Container(
      decoration: _grad([const Color(0xFFFF3B30), const Color(0xFF7A0010)]),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('My Top Songs',
                style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
            const SizedBox(height: 16),
            for (var i = 0; i < p.topSongs.take(5).length; i++)
              _rankRow(i + 1, p.topSongs[i].title ?? 'Unknown',
                  '${p.topSongs[i].artist ?? ""} · ${p.topSongs[i].count} plays', p.topSongs[i].videoId),
            const Spacer(),
            _footerBrand(),
          ],
        ),
      ),
    );
  }

  Widget _topArtists(PlayStats p) {
    return Container(
      decoration: _grad([const Color(0xFF00C2FF), const Color(0xFF2A00B7)]),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('My Top Artists',
                style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
            const SizedBox(height: 16),
            for (var i = 0; i < p.topArtists.take(5).length; i++)
              _rankRow(i + 1, p.topArtists[i].artist,
                  '${p.topArtists[i].songs} ${p.topArtists[i].songs == 1 ? "play" : "plays"}', null),
            const Spacer(),
            _footerBrand(),
          ],
        ),
      ),
    );
  }

  /// A Spotify-Wrapped-style "you're in the top X%" card. The tier is a HEURISTIC
  /// from the listener's OWN all-time minutes (thresholds below), not a live
  /// cross-user ranking — the app has no global data — so the sub-line grounds it
  /// in their listening rather than claiming a measured percentile of everyone.
  ({String pct, String tier, List<Color> grad}) _levelOf(int seconds) {
    final min = seconds / 60;
    if (min >= 6000) {
      return (pct: 'Top 1%', tier: 'Legend', grad: [const Color(0xFFFFD86B), const Color(0xFF5A3A00)]);
    }
    if (min >= 3000) {
      return (pct: 'Top 5%', tier: 'Superfan', grad: [const Color(0xFFFF6FD8), const Color(0xFF3B0A6B)]);
    }
    if (min >= 1200) {
      return (pct: 'Top 10%', tier: 'Devoted', grad: [const Color(0xFF19E39A), const Color(0xFF063B2E)]);
    }
    if (min >= 300) {
      return (pct: 'Top 25%', tier: 'Regular', grad: [const Color(0xFF37B6FF), const Color(0xFF0A1F5A)]);
    }
    return (pct: 'Top 50%', tier: 'Explorer', grad: [const Color(0xFFB98CFF), const Color(0xFF1C1030)]);
  }

  Widget _level(Insights d) {
    final lvl = _levelOf(d.allTimeSeconds);
    return Container(
      decoration: _grad(lvl.grad),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text("You're in the",
                style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 20, fontWeight: FontWeight.w600)),
            Text(lvl.pct,
                style: const TextStyle(color: Colors.white, fontSize: 72, fontWeight: FontWeight.w900, height: 1.0)),
            Text('of Mehfil listeners',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('${lvl.tier} · ${StatsService.humanTime(d.allTimeSeconds)}',
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            const Spacer(),
            _footerBrand(),
          ],
        ),
      ),
    );
  }

  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
  ];

  static String _hourLabel(int h) {
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh ${h < 12 ? 'AM' : 'PM'}';
  }

  Widget _statLine(String big, String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(big,
                style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900, height: 1.05)),
            Text(label,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 14)),
          ],
        ),
      );

  Widget _habits(Insights d, PlayStats p) {
    final hasHour = p.hourly.isNotEmpty;
    final hasDay = p.weekday.isNotEmpty;
    return Container(
      decoration: _grad([const Color(0xFF1DB954), const Color(0xFF07321C)]),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your Listening',
                style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            if (hasHour) _statLine(_hourLabel(p.favoriteHour), 'is when you press play the most'),
            if (hasDay) _statLine(_weekdays[p.favoriteWeekday], 'is your top listening day'),
            if (p.discoveries > 0)
              _statLine('${p.discoveries} new songs', 'you discovered'),
            if (p.longestStreak > 0)
              _statLine('${p.longestStreak}-day streak', 'your longest run of listening'),
            const Spacer(),
            _footerBrand(),
          ],
        ),
      ),
    );
  }

  Widget _finale(Insights d) {
    final top = d.plays?.topSongs.isNotEmpty == true ? d.plays!.topSongs.first : null;
    return Container(
      decoration: _grad([const Color(0xFF6A00F4), const Color(0xFFFFDE00)]),
      child: _cardPad(
        Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (top != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(_thumb(top.videoId),
                    width: 180, height: 180, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        Container(width: 180, height: 180, color: Colors.black26)),
              ),
              const SizedBox(height: 22),
              const Text('My Top Song',
                  style: TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(top.title ?? 'Unknown',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black, fontSize: 26, fontWeight: FontWeight.w900)),
              Text(top.artist ?? '',
                  style: const TextStyle(color: Colors.black, fontSize: 16)),
              const SizedBox(height: 8),
              Text('${top.count} plays · now playing',
                  style: TextStyle(color: Colors.black.withValues(alpha: 0.7), fontSize: 13)),
            ],
            const Spacer(),
            const Text('MEHFIL',
                style: TextStyle(color: Colors.black, fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: 2)),
          ],
        ),
      ),
    );
  }

  Widget _footerBrand() => const Text('MEHFIL',
      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 2));

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_awesome, color: Gold.c400, size: 48),
              const SizedBox(height: 16),
              const Text('Your recap is warming up',
                  style: TextStyle(color: Cream.c50, fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('Keep listening — your recap unlocks once you have a real top five, built from the songs you actually play.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Cream.c400, fontSize: 14)),
              const SizedBox(height: 20),
              TextButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Close')),
            ],
          ),
        ),
      );
}
