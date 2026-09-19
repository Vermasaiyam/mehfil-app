import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/taste_genres.dart';
import '../nav.dart';
import '../screens/playlist_detail_screen.dart';
import '../services/daily_mix.dart';
import '../services/library_service.dart';
import '../services/settings_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'artist_row.dart';
import 'offline_dialog.dart';
import 'taste_shelf.dart';
import '../services/market.dart';

/// The auto-made playlists, two separate rows shown on Home, Search and
/// Library so none of them is a dead end:
///  - [DailyMixesRow] — one mix per ARTIST (PlayerController.dailyMixes: the
///    same artist waterfall as "Artists for you", so EVERY listener gets six);
///  - [RecommendedPlaylistsRow] — one playlist per GENRE ("Best of Punjabi"),
///    picked genres first.
/// A tile OPENS its playlist screen (unsaved); listening from there — or the
/// small + on the tile — SAVES it to "Your playlists". A tick marks the ones
/// already there. Mirrors the website's AutoPlaylistRow.

/// One tile's worth of an auto-made playlist.
class _AutoTileData {
  const _AutoTileData({
    required this.id,
    required this.name,
    required this.badge,
    required this.glyph,
    this.art,
  });
  final String id; // the library key it will have — the tick keys on it
  final String name;
  final String badge; // "Daily Mix 1" / "Made for you"
  final String glyph; // on the cover when there is no art
  final String? art;
}

class DailyMixesRow extends StatefulWidget {
  const DailyMixesRow({super.key});
  @override
  State<DailyMixesRow> createState() => _DailyMixesRowState();
}

class _DailyMixesRowState extends State<DailyMixesRow> {
  List<({String name, String? art})> _mixes = const [];
  int _loadedVersion = -1;
  int _artistsVersion = -1;
  String _tasteSig = '';

  Future<void> _load(SettingsService s) async {
    final c = context.read<PlayerController>();
    final base = await c.dailyMixes(s);
    if (!mounted) return;
    setState(() => _mixes = base); // monograms first…
    final filled = await Future.wait(base.map((a) => withArtistArt(c, a)));
    if (mounted) setState(() => _mixes = filled); // …then real covers
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    // Rebuild when the recommendation source moves (a new song played, a
    // cross-device warm), a searched artist is recorded, or the taste changes —
    // the same triggers as the artist row, never every scroll tick.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    final av = context.select<PlayerController, int>((c) => c.artistsVersion);
    final tasteSig = '${s.tasteArtists.join(",")}|${s.tasteGenres.join(",")}';
    if (version != _loadedVersion || av != _artistsVersion || tasteSig != _tasteSig) {
      _loadedVersion = version;
      _artistsVersion = av;
      _tasteSig = tasteSig;
      _load(s);
    }
    final c = context.read<PlayerController>();
    return _AutoRow(
      title: 'Daily Mixes',
      tiles: [
        for (var i = 0; i < _mixes.length; i++)
          _AutoTileData(
            id: dailyMixId(_mixes[i].name),
            name: _mixes[i].name,
            badge: 'Daily Mix ${i + 1}',
            glyph: _mixes[i].name.isNotEmpty ? _mixes[i].name[0].toUpperCase() : '♪',
            art: _mixes[i].art,
          ),
      ],
      build: (t) => c.dailyMixList(t.name),
    );
  }
}

class RecommendedPlaylistsRow extends StatefulWidget {
  const RecommendedPlaylistsRow({super.key, this.limit = 8, this.vertical = false});
  final int limit;
  /// A two-column grid that scrolls with the page (the home) instead of a
  /// sideways row (Search, Library).
  final bool vertical;
  @override
  State<RecommendedPlaylistsRow> createState() => _RecommendedPlaylistsRowState();
}

class _RecommendedPlaylistsRowState extends State<RecommendedPlaylistsRow> {
  // A cover per genre — its lead artist's, from the shared artist-art cache —
  // filled in after the row shows with its emoji tiles.
  final Map<String, String?> _art = {};
  String _sig = '';

