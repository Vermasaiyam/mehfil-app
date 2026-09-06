import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import '../state/player_controller.dart';
import 'auth_service.dart';
import 'firebase_service.dart';
import 'jam.dart';

/// The room a jam lives in, and keeping this device in step with it.
///
/// All the thinking is in `jam.dart` — this carries it over the wire, drives
/// the player from it, and does the one thing that cannot be pure: agreeing on
/// what time it is.
///
/// THE CLOCK IS THE WHOLE PROBLEM. A phone's clock is routinely a minute out,
/// and a minute here is a minute of the song. So no device trusts its own: each
/// measures its offset from the server once when it joins, and every timestamp
/// written or read is on that shared clock.
///
/// Two jobs, and they must not chase each other. FOLLOW applies the room's
/// timeline, on every change and on a slow tick (drift accumulates quietly:
/// nothing changes, no snapshot arrives, and a phone that decodes a fraction
/// slow is seconds out by the end of a song). PUBLISH tells the room what the
/// person at THIS device did. The echo between them is stopped twice over: a
/// device ignores the snapshot of its own write, and stops publishing for a
/// moment after following one.
class JamRoom {
  const JamRoom({
    required this.code,
    required this.host,
    required this.hostName,
    required this.open,
  });

  final String code;
  final String host;
  final String hostName;

  /// Anyone in the room may change what plays, not just whoever started it.
  final bool open;

  JamRoom copyWith({bool? open}) => JamRoom(
        code: code,
        host: host,
        hostName: hostName,
        open: open ?? this.open,
      );
}

/// Somebody asking to be let in, or already in.
///
/// THIS IS THE ANSWER TO "WHAT IF THEY ARE NOT IN THE ROOM?".
///
/// There is no way to prove somebody is nearby. Bluetooth would only ever work
/// phone-to-phone — the website cannot advertise or scan at all, so a laptop in
/// the same room could never be let in by it — and every other stand-in is
/// worse than the problem: location is a permission nobody would grant for
/// this, and it still refuses the friend through a thick wall.
///
/// The host can see the room. So they decide: a join is a request with a name
/// on it, and it plays nothing until they accept. Someone who found the link is
/// a line on the host's screen, not a device suddenly in the music.
class JamMember {
  const JamMember({required this.uid, required this.name, required this.approved});

  final String uid;
  final String name;

  /// The host has let them in. Until then they are only asking.
  final bool approved;
}

class JamService extends ChangeNotifier {
  JamService(this.auth, this.player);

  final AuthService auth;
  final PlayerController player;

  static const String _rooms = 'jams';
  static const Duration _tick = Duration(seconds: 3);

  JamRoom? _room;
  JamRoom? get room => _room;
  bool get inJam => _room != null;

  /// A code from a `?jam=` link, waiting for the person to accept it. Offered
  /// rather than joined outright: joining is audible on every other device in
  /// the room, and doing that to somebody who tapped a link out of curiosity is
  /// not ours to decide.
  String? invite;

  /// The DEVICE that created the room is its host/driver — NOT merely the
  /// account. Two devices signed into the same account are two participants: the
  /// one that pressed Start hosts, the other JOINS as a follower. Detecting the
  /// host by uid made the second device a co-host that published its own song and
  /// fought the room — the "same account, jam didn't work" bug. Set true in
  /// [create], false in [join]; the room doc is untouched (no rules change).
  bool _amHost = false;
  bool get isHost => _amHost;

  bool get canDrive => _room != null && (_room!.open || _amHost);

  /// What this device was playing BEFORE it JOINED a jam, so leaving one
  /// continues that song from where it was instead of stranding you on the
  /// room's last song. Captured only on [join] (a host's own playback is never
  /// replaced, so it is never captured or restored) and only when not already in
  /// a jam (so switching rooms keeps the ORIGINAL pre-jam song).
  List<Track>? _preQueue;
  int _preIndex = 0;
  int _prePosMs = 0;
  bool _prePlaying = false;

  void _capturePreJam() {
    if (_room != null) return; // already jamming — keep the original pre-jam song
    final q = player.handler.tracks;
    if (q.isEmpty) {
      _preQueue = null;
      return;
    }
    _preQueue = List.of(q);
    _preIndex = player.handler.currentIndex;
    _prePosMs = player.handler.player.position.inMilliseconds;
    _prePlaying = player.playing;
  }

