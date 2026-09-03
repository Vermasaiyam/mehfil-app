import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

/// Splitting a joined credit into individual artists for the "open this artist"
/// sheet. Kept in step with the website's lib/format.test.mts.
void main() {
  test('a comma/ampersand/x/feat credit splits into its artists', () {
    expect(artistNames('Ikka, Dino James & Badshah'),
        ['Ikka', 'Dino James', 'Badshah']);
    expect(artistNames('Lashcurry x Aditya Pushkarna'),
        ['Lashcurry', 'Aditya Pushkarna']);
    expect(artistNames('Arijit Singh feat. Shreya Ghoshal'),
        ['Arijit Singh', 'Shreya Ghoshal']);
    expect(artistNames('Badshah ft Aastha'), ['Badshah', 'Aastha']);
  });

  test('a single plain name is one artist, and blanks/nulls are empty', () {
    expect(artistNames('Arijit Singh'), ['Arijit Singh']);
    expect(artistNames(null), isEmpty);
    expect(artistNames('   '), isEmpty);
  });

  test('duplicates and stray separators are dropped, order kept', () {
    expect(artistNames('Ikka, ikka , Badshah'), ['Ikka', 'Badshah']);
    // A word merely CONTAINING x (not a separator) is not split.
    expect(artistNames('Maxwell'), ['Maxwell']);
  });
}
