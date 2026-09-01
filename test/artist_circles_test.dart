import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/state/player_controller.dart';

typedef _A = ({String name, String? art});

void main() {
  group('dedupeArtists', () {
    test('keeps first of each name; a played cover beats a later art-less seed', () {
      final out = dedupeArtists(<_A>[
        (name: 'Arijit Singh', art: 'cover.jpg'), // played, has art
        (name: 'Diljit Dosanjh', art: null),
        (name: 'arijit singh', art: null), // same artist, art-less seed → dropped
      ], 12);
      expect(out.map((a) => a.name), ['Arijit Singh', 'Diljit Dosanjh']);
      expect(out.first.art, 'cover.jpg'); // the cover survived, not the null seed
    });

    test('drops empty names and treats empty art as null', () {
      final out = dedupeArtists(<_A>[
        (name: '  ', art: 'x'),
        (name: 'Lata', art: ''),
      ], 12);
      expect(out.length, 1);
      expect(out.single.name, 'Lata');
      expect(out.single.art, isNull);
    });

    test('caps at the limit, in priority order', () {
      final out = dedupeArtists(
        [for (var i = 0; i < 30; i++) (name: 'A$i', art: null)],
        12,
      );
      expect(out.length, 12);
      expect(out.first.name, 'A0');
      expect(out.last.name, 'A11');
    });
  });
}
