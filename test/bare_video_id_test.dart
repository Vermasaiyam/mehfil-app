import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/state/player_controller.dart';

// The bug: "Mockingbird" is eleven characters of [A-Za-z0-9_-], so searching
// for it opened it as a YouTube video id. The video did not exist, the track
// fell back to a nameless "YouTube video", and the play chain searched the
// catalogue for the word "YouTube" — so the screen named one song while a
// completely different one played.
void main() {
  test('a word somebody typed is a search, not an id', () {
    expect(looksLikeVideoId('Mockingbird'), false); // the reported one
    expect(looksLikeVideoId('Nightingale'), false);
    expect(looksLikeVideoId('heartbreaks'), false);
    expect(looksLikeVideoId('CELEBRATION'), false);
  });

  test('a real video id still opens as one', () {
    expect(looksLikeVideoId('dQw4w9WgXcQ'), true); // digits
    expect(looksLikeVideoId('_OBlgSz8sSM'), true); // an underscore
    expect(looksLikeVideoId('a-b_cdefghi'), true); // a dash
    expect(looksLikeVideoId('kJQP7kiw5Fk'), true);
    expect(looksLikeVideoId('abcDefGhiJk'), true); // capitals in the middle
  });

  test('anything that is not eleven of the right characters is not an id', () {
    expect(looksLikeVideoId('short'), false);
    expect(looksLikeVideoId('way too long to be an id'), false);
    expect(looksLikeVideoId('eleven chr!'), false); // a punctuation mark
    expect(looksLikeVideoId(''), false);
  });
}
