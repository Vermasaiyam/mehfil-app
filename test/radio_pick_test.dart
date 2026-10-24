import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/state/player_controller.dart';

List<Track> songs(String prefix, int n) =>
    List.generate(n, (i) => Track(title: '$prefix$i', artist: 'A'));

List<String> titles(List<Track> ts) => ts.map((t) => t.title).toList();

void main() {
  test('the same seeds give a different radio each run', () {
    final lists = [songs('a', 50), songs('b', 50)];
    final one = PlayerController.pickRadio(lists,
        recent: <String>{}, random: Random(1));
    final two = PlayerController.pickRadio(lists,
        recent: <String>{}, random: Random(99));
    expect(one, hasLength(20));
    expect(titles(one), isNot(titles(two)));
    // …and not merely reordered: the sets differ too.
    expect(titles(one).toSet().difference(titles(two).toSet()), isNotEmpty);
  });

  test('recently played songs are left out', () {
    final recent = {for (final t in songs('a', 10)) songTitleKey(t.title)};
    final out = PlayerController.pickRadio([songs('a', 50)],
        recent: recent, random: Random(7));
    expect(out.where((t) => recent.contains(songTitleKey(t.title))), isEmpty);
  });

  test('a small catalogue still fills up, repeats and all', () {
    final recent = {for (final t in songs('a', 5)) songTitleKey(t.title)};
    final out = PlayerController.pickRadio([songs('a', 5), songs('a', 5)],
        recent: recent, random: Random(3));
    expect(out, hasLength(5)); // deduped to 5, recency ignored rather than empty
  });
}
