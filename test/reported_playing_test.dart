import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// What the notification says is playing, while the thing that will make the
/// sound is still being built.
void main() {
  bool video({bool? says, bool intend = true}) => reportedPlaying(
      videoMode: true,
      videoSays: says,
      audioPlaying: false,
      loading: false,
      intendPlaying: intend);

  bool audio({bool playing = false, bool loading = false, bool intend = true}) =>
      reportedPlaying(
          videoMode: false,
          videoSays: null,
          audioPlaying: playing,
          loading: loading,
          intendPlaying: intend);

  group('video mode', () {
    test('the video is believed once it has an answer', () {
      expect(video(says: true), isTrue);
      expect(video(says: false), isFalse);
    });

    test('a video that says it is paused is paused, whatever was intended', () {
      // The listener pressed pause on the video itself — intent is stale.
      expect(video(says: false, intend: true), isFalse);
    });

    test('no video yet falls back to the intent', () {
      // A video-only song opening: Theater has decided to play but its
      // controller is still resolving and initialising. Saying "paused" here is
      // what froze the notification at 0:00 for the whole of that wait.
      expect(video(says: null, intend: true), isTrue);
      expect(video(says: null, intend: false), isFalse);
    });
  });

  group('audio mode', () {
    test('a playing engine is playing', () {
      expect(audio(playing: true), isTrue);
    });

    test('a loading engine is optimistic only while a play was intended', () {
      expect(audio(loading: true, intend: true), isTrue);
      expect(audio(loading: true, intend: false), isFalse);
    });

    test('an idle engine nobody asked to play is paused', () {
      expect(audio(), isFalse);
    });
  });
}
