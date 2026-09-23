import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/device_zone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// THE BUG THIS EXISTS FOR: `initializeTimeZones()` leaves `tz.local` as UTC,
/// and the daily nudges are built as 09:00 *in tz.local* — so the good-morning
/// notification fired at 2:30pm in India. Everything the app draws itself reads
/// the device clock and was always right; only what Android fires for us was
/// wrong, which is why it went unnoticed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.UTC); // what the app had before the fix
  });

  void answerWith(String? zone) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceZoneChannel, (call) async {
      return call.method == 'zone' ? zone : null;
    });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceZoneChannel, null);
  });

  test('the phone\'s zone becomes the one schedules are built in', () async {
    answerWith('Asia/Kolkata');
    expect(await applyDeviceTimeZone(), isTrue);
    expect(tz.local.name, 'Asia/Kolkata');

    // The thing that was actually broken: 9am means 9am where the listener is.
    final nine = tz.TZDateTime(tz.local, 2026, 9, 23, 9, 0);
    expect(nine.toUtc().hour, 3); // 09:00 IST is 03:30 UTC
    expect(nine.toUtc().minute, 30);
  });

  test('somewhere else is somewhere else', () async {
    answerWith('America/New_York');
    expect(await applyDeviceTimeZone(), isTrue);
    expect(tz.local.name, 'America/New_York');
  });

  test('an answer we cannot use leaves the old zone alone', () async {
    for (final bad in [null, '', '   ', 'Not/AZone']) {
      answerWith(bad);
      expect(await applyDeviceTimeZone(), isFalse, reason: '$bad');
      expect(tz.local.name, 'UTC');
    }
  });

  test('no platform to ask — a background isolate — is not a crash', () async {
    // The workmanager isolate has no activity to answer the channel. It only
    // ever shows notifications, never schedules one, so failing open is right.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(deviceZoneChannel, null);
    expect(await applyDeviceTimeZone(), isFalse);
    expect(tz.local.name, 'UTC');
  });
}
