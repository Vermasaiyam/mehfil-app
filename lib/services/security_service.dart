import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A light integrity check — is the device rooted, and are Developer Options on.
///
/// Same intent as ecommerce_app's SecurityCheckService, but done with a tiny
/// native channel instead of a heavy (and, in its current release, build-
/// breaking) plugin. Mehfil only WARNS: a music player must never lock anyone
/// out, so the result just drives a dismissible notice.
class SecurityStatus {
  const SecurityStatus({this.rooted = false, this.developerMode = false});
  final bool rooted;
  final bool developerMode;
  bool get anyFlag => rooted || developerMode;
}

class SecurityService {
  static const _channel = MethodChannel('ai.mehfil/security');
  static SecurityStatus _last = const SecurityStatus();
  static SecurityStatus get last => _last;

  static Future<SecurityStatus> check() async {
    // Android-only; nothing to check on web or iOS.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return _last = const SecurityStatus();
    }
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('check');
      return _last = SecurityStatus(
        rooted: res?['rooted'] == true,
        developerMode: res?['developerMode'] == true,
      );
    } catch (_) {
      return _last = const SecurityStatus();
    }
  }

  /// Turn screenshot/recording protection (Android FLAG_SECURE) on or off. Used
  /// only while a password is on screen — the sign-in sheet. Android-only.
  static Future<void> setSecure(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod(on ? 'secureOn' : 'secureOff');
    } catch (_) {/* best-effort; never block the UI */}
  }
}
