import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/no_links.dart';

// The feedback box blocks links. This tripwire must catch obfuscated links (the
// "dot" word, a space before each dot, a spaced scheme) while leaving ordinary
// prose — sentence boundaries, decimals, abbreviations — alone. Mirrors the web
// and backend guards.
void main() {
  group('containsLink', () {
    test('blocks links, including obfuscated ones', () {
      for (final s in [
        'check https://spam.com now',
        'visit www.spam.net',
        'mehfilmusic .vercel .app', // space-before-dot evasion
        'search mehfilmusic dot vercel dot app', // the "dot" word
        'http : / / spam.io', // spaced scheme
        'go to bit.ly/x',
        'server 192.168.1.10',
        'mail me foo@bar.com',
        't.me/channel',
      ]) {
        expect(containsLink(s), isTrue, reason: 'should block: $s');
      }
    });

    test('leaves ordinary prose alone', () {
      for (final s in [
        'Great app. It works well.', // sentence boundary, not a domain
        'Loving version 2.0 so far',
        'See Dr.Reddy, e.g. the blue one',
        'Rated 4.5 stars, U.S. user',
        'Fixed on 12.31.2024',
        '',
      ]) {
        expect(containsLink(s), isFalse, reason: 'should allow: $s');
      }
    });
  });
}
