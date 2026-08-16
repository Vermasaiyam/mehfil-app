import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'auth_service.dart';
import 'firebase_service.dart';
import 'library_service.dart';
import 'stats_service.dart';

/// Carrying a listener's library between their devices — and between the
/// website and this app, because both speak to the same Firestore.
///
/// Ported from the website's `lib/sync.ts` + `syncPlan.ts` + `syncMerge.ts`,
/// under the same rule: the device is the source of truth for the running
/// session, the account is a replica, and everything here is allowed to fail
/// silently. Writes are the scarce thing (free tier: 20k/day) so a library
/// only goes up when something actually changed.
///
/// One difference from the web: a playlist here also carries its resolved
/// [Track]s locally for offline play, but ONLY metadata is synced (same as the
/// site). A list pulled from another device arrives track-less and is
/// re-imported from its source the moment it is opened.
class SyncService {
  SyncService(this.auth, this.stats, this.library);

  final AuthService auth;
  final StatsService stats;
  final LibraryService library;

  /// Called after a pull rewrites the library, so the UI reloads it.
  void Function()? onLibraryChanged;

  static const _minIntervalMs = 60000;

  String? get _uid => auth.user?.uid;

  CollectionReference<Map<String, dynamic>> _playlists(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('playlists');

  // ── document ids ─────────────────────────────────────────────────────────
  // A list's key is a URL; a Firestore id may not contain '/', '.', '..'.
  static String _toDocId(String key) =>
      Uri.encodeComponent(key).replaceAll('.', '%2E');
  static String _fromDocId(String id) => Uri.decodeComponent(id);

  // ── what we last sent up, per account, kept on the device ──────────────────
  String _pushedKey(String uid) => 'mehfil.pushed.$uid';

  Future<_Pushed> _readPushed(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pushedKey(uid));
      if (raw == null) return _Pushed.empty();
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return _Pushed(
        lists: Map<String, String>.from(j['lists'] as Map? ?? {}),
        totals: j['totals'] as String? ?? '',
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return _Pushed.empty();
    }
  }