  Future<void> _restorePreJam() async {
    final q = _preQueue;
    _preQueue = null;
    if (q == null || q.isEmpty) return;
    try {
      final idx = _preIndex < 0 ? 0 : (_preIndex >= q.length ? q.length - 1 : _preIndex);
      await player.handler.setQueue(q, startIndex: idx);
      await player.seek(Duration(milliseconds: _prePosMs));
      // Paused before the jam → keep it paused (setQueue resumes playback).
      if (!_prePlaying && player.playing) await player.toggle();
    } catch (_) {/* leaving a jam must never throw */}
  }

  /// Everyone in the room, and everyone asking. The host's view.
  List<JamMember> members = const [];

  /// The host has let this device in. Until then it is in the room's list and
  /// hearing nothing — see [JamMember].
  bool approved = false;

  /// How many were asking at the last snapshot, so a new one can sound once.
  int _waiting = 0;

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _watch;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _watchMembers;
  Timer? _timer;
  JamTimeline? _remote;
  JamTimeline? _published;
  int _followedAt = 0;
  int _correctedAt = 0;
  bool _nudging = false;

  /// A stable per-INSTALL id, distinct from the account uid, so two devices
  /// signed into the SAME account are still two participants: each ignores only
  /// its OWN writes (not the other device's) and measures its own clock offset.
  /// Without this the shared uid made device B treat device A's update as its
  /// own and never follow it — the "same account, no sync" bug.
  String? _deviceId;

  Future<String> _ensureDeviceId() async {
    if (_deviceId != null) return _deviceId!;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('mehfil.jam.deviceId.v1');
    if (id == null || id.isEmpty) {
      final r = Random();
      id = '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}-'
          '${List.generate(8, (_) => r.nextInt(36).toRadixString(36)).join()}';
      await prefs.setString('mehfil.jam.deviceId.v1', id);
    }
    _deviceId = id;
    return id;
  }

  // ── the shared clock ───────────────────────────────────────────────────────

  int _offset = 0;
  Future<void>? _measuring;

  /// Now, on the server's clock. The only time anything here should ask for.
  int get serverNow => DateTime.now().millisecondsSinceEpoch + _offset;

  /// NOT AWAITED BY JOINING, AND THAT WAS COSTING SECONDS.
  ///
  /// This is two round trips, and it used to sit in front of every join and
  /// every create — so on a phone's connection the answer arrived a second or
  /// three after it was decided, which reads as the feature being broken rather
  /// than slow. Nothing needs it finished: until it lands the offset is zero,
  /// which is exactly the behaviour of trusting the device's own clock, and the
  /// only casualty is the precision of a correction that gets made again three
  /// seconds later. Publishing DOES wait for it — a timeline written on a clock
  /// that is a minute out is a minute out for everybody, for good.
  Future<void> _measureClock() {
    return _measuring ??= _measure();
  }

  /// One round trip: write a server timestamp, read it back, and put the answer
  /// in the middle of the two local readings, so the error is half the round
  /// trip rather than all of it.
  Future<void> _measure() async {
    final uid = auth.user?.uid;
    if (uid == null) return;
    try {
      // THREE SAMPLES, AND THE FASTEST ONE WINS. A single round trip puts the
      // answer in the middle of the two local readings, which is only right if
      // the request and the reply took the same time — and on a phone one can
      // be several times the other. Every device a hundred milliseconds out in
      // a different direction is what a flanging room is. The shortest trip has
      // the least room in it to be lopsided.
      // Keyed by device, not uid, so two devices on one account don't overwrite
      // each other's clock ping mid-measurement.
      final ref = FirebaseFirestore.instance
          .collection(_rooms)
          .doc('_clock')
          .collection('pings')
          .doc(_deviceId ?? uid);
      var best = 1 << 30;
      for (var i = 0; i < 3; i++) {
        final before = DateTime.now().millisecondsSinceEpoch;
        await ref.set({'at': FieldValue.serverTimestamp()});
        final snap = await ref.get(const GetOptions(source: Source.server));
        final after = DateTime.now().millisecondsSinceEpoch;
        final at = snap.data()?['at'];
        final trip = after - before;
        if (at is Timestamp && trip < best) {
          best = trip;
          _offset = at.millisecondsSinceEpoch - ((before + after) ~/ 2);
        }
      }
      if (best == 1 << 30) _measuring = null;
    } catch (e) {
      // A retry is allowed: the next join measures again rather than being
      // stuck with a guess made while the network was down.
      _measuring = null;
      if (kDebugMode) debugPrint('Mehfil: jam clock not measured: $e');
    }
  }

