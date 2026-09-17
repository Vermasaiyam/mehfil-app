import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/review_prompt.dart';

// Asking for a review at the wrong moment is worse than not asking, so the rule
// that decides it is the part that gets a check.
void main() {
  const day = 24 * 60 * 60 * 1000;
  const now = 1700000000000;

  test('nobody is asked before they have heard anything', () {
    expect(
        shouldAskForReview(songs: 0, state: const ReviewPromptState(), now: now),
        false);
    expect(
        shouldAskForReview(songs: 1, state: const ReviewPromptState(), now: now),
        true);
  });

  test('not twice in a day — but it does come back the next one', () {
    final after = afterAsking(const ReviewPromptState(), now);
    expect(shouldAskForReview(songs: 5, state: after, now: now + day ~/ 2), false);
    expect(shouldAskForReview(songs: 5, state: after, now: now + day), true);
  });

  test('a pass is not a refusal: it keeps coming back, more slowly', () {
    var state = const ReviewPromptState();
    var t = now;
    final gaps = <int>[];
    for (var i = 0; i < 8; i++) {
      expect(shouldAskForReview(songs: 5, state: state, now: t), true,
          reason: 'ask ${i + 1} should still be made — they have not reviewed');
      final was = t;
      state = afterAsking(state, t);
      t = state.next; // the earliest the next one can come
      gaps.add((t - was) ~/ day);
    }
    expect(gaps, [1, 3, 7, 14, 30, 30, 30, 30]); // grows, then holds at a month
  });

  test('somebody who has written never hears about it again', () {
    const sent = ReviewPromptState(asks: 1, next: 0, done: true);
    expect(shouldAskForReview(songs: 500, state: sent, now: now + 365 * day), false);
  });
}
