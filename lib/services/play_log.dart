import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One play, the moment a song became what was playing. This is the raw data
/// the all-time [Stats] totals cannot give: WHICH song, WHEN, so Insights can
/// show real per-song play counts, the hours you listen, and your sessions.
///
/// Compact on purpose (`ts/v/t/a`) — this is an append-only log and stays small.
class PlayEvent {
  const PlayEvent(this.ts, this.videoId, this.title, this.artist,
      {this.heardMs, this.lengthMs});
  final int ts; // epoch ms
  final String videoId;
  final String? title;
  final String? artist;

  /// HOW MUCH OF IT WAS ACTUALLY HEARD, and how long it was — filled in when
  /// the song stops being the current one. Without these a song skipped after
  /// three seconds and a song played to the end are the same event, which is
  /// how one bad tap used to steer a week of recommendations. Null on an event
  /// written before this existed, or when the app was killed mid-song: unknown
  /// is not the same as "skipped" (see [TasteProfile]).
  final int? heardMs;
  final int? lengthMs;

  /// A real listen by the usual streaming rule: half a minute, or half the
  /// song, whichever comes first. Null (unknown) is not a listen and not a
  /// skip.
  bool? get listened => heardMs == null
      ? null
      : heardMs! >= 30000 || (lengthMs != null && lengthMs! > 0 && heardMs! * 2 >= lengthMs!);

  /// Left almost at once: under twenty seconds AND under a third of the song.
  /// That is the listener saying no.
  bool get skipped =>
      heardMs != null &&
      heardMs! < 20000 &&
      (lengthMs == null || lengthMs! <= 0 || heardMs! * 3 < lengthMs!);

  PlayEvent withHeard(int heard, int length) => PlayEvent(ts, videoId, title, artist,
      heardMs: heard, lengthMs: length > 0 ? length : null);

  Map<String, dynamic> toJson() => {
        'ts': ts,
        'v': videoId,
        if (title != null) 't': title,
        if (artist != null) 'a': artist,
        if (heardMs != null) 'ms': heardMs,
        if (lengthMs != null) 'd': lengthMs,
      };

  factory PlayEvent.fromJson(Map<String, dynamic> j) => PlayEvent(
        (j['ts'] as num?)?.toInt() ?? 0,
        (j['v'] as String?) ?? '',
        j['t'] as String?,
        j['a'] as String?,
        heardMs: (j['ms'] as num?)?.toInt(),
        lengthMs: (j['d'] as num?)?.toInt(),
      );
}

/// A local, on-device play log. NEVER synced or sent anywhere: it exists only
/// to power Insights on this phone, so there is no per-play Firebase write — the
/// whole point (thousands of users must not each cost thousands of writes).
class PlayLog {
  static const _key = 'mehfil.playlog.v1';

  /// Keep at most this many events, and none older than this — an append-only
  /// log has to be bounded or it grows forever. 90 days covers every range the
  /// UI offers except "all time", where a bounded recent history is honest
  /// enough (and the all-time TOTALS still come from Stats).
  static const _maxEvents = 4000;
  static const _maxAgeMs = 90 * 24 * 60 * 60 * 1000;

  /// Don't log the same song twice inside this window — guards against a reload
  /// or a quick pause/resume counting as two plays.
  static const _dedupeMs = 30 * 1000;

  List<PlayEvent>? _cache;

  Future<List<PlayEvent>> events() async {
    if (_cache != null) return _cache!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return _cache = [];
      final list = (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((m) => PlayEvent.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      return _cache = list;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not read play log: $e');
      return _cache = [];
    }
  }

  /// Record that [videoId] started playing now. Fire-and-forget.
  Future<void> record(String videoId, String? title, String? artist, {int? nowMs}) async {
    if (videoId.isEmpty) return;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final list = await events();
    // Same song within the dedupe window? Not a new play.
    if (list.isNotEmpty) {
      final last = list.last;
      if (last.videoId == videoId && now - last.ts < _dedupeMs) return;
    }
    list.add(PlayEvent(now, videoId, title, artist));
    // Trim by age, then by count (drop the oldest).
    list.removeWhere((e) => now - e.ts > _maxAgeMs);
    if (list.length > _maxEvents) {
      list.removeRange(0, list.length - _maxEvents);
    }
    await _flush(list);
  }

  /// How much of [videoId] was actually heard, written onto the play it
  /// belongs to. Called when the song stops being the current one, so the
  /// event that started as "this began playing" ends up saying whether it was
  /// listened to or walked out on. Only the newest matching play inside the
  /// last six hours is touched — a replay tomorrow is its own event.
  Future<void> noteHeard(String videoId, int heardMs, int lengthMs,
      {int? nowMs}) async {
    if (videoId.isEmpty || heardMs <= 0) return;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final list = await events();
    for (var i = list.length - 1; i >= 0; i--) {
      final e = list[i];
      if (e.videoId != videoId) continue;
      if (now - e.ts > 6 * 60 * 60 * 1000) return; // too old to be this play
      // Keep the furthest point reached: a song left and resumed should not
      // be demoted to the shorter of the two listens.
      final best = (e.heardMs ?? 0) > heardMs ? e.heardMs! : heardMs;
      list[i] = e.withHeard(best, lengthMs > 0 ? lengthMs : (e.lengthMs ?? 0));
      await _flush(list);
      return;
    }
  }

  Future<void> _flush(List<PlayEvent> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not write play log: $e');
    }
  }
}