  Future<void> _covers(PlayerController c, List<Genre> genres) async {
    // No two genres wear the same face (coverArtists).
    final leads = coverArtists([for (final g in genres) g.artists]);
    for (var i = 0; i < genres.length; i++) {
      final g = genres[i];
      if (leads[i].isEmpty || _art.containsKey(g.id)) continue;
      final a = await withArtistArt(c, (name: leads[i], art: null));
      if (!mounted) return;
      setState(() => _art[g.id] = a.art);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsService>();
    final c = context.read<PlayerController>();
    final genres = c.recGenres(s, limit: widget.limit);
    final sig = genres.map((g) => g.id).join(',');
    if (sig != _sig) {
      _sig = sig;
      _covers(c, genres);
    }
    return _AutoRow(
      title: 'Recommended playlists',
      wide: true,
      vertical: widget.vertical,
      // Stacked: five, then "N more" that unfolds the rest.
      collapsedCount: widget.vertical ? 5 : null,
      tiles: [
        for (final g in genres)
          _AutoTileData(
            id: recPlaylistId(g.id),
            name: recPlaylistTitle(g.label),
            badge: 'Made for you',
            glyph: g.emoji,
            art: _art[g.id],
          ),
      ],
      build: (t) async {
        final g = genres.firstWhere((g) => recPlaylistId(g.id) == t.id);
        if (c.recPlaylistList(g, const []) != null) {
          return c.recPlaylistList(g, const []); // already saved — that copy is the listener's
        }
        // The genre's OWN search terms (bhajan, qawwali, 90s hits…) side by
        // side and interleaved — not its artists' names, whose searches return
        // their popular film songs ("Best of Devotional" was Bollywood romance).
        var tracks = await searchSeedsFor(c, genreQueries(g, market()), perSeed: 8, take: 30, credited: true);
        // Nothing came back — usually a blip rather than an empty catalogue. Ask
        // again by the genre's artists before giving up, so one bad moment does
        // not leave a tile saying there is nothing to play.
        if (tracks.length < 2 && g.artists.isNotEmpty) {
          tracks = await searchSeedsFor(c, g.artists.take(5).toList(), perSeed: 8, take: 30, credited: true);
        }
        return c.recPlaylistList(g, tracks);
      },
    );
  }
}

/// The row itself: title + horizontal tiles. [build] turns a tile into the
/// playlist (the saved copy, or a fresh unsaved one) — used by both open and
/// save, so the two can never disagree about what the tile stands for.
class _AutoRow extends StatefulWidget {
  const _AutoRow({
    required this.title,
    required this.tiles,
    required this.build,
    this.wide = false,
    this.vertical = false,
    this.collapsedCount,
  });
  final String title;
  final List<_AutoTileData> tiles;
  final Future<SavedList?> Function(_AutoTileData tile) build;
  final bool wide;
  /// Stack the tiles in a two-column grid that scrolls with the page.
  final bool vertical;
  /// Vertical only: show this many, then an "N more" tile that unfolds the
  /// rest, with a "Show less" to fold them back.
  final int? collapsedCount;

  @override
  State<_AutoRow> createState() => _AutoRowState();
}

class _AutoRowState extends State<_AutoRow> {
  String? _busy;
  bool _expanded = false;

