import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/moderation_service.dart';

/// The console reads reports from a phone and from a browser side by side, so
/// the two must produce the SAME text — `lib/errorReport.ts` holds the twin of
/// these rules, with the same cases.
Report _r({
  String kind = 'report',
  String issue = '',
  String song = '',
  String message = '',
  String stack = '',
  String trace = '',
  String url = '',
  String ua = '',
  String deploy = '',
  DateTime? at,
}) =>
    Report(
      id: 'x',
      kind: kind,
      issue: issue,
      song: song,
      message: message,
      stack: stack,
      trace: trace,
      url: url,
      ua: ua,
      deploy: deploy,
      at: at,
    );

void main() {
  group('which kind of report this is', () {
    test('a report about a song is a song report', () {
      expect(_r(issue: 'audio', song: 'Tum Hi Ho (a1)').group, ReportGroup.song);
    });

    test('a report with no song is about the app', () {
      expect(_r(issue: 'app-broken').group, ReportGroup.app);
      expect(_r(issue: 'account', song: '').group, ReportGroup.app);
    });

    test('anything nobody pressed a button for is a crash', () {
      for (final kind in ['error', 'rejection', 'boundary']) {
        expect(_r(kind: kind, song: 'Tum Hi Ho').group, ReportGroup.crash,
            reason: kind);
      }
    });
  });

  group('copying', () {
    test('a report copies as plain text, empty fields left out', () {
      final text = reportText(_r(
        issue: 'audio',
        song: 'Tum Hi Ho (a1)',
        url: '/',
        deploy: 'abc123',
        ua: 'Firefox',
        message: 'no sound',
        at: DateTime.utc(2026, 11, 18, 12),
      ));
      expect(text, startsWith('[song] report · audio · 2026-11-18T12:00:00.000Z'));
      expect(text, contains('song: Tum Hi Ho (a1)'));
      expect(text, contains('no sound'));
      // Nothing was given for these, so nothing is printed for them.
      expect(text, isNot(contains('stack:')));
      expect(text, isNot(contains('trace:')));
    });

    test('a report with nothing in it still reads as something', () {
      final text = reportText(_r(kind: 'error'));
      expect(text, startsWith('[crash] error · just now'));
      expect(text, contains('(no message)'));
    });

    test('a review carries who, when, and the stars', () {
      final text = reviewText(Review(
        id: 'r1',
        message: 'Lovely app',
        rating: 5,
        name: 'Saiyam',
        email: 'someone@example.com',
        at: DateTime.utc(2026, 11, 18, 12),
        hidden: false,
      ));
      expect(text, startsWith('★★★★★ (5/5) · 2026-11-18T12:00:00.000Z'));
      expect(text, contains('from: Saiyam <someone@example.com>'));
      expect(text, endsWith('Lovely app'));
    });

    test('an anonymous review says so rather than printing a blank', () {
      final text = reviewText(Review(
        id: 'r2',
        message: 'ok',
        rating: null,
        name: null,
        email: null,
        at: null,
        hidden: false,
      ));
      expect(text, startsWith('no rating · just now'));
      expect(text, contains('from: not signed in'));
    });
  });
}
