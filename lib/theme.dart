import 'package:flutter/material.dart';

/// Mehfil's palette, carried over from the website (ink / cream / gold) so the
/// app and the site read as one product.
class AppInk {
  static const c900 = Color(0xFF07070A);
  static const c800 = Color(0xFF0B0C10);
  static const c700 = Color(0xFF12141A);
  static const c600 = Color(0xFF1A1D25);
}

class Cream {
  static const c50 = Color(0xFFF7F3EA);
  static const c200 = Color(0xFFE4DCCB);
  static const c400 = Color(0xFFA9A296);
  static const c600 = Color(0xFF6B665D);
}

/// The single accent, kept under the name `Gold` so every existing reference
/// picks it up: a warm off-white family (no gold), so the whole app reads in one
/// colour on ink — accents are just brighter creams than body text.
class Gold {
  static const c300 = Color(0xFFF1ECE0); // brightest accent
  static const c400 = Color(0xFFE4DCCB); // the accent (was gold) — warm cream
  static const c500 = Color(0xFFCFC6B2); // dimmer accent
}

/// The lamplight in the backdrop painting.
///
/// AMBIENT ONLY — never a control, never text. The accent family above is
/// deliberately cream and stays that way; the painting contains both, and its
/// creams are the fabrics while its gold is the flame. This is the one place a
/// true gold belongs, because here it is standing in for a lit diya.
class Lamp {
  static const flame = Color(0xFFD4AF61);
}

/// The website's frosted-glass surface, in Flutter terms. A translucent white
/// tint over a blurred background with a hairline edge — the single most
/// recognisable piece of Mehfil's look.
class Glass {
  /// `.glass` — rgba(255,255,255,0.045) with a white/7% edge, 24px blur.
  static const fill = Color(0x0BFFFFFF); // ~4.5% white
  static const edge = Color(0x12FFFFFF); // ~7% white
  static const blur = 24.0;

  /// `.glass-strong` — an opaque-ish ink panel for sheets, 32px blur.
  static const strongFill = Color(0xB80B0C10); // rgba(11,12,16,0.72)
  static const strongBlur = 32.0;

  /// THE SAME PANELS WITH THE BLUR OFF — see services/perf.dart.
  ///
  /// A blurred panel separates itself from its background by smearing it. With
  /// the blur gone only the fill is left to do that, and 4.5% white over a
  /// photograph is not a panel, it is a smudge with text on it. These lean on
  /// ink instead of white — they darken what is behind rather than lightening
  /// it — which keeps type legible over any album cover and still reads as the
  /// same surface rather than a different design.
  static const fillLite = Color(0x8C0B0C10); // ink 55%
  static const strongFillLite = Color(0xE60B0C10); // ink 90%
}

/// The website's shadows (`shadow-lift` / `shadow-art` / `shadow-halo`).
const kShadowLift = [
  BoxShadow(color: Color(0xD9000000), blurRadius: 80, spreadRadius: -24, offset: Offset(0, 24)),
];
const kShadowArt = [
  BoxShadow(color: Color(0xF2000000), blurRadius: 90, spreadRadius: -30, offset: Offset(0, 32)),
];

ThemeData mehfilTheme() {
  const scheme = ColorScheme.dark(
    surface: AppInk.c900,
    primary: Gold.c400,
    secondary: Gold.c300,
    onSurface: Cream.c50,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppInk.c900,
    fontFamily: 'Montserrat',
    sliderTheme: const SliderThemeData(
      trackHeight: 3,
      activeTrackColor: Gold.c400,
      inactiveTrackColor: Colors.white24,
      thumbColor: Cream.c50,
      overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
    ),
    // Every "…" / overflow menu, on one dark rounded surface. `surfaceTintColor`
    // transparent kills the Material-3 elevation tint that was washing menus
    // purple over a coloured card.
    popupMenuTheme: PopupMenuThemeData(
      color: AppInk.c700,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      textStyle: const TextStyle(color: Cream.c50, fontSize: 13.5),
    ),
    // Floating, so toasts sit ABOVE the system nav bar and the mini player
    // instead of behind them / under the gesture area — Flutter lifts a
    // floating SnackBar clear of the bottom inset and any bottom bar.
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppInk.c700,
      contentTextStyle: const TextStyle(color: Cream.c50, fontSize: 13.5),
      actionTextColor: Gold.c400,
      insetPadding: const EdgeInsets.fromLTRB(12, 5, 12, 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
    ),
  );
}

/// Lifts a bottom-sheet's content above the on-screen keyboard, so a text field
/// inside the sheet is never hidden behind it. Wrap a sheet's root with this
/// (the sheet must be opened with `isScrollControlled: true`).
class KeyboardInsets extends StatelessWidget {
  const KeyboardInsets({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: child,
      );
}
