import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/broadcast.dart';

/// The reels a save has just PUBLISHED: playable, switched on, and not in the
/// list (by file) before this save. Items already there, switched back on or
/// reordered do not count — only a file the feed never had. Empty unless the
/// feed itself is on. Mirrors the website's lib/reelNotice.ts.
List<Map<String, Object?>> newReels(Map? prev, Map? next) {
  final reels = next?['reels'];
  if (reels is! Map || reels['enabled'] != true) return const [];
  Iterable<Map<String, Object?>> items(Object? r) => r is Map && r['items'] is List
      ? (r['items'] as List).whereType<Map>().map((m) => m.cast<String, Object?>())
      : const [];
  final had = {for (final i in items(prev?['reels'])) (i['url'] ?? '').toString()};
  return [
    for (final i in items(reels))
      if (i['active'] != false &&
          (i['kind'] ?? 'builtin') != 'builtin' &&
          (i['url'] ?? '').toString().isNotEmpty &&
          !had.contains((i['url'] ?? '').toString()))
        i,
  ];
}

/// The notification text for them: one reel names itself, several are counted.
({String title, String body, String imageUrl, String link}) reelNotice(
    List<Map<String, Object?>> fresh, String label) {
  final one = fresh.length == 1 ? fresh.first : null;
  final name = label.trim().isEmpty ? 'Spotlight' : label.trim();
  String clip(String s, int n) => s.length > n ? s.substring(0, n) : s;
  final title = (one?['title'] ?? '').toString().trim();
  final sub = (one?['subtitle'] ?? '').toString().trim();
  return (
    title: clip(
        title.isNotEmpty
            ? title
            : one != null
                ? 'New in $name'
                : '${fresh.length} new reels in $name',
        80),
    body: clip(sub.isNotEmpty ? sub : 'A new reel just landed. Tap to watch.', 240),
    imageUrl: one != null && one['kind'] == 'image'
        ? safeBroadcastUrl((one['url'] ?? '').toString())
        : '',
    // Opens the Spotlight tab in the app and /spotlight on the web.
    link: '${AppConfig.backendUrl}/spotlight',
  );
}

/// Send it to everyone, as the signed-in admin. False when it could not go.
Future<bool> announceReels(List<Map<String, Object?>> fresh, String label) async {
  try {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken(true);
    if (token == null) return false;
    final n = reelNotice(fresh, label);
    final res = await http
        .post(
          Uri.parse('${AppConfig.backendUrl}/api/push/send'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
            'Origin': AppConfig.backendUrl,
          },
          body: jsonEncode({
            'title': n.title,
            'body': n.body,
            'imageUrl': n.imageUrl,
            'mediaUrl': '',
            'link': n.link,
            'audience': <String, Object?>{},
          }),
        )
        .timeout(const Duration(seconds: 20));
    final data = jsonDecode(res.body);
    return data is Map && data['ok'] == true;
  } catch (_) {
    return false;
  }
}
