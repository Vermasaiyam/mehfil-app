import 'package:flutter/services.dart';
import 'package:timezone/timezone.dart' as tz;

/// THE PHONE'S OWN TIME ZONE, HANDED TO THE TIMEZONE PACKAGE.
///
/// WITHOUT THIS EVERY SCHEDULED NOTIFICATION FIRES AT THE WRONG TIME.
/// `initializeTimeZones()` loads the database but leaves `tz.local` as **UTC**,
/// and the daily nudges are built as 09:00 and 20:00 *in tz.local* — so the
/// "good morning" landed at 2:30pm in India, at 5am in New York, and the
/// "good evening" at half past one in the morning. Everything else in the app
/// reads the device clock directly and was always right, which is what made
/// this odd: only the things Android fires for us were off.
///
/// Dart cannot read an IANA zone name on its own — `DateTime.now().timeZoneName`
/// is "IST" or "GMT+05:30", which the database cannot look up — so Android is
/// asked for `TimeZone.getDefault().id`. No new dependency for one string.
///
/// FAILS OPEN. An unreachable channel (a background isolate has no activity to
/// answer it), an unknown name, anything at all: `tz.local` is left as it was
/// and the nudges are no worse than they were before.
const MethodChannel deviceZoneChannel = MethodChannel('ai.mehfil/device');

/// Point `tz.local` at the phone's zone. True when it landed.
///
/// Called again whenever the nudges are re-armed rather than once at startup,
/// so somebody who flies to another country gets their morning hello in the
/// morning they are actually in, from the next time they open the app.
Future<bool> applyDeviceTimeZone() async {
  try {
    final name = (await deviceZoneChannel.invokeMethod<String>('zone'))?.trim();
    if (name == null || name.isEmpty) return false;
    tz.setLocalLocation(tz.getLocation(name));
    return true;
  } catch (_) {
    return false;
  }
}
