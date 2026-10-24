import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_handler.dart';

/// The collapsed notification's buttons. An index past the end is not a
/// cosmetic bug: Android refuses the notification and kills the app.
void main() {
  MediaControl custom(String name) =>
      MediaControl.custom(androidIcon: 'drawable/ic_$name', label: name, name: name);

  test('counts only the controls that become notification buttons', () {
    // The real list: like and repeat are custom (media-session) actions.
    final controls = [
      custom('like'),
      MediaControl.skipToPrevious,
      MediaControl.pause,
      MediaControl.skipToNext,
      custom('repeat'),
    ];
    expect(compactIndices(controls), [0, 1, 2]);
    for (final i in compactIndices(controls)) {
      expect(i, lessThan(controls.where((c) => c.customAction == null).length));
    }
  });

  test('never asks for more buttons than there are', () {
    expect(compactIndices([custom('like'), MediaControl.play]), [0]);
    expect(compactIndices([custom('like')]), isEmpty);
    expect(compactIndices(const []), isEmpty);
  });

  test('shows at most three, which is all Android has room for', () {
    expect(
      compactIndices([
        MediaControl.skipToPrevious,
        MediaControl.pause,
        MediaControl.skipToNext,
        MediaControl.stop,
        MediaControl.rewind,
      ]),
      [0, 1, 2],
    );
  });

  group('a control pressed while a song is loading', () {
    test('a pause during the load is not undone when the load lands', () {
      // The listener pressed pause while the source was still resolving: the
      // play at the end of that load must not start the song anyway.
      expect(startAfterLoad(videoMode: false, intendPlaying: false), isFalse);
    });

    test('a song opened to play still starts on its own', () {
      expect(startAfterLoad(videoMode: false, intendPlaying: true), isTrue);
    });

    test('Theater never starts the audio engine behind the video', () {
      // The video carries the sound there; starting the engine too would play
      // the song twice over itself.
      expect(startAfterLoad(videoMode: true, intendPlaying: true), isFalse);
      expect(startAfterLoad(videoMode: true, intendPlaying: false), isFalse);
    });
  });
}
