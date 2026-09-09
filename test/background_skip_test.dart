import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// A song YouTube is refusing (rate limit / outage) is stepped PAST — marked
/// unplayable until the back-off ends, never dropped — and the queue keeps
/// looking for one that plays, foreground or background alike, for one sweep.
/// The website's lib/backgroundSkip.test.mts shares the rule, not the trigger.
void main() {
  bool look({int queueLength = 10, int skipsSoFar = 0}) =>
      MehfilAudioHandler.keepLooking(queueLength: queueLength, skipsSoFar: skipsSoFar);

  test('keeps looking for a track that plays', () {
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

  test('a stepped-past song is unplayable only until its mark expires', () {
    final t = Track(videoId: 'x', title: 'x');
    expect(t.unplayableNow, isFalse);
    t.skipUntil = DateTime.now().add(const Duration(minutes: 1));
    expect(t.unplayableNow, isTrue);
    t.skipUntil = DateTime.now().subtract(const Duration(seconds: 1));
    expect(t.unplayableNow, isFalse); // its chance comes back
  });
}
