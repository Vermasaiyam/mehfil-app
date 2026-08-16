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

class Gold {
  static const c300 = Color(0xFFE7C982);
  static const c400 = Color(0xFFD4AF61);
}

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
    fontFamily: 'Georgia',
    sliderTheme: const SliderThemeData(
      trackHeight: 3,
      activeTrackColor: Gold.c400,
      inactiveTrackColor: Colors.white24,
      thumbColor: Cream.c50,
      overlayShape: RoundSliderOverlayShape(overlayRadius: 14),
    ),
  );
}
