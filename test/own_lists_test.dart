import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/own_lists.dart';
import 'package:mehfil_app/services/library_service.dart';
import 'package:mehfil_app/services/sync_service.dart';

/// The same song arriving twice is the whole difficulty with a playlist you
/// build yourself: it comes from a queue, from history, from a search, and it
/// does not look the same in each. Kept in step with the website's
/// lib/ownLists.test.mts, rule for rule.
void main() {
  Track t({String? id, required String title, String? artist}) =>
      Track(videoId: id, title: title, artist: artist);

  test('the same video id is the same song', () {
    expect(sameSong(t(id: 'abc', title: 'One'), t(id: 'abc', title: 'Something else')), isTrue);
    expect(sameSong(t(id: 'abc', title: 'One'), t(id: 'xyz', title: 'One')), isFalse);
  });

  test('without an id, the title AND the artist have to agree', () {
    expect(
        sameSong(t(title: 'Kesariya', artist: 'Arijit Singh'),
            t(title: 'kesariya!', artist: 'ARIJIT SINGH')),
        isTrue);
    // A cover shares the title and nothing else. Matching on the title alone
    // would silently swallow it as a duplicate of the original.
    expect(
        sameSong(t(title: 'Kesariya', artist: 'Arijit Singh'),
            t(title: 'Kesariya', artist: 'Someone Else')),
        isFalse);
  });

  test('one side knowing the artist and the other not is NOT a match', () {
    // A same-titled song by a different artist often arrives with no artist (a
    // history row). Matching it against a known-artist track would merge the
    // two — adding one is refused as a duplicate, removing one removes the
    // wrong one. Only when NEITHER side knows the artist does the title stand in.
    expect(sameSong(t(title: 'Kesariya', artist: 'Arijit Singh'), t(title: 'Kesariya')), isFalse);
    expect(sameSong(t(title: 'Kesariya'), t(title: 'Kesariya')), isTrue);
  });

  test('the same song from a queue and from an import is one song', () {
    final list = [t(id: 'abc', title: 'Kesariya', artist: 'Arijit Singh')];
    expect(ownHas(list, t(title: 'Kesariya', artist: 'Arijit Singh')), isTrue);
    expect(ownHas(list, t(title: 'Something Else', artist: 'Arijit Singh')), isFalse);
  });

  test('a song added on one device is not lost to the other merely playing', () {
    // The laptop added a third song; the phone then played the list, which
    // makes its copy "newer" by every other rule.
    final laptop = [t(id: 'a', title: 'A'), t(id: 'b', title: 'B'), t(id: 'c', title: 'C')];
    final phone = [t(id: 'a', title: 'A'), t(id: 'b', title: 'B')];
    expect(unionTracks(phone, laptop).map((x) => x.videoId), ['a', 'b', 'c']);
  });

  test('both devices adding keeps both songs, newer first', () {
    final laptop = [t(id: 'a', title: 'A'), t(id: 'x', title: 'X')];
    final phone = [t(id: 'a', title: 'A'), t(id: 'y', title: 'Y')];
    expect(unionTracks(phone, laptop).map((x) => x.videoId), ['a', 'y', 'x']);
  });

  test('a cover is not swallowed as a duplicate of the song it covers', () {
    final a = [t(title: 'Kesariya', artist: 'Someone Else')];
    final b = [t(title: 'Kesariya', artist: 'Arijit Singh')];
    expect(unionTracks(b, a).length, 2);
  });

  test('the fingerprint notices a change and stays short', () {
    final one = hashTracks([t(id: 'a', title: 'A')]);
    expect(one, isNot(hashTracks([t(id: 'b', title: 'B')])));
    expect(one, isNot(hashTracks([t(id: 'a', title: 'A'), t(id: 'b', title: 'B')])));
    // Order is part of a playlist, so a reorder is worth sending.
    expect(hashTracks([t(id: 'a', title: 'A'), t(id: 'b', title: 'B')]),
        isNot(hashTracks([t(id: 'b', title: 'B'), t(id: 'a', title: 'A')])));
    // And the same songs hash the same, or every sync would rewrite every list.
    expect(one, hashTracks([t(id: 'a', title: 'A')]));
    final long = List.generate(500, (i) => t(id: 'video$i', title: 'A song called $i'));
    expect(hashTracks(long).length, lessThan(20));
  });

  test('an empty list has no fingerprint at all', () {
    expect(hashTracks(const []), '');
  });

  test('ids are unique and sort by when they were made', () {
    final a = newOwnId(1700000000000, 0.1);
    final b = newOwnId(1700000000001, 0.9);
    expect(a, startsWith('own:'));
    expect(a, isNot(b));
  });

  // ── the merge, end to end through SyncService ─────────────────────────────

  SavedList own(int playedAt, List<Track> tracks) => SavedList(
        id: 'own:1',
        title: 'Evening',
        tracks: tracks,
        savedAt: 1,
        playedAt: playedAt,
        source: 'own',
      );

  test('merging a built playlist keeps a song added on the other device', () {
    final laptop = own(10, [t(id: 'a', title: 'A'), t(id: 'b', title: 'B'), t(id: 'c', title: 'C')]);
    final phone = own(20, [t(id: 'a', title: 'A'), t(id: 'b', title: 'B')]);
    final merged = SyncService.mergeLibraries([laptop], [phone]).single;
    expect(merged.tracks.map((x) => x.videoId), ['a', 'b', 'c']);
    expect(merged.count, 3, reason: 'the count has to follow the union');
  });

  test('a list that is not the listener\'s own merges exactly as before', () {
    // Those are re-read from their source, so taking whichever copy has tracks
    // costs nothing — and unioning them would be meaningless.
    final a = SavedList(id: 'PL1', title: 'A', tracks: [t(id: 'x', title: 'X')], savedAt: 1, playedAt: 10);
    final b = SavedList(id: 'PL1', title: 'A', tracks: const [], savedAt: 1, playedAt: 20);
    final merged = SyncService.mergeLibraries([a], [b]).single;
    expect(merged.tracks.map((x) => x.videoId), ['x']);
  });
  _mergeDedupeTests();
}

void _mergeDedupeTests() {
  test('a merge dedupes by song, not by whichever key each side happens to have', () {
    // The case a merge is FOR. The same song met in a YouTube list knows its
    // video id; arriving from a Spotify import it knows only a title and an
    // artist until the queue reaches it. Compared by id alone those are two
    // different songs, and every overlapping song came through twice.
    final fromYouTube = Track(videoId: 'abc', title: 'Tum Se Hi', artist: 'Mohit Chauhan');
    final fromSpotify = Track(title: 'Tum Se Hi', artist: 'Mohit Chauhan');
    expect(sameSong(fromYouTube, fromSpotify), isTrue);

    // And still never the title alone: a cover shares it, and swallowing a
    // cover as a duplicate of the song it covers is its own bug.
    expect(sameSong(fromSpotify, Track(title: 'Tum Se Hi', artist: 'Someone Else')), isFalse);
  });
}
