import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/audio_handler.dart';
import '../services/security_service.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import 'library_sheet.dart';
import 'lyrics_sheet.dart';
import 'settings_sheet.dart';

/// The whole app on one quiet screen — a paste box, what is playing with its
/// controls, and the queue.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final hasQueue = c.tracks.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _Header(controller: c, input: _input),
            Expanded(
              child: hasQueue ? _Queue(controller: c) : const _EmptyHint(),
            ),
            if (hasQueue) _NowPlaying(controller: c),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.input});
  final PlayerController controller;
  final TextEditingController input;

  @override
  Widget build(BuildContext context) {
    void submit() {
      FocusScope.of(context).unfocus();
      controller.open(input.text);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('महफ़िल',
                  style: TextStyle(fontSize: 30, color: Cream.c50, height: 1)),
              const Spacer(),
              IconButton(
                tooltip: 'Text size',
                onPressed: () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  isScrollControlled: true,
                  builder: (_) => const SettingsSheet(),
                ),
                icon: const Icon(Icons.text_fields, color: Gold.c400),
              ),
              IconButton(
                tooltip: 'Your library',
                onPressed: () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  isScrollControlled: true,
                  builder: (_) => ChangeNotifierProvider.value(
                      value: controller, child: const LibrarySheet()),
                ),
                icon: const Icon(Icons.library_music_outlined, color: Gold.c400),
              ),
            ],
          ),
          const _SecurityNotice(),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: input,
                  style: const TextStyle(color: Cream.c50),
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    hintText: 'Paste a link, or search',
                    hintStyle: const TextStyle(color: Cream.c600),
                    filled: true,
                    fillColor: AppInk.c700,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: controller.loading ? null : submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: Cream.c50,
                    foregroundColor: AppInk.c900,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: controller.loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppInk.c900))
                      : const Text('Play'),
                ),
              ),
            ],
          ),
          if (controller.error != null) ...[
            const SizedBox(height: 10),
            Text(controller.error!,
                style: const TextStyle(color: Color(0xFFE58B8B), fontSize: 13)),
          ],
        ],
      ),
    );
  }
}

/// A one-time, dismissible heads-up when the device is rooted or has Developer
/// Options on. It never blocks anything — a music player has nothing to lock
/// down; it just explains, once, why background playback can behave oddly on
/// such a device (some ROMs and dev toggles kill background services).
class _SecurityNotice extends StatefulWidget {
  const _SecurityNotice();
  @override
  State<_SecurityNotice> createState() => _SecurityNoticeState();
}

class _SecurityNoticeState extends State<_SecurityNotice> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = SecurityService.last;
    if (_dismissed || !status.anyFlag) return const SizedBox.shrink();

    final what = status.rooted && status.developerMode
        ? 'Developer options and a rooted device'
        : status.rooted
            ? 'A rooted device'
            : 'Developer options';

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Gold.c400.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Gold.c400.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: Gold.c400, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$what detected. Music still plays — but such settings can make some phones stop background audio.',
              style: TextStyle(color: Cream.c200, fontSize: 11.5, height: 1.35),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _dismissed = true),
            child: Icon(Icons.close, color: Cream.c600, size: 16),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          'Paste a link from YouTube, Spotify, Apple Music, JioSaavn, Gaana or Deezer — or just search for a song.\n\nIt plays start to finish, and keeps playing when you lock your phone.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Cream.c400, height: 1.6, fontSize: 15),
        ),
      ),
    );
  }
}

