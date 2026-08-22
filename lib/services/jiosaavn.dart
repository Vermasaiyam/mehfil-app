import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import 'debug_log.dart';

/// Resolves a song name to a direct, instantly-playable audio URL from
/// JioSaavn's catalogue, using JioSaavn's own API (no third-party wrapper to
/// go down).
///
/// Unlike YouTube, the result is a plain CDN file (aac.saavncdn.com) — no
/// PO-token, no IP-lock, no rate-limit, no signature deciphering — so it plays
/// straight away in the player and in the background. Audio only, catalogue is
/// Indian-music-heavy. This is the primary source; playback falls back to
/// on-device YouTube extraction when JioSaavn has no match.
class JioSaavnService {
  static const _search =
      'https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marker=0&api_version=4&ctx=web6dot0&n=6&p=1&q=';

  // JioSaavn encrypts each song's media URL with single DES-ECB under this fixed
  // key (public — the same key every JioSaavn client uses). pointycastle ships
  // only 3DES (DESedeEngine), so we triple the 8-byte key: 3DES-EDE with
  // K1=K2=K3 is mathematically identical to single DES.
  static final Uint8List _desKey = () {
    final k = utf8.encode('38346591');
    return Uint8List.fromList([...k, ...k, ...k]); // 24 bytes
  }();

