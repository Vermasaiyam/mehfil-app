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
}
