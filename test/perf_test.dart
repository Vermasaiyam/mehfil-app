import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/perf.dart';

/// The rule that decides whether a phone loses the blur.
///
/// Getting this wrong is invisible either way: too eager and good hardware
/// silently loses the look the app is built around; too shy and the cheap
/// phones it is meant to help keep dropping frames.
void main() {
  group('isJanky', () {
    const budget60 = 16667; // 60Hz
    const budget120 = 8333;

    test('a frame inside its budget is fine', () {
      expect(Perf.isJanky(9000, budget60), isFalse);
      expect(Perf.isJanky(16000, budget60), isFalse);
    });

    test('a frame slightly over budget is not counted — it is invisible', () {
      expect(Perf.isJanky(20000, budget60), isFalse);
      expect(Perf.isJanky(33000, budget60), isFalse);
    });

    test('a frame taking more than two budgets is a frame nobody saw', () {
      expect(Perf.isJanky(34000, budget60), isTrue);
      expect(Perf.isJanky(50000, budget60), isTrue);
    });

    test('a faster display is judged against its own budget', () {
      // 20ms is comfortable at 60Hz and a dropped frame at 120Hz.
      expect(Perf.isJanky(20000, budget60), isFalse);
      expect(Perf.isJanky(20000, budget120), isTrue);
    });
  });

  group('tooSlow', () {
    test('a handful of slow frames is normal and keeps the effects', () {
      expect(Perf.tooSlow(10, 150), isFalse); // 6.7%
      expect(Perf.tooSlow(26, 150), isFalse); // 17.3%, just under
    });

    test('consistently dropping frames takes the blur off', () {
      expect(Perf.tooSlow(28, 150), isTrue); // 18.7%
      expect(Perf.tooSlow(75, 150), isTrue); // half the frames
    });

    test('a perfect run never degrades', () {
      expect(Perf.tooSlow(0, 150), isFalse);
    });

    test('no sample is not evidence of slowness', () {
      // Guards the divide, and the "measurement never ran" case: doing nothing
      // must leave the full look on rather than assume the worst.
      expect(Perf.tooSlow(0, 0), isFalse);
      expect(Perf.tooSlow(5, 0), isFalse);
    });
  });

  // ── The two reasons behave differently, and that is the point ─────────────
  // A measured-slow verdict must not flap; battery saver must, because it is a
  // switch the person chose and turning it off should give them the app back.

  group('lite mode inputs', () {
    setUp(Perf.resetForTest);
    tearDown(Perf.resetForTest);

    test('nothing wrong means the full look', () {
      expect(Perf.lite.value, isFalse);
    });

    test('battery saver turns effects off, and turning it off brings them back', () {
      Perf.debugSetBatterySaver(true);
      expect(Perf.lite.value, isTrue);
      Perf.debugSetBatterySaver(false);
      expect(Perf.lite.value, isFalse, reason: 'the OS switch works both ways');
    });

    test('a measured-slow phone stays lite even after battery saver goes off', () {
      Perf.debugSetSlow(true);
      Perf.debugSetBatterySaver(true);
      Perf.debugSetBatterySaver(false);
      expect(Perf.lite.value, isTrue, reason: 'the device is still slow');
    });
  });

}
