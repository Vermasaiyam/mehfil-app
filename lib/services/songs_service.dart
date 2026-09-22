import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'own_lists.dart';

/// One song this device knows personally: played at least once (history), liked,
/// or both. Keyed by videoId, so the two lists share one store — and so "history
/// and liked follow the same sync rule" is literally one blob going up and down.
class SongEntry {
  SongEntry({
    required this.videoId,
    required this.title,
    this.artist,
    this.artUrl,
    this.playedAt,
    this.likedAt,
    this.removedAt,
  });

  final String videoId;
  final String title;
  final String? artist;
  final String? artUrl;

  /// When it was last played — present for a history entry.
  final int? playedAt;

  /// When it was last removed from history (a tombstone). The song shows in
  /// history only while its last play is newer than this, so a removal on one
  /// device out-votes a stale play on another; playing it again (a newer
  /// [playedAt]) brings it back. The merge keeps the max across devices.
  final int? removedAt;

  /// In history: played, and not removed since.
  bool get inHistory => playedAt != null && playedAt! > (removedAt ?? 0);

  /// Like state as a SIGNED timestamp: +ms = liked then, −ms = UNLIKED then,
  /// null = never touched. The sign lets an unlike travel between devices — a
  /// plain like/not merged as a union, so a like on any device stuck forever and
  /// removing a liked song never took. The merge keeps whichever action is more
  /// recent (larger magnitude), so the latest like/unlike wins.
  final int? likedAt;

  bool get liked => (likedAt ?? 0) > 0;

  /// The cover to show: the song's own art, else the YouTube thumbnail.
  ///
  /// Empty — not a thumbnail URL — when the entry is filed under a NAME key,
  /// which is not a video id and would only load a broken image.
  ///
  /// isNotEmpty, not `??`: a blank artUrl ("") isn't null, so `??` kept it and
  /// the row showed no cover; falling through to the thumbnail is right.
  String get art => (artUrl != null && artUrl!.isNotEmpty)
      ? artUrl!
      : (isNameKey(videoId) ? '' : 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg');

  /// This entry as a playable track.
  ///
  /// A NAME key is not a video id, so it is dropped rather than passed on: the
  /// track then plays by name (title + artist), exactly as an imported song
  /// that has not resolved yet does. Handing `q:…` to the player would ask
  /// YouTube for a video that cannot exist.
  Track toTrack() => Track(
        videoId: isNameKey(videoId) ? null : videoId,
        title: title,
        artist: artist,
        artUrl: artUrl,
      );

  SongEntry copyWith({int? playedAt, int? likedAt, int? removedAt, bool clearLike = false}) =>
      SongEntry(
        videoId: videoId,
        title: title,
        artist: artist,
        artUrl: artUrl,
        playedAt: playedAt ?? this.playedAt,
        likedAt: clearLike ? null : (likedAt ?? this.likedAt),
        removedAt: removedAt ?? this.removedAt,
      );

  Map<String, dynamic> toJson() => {
        'v': videoId,
        't': title,
        if (artist != null) 'a': artist,
        if (artUrl != null) 'u': artUrl,
        if (playedAt != null) 'p': playedAt,
        if (likedAt != null) 'l': likedAt,
        if (removedAt != null) 'r': removedAt,
      };

  factory SongEntry.fromJson(Map<String, dynamic> j) => SongEntry(
        videoId: j['v'] as String? ?? '',
        title: j['t'] as String? ?? 'Unknown',
        artist: j['a'] as String?,
        artUrl: j['u'] as String?,
        playedAt: (j['p'] as num?)?.toInt(),
        likedAt: (j['l'] as num?)?.toInt(),
        removedAt: (j['r'] as num?)?.toInt(),
      );
}

/// The device's personal song store: play history + liked songs, on-device and
/// synced as one document. Same local-first, fail-silent rule as the library.
class SongsService {
  static const _key = 'mehfil.mysongs.v1';
  static const _max = 500; // history cap; liked songs are never evicted
  static const _tombCap = 300; // newest unlike/removal tombstones kept

  /// The age of a tombstone entry — its removal time or the magnitude of its
  /// unlike (unlikes are stored as a negative timestamp) — for capping.
  static int _tombTs(SongEntry e) {
    final r = e.removedAt ?? 0;
    final u = (e.likedAt ?? 0) < 0 ? -e.likedAt! : 0;
    return r > u ? r : u;
  }

