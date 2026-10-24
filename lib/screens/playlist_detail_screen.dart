import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../widgets/ads.dart';

import '../main.dart' show audioHandler, authService;
import '../models/track.dart';
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/offline_block.dart';
import '../widgets/offline_dialog.dart';
import 'download_sheet.dart';
import 'home_intro.dart'
    show PlaylistCover, PlaylistOfflineButton, PlaylistSongRow;
import 'main_shell.dart' show MiniBar;
import 'playlist_share_sheet.dart';
import '../nav.dart';

/// The Spotify-style playlist screen: a big cover, the name, owner and length,
/// the Save-offline / Share / more controls, a Shuffle and a Play button, then
/// the songs. Opened by tapping a playlist anywhere it appears (Home grid, Home
/// list, Library) instead of the old expand-in-place dropdown.
class PlaylistDetailScreen extends StatefulWidget {
  const PlaylistDetailScreen({super.key, required this.list});
  final SavedList list;

  static Route<void> route(SavedList list) => MaterialPageRoute(
        settings: RouteSettings(name: 'playlist:${list.id}'),
        builder: (_) => PlaylistDetailScreen(list: list),
      );

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  final ScrollController _scroll = ScrollController();
  // True once the big header has scrolled away — the pinned bar then shows the
  // name and a small play button, the way Spotify's does.
  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final collapsed = _scroll.hasClients && _scroll.offset > 210;
      if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
    });
    // A synced playlist is a stub (a count, no songs) until it's opened — load
    // its songs the first time the screen is shown, WITHOUT playing it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = context.read<PlayerController>();
      final live = c.savedLists
          .firstWhere((e) => e.id == widget.list.id, orElse: () => widget.list);
      if (live.tracks.isEmpty) c.ensureListTracks(live);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  static String _length(List<Track> tracks) {
    final total = tracks.fold<int>(0, (s, t) => s + (t.seconds ?? 0));
    if (total <= 0) return '';
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    return h > 0 ? ' · ${h}h ${m}min' : ' · ${m}min';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final live = c.savedLists
        .firstWhere((e) => e.id == widget.list.id, orElse: () => widget.list);
    final songs = live.tracks;
    final playingHere = c.currentListId == live.id;
    final curId = c.current?.videoId;
    final blocked = c.offlineRestricted && !c.listPlayableOffline(live);

    void guardedPlay(VoidCallback play) {
      if (blocked) {
        blockedOffline(context, 'Only your downloads play offline.');
        return;
      }
      play();
    }

    return Scaffold(
      backgroundColor: AppInk.c800,
      body: Container(
        // A warm top-down wash behind the header, fading into the page — the
        // gradient Spotify pulls from the cover, kept on this app's palette.
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF3A2F1E), AppInk.c800],
            stops: [0.0, 0.42],
          ),
        ),
        // Top is left to the SliverAppBar (it reserves the status-bar height
        // itself, so the gradient runs behind the notch). Bottom is padded only
        // when there is no mini bar — the mini bar carries its own SafeArea.
        child: SafeArea(
          top: false,
          bottom: c.tracks.isEmpty,
          // Admin-configurable banner for playlist / album pages. With the
          // format off this wrapper returns the list itself, unchanged.
          child: AdBannerWrap(
            screen: 'playlist',
            child: CustomScrollView(
            controller: _scroll,
            slivers: [
              // The pinned bar: just a back button at the top, and — once the
              // big header scrolls away — the playlist name and a small play
              // button fade in, exactly like Spotify's collapsing header.
              SliverAppBar(
                pinned: true,
                elevation: 0,
                backgroundColor:
                    _collapsed ? AppInk.c800 : Colors.transparent,
                // Before it collapses, a top-down scrim behind the bar: the
                // cover scrolls up UNDER it, and with a transparent bar it bled
                // into the status bar and behind the back button as a broken
                // overlap. The gradient keeps the notch area dark and the back
                // button legible until the solid bar takes over.
                flexibleSpace: _collapsed
                    ? null
                    : const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xD90F0D14), Colors.transparent],
                          ),
                        ),
                      ),
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back_rounded, color: Cream.c50),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                title: AnimatedOpacity(
                  opacity: _collapsed ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Text(live.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Cream.c50,
                          fontSize: 16,
                          fontFamily: 'Montserrat',
                          fontWeight: FontWeight.w700)),
                ),
                actions: [
                  AnimatedOpacity(
                    opacity: _collapsed ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: IgnorePointer(
                      ignoring: !_collapsed,
                      child: IconButton(
                        icon: StreamBuilder<bool>(
                          stream: audioHandler.playbackState
                              .map((s) => s.playing)
                              .distinct(),
                          builder: (context, snap) {
                            final showPause = playingHere && (snap.data ?? false);
                            return Icon(
                                showPause
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_fill_rounded,
                                color: Gold.c400,
                                size: 32);
                          },
                        ),
                        onPressed: () => guardedPlay(
                            () => playingHere ? c.toggle() : c.openSaved(live)),
                      ),
                    ),
                  ),
                ],
              ),
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    _Cover(list: live),
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Three lines, then an ellipsis. An album from the
                          // catalogue can be called "Ada / Shake It / Saiyyan /
                          // Aap Ki Khatir / …" — a name like that, unclamped at
                          // 24px, ran down most of the screen and pushed Play
                          // off the bottom. Long-press shows the whole of it.
                          Tooltip(
                            message: live.label,
                            child: Text(live.label,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Cream.c50,
                                    fontSize: 24,
                                    fontFamily: 'Montserrat',
                                    fontWeight: FontWeight.w800,
                                    height: 1.15)),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${authService.user?.name ?? 'You'} · ${live.count} ${live.count == 1 ? 'song' : 'songs'}${_length(songs)}',
                            style: const TextStyle(color: Cream.c400, fontSize: 12.5),
                          ),
                          const SizedBox(height: 10),
                          _ActionBar(
                            list: live,
                            playingHere: playingHere,
                            // Spotify-style toggle: on → start the list shuffled
                            // from a random song; off → just clear the mode.
                            onShuffle: () => guardedPlay(() =>
                                c.shuffle ? c.toggleShuffle() : c.playShuffled(live)),
                            onPlay: () => guardedPlay(() => playingHere
                                ? c.toggle()
                                : (c.shuffle ? c.playShuffled(live) : c.openSaved(live))),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
              if (songs.isNotEmpty)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => OfflineBlock(
                      blocked:
                          c.offlineRestricted && !c.isSongCached(songs[i].videoId),
                      message: 'Not saved offline yet.',
                      child: PlaylistSongRow(
                        track: songs[i],
                        index: i,
                        // Which row is playing. For the in-order playing list,
                        // by queue position — exact, and right even for a
                        // repeated song. Everywhere else (shuffle, or ANOTHER
                        // list that holds the current song — e.g. a searched
                        // song playing while you look at Mixes) by video id, so
                        // the now-playing mark is consistent with Liked. The
                        // `curId != null` guard is load-bearing: an unresolved
                        // import has a null id, and null == null lit every row.
                        active: (playingHere && !c.shuffle)
                            ? i == c.currentIndex
                            : (curId != null && songs[i].videoId == curId),
                        onPlay: () => guardedPlay(() => c.playFromSaved(live, i)),
                        onQueue: () {
                          c.addTrackToQueue(songs[i]);
                          rootMessenger.showSnackBar(
                              const SnackBar(content: Text('Added to the queue')));
                        },
                        // Only a list you built (Mixes included) can have songs
                        // removed — a source list's come from its link.
                        onRemove: live.isOwn
                            ? () => c.removeFromOwnList(live.id, songs[i])
                            : null,
                      ),
                    ),
                    childCount: songs.length,
                  ),
                )
              else
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: c.isHydrating(live.id)
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Gold.c400))
                          : Text(
                              c.online
                                  ? 'No songs loaded yet.'
                                  : 'Offline — connect to load its songs.',
                              style: const TextStyle(color: Cream.c600, fontSize: 12.5)),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
          ),
        ),
        ),
        // Keep the now-playing mini bar visible, the way Spotify does — the
        // full-screen route would otherwise cover the shell's own bar, so a
        // song played from here looked like nothing happened.
        bottomNavigationBar: c.tracks.isEmpty
            ? null
            : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                  child: MiniBar(controller: c),
                ),
              ),
      );
  }
}

