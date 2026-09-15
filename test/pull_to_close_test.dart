import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/screens/player_screen.dart';

/// Pulling past the top of the player closes it. Coming BACK to the top —
/// after reading the lyrics — must not.
void main() {
  test('a deliberate pull from the top closes it', () {
    final p = PullToClose();
    expect(p.accept(PullEvent.start, dragging: true, pixels: 0), isFalse);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -40), isFalse);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -60), isTrue);
  });

  test('a nudge at the top does not', () {
    final p = PullToClose();
    p.accept(PullEvent.start, dragging: true, pixels: 0);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -20), isFalse);
  });

  test('coming back up from the lyrics does not close the player', () {
    // The gesture BEGINS part-way down the page — the listener was reading the
    // words — and runs out of page at the top. That is a return, not an exit.
    final p = PullToClose();
    p.accept(PullEvent.start, dragging: true, pixels: 700);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -120), isFalse);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -300), isFalse);
  });

  test('momentum landing on the top does not close it — nobody is touching it', () {
    final p = PullToClose();
    p.accept(PullEvent.start, dragging: false, pixels: 0);
    expect(p.accept(PullEvent.overscroll, dragging: false, overscroll: -400), isFalse);
  });

  test('an overscroll at the BOTTOM is not a close', () {
    final p = PullToClose();
    p.accept(PullEvent.start, dragging: true, pixels: 0);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: 400, pixels: 2000), isFalse);
  });

  test('once per gesture, and a fresh pull may fire again', () {
    final p = PullToClose();
    p.accept(PullEvent.start, dragging: true, pixels: 0);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -200), isTrue);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -200), isFalse);
    p.accept(PullEvent.end);
    p.accept(PullEvent.start, dragging: true, pixels: 0);
    expect(p.accept(PullEvent.overscroll, dragging: true, overscroll: -200), isTrue);
  });
}
