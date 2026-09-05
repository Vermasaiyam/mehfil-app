import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/greeting.dart';

// Scheduling festival hellos ahead of time relies on upcomingFestivals picking
// only future dates, in order, at the given hour.
void main() {
  test('returns only future festivals, in chronological order', () {
    final from = DateTime(2026, 6, 1, 12); // 1 Jun 2026, noon
    final events = upcomingFestivals(from, limit: 6, hour: 9);
    expect(events, isNotEmpty);
    // All strictly after `from`.
    for (final e in events) {
      expect(e.when.isAfter(from), isTrue, reason: '${e.hello} @ ${e.when}');
      expect(e.when.hour, 9);
    }
    // Sorted ascending.
    for (var i = 1; i < events.length; i++) {
      expect(events[i].when.isAfter(events[i - 1].when), isTrue);
    }
    // The next one after 1 Jun is World Music Day (21 Jun, every year).
    expect(events.first.hello, contains('World Music Day'));
  });

  test('a past-this-year festival rolls to next year, one per day', () {
    final from = DateTime(2026, 12, 30, 12);
    final events = upcomingFestivals(from, limit: 4, hour: 9);
    // New Year's Eve (31 Dec) is still ahead this year; then Jan next year.
    expect(events.first.hello, contains('New Year’s Eve'));
    expect(events.first.when.year, 2026);
    // No two events share a calendar day.
    final days = events.map((e) => '${e.when.year}-${e.when.month}-${e.when.day}').toList();
    expect(days.toSet().length, days.length);
  });

  // The catch-up path: opening the app ON a festival day, even after 9am, must
  // still resolve that day's greeting — this is the "installed at 2pm on
  // Teacher's Day and got nothing" bug the fix addresses.
  test('todaysFestival resolves the same-day festival regardless of time', () {
    final afternoon = DateTime(2026, 9, 5, 14, 30); // Teacher's Day, 2:30pm
    final today = todaysFestival(afternoon);
    expect(today, isNotNull);
    expect(today!.hello, contains('Teachers')); // "Happy Teachers’ Day"
    expect(today.when, DateTime(2026, 9, 5, 9)); // its morning slot, now in the past

    // A plain, non-festival day resolves to nothing.
    expect(todaysFestival(DateTime(2026, 7, 7, 10)), isNull);
    // upcomingFestivals (future-only) drops the past-9am same-day one — proving
    // why the catch-up is needed.
    expect(
      upcomingFestivals(afternoon).any((e) => e.hello.contains('Teachers')),
      isFalse,
    );
  });
}
