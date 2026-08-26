import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart' show songsService;
import '../services/insights.dart';
import '../services/songs_service.dart';
import '../services/stats_service.dart';
import '../theme.dart';

/// MEHFIL Insights — your listening summarised, any day. Built entirely from
/// data the app already keeps (see services/insights.dart); nothing invented.
class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  InsightsRange _range = InsightsRange.all;
  late Future<List<SongEntry>> _songs;

  @override
  void initState() {
    super.initState();
    _songs = songsService.all();
  }

  static String _thumb(SongEntry s) =>
      s.artUrl ?? 'https://i.ytimg.com/vi/${s.videoId}/mqdefault.jpg';

  @override
  Widget build(BuildContext context) {
    final stats = context.watch<StatsService>().stats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Insights'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: FutureBuilder<List<SongEntry>>(
        future: _songs,
        builder: (context, snap) {
          final songs = snap.data ?? const <SongEntry>[];
          final data = computeInsights(songs, stats, range: _range, now: DateTime.now());
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              _rangeChips(),
              const SizedBox(height: 20),
              if (data.isEmpty)
                _empty()
              else ...[
                _headline(data),
                const SizedBox(height: 24),
                _overviewGrid(data),
                const SizedBox(height: 28),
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

  Widget _headline(Insights d) {
    // The one big number: total time listened, all-time (seconds cannot be
    // split by range — see insights.dart).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('You have listened for',
            style: TextStyle(color: Cream.c400, fontSize: 14)),
        const SizedBox(height: 4),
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
