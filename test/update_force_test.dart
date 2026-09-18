import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/update_service.dart';

/// When Mehfil stops letting someone say "later".
///
/// A forced update takes their music away until they install something, so the
/// exact launch it lands on is worth pinning. The comparison is a `>`, which is
/// where an off-by-one hides: an allowance of 6 means the SEVENTH launch gates.
///
/// A "wait" is one launch on which the update was offered and not taken,
/// counted once per app session — so these are launches, not days.
void main() {
  const major = 3, minor = 2, patch = 1;

  group('a major release cannot be postponed', () {
    test('the first launch that sees it is already forced', () {
      expect(UpdateService.forcedAfterWaits(major, 1), isTrue);
    });
  });

  group('a minor release is forced on the 7th launch', () {
    test('the first six launches are still a choice', () {
      for (var launch = 1; launch <= 6; launch++) {
        expect(UpdateService.forcedAfterWaits(minor, launch), isFalse,
            reason: 'launch $launch should still offer, not force');
      }
    });
    test('the seventh is not', () {
      expect(UpdateService.forcedAfterWaits(minor, 7), isTrue);
    });
  });

  group('a patch release is forced on the 13th launch', () {
    test('the first twelve launches are still a choice', () {
      for (var launch = 1; launch <= 12; launch++) {
        expect(UpdateService.forcedAfterWaits(patch, launch), isFalse,
            reason: 'launch $launch should still offer, not force');
      }
    });
    test('the thirteenth is not', () {
      expect(UpdateService.forcedAfterWaits(patch, 13), isTrue);
    });
  });

  test('a patch is always gentler than a minor, which is gentler than a major', () {
    // The ordering is the point of the rule; the numbers may be retuned.
    var minorGate = 1, patchGate = 1;
    while (!UpdateService.forcedAfterWaits(minor, minorGate)) {
      minorGate++;
    }
    while (!UpdateService.forcedAfterWaits(patch, patchGate)) {
      patchGate++;
    }
    expect(patchGate, greaterThan(minorGate));
    expect(minorGate, greaterThan(1), reason: 'only a major may gate immediately');
  });
}
