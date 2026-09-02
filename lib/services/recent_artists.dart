import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Artists the listener has opened (searched for / tapped an avatar of), newest
/// first — so a just-searched artist joins the home "Artists for you" row.
/// Local only, capped, deduped case-insensitively by name (a re-open moves the
/// artist to the front and refreshes its cover). Never throws.
class RecentArtistsService {
  static const _key = 'mehfil.recentArtists.v1';
  static const _max = 12;

  List<({String name, String? art})> _items = [];
  bool _loaded = false;

  Future<void> _ensure() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) {
        _items = [
          for (final e in (jsonDecode(raw) as List))
            if (e is Map && (e['n'] ?? '').toString().isNotEmpty)
              (name: e['n'].toString(), art: (e['a'] as String?)),
        ];
      }
    } catch (_) {
      _items = [];
    }
  }

  Future<List<({String name, String? art})>> all() async {
    await _ensure();
    return List.unmodifiable(_items);
  }

  /// Record an opened artist at the front. Keeps a cover when one is known (or
  /// carries the previous cover forward if this open has none).
  Future<void> add(String name, {String? art}) async {
    final n = name.trim();
    if (n.isEmpty) return;
    await _ensure();
    final prev = _items.where((e) => e.name.toLowerCase() == n.toLowerCase());
    final cover = art ?? (prev.isNotEmpty ? prev.first.art : null);
    _items.removeWhere((e) => e.name.toLowerCase() == n.toLowerCase());
    _items.insert(0, (name: n, art: cover));
    if (_items.length > _max) _items = _items.sublist(0, _max);
    await _write();
  }

  /// Merge artists pulled from the account into the local list — local first
  /// (this device is the freshest), then remote, deduped case-insensitively by
  /// name, re-capped. For cross-device sync on sign-in.
  Future<void> merge(List<({String name, String? art})> remote) async {
    await _ensure();
    final seen = <String>{};
    final out = <({String name, String? art})>[];
    for (final e in [..._items, ...remote]) {
      final n = e.name.trim();
      if (n.isEmpty || !seen.add(n.toLowerCase())) continue;
      out.add((name: n, art: e.art));
      if (out.length >= _max) break;
    }
    _items = out;
    await _write();
  }

  Future<void> _write() async {
    try {
      await (await SharedPreferences.getInstance()).setString(
          _key, jsonEncode([for (final e in _items) {'n': e.name, if (e.art != null) 'a': e.art}]));
    } catch (_) {/* full quota — the row is not worth breaking anything for */}
  }
}
