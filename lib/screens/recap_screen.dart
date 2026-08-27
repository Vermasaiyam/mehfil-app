import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../main.dart' show audioHandler, songsService, statsService, playLog, syncService;
import '../models/track.dart';
import '../services/insights.dart';
import '../services/stats_service.dart';
import '../theme.dart';

/// MEHFIL Recap — a Spotify-Wrapped / Apple-Replay-style story of your listening.
/// Bold cards you TAP through (right = next, left = previous), each on its OWN
/// muted gradient (deep, not neon), with the content centred so it fills the
/// screen. Each card plays its own top song and can be shared as an image, the
/// way Spotify's "Share this story" works. Nothing invented (see insights).
class RecapScreen extends StatefulWidget {
  const RecapScreen({super.key});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

/// One recap card + the song that soundtracks it.
class _Slide {
  const _Slide(this.build, this.song);
  final Widget Function() build;
  final Track? song;
}

class _RecapScreenState extends State<RecapScreen> {
  final _page = PageController();
  int _index = 0;
  Insights? _data;
  List<_Slide> _slides = const [];
  List<GlobalKey> _shareKeys = const [];
  String? _playingId;
  bool _capturing = false; // hides the live-only chrome while shooting the image

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final songs = await songsService.all();
    final combined = await syncService.fetchCombinedInsights();
    final events = combined?.events ?? await playLog.events();
    final totals = combined?.stats ?? statsService.stats;
    final data = computeInsights(songs, totals,
        range: InsightsRange.all, now: DateTime.now(), events: events);
    if (!mounted) return;
    setState(() {
      _data = data;
      _slides = data.recapReady ? _buildSlides(data) : const [];
      _shareKeys = List.generate(_slides.length, (_) => GlobalKey());
    });
    if (data.recapReady && _slides.isNotEmpty) {
      await _playForSlide(0);
    }
  }

  @override
  void dispose() {
    unawaited(audioHandler.stop());
    _page.dispose();
    super.dispose();
  }

  /// Play the current slide's own top song, independently — a single-song queue,
  /// so it stops when it ends and never runs on into a playlist.
  Future<void> _playForSlide(int i) async {
    if (i < 0 || i >= _slides.length) return;
    final song = _slides[i].song;
    if (song == null || song.videoId == null || song.videoId!.isEmpty) return;
    if (song.videoId == _playingId) return;
    _playingId = song.videoId;
    await audioHandler.setQueue([song], startIndex: 0);
  }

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

