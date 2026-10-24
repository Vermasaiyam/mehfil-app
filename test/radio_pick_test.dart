import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/state/player_controller.dart';

List<Track> songs(String prefix, int n, {String artist = 'A'}) =>
    List.generate(n, (i) => Track(title: '$prefix$i', artist: artist));

/// One list per artist, so the pool has somebody else to reach for.
List<List<Track>> byArtists(List<String> names, int each) =>
    [for (final a in names) songs(a.toLowerCase(), each, artist: a)];

String? leadOf(Track t) => t.artist;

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

  test('a song they walked out of never comes back', () {
    final skipped = {for (final t in songs('a', 10)) songTitleKey(t.title)};
    final out = PlayerController.pickRadio([songs('a', 50)],
        recent: <String>{}, skipped: skipped, random: Random(7));
    expect(out, hasLength(20));
    expect(out.where((t) => skipped.contains(songTitleKey(t.title))), isEmpty);
  });

  test('a skip outranks "fill the radio" — a thin pool stays short, not wrong', () {
    final all = songs('a', 6);
    final skipped = {for (final t in all.take(4)) songTitleKey(t.title)};
    final out = PlayerController.pickRadio([all],
        recent: <String>{}, skipped: skipped, random: Random(3));
    expect(out, hasLength(2));
    expect(out.where((t) => skipped.contains(songTitleKey(t.title))), isEmpty);
  });

  test('the same artist never plays twice in a row', () {
    final out = PlayerController.pickRadio(byArtists(['A', 'B', 'C', 'D'], 20),
        recent: <String>{}, random: Random(5));
    expect(out, hasLength(20));
    for (var i = 1; i < out.length; i++) {
      expect(leadOf(out[i]), isNot(leadOf(out[i - 1])),
          reason: 'position $i repeats the artist');
    }
  });

  test('no artist takes over a station with plenty of voices', () {
    final names = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'];
    final out = PlayerController.pickRadio(byArtists(names, 20),
        recent: <String>{}, random: Random(11));
    final per = <String?, int>{};
    for (final t in out) {
      per[leadOf(t)] = (per[leadOf(t)] ?? 0) + 1;
    }
    expect(per.values.every((n) => n <= 3), isTrue, reason: '$per');
  });

  test('four voices share twenty slots evenly rather than running short', () {
    final out = PlayerController.pickRadio(byArtists(['A', 'B', 'C', 'D'], 20),
        recent: <String>{}, random: Random(11));
    expect(out, hasLength(20));
    final per = <String?, int>{};
    for (final t in out) {
      per[leadOf(t)] = (per[leadOf(t)] ?? 0) + 1;
    }
    // An even share would be five each, and the last slot or two can go over
    // it: when the only artist still under the share is the one just played,
    // the no-repeat rule wins and somebody else gets an extra song. That is
    // the right trade — a repeated artist is what a listener notices.
    expect(per.values.every((n) => n <= 6), isTrue, reason: '$per');
  });

  test('spacing gives way rather than handing back a short radio', () {
    // One artist, nobody else to reach for: twenty songs still come back.
    final out = PlayerController.pickRadio([songs('a', 50)],
        recent: <String>{}, random: Random(2));
    expect(out, hasLength(20));
  });

  test('a quarter of the radio goes to somebody they have not played', () {
    final out = PlayerController.pickRadio(
        byArtists(['Known1', 'Known2', 'New1', 'New2'], 20),
        recent: <String>{},
        known: {'known1', 'known2'},
        random: Random(4));
    final fresh = out.where((t) => (t.artist ?? '').startsWith('New')).length;
    expect(fresh, greaterThanOrEqualTo(5)); // every 4th slot of 20
  });

  test('with no history nobody is "known", so nothing is forced', () {
    final out = PlayerController.pickRadio(byArtists(['A', 'B'], 20),
        recent: <String>{}, known: const {}, random: Random(8));
    expect(out, hasLength(20));
  });

  test('a small catalogue still fills up, repeats and all', () {
    final recent = {for (final t in songs('a', 5)) songTitleKey(t.title)};
    final out = PlayerController.pickRadio([songs('a', 5), songs('a', 5)],
        recent: recent, random: Random(3));
    expect(out, hasLength(5)); // deduped to 5, recency ignored rather than empty
  });
}
