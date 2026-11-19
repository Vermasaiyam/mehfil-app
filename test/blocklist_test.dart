import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/audio_handler.dart';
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

  /// WHY a song is blocked, which decides what the listener is offered. A
  /// "Unblock this song" button on a song held back by its ARTIST leaves the
  /// row exactly as grey as it was — a button that does nothing reads as a bug.
  group('why it is blocked, and lifting it', () {
    test('the song itself, with no artist in the way', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      expect(list.isBlockedSong(t), isTrue);
      expect(list.blockedArtistsOf(t), isEmpty);
    });

    test('the artist, not the song', () async {
      final t = _t('a1', artist: 'Arijit Singh');
      await list.blockArtist('Arijit Singh');
      expect(list.isBlockedSong(t), isFalse);
      expect(list.blockedArtistsOf(t), ['Arijit Singh']);
    });

    test('only the blocked half of a two-artist credit', () async {
      await list.blockArtist('Pritam');
      expect(list.blockedArtistsOf(_t('a1', artist: 'Arijit Singh, Pritam')),
          ['Pritam']);
    });

    test('both halves when both are blocked', () async {
      await list.blockArtist('Pritam');
      await list.blockArtist('Arijit Singh');
      expect(list.blockedArtistsOf(_t('a1', artist: 'Arijit Singh, Pritam')),
          ['Arijit Singh', 'Pritam']);
    });

    /// The name comes back as the listener BLOCKED it, not as the credit
    /// spells it: that is the spelling shown in Settings.
    test('matched case-insensitively, reported as blocked', () async {
      await list.blockArtist('Arijit Singh');
      expect(list.blockedArtistsOf(_t('a1', artist: 'ARIJIT SINGH')),
          ['Arijit Singh']);
    });

    /// A credit naming the same artist twice must not offer to unblock them
    /// twice, which would read as two different people.
    test('a repeated credit names the artist once', () async {
      await list.blockArtist('Pritam');
      expect(list.blockedArtistsOf(_t('a1', artist: 'Pritam, Pritam')),
          ['Pritam']);
    });

    test('nothing blocked means nothing to lift', () async {
      final lifted = await list.allowAgain(_t('a1', artist: 'Anyone'));
      expect(lifted.song, isFalse);
      expect(lifted.artists, isEmpty);
    });

    test('lifting a song block lets that song play, and only that song',
        () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      await list.blockSong(_t('a2', title: 'Two', artist: 'Arijit Singh'));
      final lifted = await list.allowAgain(t);
      expect(lifted.song, isTrue);
      expect(lifted.artists, isEmpty);
      expect(list.isBlocked(t), isFalse);
      expect(list.isBlocked(_t('a2', title: 'Two', artist: 'Arijit Singh')),
          isTrue);
    });

    test('lifting an artist block lets their other songs back too', () async {
      await list.blockArtist('Arijit Singh');
      final lifted = await list.allowAgain(_t('a1', artist: 'Arijit Singh'));
      expect(lifted.song, isFalse);
      expect(lifted.artists, ['Arijit Singh']);
      expect(list.isBlocked(_t('a2', artist: 'Arijit Singh')), isFalse);
    });

    /// Blocked twice over, so lifting one is not enough to play it. Both go.
    test('song and artist blocked: both are lifted together', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      await list.blockArtist('Arijit Singh');
      final lifted = await list.allowAgain(t);
      expect(lifted.song, isTrue);
      expect(lifted.artists, ['Arijit Singh']);
      expect(list.isBlocked(t), isFalse);
    });

    /// Unblocking from a row reached before the song ever played: it has no
    /// videoId, so the name key is the only handle on it.
    test('a song blocked by name is unblocked by name', () async {
      final t = Track(videoId: null, title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      expect(list.isBlocked(t), isTrue);
      final lifted = await list.allowAgain(t);
      expect(lifted.song, isTrue);
      expect(list.isBlocked(t), isFalse);
    });

    /// What the Undo in the snackbar does. It must put back exactly what was
    /// lifted — not more.
    test('undo puts back exactly what was lifted', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      await list.blockArtist('Pritam');
      final lifted = await list.allowAgain(t);
      expect(lifted.artists, isEmpty, reason: 'Pritam is not on this credit');
      if (lifted.song) await list.blockSong(t);
      for (final name in lifted.artists) {
        await list.blockArtist(name);
      }
      expect(list.isBlocked(t), isTrue);
      expect(list.isArtistBlocked('Pritam'), isTrue);
    });

    test('lifting survives a reload', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      await list.allowAgain(t);
      list.resetForTest();
      await list.load();
      expect(list.isBlocked(t), isFalse);
    });
  });

  /// COLLABORATIONS ARE THE LOOPHOLE. A blocked artist turns up as a guest on
  /// someone else's song, and the credit spells it a different way every time.
  /// Every one of these is the blocked artist, so every one of them is blocked.
  test('a blocked artist is blocked on every form of a shared credit',
      () async {
    await list.blockArtist('Pritam');
    const credits = [
      'Arijit Singh, Pritam',
      'Pritam, Arijit Singh',
      'Pritam & Shreya Ghoshal',
      'Arijit Singh; Pritam',
      'Arijit Singh x Pritam',
      'Arijit Singh feat. Pritam',
      'Arijit Singh feat Pritam',
      'Arijit Singh ft. Pritam',
      'Arijit Singh FT Pritam',
      '  pritam  ',
      'Pritam, Arijit Singh, Shreya Ghoshal',
    ];
    for (final c in credits) {
      expect(list.isBlocked(_t('a1', artist: c)), isTrue, reason: c);
    }
  });

  /// THE RULE THE ENGINE ACTUALLY ASKS. Every advance — next, previous, the end
  /// of a song, the pre-warm — and playAt itself go through this, so a blocked
  /// song answering "yes" here is a blocked song playing.
  group('nothing blocked can ever be playable', () {
    test('a blocked song is not playable', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      expect(MehfilAudioHandler.playableNow(t, inForeground: true), isTrue);
      await list.blockSong(t);
      expect(MehfilAudioHandler.playableNow(t, inForeground: true), isFalse);
      expect(MehfilAudioHandler.playableNow(t, inForeground: false), isFalse);
    });

    test('a song by a blocked collaborator is not playable', () async {
      await list.blockArtist('Pritam');
      for (final c in ['Arijit Singh & Pritam', 'Pritam x Shreya Ghoshal']) {
        expect(
            MehfilAudioHandler.playableNow(_t('a1', artist: c),
                inForeground: true),
            isFalse,
            reason: c);
      }
    });

    test('a song blocked by name, before it ever played, is not playable',
        () async {
      final t = Track(videoId: null, title: 'Mangal Rang', artist: 'Someone');
      await list.blockSong(t);
      expect(MehfilAudioHandler.playableNow(t, inForeground: true), isFalse);
      // The same song, met again with a video id this time: still blocked.
      expect(
          MehfilAudioHandler.playableNow(
              Track(videoId: 'xyz', title: 'Mangal Rang', artist: 'Someone'),
              inForeground: true),
          isFalse);
    });

    test('an unblocked song is playable again', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockArtist('Arijit Singh');
      expect(MehfilAudioHandler.playableNow(t, inForeground: true), isFalse);
      await list.allowAgain(t);
      expect(MehfilAudioHandler.playableNow(t, inForeground: true), isTrue);
    });
  });

  /// WHAT GOES TO THE ACCOUNT AND COMES BACK.
  ///
  /// Blocks used to live only on the phone, so "never play this" did not reach
  /// the website and a new phone heard everything again. They now travel in
  /// the same document as liked songs and by the same rule — a SIGNED
  /// timestamp — and the rule is the whole feature: get it wrong in the easy
  /// direction (union) and an unblock silently comes back.
  group('blocks travel to the account', () {
    test('an unblock leaves a tombstone, not an absence', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      await list.blockSong(t);
      await list.unblockSongOf(t);
      expect(list.isBlocked(t), isFalse);
      // Still sent up: the row is how another device learns about the unblock.
      final key = list.wire().songs.single['k'];
      expect(key, isNotNull);
      expect((list.wire().songs.single['b'] as int) < 0, isTrue,
          reason: 'an unblock is a negative timestamp, not a deleted row');
    });

    test('a block from the account arrives', () async {
      final t = _t('a1', title: 'One', artist: 'Arijit Singh');
      expect(list.isBlocked(t), isFalse);
      await list.mergeRemote([
        {'k': 'q:one|arijit singh', 't': 'One', 'b': 1000},
      ], [
        {'k': 'honey singh', 't': 'Honey Singh', 'b': 1000},
      ]);
      expect(list.isArtistBlocked('Honey Singh'), isTrue);
      expect(list.artists, ['Honey Singh']);
    });

    test('the more recent decision wins, both ways round', () async {
      await list.blockArtist('Honey Singh');
      final mine = list.wire().artists.single['b'] as int;
      // An OLDER unblock on another device must not undo a newer block here.
      await list.mergeRemote(null, [
        {'k': 'honey singh', 't': 'Honey Singh', 'b': -(mine - 1000)},
      ]);
      expect(list.isArtistBlocked('Honey Singh'), isTrue);
      // A NEWER unblock must.
      await list.mergeRemote(null, [
        {'k': 'honey singh', 't': 'Honey Singh', 'b': -(mine + 1000)},
      ]);
      expect(list.isArtistBlocked('Honey Singh'), isFalse);
      // And a newer block after that puts it back.
      await list.mergeRemote(null, [
        {'k': 'honey singh', 't': 'Honey Singh', 'b': mine + 2000},
      ]);
      expect(list.isArtistBlocked('Honey Singh'), isTrue);
    });

    test('a round trip through the account changes nothing', () async {
      await list.blockSong(_t('a1', title: 'One', artist: 'Arijit Singh'));
      await list.blockArtist('Honey Singh');
      final sent = list.wire();
      final before = BlocklistService.blockedSignature(sent.songs, sent.artists);
      expect(await list.mergeRemote(sent.songs, sent.artists), isFalse,
          reason: 'our own copy coming back is not a change, so no write');
      final after = list.wire();
      expect(BlocklistService.blockedSignature(after.songs, after.artists),
          before);
    });

    test('tombstones are capped by age, and blocks never are', () async {
      // Timestamps are given, not taken from the clock: 340 unblocks made in
      // the same millisecond would make this test's answer a coin toss.
      //
      // The twin on the website had this backwards — sorting tombstones by the
      // signed value puts the MOST NEGATIVE, which is the NEWEST unblock,
      // first — so the cap threw away exactly the rows other devices had not
      // seen yet and kept the ones they all had.
      await list.mergeRemote([
        for (var i = 0; i < 340; i++)
          {'k': 'dead$i', 't': 'Song $i', 'b': -(i + 1)},
        {'k': 'live', 't': 'Kept', 'b': 1000},
      ], null);
      final rows = list.wire().songs;
      expect(rows.where((r) => (r['b'] as int) < 0).length, 300,
          reason: 'the oldest 40 tombstones are dropped');
      expect(rows.where((r) => (r['b'] as int) > 0).length, 1,
          reason: 'a block is never capped out');
      final keys = {for (final r in rows) r['k']};
      expect(keys.contains('dead339'), isTrue, reason: 'the newest is kept');
      expect(keys.contains('dead0'), isFalse, reason: 'the oldest is dropped');
    });

    test('a tombstone keeps a blocked list out of the management screen',
        () async {
      await list.blockArtist('Honey Singh');
      await list.unblockArtist('Honey Singh');
      expect(list.artists, isEmpty);
      expect(list.songs, isEmpty);
      expect(list.isEmpty, isTrue, reason: 'tombstones are not blocks');
    });
  });
}
