import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/taste_genres.dart';
import '../models/track.dart';
import '../services/blocklist_service.dart';
import '../services/daily_mix.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'artwork.dart';
import 'blocked_block.dart';
import 'song_menu.dart';
import '../services/market.dart';
import '../services/region.dart';

/// A personalized home carousel. With a saved taste it's "Made for you" — songs
/// from the artists/genres the listener picked in onboarding. Without one (they
/// skipped, or never picked) it's "Popular right now": the catalogue's own
/// chart for this market's language, so the home is never empty and what fills
/// it is actually current rather than a few artist names frozen into the
/// source. Songs are fetched live from JioSaavn; the shelf hides while loading or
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
        final a = genreById(id, market())?.artists;
        if (a != null && a.isNotEmpty) out.add(a.first);
        if (out.length >= 5) break;
      }
      if (out.isNotEmpty) return out;
    }
    return popularSeedsFor(market()).take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final c = context.read<PlayerController>();
    final seeds = _seeds(s);
    final sig = '${s.hasTaste}:${seeds.join(",")}';
    if (sig != _sig) {
      _sig = sig;
      // Only the no-taste shelf is the chart. Once they have picked artists the
      // row is about THEM, and a chart would be a different row.
      _future = _recommended(c, seeds, chart: !s.hasTaste);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TrackCarousel(
          title: s.hasTaste ? 'Made for you' : 'Popular right now',
          future: _future,
        ),
        // What is local to where they are, so a new listener's home is full.
        LocalShelves(main: s.hasTaste ? null : chartLanguage()),
      ],
    );
  }

  /// The recommendation songs, guaranteed to appear for EVERY online listener:
  /// if the taste seeds return nothing (unusual picks, a blip), fall back to the
  /// popular seeds so the shelf never silently vanishes. Takes the controller
  /// (not context) so the fallback can await safely.
  Future<List<Track>> _recommended(PlayerController c, List<String> seeds,
      {bool chart = false}) async {
    // The chart first, where there is one — one request, already in the right
    // order, and it moves with the week. Indexed like the seed searches so the
    // on-device search finds these songs too.
    if (chart) {
      final hits = await c.trendingJioSaavn(chartLanguage());
      if (hits.isNotEmpty) {
        final top = hits.take(18).toList();
        unawaited(c.indexSongs(top));
        return top;
      }
    }
    final out = await searchSeedsFor(c, seeds);
    if (out.isNotEmpty) return out;
    final popular = popularSeedsFor(market()).take(3).toList();
    if (listEquals(seeds, popular)) return out; // already the popular seeds
    return searchSeedsFor(c, popular);
  }
}

/// Chart shelves for the listener's own area and language, from the IP-derived
/// region (no permission asked). Futures are built once per language set.
class LocalShelves extends StatefulWidget {
  const LocalShelves({super.key, this.main});
  final String? main;

  @override
  State<LocalShelves> createState() => _LocalShelvesState();
}

class _LocalShelvesState extends State<LocalShelves> {
  final Map<String, Future<List<Track>>> _futures = {};

  Future<List<Track>> _chart(PlayerController c, String lang) =>
      _futures.putIfAbsent(lang, () async {
        final hits = await c.trendingJioSaavn(lang);
        final top = hits.take(18).toList();
        if (top.isNotEmpty) unawaited(c.indexSongs(top));
        return top;
      });

  Future<List<Track>> _search(BuildContext context, List<String> seeds) =>
      _futures.putIfAbsent('q:${seeds.join(",")}', () => searchSeeds(context, seeds));

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    return ValueListenableBuilder<Region?>(
      valueListenable: regionNotifier,
      builder: (context, region, _) {
        final langs = localLanguages(region, market(), widget.main);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in langs)
              TrackCarousel(title: languageTitle(l), future: _chart(c, l)),
            for (final t in localThemes(region))
              TrackCarousel(title: t.title, future: _search(context, t.seeds)),
          ],
        );
      },
    );
  }
}

/// "Because you listened to {artist}" rows for this device's most-played
/// artists — implicit taste from what actually gets played, alongside the
/// explicit onboarding picks. Renders nothing until there's enough history.
class ArtistShelves extends StatefulWidget {
  const ArtistShelves({super.key});

  @override
  State<ArtistShelves> createState() => _ArtistShelvesState();
}

class _ArtistShelvesState extends State<ArtistShelves> {
  // Futures built ONCE per artist set — never in build(), or a FutureBuilder
  // would restart the search on every rebuild (every scroll tick).
  List<({String artist, Future<List<Track>> future})> _shelves = const [];
  List<String> _artists = const [];
  Future<List<List<Track>>>? _all; // built once with the shelves, not in build()
  int _loadedVersion = -1;

