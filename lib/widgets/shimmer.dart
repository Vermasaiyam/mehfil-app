import 'package:flutter/material.dart';

import '../services/perf.dart';

/// A sweep of light across whatever is not there yet.
///
/// A spinner says "wait". A shimmer says "this is the shape of what is
/// arriving", which is the honest thing to show when the shape IS known and
/// only the content is missing — exactly the case here, since the queue knows
/// a song exists long before it knows its name or its cover.
///
/// Matches the website's `.shimmer` in app/globals.css: same base tint, same
/// travelling highlight, same 1.5s.
class Shimmer extends StatefulWidget {
  const Shimmer({
    super.key,
    this.width,
    this.height,
    this.radius = 8,
    this.child,
  });

  /// Laid over something already drawn — the cover of the song that is
  /// playing, which is still the right picture while the next one loads.
  const Shimmer.over({super.key, required Widget this.child, this.radius = 26})
      : width = null,
        height = null;

  final double? width;
  final double? height;
  final double radius;
  final Widget? child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void initState() {
    super.initState();
    // Motion is the whole mechanism, so with it turned off this stays a quiet
    // block rather than flashing in place. Lite mode counts as off: a sweep
    // running at 60fps over every placeholder is not what a phone that is
    // already missing frames should be spending them on.
    if (!Perf.lite.value &&
        !WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final over = widget.child != null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: Stack(
        children: [
          if (over)
            widget.child!
          else
            Container(
              width: widget.width,
              height: widget.height,
              color: Colors.white.withValues(alpha: 0.06),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, __) => FractionallySizedBox(
                  widthFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        // -1 → 1 across the box, the same travel as the web's
                        // translateX(-100%) → translateX(100%).
                        begin: Alignment(-1 - 2 * (1 - _c.value), 0),
                        end: Alignment(1 - 2 * (1 - _c.value), 0),
                        colors: [
                          Colors.transparent,
                          Colors.white.withValues(alpha: 0.09),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A bar the size of a line of text, sweeping — for a title or an artist that
/// has not arrived yet.
class ShimmerBar extends StatelessWidget {
  const ShimmerBar({super.key, required this.width, this.height = 13});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => Shimmer(width: width, height: height, radius: 6);
}
