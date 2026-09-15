import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/widgets/artist_row.dart';

/// The artist covers kept on disk: what survives a launch, and what is dropped.
void main() {
  test('reads back what was written', () {
    final m = {'Arijit Singh': 'https://art/a.jpg', 'Divine': 'https://art/d.jpg'};
    expect(decodeArtCache(encodeArtCache(m)), m);
  });

  test('blank, missing and non-string values are ignored, not shown as covers', () {
    expect(decodeArtCache(null), isEmpty);
    expect(decodeArtCache(''), isEmpty);
    expect(decodeArtCache('not json'), isEmpty);
    expect(decodeArtCache('[1,2,3]'), isEmpty);
    expect(
      decodeArtCache(jsonEncode({'A': '', 'B': 7, 'C': 'https://art/c.jpg'})),
      {'C': 'https://art/c.jpg'},
    );
  });

  test('stops growing: only the most recent artists are stored', () {
    final many = {for (var i = 0; i < 400; i++) 'artist$i': 'https://art/$i.jpg'};
    final kept = decodeArtCache(encodeArtCache(many));
    expect(kept.length, 300);
    expect(kept.containsKey('artist399'), isTrue); // newest kept
    expect(kept.containsKey('artist0'), isFalse); // oldest dropped
  });
}
