import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/reminder_service.dart';

void main() {
  test('first Recap nudge: evening, December only, never right after an open', () {
    // 10am on the 4th → 7:30pm the same day.
    expect(recapNudgeAt(DateTime(2026, 12, 4, 10)), DateTime(2026, 12, 4, 19, 30));
    // 7:00pm: less than an hour to 7:30 → tomorrow evening instead.
    expect(recapNudgeAt(DateTime(2026, 12, 4, 19, 0)), DateTime(2026, 12, 5, 19, 30));
    // 9pm → tomorrow evening.
    expect(recapNudgeAt(DateTime(2026, 12, 4, 21)), DateTime(2026, 12, 5, 19, 30));
    // Outside the window: nothing.
    expect(recapNudgeAt(DateTime(2026, 11, 30, 10)), isNull);
    expect(recapNudgeAt(DateTime(2026, 12, 30, 10)), isNull);
    expect(recapNudgeAt(DateTime(2027, 12, 4, 10)), isNull);
    // The last day it is still sent: lands on the 30th.
    expect(recapNudgeAt(DateTime(2026, 12, 29, 21)), DateTime(2026, 12, 30, 19, 30));
  });

  test('the follow-up is five days on, still December, and never a third', () {
    expect(recapFollowUpAt(DateTime(2026, 12, 4, 19, 30)), DateTime(2026, 12, 9, 19, 30));
    expect(recapFollowUpAt(DateTime(2026, 12, 26, 19, 30)), DateTime(2026, 12, 31, 19, 30));
    expect(recapFollowUpAt(DateTime(2026, 12, 27, 19, 30)), isNull);
  });
}
