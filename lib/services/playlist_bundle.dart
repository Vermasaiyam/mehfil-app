import 'dart:convert';

import '../models/track.dart';
import 'library_service.dart' show SavedList;

/// Sharing your WHOLE library in one link — the recipient opens it and copies
/// every playlist in one go. Self-contained: the link carries the data itself
/// (no server), base64url in a `?bundle=` query the app and website both read.
///
/// Two kinds of list travel differently:
///  • a list opened from a source (YouTube/Spotify/…) is just its URL — the
///    recipient re-opens it and it loads fresh. `{t: title, u: url}`.
///  • a list the sender BUILT (own / Mixes) has no source, so its songs travel
///    with it. `{t: title, o: [[videoId, title, artist], …]}`.
///
/// Rule for which: a source list's id is an http(s) URL; an own/local list's is
/// not — so `id.startsWith('http')` splits them.

/// One list decoded from a bundle: a reopenable [url], OR a set of [tracks].
class BundleList {
  const BundleList({required this.title, this.url, this.tracks = const []});
  final String title;
  final String? url;
  final List<Track> tracks;
}

/// Encode the given saved lists into a base64url bundle string (no padding).
/// [maxTracks] caps an own list's songs so the link cannot grow without bound.
String encodePlaylistBundle(List<SavedList> lists, {int maxTracks = 100}) {
  final out = <Map<String, dynamic>>[];
  for (final e in lists) {
    // A pasted link or a Spotify URI reopens from its address; anything else
    // (a built list, Mixes, a searched queue) travels as its songs.
    if (e.id.startsWith('http') || e.id.startsWith('spotify:')) {
      out.add({'t': e.label, 'u': e.id});
    } else {
      final ts = <List<String>>[];
      for (final t in e.tracks.take(maxTracks)) {
        ts.add([t.videoId ?? '', t.title, t.artist ?? '']);
      }
      if (ts.isEmpty) continue; // an empty local list carries nothing useful
      out.add({'t': e.label, 'o': ts});
    }
  }
  final json = jsonEncode({'v': 1, 'l': out});
  return base64Url.encode(utf8.encode(json)).replaceAll('=', '');
}

/// Decode a `?bundle=` value back into lists. Returns an empty list on anything
/// malformed — a bad link never throws into the caller.
List<BundleList> decodePlaylistBundle(String b64) {
  try {
    final json = utf8.decode(base64Url.decode(base64Url.normalize(b64)));
    final m = jsonDecode(json) as Map<String, dynamic>;
    final lists = <BundleList>[];
    for (final e in (m['l'] as List? ?? const [])) {
      if (e is! Map) continue;
      final title = (e['t'] ?? 'Playlist').toString();
      if (e['u'] != null) {
        lists.add(BundleList(title: title, url: e['u'].toString()));
      } else if (e['o'] is List) {
        final tracks = <Track>[];
        for (final r in (e['o'] as List)) {
          if (r is! List || r.isEmpty) continue;
          final v = r[0]?.toString() ?? '';
          tracks.add(Track(
            videoId: v.isEmpty ? null : v,
            title: r.length > 1 ? (r[1]?.toString() ?? 'Unknown') : 'Unknown',
            artist: r.length > 2 && (r[2]?.toString().isNotEmpty ?? false)
                ? r[2].toString()
                : null,
          ));
        }
        lists.add(BundleList(title: title, tracks: tracks));
      }
    }
    return lists;
  } catch (_) {
    return const [];
  }
}

/// The `?bundle=` value from a shared link, or null when there isn't one.
String? bundleParamOf(String url) {
  try {
    return Uri.parse(url).queryParameters['bundle'];
  } catch (_) {
    return null;
  }
}

/// The `?s=` short-link code from a shared link, or null when there isn't one.
String? shareCodeOf(String url) {
  try {
    return Uri.parse(url).queryParameters['s'];
  } catch (_) {
    return null;
  }
}

/// A MEHFIL SHARE LINK — the one self-link shape that cannot be rewritten.
///
/// Every other link of ours unwraps to a source URL, which is a pure string
/// swap. A share link does not: `?s=` is a nine-character code whose playlists
/// live in the account, and `?bundle=` carries them inside the link. Both can
/// hold SEVERAL lists, so they are recognised here and resolved by the caller,
/// which can await.
///
/// Missing this is what made pasting one of our own share links into the
/// queue's merge box fail — it matched no source, fell through to a text search
/// of the URL, and came back as an error.
///
/// The code must be exactly the nine characters the generator emits (see
/// SyncService's share alphabet — no look-alikes); anything looser would claim
/// every other site's `?s=` parameter as ours.
///
/// Kept in step with the website's importParse.ts `selfShareLink`.
final RegExp _shareCodeRe = RegExp(r'^[abcdefghijkmnpqrstuvwxyz23456789]{9}$');

/// True when [code] is the exact shape a Mehfil share code takes.
bool isShareCode(String? code) => code != null && _shareCodeRe.hasMatch(code);

/// The share payload a link carries — an inline `bundle`, or a short `code` —
/// or null when it is not one of ours.
({String? code, String? bundle})? selfShareLink(String input) {
  final bundle = bundleParamOf(input);
  if (bundle != null && bundle.isNotEmpty) return (code: null, bundle: bundle);
  final code = shareCodeOf(input);
  if (isShareCode(code)) return (code: code, bundle: null);
  return null;
}
