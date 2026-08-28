import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart' show audioHandler, authService;
import '../models/track.dart';
import '../services/library_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/offline_block.dart';
import '../widgets/offline_dialog.dart';
import 'download_sheet.dart';
import 'home_intro.dart'
    show GeneratedCover, PlaylistOfflineButton, PlaylistSongRow;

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
  @override
  void initState() {
    super.initState();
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
        child: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back_rounded, color: Cream.c50),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    const SizedBox(height: 4),
                    _Cover(list: live),
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(live.label,
                              style: const TextStyle(
                                  color: Cream.c50,
                                  fontSize: 24,
                                  fontFamily: 'Montserrat',
                                  fontWeight: FontWeight.w800,
                                  height: 1.15)),
                          const SizedBox(height: 8),
                          Text(
                            '${authService.user?.name ?? 'You'} · ${live.count} ${live.count == 1 ? 'song' : 'songs'}${_length(songs)}',
                            style: const TextStyle(color: Cream.c400, fontSize: 12.5),
                          ),
                          const SizedBox(height: 10),
                          _ActionBar(
                            list: live,
                            playingHere: playingHere,
                            onShuffle: () => guardedPlay(() {
                              if (!c.shuffle) c.toggleShuffle();
                              c.openSaved(live);
                            }),
                            onPlay: () => guardedPlay(
                                () => playingHere ? c.toggle() : c.openSaved(live)),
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
                        active: playingHere && songs[i].videoId == curId,
                        onPlay: () => guardedPlay(() => c.playFromSaved(live, i)),
                        onQueue: () {
                          c.addTrackToQueue(songs[i]);
                          ScaffoldMessenger.of(context).showSnackBar(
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
    );
  }
}

/// The cover — the list's own art, else a 2×2 collage of its first four songs
/// (Spotify's auto-cover), else a generated tile.
class _Cover extends StatelessWidget {
  const _Cover({required this.list});
  final SavedList list;

  Widget _img(String url) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 640,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => Container(color: AppInk.c600),
        errorWidget: (_, __, ___) => Container(color: AppInk.c600),
      );

  @override
  Widget build(BuildContext context) {
    final side = MediaQuery.of(context).size.width.clamp(0, 460) * 0.55;
    final tracks = list.tracks;
    Widget inner;
    if (list.artUrl != null && list.artUrl!.isNotEmpty) {
      inner = _img(list.artUrl!);
    } else if (tracks.length >= 4) {
      inner = GridView.count(
        crossAxisCount: 2,
        physics: const NeverScrollableScrollPhysics(),
        children: [for (var i = 0; i < 4; i++) _img(tracks[i].thumbnail)],
      );
    } else if (tracks.isNotEmpty) {
      inner = _img(tracks.first.thumbnail);
    } else {
      inner = GeneratedCover(label: list.label);
    }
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
      child: inner,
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
    return Row(
      children: [
        PlaylistOfflineButton(list: list),
        IconButton(
          tooltip: 'Share',
          icon: const Icon(Icons.ios_share_rounded, color: Cream.c200, size: 22),
          onPressed: () => c.shareList(list),
        ),
        if (list.tracks.isNotEmpty)
          IconButton(
            tooltip: 'Export',
            icon: const Icon(Icons.save_alt_rounded, color: Cream.c200, size: 22),
            onPressed: () => downloadFlow(context, list.tracks),
          ),
        const Spacer(),
        IconButton(
          tooltip: 'Shuffle',
          icon: Icon(Icons.shuffle_rounded,
              color: c.shuffle && playingHere ? Gold.c400 : Cream.c200, size: 24),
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
