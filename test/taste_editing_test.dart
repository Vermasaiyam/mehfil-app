import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/data/taste_genres.dart';
import 'package:mehfil_app/services/market.dart';

/// Reopening "Update your taste" must start from what is already saved —
/// otherwise changing one genre means re-ticking every other, and a stray Done
/// replaces a full taste with an empty one.
///
/// Kept in step with the website's lib/tasteGenres.test.mts, which asserts the
/// same rules against the same seed list.
void main() {
  test('editing starts from the saved taste, in the order it was left', () {
    final seed = tasteForEditing(
        ['punjabi', 'bollywood'], ['Karan Aujla', 'Arijit Singh']);
    expect(seed.genres, ['punjabi', 'bollywood'], reason: 'order is preserved');
    expect(seed.artists, ['Karan Aujla', 'Arijit Singh']);
  });

  test('first run still opens on an empty picker', () {
    final seed = tasteForEditing([], []);
    expect(seed.genres, isEmpty);
    expect(seed.artists, isEmpty);
  });

  test('a genre that no longer exists is dropped, not written back', () {
    // The saved taste outlives the seed list: a retired genre would render as
    // nothing yet be saved again on Done, haunting the taste forever.
    final seed = tasteForEditing(['bollywood', 'genre-we-retired'], []);
    expect(seed.genres, ['bollywood']);
  });

  test('an artist no longer offered by any kept genre is dropped', () {
    // The wizard already prunes these on Next, so pre-ticking one would show a
    // selection that silently vanishes a screen later.
    final seed = tasteForEditing(['bollywood'], ['Arijit Singh', 'BTS']);
    expect(seed.artists, ['Arijit Singh'], reason: 'BTS is K-Pop, not Bollywood');
  });

  test('duplicates in a saved taste collapse', () {
    final seed = tasteForEditing(['pop', 'pop'], ['Dua Lipa', 'Dua Lipa']);
    expect(seed.genres, ['pop']);
    expect(seed.artists, ['Dua Lipa']);
  });

  test('what the wizard saves survives a round trip unchanged', () {
    // The property that matters end to end: open, press through, nothing moved.
    final genres = kGenres.take(3).map((g) => g.id).toList();
    final artists = [
      for (final id in genres) ...genreById(id, Market.india)!.artists.take(2),
    ];
    final once = tasteForEditing(genres, artists);
    final twice = tasteForEditing(once.genres, once.artists);
    expect(twice.genres, once.genres);
    expect(twice.artists, once.artists);
    expect(once.genres, genres);
  });
}
