import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../screens/add_to_playlist_sheet.dart';
import '../screens/download_sheet.dart';
import '../screens/playlist_share_sheet.dart';
import '../services/blocklist_service.dart';
import '../services/own_lists.dart' show sameSong;
import '../state/player_controller.dart';
import '../nav.dart';
import '../theme.dart';

/// The per-song "…" menu — a Spotify-style bottom sheet with EVERY action a song
/// can have, so it's the same wherever a song appears (playlists, carousels,
/// liked, recently played, search, queue): add to queue, like/unlike, add to a
/// playlist, save offline / download to device, and — for each of your own
/// playlists that already holds this song — remove it from that playlist.
///
/// Self-contained: it reads the controller itself and figures out which lists
/// the song is in, so a caller only hands it the track.
class SongMenu extends StatelessWidget {
  const SongMenu(
      {super.key,
      required this.track,
      this.onQueue,
      this.onRemoveFromHistory,
      this.color,
      this.size = 20});
  final Track track;

  /// Optional override for "Add to queue" (e.g. to show a custom toast). When
  /// null the menu queues the track itself.
  final VoidCallback? onQueue;

  /// When set (a history row), the menu offers "Remove from history".
  final VoidCallback? onRemoveFromHistory;

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'More',
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.more_vert_rounded, color: color ?? Cream.c400, size: size),
      onPressed: () =>
          open(context, track, onQueue: onQueue, onRemoveFromHistory: onRemoveFromHistory),
    );
  }

  /// Open the full song menu from ANY custom trigger (a compact overlay button on
  /// a carousel card, a long-press, etc.) — not only the built-in "…" button.
  static void open(BuildContext context, Track track,
      {VoidCallback? onQueue, VoidCallback? onRemoveFromHistory}) {
    final c = context.read<PlayerController>();
    final messenger = rootMessenger;
    final liked = c.isTrackLiked(track);
    // Every playlist that already holds this song — own or link-formed — so it
    // can be removed from each right here ("remove from any playlist it's in").
    // Removing from a link-formed list turns it into your own edited copy.
    final inLists =
        c.savedLists.where((l) => l.tracks.any((t) => sameSong(t, track))).toList();

    openOnce('songmenu', () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      // Tall menus (a song in many playlists) overflowed the screen. Let the
      // sheet grow and scroll instead of clipping the bottom rows.
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.8),
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration:
                    BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: track.thumbnail.isEmpty
                            ? Container(
                                color: AppInk.c600,
                                child: const Icon(Icons.music_note_rounded,
                                    color: Cream.c600, size: 18))
                            : CachedNetworkImage(
                                imageUrl: track.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 128,
                                errorWidget: (_, __, ___) => Container(
                                    color: AppInk.c600,
                                    child: const Icon(Icons.music_note_rounded,
                                        color: Cream.c600, size: 18))),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c50, fontSize: 14.5)),
                          if (track.artist != null)
                            Text(track.artist!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Cream.c400, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white10, height: 1),
              // Scrolls when the list of actions is taller than the sheet — a
              // song in many playlists used to overflow the bottom.
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _menuRow(sheetCtx, Icons.queue_music_rounded, 'Add to queue', () {
                        if (onQueue != null) {
                          onQueue();
                        } else {
                          c.addTrackToQueue(track);
                          messenger.showSnackBar(const SnackBar(content: Text('Added to queue')));
                        }
                      }),
                      _menuRow(
                          sheetCtx,
                          liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          liked ? 'Remove from liked' : 'Add to liked', () {
                        c.likeResolving(track);
                        messenger.showSnackBar(SnackBar(
                            content: Text(liked ? 'Removed from liked' : 'Added to liked')));
                      }, tint: liked ? Gold.c400 : null),
                      _menuRow(sheetCtx, Icons.playlist_add_rounded, 'Add to a playlist',
                          () => showAddToPlaylist(context, track)),
                      if (c.isSongCached(track.videoId))
                        // Saved offline (auto-backed-up or downloaded): tapping
                        // removes it from offline — the manual counterpart to the
                        // automatic backup. Works with no connection, so it stays.
                        _menuRow(sheetCtx, Icons.delete_outline_rounded,
                            'Remove from offline', () {
                          c.removeSongOffline(track);
                          messenger.showSnackBar(
                              const SnackBar(content: Text('Removed from offline')));
                        })
                      // Saving offline pulls the file down — no point offering it
                      // with no connection, so it's not shown then (it played a
                      // dead-end "connect once" message before).
                      else if (!c.offlineRestricted)
                        _menuRow(sheetCtx, Icons.download_for_offline_outlined, 'Save offline', () {
                          final mgr = c.downloadSongOffline(track);
                          showDownloadsList(context, mgr);
                        }),
                      // Downloading to the device needs the network too — hidden
                      // offline rather than failing when tapped.
                      if (!c.offlineRestricted)
                        _menuRow(sheetCtx, Icons.file_download_outlined, 'Download to device',
                            () => downloadFlow(context, [track])),
                      _menuRow(sheetCtx, Icons.ios_share_rounded, 'Share',
                          () => showSongShareSheet(context, track)),
                      // NEVER PLAY THIS AGAIN. Blocking the song that is
                      // playing has to move off it as well as remember it —
                      // the blocklist stops the queue PICKING it, and the
                      // track already loaded was picked before the block.
                      if (!BlocklistService.instance.isSongBlocked(track.videoId) &&
                          (track.videoId?.isNotEmpty ?? false))
                        _menuRow(sheetCtx, Icons.block_rounded, 'Never play this song',
                            () async {
                          await BlocklistService.instance.blockSong(track);
                          if (sameSong(c.current ?? track, track)) await c.next();
                          messenger.showSnackBar(SnackBar(
                            content: const Text('Blocked. It will not play again.'),
                            action: SnackBarAction(
                              label: 'Undo',
                              onPressed: () => BlocklistService.instance
                                  .unblockSong(track.videoId!),
                            ),
                          ));
                        }),
                      // One row per name in the credit, because "Arijit Singh,
                      // Pritam" is two artists and blocking one must not
                      // depend on the other. Capped so a song with a long
                      // credit does not become a wall of block rows.
                      for (final name in artistNames(track.artist).take(3))
                        if (!BlocklistService.instance.isArtistBlocked(name))
                          _menuRow(sheetCtx, Icons.person_off_rounded,
                              'Never play $name', () async {
                            await BlocklistService.instance.blockArtist(name);
                            if (sameSong(c.current ?? track, track)) await c.next();
                            messenger.showSnackBar(SnackBar(
                              content: Text('$name blocked.',
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              action: SnackBarAction(
                                label: 'Undo',
                                onPressed: () =>
                                    BlocklistService.instance.unblockArtist(name),
                              ),
                            ));
                          }),
                      // One remove row per own-list the song is in.
                      for (final l in inLists)
                        _menuRow(sheetCtx, Icons.remove_circle_outline_rounded, 'Remove from ${l.label}', () {
                          c.removeFromOwnList(l.id, track);
                          messenger.showSnackBar(SnackBar(content: Text('Removed from ${l.label}')));
                        }),
                      // Only on a history row (the caller passes the callback).
                      if (onRemoveFromHistory != null)
                        _menuRow(sheetCtx, Icons.history_toggle_off_rounded, 'Remove from history', () {
                          onRemoveFromHistory();
                          messenger.showSnackBar(const SnackBar(content: Text('Removed from history')));
                        }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
  }

}

Widget _menuRow(BuildContext ctx, IconData icon, String label, VoidCallback onTap, {Color? tint}) {
  return ListTile(
    dense: true,
    leading: Icon(icon, color: tint ?? Cream.c200, size: 22),
    title: Text(label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: tint ?? Cream.c50, fontSize: 14)),
    onTap: () {
      Navigator.of(ctx).maybePop();
      onTap();
    },
  );
}
