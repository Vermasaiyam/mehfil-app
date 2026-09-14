import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// The colour a song's artwork paints the lyrics with — Spotify's trick: the
/// cover's main hue, deepened until white text sits comfortably on it. Read
/// once per image with Flutter's own quantiser (no extra package) and kept for
/// the app's life; the fallback is the app's warm brown.
class ArtColor {
  static final Map<String, Color> _cache = {};
  static const Color fallback = Color(0xFF3A2F1E);

  static Future<Color> forUrl(String? url) async {
    if (url == null || url.isEmpty) return fallback;
    final hit = _cache[url];
    if (hit != null) return hit;
    try {
      // A THUMBNAIL, NOT THE COVER. ColorScheme.fromImageProvider decodes the
      // image and runs its quantiser on the MAIN isolate — on a full 500px
      // cover that is hundreds of milliseconds of frozen UI per song, which
      // Android reports as "Mehfil isn't responding". At 32×32 the same answer
      // costs nothing: an average hue does not need the pixels.
      final scheme = await ColorScheme.fromImageProvider(
        provider: ResizeImage(CachedNetworkImageProvider(url), width: 32, height: 32),
        brightness: Brightness.dark,
      );
      final hsl = HSLColor.fromColor(scheme.primary);
      final tone = hsl
          .withSaturation(hsl.saturation.clamp(0.28, 0.72))
          .withLightness(0.30)
          .toColor();
      return _cache[url] = tone;
    } catch (_) {
      return fallback;
    }
  }
}
