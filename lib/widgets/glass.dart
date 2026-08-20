import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// The website's `.glass` surface: a blurred, faintly-white frosted panel with
/// a hairline edge. The signature Mehfil look, reused everywhere.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding = EdgeInsets.zero,
    this.strong = false,
    this.blur,
    this.border = true,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// `.glass-strong` — the darker, more opaque panel used for sheets.
  final bool strong;
  final double? blur;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: blur ?? (strong ? Glass.strongBlur : Glass.blur),
          sigmaY: blur ?? (strong ? Glass.strongBlur : Glass.blur),
        ),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: strong ? Glass.strongFill : Glass.fill,
            borderRadius: r,
            border: border ? Border.all(color: Glass.edge) : null,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// A soft, dark, blurred wash of the current artwork behind the content — the
/// website's backdrop, which is what makes the player feel like a lit room
/// rather than a form. Falls back to a calm gold-tinted gradient when there is
/// no art.
class ArtworkBackdrop extends StatelessWidget {
  const ArtworkBackdrop({super.key, this.imageUrl, this.child});
  final String? imageUrl;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: AppInk.c900),
        if (imageUrl != null && imageUrl!.isNotEmpty)
          Positioned.fill(
            child: CachedNetworkImage(
              imageUrl: imageUrl!,
              fit: BoxFit.cover,
              // Blurred at sigma 60 below, so a small decode is invisible and
              // saves ~10× the memory of a full-res cover. Disk-cached too, so
              // the backdrop doesn't re-download on every open.
              memCacheWidth: 400,
              fadeInDuration: Duration.zero,
              errorWidget: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        // Blur + darken so text stays readable over any album cover.
        Positioned.fill(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    AppInk.c900.withValues(alpha: 0.82),
                    AppInk.c900.withValues(alpha: 0.94),
                    AppInk.c900,
                  ],
                ),
              ),
            ),
          ),
        ),
        // A faint gold breath, the room's warmth — centred low so it glows
        // behind the clock, never up in the status bar / notch.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 1.1,
                colors: [
                  Gold.c500.withValues(alpha: 0.10),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        if (child != null) child!,
      ],
    );
  }
}
