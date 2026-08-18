import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/songs_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// One song row — art, title, artist, a like heart — shared by History, Liked,
/// Search and the home widgets. Tapping the row plays the song.
class SongTile extends StatelessWidget {
  const SongTile({super.key, required this.song, this.trailingDate = false});

  final SongEntry song;

  /// Show the played-time on the right instead of the like heart's usual spot
  /// (History uses this; the heart still shows).
  final bool trailingDate;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final liked = c.isSongLiked(song.videoId);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => c.playSong(song),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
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
        child: Image.network(url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Container(
                color: AppInk.c600,
                child: const Icon(Icons.music_note_rounded,
                    color: Cream.c600, size: 18))),
      ),
    );
  }
}
