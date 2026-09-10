import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/screens/download_sheet.dart';
import 'package:mehfil_app/state/player_controller.dart';

/// A video download carries the quality the listener picked all the way to the
/// item the loop reads; sizes read the way a phone shows them.
void main() {
  test('the picked quality rides on every item, including appended ones', () {
    final mgr = DownloadManager([Track(title: 'a')], video: true, quality: '720p');
    mgr.append([Track(title: 'b')], video: true, quality: '360p');
    mgr.append([Track(title: 'c')], video: false);
    expect(mgr.items.map((i) => i.quality), ['720p', '360p', null]);
  });

  test('sizes read as KB / MB / GB', () {
    expect(formatBytes(950 * 1000), '950 KB');
    expect(formatBytes(4_230_000), '4.2 MB');
    expect(formatBytes(48_300_000), '48 MB');
    expect(formatBytes(1_500_000_000), '1.50 GB');
  });
}
