import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../state/player_controller.dart';
import '../theme.dart';

/// The whole app, on one quiet screen — the paste box, what is playing, and the
/// queue — matching the website's single-screen feel.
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
    final controller = context.watch<PlayerController>();
    final hasQueue = controller.tracks.isNotEmpty;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('महफ़िल',
                      style: TextStyle(
                          fontSize: 34, color: Cream.c50, height: 1)),
                  const SizedBox(height: 2),
                  Text('MEHFIL',
                      style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 6,
                          color: Cream.c400)),
                  const SizedBox(height: 16),
                  _PasteBox(controller: controller, input: _input),
                  if (controller.error != null) ...[
                    const SizedBox(height: 10),
                    Text(controller.error!,
                        style: const TextStyle(color: Color(0xFFE58B8B))),
                  ],
                ],
              ),
            ),
            Expanded(
              child: hasQueue
                  ? _Queue(controller: controller)
                  : const _EmptyHint(),
            ),
            if (hasQueue) const _NowPlayingBar(),
          ],
        ),
      ),
    );
  }
}

class _PasteBox extends StatelessWidget {
  const _PasteBox({required this.controller, required this.input});
  final PlayerController controller;
  final TextEditingController input;

  @override
  Widget build(BuildContext context) {
    void submit() {
      FocusScope.of(context).unfocus();
      controller.open(input.text);
    }

    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: input,
            style: const TextStyle(color: Cream.c50),
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              hintText: 'Paste a link, or search for a song',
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
          'Paste a YouTube link or a playlist, or just search for a song.\n\nIt plays start to finish — and keeps playing when you lock your phone.',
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
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: tracks.length,
      itemBuilder: (context, i) {
        final t = tracks[i];
        final playing = i == controller.currentIndex;
        return ListTile(
          onTap: t.missing ? null : () => controller.playAt(i),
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
              color: t.missing
                  ? Cream.c600
                  : (playing ? Gold.c400 : Cream.c50),
              fontSize: 14,
            ),
          ),
          subtitle: t.artist == null
              ? null
              : Text(t.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c400, fontSize: 12)),
          trailing: t.missing
              ? Text('unavailable',
                  style: TextStyle(color: Cream.c600, fontSize: 11))
              : (playing ? const Icon(Icons.equalizer, color: Gold.c400, size: 18) : null),
        );
      },
    );
  }
}

/// Now-playing controls, fed by the audio service's own streams so they stay in
/// sync with the lock screen and any Bluetooth control.
class _NowPlayingBar extends StatelessWidget {
  const _NowPlayingBar();

  @override
  Widget build(BuildContext context) {
    final controller = context.read<PlayerController>();
    final track = controller.current;

    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StreamBuilder<MediaState>(
            stream: _mediaStateStream,
            builder: (context, snapshot) {
              final state = snapshot.data;
              final pos = state?.position ?? Duration.zero;
              final dur = state?.mediaItem?.duration ?? Duration.zero;
              final max = dur.inMilliseconds.toDouble();
              return Slider(
                value: max <= 0
                    ? 0
                    : pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
                max: max <= 0 ? 1 : max,
                onChanged: max <= 0
                    ? null
                    : (v) =>
                        controller.seek(Duration(milliseconds: v.toInt())),
              );
            },
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  track?.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Cream.c50, fontSize: 14),
                ),
              ),
              IconButton(
                onPressed: controller.prev,
                icon: const Icon(Icons.skip_previous, color: Cream.c50),
              ),
              StreamBuilder<bool>(
                stream: audioHandler.playbackState
                    .map((s) => s.playing)
                    .distinct(),
                builder: (context, snapshot) {
                  final playing = snapshot.data ?? false;
                  return IconButton.filled(
                    onPressed: controller.toggle,
                    style: IconButton.styleFrom(
                        backgroundColor: Cream.c50,
                        foregroundColor: AppInk.c900),
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                  );
                },
              ),
              IconButton(
                onPressed: controller.next,
                icon: const Icon(Icons.skip_next, color: Cream.c50),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Position + current item together, so the seek bar never lags the track.
class MediaState {
  MediaState(this.mediaItem, this.position);
  final MediaItem? mediaItem;
  final Duration position;
}

Stream<MediaState> get _mediaStateStream {
  return Stream.periodic(const Duration(milliseconds: 500)).map(
    (_) => MediaState(
      audioHandler.mediaItem.value,
      audioHandler.player.position,
    ),
  );
}
