import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_performance/firebase_performance.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      // logEvent is `async`, so a bad name does NOT throw here: it completes
      // the future with an error nothing is awaiting, and an unawaited error
      // is a FATAL crash through PlatformDispatcher.onError. That is exactly
      // how a mistyped analytics name took the whole app down mid-tap
      // (`ad_click`, a name Firebase reserves). Catch it on the future too.
      _analytics?.logEvent(name: name, parameters: params).catchError((_) {});
    } catch (_) {/* analytics must never break playback */}
  }

  /// Mark this app launch (`app_opened`), and — the very first launch ever —
  /// a one-time `app_first_run` (a marker we control, alongside Firebase's
  /// automatic `first_open`, for clean install→use funnels). Fire-and-forget.
  static const _firstRunKey = 'mehfil.analytics.firstRun.v1';
  static Future<void> markOpen() async {
    if (!_enabled) return;
    track('app_opened');
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_firstRunKey) ?? false) return;
      await prefs.setBool(_firstRunKey, true);
      track('app_first_run');
    } catch (_) {/* the first-run marker is a bonus, never a blocker */}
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
