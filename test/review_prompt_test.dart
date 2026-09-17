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

  test('an ask is not repeated for a week', () {
    final after = afterAsking(const ReviewPromptState(), now);
    expect(shouldAskForReview(songs: 5, state: after, now: now + day), false);
    expect(shouldAskForReview(songs: 5, state: after, now: now + 8 * day), true);
  });

  test('three passes is an answer', () {
    var state = const ReviewPromptState();
    var t = now;
    for (var i = 0; i < reviewMaxAsks; i++) {
      expect(shouldAskForReview(songs: 5, state: state, now: t), true);
      state = afterAsking(state, t);
      t += 8 * day;
    }
    expect(shouldAskForReview(songs: 5, state: state, now: t), false);
  });

  test('somebody who has written never hears about it again', () {
    const sent = ReviewPromptState(asks: 1, next: 0, done: true);
    expect(shouldAskForReview(songs: 500, state: sent, now: now + 365 * day), false);
  });
}
