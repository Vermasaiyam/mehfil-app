import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

/// A saved playlist, kept on the device — no account, like the website's
/// library. It stores enough to reopen the list and show it.
class SavedList {
  SavedList({
    required this.id,
    required this.title,
    required this.tracks,
    required this.savedAt,
    this.artUrl,
  });

  /// Stable key: the source URL/id the list was opened from.
  final String id;
  final String title;
  final String? artUrl;
  final List<Track> tracks;
  final int savedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artUrl': artUrl,
        'savedAt': savedAt,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  factory SavedList.fromJson(Map<String, dynamic> j) => SavedList(
        id: j['id'] as String,
        title: (j['title'] as String?) ?? 'Playlist',
        artUrl: j['artUrl'] as String?,
        savedAt: (j['savedAt'] as int?) ?? 0,
        tracks: ((j['tracks'] as List?) ?? const [])
            .map((t) => Track.fromJson(t as Map<String, dynamic>))
            .toList(),
      );
}

/// Local, device-only playlist storage (`shared_preferences`). Matches the
/// website's "saved on this device, nothing to sign in to" model.
class LibraryService {
  static const _key = 'mehfil.library.v1';
  static const _max = 60; // beyond this the oldest saved goes

  Future<List<SavedList>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = (jsonDecode(raw) as List)
          .map((e) => SavedList.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> save(SavedList entry) async {
    final all = await load();
    all.removeWhere((e) => e.id == entry.id); // de-dupe by source
    all.insert(0, entry);
    while (all.length > _max) {
      all.removeLast();
    }
    await _write(all);
  }

  Future<void> remove(String id) async {
    final all = await load()
      ..removeWhere((e) => e.id == id);
    await _write(all);
  }

  Future<bool> contains(String id) async =>
      (await load()).any((e) => e.id == id);

  Future<void> _write(List<SavedList> all) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(all.map((e) => e.toJson()).toList()),
    );
  }
}
