import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/library_service.dart';
import 'package:mehfil_app/services/stats_service.dart';
import 'package:mehfil_app/services/sync_service.dart';

// The merge is the one place a sign-in can silently lose someone's library, so
// it is the part that gets a check. (Ported from the website's sync tests.)
void main() {
  SavedList list(String id,
          {List<Track> tracks = const [],
          String? name,
          int savedAt = 0,
          int? playedAt}) =>
      SavedList(
        id: id,
        title: 'T$id',
        tracks: tracks,
        savedAt: savedAt,
        name: name,
        playedAt: playedAt,
        count: tracks.isEmpty ? 3 : tracks.length,
      );

  test('a remote list arriving track-less keeps its newer metadata', () {
    final merged = SyncService.mergeLibraries(
      [list('a', tracks: [Track(title: 'song')], savedAt: 1)],
      [list('a', name: 'my name', playedAt: 99), list('b', playedAt: 5)],
    );
    final byId = {for (final e in merged) e.id: e};
    expect(byId.keys.toSet(), {'a', 'b'}); // nothing dropped
    // The account's newer copy wins on metadata (a typed name), but the local
    // tracks are grafted back so offline play survives.
    expect(byId['a']!.name, 'my name');
    expect(byId['a']!.tracks, isNotEmpty);
  });

  test('a typed name is never dropped because the other copy lacked one', () {
    final merged = SyncService.mergeLibraries(
      [list('a', name: 'mine', savedAt: 10)],
      [list('a', playedAt: 100)], // newer, but unnamed
    );
    expect(merged.single.name, 'mine');
  });

  test('the same playlist under different ids is merged, not duplicated', () {
    const pl = 'PLrAl6rYgs4IsUj0kUFHDac'; // a realistic-length bare id
    // Website keyed by the bare id; the app by the pasted watch URL — same list.
    final merged = SyncService.mergeLibraries(
      [
        list('https://www.youtube.com/watch?v=abcdefghijk&list=$pl',
            tracks: [Track(title: 'song')], playedAt: 10),
      ],
      [list(pl, name: 'from web', playedAt: 20)],
    );
    expect(merged.length, 1); // collapsed to one
    // The openable id (the URL with list=) is kept so it still plays, and the
    // web copy's newer metadata + the local tracks both survive.
    expect(merged.single.id, contains('list=$pl'));
    expect(merged.single.name, 'from web');
    expect(merged.single.tracks, isNotEmpty);
  });

  test('distinct playlists are left alone', () {
    final merged = SyncService.mergeLibraries(
      [list('PLrAl6rYgs4IsUj0kUFHDac')],
      [list('PLdifferentId0987654321xyz')],
    );
    expect(merged.length, 2);
  });

  test('totals take the larger of each field', () {
    final merged = SyncService.mergeTotals(
      const Stats(songs: 5, seconds: 100, days: 2, lastDay: '2026-08-10'),
      const Stats(songs: 3, seconds: 400, days: 4, lastDay: '2026-08-16'),
    );
    expect(merged.songs, 5); // local higher
    expect(merged.seconds, 400); // remote higher
    expect(merged.days, 4);
    expect(merged.lastDay, '2026-08-16'); // later day wins
  });
}
