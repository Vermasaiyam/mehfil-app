import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/lyrics_service.dart';

void main() {
  final lines = [
    LyricLine(const Duration(seconds: 0), ''),
    LyricLine(const Duration(seconds: 12), 'first'),
    LyricLine(const Duration(seconds: 15), ''),
    LyricLine(const Duration(seconds: 20), 'second'),
  ];
  test('the sung line: last passed, blanks skipped, -1 before the start', () {
    expect(activeLyricLine(lines, const Duration(seconds: 5)), -1);
    expect(activeLyricLine(lines, const Duration(seconds: 12)), 1);
    expect(activeLyricLine(lines, const Duration(seconds: 17)), 1); // the ♪ gap keeps "first" lit
    expect(activeLyricLine(lines, const Duration(seconds: 25)), 3);
    expect(activeLyricLine(const [], Duration.zero), -1);
  });
}
