import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../main.dart' show audioHandler, songsService, statsService, playLog, syncService;
import '../models/track.dart';
import '../services/insights.dart';
import '../services/reminder_service.dart';
import '../services/stats_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// MEHFIL Recap — a Spotify-Wrapped / Apple-Replay story of your listening that
/// plays itself like an Instagram/Status story: each card fills its own timed
/// progress bar and switches on its own, or tap right/left to move; the last card
/// is a summary of everything. Deep muted gradients (not neon), a mute toggle,
/// each card plays its own top song, and any card can be shared as an image.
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

class _RecapScreenState extends State<RecapScreen> with SingleTickerProviderStateMixin {
  static const _slideDuration = Duration(seconds: 9);

  int _index = 0;
  Insights? _data;
  List<_Slide> _slides = const [];
  List<GlobalKey> _shareKeys = const [];
  String? _playingId;
  bool _capturing = false; // hides the live-only chrome while shooting the image
  bool _muted = false;
  late final AnimationController _progress;
  PlayerController? _c; // captured so dispose can clean up without a context

  @override
  void initState() {
    super.initState();
    // Opened from anywhere — the December nudges have done their job.
    unawaited(ReminderService().markRecapOpened());
    _progress = AnimationController(vsync: this, duration: _slideDuration)
      ..addStatusListener((s) {
        // When a card's bar fills, move on by itself — the story behaviour.
        if (s == AnimationStatus.completed) _next(auto: true);
      });
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c = context.read<PlayerController>(); // captured for playback + dispose cleanup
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
      // Start the story timer IMMEDIATELY — not after the first song resolves.
      // Awaiting playback first meant the bar sat still for seconds and the
      // auto-advance looked broken.
      _progress.forward(from: 0);
      // Warm every distinct song up front so each slide's soundtrack starts
      // quickly instead of resolving from scratch when the slide arrives.
      final warmed = <String>{};
      for (final s in _slides) {
        final v = s.song?.videoId;
        if (v != null && warmed.add(v)) unawaited(audioHandler.prewarm(s.song!));
      }
      unawaited(_playForSlide(0));
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    // Empty the recap's queue and drop its identity — stop() alone left the lone
    // track behind, mislabelled with whatever list played before the recap.
    unawaited(_c?.endRecap() ?? audioHandler.stop());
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
    // Through the controller, so the recap owns its own queue + list identity
    // (never corrupting the list that was playing before it).
    await (_c?.playRecapTrack(song) ?? audioHandler.setQueue([song], startIndex: 0));
    if (_muted) unawaited(audioHandler.setVolume(0));
    // Warm the NEXT slide's song while this one plays, so the hop is quick.
    final next = i + 1 < _slides.length ? _slides[i + 1].song : null;
    if (next != null) unawaited(audioHandler.prewarm(next));
  }

  void _goTo(int i) {
    if (i < 0 || i >= _slides.length) return;
    setState(() => _index = i);
    unawaited(_playForSlide(i));
    _progress.forward(from: 0);
  }

  /// Next card. Auto (a bar filled) STOPS at the end; a manual tap past the end
  /// closes the story, the way Instagram does.
  void _next({required bool auto}) {
    if (_index >= _slides.length - 1) {
      if (auto) {
        // The story has finished on the summary card — stop the soundtrack
        // rather than looping the last song forever (Spotify ends here too).
        _progress.stop();
        unawaited(audioHandler.pause());
      } else {
        Navigator.of(context).maybePop();
      }
      return;
    }
    _goTo(_index + 1);
  }

  void _tapNav(TapUpDetails d) {
    final w = MediaQuery.of(context).size.width;
    if (d.globalPosition.dx > w / 2) {
      _next(auto: false);
    } else {
      _goTo(_index - 1);
    }
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    unawaited(audioHandler.setVolume(_muted ? 0 : 1));
  }

