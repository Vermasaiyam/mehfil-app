import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

/// A saved playlist. Kept on the device and — when the listener is signed in —
/// synced to their account, sharing the website's shape so a library follows a
/// person between the website and this app (see [SyncService]).
///
/// The extra fields (name/playedAt/plays/source/count) exist for that sync and
/// its merge; they are all optional and old saved data reads back fine without
/// them. A list pulled from the account arrives with no [tracks] — it is
/// re-imported from [id] the moment it is opened.
class SavedList {
  SavedList({
    required this.id,
    required this.title,
    required this.tracks,
    required this.savedAt,
    this.artUrl,
    this.name,
    this.playedAt,
    this.plays,
    this.source,
    this.pinned = false,
    int? count,
  }) : count = count ?? tracks.length;

  /// Stable key: the source URL/id the list was opened from. (`list` on the web)
  final String id;
  final String title;
  final String? artUrl;
  final List<Track> tracks;
  final int savedAt;

  /// A name the listener typed — always wins over a source's [title] on merge.
  final String? name;

  /// When it was last played, and how many times (drives merge + recency).
  final int? playedAt;
  final int? plays;

  /// Which connector it came from (spotify/apple/…), for display parity.
  final String? source;
  final bool pinned;

  /// Track count — from [tracks] when present, otherwise the synced figure so a
  /// pulled (track-less) list still shows how big it is.
  final int count;

  String get label => name ?? title;

  /// A playlist the listener built rather than one opened from somewhere.
  /// Its songs ARE the list — there is no source to re-read them from — so it
  /// is the one kind whose contents travel into storage and into the account.
  bool get isOwn => source == 'own';

  SavedList copyWith({
    String? name,
    int? playedAt,
    int? plays,
    bool? pinned,
    List<Track>? tracks,
    String? source,
  }) =>
      SavedList(
        id: id,
        title: title,
        artUrl: artUrl,
        savedAt: savedAt,
        tracks: tracks ?? this.tracks,
        name: name ?? this.name,
        playedAt: playedAt ?? this.playedAt,
        plays: plays ?? this.plays,
        source: source ?? this.source,
        pinned: pinned ?? this.pinned,
        count: (tracks ?? this.tracks).isNotEmpty
            ? (tracks ?? this.tracks).length
            : count,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artUrl': artUrl,
        'savedAt': savedAt,
        if (name != null) 'name': name,
        if (playedAt != null) 'playedAt': playedAt,
        if (plays != null) 'plays': plays,
        if (source != null) 'source': source,
        if (pinned) 'pinned': true,
        'count': count,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  factory SavedList.fromJson(Map<String, dynamic> j) => SavedList(
        id: j['id'] as String,
        title: (j['title'] as String?) ?? 'Playlist',
        artUrl: j['artUrl'] as String?,
        savedAt: (j['savedAt'] as int?) ?? 0,
        name: j['name'] as String?,
        playedAt: (j['playedAt'] as num?)?.toInt(),
        plays: (j['plays'] as num?)?.toInt(),
        source: j['source'] as String?,
        pinned: j['pinned'] == true,
        count: (j['count'] as num?)?.toInt(),
        tracks: ((j['tracks'] as List?) ?? const [])
            .map((t) => Track.fromJson(t as Map<String, dynamic>))
            .toList(),
      );
}

/// Local, device-only playlist storage (`shared_preferences`). Matches the
/// website's "saved on this device, nothing to sign in to" model.
class LibraryService {
  static const _key = 'mehfil.library.v1';
  static const _deletedKey = 'mehfil.library.deleted.v1';
  static const _max = 60; // beyond this the oldest saved goes

  Future<List<SavedList>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = (jsonDecode(raw) as List)
          .map((e) => SavedList.fromJson(e as Map<String, dynamic>))
          .toList();
      // Pinned first, then most-recently-played (the website's order).
      list.sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return (b.playedAt ?? b.savedAt).compareTo(a.playedAt ?? a.savedAt);
      });
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> setPinned(String id, bool pinned) async {
    final all = await load();
    final i = all.indexWhere((e) => e.id == id);
    if (i < 0) return;
    all[i] = all[i].copyWith(pinned: pinned);
    await _write(all);
  }

  Future<void> rename(String id, String name) async {
    final all = await load();
    final i = all.indexWhere((e) => e.id == id);
    if (i < 0) return;
    all[i] = all[i].copyWith(name: name.trim().isEmpty ? null : name.trim());
    await _write(all);
  }

  Future<void> save(SavedList entry) async {
    final all = await load();
    all.removeWhere((e) => e.id == entry.id); // de-dupe by source
    all.insert(0, entry);
    while (all.length > _max) {
      all.removeLast();
    }
    await _write(all);
    // Re-adding a list cancels any pending delete for it.
    await clearDeleted([entry.id]);
  }

  Future<void> remove(String id) async {
    final all = await load()
      ..removeWhere((e) => e.id == id);
    await _write(all);
    // Tombstone the listener's explicit delete so sync propagates it to the
    // account. A cap-trim (in save/replaceAll) deliberately does NOT do this —
    // it isn't a delete, and erasing a trimmed list from the account could wipe
    // a copy another device still holds.
    await _markDeleted(id);
  }

  /// Ids the listener explicitly deleted, awaiting removal from the account.
  Future<Set<String>> deletedIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_deletedKey) ?? const <String>[]).toSet();
  }

  /// Forget tombstones once sync has removed them from the account.
  Future<void> clearDeleted(Iterable<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_deletedKey) ?? const <String>[]).toSet()
      ..removeAll(ids);
    await prefs.setStringList(_deletedKey, set.toList());
  }

  Future<void> _markDeleted(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_deletedKey) ?? const <String>[]).toSet()
      ..add(id);
    await prefs.setStringList(_deletedKey, set.toList());
  }

  Future<bool> contains(String id) async =>
      (await load()).any((e) => e.id == id);

  /// Replace the whole library — used after a sync merge. Keeps the most-recent
  /// [_max], recency being the later of play/save time.
  Future<void> replaceAll(List<SavedList> all) async {
    final sorted = [...all]..sort((a, b) =>
        (b.playedAt ?? b.savedAt).compareTo(a.playedAt ?? a.savedAt));
    await _write(sorted.take(_max).toList());
  }

  Future<void> _write(List<SavedList> all) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(all.map((e) => e.toJson()).toList()),
    );
  }
}
