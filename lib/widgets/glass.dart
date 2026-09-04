import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/perf.dart';
import '../services/scenes.dart';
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
    // Each panel is its own saveLayer and its own per-frame blur, so on a phone
    // that is already missing frames this is where the cost is. Lite mode keeps
    // the shape, the edge and the padding, and drops only the filter.
    return ValueListenableBuilder<bool>(
      valueListenable: Perf.lite,
      builder: (context, lite, _) {
        final panel = Container(
          padding: padding,
          decoration: BoxDecoration(
            color: lite
                ? (strong ? Glass.strongFillLite : Glass.fillLite)
                : (strong ? Glass.strongFill : Glass.fill),
            borderRadius: r,
            border: border ? Border.all(color: Glass.edge) : null,
          ),
          child: child,
        );
        if (lite) return ClipRRect(borderRadius: r, child: panel);
        return ClipRRect(
          borderRadius: r,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: blur ?? (strong ? Glass.strongBlur : Glass.blur),
              sigmaY: blur ?? (strong ? Glass.strongBlur : Glass.blur),
            ),
            child: panel,
          ),
        );
      },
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
              // THE DECODE IS THE BLUR. This was a 400px decode with a
              // full-screen BackdropFilter(sigma: 60) painted over it — a
              // gaussian blur of the whole screen, recomputed EVERY FRAME, on
              // all three screens that use this backdrop, to soften a picture
              // that never moves. It was the largest single cost in the app,
              // and the reason every screen except the library (the one with
              // no blur anywhere) dropped frames.
              //
              // Decoding to 32px and letting the GPU stretch it back is the
              // same picture: bilinear upscaling across ~34x IS a blur, and it
              // sits under an 82-94% ink gradient where the difference cannot
              // be seen. Costs nothing per frame, and the decode drops from
              // ~640KB to ~4KB.
              memCacheWidth: 32,
              filterQuality: FilterQuality.low, // bilinear — the smoothing
              fadeInDuration: Duration.zero,
              errorWidget: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        // Darken so text stays readable over any album cover.
        Positioned.fill(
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
        // THE ROOM: a mehfil, the same set of paintings the website carries
        // behind its page, fading between them so the two read as one product.
        //
        // ABOVE THE DARKENING GRADIENT deliberately, and above the artwork.
        // The layers below are a wash — a cover softened to nothing and then
        // dimmed — which is right for a colour bed and ruinous for a painting,
        // whose subject has to stay readable. This is painted sharp on top and
        // carries its own opacity.
        //
        // Bottom-anchored and cover-cropped: the players sit in the lower
        // two-thirds of each painting and the sides are the emptiest part, so a
        // phone crops the sides away and keeps the centre.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: MediaQuery.sizeOf(context).height * 0.42,
          child: IgnorePointer(child: _Room()),
        ),

        // A faint breath of lamplight, the room's warmth — centred low so it
        // glows behind the clock, never up in the status bar / notch.
        //
        // `Lamp.flame`, not the cream accent: this is standing in for the diyas
        // in the painting above, and a flame is gold. The accent family stays
        // cream everywhere it means something you can press.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 1.1,
                colors: [
                  // A whisper, not a wash: at 0.09 this gold glow sat right
                  // behind the clock and read as a warm band between the two
                  // dark pinned bars (logo row + search) — a visible seam. Kept
                  // faint so the whole top reads as one uniform ink, like the
                  // bars, with only a trace of the room's warmth.
                  Lamp.flame.withValues(alpha: 0.035),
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

/// The rotating painting behind everything.
///
/// AnimatedSwitcher rather than a stack of AnimatedOpacity: the switcher holds
/// only the outgoing and incoming rooms during a fade, so two paintings are
/// decoded at the worst moment instead of all three all the time. At ~3MB a
/// decode that is the difference between 6MB and 10MB of image cache sitting
/// behind the UI for its whole life.
class _Room extends StatefulWidget {
  @override
  State<_Room> createState() => _RoomState();
}

class _RoomState extends State<_Room> {
  @override
  void initState() {
    super.initState();
    // Idempotent, and shared app-wide — see SceneRotation for why one timer
    // rather than one per backdrop.
    Perf.lite.addListener(_applyRotation);
    _applyRotation();
  }

  @override
  void dispose() {
    Perf.lite.removeListener(_applyRotation);
    super.dispose();
  }

  /// Rotation costs a full-screen image decode and a four-second crossfade
  /// every 45 seconds. Worth it on a phone that can afford it; the first thing
  /// to go on one that cannot, which is what the website does too.
  void _applyRotation() {
    if (Perf.lite.value) {
      SceneRotation.suspend();
    } else {
      SceneRotation.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: SceneRotation.room,
      builder: (context, index, _) {
        final scene = appScenes[index % appScenes.length];
        return AnimatedSwitcher(
          duration: kSceneFade,
          switchInCurve: Curves.easeInOut,
          switchOutCurve: Curves.easeInOut,
          // The default lays the outgoing child out at its own size in a Stack
          // that shrink-wraps; these paintings differ in aspect (2.33, 2.25 and
          // 1.50), so the box jumped mid-fade. Fill the slot instead.
          layoutBuilder: (current, previous) => Stack(
            fit: StackFit.expand,
            children: [...previous, if (current != null) current],
          ),
          child: Builder(
            key: ValueKey(scene.id),
            builder: (context) {
              // The room's opacity is FOLDED INTO THE MASK rather than wrapped
              // around it. An Opacity here forced a second saveLayer over a
              // full-width slice of the screen on every frame of every fade, on
              // top of the one ShaderMask already needs. `dstIn` keeps the
              // destination's colour and takes the source's alpha, so dimming
              // the gradient's own black does exactly what the wrapper did —
              // for free.
              final a = (scene.opacity * kSceneDim).clamp(0.0, 1.0);
              final dim = Colors.black.withValues(alpha: a);
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [dim, dim, Colors.transparent],
                  stops: [0, scene.solid, 1],
                ).createShader(rect),
                child: Image.asset(
                  scene.asset,
                  fit: BoxFit.cover,
                  alignment: Alignment.bottomCenter,
                  // Sources are ~1900px wide. Decoding one whole costs ~6MB for
                  // something sitting under 45% opacity behind the whole UI; a
                  // little softness there is invisible and this halves it.
                  cacheWidth: 1400,
                  filterQuality: FilterQuality.medium,
                  // A missing asset must never take the screen with it.
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
