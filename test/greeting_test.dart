import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/greeting.dart';

/// Festival dates are hand-verified fixed entries, so the failure mode is a
/// stale copy-paste — 2026 carried 2024's Janmashtami date (26 Aug). Pin it so
/// it cannot drift back. Noon local time so nothing rolls into an adjacent day.
DateTime at(int y, int m, int d) => DateTime(y, m, d, 12);

void main() {
  test('Janmashtami 2026 is 4 September, not 26 August', () {
    expect(greetingFor(at(2026, 9, 4)).hello, 'Happy Janmashtami');
    expect(greetingFor(at(2026, 8, 26)).hello, isNot('Happy Janmashtami'));
  });

  test('the corrected 2026/2027 lunar dates hold', () {
    // Holi is the colour day (Rangwali), not Holika Dahan the night before.
    expect(greetingFor(at(2026, 3, 4)).hello, 'Happy Holi');
    expect(greetingFor(at(2026, 3, 3)).hello, isNot('Happy Holi'));
    expect(greetingFor(at(2027, 9, 4)).hello, 'Happy Ganesh Chaturthi');
    expect(greetingFor(at(2027, 10, 29)).hello, 'Happy Diwali');
  });

  test('a wildcard festival applies in any year', () {
    expect(greetingFor(at(2026, 12, 25)).hello, 'Merry Christmas');
    expect(greetingFor(at(2031, 12, 25)).hello, 'Merry Christmas');
  });

  test('an ordinary day falls back to a non-empty time-of-day greeting', () {
    final g = greetingFor(at(2026, 8, 26));
    expect(g.hello.isNotEmpty, true);
    expect(g.hello, isNot('Happy Janmashtami'));
  });
}
