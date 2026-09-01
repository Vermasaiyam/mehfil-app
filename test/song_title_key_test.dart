import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

void main() {
  group('songTitleKey', () {
    test('collapses parenthetical / punctuation variants of the same song', () {
      expect(songTitleKey('Tum Hi Ho'),
          songTitleKey('Tum Hi Ho (From "Aashiqui 2")'));
      expect(songTitleKey('Apna Bana Le'), songTitleKey('Apna  Bana—Le!'));
      expect(songTitleKey('Dhun'), songTitleKey('Dhun (From "Saiyaara")'));
    });

    test('keeps genuinely different titles apart', () {
      expect(songTitleKey('Gehra Hua') == songTitleKey('Tum Hi Ho'), isFalse);
    });

    test('empty for a title with no letters or digits', () {
      expect(songTitleKey('   '), '');
      expect(songTitleKey('(instrumental)'), '');
    });
  });
}
