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

  test('a real three-letter title is kept, not dropped for the artist string', () {
    // "WOH (…) - Ikka x Dino James x Badshah | Def Jam India": the 4-char floor
    // dropped "WOH" and searched the artists, which found a different song.
    expect(
        saavn.cleanTitle('WOH (Official Video) - Ikka x Dino James x Badshah | Def Jam India'),
        'WOH');
  });

  test('ordinary titles clean exactly as before', () {
    expect(saavn.cleanTitle('Kesariya - Brahmastra | Ranbir Kapoor | Alia Bhatt'),
        'Kesariya - Brahmastra');
    expect(saavn.cleanTitle('Shape of You (Official Music Video)'), 'Shape of You');
    expect(saavn.cleanTitle('Tum Hi Ho [Lyrical Video] Aashiqui 2'), 'Tum Hi Ho');
  });

  test('a descriptor-first title skips to the real song, not a compilation', () {
    // Kept in step with the website's lib/saavn.test.mts.
    expect(
        saavn.cleanTitle(
            '90s Romantic Song | Madhosh Dil Ki Dhadkan | Lata Mangeshkar | Salman Khan'),
        'Madhosh Dil Ki Dhadkan');
    expect(saavn.cleanTitle('Superhit Bollywood Song | Chaudhary | Amit Trivedi'),
        'Chaudhary');
    // A real song word inside a partly-generic segment is kept, not skipped.
    expect(saavn.cleanTitle('Ram Jaane Title Track | Udit Narayan, Alka Yagnik'),
        'Ram Jaane Title Track');
  });

  test('a Short is recognised and never searched for', () {
    // Kept in step with the website's lib/saavn.test.mts.
    expect(JioSaavnService.isShort('Cute dog dancing #shorts'), isTrue);
    expect(JioSaavnService.isShort('Kesariya dance #Shorts #viral'), isTrue);
    expect(JioSaavnService.isShort('trend #ytshorts'), isTrue);
    expect(JioSaavnService.isShort('spaced # shorts'), isTrue);
  });

  test('the hash is required, so real titles are not mistaken for Shorts', () {
    // Being wrong is asymmetric: a false positive sends a real song down the
    // slower path, a false negative only wastes one round trip.
    expect(JioSaavnService.isShort('Short Story'), isFalse);
    expect(JioSaavnService.isShort('The Shorts — a song about summer'), isFalse);
    expect(JioSaavnService.isShort('Kesariya (Lyrical) | Brahmastra'), isFalse);
    expect(JioSaavnService.isShort('Shortsighted'), isFalse);
  });
  _titleSidesTests();
  _filmCutTests();
}

void _titleSidesTests() {
  test('a title that names its artist is offered as both of its halves', () {
    // Three of these put the artist first and three put it last, and no rule
    // tells them apart — "Saiyyan" and "Kailash Kher" are both plausible song
    // titles. So both sides come back and the caller tries each.
    expect(JioSaavnService.titleSides('Anuv Jain - HUSN'), ['Anuv Jain', 'HUSN']);
    expect(JioSaavnService.titleSides('Zaroor – Aparshakti Khurana'),
        ['Zaroor', 'Aparshakti Khurana']);
    expect(JioSaavnService.titleSides('Saiyyan - Kailash Kher'), ['Saiyyan', 'Kailash Kher']);
  });

  test('a hyphen inside a word is not a credit', () {
    // The space around the dash is the whole signal.
    expect(JioSaavnService.titleSides('Spider-Man Theme'), isEmpty);
    expect(JioSaavnService.titleSides('Lo-fi Beats'), isEmpty);
  });

  test('nothing worth splitting comes back empty', () {
    expect(JioSaavnService.titleSides('Tum Se Hi'), isEmpty);
    expect(JioSaavnService.titleSides('A - B'), isEmpty, reason: 'both sides too short');
    expect(JioSaavnService.titleSides('Artist - Song - Remixer - Label'), isEmpty,
        reason: 'a string of credits is a guess not worth the round trips');
  });
}

Map<String, dynamic> _filmSong(String title, String album, int duration) => {
      'title': title,
      'more_info': {'album': album, 'duration': '$duration', 'encrypted_media_url': 'x'},
    };

void _filmCutTests() {
  test('the film being named is what tells an edit from a cover', () {
    // "Bulleya | Full Song | Sultan": 186s on screen, 373s on the album. The
    // same official recording, cut down for the sequence — and a cover does
    // not come from the same soundtrack.
    expect(
      JioSaavnService.namesTheFilm(_filmSong('Bulleya', 'Sultan', 373),
          'Bulleya | Full Song | Sultan | Salman Khan', 'Bulleya'),
      isTrue,
    );
  });

  test('an unrelated soundtrack is not evidence', () {
    // Another film's Bulleya is exactly the wrong-song case this exists to
    // catch — the album has to be named IN the video title.
    expect(
      JioSaavnService.namesTheFilm(_filmSong('Bulleya', 'Ae Dil Hai Mushkil', 320),
          'Bulleya | Full Song | Sultan', 'Bulleya'),
      isFalse,
    );
  });

  test("a single's album is its own name, and proves nothing", () {
    // Almost every single names its album after the song. Without this guard
    // the length check would be waved through for the whole singles catalogue,
    // which is what most covers are of.
    expect(
      JioSaavnService.namesTheFilm(
          _filmSong('Husn', 'Husn', 400), 'Anuv Jain - HUSN (Official Video)', 'Husn'),
      isFalse,
    );
  });

  test('a short album name is inside every string, so it is refused', () {
    expect(
      JioSaavnService.namesTheFilm(
          _filmSong('Kal Ho Naa Ho', 'KHNH', 300), 'Kal Ho Naa Ho | Full Song', 'Kal Ho Naa Ho'),
      isFalse,
    );
  });
}
