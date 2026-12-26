import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'review_prompt.dart' show reviewGapMs;

/// WHEN TO ASK A GUEST TO SIGN IN, AGAIN.
///
/// The first ask already happens once, right after the taste wizard (see
/// main_shell.dart's first-run flow) — but until now it then asked again on
/// EVERY cold start for as long as someone stayed signed out, the one
/// first-run prompt in the app with no backoff at all (the review ask and
/// both ad surfaces all cap themselves). This gives it the same escalating
/// gap review_prompt.dart already uses — a pass is not a refusal, so it comes
/// back, just less and less often — instead of inventing a new cadence.
/// There is no "done" state to track here: the caller already only asks
/// while signed out, so signing in is itself the stop condition.
class LoginPromptState {
  const LoginPromptState({this.asks = 0, this.next = 0});

  /// How many times the nudge has been shown.
  final int asks;

  /// The earliest time to ask again (ms since epoch).
  final int next;

  Map<String, dynamic> toJson() => {'asks': asks, 'next': next};

  factory LoginPromptState.fromJson(Map<String, dynamic> j) => LoginPromptState(
        asks: (j['asks'] as num?)?.toInt() ?? 0,
        next: (j['next'] as num?)?.toInt() ?? 0,
      );
}

bool shouldAskToSignIn({required LoginPromptState state, required int now}) =>
    now >= state.next;

LoginPromptState afterAskingToSignIn(LoginPromptState state, int now) {
  final asks = state.asks + 1;
  return LoginPromptState(asks: asks, next: now + reviewGapMs(asks));
}

/// Reading and writing that state. Fails silent and closed: with no storage
/// there is no memory of having asked, so the worst case is asking again.
class LoginPrompt {
  static const _key = 'mehfil.loginPrompt.v2';

  Future<LoginPromptState> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const LoginPromptState();
      return LoginPromptState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const LoginPromptState();
    }
  }

  Future<void> _write(LoginPromptState s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(s.toJson()));
    } catch (_) {/* no memory of the ask; the worst case is asking once more */}
  }

  /// True when the nudge should show now — and, because it says yes, records
  /// that it was, so two callers can never produce two prompts.
  Future<bool> claim({DateTime? at}) async {
    final now = (at ?? DateTime.now()).millisecondsSinceEpoch;
    final state = await read();
    if (!shouldAskToSignIn(state: state, now: now)) return false;
    await _write(afterAskingToSignIn(state, now));
    return true;
  }
}
