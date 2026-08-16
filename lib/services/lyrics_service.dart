import 'dart:convert';

import 'package:http/http.dart' as http;

/// One line of time-synced lyrics.
class LyricLine {
  LyricLine(this.time, this.text);
  final Duration time;
  final String text;
}

class Lyrics {
  Lyrics({required this.synced, required this.lines, required this.plain});

  /// True when the lines carry timestamps (each highlights as it is sung).
  final bool synced;
  final List<LyricLine> lines;

  /// Whole plain text, for songs LRCLIB has words but no timings for.
  final String? plain;

  bool get isEmpty => lines.isEmpty && (plain == null || plain!.isEmpty);
}

/// Lyrics from LRCLIB (https://lrclib.net) — a free, key-less, open lyrics
/// database that also serves LRC-format synced lyrics.
///
/// Called directly, not through the Mehfil backend: LRCLIB is public and needs
/// no auth, and a phone app has no CORS to work around, so there is nothing the
/// server would add but a hop. Their guidance is to identify the client in the
/// User-Agent, which is honoured.
class LyricsService {
  static const _ua = 'Mehfil/1.0 (https://github.com/Vermasaiyam/mehfil-app)';
  final _cache = <String, Lyrics?>{};

  Future<Lyrics?> forSong(String title, String? artist) async {
    final key = '${artist ?? ''}|$title'.toLowerCase();
    if (_cache.containsKey(key)) return _cache[key];

    // Strip the "(From …)", "| Official Video" noise YouTube titles carry so
    // the LRCLIB match has a chance.
    final cleanTitle = title
        .replaceAll(RegExp(r'\((?:from|feat|ft)[^)]*\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\|\-–—].*$'), '')
        .trim();

    try {
      final params = {
        'track_name': cleanTitle,
        if (artist != null && artist.isNotEmpty) 'artist_name': artist,
      };
      final uri = Uri.https('lrclib.net', '/api/search', params);
      final res = await http
          .get(uri, headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return _cache[key] = null;

      final list = jsonDecode(res.body) as List;
      if (list.isEmpty) return _cache[key] = null;

      // Prefer a result that actually has synced lyrics.
      final best = list.cast<Map<String, dynamic>>().firstWhere(
            (m) => (m['syncedLyrics'] as String?)?.isNotEmpty == true,
            orElse: () => list.first as Map<String, dynamic>,
          );

      final synced = best['syncedLyrics'] as String?;
      if (synced != null && synced.isNotEmpty) {
        return _cache[key] = Lyrics(
          synced: true,
          lines: _parseLrc(synced),
          plain: best['plainLyrics'] as String?,
        );
      }
      final plain = best['plainLyrics'] as String?;
      if (plain != null && plain.isNotEmpty) {
        return _cache[key] = Lyrics(synced: false, lines: const [], plain: plain);
      }
      return _cache[key] = null;
    } catch (_) {
      return _cache[key] = null;
    }
  }

  /// `[mm:ss.xx] text` lines → sorted [LyricLine]s.
  static List<LyricLine> _parseLrc(String lrc) {
    final re = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\](.*)');
    final out = <LyricLine>[];
    for (final line in lrc.split('\n')) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final min = int.parse(m.group(1)!);
      final sec = int.parse(m.group(2)!);
      final freq = m.group(3);
      final ms = freq == null
          ? 0
          : int.parse(freq.padRight(3, '0').substring(0, 3));
      final text = m.group(4)!.trim();
      out.add(LyricLine(
        Duration(minutes: min, seconds: sec, milliseconds: ms),
        text,
      ));
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }
}
