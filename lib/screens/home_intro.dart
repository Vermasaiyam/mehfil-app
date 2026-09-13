import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart' show navigatorKey;
import '../models/track.dart';
import '../services/greeting.dart';
import '../services/settings_service.dart';
import '../services/library_service.dart';
import '../widgets/foreground_ticker.dart';
import '../services/stations_service.dart';
import '../services/daily_mix.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/branded_footer.dart';
import '../widgets/now_playing_shelf.dart';
import '../widgets/downloads_card.dart';
import '../widgets/taste_shelf.dart';
import '../widgets/artist_row.dart';
import '../widgets/offline_block.dart';
import '../widgets/offline_dialog.dart';
import '../widgets/recap_card.dart';
import '../widgets/song_menu.dart';
import 'download_sheet.dart';
import 'playlist_detail_screen.dart';
import 'playlist_share_sheet.dart' show showAppShareSheet;
import 'songs_sections.dart';
import '../nav.dart';

/// The scrolling part of the landing: a rotating line about listening, and — if
/// the console has set any — a few one-tap stations. The greeting and clock sit
/// above it, in the fixed header.
class HomeIntro extends StatelessWidget {
  const HomeIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final hasLists = context.watch<PlayerController>().savedLists.isNotEmpty;
    // Plain content column — the scrolling is owned by the home tab's
    // CustomScrollView (so the title and search bar can pin above it).
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Downloads — everything available with no connection, in one place.
          // At the very top so it's the first thing offline (when the rest greys
          // out); hides itself when nothing is saved. See DownloadsCard.
          const DownloadsCard(),
          // Spotify's home opens on a 2-column grid of quick-launch shortcuts —
          // your recent playlists, one tap to play. Renders nothing until there
          // are lists to show.
          const _RecentGrid(),
          // Your Recap (Wrapped), right on Home the way Spotify surfaces it.
          // Hides itself until there is enough listening; its own vertical gap
          // travels with it so a hidden card leaves no empty space.
          const RecapCard(),
          const _QuoteLine(),
          // What is running, already open. Renders nothing with an empty
          // queue, which is every visit that is not a browse.
          const NowPlayingShelf(),
          // Personalized "Made for you" (from onboarding taste) or "Popular
          // right now" (skipped/no taste) — so a fresh home is never empty.
          const TasteShelf(),
          // Circular artist avatars — Spotify-style — from your habits, then
          // taste, then a fallback; tap one to open that artist's songs.
          const ArtistRow(),
          // "Because you listened to {artist}" — implicit taste from what gets
          // played. Renders nothing until there's enough history.
          const ArtistShelves(),
          // "On Repeat" — your most-played, as a one-tap mix. Hides itself when
          // there is too little listening to build one.
          const _OnRepeat(),
          // Daily Mixes — one per artist you play a lot, Spotify-style. Rotates
          // its order daily; hides until there are at least two.
          const _DailyMixes(),
          const SongCarousel(title: 'Jump back in', liked: false),
          const SongCarousel(title: 'Songs you love', liked: true),
          if (hasLists) const _SavedPlaylists(),
          const _Stations(),
          if (!hasLists) const _EmptyHint(),
          // Share Mehfil, at the very end of the home scroll — an easy invite
          // once someone has scrolled their music.
          const SizedBox(height: 24),
          Center(
            child: OutlinedButton.icon(
              onPressed: () => showAppShareSheet(context),
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              style: OutlinedButton.styleFrom(
                foregroundColor: Cream.c50,
                side: BorderSide(color: Cream.c400.withValues(alpha: 0.35)),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
              ),
              label: const Text('Share Mehfil'),
            ),
          ),
          // Branded sign-off — the "Crafted with ❤️ in India" wordmark at the
          // very bottom of the home feed (like Instamart/Blinkit/Zepto, and the
          // ecommerce_app footer).
          const BrandedFooter(),
        ],
      ),
    );
  }
}

