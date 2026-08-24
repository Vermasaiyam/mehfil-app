import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/interruptions.dart';

InterruptStep step({
  required bool begin,
  bool canDuck = false,
  bool transient = false,
  bool playing = true,
  bool wasInterrupted = false,
}) =>
    interruptStep(
      begin: begin,
      canDuck: canDuck,
      transient: transient,
      playing: playing,
      wasInterrupted: wasInterrupted,
    );

void main() {
  test('another app takes the sound: stop, and stay stopped', () {
    expect(step(begin: true), InterruptStep.pause);
    // Permanent loss — YouTube is playing now. Do NOT come back on.
    expect(step(begin: false, transient: false, wasInterrupted: true),
        InterruptStep.nothing);
  });

  test('a call: stop, then carry on when it ends', () {
    expect(step(begin: true, transient: true), InterruptStep.pause);
    expect(step(begin: false, transient: true, wasInterrupted: true),
        InterruptStep.resume);
  });

  test('a pause the listener chose survives the call ending', () {
    // wasInterrupted is false because the listener's own pause cleared it.
    expect(step(begin: false, transient: true, wasInterrupted: false),
        InterruptStep.nothing);
  });

  test('nothing was playing, so there is nothing to stop', () {
    expect(step(begin: true, playing: false), InterruptStep.nothing);
  });

  test('a notification ducks instead of stopping the music', () {
    expect(step(begin: true, canDuck: true), InterruptStep.duck);
    expect(step(begin: false, canDuck: true), InterruptStep.unduck);
    // Ducking never depends on who paused what.
    expect(step(begin: false, canDuck: true, wasInterrupted: false),
        InterruptStep.unduck);
  });
}
