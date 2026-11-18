import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../screens/queue_sheet.dart';
import '../state/player_controller.dart';
import '../nav.dart';
import '../theme.dart';
import 'blocked_block.dart';

/// The playing playlist, already open, at the top of home.
///
/// Home could show WHICH list was running — a gold border on its tile — but not
/// what was in it without leaving home to find out. This is that list open: the
/// song playing, what is next, and a tap to jump anywhere in it. Mirrors the
/// website's components/NowPlayingShelf.
class NowPlayingShelf extends StatelessWidget {
  const NowPlayingShelf({super.key});

  /// Enough to see where you are and what is coming, without burying the
  /// carousels underneath.
  static const _shown = 6;

  /// Where the visible window starts: at the song playing, pulled back only far
  /// enough to keep [shown] rows on screen at the end of the list. Kept pure so
  /// the clamp — which is exactly where an off-by-one would hide — is testable.
  static int windowStart(int index, int length, [int shown = _shown]) {
    if (length <= shown) return 0;
    return index.clamp(0, length - shown);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final tracks = c.tracks;
    if (tracks.isEmpty) return const SizedBox.shrink();

    // Starts at the song playing, not at track one. Forty minutes into a list,
    // the top of the playlist is the least useful thing to be shown.
    final from = windowStart(c.currentIndex, tracks.length, _shown);
    final window = tracks.skip(from).take(_shown).toList();
    final rest = tracks.length - (from + window.length);

    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.graphic_eq_rounded, color: Gold.c400, size: 14),
              const SizedBox(width: 6),
              Text('NOW PLAYING',
                  style: TextStyle(
                      color: Cream.c400.withValues(alpha: 0.9),
                      fontSize: 11.5,
                      letterSpacing: 1.6)),
            ],
          ),
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 2, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${c.listTitle.isEmpty ? 'This queue' : c.listTitle} · ${tracks.length} '
                            '${tracks.length == 1 ? 'track' : 'tracks'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Cream.c200, fontSize: 13),
                          ),
                        ),
                        GestureDetector(
                          onTap: c.toggle,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration:
                                const BoxDecoration(color: Cream.c50, shape: BoxShape.circle),
                            child: Icon(
                                c.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                color: AppInk.c900,
                                size: 20),
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (var i = 0; i < window.length; i++)
                    _Row(track: window[i], at: from + i, active: from + i == c.currentIndex),
                  if (rest > 0)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => openOnce('queue', () => showModalBottomSheet(
                            context: context,
                            backgroundColor: Colors.transparent,
                            isScrollControlled: true,
                            builder: (_) => ChangeNotifierProvider.value(
                                value: c, child: const QueueSheet()),
                          )),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            const Icon(Icons.queue_music_rounded, color: Gold.c400, size: 15),
                            const SizedBox(width: 8),
                            Text('$rest more · see the whole queue',
                                style: const TextStyle(color: Cream.c400, fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.track, required this.at, required this.active});

  final Track track;
  final int at;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    final playing = context.select<PlayerController, bool>((p) => p.playing);
    return BlockedBlock(
      track: track,
      onAllowed: () => c.playAt(at),
      child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => c.playAt(at),
      child: Opacity(
        opacity: track.missing ? 0.45 : 1,
        child: Container(
          decoration: BoxDecoration(
            color: active ? Colors.white.withValues(alpha: 0.08) : null,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              SizedBox(
                width: 22,
                child: active && playing
                    ? const Icon(Icons.graphic_eq_rounded, color: Gold.c400, size: 15)
                    : Text('${at + 1}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: active ? Gold.c400 : Cream.c600, fontSize: 11)),
              ),
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 52,
                  height: 36,
                  child: track.thumbnail.isEmpty
                      ? Container(color: Colors.white.withValues(alpha: 0.05))
                      : CachedNetworkImage(
                          imageUrl: track.thumbnail,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) =>
                              Container(color: Colors.white.withValues(alpha: 0.05)),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: active ? Gold.c400 : Cream.c200, fontSize: 13)),
                    if (track.artist != null && track.artist!.isNotEmpty)
                      Text(track.artist!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Cream.c600, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}
