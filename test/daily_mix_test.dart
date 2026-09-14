import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/daily_mix.dart';

/// Kept in step with the website's lib/dailyMix.test.mts — the id rule must
/// match exactly, or the phone and the site save two copies of one mix.
void main() {
  test('a mix id is stable, readable, and never collides on an empty slug', () {
    expect(dailyMixId('Arijit Singh'), 'mehfil:mix:arijit-singh');
    expect(dailyMixId('  arijit  SINGH '), 'mehfil:mix:arijit-singh');
    expect(dailyMixId('A.R. Rahman'), 'mehfil:mix:a-r-rahman');
    final a = dailyMixId('अरिजीत सिंह');
    final b = dailyMixId('श्रेया घोषाल');
    expect(a.startsWith('mehfil:mix:'), isTrue);
    expect(a.length, greaterThan('mehfil:mix:'.length));
    expect(a, isNot(b));
    expect(isDailyMix(a), isTrue);
    expect(isDailyMix('mehfil:mixes'), isFalse);
    expect(dailyMixTitle(' Arijit Singh '), 'Daily Mix · Arijit Singh');
  });

  test('fnv1a matches the website (same UTF-16 code units, same constants)', () {
    // Values from the JS implementation: fnv1a('a') and fnv1a('Arijit Singh').
    expect(fnv1a('a'), 0xe40c292c);
    expect(fnv1a(''), 2166136261);
  });

  test('the order holds for a day, changes the next, and keeps every song', () {
    final songs = List.generate(12, (i) => 's$i');
    final today = dailyMixOrder(songs, 'Arijit Singh', 20000);
    expect(today, dailyMixOrder(songs, 'Arijit Singh', 20000));
    expect(List.of(today)..sort(), List.of(songs)..sort());
    expect(today, isNot(dailyMixOrder(songs, 'Arijit Singh', 20001)));
    expect(today, isNot(dailyMixOrder(songs, 'Diljit Dosanjh', 20000)));
  });

  test('recommended playlists: their own ids, told apart from mixes', () {
    expect(recPlaylistId('punjabi'), 'mehfil:rec:punjabi');
    expect(isRecPlaylist('mehfil:rec:punjabi'), isTrue);
    expect(isRecPlaylist(dailyMixId('Punjabi')), isFalse);
    expect(isAutoList('mehfil:rec:punjabi'), isTrue);
    expect(isAutoList(dailyMixId('Punjabi')), isTrue);
    expect(isAutoList('mehfil:mixes'), isFalse);
    expect(recPlaylistTitle('Punjabi'), 'Best of Punjabi');
  });

  test('each genre fronts a different artist for its cover', () {
    expect(
        coverArtists([
          ['Arijit Singh', 'Pritam'],
          ['Arijit Singh', 'Atif Aslam'],
          ['Arijit Singh'], // nothing else left — keeps its own lead
        ]),
        ['Arijit Singh', 'Atif Aslam', 'Arijit Singh']);
  });

  test("an artist seed keeps that artist's songs; a phrase seed keeps everything", () {
    final hits = [
      (t: 'BTS', a: 'Harkirat Sangha'),
      (t: 'Dynamite', a: 'BTS'),
      (t: 'Butter', a: 'BTS'),
    ];
    String? artist(({String t, String a}) h) => h.a;
    expect(creditedTo(hits, 'BTS', artist).map((h) => h.t), ['Dynamite', 'Butter']);
    // A phrase matches no credit — keep the search as it came.
    expect(creditedTo(hits, 'bhajan', artist).length, 3);
    // An artist nobody here is credited to — keep them rather than nothing.
    expect(creditedTo(hits, 'Adele', artist).length, 3);
  });
}
