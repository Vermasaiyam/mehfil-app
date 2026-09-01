import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Recent search terms, newest first — the keyword chips the Search page shows
/// when the box is empty (the website's "recent searches"). Local only, capped,
/// deduped case-insensitively. Never throws — a broken store just means no
/// history, which is harmless.
class SearchHistoryService {
  static const _key = 'mehfil.searches.v1';
  static const _max = 12;

  List<String> _items = [];
  bool _loaded = false;

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) {
        _items = (jsonDecode(raw) as List).map((e) => e.toString()).toList();
      }
    } catch (_) {
      _items = [];
    }
  }

  Future<List<String>> all() async {
    await _ensure();
    return List.unmodifiable(_items);
  }

  /// Record a term at the front. Case-insensitive de-dupe (an existing term
  /// moves to the front rather than doubling), trimmed, capped.
  Future<void> add(String term) async {
    final t = term.trim();
    if (t.isEmpty) return;
    await _ensure();
    _items.removeWhere((e) => e.toLowerCase() == t.toLowerCase());
    _items.insert(0, t);
    if (_items.length > _max) _items = _items.sublist(0, _max);
    await _write();
  }

  Future<void> remove(String term) async {
    await _ensure();
    final before = _items.length;
    _items.removeWhere((e) => e.toLowerCase() == term.trim().toLowerCase());
    if (_items.length != before) await _write();
  }

  Future<void> clear() async {
    await _ensure();
    if (_items.isEmpty) return;
    _items = [];
    await _write();
  }

  Future<void> _write() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(_items));
    } catch (_) {/* full quota — history is not worth breaking anything for */}
  }
}
