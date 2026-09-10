import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/profanity.dart';

/// The feedback box refuses abusive, vulgar and sexual language — including the
/// usual dodges — while leaving ordinary, even blunt, reviews alone. The same
/// cases live in the website's lib/profanity.test.mts.
void main() {
  test('blocks abuse, slurs and sexual language, English and Hinglish', () {
    for (final s in [
      'this app is shit',
      'Fuck this player',
      'what a bitch of an app',
      'you are a chutiya developer',
      'madarchod app crashes',
      'bhenchod kuch chalta nahi',
      'send nudes',
      'porn site hai kya',
      'ये app चूतिया है',
      'kys',
    ]) {
      expect(containsProfanity(s), isTrue, reason: s);
    }
  });

  test('sees through leetspeak, spaced letters, stretched spelling and endings', () {
    for (final s in [
      'f0ck this',
      'sh!t app',
      'f u c k',
      'b.h.e.n.c.h.o.d',
      'fuuuuuuck',
      'FUCKING useless',
      'bitches',
      'ch*tiya',
      r'a$$hole',
    ]) {
      expect(containsProfanity(s), isTrue, reason: s);
    }
  });

  test('leaves ordinary reviews alone, including words that contain bad words', () {
    for (final s in [
      'Great app. Love it.',
      'The bass is class, and the assistant is helpful',
      'Scunthorpe United fans will enjoy this',
      'Grapes and drapes, a grandiose title',
      'This sexy beat is damn good, hell yes',
      'The Dickens audiobook plays fine',
      'Peacock feathers on the cover art',
      'Dr. Reddy said hello at 10.30',
      'Made in 2024, version 1.4.3',
      '',
    ]) {
      expect(containsProfanity(s), isFalse, reason: s);
    }
  });
}
