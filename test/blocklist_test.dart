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
    expect(list.isBlocked(_t('a1', title: 'One', artist: 'Arijit Singh')),
        isTrue);
    expect(list.isBlocked(_t('a2', title: 'Two', artist: 'Arijit Singh')),
        isFalse);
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
    await list.unblockSongOf(_t('a1', artist: 'X'));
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

  /// A track with no id files under its NAME rather than being unblockable —
  /// a song only gets a video id once it has played, and "you may block this
  /// only after hearing it" is not a rule anyone would choose. What must stay
  /// impossible is an EMPTY key, which would match every other track that has
  /// nothing either: see 'a song with no title at all is not blockable'.
  test('a track with no id blocks by name instead', () async {
    await list.blockSong(Track(title: 'Unresolved'));
    expect(list.isBlocked(Track(title: 'Unresolved')), isTrue);
    expect(list.isBlocked(Track(title: 'Something Else')), isFalse);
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
    expect(list.isBlockedSong(_t('a1', title: 'One', artist: 'Arijit Singh')),
        isTrue);
    expect(list.songs.first.title, 'One');
  });

  /// THE BUG THE PHONE FOUND. A song only gets a video id when it plays, so
  /// keying a block on the id meant a song could not be blocked until it had
  /// already been heard once — and a song blocked while playing was not
  /// recognised the next time it appeared unresolved in a list. Likes and
  /// history hit this first; the blocklist now files songs under a NAME the
  /// same way.
  test('a song blocked before it ever played stays blocked once it resolves',
      () async {
    final unresolved = Track(title: 'Raabta', artist: 'Pritam, Arijit Singh');
    expect(unresolved.videoId, isNull);
    await list.blockSong(unresolved);
    expect(list.isBlocked(unresolved), isTrue);
    // The same song, after a play resolved a video id for it.
    expect(
        list.isBlocked(
            _t('vid123', title: 'Raabta', artist: 'Pritam, Arijit Singh')),
        isTrue);
  });

  test('a song blocked while playing is still blocked unresolved', () async {
    await list.blockSong(_t('vid123', title: 'Raabta', artist: 'Pritam'));
    expect(
        list.isBlocked(Track(title: 'Raabta', artist: 'Pritam')), isTrue);
  });

  test('a song with no title at all is not blockable', () async {
    await list.blockSong(Track(title: '', artist: 'X'));
    expect(list.songs, isEmpty);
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
