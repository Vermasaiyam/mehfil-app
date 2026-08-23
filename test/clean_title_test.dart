import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// Real YouTube titles from real playlists. The first segment is not always
/// the song, and getting this wrong means searching for nothing at all.
/// Kept in step with the website's lib/saavn.test.mts.
void main() {
  final saavn = JioSaavnService();

  test('a title whose first segment is only junk still finds the song', () {
    // Used to clean to the EMPTY STRING — "Lyrical" is a junk word and nothing
    // else was tried.
    expect(saavn.cleanTitle('Lyrical | Tum Ho Toh Song | Saiyaara | Ahaan, Aneet'),
        'Tum Ho Toh');
  });

  test('a title that opens with an artist initialism skips past it', () {
    // Refused to cut at all: a two-letter first segment tripped a guard meant
    // to protect short titles, and the whole unreadable line was searched.
    expect(saavn.cleanTitle('KK | Zara Sa - Audio Lyrical | Emraan Hashmi | Pritam'),
        'Zara Sa -');
  });

  test('ordinary titles clean exactly as before', () {
    expect(saavn.cleanTitle('Kesariya - Brahmastra | Ranbir Kapoor | Alia Bhatt'),
        'Kesariya - Brahmastra');
    expect(saavn.cleanTitle('Shape of You (Official Music Video)'), 'Shape of You');
    expect(saavn.cleanTitle('Tum Hi Ho [Lyrical Video] Aashiqui 2'), 'Tum Hi Ho');
  });
}
