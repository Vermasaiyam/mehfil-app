import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_performance/firebase_performance.dart';
import 'package:flutter/foundation.dart';

/// Firebase, and whether it is even here.
///
/// The whole accounts layer is optional, exactly like the website: with no
/// `google-services.json` (Android) or `GoogleService-Info.plist` (iOS),
/// [Firebase.initializeApp] throws, we catch it, and [enabled] stays false —
/// the app then runs as a guest-only, local-only player. Nothing else in the
/// app touches Firebase without checking [enabled] first.
class FirebaseService {
  static bool _enabled = false;
  static bool get enabled => _enabled;

  static FirebaseAnalytics? _analytics;

  static Future<void> init() async {
    try {
      await Firebase.initializeApp();
      _enabled = true;
      // Analytics + Performance mirror the website. Both are fire-and-forget and
      // must never sit between pressing play and hearing sound.
      _analytics = FirebaseAnalytics.instance;
      try {
        FirebasePerformance.instance.setPerformanceCollectionEnabled(true);
      } catch (_) {/* performance is a nicety, never a blocker */}
    } catch (_) {
      _enabled = false; // no Firebase config → guest, local-only.
      if (kDebugMode) debugPrint('Mehfil: Firebase off (no config) — guest mode');
    }
  }

  /// A listening event (`play`, `login`, `sign_up`, …). Never throws.
  static void track(String name, [Map<String, Object>? params]) {
    if (!_enabled) return;
    try {
      _analytics?.logEvent(name: name, parameters: params);
    } catch (_) {/* analytics must never break playback */}
  }

  /// Tag every event this device sends with whether it has an account, so
  /// Analytics can tell guest listeners from signed-in ones. Set on each
  /// auth-state change.
  static void setSignedIn(bool signedIn) {
    if (!_enabled) return;
    try {
      _analytics?.setUserProperty(name: 'signed_in', value: signedIn ? 'yes' : 'no');
    } catch (_) {/* analytics must never break playback */}
  }
}
