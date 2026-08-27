import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// The "Downloads" collection — every song available with no network, gathered
/// in one place. Surfaces at the top of Home (and it's the one live thing when
/// everything else greys out offline), so there is always something to play.
/// It's a live view of what's on the device, not an editable playlist; tapping
/// plays it, the chevron reveals the songs.
class DownloadsCard extends StatefulWidget {
  const DownloadsCard({super.key});

  @override
  State<DownloadsCard> createState() => _DownloadsCardState();
}

class _DownloadsCardState extends State<DownloadsCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final tracks = c.offlineTracks;
    if (tracks.isEmpty) return const SizedBox.shrink();

    final playingHere = c.currentListId == PlayerController.downloadsId;
    final curId = c.current?.videoId;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1C4D3E), Color(0xFF13251F)],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF2FA46A).withValues(alpha: 0.25)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              // A little breathing room top and bottom so the header isn't
              // cramped against the card edges.
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
              children: [
                const SizedBox(width: 12),
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2FA46A).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.download_done_rounded,
                      color: Color(0xFF2FA46A), size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Downloads',
                          style: TextStyle(
                              color: Cream.c50,
                              fontSize: 15,
                              fontWeight: FontWeight.w700)),
                      Text('${tracks.length} songs · available offline',
                          style: const TextStyle(color: Cream.c200, fontSize: 11.5)),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                      playingHere && c.playing
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_fill_rounded,
                      color: Cream.c50,
                      size: 34),
                  onPressed: () =>
                      playingHere ? c.toggle() : c.playOffline(),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: Cream.c400),
                  onPressed: () => setState(() => _open = !_open),
                ),
                const SizedBox(width: 4),
              ],
            ),
            ),
            if (_open)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < tracks.length; i++)
                      _OfflineRow(
                        track: tracks[i],
                        index: i,
                        active: playingHere && tracks[i].videoId == curId,
                        onPlay: () => c.playOffline(startIndex: i),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _OfflineRow extends StatelessWidget {
  const _OfflineRow(
      {required this.track,
      required this.index,
      required this.active,
      required this.onPlay});
  final Track track;
  final int index;
  final bool active;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPlay,
      child: Container(
        color: active ? const Color(0xFF2FA46A).withValues(alpha: 0.12) : null,
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: active
                  ? const Icon(Icons.equalizer_rounded, color: Color(0xFF2FA46A), size: 15)
                  : Text('${index + 1}',
                      style: const TextStyle(color: Cream.c600, fontSize: 12)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? const Color(0xFF2FA46A) : Cream.c50,
                      fontSize: 13.5)),
            ),
            const Icon(Icons.download_done_rounded,
                color: Color(0xFF2FA46A), size: 15),
          ],
        ),
      ),
    );
  }
}
