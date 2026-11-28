import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'market.dart';

/// LOCAL TASTE FROM THE IP, WITHOUT ASKING.
///
/// The backend's `/api/region` answers with the country and state Vercel's edge
/// worked out from the IP — no location permission, no coordinates, nothing
/// stored on the server. In India the state says which music is local (Punjab →
/// Punjabi, Tamil Nadu → Tamil). The catalogue only has English and sixteen
/// Indian-language charts, so those are the shelves we can honestly fill.
/// Mirrors the website's lib/region.ts.
class Region {
  const Region(this.country, this.state,
      [this.city = '',
      this.themes = const [],
      this.topics = const [],
      this.languages]);
  final String country;
  final String state;
  final String city;
  final List<RegionTheme> themes;

  /// The notification topics for this place, named by the backend so the app
  /// and the website can never disagree about them.
  final List<String> topics;

  /// The chart languages the backend picked for this place, most local first —
  /// it knows the city (western Uttar Pradesh is Haryanvi, the east Bhojpuri).
  /// Null when an older answer did not say, and the state decides instead.
  final List<String>? languages;
}

/// One shelf the backend chose for this place: a title and the artists to search.
class RegionTheme {
  const RegionTheme(this.title, this.seeds);
  final String title;
  final List<String> seeds;
}

/// ISO 3166-2:IN state codes → the chart language that is local there.
const Map<String, String> kStateLanguage = {
  'PB': 'punjabi', 'TN': 'tamil', 'KL': 'malayalam', 'KA': 'kannada',
  'TG': 'telugu', 'AP': 'telugu', 'MH': 'marathi', 'GJ': 'gujarati',
  'WB': 'bengali', 'OD': 'odia', 'OR': 'odia', 'AS': 'assamese',
  'BR': 'bhojpuri', 'JH': 'bhojpuri', 'RJ': 'rajasthani', 'HR': 'haryanvi',
};

/// The EXTRA chart shelves: local language first, then Hindi across India,
/// then English — up to three, never the language the main shelf already shows.
List<String> localLanguages(Region? r, Market m, String? main) {
  final local = r?.languages ??
      [if (r?.country == 'IN' && kStateLanguage[r!.state] != null) kStateLanguage[r.state]!];
  final wanted = m == Market.global ? ['english'] : [...local, 'hindi', 'english'];
  final out = <String>[];
  for (final l in wanted) {
    if (l != main && !out.contains(l)) out.add(l);
  }
  return out.take(3).toList();
}

/// What the AREA plays — decided by the backend (`/api/region` sends the
/// themes) so the app and the website always agree; anywhere in the world.
List<RegionTheme> localThemes(Region? r) => r?.themes ?? const [];

String languageTitle(String l) => 'Top ${l[0].toUpperCase()}${l.substring(1)} songs';

/// The visitor's region as last known; listen to redraw the shelves when it lands.
final ValueNotifier<Region?> regionNotifier = ValueNotifier<Region?>(null);

const _key = 'mehfil.region.v2';

Region? _decode(Object? j) {
  if (j is! Map) return null;
  final country = (j['country'] ?? '').toString();
  if (country.isEmpty) return null;
  final themes = <RegionTheme>[
    for (final t in (j['themes'] is List ? j['themes'] as List : const []))
      if (t is Map && t['title'] is String && t['seeds'] is List)
        RegionTheme(t['title'] as String,
            [for (final a in t['seeds'] as List) a.toString()]),
  ];
  final topics = <String>[
    for (final t in (j['topics'] is List ? j['topics'] as List : const []))
      if (t is String && RegExp(r'^[A-Za-z0-9_]{1,60}$').hasMatch(t)) t,
  ];
  final languages = j['languages'] is List
      ? [for (final l in j['languages'] as List) l.toString()]
      : null;
  return Region(country, (j['region'] ?? '').toString(),
      (j['city'] ?? '').toString(), themes, topics, languages);
}

/// Read the saved region at once, then refresh from the backend. Fails open:
/// any error leaves whatever was known, and the shelves still fill from the
/// phone's own language.
DateTime? _lastFetch;

/// Ask again when the last answer is older than half an hour — called on every
/// return to the app, so travelling updates the shelves without a restart.
Future<void> refreshRegionIfStale() async {
  final last = _lastFetch;
  if (last != null && DateTime.now().difference(last) < const Duration(minutes: 30)) return;
  await loadRegion();
}

Future<void> loadRegion() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    if (saved != null && regionNotifier.value == null) {
      regionNotifier.value = _decode(jsonDecode(saved));
    }
    final res = await http.get(
      Uri.parse('${AppConfig.backendUrl}/api/region'),
      headers: {
        'Origin': AppConfig.backendUrl,
        if (AppConfig.apiKey.isNotEmpty) 'X-Mehfil-Key': AppConfig.apiKey,
      },
    ).timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) return;
    _lastFetch = DateTime.now();
    final j = jsonDecode(res.body);
    if (j is! Map) return;
    final r = _decode(j);
    if (r == null) return;
    regionNotifier.value = r;
    await prefs.setString(_key, jsonEncode(j));
  } catch (_) {}
}