class _Queue extends StatelessWidget {
  const _Queue({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final tracks = controller.tracks;
    return ReorderableListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      buildDefaultDragHandles: false,
      onReorder: controller.moveTrack,
      itemCount: tracks.length,
      itemBuilder: (context, i) {
        final t = tracks[i];
        final playing = i == controller.currentIndex;
        return ListTile(
          key: ValueKey('$i-${t.videoId ?? t.title}'),
          onTap: t.missing ? null : () => controller.playAt(i),
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: t.thumbnail.isEmpty
                ? Container(width: 44, height: 44, color: AppInk.c600)
                : CachedNetworkImage(
                    imageUrl: t.thumbnail,
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) =>
                        Container(width: 44, height: 44, color: AppInk.c600),
                  ),
          ),
          title: Text(
            t.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: t.missing ? Cream.c600 : (playing ? Gold.c400 : Cream.c50),
              fontSize: 14,
            ),
          ),
          subtitle: t.artist == null
              ? null
              : Text(t.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 12)),
          trailing: ReorderableDragStartListener(
            index: i,
            child: Icon(Icons.drag_handle, color: Cream.c600, size: 20),
          ),
        );
      },
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(track?.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Cream.c50, fontSize: 14)),
                    if (track?.artist != null)
                      Text(track!.artist!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(color: Cream.c400, fontSize: 12)),
                  ],
                ),
              ),
              _IconAction(
                icon: controller.isSaved
                    ? Icons.favorite
                    : Icons.favorite_border,
                color: controller.isSaved ? Gold.c400 : Cream.c400,
                tooltip: controller.isSaved ? 'Saved' : 'Save',
                onTap: controller.saveCurrent,
              ),
              _IconAction(
                icon: Icons.article_outlined,
                tooltip: 'Lyrics',
                onTap: () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  isScrollControlled: true,
                  builder: (_) => ChangeNotifierProvider.value(
                      value: controller, child: const LyricsSheet()),
                ),
              ),
              _IconAction(
                icon: Icons.ios_share,
                tooltip: 'Share',
                onTap: controller.shareCurrent,
              ),
            ],
          ),
          const _SeekBar(),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _IconAction(
                icon: Icons.shuffle,
                color: controller.shuffle ? Gold.c400 : Cream.c400,
                tooltip: 'Shuffle',
                onTap: controller.toggleShuffle,
              ),
              _IconAction(
                icon: Icons.skip_previous,
                color: Cream.c50,
                size: 30,
                tooltip: 'Previous',
                onTap: controller.prev,
              ),
              _PlayButton(controller: controller),
              _IconAction(
                icon: Icons.skip_next,
                color: Cream.c50,
                size: 30,
                tooltip: 'Next',
                onTap: controller.next,
              ),
              _RepeatAction(controller: controller),
            ],
          ),
          _SpeedRow(controller: controller),
        ],
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar();

  @override
  Widget build(BuildContext context) {
    final c = context.read<PlayerController>();
    return StreamBuilder<Duration>(
      stream: audioHandler.player.positionStream,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = audioHandler.player.duration ?? Duration.zero;
        final max = dur.inMilliseconds.toDouble();
        return Row(
          children: [
            Text(_fmt(pos), style: TextStyle(color: Cream.c600, fontSize: 11)),
            Expanded(
              child: Slider(
                value: max <= 0
                    ? 0
                    : pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
                max: max <= 0 ? 1 : max,
                onChanged: max <= 0
                    ? null
                    : (v) => c.seek(Duration(milliseconds: v.toInt())),
              ),
            ),
            Text(_fmt(dur), style: TextStyle(color: Cream.c600, fontSize: 11)),
          ],
        );
      },
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
      builder: (context, snap) {
        final playing = snap.data ?? false;
        return GestureDetector(
          onTap: controller.toggle,
          child: Container(
            width: 56,
            height: 56,
            decoration:
                const BoxDecoration(color: Cream.c50, shape: BoxShape.circle),
            child: Icon(playing ? Icons.pause : Icons.play_arrow,
                color: AppInk.c900, size: 30),
          ),
        );
      },
    );
  }
}

class _RepeatAction extends StatelessWidget {
  const _RepeatAction({required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final mode = controller.repeat;
    final icon = mode == RepeatMode.one ? Icons.repeat_one : Icons.repeat;
    final active = mode != RepeatMode.off;
    return _IconAction(
      icon: icon,
      color: active ? Gold.c400 : Cream.c400,
      tooltip: 'Repeat',
      onTap: controller.cycleRepeat,
    );
  }
}

class _SpeedRow extends StatelessWidget {
  const _SpeedRow({required this.controller});
  final PlayerController controller;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.speed, color: Cream.c600, size: 14),
        const SizedBox(width: 6),
        for (final s in _speeds)
          GestureDetector(
            onTap: () => controller.setSpeed(s),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                s == 1.0 ? '1×' : '$s×',
                style: TextStyle(
                  color: (controller.speed - s).abs() < 0.01
                      ? Gold.c400
                      : Cream.c600,
                  fontSize: 12,
                  fontWeight: (controller.speed - s).abs() < 0.01
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.onTap,
    this.color = Cream.c400,
    this.size = 22,
    this.tooltip,
  });
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, color: color, size: size),
    );
  }
}