  Future<void> _run(_AutoTileData t, Future<void> Function(SavedList list) then,
      {required String verb}) async {
    if (_busy != null) return;
    if (blockedOffline(context, 'These playlists load fresh from the internet — connect to $verb one.')) {
      return;
    }
    setState(() => _busy = t.id);
    try {
      final list = await widget.build(t);
      if (!mounted) return;
      if (list == null) {
        rootMessenger.showSnackBar(SnackBar(
            content: Text('Could not load ${t.name} just now — check your connection and try again.')));
        return;
      }
      await then(list);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Open the playlist screen — not play. Listening from there saves it.
  Future<void> _open(_AutoTileData t) => _run(t, verb: 'open',
      (list) => Navigator.of(context).push(PlaylistDetailScreen.route(list)));

  /// The plain Save: keep it without playing.
  Future<void> _save(_AutoTileData t) => _run(t, verb: 'save', (list) async {
        await context.read<PlayerController>().keepList(list);
        rootMessenger.showSnackBar(
            SnackBar(content: Text('Saved “${list.label}” to your playlists.')));
      });

  @override
  Widget build(BuildContext context) {
    if (widget.tiles.isEmpty) return const SizedBox.shrink();
    final saved = context.select<PlayerController, Set<String>>(
        (c) => {for (final l in c.savedLists) l.id});
    final w = widget.wide ? 176.0 : 128.0;
    final h = widget.wide ? 104.0 : 128.0;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Text(widget.title,
                style: const TextStyle(
                    color: Cream.c50, fontSize: 16, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          ),
          if (widget.vertical)
            // Two columns, sized to the space given, scrolling with the page.
            LayoutBuilder(builder: (context, box) {
              const gap = 12.0;
              final tw = (box.maxWidth - gap) / 2;
              final th = tw * 0.62;
              // Folded: the first few and an "N more" tile in the next cell.
              final cap = widget.collapsedCount;
              final folding = cap != null && widget.tiles.length > cap;
              final shown = folding && !_expanded ? widget.tiles.take(cap).toList() : widget.tiles;
              final hidden = widget.tiles.length - shown.length;
              return Column(
                children: [
                  Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final t in shown)
                        _AutoTile(
                          tile: t,
                          width: tw,
                          height: th,
                          saved: saved.contains(t.id),
                          busy: _busy == t.id,
                          onTap: () => _open(t),
                          onSave: () => _save(t),
                        ),
                      if (folding && !_expanded)
                        _MoreTile(
                          count: hidden,
                          width: tw,
                          height: th,
                          onTap: () => setState(() => _expanded = true),
                        ),
                    ],
                  ),
                  if (folding && _expanded)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextButton.icon(
                        onPressed: () => setState(() => _expanded = false),
                        icon: const Icon(Icons.expand_less_rounded, size: 18, color: Cream.c200),
                        label: const Text('Show less',
                            style: TextStyle(color: Cream.c200, fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    ),
                ],
              );
            })
          else
            SizedBox(
              height: h + 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.zero,
                itemCount: widget.tiles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, i) {
                  final t = widget.tiles[i];
                  return _AutoTile(
                    tile: t,
                    width: w,
                    height: h,
                    saved: saved.contains(t.id),
                    busy: _busy == t.id,
                    onTap: () => _open(t),
                    onSave: () => _save(t),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _AutoTile extends StatelessWidget {
  const _AutoTile({
    required this.tile,
    required this.width,
    required this.height,
    required this.saved,
    required this.busy,
    required this.onTap,
    required this.onSave,
  });
  final _AutoTileData tile;
  final double width;
  final double height;
  final bool saved;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final art = tile.art;
    // A hue from the name, so a row with no covers is not six identical greys.
    final hue = (fnv1a(tile.id) % 360).toDouble();
    return Semantics(
      button: true,
      label: 'Open ${tile.name}${saved ? ', in your playlists' : ''}',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    SizedBox(
                      width: width,
                      height: height,
                      child: art == null || art.isEmpty
                          ? Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    HSLColor.fromAHSL(1, hue, 0.45, 0.28).toColor(),
                                    HSLColor.fromAHSL(1, (hue + 40) % 360, 0.4, 0.14).toColor(),
                                  ],
                                ),
                              ),
                              child: Center(
                                child: Text(tile.glyph,
                                    style: const TextStyle(
                                        color: Cream.c50, fontSize: 34, fontWeight: FontWeight.w800)),
                              ),
                            )
                          : CachedNetworkImage(
                              imageUrl: art,
                              fit: BoxFit.cover,
                              memCacheWidth: 360,
                              placeholder: (_, __) => Container(color: AppInk.c700),
                              errorWidget: (_, __, ___) => Container(color: AppInk.c700),
                            ),
                    ),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(tile.badge,
                            style: const TextStyle(
                                color: Cream.c50, fontSize: 10.5, fontWeight: FontWeight.w700)),
                      ),
                    ),
                    // The plain Save (+) in the corner; a tick once it is yours.
                    Positioned(
                      right: 4,
                      top: 4,
                      child: saved
                          ? Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.check_rounded, size: 15, color: Gold.c400),
                            )
                          : Semantics(
                              button: true,
                              label: 'Save ${tile.name} to your playlists',
                              child: GestureDetector(
                                onTap: busy ? null : onSave,
                                child: Container(
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.add_rounded, size: 17, color: Cream.c50),
                                ),
                              ),
                            ),
                    ),
                    if (busy)
                      Positioned.fill(
                        child: Container(
                          color: Colors.black.withValues(alpha: 0.4),
                          child: const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Cream.c50),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(tile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Cream.c200, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The "+N more" cell that unfolds the rest of a stacked grid.
class _MoreTile extends StatelessWidget {
  const _MoreTile(
      {required this.count, required this.width, required this.height, required this.onTap});
  final int count;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Show $count more',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: width,
                height: height,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('+$count',
                        style: const TextStyle(
                            color: Cream.c50, fontSize: 24, fontWeight: FontWeight.w800)),
                    Text('MORE',
                        style: TextStyle(
                            color: Cream.c400,
                            fontSize: 10.5,
                            letterSpacing: 1.6,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text('$count more ${count == 1 ? 'playlist' : 'playlists'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Cream.c200, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
