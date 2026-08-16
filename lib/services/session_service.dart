import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

/// Where the listener left off, so reopening the app lands back on the same
/// queue at the same song — the website's resume-on-refresh, for the app.
class Session {
  Session({
    required this.tracks,
    required this.index,
    required this.positionMs,
    required this.sourceInput,
    required this.listTitle,
  });

  final List<Track> tracks;
  final int index;
  final int positionMs;
  final String? sourceInput;
  final String listTitle;

  Map<String, dynamic> toJson() => {
        'index': index,
        'positionMs': positionMs,
        'sourceInput': sourceInput,
        'listTitle': listTitle,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  static Session? fromJson(Map<String, dynamic> j) {
    final tracks = ((j['tracks'] as List?) ?? const [])
        .map((t) => Track.fromJson(t as Map<String, dynamic>))
        .toList();
    if (tracks.isEmpty) return null;
    return Session(
      tracks: tracks,
      index: (j['index'] as int?) ?? 0,
      positionMs: (j['positionMs'] as int?) ?? 0,
      sourceInput: j['sourceInput'] as String?,
      listTitle: (j['listTitle'] as String?) ?? '',
    );
  }
}

class SessionService {
  static const _key = 'mehfil.session.v1';
  static const _cap = 1000; // don't persist an unbounded queue

  Future<void> save(Session s) async {
    final prefs = await SharedPreferences.getInstance();
    final capped = Session(
      tracks: s.tracks.take(_cap).toList(),
      index: s.index,
      positionMs: s.positionMs,
      sourceInput: s.sourceInput,
      listTitle: s.listTitle,
    );
    await prefs.setString(_key, jsonEncode(capped.toJson()));
  }

  Future<Session?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      return Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
