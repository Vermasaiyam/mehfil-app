import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// The match scorer decides which JioSaavn hit actually plays, so getting it
/// wrong means the wrong song. Mirrors the website's lib/saavn.test.mts —
/// the two scorers have to agree or the app and the site play different audio.

Map<String, dynamic> song(String title, String primary, int duration, [String? album]) => {
      'title': title,
      'more_info': {
        'encrypted_media_url': 'x',
        'duration': '$duration',
        if (album != null) 'album': album,
        'artistMap': {
          'primary_artists': [
            {'name': primary},
          ],
        },
      },
    };

void main() {
  final saavn = JioSaavnService();

  test('a short unplugged cut does not beat the full track', () {
    // The real hits JioSaavn returns for this query, in its own order. Before
    // the fix "Unplugged" won by half a point and played 55 seconds.
    final results = [
      song('Tere Vaaste (From &quot;Zara Hatke Zara Bachke&quot;)', 'Varun Jain', 189),
      song('Tere Vaaste - Unplugged', 'Varun Jain', 55),
      song('Tere Vaaste - Akbar Sami Techno Mix', 'Varun Jain', 295),
      song('Tere Vaaste - Chill Lofi', 'Varun Jain', 157),
      song('Tere Vaaste - Jhankar Beats', 'Varun Jain', 189),
      song('Tere Vaaste - Club Mix', 'Varun Jain', 169),
    ];
    final best = saavn.pickBest(results, 'Tere Vaaste', 'Varun Jain, Sachin-Jigar');
    expect(best?['title'], contains('Zara Hatke'));
  });

  test('a snippet loses to the full track even when its title does not say so', () {
    final results = [
      song('Kesariya', 'Arijit Singh', 41), // ranked first, but 41 seconds
      song('Kesariya', 'Arijit Singh', 268),
    ];
    final best = saavn.pickBest(results, 'Kesariya', 'Arijit Singh');
    expect(best?['more_info']['duration'], '268');
  });

  test('a genuinely short song still wins when it is the only match', () {
    // An album interlude is honestly 50 seconds. The penalty must not bury it.
    final results = [song('Interlude', 'Some Artist', 50)];
    expect(saavn.pickBest(results, 'Interlude', 'Some Artist')?['title'], 'Interlude');
  });

  // The rest come from the website's `npm run accuracy`, which runs the same
  // scoring against live JioSaavn over an 89-song corpus. Each is a real result
  // set that was picked wrongly, reduced to the hits that mattered. Kept
  // identical to lib/saavn.test.mts — the two scorers must not drift.

  test('another band with the same song title is not the song', () {
    // Five of the first eight reports from the report button were this: a song
    // imported by name has no videoId, so strict mode was off, and a penalty
    // is only a penalty. Muse's "Hysteria" runs 227 seconds and the other
    // band's 226, so the length gate waved it through and nothing else could
    // tell them apart. Refusing is safe — the caller then searches YouTube by
    // name and plays the real one.
    expect(saavn.pickBest([song('Hysteria', 'Some Other Band', 226)], 'Hysteria', 'Muse'), isNull);
  });

  test('one name in common is enough when the credits are longer', () {
    // The refusal above must not become "every credit must line up": JioSaavn
    // routinely names fewer (or more) artists than the import knows.
    final best = saavn.pickBest(
      [song('Feel Good Inc.', 'Gorillaz', 222)],
      'Feel Good Inc.',
      'Gorillaz, De La Soul',
    );
    expect(best?['title'], 'Feel Good Inc.');
  });

  test('a cover does not stand in for an artist the catalogue lacks', () {
    // Adele is not on JioSaavn. Every hit is a filler cover with her exact
    // title, and several are truncated files.
    final results = [
      song('Someone Like You', 'Nicola Farina', 280),
      song('Someone Like You', 'Danielle Sanders', 285),
      song('Someone Like You', 'Flor Soto', 284),
    ];
    expect(saavn.pickBest(results, 'Someone Like You', 'Adele'), isNull);
  });

  test('a pasted YouTube title still finds the song', () {
    final results = [
      song('Kesariya', 'Arijit Singh', 268),
      song('Kesariya Rangu', 'Someone', 278),
      song('Kesariya (Dance Mix)', 'Someone', 197),
      song('Kesariya Audio Teaser (From &quot;Brahmastra&quot;)', 'Arijit Singh', 44),
      song('Kesariya (From &quot;Brahmastra&quot;)', 'Arijit Singh', 268),
    ];
    final best = saavn.pickBest(results, 'Kesariya - Brahmastra', null);
    expect(best?['title'], contains('From'));
  });

  test('the same song spelled without the space is the same song', () {
    // JioSaavn writes "Buttabomma"; Spotify writes "Butta Bomma".
    final results = [song('Buttabomma', 'Armaan Malik', 198)];
    expect(saavn.pickBest(results, 'Butta Bomma', 'Armaan Malik')?['title'], 'Buttabomma');
  });

  test('the right artist alone is not a match', () {
    // "Neene Modalu Sonu Nigam" returned "Falak Dekhun" — a different song that
    // happens to be his.
    final results = [song('Falak Dekhun (Sonu Nigam)', 'Sonu Nigam', 313)];
    expect(saavn.pickBest(results, 'Neene Modalu', 'Sonu Nigam'), isNull);
  });

  test('a variant word inside an ordinary word is not a variant', () {
    // 'live' sits inside "Alive", 'mix' inside "Mixtape".
    final results = [song('Alive', 'Some Artist', 210)];
    expect(saavn.pickBest(results, 'Alive', 'Some Artist')?['title'], 'Alive');
  });

  test('asking for a variant gets you the variant', () {
    final results = [
      song('Tere Vaaste (From &quot;Zara Hatke Zara Bachke&quot;)', 'Varun Jain', 189),
      song('Tere Vaaste - Unplugged', 'Varun Jain', 55),
    ];
    final best = saavn.pickBest(results, 'Tere Vaaste Unplugged', 'Varun Jain');
    expect(best?['title'], contains('Unplugged'));
  });

  test('when every hit is a variant, none of them is the song', () {
    // The original is simply not in the catalogue; a LoFi cut is not a
    // substitute for it. YouTube has the real one.
    final results = [
      song('Amake Amar Moto Thakte Dao - LoFi', 'Anupam Roy', 141),
      song('Amake Amar Moto Thakte Dao - Cover', 'Anupam Roy', 204),
    ];
    expect(saavn.pickBest(results, 'Amake Amar Moto Thakte Dao', 'Anupam Roy'), isNull);
  });

  test('a title spelled with doubled letters is the same song', () {
    // The mix that played one song and showed another: JioSaavn writes "Dil Kaa
    // Jo Haal Hai", YouTube writes "Dil Ka Jo Haal Hai". Four of five words
    // matched, and an 8D cover spelled exactly took it instead.
    final results = [
      song('Dil Kaa Jo Haal Hai', 'Abhijeet, Shreya Ghoshal', 302, 'Besharam'),
      song('Dil Ka Jo Haal Hai', 'Kamran Alam', 204, '8d Fever Of Love'),
    ];
    final best = saavn.pickBest(results, 'Dil Ka Jo Haal Hai', null);
    expect(best?['more_info']['album'], 'Besharam');
  });

  test('the album is read for what the title will not admit', () {
    final results = [
      song('Some Song', 'Cover Artist', 200, '8d Fever Of Love'),
      song('Some Song', 'Cover Artist', 200, 'The Original Film'),
    ];
    final best = saavn.pickBest(results, 'Some Song', 'Cover Artist');
    expect(best?['more_info']['album'], 'The Original Film');
  });

  test('a real song on a compilation is demoted, not rejected', () {
    // Half weight: "Party Mix" is a compilation, not a remix, and when it is
    // the only pressing there is it still has to play.
    final results = [song('Some Song', 'Real Singer', 240, 'Bollywood Party Mix')];
    expect(saavn.pickBest(results, 'Some Song', 'Real Singer')?['title'], 'Some Song');
  });

  test('length tells a song from a cover of it, which a title cannot', () {
    final results = [
      song('Dil Ka Jo Haal Hai', 'Kamran Alam', 204, '8d Fever Of Love'),
      song('Dil Kaa Jo Haal Hai', 'Abhijeet, Shreya Ghoshal', 302, 'Besharam'),
    ];
    final best = saavn.pickBest(results, 'Dil Ka Jo Haal Hai', null, 322);
    expect(best?['more_info']['duration'], '302');
  });

  test('a length that matches nothing does not veto the only recording', () {
    // A signal, not a filter: no audio is worse than imperfect audio.
    final results = [song('Some Song', 'Real Singer', 240)];
    expect(saavn.pickBest(results, 'Some Song', 'Real Singer', 600)?['title'], 'Some Song');
  });

  test('a hit whose every word is in the query is a match', () {
    // "Tera Hone Laga Hoon Lyrical - Ajab Prem Ki Ghazab Kahani" against
    // JioSaavn's bare "Tera Hone Laga Hoon": four of nine words, which scored
    // 2.2 and lost, so the song was called missing and the queue skipped it.
    final results = [song('Tera Hone Laga Hoon', 'Atif Aslam', 265)];
    final best = saavn.pickBest(
        results, 'Tera Hone Laga Hoon - Ajab Prem Ki Ghazab Kahani', null);
    expect(best?['title'], 'Tera Hone Laga Hoon');
  });

  group('requireArtist (a track opened by exact video id)', () {
    // A hit whose artist metadata is MISSING used to pass on the exact title
    // alone — the app-only "Haseena plays a random Bollywood song" bug. With a
    // real video to fall back to, refuse it.
    Map<String, dynamic> noArtist(String title, int duration) => {
          'title': title,
          'more_info': {'encrypted_media_url': 'x', 'duration': '$duration'},
        };

    test('a same-title hit with no artist data is refused', () {
      final results = [noArtist('Haseena', 200)];
      // Default (no fallback) still takes it; strict mode refuses it.
      expect(saavn.pickBest(results, 'Haseena', 'Kayden Sharma')?['title'], 'Haseena');
      expect(saavn.pickBest(results, 'Haseena', 'Kayden Sharma', null, null, true), isNull);
    });

    test('a shared surname is not enough in strict mode', () {
      final results = [song('Haseena', 'Neha Sharma', 205)];
      // Lenient: "Sharma" overlaps → accepted (the wrong song). Strict: every
      // distinctive token must agree, so "Kayden" missing → refused → the video.
      expect(saavn.pickBest(results, 'Haseena', 'Kayden Sharma')?['title'], 'Haseena');
      expect(saavn.pickBest(results, 'Haseena', 'Kayden Sharma', null, null, true), isNull);
    });

    test('the genuine artist still matches in strict mode', () {
      final results = [song('Haseena', 'Kayden Sharma', 200)];
      expect(saavn.pickBest(results, 'Haseena', 'Kayden Sharma', null, null, true)?['title'],
          'Haseena');
    });
  });

  group('strictLength (a track opened by exact video id)', () {
    // A curated YouTube track: we hold the exact video, so a different-LENGTH
    // recording of the same title must NOT play as audio over it. The film-cut
    // forgiveness (album names the film) is for imports with no video to fall
    // back to; here it is disabled so audio always matches the video.
    test('a film-cut of a different length is refused when strict', () {
      // Video is the 186s film cut; JioSaavn holds the 373s album cut of the
      // same film. Default forgives it (namesTheFilm), strict refuses → video.
      final results = [song('Bulleya', 'Amit Mishra', 373, 'Sultan')];
      const ctx = 'Bulleya | Full Song | Sultan';
      // Default: forgiven and played.
      expect(saavn.pickBest(results, 'Bulleya', null, 186, ctx)?['title'], 'Bulleya');
      // Strict: refused, so the exact video plays instead.
      expect(saavn.pickBest(results, 'Bulleya', null, 186, ctx, false, true), isNull);
    });

    test('an exact-length match still plays when strict', () {
      final results = [song('Bulleya', 'Amit Mishra', 188, 'Sultan')];
      expect(
          saavn.pickBest(results, 'Bulleya', null, 186, 'Bulleya | Sultan', false, true)?['title'],
          'Bulleya');
    });
  });
}
