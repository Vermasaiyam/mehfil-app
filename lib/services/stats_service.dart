import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Your listening, counted on your own device. The website's `lib/stats.ts`.
///
/// These are yours: they live on the phone, and when you sign in they ride
/// along to your account (as totals) so a second device shows the true figure.
/// Nothing global is invented.
class Stats {
  const Stats({
    this.songs = 0,
    this.seconds = 0,
    this.days = 0,
    this.lastDay = '',
    this.lastSong = '',
    this.since = 0,
  });

  final int songs;
  final int seconds;
  final int days;
  final String lastDay;
  final String lastSong;
  final int since;

  Stats copyWith({
    int? songs,
    int? seconds,
    int? days,
    String? lastDay,
    String? lastSong,
    int? since,
  }) =>
      Stats(
        songs: songs ?? this.songs,
        seconds: seconds ?? this.seconds,
        days: days ?? this.days,
        lastDay: lastDay ?? this.lastDay,
        lastSong: lastSong ?? this.lastSong,
        since: since ?? this.since,
      );

  Map<String, dynamic> toJson() => {
        'songs': songs,
        'seconds': seconds,
        'days': days,
        'lastDay': lastDay,
        'lastSong': lastSong,
        'since': since,
      };

  factory Stats.fromJson(Map<String, dynamic> j) => Stats(
        songs: (j['songs'] as num?)?.toInt() ?? 0,
        seconds: (j['seconds'] as num?)?.toInt() ?? 0,
        days: (j['days'] as num?)?.toInt() ?? 0,
        lastDay: j['lastDay'] as String? ?? '',
        lastSong: j['lastSong'] as String? ?? '',
        since: (j['since'] as num?)?.toInt() ?? 0,
      );
}

class StatsService extends ChangeNotifier {
  static const _key = 'mehfil.stats.v1';

  Stats _stats = const Stats();
  Stats get stats => _stats;

  Future<void> load() async {
    _stats = await read();
    notifyListeners();
  }

  Future<Stats> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return const Stats();
      return Stats.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const Stats();
    }
  }

  Future<void> _write(Stats s) async {
    _stats = s;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(s.toJson()));
    } catch (_) {/* private mode / full quota — counting is the least of it */}
  }

  static String _today(DateTime now) =>
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

  /// Adds listening time and rolls the day counter over at local midnight.
  Future<void> addSeconds(int seconds) async {
    if (seconds <= 0) return;
    final now = DateTime.now();
    final day = _today(now);
    final s = _stats;
    await _write(s.copyWith(
      seconds: s.seconds + seconds,
      since: s.since == 0 ? now.millisecondsSinceEpoch : s.since,
      days: day == s.lastDay ? s.days : s.days + 1,
      lastDay: day,
    ));
  }

  /// One more song, once it has played long enough. Ignores the one already
  /// counted so a reopen at the same track does not count twice.
  Future<void> addSong(String id) async {
    if (id.isEmpty || id == _stats.lastSong) return;
    await _write(_stats.copyWith(songs: _stats.songs + 1, lastSong: id));
  }

  /// Used by sync to fold an account's (possibly larger) totals back in.
  Future<void> replace(Stats s) => _write(s);

  Future<void> clear() => _write(const Stats());

  /// "3 hours 12 minutes", "12 minutes", "under a minute".
  static String humanTime(int seconds) {
    if (seconds < 60) return 'under a minute';
    final mins = seconds ~/ 60;
    if (mins < 60) return '$mins minute${mins == 1 ? '' : 's'}';
    final hours = mins ~/ 60;
    final rest = mins % 60;
    final h = '$hours hour${hours == 1 ? '' : 's'}';
    return rest == 0 ? h : '$h $rest minute${rest == 1 ? '' : 's'}';
  }
}
