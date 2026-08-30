import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/taste_genres.dart';
import '../models/track.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'artwork.dart';

/// A personalized home carousel. With a saved taste it's "Made for you" — songs
/// from the artists/genres the listener picked in onboarding. Without one (they
/// skipped, or never picked) it's "Popular right now", so the home is never
/// empty. Songs are fetched live from JioSaavn; the shelf hides while loading or
/// when nothing comes back, so it never leaves a dead gap.
class TasteShelf extends StatefulWidget {
  const TasteShelf({super.key});

  @override
  State<TasteShelf> createState() => _TasteShelfState();
}

class _TasteShelfState extends State<TasteShelf> {
  String _sig = '';
  Future<List<Track>>? _future;

  /// The seed queries: picked artists first (up to 5), else the picked genres'
  /// top artists, else the popular fallback.
  List<String> _seeds(SettingsService s) {
    if (s.tasteArtists.isNotEmpty) return s.tasteArtists.take(5).toList();
    if (s.tasteGenres.isNotEmpty) {
      final out = <String>[];
      for (final id in s.tasteGenres) {
        final a = genreById(id)?.artists;
        if (a != null && a.isNotEmpty) out.add(a.first);
        if (out.length >= 5) break;
      }
      if (out.isNotEmpty) return out;
    }
    return kPopularSeeds.take(3).toList();
  }

  Future<List<Track>> _load(List<String> seeds) async {
    final c = context.read<PlayerController>();
    // A few searches in parallel, a handful of songs each, de-duplicated.
    final lists = await Future.wait(seeds.map((q) => c.searchJioSaavn(q)));
    final seen = <String>{};
    final out = <Track>[];
    // Round-robin across seeds so the shelf isn't all one artist up front.
    for (var i = 0; i < 4; i++) {
      for (final list in lists) {
        if (i >= list.length) continue;
        final t = list[i];
        final key = '${t.title}|${t.artist}'.toLowerCase();
        if (seen.add(key)) out.add(t);
      }
    }
    return out.take(18).toList();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final seeds = _seeds(s);
    final sig = '${s.hasTaste}:${seeds.join(",")}';
    if (sig != _sig) {
      _sig = sig;
      _future = _load(seeds);
    }
    final title = s.hasTaste ? 'Made for you' : 'Popular right now';

    return FutureBuilder<List<Track>>(
      future: _future,
      builder: (context, snap) {
        final tracks = snap.data ?? const <Track>[];
        if (tracks.isEmpty) return const SizedBox.shrink(); // loading or empty
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 12),
              child: Text(title,
                  style: const TextStyle(
                      color: Cream.c50,
                      fontSize: 18,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w700)),
            ),
            SizedBox(
              height: 172,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: tracks.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (_, i) => _Card(
                  track: tracks[i],
                  onTap: () => context
                      .read<PlayerController>()
                      .playTracks(tracks, startIndex: i, title: title),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 124,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Artwork(track: track, size: 124, radius: 14),
            const SizedBox(height: 8),
            Text(track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Cream.c50, fontSize: 13, fontWeight: FontWeight.w600)),
            if (track.artist != null && track.artist!.isNotEmpty)
              Text(track.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
