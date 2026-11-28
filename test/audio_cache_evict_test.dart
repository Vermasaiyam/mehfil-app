import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_cache.dart';

void main() {
  group('AudioCache.evictionTargets', () {
    test('drops the oldest non-pinned files past the ceiling', () {
      // 5 files, ceiling 3, none pinned → the 2 oldest go.
      final t = AudioCache.evictionTargets(['a', 'b', 'c', 'd', 'e'], {}, 3);
      expect(t, ['a', 'b']);
    });

    test('pinned downloads are exempt — never counted, never evicted', () {
      // a,b pinned. Only c,d,e count against the ceiling of 2 → e stays, c drops.
      final t = AudioCache.evictionTargets(['a', 'b', 'c', 'd', 'e'], {'a', 'b'}, 2);
      expect(t, ['c']);
      expect(t, isNot(contains('a')));
      expect(t, isNot(contains('b')));
    });

    test('nothing to do when under the ceiling', () {
      expect(AudioCache.evictionTargets(['a', 'b'], {}, 3), isEmpty);
    });

    test('all-pinned cache never evicts, however full', () {
      expect(AudioCache.evictionTargets(['a', 'b', 'c'], {'a', 'b', 'c'}, 1), isEmpty);
    });
  });

  group('AudioCache.evictionTargets by size', () {
    test('drops the oldest until what is left fits, sparing downloads', () {
      final sizes = {'a': 100, 'b': 100, 'c': 100, 'd': 100};
      // 'a' is a pinned download: never counted, never dropped.
      final t = AudioCache.evictionTargets(['a', 'b', 'c', 'd'], {'a'}, 300,
          sizes: sizes, maxBytes: 200);
      expect(t, ['b']);
    });
    test('under the byte ceiling nothing goes, whatever the count', () {
      final t = AudioCache.evictionTargets(['a', 'b'], {}, 300,
          sizes: {'a': 10, 'b': 10}, maxBytes: 1000);
      expect(t, isEmpty);
    });
    test('count and size both apply without listing a file twice', () {
      final t = AudioCache.evictionTargets(['a', 'b', 'c'], {}, 2,
          sizes: {'a': 100, 'b': 100, 'c': 100}, maxBytes: 100);
      expect(t, ['a', 'b']);
    });
  });
}