/// The big cover — a shadowed, rounded box holding the shared [PlaylistCover]
/// (own art, else a collage auto-formed from the songs).
class _Cover extends StatelessWidget {
  const _Cover({required this.list});
  final SavedList list;

  @override
  Widget build(BuildContext context) {
    final side = MediaQuery.of(context).size.width.clamp(0, 460) * 0.55;
    return Container(
      width: side.toDouble(),
      height: side.toDouble(),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 28,
              offset: const Offset(0, 12)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: PlaylistCover(list: list, memCacheWidth: 640),
    );
  }
}

/// Save-offline / Share / Export on the left, Shuffle + big Play on the right —
/// the row Spotify puts under a playlist's title.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.list,
    required this.playingHere,
    required this.onShuffle,
    required this.onPlay,
  });
  final SavedList list;
  final bool playingHere;
  final VoidCallback onShuffle;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // An unsaved list (a Daily Mix opened to look at) gets a plain Save —
    // keep it without playing. Gone once it is in the library.
    final kept = c.savedLists.any((e) => e.id == list.id);
    return Row(
      children: [
        if (!kept)
          IconButton(
            tooltip: 'Save to your playlists',
            icon: const Icon(Icons.bookmark_add_outlined, color: Cream.c200, size: 22),
            onPressed: () async {
              await c.keepList(list);
              rootMessenger.showSnackBar(
                  SnackBar(content: Text('Saved “${list.label}” to your playlists.')));
            },
          ),
        PlaylistOfflineButton(list: list),
        IconButton(
          tooltip: 'Share',
          icon: const Icon(Icons.ios_share_rounded, color: Cream.c200, size: 22),
          onPressed: () => showPlaylistShareSheet(context, list),
        ),
        // Export downloads every track — needs the network, so it's gone offline.
        if (list.tracks.isNotEmpty && !c.offlineRestricted)
          IconButton(
            tooltip: 'Export',
            icon: const Icon(Icons.save_alt_rounded, color: Cream.c200, size: 22),
            onPressed: () => downloadFlow(context, list.tracks),
          ),
        const Spacer(),
        // Gold whenever shuffle is on (a global mode), like Spotify's green — so
        // the button visibly reflects its state, not only while this list plays.
        IconButton(
          tooltip: c.shuffle ? 'Shuffle on' : 'Shuffle',
          icon: Icon(Icons.shuffle_rounded,
              color: c.shuffle ? Gold.c400 : Cream.c200, size: 24),
          onPressed: onShuffle,
        ),
        const SizedBox(width: 4),
        GestureDetector(
          onTap: onPlay,
          child: Container(
            width: 54,
            height: 54,
            decoration: const BoxDecoration(color: Gold.c400, shape: BoxShape.circle),
            child: StreamBuilder<bool>(
              stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
              builder: (context, snap) {
                final showPause = playingHere && (snap.data ?? false);
                return Icon(showPause ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: AppInk.c900, size: 32);
              },
            ),
          ),
        ),
      ],
    );
  }
}
