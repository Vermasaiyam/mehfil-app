import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

/// The gate that decides whether an uploader-derived artist is trusted enough to
/// REQUIRE a JioSaavn match to agree with it. It must say yes for an indie
/// single whose title names the performer (so a wrong same-title recording is
/// rejected and the exact video's audio plays) and no for a label channel (so
/// every label-uploaded Bollywood song isn't pushed off JioSaavn).
void main() {
  test('titleNamesArtist — trusts an uploader named in the title', () {
    // The exact reported case: audio was playing a different "Long Time No See".
    expect(
      titleNamesArtist(
        'LONG TIME NO SEE - TAIMOUR BAIG ft. AUR | Prod. Raffey Anwar (Official Lyrical Video)',
        'Taimour Baig',
      ),
      isTrue,
    );
    // An artist who uploads under their own name, title-cased differently.
    expect(titleNamesArtist('Tum Hi Ho - Arijit Singh', 'Arijit Singh'), isTrue);
  });

  test('titleNamesArtist — rejects a label channel not named in the title', () {
    // A label upload: the channel name never appears in the song title, so the
    // real JioSaavn artist (Arijit Singh) must still be allowed to match.
    expect(titleNamesArtist('Kesariya (Full Video) | Brahmastra', 'T-Series'), isFalse);
    expect(titleNamesArtist('Tum Hi Ho', 'Arijit Singh'), isFalse);
    // Empty / junk never qualifies.
    expect(titleNamesArtist('Some Song', ''), isFalse);
  });

  test('titleNamesArtist — rejects a wrong same-title video by another artist', () {
    // The "saved the wrong song" bug: resolving "Long Time No See" by Taimour Baig
    // must NOT match a different artist's "Long Time No See" (from the screenshot).
    expect(
      titleNamesArtist('Long Time No See - MC Square, Radhika Bhide', 'Taimour Baig'),
      isFalse,
    );
    expect(titleNamesArtist('Long Drive - Mika Singh', 'Taimour Baig'), isFalse);
    // The real one — title/channel names the artist — matches.
    expect(
      titleNamesArtist('LONG TIME NO SEE - TAIMOUR BAIG ft. AUR (Official Video)', 'Taimour Baig'),
      isTrue,
    );
  });
}
