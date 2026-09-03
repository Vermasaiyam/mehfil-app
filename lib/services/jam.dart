/// JAM — every device in the room playing the same song at the same moment.
///
/// The pure half, mirroring `lib/jam.ts` on the website line for line so a
/// phone and a laptop in the same room reach the same answer. Nothing here
/// touches Firestore, the player or a clock, so all of it is tested directly.
///
/// The hard part is not sharing WHAT is playing, it is sharing WHEN. Two phones
/// told "play track 3" start it whenever each of them finishes buffering, a
/// second or two apart, which sounds like an echo rather than one loud room.
///
/// So nothing here says "play". A jam publishes a TIMELINE — this song, this
/// many seconds into it, as of this instant on a shared clock — and each device
/// works out where it should be and puts itself there. Joining late, coming
/// back from a lock screen and recovering from a long buffer are all the same
/// question, so they all get the right answer.
library;

import 'dart:math';

/// No I, O, 0, 1, 8 or B: this gets read aloud across a room and typed by
/// someone who is dancing. Every pair those could be confused for is one wrong
/// room.
const String jamAlphabet = 'ACDEFGHJKLMNPQRSTUVWXYZ2345679';
const int jamCodeLength = 6;

/// A fresh code. [random] is injected so the shape can be tested.
String jamCode([Random? random]) {
  final r = random ?? Random();
  return List.generate(jamCodeLength, (_) => jamAlphabet[r.nextInt(jamAlphabet.length)]).join();
}

/// What someone typed, as a code — or null.
///
/// Lowercase, spaces and dashes are all things people add and none of them is a
/// reason to refuse. A character that is not in the alphabet IS: it means they
/// misread one, and sending them to a room that does not exist is a worse
/// answer than saying the code is wrong.
String? readJamCode(String raw) {
  final cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[\s-]+'), '');
  if (cleaned.length != jamCodeLength) return null;
  for (final c in cleaned.split('')) {
    if (!jamAlphabet.contains(c)) return null;
  }
  return cleaned;
}

/// Pull a jam code out of a shared link, if it carries one.
String? jamFromUrl(String url) {
  final m = RegExp(r'[?&]jam=([^&#]+)', caseSensitive: false).firstMatch(url);
  return m == null ? null : readJamCode(Uri.decodeComponent(m.group(1)!));
}

/// What everyone in the room is playing, and from when.
class JamTimeline {
  const JamTimeline({
    required this.videoId,
    required this.position,
    required this.since,
    required this.playing,
    required this.rate,
    this.title,
    this.artist,
    this.art,
  });

  /// The video every device should be on. Null while a jam has nothing yet.
  final String? videoId;
  final String? title;
  final String? artist;
  final String? art;

  /// Seconds into the song at [since].
  final double position;

  /// The instant [position] was true, on the SERVER clock, in ms.
  final int since;
  final bool playing;
  final double rate;
}

/// A song's identity for the room — its videoId when it has one, else its
/// title+artist. Two devices that resolved the SAME song by different routes
/// (the host from JioSaavn, a guest from YouTube) share a key, so the room
/// tracks "the same song" even when one side has no videoId. It also lets an
/// audio-only song (no videoId at all) sync, which keying on videoId could not.
String jamSongKey(String? videoId, String? title, String? artist) {
  if (videoId != null && videoId.isNotEmpty) return 'v:$videoId';
  final t = (title ?? '').trim().toLowerCase();
  if (t.isEmpty) return '';
  final a = (artist ?? '').trim().toLowerCase();
  return 's:$t|$a';
}

/// Who is allowed to change what everyone hears.
bool canControl({required String host, required bool open, String? uid}) {
  if (uid == null) return false;
  return open || host == uid;
}

/// Where the song should be, right now, for everybody.
///
/// A paused jam is frozen at [JamTimeline.position] — the clock stops with it,
/// or every device would race ahead while nothing played and jump on resume.
double jamTarget(JamTimeline t, int serverNowMs) {
  if (!t.playing) return max(0, t.position);
  final elapsed = ((serverNowMs - t.since) / 1000) * (t.rate == 0 ? 1 : t.rate);
  return max(0, t.position + elapsed);
}

/// CATCHING UP WITHOUT ANYONE HEARING IT.
///
/// Seeking to fix drift was the wrong instrument. A seek is a stutter, so the
/// threshold had to be loose enough that the cure was rarer than the disease —
/// and 1.2s of loose is a flange in a room with two devices in it. It sounded
/// exactly as bad as being out of sync, which is the thing it was fixing.
///
/// So small errors are corrected by SPEED instead. Three percent is inaudible —
/// far under the ~6% where anyone hears a pitch change, and the player holds
/// pitch anyway — and a device 300ms out closes that in ten seconds without a
/// single break in the sound. A seek is kept for the case it is right for: an
/// error so large the device is somewhere else in the song entirely.
///
/// Two thresholds, not one, because a single one oscillates: start correcting
/// at START, stop at STOP, and in between leave it alone.
const double jamNudgeStart = 0.25;
const double jamNudgeStop = 0.06;
const double jamNudge = 0.03;

