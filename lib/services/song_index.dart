import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';

/// One song this device has seen in some playlist — enough to find it again and
/// reopen it. The app's version of the website's local song index.
class IndexedSong {
  IndexedSong({
    required this.title,
    this.artist,
    this.videoId,
    this.listTitle,
    this.listId,
  });

  final String title;
  final String? artist;
  final String? videoId;
  final String? listTitle;

  /// The source the song's playlist was opened from, so a search hit can jump
  /// back into that list.
  final String? listId;

  String get key => '${videoId ?? ''}|${title.toLowerCase()}';

  Map<String, dynamic> toJson() => {
        't': title,
        if (artist != null) 'a': artist,
        if (videoId != null) 'v': videoId,
        if (listTitle != null) 'lt': listTitle,
        if (listId != null) 'li': listId,
      };

  factory IndexedSong.fromJson(Map<String, dynamic> j) => IndexedSong(
        title: j['t'] as String? ?? '',
        artist: j['a'] as String?,
        videoId: j['v'] as String?,
        listTitle: j['lt'] as String?,
        listId: j['li'] as String?,
      );
}

/// Search across every song from every playlist you've ever opened — the
/// website's "search your songs", done entirely on-device.
class SongIndexService {
  static const _key = 'mehfil.songs.v1';
  static const _max = 3000;

  List<IndexedSong> _songs = [];
  bool _loaded = false;

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        _songs = (jsonDecode(raw) as List)
            .map((e) => IndexedSong.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      _songs = [];
    }
  }

  int get count => _songs.length;

  /// Fold a freshly-opened list into the index. Newest kept, de-duped by song.
  Future<void> record(List<Track> tracks, {String? listTitle, String? listId}) async {
    await _ensure();
    if (tracks.isEmpty) return;
    final seen = {for (final s in _songs) s.key};
    var added = false;
    for (final t in tracks) {
      final s = IndexedSong(
        title: t.title,
        artist: t.artist,
        videoId: t.videoId,
        listTitle: listTitle,
        listId: listId,
      );
      if (seen.add(s.key)) {
        _songs.insert(0, s);
        added = true;
      }
    }
    if (!added) return;
    if (_songs.length > _max) _songs = _songs.sublist(0, _max);
    await _write();
  }

  Future<void> _write() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(_songs.map((e) => e.toJson()).toList()));
    } catch (_) {/* full quota — search is not worth breaking anything for */}
  }

  /// Title-weighted fuzzy-ish search. Cheap: substring + word-prefix scoring,
  /// no request, runs on what's already here.
  Future<List<IndexedSong>> search(String query) async {
    await _ensure();
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final scored = <(int, IndexedSong)>[];
    for (final s in _songs) {
      final title = s.title.toLowerCase();
      final artist = (s.artist ?? '').toLowerCase();
      var score = 0;
      if (title == q) {
        score = 100;
      } else if (title.startsWith(q)) {
        score = 80;
      } else if (title.contains(q)) {
        score = 60;
      } else if (artist.contains(q)) {
        score = 40;
      } else if (_wordsMatch(title, q) || _wordsMatch(artist, q)) {
        score = 30;
      }
      if (score > 0) scored.add((score, s));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final e in scored.take(60)) e.$2];
  }

  /// Every query word appears as a word-prefix somewhere in [text].
  static bool _wordsMatch(String text, String query) {
    final words = text.split(RegExp(r'\s+'));
    return query.split(RegExp(r'\s+')).every(
        (term) => words.any((w) => w.startsWith(term)));
  }
}
