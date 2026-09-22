import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/data/taste_genres.dart';
import 'package:mehfil_app/services/market.dart';

/// Kept in step with the website's lib/tasteGenres.test.mts.
void main() {
  _globalMarketTests();
  _playedGenreTests();

  test('every genre has its own search terms for its "Best of" playlist', () {
    for (final g in kGenres) {
      final q = kGenreQueries[g.id];
      expect(q, isNotNull, reason: '${g.id} needs search terms');
      expect(q!.length, greaterThanOrEqualTo(3), reason: g.id);
      expect(q.every((s) => s.trim().isNotEmpty), isTrue, reason: g.id);
      expect(genreQueries(g, Market.india), q);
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

/// The global picker is the same genres in another order — never a shorter
/// list. Somebody in Toronto looking for Bollywood must still find it.
/// Mirrors the website's lib/tasteGenres.test.mts.
void _globalMarketTests() {
  test('every genre survives the trip abroad, in a different order', () {
    final here = genresFor(Market.india);
    final away = genresFor(Market.global);
    expect(here, same(kGenres), reason: 'the Indian order is the list itself');
    expect(
      away.map((g) => g.id).toList()..sort(),
      here.map((g) => g.id).toList()..sort(),
    );
    expect(away.first.id, 'pop', reason: 'global leads with global pop');
    expect(away.any((g) => g.id == 'bollywood'), isTrue);
    expect(away.indexWhere((g) => g.id == 'bollywood'), greaterThan(5));
  });

  test('the genres whose artists were Indian get global ones', () {
    final away = {for (final g in genresFor(Market.global)) g.id: g.artists};
    expect(away['hiphop'], contains('Kendrick Lamar'));
    expect(away['hiphop'], isNot(contains('Divine')));
    // A genre that was already global is left alone, and the Indian list is
    // untouched by any of it.
    expect(away['kpop'], kGenres.firstWhere((g) => g.id == 'kpop').artists);
    expect(kGenres.firstWhere((g) => g.id == 'hiphop').artists, contains('Divine'));
  });

  test('global seeds are artist names, never descriptions', () {
    // JioSaavn's search is weighted to India: "top english songs" returns Kiya
    // Kiya, "pop hits" returns Popat Bole. A global seed has to be a NAME.
    final described = RegExp(r'\b(hits|songs|top|trending|party|best|new|latest)\b', caseSensitive: false);
    for (final seed in popularSeedsFor(Market.global)) {
      expect(described.hasMatch(seed), isFalse, reason: seed);
    }
    for (final g in genresFor(Market.global)) {
      final indian = kGenres.firstWhere((x) => x.id == g.id).artists;
      if (identical(indian, g.artists)) continue; // unchanged genre
      for (final q in genreQueries(g, Market.global)) {
        expect(g.artists, contains(q), reason: '${g.id} should search its own artists');
      }
    }
  });

  test('an Indian genre keeps its own words in both markets', () {
    final devotional = genresFor(Market.global).firstWhere((g) => g.id == 'devotional');
    expect(genreQueries(devotional, Market.global), kGenreQueries['devotional']);
  });

  test('a taste picked in one market still edits in the other', () {
    // Picked in Delhi (Divine, from the Indian hip-hop list), reopened in
    // Toronto where that list is Kendrick Lamar's. It must come back ticked.
    final seed = tasteForEditing(['hiphop'], ['Divine', 'Kendrick Lamar']);
    expect(seed.artists, ['Divine', 'Kendrick Lamar']);
  });
}

/// Somebody who skipped the wizard has picked nothing, so the only thing that
/// can personalise their Recommended row is what they actually played.
/// Mirrors the website's lib/tasteGenres.test.mts.
void _playedGenreTests() {
  test('the genres somebody plays are read back from their artists', () {
    expect(genresFromArtists(['Kendrick Lamar']), ['hiphop']);
    // Most-played genre first: two hip-hop artists outrank one rock one.
    final ranked = genresFromArtists(['Coldplay', 'Kendrick Lamar', 'Travis Scott']);
    expect(ranked.first, 'hiphop');
    expect(ranked, contains('rock'));
  });

  test('an artist is matched in EVERY market, not just this one', () {
    // An American playing Divine is listening to hip-hop; the global hip-hop
    // list has never heard of him.
    expect(genresFromArtists(['Divine']), contains('hiphop'));
    expect(genresFromArtists(['Arijit Singh']), contains('bollywood'));
  });

  test('listening to nobody implies nothing', () {
    expect(genresFromArtists(const []), isEmpty);
    expect(genresFromArtists(['', '   ']), isEmpty);
    expect(genresFromArtists(['Somebody Nobody Has Heard Of']), isEmpty);
  });
}