/// Past this the device is somewhere else in the song; speed cannot fix that.
const double jamSeek = 0.9;

/// A device that is buffering is not behind, it is stopped. Correcting during a
/// buffer makes it seek somewhere it has to buffer for again. This is how long
/// after a correction to leave the next one alone.
const int jamSettleMs = 2500;

/// What this device has to do to be in the room.
class JamFollow {
  const JamFollow({this.load, this.seekTo, this.setPlaying, this.playerRate, this.nudging = false});

  /// The room is on a different song — load it. This is the song's [jamSongKey]
  /// (not a bare videoId): the follower rebuilds the track from the whole
  /// timeline (title/artist/videoId/art) so it resolves the SAME source the
  /// host did — JioSaavn-first — instead of re-resolving a bare id as YouTube
  /// (which could fail to audio and fall to video: the "host audio, guest video"
  /// bug). Non-null means "load"; its exact value is the identity that changed.
  final String? load;

  /// Seek here: same song, but somewhere else in it.
  final double? seekTo;

  /// Start or stop, when the room disagrees with this device.
  final bool? setPlaying;

  /// What the player should actually RUN at — the room's speed, times a few
  /// percent while this device closes a gap. Never written back to the room: a
  /// nudge is this device catching up, not a decision anybody made.
  final double? playerRate;

  /// Whether this device is mid-catch-up, to be handed back next time.
  final bool nudging;

  bool get nothing =>
      load == null && seekTo == null && setPlaying == null && playerRate == null;
}

/// The whole follower, as one pure function.
///
/// [correctedAgoMs] is what stops a correction loop: after a seek the player
/// reports the OLD position for a moment, which reads as more drift, which
/// seeks again, which never settles. See [jamSettleMs].
JamFollow jamFollow({
  required String? localVideoId,
  String? localTitle,
  String? localArtist,
  required double localPosition,
  required bool localPlaying,
  required double localRate,
  bool localBuffering = false,
  required JamTimeline remote,
  required int serverNowMs,
  int correctedAgoMs = 1 << 30,
  bool nudging = false,
}) {
  final roomRate = remote.rate == 0 ? 1.0 : remote.rate;
  final rate = localRate == 0 ? 1.0 : localRate;

  // Nothing is playing in the room yet — a jam that has just been made. Keyed by
  // identity, not videoId, so an audio-only song (no videoId) still counts.
  final remoteKey = jamSongKey(remote.videoId, remote.title, remote.artist);
  if (remoteKey.isEmpty) return const JamFollow();

  final target = jamTarget(remote, serverNowMs);

  // A different song: everything else follows from the load, and asking for a
  // seek on a video about to be replaced is a wasted round trip.
  if (jamSongKey(localVideoId, localTitle, localArtist) != remoteKey) {
    return JamFollow(
      load: remoteKey,
      seekTo: target,
      setPlaying: remote.playing,
      playerRate: roomRate,
    );
  }

  final setPlaying = localPlaying != remote.playing ? remote.playing : null;
  final settled = correctedAgoMs >= jamSettleMs;

  /// Drift is only meaningful against a player that is actually running. A
  /// buffering one is stopped, and a paused room is not drifting at all — both
  /// are put back exactly on the room's speed so nothing is left running fast.
  if (!remote.playing || localBuffering || !settled) {
    return JamFollow(
      setPlaying: setPlaying,
      playerRate: (rate - roomRate).abs() > 0.001 ? roomRate : null,
    );
  }

  final drift = localPosition - target; // positive: this device is ahead
  final size = drift.abs();

  if (size > jamSeek) {
    return JamFollow(setPlaying: setPlaying, seekTo: target, playerRate: roomRate);
  }

  // Hysteresis: start correcting at START, stop at STOP, leave it alone between
  // — one threshold would switch on and off around its own boundary for ever.
  final now = nudging ? size > jamNudgeStop : size > jamNudgeStart;
  final wanted = now ? roomRate * (drift > 0 ? 1 - jamNudge : 1 + jamNudge) : roomRate;
  return JamFollow(
    setPlaying: setPlaying,
    playerRate: (rate - wanted).abs() > 0.001 ? wanted : null,
    nudging: now,
  );
}

/// Whether what this device just did is worth telling the room about.
///
/// Position is left out on purpose. It advances on its own, and publishing that
/// would be a write a tick per device for something every other device can
/// already work out from the timeline it has.
bool jamChanged(JamTimeline? a, JamTimeline b) {
  if (a == null) return true;
  if (jamSongKey(a.videoId, a.title, a.artist) != jamSongKey(b.videoId, b.title, b.artist) ||
      a.playing != b.playing) {
    return true;
  }
  if (((a.rate == 0 ? 1 : a.rate) - (b.rate == 0 ? 1 : b.rate)).abs() > 0.001) return true;
  // A seek: the same song at a position the old timeline does not predict.
  return (jamTarget(a, b.since) - b.position).abs() > 1;
}
