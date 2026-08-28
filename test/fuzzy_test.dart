import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/fuzzy.dart';

void main() {
  group('fold', () {
    test('lowercases, drops punctuation, folds Latin accents', () {
      expect(fold('Tere Vaaste (From "Zara Hatke")'), 'tere vaaste from zara hatke');
      expect(fold('Amoúr'), 'amour');
    });

    test('keeps Devanagari matras (marks are not punctuation)', () {
      // "सुर" must stay one word — stripping the matra would split it to "स र".
      expect(fold('सुर').contains(' '), isFalse);
    });
  });

  group('score', () {
    test('tiers rank the way the UI needs', () {
      expect(score('tere vaaste', 'Tere Vaaste'), 1000); // exact
      // prefix beats word-boundary substring
      expect(score('tere', 'Tere Vaaste'),
          greaterThan(score('vaaste', 'Tere Vaaste')));
      // word-boundary substring beats a mid-word substring
      expect(score('vaaste', 'Tere Vaaste'),
          greaterThan(score('aste', 'Tere Vaaste')));
      // punctuation between words does not block the word-boundary match
      expect(score('vaaste', 'Tere Vaaste (From "Zara")'), greaterThan(0));
    });

    test('subsequence tolerates typos/half-remembered, ranks below substring', () {
      final sub = score('trvaas', 'Tere Vaaste'); // dropped letters
      expect(sub, greaterThan(0));
      expect(sub, lessThan(score('vaaste', 'Tere Vaaste')));
    });

    test('no match scores zero', () {
      expect(score('xyzzy', 'Tere Vaaste'), 0);
      expect(score('', 'Tere Vaaste'), 0);
    });
  });
}
