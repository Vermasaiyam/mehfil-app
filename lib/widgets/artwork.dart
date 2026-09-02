import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/track.dart';
import '../theme.dart';

/// A track's cover: the artwork if we have one, else a calm gold-on-ink tile
/// with a music glyph. Rounded and shadowed like the website's artwork.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.track,
    this.size,
    this.radius = 26,
    this.shadow = true,
  });

  final Track? track;
  final double? size;
  final double radius;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final url = track?.thumbnail ?? '';
    final r = BorderRadius.circular(radius);
    // Decorative: the song title/artist sit next to the cover in every row, so a
    // screen reader shouldn't also announce an unlabeled image node.
    return ExcludeSemantics(
      child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: shadow ? kShadowArt : null,
      ),
      child: ClipRRect(
        borderRadius: r,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppInk.c600, AppInk.c800],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            borderRadius: r,
          ),
          child: url.isEmpty
              ? _placeholder()
              : CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => _placeholder(),
                  errorWidget: (_, __, ___) => _placeholder(),
                ),
        ),
      ),
    ),
    );
  }

  Widget _placeholder() => Center(
        child: Icon(Icons.music_note_rounded,
            color: Gold.c400.withValues(alpha: 0.55), size: (size ?? 80) * 0.28),
      );
}
