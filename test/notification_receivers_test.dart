import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The manifest declarations without which NO scheduled notification fires.
///
/// This is guarded by a test because the failure is completely silent. From
/// flutter_local_notifications v16 the plugin's own manifest declares only
/// POST_NOTIFICATIONS and VIBRATE — the receivers are the app's job. Miss them
/// and `zonedSchedule` still succeeds, AlarmManager still holds the alarm and
/// still fires it on time; the broadcast simply resolves to nothing. No crash,
/// no log, no failing test — the reminders just never arrive, which is exactly
/// how this shipped unnoticed.
///
/// Nothing else in the suite can catch it: the Dart side is provably correct,
/// and a widget test never reads the manifest. So the manifest is read here.
void main() {
  late String manifest;

  setUpAll(() {
    // COMMENTS STRIPPED FIRST. Two reasons, and the second is the real one:
    // the comments explaining this fix name every receiver and permission
    // below, so a raw substring search would pass on prose alone — including
    // for a receiver someone had commented OUT. Only live XML counts.
    manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync()
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  });

  const pkg = 'com.dexterous.flutterlocalnotifications';

  test('the scheduled-notification receiver is declared', () {
    // Without this one, every nudge, daily hello and festival greeting is dead.
    expect(manifest, contains('$pkg.ScheduledNotificationReceiver'));
  });

  test('pending alarms are re-registered after a reboot AND after an update', () {
    expect(manifest, contains('$pkg.ScheduledNotificationBootReceiver'));
    // MY_PACKAGE_REPLACED matters as much as BOOT_COMPLETED here: the app
    // self-updates, and installing a build drops its pending alarms too.
    for (final action in [
      'android.intent.action.BOOT_COMPLETED',
      'android.intent.action.MY_PACKAGE_REPLACED',
    ]) {
      expect(manifest, contains(action), reason: '$action must re-arm the alarms');
    }
  });

  test('notification action buttons are delivered somewhere', () {
    // "Open Mehfil", "Play On Repeat", "Let them in", "Create account".
    expect(manifest, contains('$pkg.ActionBroadcastReceiver'));
  });

  test('the boot permission the receiver needs is granted', () {
    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
  });

  test('no exact-alarm permission is requested', () {
    // The app schedules with inexactAllowWhileIdle, which needs none. Asking
    // for one would raise a Play Store review question for nothing.
    expect(manifest, isNot(contains('SCHEDULE_EXACT_ALARM')));
    expect(manifest, isNot(contains('USE_EXACT_ALARM')));
  });
}
