import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/songs_service.dart';
import 'package:mehfil_app/state/player_controller.dart';

SongEntry s(String id, {int? played}) =>
    SongEntry(videoId: id, title: id, artist: 'A', playedAt: played);

void main() {
  test('offline backup = cached songs only, most-recently-played first', () {
    final songs = [
      s('a', played: 100),
      s('b', played: 300), // cached, newest
      s('c', played: 200), // NOT cached — excluded
      s('d'), // cached, never played (0) — last
    ];
    final q = PlayerController.offlineBackupQueue(songs, {'a', 'b', 'd'});
    expect(q.map((t) => t.videoId).toList(), ['b', 'a', 'd']);
  });

  test('nothing cached → empty backup (caller then stops, no loop)', () {
    expect(PlayerController.offlineBackupQueue([s('a', played: 1)], <String>{}), isEmpty);
  });
}
