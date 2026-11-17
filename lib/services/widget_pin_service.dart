import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The home-screen widgets this app ships.
enum MehfilWidget {
  /// What is playing, with like / previous / play / next.
  nowPlaying,

  /// Your playlists, as a list you can start from the home screen.
  playlists,
}

/// ADDING A WIDGET WITHOUT LEAVING THE APP.
///
/// Both widgets have always existed; almost nobody found them, because finding
/// them means knowing to touch and hold the home screen and scroll a drawer.
/// `requestPinAppWidget` asks the LAUNCHER to put up its own "Add widget?"
/// prompt instead, which is one tap from the Widgets screen.
///
/// TWO THINGS IT CANNOT DO, and the screen is written around both:
///  * It is Android 8+ and a launcher may not support it at all. [supported]
///    is asked FIRST, and the screen shows directions to the widget drawer
///    instead of a button that would do nothing.
///  * It never reports whether the person accepted. The platform takes an
///    optional callback and does not say yes or no, so [pin] answers "the
///    prompt was raised", never "a widget was added" — and nothing in the UI
///    may claim otherwise.
class WidgetPinService {
  const WidgetPinService._();

  static const MethodChannel _channel = MethodChannel('ai.mehfil/widgets');

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Can this launcher be asked at all? False everywhere but Android.
  static Future<bool> supported() async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('supported') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Raise the launcher's prompt. True means it was RAISED, not accepted.
  static Future<bool> pin(MehfilWidget widget) async {
    if (!_android) return false;
    try {
      return await _channel.invokeMethod<bool>('pin', {
            'which': switch (widget) {
              MehfilWidget.nowPlaying => 'now',
              MehfilWidget.playlists => 'playlists',
            },
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
