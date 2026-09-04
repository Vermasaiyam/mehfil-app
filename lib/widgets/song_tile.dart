import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/songs_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'offline_block.dart';
import 'song_menu.dart';

/// One song row — art, title, artist, a like heart — shared by History, Liked,
/// Search and the home widgets. Tapping the row plays the song; in a selection
/// (multi-download) it toggles the tick instead.
class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    this.selecting = false,
    this.selected = false,
    this.onSelectToggle,
    this.onLongPress,
    this.onRemoveFromHistory,
  });

  final SongEntry song;

  /// When set (a history row), the song menu offers "Remove from history".
  final VoidCallback? onRemoveFromHistory;

  /// A multi-select is in progress: tap toggles selection, and a tick shows.
  final bool selecting;
  final bool selected;
  final VoidCallback? onSelectToggle;

  /// Long-press to begin a multi-select.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final liked = c.isSongLiked(song.videoId);
    // The song playing right now: highlighted, with a Pause over its art, and a
    // tap toggles play/pause instead of restarting it.
    final active = !selecting && c.current?.videoId == song.videoId;
    // Offline / too poor to stream: a song that isn't cached (neither played
    // before nor downloaded) greys out and can't be tapped. Not while selecting.
    final blocked =
        !selecting && c.offlineRestricted && !c.isSongCached(song.videoId);
    return OfflineBlock(
      blocked: blocked,
      message: 'Not saved offline yet.',
      child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: selecting
          ? onSelectToggle
          : active
              ? c.toggle
              : () => c.playSong(song),
      onLongPress: onLongPress,
      child: Container(
        color: (selected || active) ? Colors.white.withValues(alpha: 0.06) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            if (selecting) ...[
              Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: selected ? Gold.c400 : Cream.c600,
                  size: 22),
              const SizedBox(width: 12),
            ],
            // isNotEmpty, not `??`: a blank artUrl ("") isn't null, so it would
            // stick and show no cover — fall through to the videoId thumbnail.
            _Art(
                url: (song.artUrl != null && song.artUrl!.isNotEmpty)
                    ? song.artUrl!
                    : _thumb(song.videoId),
                active: active,
                playing: c.playing),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: active ? Gold.c400 : Cream.c50, fontSize: 13.5)),
                  if ((song.artist ?? '').isNotEmpty)
                    Text(song.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c600, fontSize: 11.5)),
                ],
              ),
            ),
            if (!selecting) ...[
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: liked ? 'Unlike' : 'Like',
                icon: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: liked ? Gold.c400 : Cream.c400, size: 20),
                onPressed: () => c.toggleLike(song.toTrack()),
              ),
              // The full song menu — queue, playlists, offline, download, remove —
              // the same one every other song surface shows.
              SongMenu(track: song.toTrack(), onRemoveFromHistory: onRemoveFromHistory),
            ],
          ],
        ),
      ),
    ),
    );
  }

  static String _thumb(String id) => 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
}

class _Art extends StatelessWidget {
  const _Art({required this.url, this.active = false, this.playing = false});
  final String url;
  final bool active;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                memCacheWidth: 132, // decode ~slot size; disk-cached, no re-download
                fadeInDuration: Duration.zero, // appear instantly, as before
                placeholder: (_, __) => Container(color: AppInk.c600),
                errorWidget: (_, __, ___) => Container(
                    color: AppInk.c600,
                    child: const Icon(Icons.music_note_rounded,
                        color: Cream.c600, size: 18))),
            if (active)
              Container(
                color: Colors.black.withValues(alpha: 0.45),
                child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Gold.c400, size: 22),
              ),
          ],
        ),
      ),
    );
  }
}