  /// Best direct audio URL for a song, or null if JioSaavn has no match / the
  /// request failed (caller then falls back to YouTube). [title] may be a messy
  /// YouTube-style title; it is cleaned before searching.
  Future<String?> audioUrl(String title, {String? artist}) async {
    try {
      final wantTitle = _clean(title);
      if (wantTitle.isEmpty) return null;
      final q = (artist != null && artist.isNotEmpty) ? '$wantTitle $artist' : wantTitle;
      final res = await http
          .get(Uri.parse('$_search${Uri.encodeQueryComponent(q)}'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        mlog('jiosaavn', 'search HTTP ${res.statusCode} q="$q"');
        return null;
      }
      final body = jsonDecode(res.body);
      final results = (body is Map ? body['results'] : null) as List?;
      if (results == null || results.isEmpty) {
        mlog('jiosaavn', 'no results q="$q"');
        return null;
      }
      // Score candidates so a cover/remix/same-titled different song doesn't win
      // just for ranking first — the wrong-song bug. Falls back to the first
      // playable hit only when nothing scores.
      final song = pickBest(results, wantTitle, artist);
      final info = song?['more_info'];
      final enc = info is Map ? info['encrypted_media_url'] as String? : null;
      if (song == null || enc == null) {
        mlog('jiosaavn', 'no playable match q="$q"');
        return null;
      }
      var url = _decrypt(enc);
      // Upgrade to 320 kbps when the song offers it (URLs default to _96).
      final has320 = info['320kbps'] == true || info['320kbps'] == 'true';
      if (has320) url = url.replaceFirst('_96.mp4', '_320.mp4');
      mlog('jiosaavn', 'match "${song['title']}" ${has320 ? "320" : "96"}k q="$q"');
      return url;
    } catch (e) {
      mlog('jiosaavn', 'failed title="$title": ${e.toString().split("\n").first}');
      return null;
    }
  }

  /// Titles that mean "a different recording of this song". Matched as plain
  /// substrings against the normalised title, so 'mix' also covers 'Club Mix'
  /// and 'Techno Mix'. Kept in step with the website's VARIANTS list.
  static const _variants = [
    'remix', 'mix', 'lofi', 'lo fi', 'cover', 'karaoke', 'instrumental', 'live', 'reverb',
    'slowed', 'sped up', 'mashup', '8d', 'chipmunk', 'unplugged', 'acoustic', 'reprise',
    'recreated', 'revisited', 'version', 'jhankar', 'snippet', 'teaser', 'duet',
  ];

  /// Below this, a hit is a teaser or an interlude rather than the track.
  static const _snippetSeconds = 90;

  /// Choose the result best matching [wantTitle] (+ [artist]); null-safe. Mirrors
  /// the website's scorer (lib/saavnMatch.ts).
  @visibleForTesting
  Map<String, dynamic>? pickBest(List results, String wantTitle, String? artist) {
    final wt = _norm(wantTitle);
    final wtTokens = wt.split(' ').where((s) => s.isNotEmpty).toSet();
    final wa = artist != null ? _norm(artist) : '';

    Map<String, dynamic>? best;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final info = r['more_info'];
      if (info is! Map || info['encrypted_media_url'] == null) continue; // unplayable
      final rt = _norm((r['title'] ?? '').toString());
      var score = -i * 0.5;

      // The shorter of the two as a fraction of the longer — so a one-word hit
      // like "War" being a substring of a long Short title does NOT count as a
      // match (it used to score +6 and play a wrong song).
      final ratio = rt.isEmpty || wt.isEmpty
          ? 0.0
          : (rt.length < wt.length ? rt.length : wt.length) /
              (rt.length > wt.length ? rt.length : wt.length);
      if (rt == wt) {
        score += 10;
      } else if ((rt.contains(wt) || wt.contains(rt)) && ratio >= 0.5) {
        score += 6;
      } else {
        final rtTokens = rt.split(' ').where((s) => s.isNotEmpty);
        final shared = rtTokens.where(wtTokens.contains).length;
        score += (shared / (wtTokens.isEmpty ? 1 : wtTokens.length)) * 5;
      }

      if (wa.isNotEmpty) {
        final primary = (info['artistMap']?['primary_artists'] as List?) ?? const [];
        final ra = _norm(primary.map((a) => (a is Map ? a['name'] : '') ?? '').join(' '));
        if (wa.split(' ').any((t) => t.length > 2 && ra.contains(t))) score += 5;
      }

      // Load-bearing, not decoration: a variant's title is SHORTER than the
      // real thing's ("Tere Vaaste - Unplugged" against "Tere Vaaste (From
      // \"Zara Hatke Zara Bachke\")"), so it wins the substring bonus the full
      // official title is too long to qualify for. Without a penalty here the
      // variant beats the song, and an import plays a 55-second unplugged cut
      // of a three-minute track.
      for (final j in _variants) {
        if (rt.contains(j) && !wt.contains(j)) score -= 4;
      }

      // A snippet is not the song. JioSaavn carries genuine sub-minute cuts and
      // reports their length truthfully, which catches the ones whose titles do
      // not say what they are. A penalty rather than a filter, so a genuinely
      // short album interlude still wins when nothing else matches.
      final seconds = double.tryParse('${info['duration'] ?? 0}') ?? 0;
      if (seconds > 0 && seconds < _snippetSeconds) score -= 5;

      if (score > bestScore) {
        bestScore = score;
        best = r.cast<String, dynamic>();
      }
    }
    // Only a CONFIDENT match. Below the threshold the title barely relates to
    // any result (a Short, a non-song video), and returning the top hit anyway
    // played a completely wrong song — so return nothing and let the caller
    // fall back to YouTube, which plays the real audio. Exact (+10) or a real
    // substring (+6) clears 4 easily; a weak word overlap does not.
    return bestScore >= 4 ? best : null;
  }

  /// Lowercase, strip punctuation/diacritics to bare words for comparison.
  String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// DES-ECB (PKCS7) decrypt of JioSaavn's `encrypted_media_url` → the real
  /// CDN URL.
  String _decrypt(String encB64) {
    final cipher = PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(DESedeEngine()))
      ..init(false, PaddedBlockCipherParameters(KeyParameter(_desKey), null));
    return utf8.decode(cipher.process(base64.decode(encB64)));
  }

  /// Trim a messy YouTube-style title into a clean search term: drop
  /// "(Official Video)", "Lyrical", everything after a | / [ separator.
  String _clean(String title) {
    var t = title;
    final cut = t.indexOf(RegExp(r'[|(\[]'));
    if (cut > 3) t = t.substring(0, cut);
    t = t.replaceAll(
        RegExp(
            r'\b(full video song|full video|video song|official video|official audio|official music video|lyrical video|lyric video|lyrical|official|video|audio|song|hd|4k)\b',
            caseSensitive: false),
        ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.isEmpty ? title.trim() : t;
  }
}
