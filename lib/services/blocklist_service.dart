import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'own_lists.dart' show nameKey;

/// One blocked song, with enough of it kept to show in a list.
///
/// The id alone is what the matching needs, but a management screen that can
/// only show `dQw4w9WgXcQ` is a management screen nobody can use — so the
/// words are stored beside it.
class BlockedSong {
  const BlockedSong({
    required this.id,
    required this.title,
    required this.artist,
    this.at = _migrated,
  });

  /// The timestamp a block carried before blocks had timestamps. Positive, so
  /// a block made on this phone before the account knew about blocks survives;
  /// tiny, so ANY later action on any device out-votes it.
  static const int _migrated = 1;

  final String id;
  final String title;
  final String artist;

  /// When this was decided, as a SIGNED timestamp: +ms = blocked then,
  /// −ms = UNBLOCKED then. Never null, so a merge always has something to
  /// compare.
  ///
  /// The sign is what lets an UNBLOCK travel between devices. A plain
  /// present/absent set merges as a union, so a block made on one phone would
  /// stick forever and lifting it on the website would be undone by the next
  /// sync — the same bug likes had, fixed the same way (see SongEntry.likedAt).
  /// A negative row is a tombstone: kept, not deleted, until it is capped out.
  final int at;

  bool get blocked => at > 0;

  Map<String, Object?> toMap() =>
      {'id': id, 'title': title, 'artist': artist, 'at': at};

  /// The account's copy — short keys, because this travels on every sync.
  Map<String, Object?> toWire() => {
        'k': id,
        't': title,
        if (artist.isNotEmpty) 'a': artist,
        'b': at,
      };

  static BlockedSong? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    final at = (raw['at'] as num?)?.toInt();
    return BlockedSong(
      id: id,
      title: raw['title'] is String ? raw['title'] as String : '',
      artist: raw['artist'] is String ? raw['artist'] as String : '',
      at: at == null || at == 0 ? _migrated : at,
    );
  }

  static BlockedSong? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final k = raw['k'];
    if (k is! String || k.isEmpty) return null;
    final at = (raw['b'] as num?)?.toInt();
    return BlockedSong(
      id: k,
      title: raw['t'] is String ? raw['t'] as String : '',
      artist: raw['a'] is String ? raw['a'] as String : '',
      at: at == null || at == 0 ? _migrated : at,
    );
  }
}

/// SONGS AND ARTISTS THE LISTENER NEVER WANTS TO HEAR.
///
/// Two lists, both local to this device:
///  * **songs**, by video id — the one song, nothing else by whoever made it.
///  * **artists**, by name — everything credited to them.
///
/// An artist is matched against every name in the credit, not the credit as a
/// whole: "Arijit Singh, Pritam" is two artists, and blocking one of them must
/// not depend on the other being there. [artistNames] does that split, and is
/// the same one the app shows artists with, so what gets blocked is what the
/// listener was looking at.
///
/// LOWERCASE IS THE WHOLE OF THE MATCHING. No fuzzy matching, no aliases: a
/// listener who blocks "Honey Singh" has not blocked "Yo Yo Honey Singh", and
/// pretending otherwise would silently hide songs they never chose to hide.
/// The name they typed is kept as they saw it, for the list; the lowercased
/// copy is the key.
///
/// Never throws — a store that cannot be read is an empty blocklist. That errs
/// toward playing something unwanted rather than toward silence, which is the
/// right way round for a music player: the opposite failure is a queue that
/// skips every song it has.
///
/// The twin on the website is `lib/blocked.ts`; change one, change the other.
class BlocklistService {
  BlocklistService._();
  static final BlocklistService instance = BlocklistService._();

  static const _songsKey = 'mehfil.blocked.songs.v1';
  static const _artistsKey = 'mehfil.blocked.artists.v1';

  /// Video id → what it was, newest first when listed.
  Map<String, BlockedSong> _songs = <String, BlockedSong>{};

  /// Lowercased name → the artist, reusing [BlockedSong]: `id` is the key and
  /// `title` is the name as the listener saw it. One record type means one
  /// merge rule and one wire format for both lists, which is the whole reason
  /// an artist is not its own class here.
  Map<String, BlockedSong> _artists = <String, BlockedSong>{};

