import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/songs_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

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
  });

  final SongEntry song;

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
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: selecting ? onSelectToggle : () => c.playSong(song),
      onLongPress: onLongPress,
      child: Container(
        color: selected ? Colors.white.withValues(alpha: 0.05) : Colors.transparent,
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
            _Art(url: song.artUrl ?? _thumb(song.videoId)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Cream.c50, fontSize: 13.5)),
                  if ((song.artist ?? '').isNotEmpty)
                    Text(song.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c600, fontSize: 11.5)),
                ],
              ),
            ),
            if (!selecting)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: liked ? 'Unlike' : 'Like',
                icon: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: liked ? Gold.c400 : Cream.c400, size: 20),
                onPressed: () => c.toggleLike(song.toTrack()),
              ),
          ],
        ),
      ),
    );
  }

  static String _thumb(String id) => 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
}

class _Art extends StatelessWidget {
  const _Art({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 44,
        height: 44,
        child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.cover,
            memCacheWidth: 132, // decode ~slot size; disk-cached, no re-download
            fadeInDuration: Duration.zero, // appear instantly, as before
            placeholder: (_, __) => Container(color: AppInk.c600),
            errorWidget: (_, __, ___) => Container(
                color: AppInk.c600,
                child: const Icon(Icons.music_note_rounded,
                    color: Cream.c600, size: 18))),
      ),
    );
  }
}
