import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/resolver.dart';

void main() {
  group('what counts as a song length', () {
    test('an ordinary song keeps its length', () {
      expect(Resolver.songSeconds(213), 213);
      expect(Resolver.songSeconds(Resolver.maxSongSeconds), Resolver.maxSongSeconds);
    });

    test('a live stream reports a broadcast, not a song', () {
      // The lofi radio link pasted on 24 Oct 2026 came back as 121,601,512
      // seconds — about 3.85 years — and that went into the timeline as the
      // song's length. An unknown length is honest; that number was not.
      expect(Resolver.songSeconds(121601512), isNull);
      expect(Resolver.songSeconds(Resolver.maxSongSeconds + 1), isNull);
    });

    test('nothing and nonsense are both unknown', () {
      expect(Resolver.songSeconds(null), isNull);
      expect(Resolver.songSeconds(0), isNull);
      expect(Resolver.songSeconds(-5), isNull);
    });
  });
}
