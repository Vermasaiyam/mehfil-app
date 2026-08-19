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
}
