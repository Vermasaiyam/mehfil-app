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
  const BlockedSong({required this.id, required this.title, required this.artist});

  final String id;
  final String title;
  final String artist;

  Map<String, Object?> toMap() => {'id': id, 'title': title, 'artist': artist};

  static BlockedSong? parse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return BlockedSong(
      id: id,
      title: raw['title'] is String ? raw['title'] as String : '',
      artist: raw['artist'] is String ? raw['artist'] as String : '',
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

  /// Lowercased name → the name as the listener saw it.
  Map<String, String> _artists = <String, String>{};

  bool _loaded = false;

  /// Bumped on every change, so a screen showing blocked state can rebuild.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Newest first.
  List<BlockedSong> get songs => _songs.values.toList().reversed.toList();

  /// Display names, newest first.
  List<String> get artists => _artists.values.toList().reversed.toList();

  bool get isEmpty => _songs.isEmpty && _artists.isEmpty;

  /// Read the store once. Safe to call repeatedly.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _songs = _decodeSongs(prefs.getString(_songsKey));
      _artists = _decodeArtists(prefs.getString(_artistsKey));
      revision.value++;
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: blocklist read failed: $e');
      _songs = <String, BlockedSong>{};
      _artists = <String, String>{};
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

  Map<String, String> _decodeArtists(String? raw) {
    final out = <String, String>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return out;
      for (final e in list) {
        // v1 wrote bare strings; a name is still accepted as one.
        final name = e is String ? e : (e is Map ? e['name']?.toString() : null);
        if (name == null || name.trim().isEmpty) continue;
        out[name.trim().toLowerCase()] = name.trim();
      }
    } catch (_) {
      return <String, String>{};
    }
    return out;
  }

  Future<void> _save() async {
    revision.value++;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _songsKey, jsonEncode(_songs.values.map((e) => e.toMap()).toList()));
      await prefs.setString(_artistsKey, jsonEncode(_artists.values.toList()));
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
    if (_songs.isEmpty && _artists.isEmpty) return false;
    if (_songs.isNotEmpty && isBlockedSong(track)) return true;
    if (_artists.isEmpty) return false;
    for (final name in artistNames(track.artist)) {
      if (_artists.containsKey(name.trim().toLowerCase())) return true;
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
    if (_songs.isEmpty) return false;
    final name = nameKey(track.title, track.artist);
    if (name != null && _songs.containsKey(name)) return true;
    final id = track.videoId;
    return id != null && id.isNotEmpty && _songs.containsKey(id);
  }

  bool isSongBlocked(String? key) =>
      key != null && key.isNotEmpty && _songs.containsKey(key);

  bool isArtistBlocked(String name) =>
      _artists.containsKey(name.trim().toLowerCase());

  /// The blocked artists credited on this track, by their stored display name.
  ///
  /// The listener has to be told WHICH name is keeping a song out, because
  /// "unblock this song" does nothing when the block is really on its artist —
  /// and a song credited to two people may be held back by either.
  List<String> blockedArtistsOf(Track track) {
    if (_artists.isEmpty) return const [];
    final out = <String>[];
    for (final name in artistNames(track.artist)) {
      final found = _artists[name.trim().toLowerCase()];
      if (found != null && !out.contains(found)) out.add(found);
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
      _artists.remove(name.trim().toLowerCase());
    }
    if (wasSong) {
      final name = nameKey(track.title, track.artist);
      if (name != null) _songs.remove(name);
      final id = track.videoId;
      if (id != null && id.isNotEmpty) _songs.remove(id);
    }
    await _save();
    return (song: wasSong, artists: artists);
  }

  /// Block the song this track is, keyed by NAME so it does not matter
  /// whether the song has ever played. No-op only for a track with no title,
  /// which is not a song anything could match on.
  Future<void> blockSong(Track track) async {
    final key = nameKey(track.title, track.artist) ?? track.videoId;
    if (key == null || key.isEmpty || _songs.containsKey(key)) return;
    _songs[key] = BlockedSong(
      id: key,
      title: track.title,
      artist: track.artist ?? '',
    );
    await _save();
  }

  Future<void> unblockSong(String key) async {
    if (_songs.remove(key) == null) return;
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
    if (key.isEmpty || _artists.containsKey(key)) return;
    _artists[key] = display;
    await _save();
  }

  Future<void> unblockArtist(String name) async {
    if (_artists.remove(name.trim().toLowerCase()) == null) return;
    await _save();
  }

  /// For the management screen: forget everything.
  Future<void> clear() async {
    if (isEmpty) return;
    _songs = <String, BlockedSong>{};
    _artists = <String, String>{};
    await _save();
  }

  /// Test seam — resets the in-memory copy so each test starts clean.
  @visibleForTesting
  void resetForTest() {
    _songs = <String, BlockedSong>{};
    _artists = <String, String>{};
    _loaded = false;
  }
}
