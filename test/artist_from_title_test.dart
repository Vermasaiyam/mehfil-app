import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

void main() {
  group('artistFromVideoTitle', () {
    test('reads the artist from Song | Artist | Show titles', () {
      expect(artistFromVideoTitle('Chitthi | QK, UK Rapi Boy | Hustle 2.0', 'T-Series'),
          'QK, UK Rapi Boy');
      expect(artistFromVideoTitle('Chehre | MC SQUARE | Hustle 2.0', 'T-Series'),
          'MC SQUARE');
      expect(artistFromVideoTitle('Goodbye | Lekhak | MTV Hustle 03 REPRESENT', 'Sony'),
          'Lekhak');
      expect(artistFromVideoTitle('Paardarshi | Lashcurry | MTV Hustle 4', 'Sony'),
          'Lashcurry');
    });

    test('leaves ambiguous two-part and plain titles alone', () {
      expect(artistFromVideoTitle('Kesariya', 'T-Series'), isNull);
      expect(artistFromVideoTitle('Song Name | T-Series', 'T-Series'), isNull);
      expect(artistFromVideoTitle('Song Name (Official Video)', 'T-Series'), isNull);
    });

    test('rejects the uploader label sitting in the middle', () {
      expect(artistFromVideoTitle('Song | T-Series | Album', 'T-Series'), isNull);
      // normalised compare: punctuation/spacing differences still count as equal
      expect(artistFromVideoTitle('Song | t series | Album', 'T-Series'), isNull);
    });

    test('rejects descriptor words in the artist slot', () {
      expect(artistFromVideoTitle('Song | Official Video | Label', 'X'), isNull);
      expect(artistFromVideoTitle('Song | Audio | Label', 'X'), isNull);
      expect(artistFromVideoTitle('Song | Lyrical | Label', 'X'), isNull);
    });
  });
}
