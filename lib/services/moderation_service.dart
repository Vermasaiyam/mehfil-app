import 'package:cloud_firestore/cloud_firestore.dart';

/// WHAT PEOPLE SENT BACK, for the one account that is allowed to read it.
///
/// Two collections, both admin-read and world-write-once:
///   * `feedback` — reviews, with a rating and (if they were signed in) a name.
///   * `errors`   — a song reported, the app reported, or a crash nobody
///                  pressed anything for. Told apart by [ReportGroup].
///
/// The twin is the website's `lib/feedback.ts` + `lib/errors.ts`, and the text
/// builders below are byte-identical to `feedbackText` / `errorText` there, so
/// a report pasted from a phone reads the same as one pasted from a browser.
///
/// NOTHING HERE IS A PERMISSION. `firestore.rules` is the lock: it allows an
/// admin to hide (a `hidden` bool and nothing else) or delete a review, and to
/// delete — never edit — a report. This file only asks.
class Review {
  Review({
    required this.id,
    required this.message,
    required this.rating,
    required this.name,
    required this.email,
    required this.at,
    required this.hidden,
  });

  final String id;
  final String message;
  final int? rating;
  final String? name;
  final String? email;
  final DateTime? at;

  /// Set aside by an admin — dealt with, or not worth keeping in view.
  /// ARCHIVED, NOT CENSORED: nobody but an admin ever reads this collection.
  final bool hidden;

  /// Only [hidden] ever changes, and only an admin can change it — so this is
  /// the one field worth copying over. Everything a person wrote is immutable
  /// here, as it is in the rules.
  Review withHidden(bool value) => Review(
        id: id,
        message: message,
        rating: rating,
        name: name,
        email: email,
        at: at,
        hidden: value,
      );

  static Review from(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    final at = m['at'];
    return Review(
      id: d.id,
      message: m['message'] is String ? m['message'] as String : '',
      rating: m['rating'] is int ? m['rating'] as int : null,
      name: m['name'] is String ? m['name'] as String : null,
      email: m['email'] is String ? m['email'] as String : null,
      at: at is Timestamp ? at.toDate() : null,
      hidden: m['hidden'] == true,
    );
  }
}

/// Which kind of report this is, in the words an admin thinks in.
enum ReportGroup { song, app, crash }

String reportGroupLabel(ReportGroup g) => switch (g) {
      ReportGroup.song => 'song',
      ReportGroup.app => 'app',
      ReportGroup.crash => 'crash',
    };

class Report {
  Report({
    required this.id,
    required this.kind,
    required this.issue,
    required this.song,
    required this.message,
    required this.stack,
    required this.trace,
    required this.url,
    required this.ua,
    required this.deploy,
    required this.at,
  });

  final String id;
  final String kind;
  final String issue;
  final String song;
  final String message;
  final String stack;
  final String trace;
  final String url;
  final String ua;
  final String deploy;
  final DateTime? at;

  /// A report with a song attached is about that song; one without is about
  /// the app; anything that is not a `report` at all is a crash the client
  /// handed us. Mirrors `reportGroup` in the website's lib/errorReport.ts.
  ReportGroup get group {
    if (kind != 'report') return ReportGroup.crash;
    return song.isNotEmpty ? ReportGroup.song : ReportGroup.app;
  }

  static Report from(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    String s(String k) => m[k] is String ? m[k] as String : '';
    final at = m['at'];
    return Report(
      id: d.id,
      kind: s('kind').isEmpty ? 'error' : s('kind'),
      issue: s('issue'),
      song: s('song'),
      message: s('message'),
      stack: s('stack'),
      trace: s('trace'),
      url: s('url'),
      ua: s('ua'),
      deploy: s('deploy'),
      at: at is Timestamp ? at.toDate() : null,
    );
  }
}

/// One review as plain text, for the clipboard. Mirrors `feedbackText`.
String reviewText(Review r) => [
      '${r.rating != null ? '${'★' * r.rating!} (${r.rating}/5)' : 'no rating'} · '
          '${r.at != null ? r.at!.toUtc().toIso8601String() : 'just now'}',
      'from: ${r.name ?? 'not signed in'}${r.email != null ? ' <${r.email}>' : ''}',
      '',
      r.message,
    ].join('\n');

/// One report as plain text, for the clipboard. Mirrors `errorText` — plain
/// text on purpose, because it gets pasted to whoever can fix it, and empty
/// fields are dropped rather than printed as blanks.
String reportText(Report e) => [
      '[${reportGroupLabel(e.group)}] ${e.kind}${e.issue.isNotEmpty ? ' · ${e.issue}' : ''} · '
          '${e.at != null ? e.at!.toUtc().toIso8601String() : 'just now'}',
      if (e.song.isNotEmpty) 'song: ${e.song}',
      if (e.url.isNotEmpty) 'page: ${e.url}',
      if (e.deploy.isNotEmpty) 'build: ${e.deploy}',
      if (e.ua.isNotEmpty) 'browser: ${e.ua}',
      '',
      e.message.isNotEmpty ? e.message : '(no message)',
      if (e.stack.isNotEmpty) '\nstack:\n${e.stack}',
      if (e.trace.isNotEmpty) '\ntrace:\n${e.trace}',
    ].join('\n');

class ModerationService {
  ModerationService._();
  static final ModerationService instance = ModerationService._();

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Newest first, capped: this is a console someone opens, not a feed.
  Future<List<Review>> reviews({int max = 50}) async {
    final snap = await _db
        .collection('feedback')
        .orderBy('at', descending: true)
        .limit(max)
        .get();
    return snap.docs.map(Review.from).toList();
  }

  Future<List<Report>> reports({int max = 50}) async {
    final snap = await _db
        .collection('errors')
        .orderBy('at', descending: true)
        .limit(max)
        .get();
    return snap.docs.map(Report.from).toList();
  }

  /// Hide a review, or bring it back. The rules refuse an update that touches
  /// anything but this flag, so a mistake here cannot rewrite what was said.
  Future<bool> setHidden(String id, bool hidden) =>
      _guard(_db.collection('feedback').doc(id).update({'hidden': hidden}));

  Future<bool> deleteReview(String id) =>
      _guard(_db.collection('feedback').doc(id).delete());

  Future<bool> deleteReport(String id) =>
      _guard(_db.collection('errors').doc(id).delete());

  /// Delete many for good, in batches (a batch holds at most 500 writes).
  /// Returns the ids that actually went, so the list drops exactly those.
  Future<Set<String>> deleteMany(String collection, List<String> ids) async {
    final gone = <String>{};
    try {
      for (var i = 0; i < ids.length; i += 400) {
        final chunk = ids.sublist(i, i + 400 > ids.length ? ids.length : i + 400);
        final batch = _db.batch();
        for (final id in chunk) {
          batch.delete(_db.collection(collection).doc(id));
        }
        await batch.commit();
        gone.addAll(chunk);
      }
    } catch (_) {
      // Whatever committed is in `gone`; the rest stays on the list.
    }
    return gone;
  }

  /// False rather than an exception: every caller is a button, and a button
  /// that throws is worse than one that says it did not work.
  Future<bool> _guard(Future<void> op) async {
    try {
      await op;
      return true;
    } catch (_) {
      return false;
    }
  }
}
