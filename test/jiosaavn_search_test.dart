import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/jiosaavn.dart';

/// The results list is built by parsing JioSaavn's search JSON, so a parsing
/// slip means missing or garbled songs in search.
void main() {
  final svc = JioSaavnService();

  test('maps title/artist/duration, decodes entities, upscales art, drops unplayable', () {
    final body = {
      'results': [
        {
          'title': 'Kesariya &amp; More',
          'image': 'https://c.saavncdn.com/x/cover-150x150.jpg',
          'more_info': {
            'encrypted_media_url': 'enc',
            'duration': '268',
            'artistMap': {
              'primary_artists': [
                {'name': 'Arijit Singh'},
              ],
            },
          },
        },
        {
          // no encrypted_media_url → unplayable → skipped
          'title': 'Not Playable',
          'more_info': {'duration': '100'},
        },
      ],
    };
    final out = svc.parseSearchResults(body);
    expect(out.length, 1);
    expect(out.first.title, 'Kesariya & More');
    expect(out.first.artist, 'Arijit Singh');
    expect(out.first.seconds, 268);
    expect(out.first.image, contains('500x500'));
    // 'enc' isn't valid encrypted data, so the URL stays null and play falls
    // back to a fresh resolve — the row is still returned.
    expect(out.first.url, isNull);
  });

  test('empty on a malformed body', () {
    expect(svc.parseSearchResults('nonsense'), isEmpty);
    expect(svc.parseSearchResults({'no': 'results'}), isEmpty);
  });
}