  final Map<String, SongEntry> _byId = {};
  bool _loaded = false;

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        for (final e in (jsonDecode(raw) as List)) {
          final s = SongEntry.fromJson(e as Map<String, dynamic>);
          if (s.videoId.isNotEmpty) _byId[s.videoId] = s;
        }
      }
    } catch (_) {
      _byId.clear();
    }
    _names = null;
  }

  Future<void> _write() async {
    final keep = <String, SongEntry>{};
    // Liked-now songs are the listener's own library — never evicted.
    for (final e in _byId.values) {
      if ((e.likedAt ?? 0) > 0) keep[e.videoId] = e;
    }
    // The most-recent history.
    final played = _byId.values.where((e) => e.playedAt != null).toList()
      ..sort((a, b) => (b.playedAt ?? 0).compareTo(a.playedAt ?? 0));
    for (final e in played.take(_max)) {
      keep[e.videoId] = e;
    }
    // Tombstones (an unlike, or a history removal) out-vote a stale like/play
    // from another device, so they must survive a merge — but not forever, or a
    // device that unlikes/removes a lot grows the doc without bound. Keep the
    // newest [_tombCap] that aren't already kept above (liked or in recent
    // history); an unlike older than that has almost certainly reached every
    // device, and re-liking/replaying anything restores it anyway.
    final tombs = _byId.values
        .where((e) =>
            !keep.containsKey(e.videoId) &&
            (e.removedAt != null || (e.likedAt ?? 0) < 0))
        .toList()
      ..sort((a, b) => _tombTs(b).compareTo(_tombTs(a)));
    for (final e in tombs.take(_tombCap)) {
      keep[e.videoId] = e;
    }
    _byId
      ..clear()
      ..addAll(keep);
    _names = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(_byId.values.map((e) => e.toJson()).toList()));
    } catch (_) {/* full quota — never break playback over history */}
  }

  // ── history ────────────────────────────────────────────────────────────────

  /// Which entry this track is — its video id when one is known, else its name
  /// (see [songKey]).
  ///
  /// A song can arrive either way on different plays: the YouTube match that
  /// gives it an id resolves sometimes and is refused other times. So when
  /// nothing is filed under the key this play produced, the OTHER kind of key
  /// for the same song is used if it already has an entry — otherwise one song
  /// would show up twice in history, with the like on only one of them.
  String? keyFor(Track t) {
    final key = songKey(t);
    if (key == null || _byId.containsKey(key)) return key;
    final name = nameKey(t.title, t.artist);
    if (name == null) return key;
    if (t.videoId != null) return _byId.containsKey(name) ? name : key;
    // No id this time: the same song may be filed under the id a luckier play
    // resolved. Only reachable when the name key itself has no entry, and only
    // for a track with no id of its own to tell two recordings apart.
    return _nameIndex[name] ?? key;
  }

  Map<String, String>? _names;

  /// name key → the key that song's entry actually lives under. Built once per
  /// change to the store: [keyFor] is asked on every repaint of every liked
  /// heart, and a scan of the whole store there would be felt in a scroll.
  Map<String, String> get _nameIndex {
    final built = _names;
    if (built != null) return built;
    final m = <String, String>{};
    for (final e in _byId.values) {
      final n = nameKey(e.title, e.artist);
      if (n != null) m.putIfAbsent(n, () => e.videoId);
    }
    return _names = m;
  }

  /// Record a play. De-dupes by song (bumps its date), so History reads like
  /// Spotify's "recently played": each song once, at its latest play.
  Future<void> record(Track t, {int? at}) async {
    await _ensure();
    final id = keyFor(t);
    if (id == null || id.isEmpty) return;
    final now = at ?? DateTime.now().millisecondsSinceEpoch;
    final existing = _byId[id];
    // Freshest metadata wins: a corrected cover/title on replay OVERWRITES the
    // art stored on first play. First-seen art used to stick forever (and, being
    // synced, survived a reinstall) — so a once-wrong cover kept resurfacing.
    _byId[id] = SongEntry(
      videoId: id,
      title: t.title.isNotEmpty ? t.title : (existing?.title ?? t.title),
      artist: t.artist ?? existing?.artist,
      artUrl: t.artUrl ?? existing?.artUrl,
      playedAt: now,
      likedAt: existing?.likedAt,
      removedAt: existing?.removedAt,
    );
    await _write();
  }

  /// Drop a song from history. Sets a removal tombstone ([removedAt] = now) that
  /// hides it from history and — because the merge keeps the max — travels to the
  /// account and other devices, so it stays gone. Playing it again (a newer
  /// play) brings it back. The like, if any, is untouched.
  Future<void> removeFromHistory(String videoId) async {
    await _ensure();
    final e = _byId[videoId];
    if (e == null || !e.inHistory) return;
    _byId[videoId] = e.copyWith(removedAt: DateTime.now().millisecondsSinceEpoch);
    await _write();
  }

  /// The artists of everything in history, as it stands IN MEMORY — for the
  /// shelves that are built synchronously (the Recommended row reads it during
  /// build). Empty until the store has loaded, and it never triggers a load
  /// itself, which is exactly what makes it safe to call from a build method:
  /// the rows that do await history bring it in, and this follows a beat later.
  List<String> get playedArtistsNow => [
        if (_loaded)
          for (final e in _byId.values)
            if (e.inHistory && (e.artist ?? '').trim().isNotEmpty) e.artist!.trim(),
      ];

  /// Newest-first history (played and not removed since).
  Future<List<SongEntry>> history() async {
    await _ensure();
    return _byId.values.where((e) => e.inHistory).toList()
      ..sort((a, b) => (b.playedAt ?? 0).compareTo(a.playedAt ?? 0));
  }

  // ── likes ────────────────────────────────────────────────────────────────

  Future<bool> isLiked(String? key) async {
    if (key == null) return false;
    await _ensure();
    return _byId[key]?.liked ?? false;
  }

  /// Like an unliked song / unlike a liked one. Returns the new liked state.
  Future<bool> toggleLike(Track t) async {
    await _ensure();
    final id = keyFor(t);
    if (id == null || id.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = _byId[id];
    final nowLiked = !(existing?.liked ?? false);
    // Signed: +now to like, −now to unlike. The unlike is kept (not cleared) so
    // it can reach the account and out-vote a stale like from another device.
    // Freshest metadata wins here too, so liking a song refreshes a stale cover.
    _byId[id] = SongEntry(
      videoId: id,
      title: t.title.isNotEmpty ? t.title : (existing?.title ?? t.title),
      artist: t.artist ?? existing?.artist,
      artUrl: t.artUrl ?? existing?.artUrl,
      playedAt: existing?.playedAt,
      likedAt: nowLiked ? now : -now,
      removedAt: existing?.removedAt,
    );
    await _write();
    return nowLiked;
  }

  /// Newest-first liked songs.
  Future<List<SongEntry>> liked() async {
    await _ensure();
    return _byId.values.where((e) => e.liked).toList()
      ..sort((a, b) => (b.likedAt ?? 0).compareTo(a.likedAt ?? 0));
  }

  // ── sync plumbing ────────────────────────────────────────────────────────

  Future<List<SongEntry>> all() async {
    await _ensure();
    return _byId.values.toList();
  }

  /// Fold another device's songs in: newest play wins, a like on either side
  /// sticks. Pure union — nothing a person did is lost.
  Future<void> merge(List<SongEntry> remote) async {
    await _ensure();
    for (final r in remote) {
      if (r.videoId.isEmpty) continue;
      final local = _byId[r.videoId];
      if (local == null) {
        _byId[r.videoId] = r;
        continue;
      }
      // Metadata (title/artist/cover) follows whichever side PLAYED it more
      // recently, so a corrected cover travels between devices instead of the
      // first-seen art pinning forever. Fall back to the other side's non-null.
      final fresh = (local.playedAt ?? 0) >= (r.playedAt ?? 0) ? local : r;
      final other = identical(fresh, local) ? r : local;
      _byId[r.videoId] = SongEntry(
        videoId: r.videoId,
        title: fresh.title.isNotEmpty ? fresh.title : other.title,
        artist: fresh.artist ?? other.artist,
        artUrl: fresh.artUrl ?? other.artUrl,
        playedAt: _newer(local.playedAt, r.playedAt),
        likedAt: _laterLike(local.likedAt, r.likedAt),
        // The later removal wins — a removal on any device hides it everywhere;
        // a play newer than it (via playedAt above) brings it back.
        removedAt: _newer(local.removedAt, r.removedAt),
      );
    }
    await _write();
  }

  /// Keep whichever like ACTION happened later (larger magnitude), sign and all,
  /// so an unlike (−t) out-votes an earlier like (+t) across devices.
  static int? _laterLike(int? a, int? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.abs() >= b.abs() ? a : b;
  }

  static int? _newer(int? a, int? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a > b ? a : b;
  }

  Future<void> clear() async {
    _byId.clear();
    _names = null;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}
