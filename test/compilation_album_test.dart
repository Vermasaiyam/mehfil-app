import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/audio_handler.dart';

// The dedup prefers an original album over a compilation for the same song, so
// the cover is the film/album art, not a "best of" collage (the "Tum Hi Ho"
// showed a World Music Day cover bug). This checks the classifier it hinges on.
void main() {
  test('compilation albums are recognised', () {
    for (final a in const [
      'World Music Day - Best Of Bollywood Hits',
      'Best Of Arijit Singh - Collection',
      'Trending Love Songs',
      'Romantic Classics Hits',
      'Sachin Jigar Bollywood Hits',
      'Non Stop Party Mashup',
    ]) {
      expect(MehfilAudioHandler.isCompilationAlbum(a), isTrue, reason: a);
    }
  });

  test('real album/film releases are NOT compilations', () {
    for (final a in const ['Aashiqui 2', 'Dhurandhar', 'Bhediya', 'Race 2', '']) {
      expect(MehfilAudioHandler.isCompilationAlbum(a), isFalse, reason: a);
    }
    expect(MehfilAudioHandler.isCompilationAlbum(null), isFalse);
  });
}
