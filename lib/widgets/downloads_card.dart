import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../models/track.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../screens/main_shell.dart' show MiniBar;
import 'song_menu.dart';

/// The "Downloads" collection — every song available with no network, gathered
/// in one place. Surfaces at the top of Home (and it's the one live thing when
/// everything else greys out offline), so there is always something to play.
/// It's a live view of what's on the device, not an editable playlist; tapping
/// the card opens the full Downloads screen, the play button starts it.
class DownloadsCard extends StatelessWidget {
  const DownloadsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final tracks = c.offlineTracks;
    if (tracks.isEmpty) return const SizedBox.shrink();

    final playingHere = c.currentListId == PlayerController.downloadsId;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          // Open the full screen, like Liked Songs — not an expand-in-place.
          onTap: () => Navigator.of(context).push(DownloadsScreen.route()),
          child: Ink(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1C4D3E), Color(0xFF13251F)],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF2FA46A).withValues(alpha: 0.25)),
            ),
            child: Padding(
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
                    onPressed: () => playingHere ? c.toggle() : c.playOffline(),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Downloads collection as its own full screen, opened from the Downloads
/// card — mirrors Liked Songs: a header with Play/Shuffle, the song list, and
/// the now-playing mini bar kept visible at the bottom.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
        settings: const RouteSettings(name: 'downloads'),
        builder: (_) => const DownloadsScreen(),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final tracks = c.offlineTracks;
    final playingHere = c.currentListId == PlayerController.downloadsId;
    final curId = c.current?.videoId;

    return Scaffold(
      backgroundColor: AppInk.c800,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Cream.c50),
        title: const Text('Downloads',
            style: TextStyle(
                color: Cream.c50,
                fontSize: 18,
                fontFamily: 'Montserrat',
                fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        top: false,
        child: tracks.isEmpty
            ? const Center(
                child: Text('Nothing saved for offline yet.',
                    style: TextStyle(color: Cream.c400, fontSize: 13)))
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                children: [
                  _DownloadsHeader(
                    count: tracks.length,
                    active: playingHere,
                    shuffleOn: c.shuffle,
                    onPlay: () => playingHere ? c.toggle() : c.playOffline(),
                    onShuffle: () =>
                        c.shuffle ? c.toggleShuffle() : c.playOfflineShuffled(),
                  ),
                  for (var i = 0; i < tracks.length; i++)
                    _OfflineRow(
                      track: tracks[i],
                      // Song-level, like Liked: the current song is marked here
                      // whenever it's playing, not only when Downloads is the
                      // list playing. Null-guarded against unresolved ids.
                      active: curId != null && tracks[i].videoId == curId,
                      playing: c.playing,
                      onPlay: () => c.playOffline(startIndex: i),
                    ),
                ],
              ),
      ),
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

/// The green gradient header for the Downloads screen: cover glyph, count, and
/// the Play / Shuffle controls — the Downloads twin of Liked's header.
class _DownloadsHeader extends StatelessWidget {
  const _DownloadsHeader(
      {required this.count,
      required this.active,
      required this.shuffleOn,
      required this.onPlay,
      required this.onShuffle});
  final int count;
  final bool active;
  final bool shuffleOn;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1C4D3E), AppInk.c800],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: const Color(0xFF2FA46A).withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.download_done_rounded,
                    color: Color(0xFF2FA46A), size: 30),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Downloads',
                        style: TextStyle(
                            color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text('$count ${count == 1 ? 'song' : 'songs'} · offline',
                        style: const TextStyle(color: Cream.c400, fontSize: 12.5)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              IconButton(
                tooltip: shuffleOn ? 'Shuffle on' : 'Shuffle',
                onPressed: onShuffle,
                icon: Icon(Icons.shuffle_rounded,
                    color: shuffleOn ? const Color(0xFF2FA46A) : Cream.c200, size: 24),
              ),
              const Spacer(),
              GestureDetector(
                onTap: onPlay,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: Color(0xFF2FA46A), shape: BoxShape.circle),
                  child: StreamBuilder<bool>(
                    stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
                    builder: (context, snap) {
                      final showPause = active && (snap.data ?? false);
                      return Icon(
                          showPause ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30);
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OfflineRow extends StatelessWidget {
  const _OfflineRow(
      {required this.track,
      required this.active,
      required this.playing,
      required this.onPlay});
  final Track track;
  final bool active;
  final bool playing;
  final VoidCallback onPlay;

  static const _green = Color(0xFF2FA46A);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onPlay,
      child: Container(
        color: active ? _green.withValues(alpha: 0.12) : null,
        // Roomier than the old tight rows — a song title needs air to breathe.
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            // The song's own picture, with a play/pause badge when it's the one
            // playing — like every other song row in the app.
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 46,
                height: 46,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(
                      imageUrl: track.thumbnail,
                      fit: BoxFit.cover,
                      memCacheWidth: 138,
                      fadeInDuration: Duration.zero,
                      placeholder: (_, __) => Container(color: AppInk.c600),
                      errorWidget: (_, __, ___) => Container(
                          color: AppInk.c600,
                          child: const Icon(Icons.music_note_rounded,
                              color: Cream.c600, size: 18)),
                    ),
                    if (active)
                      Container(
                        color: Colors.black.withValues(alpha: 0.45),
                        child: Icon(
                            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: _green,
                            size: 22),
                      ),
                  ],
                ),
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
                      style: TextStyle(
                          color: active ? _green : Cream.c50, fontSize: 13.5)),
                  if ((track.artist ?? '').isNotEmpty)
                    Text(track.artist!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c600, fontSize: 11.5)),
                ],
              ),
            ),
            const Icon(Icons.download_done_rounded, color: _green, size: 16),
            // The full song menu — Share, add to queue/playlist, and the rest —
            // the same one every playable song offers.
            SongMenu(track: track, size: 20),
          ],
        ),
      ),
    );
  }
}