/// The home shortcuts grid — your recent playlists as a 2-column grid of
/// compact tiles, one tap to play, exactly where Spotify's home opens. Hidden
/// until there are lists worth showing.
class _RecentGrid extends StatelessWidget {
  const _RecentGrid();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // Liked Songs is pinned first, exactly as Spotify keeps it top-left of the
    // home shortcuts — then up to 7 real playlists, so the grid holds Liked + 7.
    final lists = c.savedLists
        .where((l) =>
            l.id == PlayerController.mixesId || l.count > 1 || l.pinned)
        .take(7)
        .toList();
    if (lists.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GridView.count(
        // Zero, explicitly: a GridView with null padding inherits the ambient
        // MediaQuery safe-area insets (status-bar + nav-bar), which showed as big
        // empty gaps above and below this grid.
        padding: EdgeInsets.zero,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisCount: 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 2.9,
        children: [
          const _LikedTile(),
          for (final l in lists) _RecentTile(list: l),
        ],
      ),
    );
  }
}

/// The Liked-Songs shortcut in the home grid — Spotify's fixed top-left tile.
/// A heart cover and the name; tapping opens the Liked detail screen.
class _LikedTile extends StatelessWidget {
  const _LikedTile();

  @override
  Widget build(BuildContext context) {
    final active =
        context.watch<PlayerController>().currentListId == PlayerController.likedId;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(LikedSongsScreen.route()),
      child: Container(
        decoration: BoxDecoration(
          color: active ? Gold.c400.withValues(alpha: 0.16) : AppInk.c700,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Container(
              width: 52,
              height: double.infinity,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Gold.c400, Color(0xFF7A5CFF)],
                ),
              ),
              child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 22),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text('Liked Songs',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: active ? Gold.c400 : Cream.c200,
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.list});
  final SavedList list;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final active = c.currentListId == list.id;
    return OfflineBlock(
      blocked: c.offlineRestricted && !c.listPlayableOffline(list),
      message: 'Only your downloads play offline.',
      child: GestureDetector(
      // Tap opens the playlist's own screen (Spotify-style), where its songs
      // and the play/shuffle/download controls live — no more play-on-tap.
      onTap: () => Navigator.of(context).push(PlaylistDetailScreen.route(list)),
      child: Container(
        decoration: BoxDecoration(
          color: active ? Gold.c400.withValues(alpha: 0.16) : AppInk.c700,
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: double.infinity,
              child: PlaylistCover(list: list, memCacheWidth: 128),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(list.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: active ? Gold.c400 : Cream.c200,
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

/// A cover for a playlist that has no art and no loaded songs yet — a warm dark
/// tile with its initial in gold serif, on the app's own palette (no off-theme
/// colours). No network, so it's free on low-end devices.
class GeneratedCover extends StatelessWidget {
  const GeneratedCover({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final trimmed = label.trim();
    final ch = trimmed.isEmpty ? '♪' : trimmed.characters.first.toUpperCase();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppInk.c600, AppInk.c800],
        ),
      ),
      alignment: Alignment.center,
      child: Text(ch,
          style: TextStyle(
              color: Gold.c400.withValues(alpha: 0.85),
              fontSize: 20,
              fontWeight: FontWeight.w700,
              fontFamily: 'Montserrat')),
    );
  }
}

/// A playlist's cover: its own art if it has one, else a 2×2 collage formed from
/// its first four songs — Spotify's auto-cover, and how Mixes (which has no art
/// of its own) and any art-less list get a picture. Falls back to the first
/// song, then a generated tile. Fills its parent box; the caller sizes/clips it.
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({super.key, required this.list, this.memCacheWidth = 256});
  final SavedList list;
  final int memCacheWidth;

  Widget _img(String url) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: memCacheWidth,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => GeneratedCover(label: list.label),
        errorWidget: (_, __, ___) => GeneratedCover(label: list.label),
      );

  @override
  Widget build(BuildContext context) {
    // A LINK-formed list keeps its own image — the cover from the link, else its
    // first song's — exactly as before. Only playlists the listener BUILDS (own
    // lists, and Mixes) form a collage from their songs.
    if (!list.isOwn) {
      final url = (list.artUrl != null && list.artUrl!.isNotEmpty)
          ? list.artUrl!
          : (list.tracks.isNotEmpty ? list.tracks.first.thumbnail : '');
      return url.isEmpty ? GeneratedCover(label: list.label) : _img(url);
    }
    if (list.artUrl != null && list.artUrl!.isNotEmpty) return _img(list.artUrl!);
    // Distinct song covers only — an unresolved import falls its thumbnail back
    // to the list's own art, which would make a collage of four identical tiles.
    final thumbs = <String>[];
    for (final t in list.tracks) {
      final u = t.thumbnail;
      if (u.isNotEmpty && !thumbs.contains(u)) thumbs.add(u);
      if (thumbs.length == 4) break;
    }
    if (thumbs.length >= 4) {
      // Column/Row of Expanded (not a GridView) so it fills any aspect — the
      // square detail cover and the short, wide grid tile alike.
      return Column(
        children: [
          Expanded(
            child: Row(children: [
              Expanded(child: _img(thumbs[0])),
              Expanded(child: _img(thumbs[1])),
            ]),
          ),
          Expanded(
            child: Row(children: [
              Expanded(child: _img(thumbs[2])),
              Expanded(child: _img(thumbs[3])),
            ]),
          ),
        ],
      );
    }
    if (thumbs.isNotEmpty) return _img(thumbs.first);
    return GeneratedCover(label: list.label);
  }
}

