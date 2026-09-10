/// Blocks abusive, vulgar and sexual language in user-written text (the
/// feedback box), the way most apps do: the message is refused with a sentence,
/// nothing is stored, and the word list is never shown.
///
/// A TRIPWIRE, not a moderation model. It normalises the usual dodges before
/// matching — leetspeak ("f0ck", "sh!t"), letters spaced or dotted apart
/// ("f u c k", "b.h.e.n.c.h.o.d"), stretched spellings ("fuuuuck"), plurals and
/// verb endings — then checks two lists:
///   words      — matched as whole words only, because they live inside ordinary
///                words too ("ass" in "class", "cunt" in "Scunthorpe", "rape" in
///                "grapes", "randi" in "grandiose").
///   substrings — severe enough, and rare enough inside real words, to be caught
///                anywhere ("fuck", "madarchod"). This list is ALSO enforced by
///                the website's `firestore.rules`, so a client that skips this
///                file is still refused.
/// English and Hinglish (romanised Hindi/Punjabi/Urdu, plus Devanagari). Mirrors
/// mehfil/lib/profanity.ts — a word added here is added there, and the test
/// cases in test/profanity_test.dart match lib/profanity.test.mts.
library;

/// Caught anywhere in the text. KEEP IN STEP with lib/profanity.ts and the
/// regex in the website's firestore.rules.
const severeSubstrings = <String>[
  'fuck', 'nigger', 'nigga', 'faggot', 'asshole', 'bitch', 'pussy', 'slut', 'whore',
  'blowjob', 'handjob', 'dildo', 'masturbat', 'gangbang', 'cocksuck',
  'chutiy', 'bhosdi', 'bhosad', 'madarchod', 'maderchod', 'behenchod', 'bhenchod', 'betichod',
  'gandu', 'gaandu', 'haramkhor', 'bhadwa', 'chinal', 'kutiya',
  'चूतिया', 'चुतिया', 'मादरचोद', 'भोसड़ी', 'गांडू', 'रंडी', 'बहनचोद', 'भेनचोद', 'लौड़ा',
];

/// Matched as whole words (after normalising), with s/es/ed/ing/er endings.
const _words = <String>{
  // English — abuse
  'shit', 'bullshit', 'ass', 'arse', 'bastard', 'cunt', 'dick', 'dickhead', 'cock', 'prick',
  'twat', 'wanker', 'bollocks', 'piss', 'hoe', 'fag', 'fags', 'retard', 'retarded', 'kys',
  'rape', 'rapist', 'raped', 'motherfucker', 'mf', 'stfu', 'wtf', 'fk', 'fck', 'fuk', 'fuq', 'fock', 'phuck',
  // English — sexual
  'sex', 'porn', 'porno', 'boob', 'boobs', 'tit', 'tits', 'titties', 'penis', 'vagina', 'anal',
  'orgasm', 'cum', 'cumming', 'jizz', 'horny', 'nude', 'nudes', 'naked', 'threesome', 'milf',
  'hentai', 'xxx', 'dildo',
  // Hinglish — abuse
  'chut', 'choot', 'chuth', 'chutad', 'bsdk', 'bhsdk', 'bkl', 'madarjaat', 'gaand', 'gand',
  'lauda', 'lavda', 'loda', 'lode', 'lund', 'randi', 'randwa', 'raand', 'harami', 'chod',
  'chodu', 'chodna', 'jhaat', 'jhant', 'tatte', 'hijra', 'bhadwe', 'gashti', 'kamine',
  // Devanagari (whole words)
  'गांड', 'लंड', 'लोड़ा', 'हरामी', 'भड़वा', 'चूत', 'रांड',
};

const _leet = <String, String>{
  '0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't', '8': 'b',
  '@': 'a', r'$': 's', '!': 'i', '+': 't',
};

const _suffixes = ['ing', 'ers', 'er', 'es', 'ed', 's'];

final _leetChars = RegExp(r'[01345784@$!+]');
final _nonLetters = RegExp(r'[^\p{L}\p{M}]+', unicode: true);
final _repeats = RegExp(r'(\p{L})\1+', unicode: true);

/// The sentence shown when a message is refused.
const profanityMessage =
    'Please keep it respectful — that message has language we cannot accept. Edit it and send again.';

/// Lower-cased, leetspeak unwound, split into letter-only tokens.
List<String> _tokens(String text) {
  final mapped = text
      .toLowerCase()
      .replaceAllMapped(_leetChars, (m) => _leet[m[0]] ?? m[0]!)
      .replaceAll('*', _mask); // "f*ck", "ch*tiya": a starred letter stands for any letter
  final raw = mapped.split(_nonLetters).where((t) => t.isNotEmpty).toList();
  // "f u c k" / "b.h.e.n.c.h.o.d": a run of single letters is one word.
  final out = <String>[];
  var run = '';
  for (final t in raw) {
    if (t.length == 1) {
      run += t;
      continue;
    }
    if (run.length > 1) out.add(run);
    run = '';
    out.add(t);
  }
  if (run.length > 1) out.add(run);
  return out..addAll(raw);
}

/// "fuuuuck" → "fuck"; runs of one letter collapsed to a single letter.
String _collapse(String w) => w.replaceAllMapped(_repeats, (m) => m[1]!);

/// A letter (so it survives tokenising) that no word contains.
const _mask = '\u00f8';

/// "føck" against "fuck": every unmasked letter equal, over the whole word for
/// the word list and over the stem for a severe substring ("chøtiya"/"chutiy").
bool _matchesMasked(String w) {
  if (!w.contains(_mask)) return false;
  bool fits(String bad) {
    for (var i = 0; i < bad.length; i++) {
      if (w[i] != _mask && w[i] != bad[i]) return false;
    }
    return true;
  }
  return _words.any((bad) => bad.length == w.length && fits(bad)) ||
      severeSubstrings.any((bad) => bad.length <= w.length && fits(bad));
}

bool _isBadWord(String w) {
  if (_words.contains(w) || _matchesMasked(w)) return true;
  for (final s in _suffixes) {
    if (w.length > s.length + 2 &&
        w.endsWith(s) &&
        _words.contains(w.substring(0, w.length - s.length))) {
      return true;
    }
  }
  return false;
}

bool containsProfanity(String text) {
  final words = _tokens(text);
  if (words.isEmpty) return false;
  for (final w in words) {
    if (_isBadWord(w) || _isBadWord(_collapse(w))) return true;
  }
  final squashed = words.join();
  final squashedCollapsed = _collapse(squashed);
  for (final s in severeSubstrings) {
    if (squashed.contains(s) || squashedCollapsed.contains(s)) return true;
  }
  return false;
}
