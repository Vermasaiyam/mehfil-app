import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jam.dart';

JamTimeline line({
  String? videoId = 'abc',
  double position = 30,
  int since = 1000000,
  bool playing = true,
  double rate = 1,
}) =>
    JamTimeline(
      videoId: videoId,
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
    expect(f.load, 'abc');
    expect(f.seekTo, 35);
    expect(f.setPlaying, isTrue);
  });

  test('small drift is left alone, because the correction is louder than the error', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 30.5,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(f.nothing, isTrue);
    expect(0.5 < jamDrift, isTrue);
  });

  test('real drift is corrected', () {
    final f = jamFollow(
      localVideoId: 'abc',
      localPosition: 22,
      localPlaying: true,
      localRate: 1,
      remote: line(),
      serverNowMs: 1000000,
    );
    expect(f.seekTo, 30);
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
  });

  test('play, pause and speed follow the room', () {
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
      ).setRate,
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
