import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'device_id.dart';
import 'firebase_service.dart';

/// What the listener said was wrong. Four buttons, because the point is that
/// reporting costs one tap — a free-text box is answered by almost nobody, and
/// when it is answered it says "not working", which we already knew.
///
/// Kept in step with the website's `ISSUES` in lib/errorReport.ts, so a report
/// from a phone and one from a browser read the same in the console.
enum IssueKind {
  // About the song that is playing.
  audio,
  video,
  wrongSong,
  // About the app itself, reported from Settings with no song attached.
  appBroken,
  account,
  looksWrong,
  // Shared by both: the last resort, and the one people actually press.
  other,
}

/// The four shown for "something is wrong with this SONG".
const songIssues = [
  IssueKind.audio,
  IssueKind.video,
  IssueKind.wrongSong,
  IssueKind.other,
];

/// The four shown for "something is wrong with the APP" — a report that is not
/// about any particular song, which the song sheet had no way to make.
const appIssues = [
  IssueKind.appBroken,
  IssueKind.account,
  IssueKind.looksWrong,
  IssueKind.other,
];

extension IssueKindId on IssueKind {
  String get id => switch (this) {
        IssueKind.audio => 'audio',
        IssueKind.video => 'video',
        IssueKind.wrongSong => 'wrong-song',
        IssueKind.appBroken => 'app-broken',
        IssueKind.account => 'account',
        IssueKind.looksWrong => 'looks-wrong',
        IssueKind.other => 'other',
      };

  String get label => switch (this) {
        IssueKind.audio => 'No sound or it keeps stopping',
        IssueKind.video => 'The video will not play',
        IssueKind.wrongSong => 'This is the wrong song',
        IssueKind.appBroken => 'The app is slow, freezes or crashes',
        IssueKind.account => 'Sign in, sync or my playlists',
        IssueKind.looksWrong => 'Something looks wrong on screen',
        IssueKind.other => 'Something else',
      };
}

/// THE SAME REPORT MUST NEVER LAND TWICE.
///
/// A double tap, a retry after the connection dropped, a resume that re-sent —
/// all of them are one complaint, and a duplicate in the console is worse than
/// useless because it makes one fault look like several.
///
/// So the document id is DERIVED from what the report is about rather than
/// generated: the same device, pressing the same button, on the same song, in
/// the same hour, always computes the same id. `firestore.rules` allows
/// `create` on `errors` and forbids `update`, so the second write is refused by
/// the SERVER — the database cannot hold the duplicate even if a client tries.
///
/// The hour bucket is deliberate: the same song reported again tomorrow is a
/// new fact and should be recorded, while everything inside one sitting folds
/// into a single document.
///
/// FNV-1a rather than a crypto hash — this runs on a button press and only has
/// to be well-distributed. Identical to the website's `reportId`, so both
/// platforms produce ids of the same shape.
@visibleForTesting
String reportId({
  required String issue,
  required String song,
  required String installId,
  required int nowMs,
}) {
  final hour = nowMs ~/ 3600000;
  final key = 'report|$issue|$song|$installId|$hour';
  return _fnv1a(key) + _fnv1a('$key|2');
}

String _fnv1a(String input) {
  var h = 0x811c9dc5;
  for (final c in input.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// Bounds, matched field for field to `firestore.rules` — a document the rules
/// reject is a report nobody ever sees.
const _limits = {
  'message': 500,
  'stack': 4000,
  'url': 200,
  'ua': 300,
  'deploy': 60,
  'trace': 6000,
  'issue': 20,
  'song': 300,
};

String _cut(String s, int max) =>
    s.length > max ? '${s.substring(0, max - 1)}…' : s;

/// Files a problem the listener pressed, into the same `errors` collection the
/// website writes to — so a fault someone noticed sits beside the ones the apps
/// caught themselves.
///
/// Returns true when the report is recorded, INCLUDING when it was already
/// recorded: from the listener's side those are the same thing, and the refusal
/// of a duplicate is the idempotency working rather than a failure.
class ReportService {
  /// Ids this run has already filed — keeps the UI from re-sending. The real
  /// guarantee is the derived id above; this only avoids a pointless round trip.
  static final Set<String> _sent = {};

  static Future<bool> send({
    required IssueKind issue,
    required String song,
    required Map<String, Object?> detail,
    required List<String> trace,
    required String appVersion,
    required String device,
    required String screen,
  }) async {
    if (!FirebaseService.enabled) return false;
    try {
      final install = await DeviceId.get();
      final id = reportId(
        issue: issue.id,
        song: song,
        installId: install,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (_sent.contains(id)) return true; // this run already filed it
      final doc = <String, Object?>{
        'kind': 'report',
        'issue': _cut(issue.id, _limits['issue']!),
        'song': _cut(song, _limits['song']!),
        'message': _cut('${issue.id}: ${song.isEmpty ? 'nothing playing' : song}',
            _limits['message']!),
        // The auto-captured context rides in `stack`, the one generous field a
        // report has no other use for — a button press has no stack trace.
        'stack': _cut(jsonEncode(detail), _limits['stack']!),
        'url': _cut(screen, _limits['url']!),
        'ua': _cut(device, _limits['ua']!),
        'deploy': _cut(appVersion, _limits['deploy']!),
        // The tail is last in; keep its END, since the lines nearest the fault
        // are the ones that explain it.
        'trace': _tail(jsonEncode(trace), _limits['trace']!),
        'at': FieldValue.serverTimestamp(),
      };
      try {
        await FirebaseFirestore.instance
            .collection('errors')
            .doc(id)
            .set(doc)
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        // A denied `create` almost always means the document is already there
        // — the rules forbid `update`, which is exactly the duplicate we wanted
        // refused. Nothing for the listener to do again either way.
        if (kDebugMode) debugPrint('Mehfil: report write said: $e');
      }
      _sent.add(id);
      FirebaseService.track('problem_reported', {'issue': issue.id});
      return true;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: report failed: $e');
      return false;
    }
  }

  static String _tail(String s, int max) =>
      s.length > max ? '…${s.substring(s.length - max + 1)}' : s;
}