  bool _loaded = false;

  /// Newest unblock tombstones kept. They only exist so another device learns
  /// about the unblock; past a few hundred, every device has long since seen
  /// them and they are only making the account document bigger.
  static const _tombCap = 300;

  /// Does ANY row still block? Cached because [isBlocked] asks on the playback
  /// path, once per candidate song, and a map full of tombstones is not empty.
  bool _anySong = false;
  bool _anyArtist = false;

  void _recount() {
    _anySong = _songs.values.any((e) => e.blocked);
    _anyArtist = _artists.values.any((e) => e.blocked);
  }

  /// Bumped on every change, so a screen showing blocked state can rebuild.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Newest first. Tombstones (unblocked) are not part of the list.
  List<BlockedSong> get songs =>
      _songs.values.where((e) => e.blocked).toList().reversed.toList();

  /// Display names, newest first.
  List<String> get artists =>
      _artists.values.where((e) => e.blocked).map((e) => e.title).toList().reversed.toList();

  bool get isEmpty => !_anySong && !_anyArtist;

  /// Read the store once. Safe to call repeatedly.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _songs = _decodeSongs(prefs.getString(_songsKey));
      _artists = _decodeArtists(prefs.getString(_artistsKey));
      _recount();
      revision.value++;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: blocklist read failed: $e');
      _songs = <String, BlockedSong>{};
      _artists = <String, BlockedSong>{};
      _recount();
    }
  }

  Map<String, BlockedSong> _decodeSongs(String? raw) {
    final out = <String, BlockedSong>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return out;
      for (final e in list) {
        final song = BlockedSong.parse(e);
        if (song != null) out[song.id] = song;
      }
    } catch (_) {
      return <String, BlockedSong>{};
    }
    return out;
  }

  Map<String, BlockedSong> _decodeArtists(String? raw) {
    final out = <String, BlockedSong>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return out;
      for (final e in list) {
        // v1 wrote bare strings and v2 writes records; both are still read, so
        // an upgrade keeps the listener's blocks instead of quietly dropping
        // them. A bare string has no timestamp and becomes a migrated one.
        if (e is String) {
          final name = e.trim();
          if (name.isEmpty) continue;
          out[name.toLowerCase()] =
              BlockedSong(id: name.toLowerCase(), title: name, artist: '');
          continue;
        }
        final row = BlockedSong.parse(e) ??
            (e is Map && e['name'] != null
                ? BlockedSong(
                    id: e['name'].toString().trim().toLowerCase(),
                    title: e['name'].toString().trim(),
                    artist: '')
                : null);
        if (row == null || row.id.isEmpty) continue;
        out[row.id] = row;
      }
    } catch (_) {
      return <String, BlockedSong>{};
    }
    return out;
  }

  /// Drop all but the newest [_tombCap] tombstones. Blocks are never trimmed:
  /// a listener who blocked four hundred songs meant all four hundred.
  static Map<String, BlockedSong> _capped(Map<String, BlockedSong> m) {
    // By MAGNITUDE, oldest first. Sorting by the signed value gets this
    // exactly backwards — the most negative row is the largest magnitude,
    // which is the NEWEST unblock — and the cap would then throw away the
    // tombstones the other devices have not seen yet and keep the ones they
    // all have. (The website's twin had the same bug; its test caught it.)
    final dead = m.values.where((e) => !e.blocked).toList()
      ..sort((a, b) => a.at.abs().compareTo(b.at.abs()));
    if (dead.length <= _tombCap) return m;
    final drop = dead.take(dead.length - _tombCap).map((e) => e.id).toSet();
    return {
      for (final e in m.entries)
        if (!drop.contains(e.key)) e.key: e.value,
    };
  }

  Future<void> _save() async {
    _songs = _capped(_songs);
    _artists = _capped(_artists);
    _recount();
    revision.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _songsKey, jsonEncode(_songs.values.map((e) => e.toMap()).toList()));
      await prefs.setString(_artistsKey,
          jsonEncode(_artists.values.map((e) => e.toMap()).toList()));
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: blocklist write failed: $e');
    }
  }

  /// Is this track blocked — by itself, or by anyone credited on it?
  ///
  /// Synchronous on purpose: it is called from the playback path, once per
  /// candidate while picking the next song, and an await there would turn
  /// choosing a track into an async walk. [load] runs at startup.
  bool isBlocked(Track track) {
    if (!_anySong && !_anyArtist) return false;
    if (_anySong && isBlockedSong(track)) return true;
    if (!_anyArtist) return false;
    for (final name in artistNames(track.artist)) {
      if (_artists[name.trim().toLowerCase()]?.blocked == true) return true;
    }
    return false;
  }

  /// Is THIS SONG blocked — by name, or by a video id blocked before names
  /// were the key.
  ///
  /// A song is keyed by its NAME, not its video id, because a song only gets
  /// a video id when it is played: keying on the id meant a song could not be
  /// blocked until it had already played once, and a song blocked while
  /// playing went unrecognised the next time it turned up unresolved in a
  /// list. Likes and history hit this first and answered it the same way —
  /// see [nameKey].
  bool isBlockedSong(Track track) {
    if (!_anySong) return false;
    final name = nameKey(track.title, track.artist);
    if (name != null && _songs[name]?.blocked == true) return true;
    final id = track.videoId;
    return id != null && id.isNotEmpty && _songs[id]?.blocked == true;
  }

  bool isSongBlocked(String? key) =>
      key != null && key.isNotEmpty && _songs[key]?.blocked == true;

  bool isArtistBlocked(String name) =>
      _artists[name.trim().toLowerCase()]?.blocked == true;

  /// The blocked artists credited on this track, by their stored display name.
  ///
  /// The listener has to be told WHICH name is keeping a song out, because
  /// "unblock this song" does nothing when the block is really on its artist —
  /// and a song credited to two people may be held back by either.
  List<String> blockedArtistsOf(Track track) {
    if (!_anyArtist) return const [];
    final out = <String>[];
    for (final name in artistNames(track.artist)) {
      final found = _artists[name.trim().toLowerCase()];
      if (found != null && found.blocked && !out.contains(found.title)) {
        out.add(found.title);
      }
    }
    return out;
  }

  /// Let this track play again — whatever was holding it back.
  ///
  /// One confirmation has to be enough: unblocking only the song leaves a
  /// song by a blocked artist exactly as unplayable as before, which reads as
  /// a button that did nothing. Returns what it actually lifted, so the
  /// listener can be told (and so an Undo could put it back).
  Future<({bool song, List<String> artists})> allowAgain(Track track) async {
    final artists = blockedArtistsOf(track);
    final wasSong = isBlockedSong(track);
    if (!wasSong && artists.isEmpty) return (song: false, artists: const <String>[]);
    for (final name in artists) {
      _lift(_artists, name.trim().toLowerCase());
    }
    if (wasSong) {
      final name = nameKey(track.title, track.artist);
      if (name != null) _lift(_songs, name);
      final id = track.videoId;
      if (id != null && id.isNotEmpty) _lift(_songs, id);
    }
    await _save();
    return (song: wasSong, artists: artists);
  }

  /// Block the song this track is, keyed by NAME so it does not matter
  /// whether the song has ever played. No-op only for a track with no title,
  /// which is not a song anything could match on.
  Future<void> blockSong(Track track) async {
    final key = nameKey(track.title, track.artist) ?? track.videoId;
    if (key == null || key.isEmpty || _songs[key]?.blocked == true) return;
    _songs[key] = BlockedSong(
      id: key,
      title: track.title,
      artist: track.artist ?? '',
      at: DateTime.now().millisecondsSinceEpoch,
    );
    await _save();
  }

  /// Turn a row into a tombstone instead of deleting it. A deleted row is a
  /// row the next sync cannot tell from one this device has never heard of,
  /// so the account would hand the block straight back.
  static void _lift(Map<String, BlockedSong> m, String key) {
    final row = m[key];
    if (row == null || !row.blocked) return;
    m[key] = BlockedSong(
      id: row.id,
      title: row.title,
      artist: row.artist,
      at: -DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> unblockSong(String key) async {
    if (_songs[key]?.blocked != true) return;
    _lift(_songs, key);
    await _save();
  }

  /// Undo for [blockSong] — it has to remove whichever key that stored, so
  /// Undo cannot be left guessing between a name and a video id.
  Future<void> unblockSongOf(Track track) async {
    final name = nameKey(track.title, track.artist);
    if (name != null && _songs.containsKey(name)) return unblockSong(name);
    final id = track.videoId;
    if (id != null && id.isNotEmpty) return unblockSong(id);
  }

  Future<void> blockArtist(String name) async {
    final display = name.trim();
    final key = display.toLowerCase();
    if (key.isEmpty || _artists[key]?.blocked == true) return;
    _artists[key] = BlockedSong(
      id: key,
      title: display,
      artist: '',
      at: DateTime.now().millisecondsSinceEpoch,
    );
    await _save();
  }

  Future<void> unblockArtist(String name) async {
    final key = name.trim().toLowerCase();
    if (_artists[key]?.blocked != true) return;
    _lift(_artists, key);
    await _save();
  }

  /// For the management screen: forget everything.
  Future<void> clear() async {
    if (isEmpty) return;
    for (final k in _songs.keys.toList()) {
      _lift(_songs, k);
    }
    for (final k in _artists.keys.toList()) {
      _lift(_artists, k);
    }
    await _save();
  }

  // ── the account copy ───────────────────────────────────────────────────────
  // Blocks were device-only until now, so "never play this" held on the phone
  // and not on the website, and a new phone started hearing everything again.
  // They ride in the SAME account document as history and liked songs: one
  // read, one write, and the same signed-timestamp merge, because they are the
  // same kind of thing — a per-song decision that has to be able to travel
  // BACKWARDS (an unblock) as well as forwards.

  /// Everything this device knows — blocks and tombstones alike — for the
  /// account. Tombstones go up too: they are the only way another device ever
  /// learns that a block was lifted.
  ({List<Map<String, Object?>> songs, List<Map<String, Object?>> artists}) wire() => (
        songs: _songs.values.map((e) => e.toWire()).toList(),
        artists: _artists.values.map((e) => e.toWire()).toList(),
      );

  /// Fold the account's copy in. THE MORE RECENT DECISION WINS, by magnitude,
  /// so a block made on the website beats an older unblock on the phone and an
  /// unblock made this morning beats last week's block. Ties keep what is
  /// already here. Returns whether anything moved.
  Future<bool> mergeRemote(Object? songsRaw, Object? artistsRaw) async {
    await load(); // never merge into an empty map that load() will overwrite
    final songsMoved = _fold(_songs, songsRaw);
    final artistsMoved = _fold(_artists, artistsRaw);
    if (!songsMoved && !artistsMoved) return false;
    await _save();
    return true;
  }

  static bool _fold(Map<String, BlockedSong> into, Object? raw) {
    if (raw is! List) return false;
    var moved = false;
    for (final e in raw) {
      final row = BlockedSong.fromWire(e);
      if (row == null) continue;
      final mine = into[row.id];
      if (mine != null && mine.at.abs() >= row.at.abs()) continue;
      into[row.id] = row;
      moved = true;
    }
    return moved;
  }

  /// What the two copies would have to differ in for a write to be worth it:
  /// every key and its signed timestamp. Works on our own [wire] and on the
  /// account's raw lists alike, so one function compares both sides.
  static String blockedSignature(Object? songsRaw, Object? artistsRaw) {
    String one(Object? raw) {
      if (raw is! List) return '';
      final xs = raw
          .whereType<Map>()
          .map((m) => '${m['k']}:${m['b']}')
          .toList()
        ..sort();
      return xs.join(',');
    }

    return '${one(songsRaw)}#${one(artistsRaw)}';
  }

  /// Test seam — resets the in-memory copy so each test starts clean.
  @visibleForTesting
  void resetForTest() {
    _songs = <String, BlockedSong>{};
    _artists = <String, BlockedSong>{};
    _recount();
    _loaded = false;
  }
}