/// "On Repeat" — a generated mix of your most-played songs (services/insights
/// recommendTracks), one tap to play the lot. A featured card near the top, the
/// way Spotify surfaces "Made for you". Hidden until there is enough listening.
/// Loaded once per mount; it refreshes on the next visit / app start.
class _OnRepeat extends StatefulWidget {
  const _OnRepeat();

  @override
  State<_OnRepeat> createState() => _OnRepeatState();
}

class _OnRepeatState extends State<_OnRepeat> {
  List<Track> _tracks = const [];
  // True when the list was built from TASTE (a new listener with too little
  // history) rather than actual play counts, so the subtitle reads honestly.
  bool _fromTaste = false;
  int _seenVersion = -1;

  /// The On Repeat songs. Most-played first when there's enough history; else —
  /// for a listener with 0/1-2 songs — seeded from taste (picked genres, picked
  /// or clicked artists, then popular), so a new listener still gets a card.
  Future<void> _load() async {
    final c = context.read<PlayerController>();
    final recs = await c.recommended();
    if (!mounted) return;
    var out = [
      for (final r in recs)
        Track(videoId: r.videoId, title: r.title ?? 'Unknown', artist: r.artist, artUrl: r.art),
    ];
    if (c.offlineRestricted) {
      out = out.where((t) => c.isSongCached(t.videoId)).toList();
    }
    if (out.length >= 4 || !c.online) {
      setState(() {
        _tracks = out;
        _fromTaste = false;
      });
      return;
    }
    // Thin history → build from taste. artistCircles is the same waterfall the
    // Artists row uses (played → picked/clicked artists → picked genres →
    // popular), so a fresh listener's picks fill the card.
    final s = context.read<SettingsService>();
    final seeds = (await c.artistCircles(s)).map((a) => a.name).take(5).toList();
    if (!mounted) return;
    final taste = await searchSeeds(context, seeds);
    if (mounted) {
      setState(() {
        _tracks = taste;
        _fromTaste = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Recompute only when the recommendation source actually changes (a
    // cross-device warm resolved) — not on every playback tick.
    final version = context.select<PlayerController, int>((c) => c.recVersion);
    if (_seenVersion != version) {
      _seenVersion = version;
      _load();
    }
    // watch so the playing-song highlight follows the queue.
    final c = context.watch<PlayerController>();
    final recs = _tracks;
    if (recs.length < 4) return const SizedBox.shrink();
    final curId = c.current?.videoId;
    final recTracks = recs;
    final firstArt = recs.first.thumbnail;
    final art = firstArt.isNotEmpty ? firstArt : null;
    return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Container(
            decoration: BoxDecoration(
              // Muted, not neon — the old pink→purple fought the warm/ink
              // palette. A deep, restrained violet that still reads as its own
              // featured card.
              gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF3E2F58), Color(0xFF1C1826)]),
              borderRadius: BorderRadius.circular(16),
            ),
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                // Open by default — the songs are the point of the card.
                initiallyExpanded: true,
                iconColor: Colors.white,
                collapsedIconColor: Colors.white70,
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                childrenPadding: const EdgeInsets.only(bottom: 6),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: art == null
                        ? const Icon(Icons.repeat_rounded,
                            color: Colors.white70, size: 22)
                        : Opacity(
                            opacity: 0.85,
                            child: CachedNetworkImage(
                              imageUrl: art,
                              fit: BoxFit.cover,
                              memCacheWidth: 128,
                              fadeInDuration: Duration.zero,
                              placeholder: (_, __) => const SizedBox.shrink(),
                              errorWidget: (_, __, ___) =>
                                  const Icon(Icons.repeat_rounded, color: Colors.white70),
                            ),
                          ),
                  ),
                ),
                title: const Text('On Repeat',
                    style: TextStyle(
                        color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                subtitle: Text(
                    '${recs.length} songs · ${_fromTaste ? 'picked for you' : 'your most played'}',
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85), fontSize: 11.5)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Play it in a random order — one shuffled pass of the same
                    // mix, like the artist screen's Shuffle.
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Shuffle',
                      icon: const Icon(Icons.shuffle_rounded, color: Colors.white, size: 22),
                      onPressed: () => c.playRecommendedList([...recTracks]..shuffle()),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Play',
                      icon: const Icon(Icons.play_circle_fill_rounded,
                          color: Colors.white, size: 30),
                      onPressed: () => c.playRecommendedList(recTracks),
                    ),
                    const Icon(Icons.expand_more_rounded, color: Colors.white70),
                  ],
                ),
                // The songs in their OWN fixed-height scrolling list (the old On
                // Repeat feel), so the card stays compact and the songs scroll
                // within it rather than expanding the whole home page.
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 264),
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < recs.length; i++)
                            Builder(builder: (context) {
                              final t = recs[i];
                              return PlaylistSongRow(
                                track: t,
                                index: i,
                                // Song-level, like Liked — the current song is
                                // marked wherever it appears, not only when this
                                // list is the one playing. Null-guarded so an
                                // unresolved id can't light every row.
                                active: curId != null && t.videoId == curId,
                                onPlay: () =>
                                    c.playRecommendedList(recTracks, startIndex: i),
                                onQueue: () {
                                  c.addTrackToQueue(t);
                                  rootMessenger.showSnackBar(
                                      const SnackBar(content: Text('Added to the queue')));
                                },
                              );
                            }),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
  }
}

