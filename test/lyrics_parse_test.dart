import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/lyrics_service.dart';

void main() {
  group('LyricsService.parseLrc', () {
    test('reads mm:ss.cc / .mmm fractions and sorts by time', () {
      final lines = LyricsService.parseLrc(
        '[00:12.50] first\n[01:05.4] second\n[00:03.123] zeroth');
      expect(lines.map((l) => l.text), ['zeroth', 'first', 'second']);
      // ".50" is 50 centiseconds = 500ms; ".4" = 400ms; ".123" = 123ms.
      expect(lines[0].time, const Duration(seconds: 3, milliseconds: 123));
      expect(lines[1].time, const Duration(seconds: 12, milliseconds: 500));
      expect(lines[2].time, const Duration(minutes: 1, seconds: 5, milliseconds: 400));
    });

    test('a line with several timestamps (repeated chorus) yields one per stamp', () {
      final lines = LyricsService.parseLrc('[00:10.00][01:20.00] chorus');
      expect(lines.length, 2);
      expect(lines.every((l) => l.text == 'chorus'), isTrue);
      expect(lines[0].time, const Duration(seconds: 10));
      expect(lines[1].time, const Duration(minutes: 1, seconds: 20));
    });

    test('metadata tags and untimed lines are skipped', () {
      final lines = LyricsService.parseLrc('[ar: Some Artist]\n[length: 03:20]\n\n[00:01.00] real');
      expect(lines.length, 1);
      expect(lines.single.text, 'real');
    });
  });

  group('nothing to read counts as no lyrics', () {
    Lyrics of(List<String> texts, {String? plain}) => Lyrics(
          synced: texts.isNotEmpty,
          lines: [
            for (var i = 0; i < texts.length; i++)
              LyricLine(Duration(seconds: i), texts[i]),
          ],
          plain: plain,
        );

    test('no lines and no text', () {
      expect(of(const []).isEmpty, isTrue);
    });

    test('lines that are all blank — a column of nothing is not lyrics', () {
      expect(of(const ['', '  ', '\t']).isEmpty, isTrue);
    });

    test('plain text of only whitespace', () {
      expect(of(const [], plain: '   \n  ').isEmpty, isTrue);
    });

    test('one real line is enough', () {
      expect(of(const ['', 'a word', '']).isEmpty, isFalse);
      expect(of(const [], plain: 'a word').isEmpty, isFalse);
    });
  });
}
