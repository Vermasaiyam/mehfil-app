import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

// The cover-photo fallback: own art → videoId thumbnail → playlist placeholder,
// where an EMPTY string counts as absent (the bug — `??` only caught null, so a
// blank artUrl showed no cover even with a videoId thumbnail available).
void main() {
  test('own art wins when present', () {
    expect(Track(title: 'x', artUrl: 'http://a/cover.jpg', videoId: 'vid').thumbnail,
        'http://a/cover.jpg');
  });

  test('empty artUrl falls through to the videoId thumbnail', () {
    expect(Track(title: 'x', artUrl: '', videoId: 'vid').thumbnail,
        'https://i.ytimg.com/vi/vid/mqdefault.jpg');
  });

  test('null artUrl falls through to the videoId thumbnail', () {
    expect(Track(title: 'x', videoId: 'vid').thumbnail,
        'https://i.ytimg.com/vi/vid/mqdefault.jpg');
  });

  test('no art and no video → playlist placeholder, then empty', () {
    expect(Track(title: 'x', artUrl: '', listArt: 'http://a/list.jpg').thumbnail,
        'http://a/list.jpg');
    expect(Track(title: 'x', artUrl: '', listArt: '').thumbnail, '');
    expect(Track(title: 'x').thumbnail, '');
  });
}