/// Daily Mixes — a horizontal row of per-artist mixes built from the listener's
/// own history (the controller's [PlayerController.dailyMixes]). Each tile plays
/// that artist's catalogue, day-shuffled. Hides until there are two mixes.
class _DailyMixes extends StatefulWidget {
  const _DailyMixes();
  @override
  State<_DailyMixes> createState() => _DailyMixesState();
}

/// Daily Mixes — auto-made playlists, one per artist, for EVERY listener (see
/// PlayerController.dailyMixes). Tapping one opens it like any playlist;
/// listening from there saves it to "Your playlists". A tick marks the mixes
/// already yours.
class _DailyMixesState extends State<_DailyMixes> {
  List<({String name, String? art})> _mixes = const [];
  int _loadedVersion = -1;
  int _artistsVersion = -1;
  String _tasteSig = '';
  String? _busy;

  Future<void> _load(SettingsService s) async {
    final c = context.read<PlayerController>();
    final base = await c.dailyMixes(s);
    if (!mounted) return;
    setState(() => _mixes = base); // monograms first…
    final filled = await Future.wait(base.map((a) => withArtistArt(c, a)));
    if (mounted) setState(() => _mixes = filled); // …then real covers
  }

  /// Open the mix's playlist detail screen — not play it. Listening from
  /// there (Play, Shuffle, a song) is what saves it to "Your playlists".
  Future<void> _open(PlayerController c, String artist) async {
    if (_busy != null) return;
    if (blockedOffline(context, 'Daily Mixes load fresh from the internet — connect to open one.')) {
      return;
    }
    setState(() => _busy = artist);
    try {
      final list = await c.dailyMixList(artist);
      if (!mounted) return;
      if (list == null) {
        rootMessenger.showSnackBar(
            SnackBar(content: Text('Nothing to play for $artist right now.')));
        return;
      }
      await Navigator.of(context).push(PlaylistDetailScreen.route(list));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// The plain Save on a tile: keep the mix without playing it.
  Future<void> _save(PlayerController c, String artist) async {
    if (_busy != null) return;
    if (blockedOffline(context, 'Daily Mixes load fresh from the internet — connect to save one.')) {
      return;
    }
    setState(() => _busy = artist);
    try {
      final list = await c.dailyMixList(artist);
      if (list == null) {
        rootMessenger.showSnackBar(
            SnackBar(content: Text('Nothing to save for $artist right now.')));
        return;
      }
      await c.keepList(list);
      rootMessenger.showSnackBar(
          SnackBar(content: Text('Saved “${list.label}” to your playlists.')));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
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
    if (_mixes.isEmpty) return const SizedBox.shrink();
    final c = context.read<PlayerController>();
    final saved = context.select<PlayerController, Set<String>>(
        (c) => {for (final l in c.savedLists) l.id});
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 10),
            child: Text('Daily Mixes',
                style: TextStyle(
                    color: Cream.c50, fontSize: 16, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
          ),
          SizedBox(
            height: 170,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: _mixes.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => _DailyMixTile(
                mix: _mixes[i],
                n: i + 1,
                saved: saved.contains(dailyMixId(_mixes[i].name)),
                busy: _busy == _mixes[i].name,
                onTap: () => _open(c, _mixes[i].name),
                onSave: () => _save(c, _mixes[i].name),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyMixTile extends StatelessWidget {
  const _DailyMixTile(
      {required this.mix,
      required this.n,
      required this.onTap,
      required this.onSave,
      this.saved = false,
      this.busy = false});
  final ({String name, String? art}) mix;
  final int n;
  final bool saved;
  final bool busy;
  final VoidCallback onTap;
  /// The plain Save (+) in the corner — keep the mix without playing it.
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final art = mix.art;
    return Semantics(
      button: true,
      label: 'Open Daily Mix $n, ${mix.name}${saved ? ', in your playlists' : ''}',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 128,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    SizedBox(
                      width: 128,
                      height: 128,
                      child: art == null || art.isEmpty
                          ? Container(
                              color: AppInk.c700,
                              child: Center(
                                child: Text(
                                  mix.name.isNotEmpty ? mix.name[0].toUpperCase() : '?',
                                  style: const TextStyle(
                                      color: Cream.c400, fontSize: 34, fontWeight: FontWeight.w800),
                                ),
                              ),
                            )
                          : CachedNetworkImage(
                              imageUrl: art,
                              fit: BoxFit.cover,
                              memCacheWidth: 256,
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
                        child: Text('Daily Mix $n',
                            style: const TextStyle(
                                color: Cream.c50, fontSize: 10.5, fontWeight: FontWeight.w700)),
                      ),
                    ),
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
                              label: 'Save Daily Mix $n, ${mix.name}, to your playlists',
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
              Text(mix.name,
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

/// Shown on a fresh, empty landing — a quiet nudge toward the paste bar above,
/// so the open space feels intentional instead of unfinished.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 36),
      child: Column(
        children: [
          Icon(Icons.library_music_outlined,
              color: Gold.c400.withValues(alpha: 0.55), size: 30),
          const SizedBox(height: 12),
          Text('Your playlists will gather here',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Cream.c200, fontSize: 14)),
          const SizedBox(height: 6),
          Text(
            'Paste a YouTube or Spotify link above, or search a song —\nwhatever you play is saved for next time.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Cream.c600, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}

/// Your saved playlists, right on the landing so it isn't a wall of empty space.
/// Each one opens into its songs — tap a song to play it, or queue it up.
class _SavedPlaylists extends StatelessWidget {
  const _SavedPlaylists();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // A one-track "playlist" is a single song that belongs in Mixes, not a
    // shelf of its own — hide the clutter (including any synced from the older
    // web behaviour). Mixes always shows; an explicitly pinned single stays.
    final lists = c.savedLists
        .where((l) =>
            l.id == PlayerController.mixesId || l.count > 1 || l.pinned)
        .toList();
    if (lists.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your playlists',
              style: TextStyle(color: Cream.c600, fontSize: 12)),
          const SizedBox(height: 8),
          for (final l in lists) PlaylistCard(list: l),
        ],
      ),
    );
  }
}

/// A saved playlist as a tappable row — cover, name, count, a Save-offline
/// toggle and a Play button. Tapping the row (its cover or name) opens the
/// playlist's own screen where the songs and full controls live, the way
/// Spotify does it. Used on Home and in the Library, so the interaction is the
/// same wherever a playlist appears.
class PlaylistCard extends StatelessWidget {
  const PlaylistCard({super.key, required this.list, this.onOpen, this.trailingMenu});
  final SavedList list;

  /// Called when a play action actually starts (so a host sheet can close).
  final VoidCallback? onOpen;

  /// An extra control on the row — the Library passes its pin/rename/remove
  /// menu here; Home passes nothing.
  final Widget? trailingMenu;

  @override
  Widget build(BuildContext context) {
    // watch (not read) so the playing highlight follows the queue.
    final c = context.watch<PlayerController>();
    // Read the LIVE list by id, not the stub captured when this row was built.
    final live = c.savedLists.firstWhere((e) => e.id == list.id, orElse: () => list);
    final playingHere = c.currentListId == list.id;
    // Offline / too-poor-to-stream: a list with nothing cached is greyed and
    // locked, the rest stay live (Spotify-style). Auto-cache counts.
    final blocked = c.offlineRestricted && !c.listPlayableOffline(live);
    return OfflineBlock(
      blocked: blocked,
      message: 'Only your downloads play offline.',
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: AppInk.c700,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // Tap the row (cover, name — anything but the buttons) to open the
          // playlist's own screen.
          onTap: () => Navigator.of(context)
              .push(PlaylistDetailScreen.route(live)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: PlaylistCover(list: live, memCacheWidth: 128),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (live.pinned) ...[
                            Icon(Icons.push_pin, color: Gold.c400, size: 13),
                            const SizedBox(width: 5),
                          ],
                          Expanded(
                            child: Text(live.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: playingHere ? Gold.c400 : Cream.c50,
                                    fontSize: 14)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text('${live.count} songs',
                          style: const TextStyle(color: Cream.c400, fontSize: 11.5)),
                    ],
                  ),
                ),
                // Download toggle, right on the row where Spotify keeps it.
                PlaylistOfflineButton(list: live),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.play_circle_fill_rounded,
                      color: Cream.c50, size: 30),
                  onPressed: () {
                    c.openSaved(live);
                    onOpen?.call();
                  },
                ),
                if (trailingMenu != null) trailingMenu!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The manual "Save offline" toggle, compact, on the playlist card header — the
/// download control Spotify puts on a playlist, so it's found without expanding.
/// Three states: download (tap to save) / saving (spinner) / done (green check,
/// tap to remove). For a not-yet-loaded stub it loads the songs first, then
/// downloads. Separate from the automatic auto-cache and from Export.
class PlaylistOfflineButton extends StatelessWidget {
  const PlaylistOfflineButton({super.key, required this.list});
  final SavedList list;

  Future<void> _save(BuildContext context, PlayerController c) async {
    final messenger = rootMessenger;
    if (!c.online) {
      messenger.showSnackBar(const SnackBar(
          content: Text("You're offline — connect to download.")));
      return;
    }
    var songs = list.tracks;
    if (songs.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Loading its songs…')));
      await c.ensureListTracks(list);
      songs = c.savedLists
          .firstWhere((e) => e.id == list.id, orElse: () => list)
          .tracks;
    }
    if (songs.isEmpty) {
      messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't load its songs to download.")));
      return;
    }
    final mgr = c.downloadListOffline(list.id, songs);
    // Open the live downloads list right away — the same widget the single-song
    // save opens — so the backup is visible with its per-song progress, not just
    // the small ring on the card. Use the ROOT navigator context, not this
    // card's: when the songs had to be loaded first (await above), the home list
    // rebuilds and the card's own context can go stale, silently skipping the
    // sheet — the "widget didn't appear" bug on a not-yet-loaded playlist.
    final navCtx = navigatorKey.currentContext;
    // Safe: a FRESH read of the global navigator's context, not the awaited one.
    // ignore: use_build_context_synchronously
    if (navCtx != null) showDownloadsList(navCtx, mgr);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final mgr = c.downloads;
    final saving = mgr != null && mgr.forOffline && mgr.listId == list.id && mgr.active;

    // Saving offline pulls the files down — offer nothing to tap with no
    // connection (an in-flight download still shows its progress below).
    if (c.offlineRestricted && !saving) return const SizedBox.shrink();

    if (saving) {
      // A determinate ring showing how much of the playlist is backed up, with
      // the song count under it — not just an endless spinner. Tap to open the
      // per-song list (each song's own download %).
      //
      // ListenableBuilder on the manager: per-song progress fires mgr.notify(),
      // NOT the controller, so without listening here the ring/count sat frozen
      // at 0 the whole download — "saving but the count doesn't move".
      return InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: () => showDownloadsList(context, mgr),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: ListenableBuilder(
            listenable: mgr,
            builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Gold.c400,
                    backgroundColor: AppInk.c600,
                    value: mgr.overallProgress),
              ),
              const SizedBox(height: 3),
              Text('${mgr.doneCount}/${mgr.items.length}',
                  style: TextStyle(color: Cream.c400, fontSize: 9)),
            ],
          ),
          ),
        ),
      );
    }
    if (c.isListFullyOffline(list)) {
      return IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: 'Downloaded — tap to remove',
        icon: const Icon(Icons.download_done_rounded,
            color: Color(0xFF2FA46A), size: 22),
        onPressed: () async {
          await c.removeListDownload(list.id, list.tracks);
          if (context.mounted) {
            rootMessenger.showSnackBar(
                const SnackBar(content: Text('Removed from downloads')));
          }
        },
      );
    }
    return IconButton(
      visualDensity: VisualDensity.compact,
      tooltip: 'Save offline',
      icon: const Icon(Icons.download_for_offline_outlined,
          color: Gold.c400, size: 22),
      onPressed: () => _save(context, c),
    );
  }
}

class PlaylistSongRow extends StatelessWidget {
  const PlaylistSongRow(
      {super.key,
      required this.track,
      required this.index,
      required this.onPlay,
      required this.onQueue,
      this.onRemove,
      this.active = false});
  final Track track;
  final int index;
  final VoidCallback onPlay;
  final VoidCallback onQueue;
  final VoidCallback? onRemove;

