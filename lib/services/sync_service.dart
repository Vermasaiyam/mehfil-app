import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'auth_service.dart';
import 'device_id.dart';
import 'firebase_service.dart';
import 'blocklist_service.dart';
import 'insights.dart' show DeviceBaseline, DeviceStatsDoc, mergeDeviceStats;
import 'library_service.dart';
import 'own_lists.dart';
import 'play_log.dart';
import 'songs_service.dart';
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
  SyncService(this.auth, this.stats, this.library, this.songs, this.playLog);

  final AuthService auth;
  final StatsService stats;
  final LibraryService library;
  final SongsService songs;
  final PlayLog playLog;

  /// Called after a pull rewrites the library, so the UI reloads it.
  void Function()? onLibraryChanged;

  /// Asked ONCE, on the first sign-in on this device, when BOTH the phone and
  /// the account already hold playlists — the app cannot know which the listener
  /// means to keep, so it asks. Returns null → treated as [MergeChoice.merge].
  /// (deviceCount, accountCount) let the dialog say how much is on each side.
  Future<MergeChoice?> Function(int deviceCount, int accountCount)? askMergeChoice;

  static const _minIntervalMs = 60000;
  static const _dailyKey = 'mehfil.dailySync';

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
        // Only a list the listener BUILT carries its songs to the account, and
        // only for those do the songs have to be part of what decides whether
        // to upload — otherwise an added song would never reach it.
        e.isOwn ? hashTracks(e.tracks) : '',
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
        /**
         * Only a playlist the listener built sends its songs.
         *
         * Every other kind is a reference to something that lives elsewhere and
         * is re-read from its id when it opens, so uploading a thousand of its
         * titles would be a large document rewritten on every play for nothing.
         * This kind has no source to re-read — the songs ARE the list.
         */
        if (e.isOwn) 'tracks': e.tracks.map((t) => t.toJson()).toList(),
      };

  SavedList _fromDoc(String id, Map<String, dynamic> d) => SavedList(
        id: _fromDocId(id),
        title: d['title'] as String? ?? 'Playlist',
        // Metadata only for every kind that can be re-imported from its id.
        // A playlist the listener built cannot be, so its songs come back too.
        tracks: ((d['tracks'] as List?) ?? const [])
            .map((t) => Track.fromJson(Map<String, dynamic>.from(t as Map)))
            .toList(),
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
    // Lists the listener explicitly deleted (tombstones) get removed from the
    // account too. Without this the server keeps the doc and the next pull
    // merges it straight back — the delete-then-resync-then-relogin bug. Only
    // tombstoned ids are deleted, and only while they are genuinely gone from
    // the library: a cap-trim never tombstones (so another device's list is
    // never erased), and re-saving the same id cancels its pending delete.
    final tombstones = await library.deletedIds();
    final removed = tombstones.where((id) => !next.lists.containsKey(id)).toList();
    final totalsPrint = _fingerprintTotals(totals);
    final totalsChanged = totalsPrint != pushed.totals;
    next.totals = totalsPrint;

    final nothingChanged = changed.isEmpty && removed.isEmpty && !totalsChanged;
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
      for (final id in removed) {
        batch.delete(_playlists(uid).doc(_toDocId(id)));
      }
      await batch.commit();
      // Only after it landed — recording first would leave a failed write
      // un-retried and the account silently behind.
      await _writePushed(uid, next.copyAt(now));
      if (removed.isNotEmpty) await library.clearDeleted(removed);
      return changed.length + removed.length + (totalsChanged ? 1 : 0);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not send library to account: $e');
      return 0;
    }
  }

  // ── songs (history + liked) ─────────────────────────────────────────────────
  // Both live in ONE document, so the whole personal-song store is a single
  // read and a single write — the "same sync rule" as the library, kept cheap.
  DocumentReference<Map<String, dynamic>> _songsDoc(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('data').doc('songs');

  String _songsKey(String uid) => 'mehfil.songs.pushed.$uid';

  static String _songsFingerprint(List<SongEntry> all) {
    // likedAt is a SIGNED timestamp now (+liked / −unliked), so the summary must
    // move when a like flips to an unlike: `likedNow` (positive only) drops, and
    // `lMax` tracks the largest MAGNITUDE so a fresh −unlike bumps it. Without
    // this an unlike left the fingerprint unchanged and never synced.
    var played = 0, likedNow = 0, withLike = 0, pMax = 0, lMax = 0;
    // Removal tombstones move the summary too, so removing a song from history
    // triggers a push instead of being skipped as "unchanged".
    var removed = 0, rMax = 0;
    for (final e in all) {
      if (e.playedAt != null) {
        played++;
        if (e.playedAt! > pMax) pMax = e.playedAt!;
      }
      if (e.likedAt != null) {
        withLike++;
        if (e.likedAt! > 0) likedNow++;
        final mag = e.likedAt!.abs();
        if (mag > lMax) lMax = mag;
      }
      if (e.removedAt != null) {
        removed++;
        if (e.removedAt! > rMax) rMax = e.removedAt!;
      }
    }
    return '$played.$likedNow.$withLike.$pMax.$lMax.$removed.$rMax';
  }

  /// An exact, per-song signature keyed by id — every field that lands in the
  /// account doc. Unlike [_songsFingerprint] (a lossy summary used to decide
  /// whether local moved), this is compared against what the account actually
  /// holds to decide whether a write is even needed, so it can never mask a real
  /// difference.
  static Map<String, String> _songSig(List<SongEntry> xs) => {
        for (final e in xs)
          e.videoId:
              '${e.playedAt}|${e.likedAt}|${e.removedAt}|${e.title}|${e.artist}|${e.artUrl}',
      };

  /// Send history + liked up, but only when they actually changed. Returns true
  /// if it wrote. Identical data is never rewritten — even under [force] — so
  /// re-syncing an already-synced profile issues no write. ([force] is kept for
  /// call-site symmetry with [pushEverything]; songs have no throttle to skip.)
  Future<bool> pushSongs({bool force = false}) async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return false;
    // The blocklist rides in this same document, so its state is part of the
    // "has anything changed?" question. Without it a block made with no song
    // played since would never reach the account.
    final blocks = BlocklistService.instance;
    final print = '${_songsFingerprint(await songs.all())}|'
        '${BlocklistService.blockedSignature(blocks.wire().songs, blocks.wire().artists)}';
    try {
      final prefs = await SharedPreferences.getInstance();
      // `force` (Sync-all, sign-in, sign-out) ALWAYS runs the read-merge-write,
      // never trusting the fingerprint. An unlike must reconcile with the account
      // even in the rare case its summary collides with the old liked state —
      // otherwise a forced sync could skip and let a stale like survive.
      if (!force && prefs.getString(_songsKey(uid)) == print) return false; // unchanged
      // READ-MERGE-WRITE, never a blind overwrite. Another device may have
      // written a like/unlike we have not pulled yet; writing our local set
      // straight over the top would resurrect a song it just removed — the
      // "unliked song comes back after sync" bug. Fold the remote in first (same
      // rule as pullSongs), so the newest action on either device wins whoever
      // writes last.
      final snap = await _songsDoc(uid).get();
      final data = snap.data();
      final raw = data?['entries'];
      final serverEntries = raw is List
          ? raw
              .whereType<Map>()
              .map((m) => SongEntry.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : <SongEntry>[];
      if (serverEntries.isNotEmpty) await songs.merge(serverEntries);
      // Same read-merge-write for the blocklist, same reason: another device
      // may have lifted a block we have not pulled, and writing ours over the
      // top would put it straight back.
      final serverBlocked = data?['blocked'];
      final serverBlockedSongs =
          serverBlocked is Map ? serverBlocked['songs'] : null;
      final serverBlockedArtists =
          serverBlocked is Map ? serverBlocked['artists'] : null;
      await blocks.mergeRemote(serverBlockedSongs, serverBlockedArtists);
      final merged = await songs.all();
      final mergedBlocks = blocks.wire();
      // The merge above still ran (a forced sync always pulls), but if the result
      // is exactly what the account already holds, there is nothing to send —
      // skip the write so a relaunch that only re-syncs doesn't rewrite an
      // identical doc. This is an exact per-song comparison, not the lossy
      // fingerprint, so it can never skip a real change (a stale like can't
      // survive on the account).
      final mergedPrint = '${_songsFingerprint(merged)}|'
          '${BlocklistService.blockedSignature(mergedBlocks.songs, mergedBlocks.artists)}';
      if (mapEquals(_songSig(merged), _songSig(serverEntries)) &&
          BlocklistService.blockedSignature(
                  mergedBlocks.songs, mergedBlocks.artists) ==
              BlocklistService.blockedSignature(
                  serverBlockedSongs, serverBlockedArtists)) {
        await prefs.setString(_songsKey(uid), mergedPrint);
        return false;
      }
      await _songsDoc(uid).set({
        'entries': merged.map((e) => e.toJson()).toList(),
        'blocked': {
          'songs': mergedBlocks.songs,
          'artists': mergedBlocks.artists,
        },
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await prefs.setString(_songsKey(uid), mergedPrint);
      return true;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not send songs to account: $e');
      return false;
    }
  }

  /// Read the account's songs and fold them into this device (pure union).
  Future<void> pullSongs() async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return;
    try {
      final snap = await _songsDoc(uid).get();
      final data = snap.data();
      // The blocklist is in the same document and is pulled first: it costs
      // nothing extra, and a song that is blocked on the account should be
      // blocked here before it can be picked to play.
      final blocked = data?['blocked'];
      if (blocked is Map) {
        await BlocklistService.instance
            .mergeRemote(blocked['songs'], blocked['artists']);
      }
      final raw = data?['entries'];
      if (raw is! List) return;
      final remote = raw
          .whereType<Map>()
          .map((m) => SongEntry.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      await songs.merge(remote);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not read account songs: $e');
    }
  }

  /// The "Sync all to profile" button: a full, forced reconcile both ways.
  /// Returns how many writes it actually made — 0 when the profile was already
  /// fully synced (nothing to send, so no write goes) — or -1 when there's no
  /// account to sync with. Pulls are reads and don't count.
  Future<int> syncNow() async {
    if (!FirebaseService.enabled || _uid == null) return -1;
    final wroteLists = await pushEverything(force: true); // 0 when unchanged
    final wroteSongs = await pushSongs(force: true) ? 1 : 0;
    await pushDeviceStats(force: true);
    await pullEverything();
    await pullSongs();
    return wroteLists + wroteSongs;
  }

  // ── reading the account ────────────────────────────────────────────────────
  /// One read of what the account holds. Returns null on error (offline etc.).
  Future<({List<SavedList> lists, Stats? totals})?> _fetchRemote() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final db = FirebaseFirestore.instance;
      final userSnap = await db.collection('users').doc(uid).get();
      final listSnap = await _playlists(uid).get();
      final lists = listSnap.docs.map((d) => _fromDoc(d.id, d.data())).toList();
      final t = userSnap.data()?['totals'];
      final totals = t is Map ? Stats.fromJson(Map<String, dynamic>.from(t)) : null;
      return (lists: lists, totals: totals);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not read account: $e');
      return null;
    }
  }

  /// Keep locally-held tracks on metadata-only entries, so offline play survives
  /// a merge or an adopt (remote entries arrive track-less).
  List<SavedList> _graft(List<SavedList> lists, List<SavedList> local) {
    final byId = {for (final e in local) e.id: e};
    return [
      for (final e in lists)
        e.tracks.isEmpty && (byId[e.id]?.tracks.isNotEmpty ?? false)
            ? e.copyWith(tracks: byId[e.id]!.tracks)
            : e
    ];
  }

  /// Record "this is exactly what the database holds", so the next push does not
  /// mistake a freshly-pulled library for dozens of local changes.
  Future<void> _recordPushed(String uid, List<SavedList> remote, {String? totals}) async {
    final prev = await _readPushed(uid);
    await _writePushed(uid, _Pushed(
      lists: {for (final e in remote) e.id: _fingerprint(e)},
      totals: totals ?? prev.totals,
      at: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  /// Totals are NO LONGER folded into local. Local stays this device's own
  /// count; the account-wide figure is the frozen baseline plus every device's
  /// slot (see [fetchCombinedInsights]). Folding the account max back into local
  /// here is exactly what would inflate this device's delta and double-count on
  /// the next push, so it is deliberately a no-op — left in place so the
  /// pull/merge/adopt call sites stay untouched.
  Future<void> _adoptTotals(Stats? remote) async {}

  // ── per-device listening totals + play log (combined across a listener's
  //    devices; see services/insights mergeDeviceStats for the model) ─────────
  static String _deviceBaseKey(String uid) => 'mehfil.deviceBase.$uid';
  static String _deviceStatsPushedKey(String uid) => 'mehfil.deviceStats.pushed.$uid';
  static String _baselineDoneKey(String uid) => 'mehfil.deviceBase.frozen.$uid';

  CollectionReference<Map<String, dynamic>> _devices(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('devices');

  /// This device's own totals at the moment it began per-device counting, frozen
  /// once. Its delta since (current stats minus this) is what the device adds on
  /// top of the baseline — so the shared history the baseline already holds is
  /// never counted twice.
  Future<({int seconds, int songs})> _readDeviceBase(String uid, Stats now) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deviceBaseKey(uid));
    if (raw != null) {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return (seconds: (j['seconds'] as num?)?.toInt() ?? 0, songs: (j['songs'] as num?)?.toInt() ?? 0);
    }
    await prefs.setString(_deviceBaseKey(uid), jsonEncode({'seconds': now.seconds, 'songs': now.songs}));
    return (seconds: now.seconds, songs: now.songs);
  }

  /// The account's historical floor, frozen ONCE (guarded on the field being
  /// absent, so the first device writes it and no other overwrites it). See
  /// [DeviceBaseline] for why summing device deltas onto it never double-counts.
  Future<void> _ensureBaseline(String uid, Stats local) async {
    // ONCE PER ACCOUNT PER INSTALL, NOT ONCE PER PUSH.
    //
    // The baseline is frozen on the server the first time any device writes it
    // and is immutable afterwards, so a device that has seen it done has
    // nothing left to ask. This used to run its transaction on EVERY push: a
    // round trip and a write-contention point per push for an answer that
    // could not change, and the repeated exposure is what turned one race in
    // cloud_firestore into two different crashes. Both are the same moment —
    // the native transaction is already over when the Dart handler asks it to
    // read — seen from either side of the boundary:
    //
    //  * Dart: `completer.completeError(error, stack)` on a completer native
    //    has already completed ("Bad state: Future already completed",
    //    method_channel_firestore.dart:290, no isCompleted guard). Survivable.
    //  * Java: `Transaction.ensureCommitNotCalled` hard-asserts on a
    //    background thread ("A transaction object cannot be used after its
    //    update callback has been invoked", Transaction.java:252). That one
    //    takes the process with it — no zone, no triage, nothing to catch.
    //
    // So the transaction now runs as rarely as it possibly can: never again
    // once this install has seen it done, and never at all unless a SERVER
    // read says the baseline is genuinely missing.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_baselineDoneKey(uid)) == true) return;
    final db = FirebaseFirestore.instance;
    final ref = db.collection('users').doc(uid);
    // ONE SERVER READ FIRST, WHICH ANSWERS TWO QUESTIONS AT ONCE.
    //
    // Is the baseline already there (the usual case for any device after the
    // first)? Then there is nothing to freeze and no transaction to run.
    //
    // And can we reach Firestore AT ALL? `Source.server` refuses to answer
    // from the phone's cache, so a failure here means the server is out of
    // reach — which is exactly the state the crashed sessions were in, one of
    // them with every DNS lookup in its breadcrumbs failing. Starting a
    // transaction we cannot finish is what loses the race; leaving the flag
    // unset simply tries again on the next push.
    try {
      final snap = await ref
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 15));
      if (snap.data()?['baseline'] is Map) {
        await prefs.setBool(_baselineDoneKey(uid), true);
        return;
      }
    } catch (_) {
      return;
    }
    // A TRANSACTION, not read-then-set: the "frozen once" guarantee is the whole
    // point of the baseline, and a plain get()+set let two devices first-pushing
    // at the same instant both see "no baseline" and both write — the later one
    // wins and its (smaller) totals become the floor, permanently undercounting
    // the account. The transaction re-runs on conflict, so the second device
    // sees the first's baseline and keeps it.
    await db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final b = snap.data()?['baseline'];
      if (b is Map) return DeviceBaseline.fromJson(Map<String, dynamic>.from(b));

      final t = snap.data()?['totals'];
      final totals = t is Map ? Stats.fromJson(Map<String, dynamic>.from(t)) : const Stats();
      final since = [local.since, totals.since].where((v) => v > 0).fold<int>(
          1 << 62, (a, v) => v < a ? v : a);
      final baseline = DeviceBaseline(
        seconds: local.seconds > totals.seconds ? local.seconds : totals.seconds,
        songs: local.songs > totals.songs ? local.songs : totals.songs,
        days: local.days > totals.days ? local.days : totals.days,
        since: since == 1 << 62 ? 0 : since,
        migratedAt: DateTime.now().millisecondsSinceEpoch,
      );
      tx.set(ref, {'baseline': baseline.toJson()}, SetOptions(merge: true));
      return baseline;
    });
    // Only after it actually landed: a throw here leaves the flag unset and
    // the next push tries again, exactly as before.
    await prefs.setBool(_baselineDoneKey(uid), true);
  }

  String _deviceFingerprint(
          int dSeconds, int dSongs, List<PlayEvent> events, String appTag) =>
      '$dSeconds:$dSongs:${events.length}:${events.isEmpty ? 0 : events.last.ts}:$appTag';

  /// Send THIS device's listening — its delta since the baseline, plus its
  /// capped play log — to its own slot. One write, on the same cadence as songs,
  /// never per play. Skips itself whenever nothing changed — the fingerprint now
  /// covers the app version, so even a forced launch is a no-op unless the delta,
  /// the log, or the installed version actually moved. [force] is kept for call-
  /// site symmetry with the other pushers.
  Future<bool> pushDeviceStats({bool force = false}) async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return false;
    try {
      final s = await stats.read();
      final base = await _readDeviceBase(uid, s);
      final events = await playLog.events();
      final dSeconds = (s.seconds - base.seconds) > 0 ? s.seconds - base.seconds : 0;
      final dSongs = (s.songs - base.songs) > 0 ? s.songs - base.songs : 0;
      // Version/build are part of the fingerprint so an app update still forces a
      // write (to re-stamp the version), but an unchanged relaunch does not — even
      // under `force`. Without the version in the print, forcing on every launch
      // rewrote this device's slot with identical data.
      final pkg = await PackageInfo.fromPlatform();
      final print = _deviceFingerprint(
          dSeconds, dSongs, events, '${pkg.version}+${pkg.buildNumber}');
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_deviceStatsPushedKey(uid)) == print) return false;

      // THE WRITE MUST REACH THE SERVER, NOT JUST THE PHONE'S OWN CACHE.
      //
      // Firestore keeps working offline: a set() is applied to the local cache
      // at once and queued for the server, and a get() answers from that cache
      // when the server cannot be reached. So a phone whose connection to
      // Firestore is broken for weeks looks perfectly synced to itself — its
      // Insights show the account WITH its own unsent listening — while the
      // account never hears a word. Uninstalling then throws the queue away,
      // and the listening with it (a listener saw 29 hours become 6 this way).
      //
      // Two guards. First, if earlier writes are still waiting for the server,
      // do not stack another copy of this (large) document behind them; note
      // the backlog instead, so the account sheet can warn. Second, count a
      // push as done only once the server has acknowledged it — a write still
      // in the queue after the timeout leaves the fingerprint unrecorded, so
      // it is retried, and marks the backlog.
      final db = FirebaseFirestore.instance;
      try {
        await db.waitForPendingWrites().timeout(const Duration(seconds: 10));
      } on TimeoutException {
        await _noteBacklog(uid, true);
        return false;
      }
      await _ensureBaseline(uid, s);
      await _devices(uid).doc(await DeviceId.get()).set({
        'dSeconds': dSeconds,
        'dSongs': dSongs,
        if (s.since > 0) 'since': s.since,
        'events': events.map((e) => e.toJson()).toList(),
        'platform': Platform.operatingSystem,
        'version': pkg.version,
        'build': pkg.buildNumber,
        'updatedAt': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 30));
      await prefs.setString(_deviceStatsPushedKey(uid), print);
      await prefs.setInt(_lastAckKey(uid), DateTime.now().millisecondsSinceEpoch);
      await _noteBacklog(uid, false);
      return true;
    } on TimeoutException {
      // Queued on the phone, not yet on the server. It may still land; the
      // fingerprint stays unrecorded so the next push tries again.
      await _noteBacklog(uid, true);
      return false;
    } catch (e) {
      if (kDebugMode) debugPrint("Mehfil: could not send this device's listening: $e");
      return false;
    }
  }

  // ── sync health: has this phone's listening actually reached the account? ──
  static String _lastAckKey(String uid) => 'mehfil.deviceStats.ackAt.$uid';
  static String _backlogKey(String uid) => 'mehfil.deviceStats.backlog.$uid';

  Future<void> _noteBacklog(String uid, bool stuck) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (stuck) {
        if (!prefs.containsKey(_backlogKey(uid))) {
          await prefs.setInt(_backlogKey(uid), DateTime.now().millisecondsSinceEpoch);
        }
      } else {
        await prefs.remove(_backlogKey(uid));
      }
    } catch (_) {}
  }

  /// When the server last acknowledged this phone's listening, and — if writes
  /// have been stuck in the phone's queue — since when. Null ack = never yet on
  /// this install. The account sheet shows this, so nobody uninstalls a phone
  /// whose listening has not left it.
  Future<({DateTime? ackAt, DateTime? stuckSince})> syncHealth() async {
    final uid = _uid;
    if (uid == null) return (ackAt: null, stuckSince: null);
    try {
      final prefs = await SharedPreferences.getInstance();
      final ack = prefs.getInt(_lastAckKey(uid));
      final stuck = prefs.getInt(_backlogKey(uid));
      return (
        ackAt: ack == null ? null : DateTime.fromMillisecondsSinceEpoch(ack),
        stuckSince: stuck == null ? null : DateTime.fromMillisecondsSinceEpoch(stuck),
      );
    } catch (_) {
      return (ackAt: null, stuckSince: null);
    }
  }

  /// The account's combined listening + unioned play log, across every device.
  /// Insights and the Recap use this when signed in; a guest, or a read that
  /// fails offline, returns null and the caller falls back to this device's own.
  Future<({Stats stats, List<PlayEvent> events})?> fetchCombinedInsights() async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return null;
    try {
      final db = FirebaseFirestore.instance;
      // THE SERVER'S ANSWER, when it can be had. A plain get() falls back to the
      // phone's cache without saying so — and the cache includes this phone's
      // own UNSENT writes, so a phone cut off from Firestore would show an
      // account total the account had never received (see pushDeviceStats).
      // Ask the server first; only when it is unreachable read the cache, and
      // let the caller fall back to this device's own figures when even that
      // fails. What shows is then the truth when online, and clearly local
      // when not.
      DocumentSnapshot<Map<String, dynamic>> userSnap;
      QuerySnapshot<Map<String, dynamic>> devSnap;
      try {
        const server = GetOptions(source: Source.server);
        userSnap = await db.collection('users').doc(uid).get(server).timeout(const Duration(seconds: 12));
        devSnap = await _devices(uid).get(server).timeout(const Duration(seconds: 12));
      } catch (_) {
        const cache = GetOptions(source: Source.cache);
        userSnap = await db.collection('users').doc(uid).get(cache);
        devSnap = await _devices(uid).get(cache);
      }
      final b = userSnap.data()?['baseline'];
      final DeviceBaseline baseline;
      if (b is Map) {
        baseline = DeviceBaseline.fromJson(Map<String, dynamic>.from(b));
      } else {
        // No baseline yet (the first push on any device writes it) — fall back to
        // the account totals so a figure still shows meanwhile.
        final t = userSnap.data()?['totals'];
        final totals = t is Map ? Stats.fromJson(Map<String, dynamic>.from(t)) : const Stats();
        baseline = DeviceBaseline(
          seconds: totals.seconds,
          songs: totals.songs,
          days: totals.days,
          since: totals.since,
          migratedAt: DateTime.now().millisecondsSinceEpoch,
        );
      }
      final docs = devSnap.docs
          .map((d) => DeviceStatsDoc.fromJson(d.data()))
          .toList();
      return mergeDeviceStats(baseline, docs);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not read combined insights: $e');
      return null;
    }
  }

  // ── the merge/pull applications ─────────────────────────────────────────────
  /// Fold the account into the device (union), keeping both sides' playlists.
  Future<int?> pullEverything() async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return null;
    final remote = await _fetchRemote();
    if (remote == null) return null;
    final local = await library.load();
    final merged = _graft(mergeLibraries(local, remote.lists), local);
    await library.replaceAll(merged);
    await _recordPushed(uid, remote.lists);
    await _adoptTotals(remote.totals);
    await pullSongs(); // history + liked ride along on every pull
    onLibraryChanged?.call();
    return remote.lists.length;
  }

  /// Sign-in sync — the heart of "carry my things between devices":
  ///  • account empty → this phone's library becomes the account's.
  ///  • phone empty → the account's library lands on this phone.
  ///  • already linked before (a later sign-in) → merge silently.
  ///  • BOTH have playlists, first time on this device → ASK the listener once
  ///    (keep account / keep this phone / merge both).
  Future<SyncOutcome> syncOnSignIn() async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return const SyncOutcome(MergeChoice.merge, 0);
    final remote = await _fetchRemote();
    if (remote == null) return const SyncOutcome(MergeChoice.merge, 0);

    final local = await library.load();
    final pushed = await _readPushed(uid);
    final firstContact = pushed.at == 0;
    final localHas = local.isNotEmpty;
    final remoteHas = remote.lists.isNotEmpty;

    final MergeChoice choice;
    if (!remoteHas) {
      choice = MergeChoice.keepDevice; // nothing in the account → take the phone
    } else if (!localHas) {
      choice = MergeChoice.keepAccount; // nothing on the phone → take the account
    } else if (!firstContact) {
      choice = MergeChoice.merge; // already linked on this device → quiet merge
    } else {
      choice = await askMergeChoice?.call(local.length, remote.lists.length) ??
          MergeChoice.merge;
    }

    switch (choice) {
      case MergeChoice.keepAccount:
        // The phone shows the account, exactly. Device-only lists are dropped.
        final grafted = _graft(remote.lists, local);
        await library.replaceAll(grafted);
        await _recordPushed(uid, remote.lists);
        await _adoptTotals(remote.totals);
        onLibraryChanged?.call();
      case MergeChoice.keepDevice:
        // The account becomes this phone: wipe its lists, then send the phone's.
        await _deleteRemoteLists(uid, remote.lists);
        await _writePushed(uid, _Pushed.empty()); // force a full push next
        await pushEverything(force: true);
      case MergeChoice.merge:
        final merged = _graft(mergeLibraries(local, remote.lists), local);
        await library.replaceAll(merged);
        await _recordPushed(uid, remote.lists);
        await _adoptTotals(remote.totals);
        onLibraryChanged?.call();
        await pushEverything(force: true); // send the difference back up
    }
    // Songs (history + liked) merge on every sign-in and go back up.
    await pullSongs();
    await pushSongs(force: true);
    // This device's listening slot, so the combined figure includes it at once.
    await pushDeviceStats(force: true);
    return SyncOutcome(choice, remote.lists.length);
  }

  Future<void> _deleteRemoteLists(String uid, List<SavedList> remote) async {
    if (remote.isEmpty) return;
    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      for (final e in remote) {
        batch.delete(_playlists(uid).doc(_toDocId(e.id)));
      }
      await batch.commit();
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not clear account lists: $e');
    }
  }

  /// A once-a-day full reconcile, run opportunistically when the app is opened
  /// after [hour] o'clock — NOT a timer. Keeps write/read counts tiny (the free
  /// tier is small): pushes the day's local changes once, pulls other devices'
  /// changes once, and remembers it did so.
  Future<void> maybeDailySync({int hour = 3}) async {
    final uid = _uid;
    if (!FirebaseService.enabled || uid == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_dailyKey) ?? 0;
      final now = DateTime.now();
      final target = DateTime(now.year, now.month, now.day, hour).millisecondsSinceEpoch;
      if (now.millisecondsSinceEpoch < target || last >= target) return;
      await pushEverything(); // diff-only, throttled — usually a no-op
      await pushSongs(); // one doc, only if changed
      await pushDeviceStats(); // this device's slot, only if its listening moved
      await pullEverything();
      await pullSongs();
      await prefs.setInt(_dailyKey, now.millisecondsSinceEpoch);
    } catch (_) {/* a missed daily sync is harmless — the next open catches it */}
  }

  /// Signing out clears the device copy — otherwise the next person on this
  /// phone inherits the last one's library and history. (The final push happens
  /// BEFORE sign-out, in [AuthService.signOut], while the account is still ours.)
  Future<void> clearLocalAfterSignOut(String uid) async {
    await library.replaceAll(const []);
    await stats.clear();
    await songs.clear();
    await _clearPushed(uid);
    await _clearSongsPushed(uid);
    await _clearDaily();
    onLibraryChanged?.call();
  }

  Future<void> _clearSongsPushed(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_songsKey(uid));
    } catch (_) {}
  }

  Future<void> _clearDaily() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_dailyKey);
    } catch (_) {}
  }

  // ── canonical playlist identity ─────────────────────────────────────────────
  // The same playlist can be stored under different ids — the app keys by the
  // raw pasted text (`…?list=PLxxx`), the website by the bare id (`PLxxx`), and
  // a `watch?v=…&list=…` URL differs again. Collapse them all to one key so a
  // merge de-dupes instead of keeping two copies of the same list.
  static final _listParam = RegExp(r'[?&]list=([A-Za-z0-9_-]+)');
  static final _vParam = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})');
  static final _bareList = RegExp(r'^(PL|OL|UU|LL|FL|RD)[A-Za-z0-9_-]{10,}$');
  static final _bareVideo = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static String _canonicalKey(String id) {
    final t = id.trim();
    final list = _listParam.firstMatch(t)?.group(1);
    if (list != null) return 'l:$list';
    if (_bareList.hasMatch(t)) return 'l:$t';
    final v = _vParam.firstMatch(t)?.group(1);
    if (v != null) return 'v:$v';
    if (_bareVideo.hasMatch(t)) return 'v:$t';
    // Spotify/Apple/… import links: normalise casing + a trailing slash.
    return 'u:${t.toLowerCase().replaceAll(RegExp(r'/+$'), '')}';
  }

  /// When two copies collapse, keep the id the app can open directly (a URL or a
  /// `list=` form) over a bare id — so opening the merged playlist still works.
  static String _preferOpenableId(String a, String b) {
    bool openable(String s) =>
        s.contains('list=') || s.startsWith('http') || s.startsWith('spotify:');
    if (openable(a) && !openable(b)) return a;
    if (openable(b) && !openable(a)) return b;
    return a;
  }

  // ── merge (no Firebase; the part that can lose data, so it is the tested part)
  static List<SavedList> mergeLibraries(List<SavedList> local, List<SavedList> remote) {
    final byKey = <String, SavedList>{};
    for (final entry in [...remote, ...local]) {
      final key = _canonicalKey(entry.id);
      final before = byKey[key];
      if (before == null) {
        byKey[key] = entry;
        continue;
      }
      final newer = (entry.playedAt ?? entry.savedAt) >= (before.playedAt ?? before.savedAt)
          ? entry
          : before;
      final older = identical(newer, entry) ? before : entry;
      final own = newer.isOwn || older.isOwn;
      /// A playlist the listener BUILT keeps both sides' songs.
      ///
      /// Every other kind can be re-read from its source, so taking whichever
      /// copy happens to have tracks costs nothing. This kind cannot, and the
      /// rule above — most recently PLAYED wins — throws away their work:
      /// adding a song does not touch playedAt, so a phone that merely played
      /// the list counts as newer than one that added to it. The addition would
      /// vanish with nothing to show it existed. See unionTracks.
      final tracks = own
          ? unionTracks(newer.tracks, older.tracks)
          : (newer.tracks.isNotEmpty ? newer.tracks : older.tracks);
      byKey[key] = SavedList(
        id: _preferOpenableId(newer.id, older.id),
        title: newer.title,
        artUrl: newer.artUrl ?? older.artUrl,
        tracks: tracks,
        savedAt: [newer.savedAt, older.savedAt].where((v) => v > 0).fold<int>(
            newer.savedAt, (a, b) => a < b ? a : b),
        name: newer.name ?? older.name, // a typed name is never dropped
        playedAt: newer.playedAt ?? older.playedAt,
        plays: [newer.plays ?? 0, older.plays ?? 0].reduce((a, b) => a > b ? a : b),
        source: newer.source ?? older.source,
        pinned: newer.pinned || older.pinned,
        // The union decides the size of a list of their own.
        count: own ? tracks.length : (newer.count > 0 ? newer.count : older.count),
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

  // ── text-size preference (shared with the website) ───────────────────────
  // Stored as a plain field on the account doc so the listener's choice
  // (Smaller/Normal/Large/Larger) follows them between this app and the website
  // — set it once, not again on every device. The web client reads/writes the
  // same `textScale` field. Fail-open: a guest or a hiccup just keeps the local
  // choice.
  Future<void> pushTextScale(double scale) async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .set({'textScale': scale}, SetOptions(merge: true));
    } catch (_) {/* stays local */}
  }

  Future<double?> pullTextScale() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final v = snap.data()?['textScale'];
      return (v is num) ? v.toDouble() : null;
    } catch (_) {
      return null;
    }
  }

  /// Onboarding taste (picked genres + artists) → the account, so a fresh
  /// install / the website starts personalized. Shares the same shape both apps
  /// read. Fails open — a guest keeps it local.
  Future<void> pushTaste(List<String> genres, List<String> artists) async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'taste': {'genres': genres, 'artists': artists},
      }, SetOptions(merge: true));
    } catch (_) {/* stays local */}
  }

  Future<({List<String> genres, List<String> artists})?> pullTaste() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final t = snap.data()?['taste'];
      if (t is! Map) return null;
      final g = (t['genres'] as List?)?.whereType<String>().toList() ?? const [];
      final a = (t['artists'] as List?)?.whereType<String>().toList() ?? const [];
      if (g.isEmpty && a.isEmpty) return null;
      return (genres: g, artists: a);
    } catch (_) {
      return null;
    }
  }

  /// Artists the listener has opened/searched → the account, so the "Artists for
  /// you" row follows them across devices. Same shape both apps read (a field on
  /// the user doc, next to taste). Fails open — a guest keeps it local.
  Future<void> pushRecentArtists(List<({String name, String? art})> items) async {
    final uid = _uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'recentArtists': [
          for (final e in items) {'name': e.name, if (e.art != null) 'art': e.art},
        ],
      }, SetOptions(merge: true));
    } catch (_) {/* stays local */}
  }

  Future<List<({String name, String? art})>?> pullRecentArtists() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final snap =
          await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final list = snap.data()?['recentArtists'];
      if (list is! List) return null;
      final out = <({String name, String? art})>[
        for (final e in list)
          if (e is Map && (e['name'] ?? '').toString().isNotEmpty)
            (name: e['name'].toString(), art: e['art'] as String?),
      ];
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  // ── share bundles (short "copy all my playlists" links) ──────────────────────
  static const _shareAlphabet = 'abcdefghijkmnpqrstuvwxyz23456789'; // no look-alikes

  /// Store a playlist bundle under a random code and return the code, so the
  /// share link can be short (`?s=code`) instead of carrying the whole payload.
  /// Signed-in only (the rule requires it); a guest gets null and the caller
  /// falls back to the self-contained long link.
  Future<String?> createShare(String bundle) async {
    if (_uid == null) return null;
    try {
      final rand = Random();
      final code = List.generate(9, (_) => _shareAlphabet[rand.nextInt(_shareAlphabet.length)]).join();
      await FirebaseFirestore.instance.collection('shares').doc(code).set({
        'b': bundle,
        'at': FieldValue.serverTimestamp(),
      });
      return code;
    } catch (_) {
      return null;
    }
  }

  /// Read a shared bundle back by its code (readable by anyone with the link).
  Future<String?> fetchShare(String code) async {
    try {
      final snap = await FirebaseFirestore.instance.collection('shares').doc(code).get();
      final b = snap.data()?['b'];
      return b is String ? b : null;
    } catch (_) {
      return null;
    }
  }
}

/// What to do when the phone and the account both already hold playlists.
enum MergeChoice { keepAccount, keepDevice, merge }

/// The result of a sign-in sync, for a friendly toast.
class SyncOutcome {
  const SyncOutcome(this.choice, this.accountCount);
  final MergeChoice choice;
  final int accountCount;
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
