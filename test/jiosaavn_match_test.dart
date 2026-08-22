import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// The match scorer decides which JioSaavn hit actually plays, so getting it
/// wrong means the wrong song. Mirrors the website's lib/saavn.test.mts —
/// the two scorers have to agree or the app and the site play different audio.

Map<String, dynamic> song(String title, String primary, int duration) => {
      'title': title,
      'more_info': {
        'encrypted_media_url': 'x',
        'duration': '$duration',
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
}
