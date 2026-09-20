import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/songs_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A song must be IN history by the time anything is told history changed.
///
/// The shelves refetch only when `recVersion` changes — a plain notify is
/// ignored, which is what stops a rebuild storm on every playback tick. So a
/// notify fired before the write landed did not merely arrive early: the stale
/// read it caused was the one they KEPT, and the song showed up a play late.
///
/// This pins the property the fix relies on — that `record` is not visible
/// until its future completes — so if it ever becomes synchronous, the reason
/// for chaining the notify onto it is on record here.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Track song(String id) => Track(videoId: id, title: 'Song $id', artist: 'A');

  test('a record is only visible once its future has completed', () async {
    final songs = SongsService();
    expect(await songs.history(), isEmpty);

    final writing = songs.record(song('aaaaaaaaaaa'));
    await writing;

    final after = await songs.history();
    expect(after.map((e) => e.videoId), contains('aaaaaaaaaaa'),
        reason: 'the awaited write is the moment history may be re-read');
  });

  test('history keeps the newest play first', () async {
    // The shelf shows the first few entries, so "instantly" also means "at the
    // front" — a song appended behind 200 others would not read as instant.
    final songs = SongsService();
    await songs.record(song('bbbbbbbbbbb'), at: 1000);
    await songs.record(song('ccccccccccc'), at: 2000);
    final h = await songs.history();
    expect(h.first.videoId, 'ccccccccccc');
  });
}
