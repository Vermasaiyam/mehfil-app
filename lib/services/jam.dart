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

/// How far out a device may be before it is worth correcting.
///
/// Not as tight as it could be, deliberately. A seek is audible, so correcting
/// a 200ms error makes the room sound worse than the error did. Under this is
/// inside the spread three devices decoding three streams give you anyway; past
/// it, one device is playing a different part of the song.
const double jamDrift = 1.2;

/// A device that is buffering is not behind, it is stopped. Correcting during a
/// buffer makes it seek somewhere it has to buffer for again. This is how long
/// after a correction to leave the next one alone.
const int jamSettleMs = 2500;

/// What this device has to do to be in the room.
class JamFollow {
  const JamFollow({this.load, this.seekTo, this.setPlaying, this.setRate});

  /// Load this video: the room is on a different song.
  final String? load;

  /// Seek here: same song, too far out of step.
  final double? seekTo;

  /// Start or stop, when the room disagrees with this device.
  final bool? setPlaying;

  /// Match the room's speed, or the drift comes straight back.
  final double? setRate;

  bool get nothing => load == null && seekTo == null && setPlaying == null && setRate == null;
}

/// The whole follower, as one pure function.
///
/// [correctedAgoMs] is what stops a correction loop: after a seek the player
/// reports the OLD position for a moment, which reads as more drift, which
/// seeks again, which never settles. See [jamSettleMs].
JamFollow jamFollow({
  required String? localVideoId,
  required double localPosition,
  required bool localPlaying,
  required double localRate,
  bool localBuffering = false,
  required JamTimeline remote,
  required int serverNowMs,
  int correctedAgoMs = 1 << 30,
  double drift = jamDrift,
}) {
  // Nothing is playing in the room yet — a jam that has just been made.
  if (remote.videoId == null) return const JamFollow();

  final target = jamTarget(remote, serverNowMs);

  // A different song: everything else follows from the load, and asking for a
  // seek on a video about to be replaced is a wasted round trip.
  if (localVideoId != remote.videoId) {
    return JamFollow(
      load: remote.videoId,
      seekTo: target,
      setPlaying: remote.playing,
      setRate: remote.rate,
    );
  }

  final settled = correctedAgoMs >= jamSettleMs;
  return JamFollow(
    setPlaying: localPlaying != remote.playing ? remote.playing : null,
    setRate: ((localRate == 0 ? 1 : localRate) - (remote.rate == 0 ? 1 : remote.rate)).abs() > 0.001
        ? remote.rate
        : null,
    // Drift is only meaningful against a player that is actually running: a
    // buffering one is stopped, and its position is where it will resume.
    seekTo: settled && !localBuffering && (localPosition - target).abs() > drift ? target : null,
  );
}

/// Whether what this device just did is worth telling the room about.
///
/// Position is left out on purpose. It advances on its own, and publishing that
/// would be a write a tick per device for something every other device can
/// already work out from the timeline it has.
bool jamChanged(JamTimeline? a, JamTimeline b) {
  if (a == null) return true;
  if (a.videoId != b.videoId || a.playing != b.playing) return true;
  if (((a.rate == 0 ? 1 : a.rate) - (b.rate == 0 ? 1 : b.rate)).abs() > 0.001) return true;
  // A seek: the same song at a position the old timeline does not predict.
  return (jamTarget(a, b.since) - b.position).abs() > 1;
}
