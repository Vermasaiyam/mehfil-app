import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/widgets/now_playing_shelf.dart';

/// The window shown on home starts at the song playing — forty minutes into a
/// list, the top of the playlist is the least useful thing to be shown — and
/// pulls back at the end so the box never renders half empty.
void main() {
  int start(int index, int length) => NowPlayingShelf.windowStart(index, length, 6);

  test('starts at the song playing', () {
    expect(start(0, 25), 0);
    expect(start(7, 25), 7);
  });

  test('pulls back at the end so six rows still fit', () {
    expect(start(24, 25), 19);
    expect(start(20, 25), 19);
  });

  test('a list shorter than the window always starts at the top', () {
    expect(start(0, 3), 0);
    expect(start(2, 3), 0);
    expect(start(5, 6), 0);
  });

  test('a single track', () {
    expect(start(0, 1), 0);
  });
}
