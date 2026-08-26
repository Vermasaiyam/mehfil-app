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

class _RecapScreenState extends State<RecapScreen> {
  final _page = PageController();
  int _index = 0;
  Insights? _data;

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
    setState(() => _data = data);
    // Play the top songs in the background — the soundtrack to the recap. Only
    // when there is a real recap to show; otherwise opening it would hijack
    // playback for a screen that just says "keep listening".
    final top = data.plays?.topSongs ?? const [];
    if (data.recapReady && top.isNotEmpty) {
      final tracks = top
          .take(20)
          .map((s) => Track(videoId: s.videoId, title: s.title ?? 'Unknown', artist: s.artist))
          .toList();
      await audioHandler.setQueue(tracks, startIndex: 0);
    }
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  static String _thumb(String? videoId) =>
      videoId == null ? '' : 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg';

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: d == null
            ? const Center(child: CircularProgressIndicator(color: Gold.c400))
            : (!d.recapReady
                ? _empty()
                : Stack(
                    children: [
                      PageView(
                        controller: _page,
                        onPageChanged: (i) => setState(() => _index = i),
                        children: _cards(d),
                      ),
                      _topBar(_cards(d).length),
                    ],
                  )),
      ),
    );
  }

  List<Widget> _cards(Insights d) {
    final p = d.plays;
    return [
      _intro(d),
      if (p != null && p.topSongs.isNotEmpty) _topSongs(p),
      if (p != null && p.topArtists.isNotEmpty) _topArtists(p),
      _finale(d),
    ];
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
            Text('Swipe →', style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 14)),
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