  /// The song currently playing from this list — highlighted, with a play glyph
  /// where the track number would be.
  final bool active;

  @override
  Widget build(BuildContext context) {
    // This song's OWN cover only — NOT track.thumbnail, which falls back to the
    // playlist's collage for an unresolved import, so every row showed the same
    // playlist picture. Its own art, or its video's; else a neutral placeholder
    // until it resolves.
    final art = (track.artUrl != null && track.artUrl!.isNotEmpty)
        ? track.artUrl!
        : (track.videoId != null && track.videoId!.isNotEmpty
            ? 'https://i.ytimg.com/vi/${track.videoId}/mqdefault.jpg'
            : null);
    return InkWell(
      onTap: onPlay,
      child: Container(
        color: active ? Gold.c400.withValues(alpha: 0.10) : null,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: active
                  ? const Icon(Icons.equalizer_rounded, color: Gold.c400, size: 15)
                  : Text('${index + 1}',
                      style: TextStyle(color: Cream.c600, fontSize: 12)),
            ),
            const SizedBox(width: 8),
            // Per-song cover — small and disk-cached, capped in memory so a long
            // list stays light on low-end devices.
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 36,
                height: 36,
                child: art == null
                    ? Container(
                        color: AppInk.c600,
                        child: const Icon(Icons.music_note_rounded,
                            color: Cream.c600, size: 16))
                    : CachedNetworkImage(
                        imageUrl: art,
                        fit: BoxFit.cover,
                        memCacheWidth: 96,
                        fadeInDuration: Duration.zero,
                        placeholder: (_, __) => Container(color: AppInk.c600),
                        errorWidget: (_, __, ___) => Container(
                            color: AppInk.c600,
                            child: const Icon(Icons.music_note_rounded,
                                color: Cream.c600, size: 16)),
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? Gold.c400 : Cream.c200,
                      fontSize: 13,
                      fontWeight: active ? FontWeight.w600 : FontWeight.normal)),
            ),
            SongMenu(track: track, onQueue: onQueue),
          ],
        ),
      ),
    );
  }
}


