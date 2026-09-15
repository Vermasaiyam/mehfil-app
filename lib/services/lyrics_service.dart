import 'dart:convert';

import 'package:http/http.dart' as http;

/// One line of time-synced lyrics.
class LyricLine {
  LyricLine(this.time, this.text);
  final Duration time;
  final String text;
}

/// The line being sung at [pos]: the last line whose time has passed, skipping
/// the blank / ♪ marker lines LRC files put over an intro or between verses
/// (so the highlight does not crawl through a long instrumental). -1 before the
/// first line. Callers add a small look-ahead so a line lights as it begins.
int activeLyricLine(List<LyricLine> lines, Duration pos) {
  var active = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].time > pos) break;
    if (lines[i].text.trim().isNotEmpty) active = i;
  }
  return active;
}

class Lyrics {
  Lyrics({required this.synced, required this.lines, required this.plain});

  /// True when the lines carry timestamps (each highlights as it is sung).
  final bool synced;
  final List<LyricLine> lines;

  /// Whole plain text, for songs LRCLIB has words but no timings for.
  final String? plain;

  /// Nothing a listener could read. Blank lines and ♪ markers do not count:
  /// an entry made only of those renders as a column of nothing, which reads
  /// exactly like a song with no lyrics and must be treated as one.
  bool get isEmpty =>
      !lines.any((l) => l.text.trim().isNotEmpty) &&
      (plain == null || plain!.trim().isEmpty);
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

  /// [durationSec] is the length of the recording actually playing. It is the
  /// single most important input for SYNC: LRCLIB stores separate entries per
  /// recording, and the synced timings only line up with the audio when the
  /// entry chosen is the same-length one. Without it a longer/shorter master's
  /// LRC is picked and every line drifts.
  Future<Lyrics?> forSong(String title, String? artist, {int? durationSec}) async {
    final key = '${artist ?? ''}|$title|${durationSec ?? 0}'.toLowerCase();
    if (_cache.containsKey(key)) return _cache[key];

    // Strip the "(From …)", "| Official Video" noise YouTube titles carry so
    // the LRCLIB match has a chance.
    final cleanTitle = title
        .replaceAll(RegExp(r'\((?:from|feat|ft)[^)]*\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\|\-–—].*$'), '')
        .trim();

    try {
      // 1. Exact get WITH duration first — LRCLIB then returns the entry for the
      //    exact recording, whose timings match the audio to the second.
      if (durationSec != null && durationSec > 0 && artist != null && artist.isNotEmpty) {
        final getUri = Uri.https('lrclib.net', '/api/get', {
          'track_name': cleanTitle,
          'artist_name': artist,
          'duration': '$durationSec',
        });
        final gr = await http
            .get(getUri, headers: {'User-Agent': _ua})
            .timeout(const Duration(seconds: 8));
        if (gr.statusCode == 200) {
          final m = jsonDecode(gr.body) as Map<String, dynamic>;
          final got = _fromEntry(m);
          if (got != null) return _cache[key] = got;
        }
      }

      // 2. Search, then choose the CLOSEST-duration synced entry — a search
      //    returns several recordings; the nearest length is the right master.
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
      final maps = list.cast<Map<String, dynamic>>();

      // Among entries that actually have synced lyrics, prefer the one whose
      // duration is closest to the audio; fall back to the first synced entry,
      // then to the first entry at all (for a plain-lyrics fallback).
      final synced = maps.where((m) => (m['syncedLyrics'] as String?)?.isNotEmpty == true).toList();
      Map<String, dynamic>? best;
      if (synced.isNotEmpty && durationSec != null && durationSec > 0) {
        synced.sort((a, b) {
          int gap(Map<String, dynamic> m) =>
              ((((m['duration'] as num?)?.round() ?? 0) - durationSec)).abs();
          return gap(a).compareTo(gap(b));
        });
        best = synced.first;
      } else {
        best = synced.isNotEmpty ? synced.first : maps.first;
      }

      final got = _fromEntry(best);
      return _cache[key] = got;
    } catch (_) {
      return _cache[key] = null;
    }
  }

  /// Turn one LRCLIB entry into [Lyrics] — synced when it carries an LRC body,
  /// else plain, else null.
  static Lyrics? _fromEntry(Map<String, dynamic> m) {
    final synced = m['syncedLyrics'] as String?;
    if (synced != null && synced.isNotEmpty) {
      final lines = parseLrc(synced);
      if (lines.isNotEmpty) {
        return Lyrics(synced: true, lines: lines, plain: m['plainLyrics'] as String?);
      }
    }
    final plain = m['plainLyrics'] as String?;
    if (plain != null && plain.isNotEmpty) {
      return Lyrics(synced: false, lines: const [], plain: plain);
    }
    return null;
  }

  /// `[mm:ss.xx] text` lines → sorted [LyricLine]s. A line can carry SEVERAL
  /// timestamps (a repeated chorus), each a separate line to highlight; metadata
  /// tags like `[ar: …]` carry no mm:ss and are skipped.
  static List<LyricLine> parseLrc(String lrc) {
    final stampRe = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
    final out = <LyricLine>[];
    for (final raw in lrc.split(RegExp(r'\r?\n'))) {
      final stamps = stampRe.allMatches(raw).toList();
      if (stamps.isEmpty) continue;
      final text = raw.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim();
      for (final m in stamps) {
        final min = int.parse(m.group(1)!);
        final sec = int.parse(m.group(2)!);
        final frac = m.group(3);
        // A 2-digit fraction is centiseconds, 3 is milliseconds — padRight to 3
        // reads both as a fraction of a second (".45" → 450ms, ".4" → 400ms).
        final ms = frac == null ? 0 : int.parse(frac.padRight(3, '0').substring(0, 3));
        out.add(LyricLine(
          Duration(minutes: min, seconds: sec, milliseconds: ms),
          text,
        ));
      }
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }
}
