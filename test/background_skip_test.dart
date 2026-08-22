import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// Mirrors the website's lib/backgroundSkip.test.mts. The two platforms fail
/// differently — the site can end up on the YouTube embed, which does not play
/// in the background at all, while every path here reaches just_audio and does
/// — so what they share is the rule, not the trigger: off screen, keep looking
/// for a track that plays rather than going silent on one that will not.
void main() {
  bool look({bool inForeground = false, int queueLength = 10, int skipsSoFar = 0}) =>
      MehfilAudioHandler.keepLooking(
        inForeground: inForeground,
        queueLength: queueLength,
        skipsSoFar: skipsSoFar,
      );

  test('in front of the listener, pausing is still right', () {
    // They can see why the music stopped and press play. Unchanged behaviour.
    expect(look(inForeground: true), isFalse);
    expect(look(inForeground: true, skipsSoFar: 5), isFalse);
  });

  test('off screen, keep looking for a track that plays', () {
    // A YouTube rate limit says nothing about the rest of the queue — JioSaavn
    // is a different service and never touched by it.
    expect(look(), isTrue);
    expect(look(skipsSoFar: 8), isTrue);
  });

  test('one sweep of the queue, then stop rather than spin', () {
    expect(look(queueLength: 10, skipsSoFar: 9), isFalse);
    expect(look(queueLength: 10, skipsSoFar: 20), isFalse);
  });

  test('a queue of one has nowhere to go', () {
    expect(look(queueLength: 1), isFalse);
  });
}