/// A live clock — big serif time and a date line, from the listener's own
/// device, the way the website's top bar reads. Ticks to the minute.
class Clock extends StatefulWidget {
  const Clock({super.key});
  @override
  State<Clock> createState() => _ClockState();
}

class _ClockState extends State<Clock> with WidgetsBindingObserver, ForegroundTicker {
  DateTime _now = DateTime.now();

  @override
  Duration get tickEvery => const Duration(seconds: 20);
  @override
  void onForegroundTick() {
    if (mounted) setState(() => _now = DateTime.now());
  }

  @override
  void initState() {
    super.initState();
    startTicker();
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _months = [
    'JANUARY', 'FEBRUARY', 'MARCH', 'APRIL', 'MAY', 'JUNE',
    'JULY', 'AUGUST', 'SEPTEMBER', 'OCTOBER', 'NOVEMBER', 'DECEMBER',
  ];

  @override
  Widget build(BuildContext context) {
    final h24 = _now.hour;
    final h = h24 % 12 == 0 ? 12 : h24 % 12;
    final m = _now.minute.toString().padLeft(2, '0');
    final ampm = h24 < 12 ? 'am' : 'pm';
    final date =
        '${_days[_now.weekday - 1]} · ${_now.day} ${_months[_now.month - 1]}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: '$h:$m',
                style: const TextStyle(
                    color: Cream.c50, fontSize: 38, fontFamily: 'Montserrat', fontWeight: FontWeight.w500, height: 1),
              ),
              TextSpan(
                text: ' $ampm',
                style: TextStyle(
                    color: Cream.c400, fontSize: 18, fontFamily: 'Montserrat', fontWeight: FontWeight.w500, height: 1),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(date,
            style: TextStyle(
                color: Gold.c400.withValues(alpha: 0.85),
                fontSize: 10.5,
                letterSpacing: 2)),
      ],
    );
  }
}

