@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// Parity check against the website's scorer, over the same corpus.
///
/// NOT part of `flutter test` — it lives outside test/ because it talks to live
/// JioSaavn. Run it deliberately:
///
///   flutter test tool/accuracy/parity_test.dart
///
/// It resolves every case through the app's own JioSaavnService and writes
/// tool/accuracy/last.json. Diff that against the website's
/// tools/accuracy/last.json: the two must resolve every song to the same CDN
/// file, or the app and the site are playing different audio.
void main() {
  test('resolve the corpus', () async {
    final cases = jsonDecode(File('tool/accuracy/cases.json').readAsStringSync()) as List;
    final saavn = JioSaavnService();
    final out = <Map<String, dynamic>>[];
    for (final c in cases) {
      final m = c as Map<String, dynamic>;
      final artist = (m['a'] as String?) ?? '';
      final url = await saavn.audioUrl(m['t'] as String, artist: artist.isEmpty ? null : artist);
      out.add({'t': m['t'], 'a': artist, 'url': url});
      stdout.writeln('${(m['t'] as String).padRight(40).substring(0, 40)} ${url ?? "— none —"}');
    }
    File('tool/accuracy/last.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
    expect(out.length, cases.length);
  }, timeout: const Timeout(Duration(minutes: 15)));
}
