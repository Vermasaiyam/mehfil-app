import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/usb_export.dart';

// What the platform hands back crosses a channel as a plain string, so the
// reading of it is the part that can be wrong on this side — and getting it
// wrong would tell somebody their songs are on a drive when they are not.
void main() {
  test('a real answer reads as what landed and where', () {
    final saved = UsbSaved.parse('3|SANDISK');
    expect(saved?.count, 3);
    expect(saved?.folder, 'SANDISK');
    expect(saved?.message, '3 files saved to SANDISK.');
    expect(UsbSaved.parse('1|USB drive')?.message, 'Saved to USB drive.');
  });

  test('nothing written is null, never a cheerful zero', () {
    expect(UsbSaved.parse(null), isNull); // the picker was backed out of
    expect(UsbSaved.parse('0|SANDISK'), isNull); // every file failed
    expect(UsbSaved.parse(''), isNull);
    expect(UsbSaved.parse('nonsense'), isNull);
    expect(UsbSaved.parse('|SANDISK'), isNull);
  });

  test('a nameless folder still reads as somewhere', () {
    expect(UsbSaved.parse('2|')?.folder, 'the drive');
  });
}
