import 'dart:math';

/// Fuzzy matching for the on-device "search your songs" — a Dart port of the
/// website's `lib/fuzzy.ts`, so the app and the web rank the same way.
///
/// Cheap on purpose: a few thousand short strings, one pass each, no index and
/// no package. The website comment on the original applies here too — anything
/// cleverer is more to maintain than the feature is worth.

/// Common precomposed Latin accents → their base letter. Dart has no NFD
/// normaliser, so we fold the letters that actually turn up in titles instead
/// of decomposing (the website does `.normalize('NFD')`; the visible result is
/// the same: "Amour" finds "Amoúr"). Devanagari has no case or accents to fold.
const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
};

/// Anything that is not a letter, number, or combining mark. Marks (`\p{M}`)
/// are KEPT: Devanagari vowel signs are marks, and stripping them folds
/// "सुर में डूबा" to "स र म ड ब" so no Hindi search matches — a real bug the
/// website hit and documented.
final _nonWord = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);

/// Fold a string to what a search should compare: lowercase, Latin accents
/// removed, punctuation collapsed to single spaces — so "Tere Vaaste (From …)"
/// is the same string as "tere vaaste".
String fold(String value) {
  final lower = value.toLowerCase();
  final buf = StringBuffer();
  for (final ch in lower.split('')) {
    buf.write(_accents[ch] ?? ch);
  }
  return buf.toString().replaceAll(_nonWord, ' ').trim();
}

/// How well [query] matches [text], 0 for not at all. Higher is better.
///
/// Four tiers, genuinely different qualities of match — ranking them by one
/// number is what makes the results feel right:
///   - exact, or the text starts with the query — what you meant;
///   - the query starts a word inside the text — what you meant;
///   - the text contains the query — probably what you meant;
///   - the query's letters appear in order — a typo, or half-remembered.
int score(String query, String text) {
  final q = fold(query);
  final t = fold(text);
  if (q.isEmpty || t.isEmpty) return 0;

  if (t == q) return 1000;
  if (t.startsWith(q)) return 900 - min(t.length - q.length, 100);

  // A word boundary counts as a start: "vaaste" should find "Tere Vaaste"
  // nearly as strongly as "tere" does.
  final atWord = t.indexOf(' $q');
  if (atWord >= 0) return 800 - min(atWord, 100);

  final at = t.indexOf(q);
  if (at >= 0) return 600 - min(at, 100);

  // Subsequence: every letter of the query, in order, anywhere. Scored by how
  // tightly packed the run is, so a compact match beats one strewn across a
  // long title. Never lets a loose subsequence outrank a real substring hit.
  var i = 0, first = -1, last = -1;
  for (var j = 0; j < t.length && i < q.length; j++) {
    if (t[j] == q[i]) {
      if (first < 0) first = j;
      last = j;
      i++;
    }
  }
  if (i < q.length) return 0;

  final spread = last - first + 1;
  return max(1, 400 - min(spread - q.length, 380));
}
