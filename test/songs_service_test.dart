import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/songs_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// History + liked share one store, and a bad merge would silently drop a play
// or a like across devices — so the merge/dedup is the part that gets a check.
void main() {
  Track t(String id, {String title = 'Song'}) => Track(videoId: id, title: title);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('history de-dupes by song, newest play first', () async {
    final s = SongsService();
    await s.record(t('a'), at: 100);
    await s.record(t('b'), at: 200);
    await s.record(t('a'), at: 300); // replay a — bumps it to the top

    final history = await s.history();
    expect(history.map((e) => e.videoId), ['a', 'b']); // a once, newest first
    expect(history.first.playedAt, 300);
  });

  test('like toggles and survives a reload', () async {
    final s = SongsService();
    expect(await s.toggleLike(t('x')), true); // now liked
    expect(await s.isLiked('x'), true);
    expect(await s.toggleLike(t('x')), false); // unliked
    expect(await s.isLiked('x'), false);

    // A liked-but-never-played song still shows up as liked after a fresh load.
    await s.toggleLike(t('y'));
    final reloaded = SongsService();
    final liked = await reloaded.liked();
    expect(liked.map((e) => e.videoId), ['y']);
  });

  test('merge is a union: newest play wins, either side\'s like sticks',
      () async {
    final s = SongsService();
    await s.record(t('a'), at: 100);
    await s.toggleLike(t('a')); // local: played@100, liked

    await s.merge([
      SongEntry(videoId: 'a', title: 'Song', playedAt: 500), // remote newer play
      SongEntry(videoId: 'b', title: 'Other', likedAt: 50), // remote-only like
    ]);

    final history = await s.history();
    final a = history.firstWhere((e) => e.videoId == 'a');
    expect(a.playedAt, 500); // newest play won
    expect(a.liked, true); // local like kept

    final liked = await s.liked();
    expect(liked.map((e) => e.videoId).toSet(), {'a', 'b'}); // both likes present
  });
}