  // ── starting, joining, leaving ─────────────────────────────────────────────

  /// Start one. Returns the code to read out, or null if it could not be made.
  Future<String?> create({required bool open}) async {
    final user = auth.user;
    if (!FirebaseService.enabled || user == null) return null;
    await _ensureDeviceId(); // ready before the room watch's echo guard runs
    unawaited(_measureClock());
    try {
      // Three attempts at a free code. Six characters from a 29-letter alphabet
      // is ~600 million rooms, so a collision means the first pick was unlucky
      // rather than that the space is full.
      for (var i = 0; i < 3; i++) {
        final code = jamCode();
        final ref = FirebaseFirestore.instance.collection(_rooms).doc(code);
        if ((await ref.get()).exists) continue;
        await ref.set({
          'host': user.uid,
          'hostName': user.name,
          'open': open,
          'videoId': null,
          'position': 0,
          'since': serverNow,
          'playing': false,
          'rate': 1,
          'updatedBy': _deviceId ?? user.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        _enter(JamRoom(code: code, host: user.uid, hostName: user.name, open: open),
            amHost: true);
        return code;
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not start a jam: $e');
    }
    return null;
  }

  /// Is there a room with this code? Joins it if so.
  Future<JamRoom?> join(String code) async {
    if (!FirebaseService.enabled || auth.user == null) return null;
    // Remember what was playing before we join, so leaving continues it from mid.
    _capturePreJam();
    await _ensureDeviceId(); // ready before the room watch's echo guard runs
    unawaited(_measureClock());
    try {
      final snap = await FirebaseFirestore.instance.collection(_rooms).doc(code).get();
      final data = snap.data();
      if (!snap.exists || data == null || data['host'] is! String) return null;
      final room = JamRoom(
        code: code,
        host: data['host'] as String,
        hostName: (data['hostName'] as String?) ?? 'Someone',
        open: data['open'] == true,
      );
      _enter(room, amHost: false);
      return room;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not join a jam: $e');
      return null;
    }
  }

  /// A guest leaves; the host ending it takes the room with them, because every
  /// other device is watching that document and nothing else.
  Future<void> leave() async {
    final room = _room;
    if (room == null) return;
    // Only the host DEVICE ends the room; a same-account guest just leaves.
    final mine = _amHost;
    final uid = auth.user?.uid;
    _exit(restore: true);
    // Take our row out on the way, so a host is not left looking at somebody
    // who has gone.
    if (!mine && uid != null) {
      try {
        await FirebaseFirestore.instance
            .collection(_rooms)
            .doc(room.code)
            .collection('members')
            .doc(uid)
            .delete();
      } catch (_) {
        /* already gone, or offline */
      }
    }
    if (mine) {
      try {
        await FirebaseFirestore.instance.collection(_rooms).doc(room.code).delete();
      } catch (_) {
        /* not ours to end, or offline */
      }
    }
  }

  /// The host's switch: everyone can drive, or only the host.
  Future<void> setOpen(bool open) async {
    final room = _room;
    if (room == null || !_amHost) return;
    _room = room.copyWith(open: open);
    notifyListeners();
    try {
      await FirebaseFirestore.instance.collection(_rooms).doc(room.code).update({'open': open});
    } catch (_) {
      /* the rules refuse anyone but the host, and only the host is offered it */
    }
  }

  // ── following ──────────────────────────────────────────────────────────────

  void _enter(JamRoom room, {required bool amHost}) {
    _exit();
    _amHost = amHost;
    _room = room;
    // The room's song is not this device's to change: no skipping past a track
    // it cannot play while four other phones are playing it.
    player.handler.inJam = true;
    final uid = auth.user?.uid;
    // Host-ness is the DEVICE that created the room, not the account — so a
    // second device on the same account is a follower that ASKS to join.
    final host = _amHost;
    // The host is in their own room already. Everybody else ASKS.
    approved = host;
    members = const [];
    _waiting = 0;
    notifyListeners();
    if (!host && uid != null) unawaited(_askToJoin(room.code, uid));
    _watchMembers = FirebaseFirestore.instance
        .collection(_rooms)
        .doc(room.code)
        .collection('members')
        .snapshots()
        .listen((snap) {
      final list = snap.docs
          .map((d) => JamMember(
                uid: d.id,
                name: (d.data()['name'] as String?) ?? 'Someone',
                approved: d.data()['approved'] == true,
              ))
          .toList();
      members = list;
      JamMember? mine;
      for (final m in list) {
        if (m.uid == uid) mine = m;
      }
      if (host) {
        final asking = list.where((m) => !m.approved).length;
        // Counted rather than diffed by uid: somebody leaving and somebody
        // else asking in one snapshot is one request, and it sounds once.
        if (asking > _waiting) {
          _nudge();
          final who = list.firstWhere((m) => !m.approved, orElse: () => const JamMember(uid: '', name: 'Someone', approved: false));
          onSay?.call('${who.name} wants to join your jam.');
          // Also a real notification with a "Let them in" button, so the host
          // can approve without the sheet open — even from the lock screen.
          if (who.uid.isNotEmpty) onJoinRequest?.call(room.code, who.uid, who.name);
        }
        _waiting = asking;
      }

      final now = host || (mine?.approved ?? false);
      final letIn = now && !approved;
      approved = now;
      notifyListeners();
      if (letIn) {
        _nudge();
        onSay?.call("You're in — the room's song is starting.");
      }
      // Being let in is the moment the music should start, so catch up now
      // rather than on the next tick.
      if (letIn) unawaited(_follow());
      // The host declined, or removed them later: the row is gone. Leave,
      // rather than sitting in a room that is not listening.
      if (!host && mine == null && _room != null) {
        onDeclined?.call();
        _exit(restore: true);
      }
    }, onError: (_) {
      /* a dropped listener is not an emptied room */
    });
    _watch = FirebaseFirestore.instance
        .collection(_rooms)
        .doc(room.code)
        .snapshots()
        .listen((snap) {
      if (!snap.exists) {
        // The host ended it. A guest whose music simply stopped changing has no
        // way to tell that from a bad connection, so the room is closed here —
        // and their own song comes back from where it was.
        _exit(restore: true);
        return;
      }
      final data = snap.data();
      if (data == null) return;
      _room = JamRoom(
        code: room.code,
        host: (data['host'] as String?) ?? room.host,
        hostName: (data['hostName'] as String?) ?? room.hostName,
        open: data['open'] == true,
      );
      notifyListeners();
      /// THE ROOM'S STATE IS ALWAYS TAKEN, EVEN FROM OUR OWN WRITE. Only
      /// ACTING on our own is skipped.
      ///
      /// Not doing this is what made the music change by itself. Once any other
      /// device published, `_remote` froze at that song — so when this device's
      /// own queue moved on, the next tick saw "the room is on a different
      /// song" and dragged it back. The device that had just chosen the song
      /// was the one being overruled, by a timeline it had already replaced.
      _remote = JamTimeline(
        videoId: data['videoId'] as String?,
        title: data['title'] as String?,
        artist: data['artist'] as String?,
        art: data['art'] as String?,
        position: (data['position'] as num?)?.toDouble() ?? 0,
        since: (data['since'] as num?)?.toInt() ?? 0,
        playing: data['playing'] == true,
        rate: (data['rate'] as num?)?.toDouble() ?? 1,
      );
      // Our own write coming back: following it would mean seeking to a
      // position we published a round trip ago — a stutter for nothing, on the
      // one device that was already right. Matched by DEVICE, not account, so a
      // second device on the same account is NOT mistaken for us and does follow.
      if (data['updatedBy'] == (_deviceId ?? uid)) return;
      unawaited(_follow());
    }, onError: (_) {
      /* a dropped listener is not an ended jam — Firestore reconnects itself */
    });

    _timer = Timer.periodic(_tick, (_) => unawaited(_follow()));
  }

  void _exit({bool restore = false}) {
    player.handler.inJam = false;
    _amHost = false;
    _watch?.cancel();
    _watchMembers?.cancel();
    _watch = null;
    _watchMembers = null;
    members = const [];
    approved = false;
    _timer?.cancel();
    _timer = null;
    _room = null;
    _remote = null;
    _published = null;
    _nudging = false;
    notifyListeners();
    // Leaving for good (not switching rooms) → bring back the pre-jam song. A
    // no-op for a host, who never had one captured.
    if (restore) unawaited(_restorePreJam());
  }

  Future<void> _follow() async {
    final remote = _remote;
    if (remote == null || _room == null) return;
    // Not let in yet. The room's timeline is readable — the code is the secret
    // — but hearing it before the host has said yes is what approval is for.
    if (!approved) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final plan = jamFollow(
      localVideoId: player.current?.videoId,
      localTitle: player.current?.title,
      localArtist: player.current?.artist,
      localPosition: player.handler.player.position.inMilliseconds / 1000,
      localPlaying: player.playing,
      localRate: player.handler.player.speed,
      localBuffering: player.buffering,
      remote: remote,
      serverNowMs: serverNow,
      correctedAgoMs: now - _correctedAt,
      nudging: _nudging,
    );
    _nudging = plan.nudging;

    if (plan.load != null) {
      _followedAt = now;
      _correctedAt = now;
      // A guest plays the room's song and nothing else — a jam broadcasts what
      // is playing, not a queue. Rebuild the track from the WHOLE timeline
      // (title/artist as well as the id) so this device resolves the SAME source
      // the host did — JioSaavn-first — instead of re-resolving a bare videoId
      // as YouTube (which could fail to audio and drop to video-only). This is
      // what keeps the exact same song, in the same audio/video form, on every
      // device.
      await player.playJamTrack(Track(
        videoId: remote.videoId,
        title: remote.title ?? '',
        artist: remote.artist,
        artUrl: remote.art,
      ));
      await player.seek(Duration(milliseconds: ((plan.seekTo ?? 0) * 1000).round()));
      if (plan.setPlaying == false) await player.toggle();
      return;
    }

    /// STRAIGHT ONTO THE PLAYER, never through [PlayerController.setSpeed].
    ///
    /// A catch-up nudge is this device closing a gap, not a speed anybody
    /// chose. Through the controller it would show 1.03x in the speed sheet,
    /// be saved as a preference, and — worse — be published back to the room
    /// as the room's new speed, which every other device would match, and then
    /// chase.
    if (plan.playerRate != null) {
      try {
        await player.handler.player.setSpeed(plan.playerRate!);
      } catch (_) {
        /* the next tick asks again */
      }
    }
    if (plan.seekTo != null) {
      _correctedAt = now;
      _followedAt = now;
      await player.seek(Duration(milliseconds: (plan.seekTo! * 1000).round()));
    }
    if (plan.setPlaying != null && plan.setPlaying != player.playing) {
      _followedAt = now;
      await player.toggle();
    }
  }

  // ── publishing ─────────────────────────────────────────────────────────────

  /// Called by the player whenever something the room would care about changed.
  /// Cheap and safe to call often: `jamChanged` decides whether it is a write.
  void publish() {
    final room = _room;
    if (room == null || !canDrive) return;
    // Just followed: whatever changed here was the room's doing, and telling
    // the room about its own change is the echo.
    if (DateTime.now().millisecondsSinceEpoch - _followedAt < jamSettleMs) return;

    final track = player.current;
    final line = JamTimeline(
      videoId: track?.videoId,
      title: track?.title,
      artist: track?.artist,
      art: track?.artUrl,
      position: player.handler.player.position.inMilliseconds / 1000,
      since: serverNow,
      playing: player.playing,
      rate: player.speed,
    );
    if (!jamChanged(_published, line)) return;
    _published = line;
    unawaited(_write(room.code, line));
  }

  Future<void> _write(String code, JamTimeline line) async {
    final uid = auth.user?.uid;
    if (uid == null) return;
    try {
      // The one place the clock has to be right. `publish` stamped `since`
      // before this resolved — on whatever offset was known then, and zero on
      // the very first publish of a session — so correcting by the DIFFERENCE
      // moves that stamp onto the measured clock exactly, without making the
      // caller wait for it.
      final was = _offset;
      await _measureClock();
      final since = line.since + (_offset - was);
      await FirebaseFirestore.instance.collection(_rooms).doc(code).update({
        'videoId': line.videoId,
        'title': line.title,
        'artist': line.artist,
        'art': line.art,
        'position': line.position,
        'since': since,
        'playing': line.playing,
        'rate': line.rate,
        // Stamp the DEVICE, not the account — so the echo guard skips only this
        // device, and another device on the same account still follows.
        'updatedBy': _deviceId ?? uid,
      });
    } catch (_) {
      /* refused (a guest in a closed room) or offline — the room keeps its state */
    }
  }

  /// COMING BACK IS THE MOMENT IT MATTERS MOST.
  ///
  /// A backgrounded app's timers are not to be relied on, and the device that
  /// has just been woken is the one furthest out. Called from the lifecycle
  /// observer rather than waited for on the next tick.
  void resync() {
    if (_room != null) unawaited(_follow());
  }

  /// Told when the host would not let this device in, so the UI can say so.
  void Function()? onDeclined;

  /// Told when somebody asks to be let in, and when this device is let in.
  /// Both arrive while the person is looking somewhere else — a host with the
  /// sheet closed never knew anyone was waiting, and a guest watched a spinner
  /// with no idea it was going anywhere.
  void Function(String message)? onSay;

  /// Told (host only) when a NEW person is asking to join, so a notification with
  /// a "Let them in" action can be posted — the host may be on the lock screen,
  /// not in the sheet. Carries the room code + the asker's uid/name.
  void Function(String code, String uid, String name)? onJoinRequest;

  /// Approve a join FROM THE NOTIFICATION's "Let them in" button. Usually the
  /// host is still in the room (backgrounded) → approve straight away. If the app
  /// was killed and the tap cold-launched it, re-enter our own room first, then
  /// approve. No-op if we're not the host of that room.
  Future<void> approveJoin(String code, String uid) async {
    if (_room?.code == code) {
      await decide(uid, true);
      return;
    }
    final room = await join(code);
    if (room != null && room.host == auth.user?.uid) {
      // Re-launched by our own room's "Let them in" notification (the request
      // only ever reaches the host's device) → reclaim host so decide() applies.
      // A host never restores a pre-jam song, so drop what join() just captured.
      _amHost = true;
      _preQueue = null;
      await decide(uid, true);
    }
  }

  /// A short sound with it, for the same reason.
  ///
  /// The platform's own alert rather than a bundled file: it is the sound this
  /// phone already uses for "look at me", it is not something to keep in step
  /// with the website's, and it costs no asset and no permission. A buzz with
  /// it, because this plays over music and a quiet room is not guaranteed.
  void _nudge() {
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(HapticFeedback.mediumImpact());
  }

  /// Ask to be let in. Writes only a name and `approved: false` — the rules
  /// refuse anything else, so nobody can approve themselves on the way in.
  Future<void> _askToJoin(String code, String uid) async {
    try {
      await FirebaseFirestore.instance
          .collection(_rooms)
          .doc(code)
          .collection('members')
          .doc(uid)
          .set({'name': auth.user?.name ?? 'Someone', 'approved': false, 'at': FieldValue.serverTimestamp()});
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not ask to join: $e');
    }
  }

  /// The host's decision. Declining removes the row, which is the whole answer.
  Future<void> decide(String uid, bool letIn) async {
    final room = _room;
    if (room == null || !_amHost) return;
    try {
      final ref = FirebaseFirestore.instance
          .collection(_rooms)
          .doc(room.code)
          .collection('members')
          .doc(uid);
      if (letIn) {
        await ref.update({'approved': true});
      } else {
        await ref.delete();
      }
    } catch (_) {
      /* only the host may, and only the host is offered it */
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    _watchMembers?.cancel();
    _timer?.cancel();
    super.dispose();
  }
}
