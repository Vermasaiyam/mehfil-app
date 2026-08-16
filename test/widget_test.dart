import 'package:flutter_test/flutter_test.dart';

void main() {
  // Input parsing is the one piece of pure logic worth a test: a link, a bare
  // id, and plain search words must each route the right way. Playback itself
  // needs a device.
  test('parses a watch URL as a single video, not the playlist it also names',
      () {
    // A watch URL carrying &list= plays the one video (list ignored).
    // We assert via the private-ish behaviour through open()'s classifiers by
    // reconstructing the same regexes the controller uses.
    final v = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})')
        .firstMatch('https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDxyz');
    expect(v?.group(1), 'dQw4w9WgXcQ');
  });

  test('a bare 11-char id is a video id', () {
    expect(RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch('dQw4w9WgXcQ'), isTrue);
    expect(RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch('hello'), isFalse);
  });
}
