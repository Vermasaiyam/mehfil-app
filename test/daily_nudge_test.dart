import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/reminder_service.dart';

/// The daily hellos are handed to Android and fire with the app killed, so no
/// Dart code runs when somebody actually sees one. They are written into the
/// Notifications screen on the next open instead — which only works if the app
/// can say WHICH one fired and WHEN, after the fact.
///
/// This file has been wrong about time before: every scheduled notification
/// was once built in UTC, so the 9am hello landed at half past two. Date
/// arithmetic here gets a test.
void main() {
  group('the last time an hour came round', () {
    test('today, once that hour has passed', () {
      final now = DateTime(2026, 11, 19, 14, 30); // 2:30pm
      expect(lastDailyFire(now, 9), DateTime(2026, 11, 19, 9));
    });

    test('yesterday, when it has not', () {
      final now = DateTime(2026, 11, 19, 7, 5); // 7:05am
      expect(lastDailyFire(now, 9), DateTime(2026, 11, 18, 9));
      // The evening hello at 8pm has not happened today either.
      expect(lastDailyFire(now, 20), DateTime(2026, 11, 18, 20));
    });

    test('exactly on the hour counts as fired', () {
      final now = DateTime(2026, 11, 19, 9);
      expect(lastDailyFire(now, 9), DateTime(2026, 11, 19, 9));
    });

    test('crosses a month, and a year', () {
      expect(lastDailyFire(DateTime(2026, 12, 1, 3), 9), DateTime(2026, 11, 30, 9));
      expect(lastDailyFire(DateTime(2027, 1, 1, 0, 30), 20), DateTime(2026, 12, 31, 20));
    });

    test('a leap day is a day like any other', () {
      expect(lastDailyFire(DateTime(2028, 3, 1, 2), 9), DateTime(2028, 2, 29, 9));
    });
  });

  group('which line of the rotation fired', () {
    test('turns over with the day, and wraps', () {
      final a = nudgeIndex(DateTime(2026, 1, 1), 3);
      final b = nudgeIndex(DateTime(2026, 1, 2), 3);
      final d = nudgeIndex(DateTime(2026, 1, 4), 3);
      expect(a, isNot(b));
      expect(d, a, reason: 'three lines, so the fourth day repeats the first');
    });

    test('is always inside the list', () {
      for (var i = 0; i < 400; i++) {
        final day = DateTime(2026, 1, 1).add(Duration(days: i));
        expect(nudgeIndex(day, 2), inInclusiveRange(0, 1));
        expect(nudgeIndex(day, 5), inInclusiveRange(0, 4));
      }
    });

    test('an empty list cannot divide by zero', () {
      expect(nudgeIndex(DateTime(2026, 5, 5), 0), 0);
    });

    test('yesterday picks yesterday line, not today\'s', () {
      // The point of recording after the fact: at 7am the hello somebody saw
      // was yesterday morning's, and its copy was yesterday's line.
      final fired = lastDailyFire(DateTime(2026, 11, 19, 7), 9);
      expect(nudgeIndex(fired, 3), nudgeIndex(DateTime(2026, 11, 18), 3));
    });
  });
}