  /// Share the current card as an image — Spotify's "Share this story". The share
  /// sheet lets the listener pick Instagram Stories, WhatsApp, etc. Pauses the
  /// story timer, hides the chrome from the picture, shoots the card, restores.
  Future<void> _shareCurrent() async {
    if (_index >= _shareKeys.length) return;
    _progress.stop();
    setState(() => _capturing = true);
    await WidgetsBinding.instance.endOfFrame;
    String? path;
    try {
      final obj = _shareKeys[_index].currentContext?.findRenderObject();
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
      } catch (_) {/* dismissed */}
    }
    if (mounted) _progress.forward(); // resume where the bar left off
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
                      // One card at a time, cross-fading + sliding as it changes —
                      // the story animation. Tap navigation drives it, like IG.
                      Positioned.fill(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 350),
                          switchInCurve: Curves.easeOut,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                      begin: const Offset(0.05, 0), end: Offset.zero)
                                  .animate(anim),
                              child: child,
                            ),
                          ),
                          child: RepaintBoundary(
                            key: _shareKeys[_index],
                            child: KeyedSubtree(
                              key: ValueKey(_index),
                              child: _slides[_index].build(),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapUp: _tapNav,
                          // Press and hold to pause — the story bar and the
                          // soundtrack freeze; releasing resumes where it left
                          // off, exactly like a status. A quick tap still moves.
                          onLongPressStart: (_) {
                            _progress.stop();
                            unawaited(audioHandler.pause());
                          },
                          onLongPressEnd: (_) {
                            _progress.forward();
                            unawaited(audioHandler.play());
                          },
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
      if (p != null && p.longestDayMs > 0) _Slide(() => _biggestDay(p), topTrack),
      if (p != null && p.topByMinutes.isNotEmpty && p.topByMinutes.first.seconds >= 60)
        _Slide(() => _mostMinutes(p), _trackOf(p.topByMinutes.first)),
      if (p != null && p.hasData) _Slide(() => _whenYouListen(d, p), topTrack),
      if (p != null && (p.discoveries > 0 || p.longestStreak > 0))
        _Slide(() => _yourRun(p), topTrack),
      if (p != null && p.topArtists.isNotEmpty)
        _Slide(() => _numberOneArtist(p), _artistSong(p) ?? topTrack),
      if (p != null && p.sessions > 0) _Slide(() => _sessions(p), topTrack),
      if (d.likedCount > 0) _Slide(() => _liked(d, p), topTrack),
      _Slide(() => _summary(d), topTrack),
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

  /// A cover to stand in for an artist: the video id of one of their songs from
  /// the top-songs list. Null when none of their songs are in it.
  String? _artistVideoId(PlayStats p, String artist) {
    final a = artist.trim().toLowerCase();
    for (final s in p.topSongs) {
      if ((s.artist ?? '').trim().toLowerCase() == a && s.videoId.isNotEmpty) {
        return s.videoId;
      }
    }
    return null;
  }

  // ── chrome ─────────────────────────────────────────────────────────────────
  Widget _topBar(int count) {
    return Positioned(
      top: 8,
      left: 12,
      right: 4,
      child: Column(
        children: [
          // Segmented progress: filled behind, the current one animating, empty
          // ahead — exactly a story's bar.
          Row(
            children: [
              for (var i = 0; i < count; i++)
                Expanded(
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: i < _index
                          ? Container(color: Colors.white)
                          : i > _index
                              ? Container(color: Colors.white24)
                              : AnimatedBuilder(
                                  animation: _progress,
                                  builder: (_, __) => LinearProgressIndicator(
                                    value: _progress.value,
                                    backgroundColor: Colors.white24,
                                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                                  ),
                                ),
                    ),
                  ),
                ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                onPressed: _toggleMute,
                tooltip: _muted ? 'Unmute' : 'Mute',
                icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    color: Colors.white, size: 22),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ],
          ),
        ],
      ),
    );
  }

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

  Widget _story({required List<Color> grad, required Widget focal, String? nowPlaying}) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: _grad(grad),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 76, 28, 96),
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
                  Icon(_muted ? Icons.volume_off_rounded : Icons.graphic_eq_rounded,
                      color: Colors.white70, size: 16),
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

  String? _np(PlayStats? p) => (p != null && p.topSongs.isNotEmpty) ? p.topSongs.first.title : null;

  // ── cards ────────────────────────────────────────────────────────────────────
  Widget _intro(Insights d) {
    return _story(
      grad: const [Color(0xFF3A2352), Color(0xFF0C0A12)],
      nowPlaying: _np(d.plays),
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
        ],
      ),
    );
  }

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
      nowPlaying: _np(d.plays),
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

  /// A letter tile for when there is no cover (an artist with no matching song,
  /// or a thumbnail that failed) — so a row is never a blank grey box.
  Widget _letterBox(String label, double size, {bool circle = false}) {
    final t = label.trim();
    final ch = t.isEmpty ? '♪' : t.characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white.withValues(alpha: 0.28), Colors.white.withValues(alpha: 0.10)],
        ),
        borderRadius: circle ? null : BorderRadius.circular(6),
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
      ),
      child: Text(ch,
          style: TextStyle(
              color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w900)),
    );
  }

  Widget _cover(String? videoId, String fallbackLabel, double size,
      {bool circle = false}) {
    final url = _thumb(videoId);
    final fallback = _letterBox(fallbackLabel, size, circle: circle);
    final img = url.isEmpty
        ? fallback
        : Image.network(url,
            width: size, height: size, fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => fallback);
    return circle
        ? ClipOval(child: img)
        : ClipRRect(borderRadius: BorderRadius.circular(6), child: img);
  }

  Widget _rankRow(int rank, String title, String? subtitle, String? videoId,
      {String? fallbackLabel, bool circleArt = false}) {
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
          _cover(videoId, fallbackLabel ?? title, 46, circle: circleArt),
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
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('My Top Artists',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 14),
          for (var i = 0; i < p.topArtists.take(5).length; i++)
            // No artist photos exist, so use one of their songs' covers — and
            // fall back to a round letter tile (Spotify shows artists as
            // circles) so a row is never blank.
            _rankRow(
                i + 1,
                p.topArtists[i].artist,
                '${p.topArtists[i].songs} ${p.topArtists[i].songs == 1 ? "play" : "plays"}',
                _artistVideoId(p, p.topArtists[i].artist),
                fallbackLabel: p.topArtists[i].artist,
                circleArt: true),
        ],
      ),
    );
  }

  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
  ];

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  static String _hourLabel(int h) {
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh ${h < 12 ? 'AM' : 'PM'}';
  }

  /// A friendly day label for the biggest listening day, e.g. "Sat, 23 Aug".
  static String _dayLabel(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${_weekdays[d.weekday - 1].substring(0, 3)}, ${d.day} ${_months[d.month - 1]}';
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

  /// Just the title of a song, without the "| Album | Cast" tail a music-video
  /// upload carries — so the big hero title reads cleanly.
  static String _songTitle(String? raw) {
    final t = (raw ?? 'One song').split('|').first.trim();
    return t.isEmpty ? (raw ?? 'One song') : t;
  }

  /// The biggest listening day — its own hero card (was crowded onto one slide).
  Widget _biggestDay(PlayStats p) {
    return _story(
      grad: const [Color(0xFF244E7A), Color(0xFF0A0F16)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Your biggest day',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 18)),
          const SizedBox(height: 6),
          Text(_dayLabel(p.longestDayMs),
              style: const TextStyle(color: Colors.white, fontSize: 46, fontWeight: FontWeight.w900, height: 1.0)),
          const SizedBox(height: 14),
          Text('${p.longestDayMinutes} minutes of music, all in one day',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16)),
        ],
      ),
    );
  }

  /// The song you spent the MOST TIME on — a picture-led card with its cover.
  Widget _mostMinutes(PlayStats p) {
    final s = p.topByMinutes.first;
    final title = _songTitle(s.title);
    return _story(
      grad: const [Color(0xFF8E2438), Color(0xFF1A0A10)],
      nowPlaying: s.title,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("You couldn't stop playing",
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 18)),
          const SizedBox(height: 18),
          _cover(s.videoId, title, 168),
          const SizedBox(height: 18),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900, height: 1.1)),
          if ((s.artist ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(s.artist!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 14)),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
            child: Text('${(s.seconds / 60).round()} minutes · most time on one song',
                style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  /// When (and how much) you listen — the hour, your usual day, and how many
  /// artists you played.
  Widget _whenYouListen(Insights d, PlayStats p) {
    return _story(
      grad: const [Color(0xFF1E5E44), Color(0xFF0A1610)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('When you listen',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (p.hourly.isNotEmpty) _statLine(_hourLabel(p.favoriteHour), 'is when you press play the most'),
          if (p.weekday.isNotEmpty) _statLine(_weekdays[p.favoriteWeekday], 'is your usual listening day'),
          if (d.uniqueArtists > 0) _statLine('${d.uniqueArtists} artists', 'you listened to'),
        ],
      ),
    );
  }

  /// Your number-one artist, on a card of their own.
  Widget _numberOneArtist(PlayStats p) {
    final a = p.topArtists.first;
    return _story(
      grad: const [Color(0xFF5B3A8E), Color(0xFF110A1A)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Your number one artist',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 18)),
          const SizedBox(height: 16),
          _cover(null, a.artist, 168, circle: true),
          const SizedBox(height: 18),
          Text(a.artist,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w900, height: 1.05)),
          const SizedBox(height: 8),
          Text('${a.songs} of their songs on your list',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 16)),
        ],
      ),
    );
  }

  /// How you sit down to listen: sessions, the longest one, the usual length.
  Widget _sessions(PlayStats p) {
    return _story(
      grad: const [Color(0xFF7A4A1E), Color(0xFF160E0A)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Your sittings',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          _statLine('${p.sessions}', 'times you sat down to listen'),
          if (p.longestSessionMin > 0) _statLine('${p.longestSessionMin} min', 'your longest sitting'),
          if (p.avgSessionMin > 0) _statLine('${p.avgSessionMin} min', 'is how long a sitting usually lasts'),
        ],
      ),
    );
  }

  /// Songs you loved.
  Widget _liked(Insights d, PlayStats? p) {
    return _story(
      grad: const [Color(0xFF8E2438), Color(0xFF1A0A10)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Songs you loved',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          _statLine('${d.likedCount}', 'songs you liked'),
          if (d.activeDays > 0) _statLine('${d.activeDays} days', 'you spent here'),
        ],
      ),
    );
  }

  /// Your run — discoveries and the longest streak, on their own card.
  Widget _yourRun(PlayStats p) {
    return _story(
      grad: const [Color(0xFF6E2A55), Color(0xFF150A12)],
      nowPlaying: _np(p),
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Your run',
              style: TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (p.discoveries > 0) _statLine('${p.discoveries} new songs', 'you discovered'),
          if (p.longestStreak > 0) _statLine('${p.longestStreak}-day streak', 'your longest run of listening'),
        ],
      ),
    );
  }

  /// The finale — a Spotify-Wrapped-style summary card with EVERYTHING in one
  /// place, in two columns (Top Artists | Top Songs) over Minutes + level. This
  /// is the card most worth sharing, so it's the last one and the one the Share
  /// button most often shoots.
  Widget _summary(Insights d) {
    final p = d.plays;
    final artists = p?.topArtists ?? const <ArtistCount>[];
    final songs = p?.topSongs ?? const <PlayStat>[];
    final lvl = _levelOf(d.allTimeSeconds);
    return _story(
      grad: const [Color(0xFF4A2A6E), Color(0xFF140A1E)],
      nowPlaying: songs.isNotEmpty ? songs.first.title : null,
      focal: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Your Recap',
              style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900)),
          if (songs.isNotEmpty) ...[
            const SizedBox(height: 16),
            // The #1 song, given a real cover — the picture most worth seeing on
            // the finale.
            Row(
              children: [
                _cover(songs.first.videoId, songs.first.title ?? '', 68),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('MY TOP SONG',
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.7),
                              fontSize: 11,
                              letterSpacing: 1.5,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(songs.first.title ?? 'Unknown',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                      if ((songs.first.artist ?? '').isNotEmpty)
                        Text(songs.first.artist!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                  child: _rankColumn('Top Artists',
                      [for (final a in artists.take(5)) a.artist])),
              const SizedBox(width: 16),
              Expanded(
                  child: _rankColumn('Top Songs',
                      [for (final s in songs.take(5)) s.title ?? 'Unknown'])),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _bigStat('Minutes Listened', StatsService.humanTime(d.allTimeSeconds))),
              const SizedBox(width: 16),
              Expanded(child: _bigStat('Listener Level', '${lvl.pct} · ${lvl.tier}')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rankColumn(String title, List<String> items) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85), fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${i + 1}  ',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
                  Expanded(
                    child: Text(items[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
        ],
      );

  Widget _bigStat(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75), fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900, height: 1.1)),
        ],
      );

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