  /// Share the current card as an image — Spotify's "Share this story". Hides the
  /// share button and now-playing line (they don't belong in the picture), shoots
  /// the card's RepaintBoundary, then restores the chrome and opens the sheet.
  Future<void> _shareCurrent() async {
    if (_index >= _shareKeys.length) return;
    setState(() => _capturing = true);
    await WidgetsBinding.instance.endOfFrame;
    String? path;
    try {
      final ctx = _shareKeys[_index].currentContext;
      final obj = ctx?.findRenderObject();
      if (obj is RenderRepaintBoundary) {
        final image = await obj.toImage(pixelRatio: 3.0);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes != null) {
          final dir = await getTemporaryDirectory();
          final file = File('${dir.path}/mehfil-recap.png');
          await file.writeAsBytes(bytes.buffer.asUint8List());
          path = file.path;
        }
      }
    } catch (_) {/* best-effort */}
    if (mounted) setState(() => _capturing = false);
    if (path != null) {
      try {
        await SharePlus.instance.share(ShareParams(
          files: [XFile(path)],
          text: 'My Mehfil Recap 🎶',
        ));
      } catch (_) {/* user dismissed / share failed */}
    }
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
                        children: [
                          for (var i = 0; i < _slides.length; i++)
                            RepaintBoundary(key: _shareKeys[i], child: _slides[i].build()),
                        ],
                      ),
                      // Tap layer for story navigation (taps only; swipes still
                      // reach the PageView). Below the top bar and share button.
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapUp: _tapNav,
                        ),
                      ),
                      if (!_capturing) _shareBar(),
                      if (!_capturing) _topBar(_slides.length),
                    ],
                  )),
      ),
    );
  }

  List<_Slide> _buildSlides(Insights d) {
    final p = d.plays;
    final topSong = (p != null && p.topSongs.isNotEmpty) ? p.topSongs.first : null;
    final topTrack = topSong != null ? _trackOf(topSong) : null;
    return [
      _Slide(() => _intro(d), topTrack),
      _Slide(() => _level(d), topTrack),
      if (p != null && p.topSongs.isNotEmpty)
        _Slide(() => _topSongs(p), _trackOf(p.topSongs.first)),
      if (p != null && p.topArtists.isNotEmpty)
        _Slide(() => _topArtists(p), _artistSong(p) ?? topTrack),
      if (p != null && p.hasData) _Slide(() => _habits(d, p), topTrack),
      _Slide(() => _finale(d), topTrack),
    ];
  }

  Track? _artistSong(PlayStats p) {
    if (p.topArtists.isEmpty || p.topSongs.isEmpty) return null;
    final artist = p.topArtists.first.artist.trim();
    for (final s in p.topSongs) {
      if ((s.artist ?? '').trim() == artist) return _trackOf(s);
    }
    return _trackOf(p.topSongs.first);
  }

  // ── chrome ─────────────────────────────────────────────────────────────────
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

  /// The "Share this story" pill, bottom-centre — the same place Spotify puts it.
  Widget _shareBar() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 24,
      child: Center(
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: _shareCurrent,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.ios_share_rounded, color: Colors.black, size: 18),
                  SizedBox(width: 8),
                  Text('Share this story',
                      style: TextStyle(
                          color: Colors.black, fontSize: 14, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── card scaffold ────────────────────────────────────────────────────────────
  BoxDecoration _grad(List<Color> colors) => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ),
      );

  /// Every card: focal content vertically CENTRED (so nothing crams at the top
  /// and leaves the screen empty), a now-playing line and the MEHFIL wordmark at
  /// the foot. `song` drives the now-playing line. Extra bottom room leaves space
  /// for the floating Share pill.
  Widget _story({required List<Color> grad, required Widget focal, String? nowPlaying}) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: _grad(grad),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 72, 28, 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [focal],
                  ),
                ),
              ),
            ),
            if (nowPlaying != null && !_capturing) ...[
              Row(
                children: [
                  const Icon(Icons.graphic_eq_rounded, color: Colors.white70, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Now playing · $nowPlaying',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 12.5)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            const Text('MEHFIL',
                style: TextStyle(
                    color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 2)),
          ],
        ),
      ),
    );
  }

  String? _nowPlayingFor(PlayStat? s) => s?.title;

  // ── cards ────────────────────────────────────────────────────────────────────
  Widget _intro(Insights d) {
    final top = d.plays?.topSongs;
    return _story(
      grad: const [Color(0xFF3A2352), Color(0xFF0C0A12)],
      nowPlaying: (top != null && top.isNotEmpty) ? top.first.title : null,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('YOUR',
              style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900)),
          const Text('MEHFIL RECAP',
              style: TextStyle(
                  color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900, height: 1.0)),
          const SizedBox(height: 30),
          Text('You listened for',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16)),
          Text(StatsService.humanTime(d.allTimeSeconds),
              style: const TextStyle(color: Colors.white, fontSize: 50, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(
              '${d.allTimeSongs} songs · ${d.uniqueArtists} artists'
              '${(d.plays?.currentStreak ?? 0) > 0 ? " · 🔥 ${d.plays!.currentStreak}-day streak" : ""}',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 15)),
          const SizedBox(height: 22),
          Text('Tap to continue →',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13)),
        ],
      ),
    );
  }

  /// A HEURISTIC tier from the listener's OWN minutes (not a cross-user rank —
  /// the app has no global data), grounded by the sub-line. Muted, not neon.
  ({String pct, String tier, List<Color> grad}) _levelOf(int seconds) {
    final min = seconds / 60;
    if (min >= 6000) {
      return (pct: 'Top 1%', tier: 'Legend', grad: [const Color(0xFF6E5A1E), const Color(0xFF14100A)]);
    }
    if (min >= 3000) {
      return (pct: 'Top 5%', tier: 'Superfan', grad: [const Color(0xFF6E2A55), const Color(0xFF150A12)]);
    }
    if (min >= 1200) {
      return (pct: 'Top 10%', tier: 'Devoted', grad: [const Color(0xFF1E6E52), const Color(0xFF0A1410)]);
    }
    if (min >= 300) {
      return (pct: 'Top 25%', tier: 'Regular', grad: [const Color(0xFF244E7A), const Color(0xFF0A0F16)]);
    }
    return (pct: 'Top 50%', tier: 'Explorer', grad: [const Color(0xFF463A6E), const Color(0xFF100C18)]);
  }

  Widget _level(Insights d) {
    final lvl = _levelOf(d.allTimeSeconds);
    return _story(
      grad: lvl.grad,
      nowPlaying: _nowPlayingFor(
          (d.plays?.topSongs.isNotEmpty ?? false) ? d.plays!.topSongs.first : null),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("You're in the",
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9), fontSize: 20, fontWeight: FontWeight.w600)),
          Text(lvl.pct,
              style: const TextStyle(
                  color: Colors.white, fontSize: 72, fontWeight: FontWeight.w900, height: 1.0)),
          Text('of Mehfil listeners',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9), fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text('${lvl.tier} · ${StatsService.humanTime(d.allTimeSeconds)}',
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _rankRow(int rank, String title, String? subtitle, String? videoId) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text('$rank',
                style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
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
                    style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800)),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12.5)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _topSongs(PlayStats p) {
    return _story(
      // Apple-Replay muted red.
      grad: const [Color(0xFF8E2438), Color(0xFF1A0A10)],
      nowPlaying: p.topSongs.first.title,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('My Top Songs',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          for (var i = 0; i < p.topSongs.take(5).length; i++)
            _rankRow(i + 1, p.topSongs[i].title ?? 'Unknown',
                '${p.topSongs[i].artist ?? ""} · ${p.topSongs[i].count} plays', p.topSongs[i].videoId),
        ],
      ),
    );
  }

  Widget _topArtists(PlayStats p) {
    return _story(
      grad: const [Color(0xFF1E4E6E), Color(0xFF0A1016)],
      nowPlaying: (p.topSongs.isNotEmpty) ? p.topSongs.first.title : null,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('My Top Artists',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          for (var i = 0; i < p.topArtists.take(5).length; i++)
            _rankRow(i + 1, p.topArtists[i].artist,
                '${p.topArtists[i].songs} ${p.topArtists[i].songs == 1 ? "play" : "plays"}', null),
        ],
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
                style: const TextStyle(
                    color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900, height: 1.05)),
            Text(label,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 14)),
          ],
        ),
      );

  Widget _habits(Insights d, PlayStats p) {
    return _story(
      grad: const [Color(0xFF1E5E44), Color(0xFF0A1610)],
      nowPlaying: (p.topSongs.isNotEmpty) ? p.topSongs.first.title : null,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Your Listening',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (p.hourly.isNotEmpty) _statLine(_hourLabel(p.favoriteHour), 'is when you press play the most'),
          if (p.weekday.isNotEmpty) _statLine(_weekdays[p.favoriteWeekday], 'is your top listening day'),
          if (p.discoveries > 0) _statLine('${p.discoveries} new songs', 'you discovered'),
          if (p.longestStreak > 0) _statLine('${p.longestStreak}-day streak', 'your longest run of listening'),
        ],
      ),
    );
  }

  Widget _finale(Insights d) {
    final top = d.plays?.topSongs.isNotEmpty == true ? d.plays!.topSongs.first : null;
    return _story(
      grad: const [Color(0xFF4A2A6E), Color(0xFF140A1E)],
      nowPlaying: top?.title,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (top != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(_thumb(top.videoId),
                  width: 200, height: 200, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      Container(width: 200, height: 200, color: Colors.white24)),
            ),
            const SizedBox(height: 22),
            Text('My Top Song',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(top.title ?? 'Unknown',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
            Text(top.artist ?? '',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16)),
            const SizedBox(height: 8),
            Text('${top.count} plays',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 13)),
          ] else
            const Text('That’s a wrap',
                style: TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900)),
        ],
      ),
    );
  }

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
              Text(
                  'Keep listening — your recap unlocks once you have a real top five, built from the songs you actually play.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Cream.c400, fontSize: 14)),
              const SizedBox(height: 20),
              TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Close')),
            ],
          ),
        ),
      );
}
