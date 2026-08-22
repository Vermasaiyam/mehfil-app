import 'dart:convert';
import 'dart:typed_data';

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
      'https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marker=0&api_version=4&ctx=web6dot0&n=4&p=1&q=';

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
      final q = _query(title, artist);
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
      final song = results.first as Map<String, dynamic>;
      final info = song['more_info'];
      final enc = info is Map ? info['encrypted_media_url'] as String? : null;
      if (enc == null) {
        mlog('jiosaavn', 'match "${song['title']}" but no media url q="$q"');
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

  /// DES-ECB (PKCS7) decrypt of JioSaavn's `encrypted_media_url` → the real
  /// CDN URL.
  String _decrypt(String encB64) {
    final cipher = PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(DESedeEngine()))
      ..init(false, PaddedBlockCipherParameters(KeyParameter(_desKey), null));
    return utf8.decode(cipher.process(base64.decode(encB64)));
  }

  /// Turn a messy YouTube-style title into a clean search query: drop
  /// "(Official Video)", "Lyrical", everything after a | / [ separator, then
  /// append the artist when we have one (helps disambiguate covers/remixes).
  String _query(String title, String? artist) {
    var t = title;
    final cut = t.indexOf(RegExp(r'[|(\[]'));
    if (cut > 3) t = t.substring(0, cut);
    t = t.replaceAll(
        RegExp(
            r'\b(full video song|full video|video song|official video|official audio|official music video|lyrical video|lyric video|lyrical|official|video|audio|song|hd|4k)\b',
            caseSensitive: false),
        ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) t = title;
    return (artist != null && artist.isNotEmpty) ? '$t $artist' : t;
  }
}
