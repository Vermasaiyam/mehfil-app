import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jam.dart';

JamTimeline line({
  String? videoId = 'abc',
  String? title,
  String? artist,
  double position = 30,
  int since = 1000000,
  bool playing = true,
  double rate = 1,
}) =>
    JamTimeline(
      videoId: videoId,
      title: title,
      artist: artist,
      position: position,
      since: since,
      playing: playing,
      rate: rate,
    );

void main() {
  test('a code cannot contain a character anyone would misread aloud', () {
    for (final bad in ['I', 'O', '0', '1', '8', 'B']) {
      expect(jamAlphabet.contains(bad), isFalse, reason: '$bad is in the alphabet');
    }
    expect(jamCode(Random(1)).length, jamCodeLength);
    // The website's alphabet, character for character: a code read out from a
    // laptop has to be typeable into a phone.
    expect(jamAlphabet, 'ACDEFGHJKLMNPQRSTUVWXYZ2345679');
  });

  test('a code is read the way somebody types it, and refused when it is wrong', () {
    expect(readJamCode('acdefg'), 'ACDEFG');
    expect(readJamCode('  ACD-EFG '), 'ACDEFG');
    expect(readJamCode('ACDEF'), isNull);
    expect(readJamCode('ACDEFGH'), isNull);
    expect(readJamCode('ACDEF0'), isNull);
    expect(readJamCode('ACDEFI'), isNull);
  });

  test('a jam link carries its code', () {
    expect(jamFromUrl('https://mehfilmusic.vercel.app/?jam=ACDEFG'), 'ACDEFG');
    expect(jamFromUrl('https://mehfilmusic.vercel.app/?im=x&jam=acdefg&v=1'), 'ACDEFG');
    expect(jamFromUrl('https://mehfilmusic.vercel.app/'), isNull);
    expect(jamFromUrl('https://mehfilmusic.vercel.app/?jam=nope'), isNull);
  });

  test('who may change what the room hears', () {
    expect(canControl(host: 'h', open: false, uid: 'h'), isTrue);
    expect(canControl(host: 'h', open: false, uid: 'g'), isFalse);
    expect(canControl(host: 'h', open: true, uid: 'g'), isTrue);
    // Signed out is not "everyone" — there is nobody to attribute a change to.
    expect(canControl(host: 'h', open: true, uid: null), isFalse);
  });

  test('the timeline says where the song is, and a paused room is frozen', () {
    expect(jamTarget(line(), 1000000), 30);
    expect(jamTarget(line(), 1010000), 40);
    expect(jamTarget(line(rate: 2), 1010000), 50);
    expect(jamTarget(line(playing: false), 1999999), 30);
    // A device whose clock is behind the server must never be asked for a
    // negative time — the player refuses it and stays where it was.
    expect(jamTarget(line(position: 2), 990000), 0);
  });

  test('a device on another song loads it and lands at the right second', () {
    final f = jamFollow(
      localVideoId: 'old',
      localPosition: 12,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1005000,
    );
    expect(f.load, 'v:abc'); // the song's identity key, not a bare id
    expect(f.seekTo, 35);
    expect(f.setPlaying, isTrue);
  });

  test('an audio-only song (no videoId) still syncs, keyed by title+artist', () {
    // The host is on a JioSaavn song with no videoId; a guest on another song
    // must still be told to load it — keying on videoId alone would drop it.
    final f = jamFollow(
      localVideoId: 'old',
      localTitle: 'Old Song',
      localPosition: 12,
      localPlaying: true,
      localRate: 1,
      remote: line(videoId: null, title: 'Kesariya', artist: 'Arijit Singh'),
      serverNowMs: 1005000,
    );
    expect(f.load, 's:kesariya|arijit singh');
    expect(f.setPlaying, isTrue);

    // Same song by identity (guest resolved it, has no id yet) → left alone.
    final settled = jamFollow(
      localVideoId: null,
      localTitle: 'Kesariya',
      localArtist: 'Arijit Singh',
      localPosition: 35,
      localPlaying: true,
      localRate: 1,
      remote: line(videoId: null, title: 'Kesariya', artist: 'Arijit Singh'),
      serverNowMs: 1005000,
    );
    expect(settled.load, isNull);
  });

  test('a device already in step is left completely alone', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 30.05,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(f.nothing, isTrue);
    expect(f.nudging, isFalse);
  });

  test('a small gap is closed by SPEED, and never by a seek', () {
    // Behind by 300ms: a seek here is a stutter to fix something nobody could
    // point at. Three percent closes it in ten seconds, silently.
    final behind = jamFollow(
      localVideoId: 'abc',
      localPosition: 29.7,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(behind.seekTo, isNull);
    expect(behind.playerRate, closeTo(1 + jamNudge, 1e-9));
    expect(behind.nudging, isTrue);

    final ahead = jamFollow(
      localVideoId: 'abc',
      localPosition: 30.3,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(ahead.playerRate, closeTo(1 - jamNudge, 1e-9));
    expect(0.3 > jamNudgeStart && 0.3 < jamSeek, isTrue);
  });

  test('the nudge keeps going below the start line, and stops at the stop line', () {
    // One threshold would switch on and off around its own boundary for ever.
    final stillGoing = jamFollow(
      localVideoId: 'abc',
      localPosition: 29.85,
      localPlaying: true,
      localRate: 1.03,
      remote: line(),
      serverNowMs: 1000000,
      nudging: true,
    );
    expect(stillGoing.nudging, isTrue, reason: '150ms is under START but over STOP');
    expect(stillGoing.playerRate, isNull, reason: 'already at that speed');

    final done = jamFollow(
      localVideoId: 'abc',
      localPosition: 29.98,
      localPlaying: true,
      localRate: 1.03,
      remote: line(),
      serverNowMs: 1000000,
      nudging: true,
    );
    expect(done.nudging, isFalse);
    expect(done.playerRate, 1, reason: 'back to room speed, not left running fast');
  });

  test('a gap too big for speed is seeked, and the speed put back', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 22,
      localPlaying: true,
      localRate: 1.03,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(f.seekTo, 30);
    expect(f.playerRate, 1, reason: 'never left mid-nudge after a seek');
    expect(8 > jamSeek, isTrue);
  });

  test('a device that just corrected is not corrected again', () {
    JamFollow at(int ago) => jamFollow(
          localVideoId: 'abc',
          localPosition: 22,
          localPlaying: true,
          localRate: 1,
          remote: line(),
          serverNowMs: 1000000,
          correctedAgoMs: ago,
        );
    expect(at(200).seekTo, isNull);
    expect(at(jamSettleMs).seekTo, 30);
  });

  test('a buffering device is stopped, not behind', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 22,
      localPlaying: true,
      localRate: 1,
      localBuffering: true,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(f.seekTo, isNull);
    expect(f.nudging, isFalse);
  });

  test('a paused room leaves nobody running fast', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 40,
      localPlaying: false,
      localRate: 1.03,
      remote: line(playing: false),
      serverNowMs: 1999999,
    );
    expect(f.seekTo, isNull);
    expect(f.playerRate, 1);
  });

  test('play, pause and the room speed are followed', () {
    expect(
      jamFollow(
        localVideoId: 'abc',
        localPosition: 30,
        localPlaying: true,
        localRate: 1,
        remote: line(playing: false),
        serverNowMs: 1000000,
      ).setPlaying,
      isFalse,
    );
    expect(
      jamFollow(
        localVideoId: 'abc',
        localPosition: 30,
        localPlaying: true,
        localRate: 1,
        remote: line(rate: 1.5),
        serverNowMs: 1000000,
      ).playerRate,
      1.5,
    );
  });

  test('a jam with nothing playing asks for nothing', () {
    expect(
      jamFollow(
        localVideoId: 'abc',
        localPosition: 5,
        localPlaying: true,
        localRate: 1,
        remote: line(videoId: null),
        serverNowMs: 1000000,
      ).nothing,
      isTrue,
    );
  });

  test('only real changes are published — position alone is not one', () {
    final before = line();
    expect(jamChanged(before, line(position: 40, since: 1010000)), isFalse);
    expect(jamChanged(before, line(playing: false)), isTrue);
    expect(jamChanged(before, line(videoId: 'other')), isTrue);
    expect(jamChanged(before, line(rate: 1.5)), isTrue);
    expect(jamChanged(before, line(position: 90, since: 1010000)), isTrue);
    expect(jamChanged(null, line()), isTrue);
  });
}