  Future<void> _reload() async {
    // Four candidates, two shown: an artist whose songs the listener has mostly
    // blocked drops out and the next one takes the place.
    final artists = await context.read<PlayerController>().topArtists(limit: 4);
    if (!mounted) return;
    // Only rebuild the (network-fetching) futures when the top artists actually
    // change, so a recVersion bump that doesn't move the top-2 doesn't refetch.
    if (listEquals(artists, _artists)) return;
    _artists = artists;
    final shelves = [
      for (final a in artists) (artist: a, future: searchSeeds(context, [a])),
    ];
    setState(() {
      _shelves = shelves;
      _all = Future.wait([for (final s in shelves) s.future]);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Reload when the recommendation source moves (a new song played, a sign-in
    // warm) so "Because you listened" reflects the session, not just app start.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    if (version != _loadedVersion) {
      _loadedVersion = version;
      _reload();
    }
    if (_shelves.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<List<List<Track>>>(
      future: _all,
      builder: (context, snap) {
        final lists = snap.data;
        if (lists == null) return const SizedBox.shrink();
        return ValueListenableBuilder<int>(
          valueListenable: BlocklistService.instance.revision,
          builder: (context, _, __) {
            final shown = <Widget>[];
            for (var i = 0; i < _shelves.length && shown.length < 2; i++) {
              final tracks = lists[i];
              final blocked =
                  tracks.where(BlocklistService.instance.isBlocked).length;
              // 4 or more blocked, or most of the row: it would read as "we
              // think you like this" over songs the listener said no to.
              if (blocked >= 4 || blocked * 2 > tracks.length) continue;
              shown.add(TrackCarousel(
                  title: 'Because you listened to ${_shelves[i].artist}',
                  future: Future.value(tracks)));
            }
            if (shown.isEmpty) return const SizedBox.shrink();
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: shown);
          },
        );
      },
    );
  }
}

/// A handful of JioSaavn searches for [seeds], merged round-robin and
/// de-duplicated into one list of playable tracks.
Future<List<Track>> searchSeeds(BuildContext context, List<String> seeds) =>
    searchSeedsFor(context.read<PlayerController>(), seeds);

/// As [searchSeeds] but taking the controller directly, so a caller can await it
/// after another await without touching a (possibly unmounted) BuildContext.
Future<List<Track>> searchSeedsFor(PlayerController c, List<String> seeds,
    {int perSeed = 4, int take = 18, bool credited = false}) async {
  var lists = await Future.wait(seeds.map((q) => c.searchJioSaavn(q)));
  // [credited]: a seed that names an artist keeps only that artist's songs — a
  // search matches titles too, so "BTS" otherwise brings back a song merely
  // CALLED "BTS". Used by the per-genre playlists; the taste shelves want the
  // looser search.
  if (credited) {
    lists = [
      for (var i = 0; i < lists.length; i++)
        creditedTo(lists[i], seeds[i], (t) => t.artist),
    ];
  }
  final seen = <String>{};
  final out = <Track>[];
  for (var i = 0; i < perSeed; i++) {
    for (final list in lists) {
      if (i >= list.length) continue;
      final t = list[i];
      // By song name — so a title that appears under several artists/albums
      // across the seed searches lands once, not a dozen times.
      final key = songTitleKey(t.title);
      if (key.isNotEmpty && seen.add(key)) out.add(t);
    }
  }
  final result = out.take(take).toList();
  // Fold the recommended songs into the local index, so the on-device search
  // finds them too (Made for you / Popular / Because you listened / On Repeat
  // all flow through here). Deduped and capped inside; costs nothing on a repeat.
  unawaited(c.indexSongs(result, listTitle: seeds.isNotEmpty ? seeds.first : null));
  return result;
}

/// A titled horizontal row of song cards from a future; hides itself while
/// loading or when the future is empty. Tapping a card plays the row as a queue.
class TrackCarousel extends StatelessWidget {
  const TrackCarousel({super.key, required this.title, required this.future});
  final String title;
  final Future<List<Track>>? future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Track>>(
      future: future,
      builder: (context, snap) {
        final tracks = snap.data ?? const <Track>[];
        if (tracks.isEmpty) return const SizedBox.shrink();
        // Vertical list rather than a horizontal carousel, so it fills the
        // screen. These always sit inside a parent scrollable, so a plain Column
        // (no inner scroll) is correct.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 8),
              child: Text(title,
                  style: const TextStyle(
                      color: Cream.c50,
                      fontSize: 18,
                      fontFamily: 'Montserrat',
                      fontWeight: FontWeight.w700)),
            ),
            for (var i = 0; i < tracks.length; i++)
              _Row(
                track: tracks[i],
                onTap: () => context
                    .read<PlayerController>()
                    .playTracks(tracks, startIndex: i, title: title),
              ),
          ],
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.track, required this.onTap});
  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // watch so the heart fills the moment a like resolves + records.
    final c = context.watch<PlayerController>();
    final liked = c.isTrackLiked(track);
    return BlockedBlock(
      track: track,
      onAllowed: onTap,
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Artwork(track: track, size: 50, radius: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Cream.c50, fontSize: 14, fontWeight: FontWeight.w600)),
                  if (track.artist != null && track.artist!.isNotEmpty)
                    Text(track.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c400, fontSize: 12)),
                ],
              ),
            ),
            IconButton(
              onPressed: () => c.likeResolving(track),
              tooltip: liked ? 'Unlike' : 'Like',
              visualDensity: VisualDensity.compact,
              icon: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: liked ? Gold.c400 : Cream.c400, size: 20),
            ),
            // The full song menu here too, so a shelf row has every action
            // (add to queue, add to a playlist, save offline, share…).
            SongMenu(track: track),
          ],
        ),
      ),
    ));
  }
}
