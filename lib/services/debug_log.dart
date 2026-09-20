import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// One greppable log line. Filter the device log with the tag `MEHFIL` to see
/// the whole playback trace (resolve → url → setUrl → play) and exactly where a
/// song stops. Prints in debug AND release so a shared release-build log works.
///
/// ponytail: plain tag-prefixed lines, swap for a real logger only if we ever
/// need levels/ship logs off-device.
void mlog(String tag, String msg) {
  final line = 'MEHFIL/$tag: $msg';
  developer.log(line, name: 'MEHFIL'); // shows in `flutter logs` / logcat
  if (kReleaseMode) debugPrint(line); // developer.log is quiet in release
  crashBreadcrumb?.call(line);
  _recent.add(line);
  if (_recent.length > _keep) _recent.removeAt(0);
}

/// THE LAST FEW LINES, KEPT IN MEMORY.
///
/// Everything above leaves the process — logcat needs a cable, Crashlytics
/// needs a crash — so when a listener says "this song has no sound" there was
/// nothing to attach to what they said. This is the tail that goes with a
/// report: resolve → url → setUrl → play, which is usually the whole answer.
///
/// Bounded, and only ever read by [recentLog]; it is a debugging aid held in
/// RAM, never written to disk and never sent anywhere on its own.
const int _keep = 80;
final List<String> _recent = <String>[];

/// The tail of the log, oldest first, capped at [max] lines.
List<String> recentLog({int max = _keep}) {
  final from = _recent.length > max ? _recent.length - max : 0;
  return List<String>.unmodifiable(_recent.sublist(from));
}

/// Forget the tail — for a test, so one case cannot read another's lines.
@visibleForTesting
void clearRecentLog() => _recent.clear();

/// Where each line ALSO goes in a release build: Crashlytics' per-session log
/// (set in main.dart), so a crash report carries the playback trace that led
/// to it — resolve → url → setUrl → play — instead of just a stack. Null in
/// debug / without Firebase.
void Function(String line)? crashBreadcrumb;
