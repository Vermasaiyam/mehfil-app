import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../main.dart' show audioHandler;
import '../models/broadcast.dart';
import '../services/deep_link_service.dart' show openLink;
import '../theme.dart';

/// A MESSAGE FROM WHOEVER RUNS MEHFIL, opened in full.
///
/// Where a tapped notification lands when it carries no link of its own: the
/// picture or clip, the words, and a way out. Nothing here is interactive
/// beyond that — it is an announcement, not a feature.
class MessageScreen extends StatefulWidget {
  const MessageScreen({super.key, required this.message});

  final Broadcast message;

  static Route<void> route(Broadcast message) =>
      MaterialPageRoute(builder: (_) => MessageScreen(message: message));

  @override
  State<MessageScreen> createState() => _MessageScreenState();
}

class _MessageScreenState extends State<MessageScreen> {
  VideoPlayerController? _video;
  // Starts silent so a clip never talks over the song. Unmuting stops the
  // music, because two things playing at once is nobody's idea of a feature.
  bool _muted = true;

  @override
  void initState() {
    super.initState();
    _loadVideo();
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  void _loadVideo() {
    final m = widget.message;
    if (m.mediaKind != BroadcastMedia.video || m.screenMedia.isEmpty) return;
    final c = VideoPlayerController.networkUrl(Uri.parse(m.screenMedia));
    _video = c;
    c.initialize().then((_) {
      if (!mounted || _video != c) {
        c.dispose();
        return;
      }
      c
        ..setVolume(0)
        ..setLooping(true)
        ..play();
      setState(() {});
    }).catchError((_) {
      // A clip that will not load leaves the words, not a black rectangle.
      if (mounted && _video == c) setState(() => _video = null);
    });
  }

  Future<void> _toggleSound() async {
    final c = _video;
    if (c == null) return;
    final muted = !_muted;
    if (!muted) await audioHandler.pause();
    await c.setVolume(muted ? 0 : 1);
    if (mounted) setState(() => _muted = muted);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    return Scaffold(
      backgroundColor: AppInk.c900,
      appBar: AppBar(
        backgroundColor: AppInk.c900,
        title: const Text('From Mehfil'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (m.hasMedia) _media(),
            if (m.hasMedia) const SizedBox(height: 18),
            Text(
              m.title,
              style: const TextStyle(
                  color: Cream.c50, fontSize: 21, fontWeight: FontWeight.w700),
            ),
            if (m.body.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                m.body,
                style: const TextStyle(
                    color: Cream.c200, fontSize: 15, height: 1.45),
              ),
            ],
            if (m.link.isNotEmpty) ...[
              const SizedBox(height: 22),
              FilledButton(
                // Same routing as the notification that carried it, so the
                // link behaves identically whether it is tapped in the shade
                // or here.
                onPressed: () => openLink(m.link),
                child: const Text('Open'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _media() {
    final m = widget.message;
    final c = _video;
    final child = c != null && c.value.isInitialized
        ? AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c))
        : (m.mediaKind == BroadcastMedia.video
            ? const SizedBox.shrink()
            : CachedNetworkImage(
                imageUrl: m.screenMedia,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => const SizedBox.shrink(),
                placeholder: (_, __) =>
                    Container(height: 180, color: AppInk.c700),
              ));
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(
        children: [
          child,
          if (c != null && c.value.isInitialized)
            Positioned(
              right: 8,
              bottom: 8,
              child: IconButton.filledTonal(
                onPressed: _toggleSound,
                icon: Icon(_muted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded),
                tooltip: _muted ? 'Sound on' : 'Sound off',
              ),
            ),
        ],
      ),
    );
  }
}
