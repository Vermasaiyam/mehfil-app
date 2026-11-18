import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/report_service.dart';

/// A listener-pressed report. The one thing that must never happen is the same
/// complaint landing twice — one fault reading as several is worse than no
/// report at all — so the document id is derived rather than generated, and
/// firestore.rules forbids `update` so the server refuses the second write.
///
/// Kept in step with the website's lib/errorReport.test.mts, which asserts the
/// same cases against the same algorithm.
void main() {
  const song = 'Kesariya — Arijit Singh';
  const now = 1700000000000;

  test('the same report computes the same id', () {
    final a = reportId(issue: 'audio', song: song, installId: 'abc', nowMs: now);
    final b = reportId(issue: 'audio', song: song, installId: 'abc', nowMs: now);
    expect(a, b, reason: 'a double tap is one document');
    // A retry a few minutes later, inside the same hour, is still one press.
    final c = reportId(
        issue: 'audio', song: song, installId: 'abc', nowMs: now + 5 * 60000);
    expect(a, c);
  });

  test('a different report computes a different id', () {
    final ids = {
      reportId(issue: 'audio', song: song, installId: 'abc', nowMs: now),
      reportId(issue: 'video', song: song, installId: 'abc', nowMs: now),
      reportId(issue: 'audio', song: 'Another — Someone', installId: 'abc', nowMs: now),
      reportId(issue: 'audio', song: song, installId: 'xyz', nowMs: now),
      // Tomorrow is a new fact about the same song, and must be recordable.
      reportId(
          issue: 'audio', song: song, installId: 'abc', nowMs: now + 26 * 3600000),
    };
    expect(ids.length, 5, reason: 'every one of those is a distinct report');
  });

  test('an id is the fixed width Firestore wants', () {
    final id = reportId(issue: 'audio', song: 's', installId: 'i', nowMs: 1);
    expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(id), isTrue, reason: id);
  });

  test('the issue ids match the website, character for character', () {
    // The console reads reports from both platforms; a rename on one side only
    // would quietly split one fault into two buckets. Two sheets now, so two
    // lists — the song one, and the one for a problem that is not a song.
    expect(songIssues.map((i) => i.id).toList(),
        ['audio', 'video', 'wrong-song', 'other']);
    expect(appIssues.map((i) => i.id).toList(),
        ['app-broken', 'account', 'looks-wrong', 'other']);
    // Nothing is offered that neither sheet shows: a kind with no button is a
    // bucket in the console that can never fill.
    expect({...songIssues, ...appIssues}, IssueKind.values.toSet());
  });

  /// Firestore caps the field at 20 characters (see `firestore.rules`), and a
  /// report that violates the rule is REFUSED — the button would look like it
  /// worked and nothing would arrive.
  test('every issue id fits the field the rules allow', () {
    for (final i in IssueKind.values) {
      expect(i.id.length, lessThanOrEqualTo(20), reason: i.id);
    }
  });
}