  Future<void> _writePushed(String uid, _Pushed p) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pushedKey(uid),
          jsonEncode({'lists': p.lists, 'totals': p.totals, 'at': p.at}));
    } catch (_) {/* worst case: re-send next time, never lost data */}
  }

  Future<void> _clearPushed(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pushedKey(uid));
    } catch (_) {}
  }

  // ── fingerprints (only send what changed) ──────────────────────────────────
  static String _fingerprint(SavedList e) => [
        e.title,
        e.name ?? '',
        e.count,
        e.playedAt ?? 0,
        e.plays ?? 0,
        e.pinned ? 1 : 0,
        e.source ?? '',
        '', // seed — unused in the app
      ].join();

  static String _fingerprintTotals(Stats t) =>
      [t.songs, t.seconds, t.days, t.lastDay].join();

  Map<String, dynamic> _toDoc(SavedList e) => {
        'list': e.id,
        'title': e.title,
        if (e.name != null) 'name': e.name,
        'count': e.count,
        'savedAt': e.savedAt,
        if (e.playedAt != null) 'playedAt': e.playedAt,
        if (e.plays != null) 'plays': e.plays,
        if (e.pinned) 'pinned': true,
        if (e.source != null) 'source': e.source,
      };

  SavedList _fromDoc(String id, Map<String, dynamic> d) => SavedList(
        id: _fromDocId(id),
        title: d['title'] as String? ?? 'Playlist',
        tracks: const <Track>[], // metadata only; re-imported on open
        savedAt: (d['savedAt'] as num?)?.toInt() ?? 0,
        name: d['name'] as String?,
        playedAt: (d['playedAt'] as num?)?.toInt(),
        plays: (d['plays'] as num?)?.toInt(),
        source: d['source'] as String?,
        pinned: d['pinned'] == true,
        count: (d['count'] as num?)?.toInt() ?? 0,
      );

  // ── push ────────────────────────────────────────────────────────────────
  /// Send what changed. Run once on sign-in (force) and on going to background.
  Future<int> pushEverything({bool force = false}) async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return 0;

    final lib = await library.load();
    final totals = await stats.read();
    final pushed = await _readPushed(uid);
    final now = DateTime.now().millisecondsSinceEpoch;

    final next = _Pushed(lists: {}, totals: pushed.totals, at: pushed.at);
    final changed = <SavedList>[];
    for (final e in lib) {
      final print = _fingerprint(e);
      next.lists[e.id] = print;
      if (pushed.lists[e.id] != print) changed.add(e);
    }
    final totalsPrint = _fingerprintTotals(totals);
    final totalsChanged = totalsPrint != pushed.totals;
    next.totals = totalsPrint;

    final nothingChanged = changed.isEmpty && !totalsChanged;
    final tooSoon = !force && now - pushed.at < _minIntervalMs;
    if (nothingChanged || tooSoon) return 0;

    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      if (totalsChanged) {
        batch.set(
          db.collection('users').doc(uid),
          {
            'profile': {
              'name': auth.user?.name ?? '',
              'email': auth.user?.email ?? '',
              'lastSeenAt': FieldValue.serverTimestamp(),
            },
            'totals': totals.toJson(),
          },
          SetOptions(merge: true),
        );
      }
      for (final e in changed) {
        batch.set(_playlists(uid).doc(_toDocId(e.id)), _toDoc(e),
            SetOptions(merge: true));
      }
      await batch.commit();
      // Only after it landed — recording first would leave a failed write
      // un-retried and the account silently behind.
      await _writePushed(uid, next.copyAt(now));
      return changed.length + (totalsChanged ? 1 : 0);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not send library to account: $e');
      return 0;
    }
  }

  // ── pull ────────────────────────────────────────────────────────────────
  /// Read the account back and fold it into the device. Once per session.
  Future<int?> pullEverything() async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return null;
    try {
      final db = FirebaseFirestore.instance;
      final userSnap = await db.collection('users').doc(uid).get();
      final listSnap = await _playlists(uid).get();

      final remote = listSnap.docs.map((d) => _fromDoc(d.id, d.data())).toList();
      final local = await library.load();
      final pushed = await _readPushed(uid);
      final now = DateTime.now().millisecondsSinceEpoch;

      // THE ACCOUNT IS THE TRUTH — but only the first time it speaks on a
      // device. Later loads merge, so a list opened-then-closed before its push
      // is not deleted by the next pull.
      final firstContact = pushed.at == 0;
      var merged = firstContact && remote.isNotEmpty
          ? remote
          : mergeLibraries(local, remote);

      // Graft locally-held tracks back onto merged entries so offline play
      // survives a metadata-only merge.
      final localById = {for (final e in local) e.id: e};
      merged = [
        for (final e in merged)
          e.tracks.isEmpty && (localById[e.id]?.tracks.isNotEmpty ?? false)
              ? e.copyWith(tracks: localById[e.id]!.tracks)
              : e
      ];

      await library.replaceAll(merged);
      onLibraryChanged?.call();

      // What came back IS what the database holds — record it, or the next
      // merge looks like dozens of local changes and re-sends everything.
      await _writePushed(uid, _Pushed(
        lists: {for (final e in remote) e.id: _fingerprint(e)},
        totals: pushed.totals,
        at: now,
      ));

      final remoteTotals = userSnap.data()?['totals'];
      if (remoteTotals is Map) {
        await stats.replace(mergeTotals(
            await stats.read(), Stats.fromJson(Map<String, dynamic>.from(remoteTotals))));
      }
      return remote.length;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not read account: $e');
      return null;
    }
  }

  /// Everything on sign-in: read first (so the account can win), then push.
  Future<int> syncOnSignIn() async {
    final pulled = await pullEverything();
    await pushEverything(force: true);
    return pulled ?? 0;
  }

  /// Signing out clears the device copy — otherwise the next person on this
  /// phone inherits the last one's library and history.
  Future<void> clearLocalAfterSignOut(String uid) async {
    await library.replaceAll(const []);
    await stats.clear();
    await _clearPushed(uid);
    onLibraryChanged?.call();
  }

  // ── merge (no Firebase; the part that can lose data, so it is the tested part)
  static List<SavedList> mergeLibraries(List<SavedList> local, List<SavedList> remote) {
    final byKey = <String, SavedList>{};
    for (final entry in [...remote, ...local]) {
      final before = byKey[entry.id];
      if (before == null) {
        byKey[entry.id] = entry;
        continue;
      }
      final newer = (entry.playedAt ?? entry.savedAt) >= (before.playedAt ?? before.savedAt)
          ? entry
          : before;
      final older = identical(newer, entry) ? before : entry;
      byKey[entry.id] = SavedList(
        id: newer.id,
        title: newer.title,
        artUrl: newer.artUrl ?? older.artUrl,
        // Keep whichever copy actually has tracks (the local one, usually).
        tracks: newer.tracks.isNotEmpty ? newer.tracks : older.tracks,
        savedAt: [newer.savedAt, older.savedAt].where((v) => v > 0).fold<int>(
            newer.savedAt, (a, b) => a < b ? a : b),
        name: newer.name ?? older.name, // a typed name is never dropped
        playedAt: newer.playedAt ?? older.playedAt,
        plays: [newer.plays ?? 0, older.plays ?? 0].reduce((a, b) => a > b ? a : b),
        source: newer.source ?? older.source,
        pinned: newer.pinned || older.pinned,
        count: newer.count > 0 ? newer.count : older.count,
      );
    }
    return byKey.values.toList();
  }

  static Stats mergeTotals(Stats local, Stats remote) => Stats(
        songs: local.songs > remote.songs ? local.songs : remote.songs,
        seconds: local.seconds > remote.seconds ? local.seconds : remote.seconds,
        days: local.days > remote.days ? local.days : remote.days,
        lastDay: local.lastDay.compareTo(remote.lastDay) > 0 ? local.lastDay : remote.lastDay,
        lastSong: local.lastSong.isNotEmpty ? local.lastSong : remote.lastSong,
        since: [local.since, remote.since].where((v) => v > 0).fold<int>(
            local.since == 0 ? remote.since : local.since, (a, b) => a < b ? a : b),
      );
}

class _Pushed {
  _Pushed({required this.lists, required this.totals, required this.at});
  _Pushed.empty()
      : lists = {},
        totals = '',
        at = 0;

  final Map<String, String> lists;
  String totals;
  int at;

  _Pushed copyAt(int now) => _Pushed(lists: lists, totals: totals, at: now);
}
