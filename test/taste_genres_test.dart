import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/data/taste_genres.dart';

/// Kept in step with the website's lib/tasteGenres.test.mts.
void main() {
  test('every genre has its own search terms for its "Best of" playlist', () {
    for (final g in kGenres) {
      final q = kGenreQueries[g.id];
      expect(q, isNotNull, reason: '${g.id} needs search terms');
      expect(q!.length, greaterThanOrEqualTo(3), reason: g.id);
      expect(q.every((s) => s.trim().isNotEmpty), isTrue, reason: g.id);
      expect(genreQueries(g), q);
    }
    for (final id in kGenreQueries.keys) {
      expect(kGenres.any((g) => g.id == id), isTrue, reason: id);
    }
    // The bug: a devotional list must not be built from film singers' names.
    expect(
        kGenreQueries['devotional']!
            .any((s) => RegExp('Kailash|Hariharan|Paudwal', caseSensitive: false).hasMatch(s)),
        isFalse);
  });
}
