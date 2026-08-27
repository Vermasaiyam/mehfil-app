import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/library_service.dart';
import 'package:mehfil_app/services/playlist_bundle.dart';

void main() {
  test('bundle round-trips source and own lists', () {
    final lists = [
      SavedList(id: 'https://youtube.com/playlist?list=ABC', title: 'YT List', tracks: const [], savedAt: 1),
      SavedList(
        id: 'mehfil:own:1',
        title: 'My Mix',
        source: 'own',
        savedAt: 1,
        tracks: [
          Track(videoId: 'vid1', title: 'Song One', artist: 'Artist A'),
          Track(videoId: 'vid2', title: 'Song Two'),
        ],
      ),
      // An empty own list carries nothing and is dropped.
      SavedList(id: 'mehfil:own:2', title: 'Empty', source: 'own', tracks: const [], savedAt: 1),
    ];

    final decoded = decodePlaylistBundle(encodePlaylistBundle(lists));
    expect(decoded.length, 2);

    expect(decoded[0].url, 'https://youtube.com/playlist?list=ABC');
    expect(decoded[0].title, 'YT List');

    expect(decoded[1].url, isNull);
    expect(decoded[1].title, 'My Mix');
    expect(decoded[1].tracks.length, 2);
    expect(decoded[1].tracks[0].videoId, 'vid1');
    expect(decoded[1].tracks[0].artist, 'Artist A');
    expect(decoded[1].tracks[1].artist, isNull);

    // A malformed value never throws.
    expect(decodePlaylistBundle('not-base64!!'), isEmpty);
  });

  test('bundleParamOf pulls the query value', () {
    expect(bundleParamOf('https://x/?bundle=ABC123'), 'ABC123');
    expect(bundleParamOf('https://x/?list=foo'), isNull);
  });
}
