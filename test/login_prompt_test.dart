import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/login_prompt.dart';

// This used to have no backoff at all — every cold start re-asked a guest to
// sign in. The rule that stops that from being naggy is the part that gets a
// check, same as review_prompt_test.dart.
void main() {
  const day = 24 * 60 * 60 * 1000;
  const now = 1700000000000;

  test('the very first ask is immediate', () {
    expect(shouldAskToSignIn(state: const LoginPromptState(), now: now), true);
  });

  test('not twice in a day — but it does come back the next one', () {
    final after = afterAskingToSignIn(const LoginPromptState(), now);
    expect(shouldAskToSignIn(state: after, now: now + day ~/ 2), false);
    expect(shouldAskToSignIn(state: after, now: now + day), true);
  });

  test('a pass is not a refusal: it keeps coming back, more slowly', () {
    var state = const LoginPromptState();
    var t = now;
    final gaps = <int>[];
    for (var i = 0; i < 8; i++) {
      expect(shouldAskToSignIn(state: state, now: t), true,
          reason: 'ask ${i + 1} should still be made — still a guest');
      final was = t;
      state = afterAskingToSignIn(state, t);
      t = state.next;
      gaps.add((t - was) ~/ day);
    }
    expect(gaps, [1, 3, 7, 14, 30, 30, 30, 30]); // grows, then holds at a month
  });
}
