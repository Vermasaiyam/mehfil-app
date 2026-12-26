import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/screens/report_sheet.dart';

void main() {
  test('a general report never names the song, even one that is playing', () {
    final playing = Track(title: 'Dekhya Kite', artist: 'Davy', videoId: 'YE1XRIOCuiA');
    expect(reportSongName(general: true, current: playing), '');
    expect(reportSongName(general: true, current: null), '');
  });

  test('a song report names the song, with artist and videoId when known', () {
    expect(
      reportSongName(
        general: false,
        current: Track(title: 'Dekhya Kite', artist: 'Davy', videoId: 'YE1XRIOCuiA'),
      ),
      'Dekhya Kite — Davy (YE1XRIOCuiA)',
    );
    expect(
      reportSongName(general: false, current: Track(title: 'Imported Song')),
      'Imported Song',
    );
    expect(reportSongName(general: false, current: null), '');
  });
}
