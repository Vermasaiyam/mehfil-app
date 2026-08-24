import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'debug_log.dart';

/// The platform's own voice-search hand-off, on both stores.
///
/// The MediaSession (Android) covers an assistant talking to a RUNNING app.
/// This is the other direction — the OS waking the app up with a phrase:
///
/// * Android: `android.media.action.MEDIA_PLAY_FROM_SEARCH` and Google's
///   `SEARCH_ACTION`, the standard media voice intents that Bixby, Assistant,
///   Bixby Routines, launchers and car head units all fire.
/// * iOS: SiriKit's `INPlayMediaIntent`, handled inside the app (no extension),
///   which is how "Hey Siri, play … on Mehfil" arrives.
///
/// Both sides speak the same tiny channel, so the Dart half is one class.
/// A phrase that arrived before Flutter was ready is held natively and pulled
/// once on startup ([_pending]); anything later is pushed as it happens.
class VoiceIntentService {
  static const MethodChannel _channel = MethodChannel('ai.mehfil/voice');

  /// Fail-silent by design: a voice hand-off that doesn't arrive must never
  /// stop the app from launching normally.
  Future<void> init(Future<void> Function(String query) onQuery) async {
    if (kIsWeb) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'play') return null;
      final q = (call.arguments as String?)?.trim() ?? '';
      mlog('voice', 'platform intent → "$q"');
      if (q.isNotEmpty) await onQuery(q);
      return null;
    });
    try {
      final pending = (await _channel.invokeMethod<String>('pending'))?.trim();
      if (pending != null && pending.isNotEmpty) {
        mlog('voice', 'pending launch intent → "$pending"');
        await onQuery(pending);
      }
    } catch (_) {
      // No native side (or an older build) — nothing to collect.
    }
  }
}
