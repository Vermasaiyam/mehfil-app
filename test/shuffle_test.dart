import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/audio_handler.dart';

Track _t(String id) => Track(videoId: id, title: id);

void main() {
  group('shuffledWithLead', () {
    test('keeps the lead song first and preserves the whole set', () {
      final tracks = [for (var i = 0; i < 8; i++) _t('s$i')];
      final out = shuffledWithLead(tracks, 3, Random(1));
      expect(out.first.videoId, 's3'); // chosen song leads
      expect(out.length, tracks.length);
      expect(out.map((t) => t.videoId).toSet(),
          tracks.map((t) => t.videoId).toSet()); // nothing lost or duplicated
    });

    test('empty stays empty; a lone song is itself', () {
      expect(shuffledWithLead(const [], 0, Random(1)), isEmpty);
      final one = [_t('only')];
      expect(shuffledWithLead(one, 0, Random(1)).single.videoId, 'only');
    });
  });

  group('reconcileUnshuffled', () {
    test('restores original order for songs still present', () {
      final orig = [_t('a'), _t('b'), _t('c'), _t('d')];
      final shuffled = [orig[2], orig[0], orig[3], orig[1]];
      final back = reconcileUnshuffled(orig, shuffled);
      expect(back.map((t) => t.videoId), ['a', 'b', 'c', 'd']);
    });

    test('drops songs removed while shuffled', () {
      final orig = [_t('a'), _t('b'), _t('c')];
      final current = [orig[2], orig[0]]; // 'b' removed
      expect(reconcileUnshuffled(orig, current).map((t) => t.videoId),
          ['a', 'c']);
    });

    test('appends songs added while shuffled, after the original order', () {
      final orig = [_t('a'), _t('b')];
      final added = _t('z');
      final current = [orig[1], added, orig[0]];
      expect(reconcileUnshuffled(orig, current).map((t) => t.videoId),
          ['a', 'b', 'z']);
    });
  });
}
