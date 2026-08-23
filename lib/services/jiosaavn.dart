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

  /// Whole words only. As bare substrings these were landing inside ordinary
  /// titles — 'live' inside "Alive", 'mix' inside "Mixtape" — and quietly
  /// penalising the very song that was asked for.
  static final _variantRe = RegExp(r'\b(' + _variants.join('|') + r')\b');

  /// Big enough to REJECT, not merely to demote: a variant of the right song
  /// outscores nothing at all, so a small penalty still played the LoFi cut
  /// when the original was missing from the catalogue. 9 and not 8 because it
  /// has to outweigh the containment bonus plus an artist match (7 + 5) and
  /// still land under the threshold.
  static const _variantPenalty = 9;

  /// A wrong-artist hit is a cover. Over an 89-song corpus, 54 of 55 correct
  /// picks agreed with the requested artist and the one disagreement was the
  /// bug this stops: "Someone Like You" resolving to a filler cover because
  /// Adele is not in JioSaavn's catalogue at all. Weighted to overcome an exact
  /// title, since an exact title is exactly what a cover has.
  static const _artistMismatchPenalty = 7;

  /// Below this, a hit is a teaser or an interlude rather than the track.
  static const _snippetSeconds = 90;

  /// Choose the result best matching [wantTitle] (+ [artist]); null-safe. Mirrors
  /// the website's scorer (lib/saavnMatch.ts).
  @visibleForTesting
  Map<String, dynamic>? pickBest(List results, String wantTitle, String? artist) {
    final wt = _norm(wantTitle);
    final wtTokens = wt.split(' ').where((s) => s.isNotEmpty).toList();
    final wa = artist != null ? _norm(artist) : '';

    Map<String, dynamic>? best;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final info = r['more_info'];
      if (info is! Map || info['encrypted_media_url'] == null) continue; // unplayable
      final rt = _norm((r['title'] ?? '').toString());

      // The shorter of the two as a fraction of the longer — so a one-word hit
      // like "War" being a substring of a long Short title does NOT count as a
      // match (it used to score +6 and play a wrong song).
      final ratio = rt.isEmpty || wt.isEmpty
          ? 0.0
          : (rt.length < wt.length ? rt.length : wt.length) /
              (rt.length > wt.length ? rt.length : wt.length);
      final rtTokens = rt.split(' ').where((s) => s.isNotEmpty).toList();
      final rtSet = rtTokens.toSet();
      // Every word of the wanted title present in the hit's. This is what makes
      // a pasted YouTube title work: "Kesariya - Brahmastra" against JioSaavn's
      // "Kesariya (From \"Brahmastra\")" is far too long a hit to clear the
      // ratio below, and used to score 2.5 on word overlap alone — under the
      // bar, so a perfectly good match resolved to nothing. Two words minimum:
      // on one word it fires for any hit containing it, which is how "War"
      // became a song from the film War.
      final covers = wtTokens.length >= 2 && wtTokens.every(rtSet.contains);
      // The same song, transliterated twice. Neither word breaks nor doubled
      // letters survive the trip from Devanagari: JioSaavn writes "Buttabomma"
      // where Spotify writes "Butta Bomma", and "Dil Kaa Jo Haal Hai" where
      // YouTube writes "Dil Ka Jo Haal Hai" — the second cost the worst kind of
      // miss, the real Besharam track losing to an 8D cover spelled exactly.
      final looseEqual = _loosen(rt) == _loosen(wt);

      final double titleScore;
      if (rt == wt || looseEqual) {
        titleScore = 10;
      } else if (covers) {
        titleScore = 7;
      } else if ((rt.contains(wt) || wt.contains(rt)) && ratio >= 0.5) {
        titleScore = 6;
      } else {
        final shared = rtTokens.where(wtTokens.contains).length;
        titleScore = (shared / (wtTokens.isEmpty ? 1 : wtTokens.length)) * 5;
      }

      // No agreement on the title at all is not a match, whatever else lines
      // up. The artist bonus alone cleared the threshold, so "Neene Modalu Sonu
      // Nigam" returned "Falak Dekhun" — a different song that happens to be
      // his. A hit must share at least one word of the title to be in it.
      if (titleScore <= 0) continue;

      var score = titleScore - i * 0.5;

      if (wa.isNotEmpty) {
        // primary_artists and the subtitle only — deliberately NOT
        // more_info['music'], which is the composer credit and still names the
        // original artist on a cover, so it matches everything and
        // distinguishes nothing.
        final primary = (info['artistMap']?['primary_artists'] as List?) ?? const [];
        final names = _norm(primary.map((a) => (a is Map ? a['name'] : '') ?? '').join(' '));
        final ra = names.isNotEmpty ? names : _norm((r['subtitle'] ?? '').toString());
        // Only when the hit carries artist data — with nothing to compare,
        // silence is not evidence.
        if (ra.isNotEmpty) {
          score += wa.split(' ').any((t) => t.length > 2 && ra.contains(t))
              ? 5
              : -_artistMismatchPenalty;
        }
      }

      // Load-bearing, not decoration: a variant's title is SHORTER than the
      // real thing's ("Tere Vaaste - Unplugged" against "Tere Vaaste (From
      // \"Zara Hatke Zara Bachke\")"), so it wins the substring bonus the full
      // official title is too long to qualify for. Without a penalty here the
      // variant beats the song, and an import plays a 55-second unplugged cut
      // of a three-minute track.
      final askedForVariant = _variantRe.hasMatch(wt);
      if (_variantRe.hasMatch(rt) && !askedForVariant) score -= _variantPenalty;

      // The album often admits what the title hides: nothing in "Dil Ka Jo Haal
      // Hai" says 8D, but its album "8d Fever Of Love" does. Half weight — an
      // album name is weaker evidence than a title, and a real song can sit on
      // a compilation called "Party Mix" — so it breaks ties away from covers
      // without rejecting anything on its own.
      final album = _norm((info['album'] ?? '').toString());
      if (album.isNotEmpty && _variantRe.hasMatch(album) && !askedForVariant) {
        score -= _variantPenalty / 2;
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

  /// A title reduced to its bones: word breaks removed and runs of the same
  /// letter collapsed, so aa/a, ee/e, oo/o and ll/l all read alike.
  ///
  /// Only for the title-equality test, never inside [_norm]: collapsing runs
  /// everywhere would turn 'unplugged' into 'unpluged' and the variant list
  /// would stop matching the words it exists to catch.
  /// replaceAllMapped, not replaceAll: Dart does not expand `$1` in a plain
  /// string replacement, so the pattern version silently wrote a literal "$1".
  String _loosen(String s) => s
      .replaceAll(' ', '')
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);

  /// Lowercase, strip punctuation/diacritics to bare words for comparison.
  String _norm(String s) => s
      // JioSaavn ships titles HTML-escaped: `Tere Vaaste (From &quot;Zara…`.
      // Left alone, `&quot;` becomes a stray 'quot' token in every comparison.
      .replaceAll(RegExp(r'&(?:quot|apos|amp|lt|gt|nbsp|#0?39);'), ' ')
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