/// The greeting from your own clock — reused in the home header.
class GreetingLine extends StatefulWidget {
  const GreetingLine({super.key});
  @override
  State<GreetingLine> createState() => _GreetingLineState();
}

class _GreetingLineState extends State<GreetingLine>
    with WidgetsBindingObserver, ForegroundTicker {
  late Greeting _g;

  @override
  Duration get tickEvery => const Duration(minutes: 1);
  // Re-read every minute so an evening turning to night, or midnight passing,
  // does not leave yesterday's greeting up.
  @override
  void onForegroundTick() => _read();

  @override
  void initState() {
    super.initState();
    _read();
    startTicker();
  }

  void _read() {
    final now = DateTime.now();
    setState(() => _g = greetingFor(now, now.hour));
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_g.hello,
            style: const TextStyle(
                color: Cream.c50, fontSize: 21, fontFamily: 'Montserrat', fontWeight: FontWeight.w500)),
        const SizedBox(height: 4),
        Text(_g.line,
            style: const TextStyle(color: Cream.c400, fontSize: 12.5, height: 1.4)),
      ],
    );
  }
}

class _QuoteLine extends StatefulWidget {
  const _QuoteLine();
  @override
  State<_QuoteLine> createState() => _QuoteLineState();
}

class _QuoteLineState extends State<_QuoteLine>
    with WidgetsBindingObserver, ForegroundTicker {
  int _at = 0;
  int _roll = 3; // seeds the first shuffle without Math.random at construction

  @override
  Duration get tickEvery => const Duration(seconds: 9);
  @override
  void onForegroundTick() => _shuffle();

  @override
  void initState() {
    super.initState();
    _at = DateTime.now().second % quotes.length;
    startTicker();
  }

  void _shuffle() {
    _roll = (_roll * 7 + 3) % (quotes.length - 1); // cheap changing index
    setState(() => _at = nextQuote(_at, _roll));
  }

  @override
  void dispose() {
    stopTicker();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = quotes[_at];
    return GestureDetector(
      onTap: _shuffle,
      child: Column(
        children: [
          Text(
            q.text,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Cream.c200,
                fontSize: 15,
                height: q.hi ? 1.8 : 1.5,
                fontFamily: 'Montserrat', fontWeight: FontWeight.w600),
          ),
          if (q.who != null) ...[
            const SizedBox(height: 6),
            Text('— ${q.who}',
                style: const TextStyle(color: Cream.c600, fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

class _Stations extends StatefulWidget {
  const _Stations();
  @override
  State<_Stations> createState() => _StationsState();
}

class _StationsState extends State<_Stations> {
  late final Future<List<Station>> _future = StationsService().fetch();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Station>>(
      future: _future,
      builder: (context, snap) {
        final stations = snap.data ?? const <Station>[];
        if (stations.isEmpty) return const SizedBox.shrink();
        final c = context.read<PlayerController>();
        return Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Start with one of these',
                  style: TextStyle(color: Cream.c600, fontSize: 12)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in stations)
                    GestureDetector(
                      onTap: () {
                        if (blockedOffline(context,
                            'Stations load fresh from the internet — connect to play one.')) {
                          return;
                        }
                        c.open(s.list);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppInk.c700,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(s.title,
                                style: const TextStyle(
                                    color: Cream.c50, fontSize: 13)),
                            if (s.subtitle != null)
                              Text(s.subtitle!,
                                  style: const TextStyle(
                                      color: Cream.c400, fontSize: 11)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
