import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// WHEN TO ASK SOMEBODY WHAT THEY THINK.
///
/// Never on the way in. A review written before anything has been listened to
/// is a review of a splash screen, and being asked for one is the first thing
/// the app does — which is the fastest way to a one-star. So the ask waits
/// until Mehfil has actually played something for them, and then comes at a
/// quiet moment (a later launch, once the first-run flow is out of the way),
/// not over the song.
///
/// It is asked at most [maxAsks] times, a week apart, and never again once they
/// have sent something. "Not now" is a real answer and is remembered.
///
/// Mirrors the website's lib/reviewPrompt.ts, rule for rule.
class ReviewPromptState {
  const ReviewPromptState({this.asks = 0, this.next = 0, this.done = false});

  /// How many times they have been asked.
  final int asks;

  /// The earliest time to ask again (ms since epoch) — set on every ask, so a
  /// prompt that was ignored does not come back this week.
  final int next;

  /// They sent feedback, so there is nothing left to ask for.
  final bool done;

  Map<String, dynamic> toJson() => {'asks': asks, 'next': next, 'done': done};

  factory ReviewPromptState.fromJson(Map<String, dynamic> j) => ReviewPromptState(
        asks: (j['asks'] as num?)?.toInt() ?? 0,
        next: (j['next'] as num?)?.toInt() ?? 0,
        done: j['done'] == true,
      );
}

/// Beyond this we stop asking. Somebody who has passed three times has answered.
const int reviewMaxAsks = 3;

/// A week between asks.
const int reviewSnoozeMs = 7 * 24 * 60 * 60 * 1000;

/// Songs that must have played before the ask is fair. One is enough — they
/// have heard the thing work.
const int reviewMinSongs = 1;

/// The whole decision, as a function of what is known — so it can be checked
/// without a device, a clock or a player.
bool shouldAskForReview(
    {required int songs, required ReviewPromptState state, required int now}) {
  if (state.done) return false;
  if (state.asks >= reviewMaxAsks) return false;
  if (now < state.next) return false;
  return songs >= reviewMinSongs;
}

/// The state to store once the ask has been shown.
ReviewPromptState afterAsking(ReviewPromptState state, int now) =>
    ReviewPromptState(asks: state.asks + 1, next: now + reviewSnoozeMs, done: state.done);

/// Reading and writing that state. Fails silent and closed: with no storage
/// there is no memory of having asked, so the ask is simply not made.
class ReviewPrompt {
  static const _key = 'mehfil.review.v1';

  Future<ReviewPromptState> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const ReviewPromptState();
      return ReviewPromptState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const ReviewPromptState();
    }
  }

  Future<void> _write(ReviewPromptState s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(s.toJson()));
    } catch (_) {/* no memory of the ask; the worst case is asking once more */}
  }

  /// True when the ask should be made now — and, because it says yes, records
  /// that it was, so two callers can never produce two prompts.
  Future<bool> claim({required int songs, DateTime? at}) async {
    final now = (at ?? DateTime.now()).millisecondsSinceEpoch;
    final state = await read();
    if (!shouldAskForReview(songs: songs, state: state, now: now)) return false;
    await _write(afterAsking(state, now));
    return true;
  }

  /// They said what they think — never ask again.
  Future<void> markDone() async {
    final state = await read();
    await _write(ReviewPromptState(asks: state.asks, next: state.next, done: true));
  }
}
