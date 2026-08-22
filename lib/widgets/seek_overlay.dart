import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// YouTube-style double-tap-to-seek. Wraps [child] (the artwork or the video)
/// with two invisible halves: a double-tap on the left rewinds, on the right
/// fast-forwards, each by [step], and a brief ripple confirms it. Single taps
/// pass through to [onTap] (used by Theater to toggle its chrome), so the layer
/// does not swallow ordinary taps.
///
/// The actual seek is the parent's job — it owns the clock (the audio engine in
/// the player, the VideoPlayerController in Theater) — so this only reports the
/// signed delta through [onSeek].
class DoubleTapSeek extends StatefulWidget {
  const DoubleTapSeek({
    super.key,
    required this.child,
    required this.onSeek,
    this.onTap,
    this.step = const Duration(seconds: 10),
  });

  final Widget child;

  /// Called with the signed amount to seek by (−[step] on the left, +[step] on
  /// the right). The parent clamps to the track bounds.
  final void Function(Duration delta) onSeek;

  /// A single tap anywhere (not a double tap). Optional.
  final VoidCallback? onTap;

  final Duration step;

  @override
  State<DoubleTapSeek> createState() => _DoubleTapSeekState();
}

class _DoubleTapSeekState extends State<DoubleTapSeek> {
  // −1 left, 1 right, 0 none — which side's ripple is showing.
  int _flash = 0;
  Timer? _flashTimer;

  void _hit(int dir) {
    widget.onSeek(widget.step * dir.toDouble());
    setState(() => _flash = dir);
    _flashTimer?.cancel();
    _flashTimer = Timer(const Duration(milliseconds: 550), () {
      if (mounted) setState(() => _flash = 0);
    });
  }

  @override
  void dispose() {
    _flashTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final secs = widget.step.inSeconds;
    return Stack(
      alignment: Alignment.center,
      children: [
        widget.child,
        Positioned.fill(
          child: Row(
            children: [
              Expanded(child: _half(dir: -1, secs: secs)),
              Expanded(child: _half(dir: 1, secs: secs)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _half({required int dir, required int secs}) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTap,
      onDoubleTap: () => _hit(dir),
      child: AnimatedOpacity(
        opacity: _flash == dir ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.horizontal(
              left: dir == 1 ? const Radius.circular(200) : Radius.zero,
              right: dir == -1 ? const Radius.circular(200) : Radius.zero,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(dir == -1 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
                  color: Cream.c50, size: 34),
              const SizedBox(height: 4),
              Text('${dir == -1 ? '−' : '+'}$secs s',
                  style: const TextStyle(color: Cream.c50, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}
