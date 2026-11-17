import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/blocklist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What will never play. The rules worth pinning are the ones that decide
/// whether a listener hears something they asked never to hear again — and the
/// one that decides whether a blocklist can silence a queue it should not.
Track _t(String id, {String title = 'Song', String? artist}) =>
    Track(videoId: id, title: title, artist: artist);

void main() {
  late BlocklistService list;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    list = BlocklistService.instance..resetForTest();
    await list.load();
  });

  test('nothing is blocked to begin with', () {
    expect(list.isEmpty, isTrue);
    expect(list.isBlocked(_t('a1', artist: 'Arijit Singh')), isFalse);
  });

  test('a blocked song never plays, and nothing else by them is touched',
      () async {
    await list.blockSong(_t('a1', title: 'One', artist: 'Arijit Singh'));
    expect(list.isBlocked(_t('a1', artist: 'Arijit Singh')), isTrue);
    expect(list.isBlocked(_t('a2', artist: 'Arijit Singh')), isFalse);
  });

  test('a blocked artist blocks every song credited to them', () async {
    await list.blockArtist('Arijit Singh');
    expect(list.isBlocked(_t('a1', artist: 'Arijit Singh')), isTrue);
    expect(list.isBlocked(_t('a2', artist: 'Someone Else')), isFalse);
  });

  /// "Arijit Singh, Pritam" is two artists. Blocking one of them must not
  /// depend on who else happens to be on the credit.
  test('a name anywhere in the credit is enough', () async {
    await list.blockArtist('Pritam');
    expect(list.isBlocked(_t('a1', artist: 'Arijit Singh, Pritam')), isTrue);
    expect(list.isBlocked(_t('a2', artist: 'Pritam & Shreya Ghoshal')), isTrue);
    expect(list.isBlocked(_t('a3', artist: 'Arijit Singh feat. Pritam')), isTrue);
  });

  test('case does not matter', () async {
    await list.blockArtist('  ARIJIT singh ');
    expect(list.isBlocked(_t('a1', artist: 'Arijit Singh')), isTrue);
    expect(list.isArtistBlocked('arijit singh'), isTrue);
  });

  /// No fuzzy matching on purpose: hiding songs the listener never chose to
  /// hide is worse than making them block a second spelling.
  test('a different name is a different artist', () async {
    await list.blockArtist('Honey Singh');
    expect(list.isBlocked(_t('a1', artist: 'Yo Yo Honey Singh')), isFalse);
  });

  test('unblocking lets it play again', () async {
    await list.blockSong(_t('a1', artist: 'X'));
    await list.blockArtist('X');
    expect(list.isBlocked(_t('a1', artist: 'X')), isTrue);
    await list.unblockSong('a1');
    await list.unblockArtist('X');
    expect(list.isBlocked(_t('a1', artist: 'X')), isFalse);
    expect(list.isEmpty, isTrue);
  });

  /// The list is the undo, so it has to be readable: an id on its own is not.
  test('a blocked song keeps its words for the list', () async {
    await list.blockSong(_t('a1', title: 'Sitaare', artist: 'Arijit Singh'));
    expect(list.songs, hasLength(1));
    expect(list.songs.first.title, 'Sitaare');
    expect(list.songs.first.artist, 'Arijit Singh');
    expect(list.artists, isEmpty);
  });

  /// An unresolved import entry has no id yet — there is nothing to match on,
  /// and storing an empty key would block every other track without one.
  test('a track with no id cannot be blocked', () async {
    await list.blockSong(Track(title: 'Unresolved'));
    expect(list.isEmpty, isTrue);
  });

  test('blocking the same thing twice is one entry', () async {
    await list.blockArtist('X');
    await list.blockArtist('x');
    await list.blockSong(_t('a1'));
    await list.blockSong(_t('a1'));
    expect(list.artists, hasLength(1));
    expect(list.songs, hasLength(1));
  });

  test('it survives a restart', () async {
    await list.blockArtist('Arijit Singh');
    await list.blockSong(_t('a1', title: 'One', artist: 'Arijit Singh'));
    // A fresh read of the same store, as a relaunch would do.
    list.resetForTest();
    await list.load();
    expect(list.isBlocked(_t('a9', artist: 'Arijit Singh')), isTrue);
    expect(list.isSongBlocked('a1'), isTrue);
    expect(list.songs.first.title, 'One');
  });

  test('clear empties both lists', () async {
    await list.blockArtist('X');
    await list.blockSong(_t('a1'));
    await list.clear();
    expect(list.isEmpty, isTrue);
  });

  /// A blocklist that cannot be read must not silence the queue.
  test('a broken store reads as nothing blocked', () async {
    SharedPreferences.setMockInitialValues({
      'mehfil.blocked.songs.v1': 'not json',
      'mehfil.blocked.artists.v1': '{"also":"not a list"}',
    });
    list.resetForTest();
    await list.load();
    expect(list.isEmpty, isTrue);
    expect(list.isBlocked(_t('a1', artist: 'Anyone')), isFalse);
  });
}
