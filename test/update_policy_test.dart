import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/update_policy.dart';
import 'package:mehfil_app/services/update_service.dart';

/// The merchant's own answer to "when does Mehfil stop letting you say later".
///
/// A forced update takes someone's music away until they install something, so
/// a document that is half-written, hostile or simply absent must never make
/// the app MORE aggressive than the built-in rule. That is what most of this
/// pins down.
void main() {
  const major = 3, minor = 2, patch = 1;

  group('the standard policy is the old hardcoded rule', () {
    test('the numbers have not moved', () {
      const p = UpdatePolicy.standard;
      expect(p.enabled, isTrue);
      expect(p.waitsFor(major), 0);
      expect(p.waitsFor(minor), 6);
      expect(p.waitsFor(patch), 12);
    });

    test('and the service agrees with it', () {
      expect(UpdateService.forcedAfterWaits(minor, 6), isFalse);
      expect(UpdateService.forcedAfterWaits(minor, 7), isTrue);
    });
  });

  group('what an admin writes is what happens', () {
    test('a longer allowance holds the gate back', () {
      final p = UpdatePolicy.parse({'minorWaits': 20});
      expect(p.forced(minor, 20), isFalse);
      expect(p.forced(minor, 21), isTrue);
      expect(UpdateService.forcedAfterWaits(minor, 20, p), isFalse);
    });

    test('zero forces on the first launch that sees it', () {
      final p = UpdatePolicy.parse({'patchWaits': 0});
      expect(p.forced(patch, 1), isTrue);
    });

    test('never means never, at any number of launches', () {
      final p = UpdatePolicy.parse({'majorWaits': -1});
      expect(p.forced(major, 1), isFalse);
      expect(p.forced(major, 10000), isFalse);
    });

    test('the master switch is off only when it says false', () {
      expect(UpdatePolicy.parse({'enabled': false}).enabled, isFalse);
      expect(UpdatePolicy.parse({}).enabled, isTrue);
      expect(UpdatePolicy.parse({'enabled': 'yes'}).enabled, isTrue);
    });
  });

  group('a document that cannot be trusted falls back, never forward', () {
    test('nonsense in one field leaves the others alone', () {
      final p = UpdatePolicy.parse({'minorWaits': 'soon', 'patchWaits': 30});
      expect(p.waitsFor(minor), 6, reason: 'the standard allowance');
      expect(p.waitsFor(patch), 30);
    });

    test('not a map at all is the standard policy', () {
      expect(UpdatePolicy.parse(null).waitsFor(minor), 6);
      expect(UpdatePolicy.parse('nope').waitsFor(minor), 6);
      expect(UpdatePolicy.parse(42).enabled, isTrue);
    });

    test('an absurd allowance is capped rather than honoured', () {
      final p = UpdatePolicy.parse({'patchWaits': 99999999});
      expect(p.waitsFor(patch), kMaxUpdateWaits);
    });

    test('a number written as text still counts', () {
      expect(UpdatePolicy.parse({'minorWaits': '3'}).waitsFor(minor), 3);
      expect(UpdatePolicy.parse({'minorWaits': 4.0}).waitsFor(minor), 4);
    });
  });

  test('a policy survives the round trip through the document', () {
    const p = UpdatePolicy(
        enabled: false, majorWaits: 1, minorWaits: kNeverForce, patchWaits: 9);
    final back = UpdatePolicy.parse(p.toMap());
    expect(back.enabled, isFalse);
    expect(back.waitsFor(major), 1);
    expect(back.waitsFor(minor), kNeverForce);
    expect(back.waitsFor(patch), 9);
  });
}
