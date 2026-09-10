import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/services/library_service.dart';
import 'package:mehfil_app/services/playlist_bundle.dart';

/// "Share all playlists" must carry every kind of saved list: a pasted link and
/// a Spotify URI as the address that reopens them, a built list (Mixes, own)
/// as its songs. Nothing is silently dropped. Mirrors lib/bundleSource.test.mts.
void main() {
  SavedList list(String id, {List<Track> tracks = const []}) =>
      SavedList(id: id, title: id, tracks: tracks, savedAt: 0);

  test('every kind of list survives the round trip', () {
    final out = decodePlaylistBundle(encodePlaylistBundle([
      list('https://www.jiosaavn.com/album/x/abc'),
      list('spotify:playlist:37i9dQZF1DXcBWIGoYBM5M'),
      list('mehfil:mixes', tracks: [Track(videoId: 'dQw4w9WgXcQ', title: 'Song', artist: 'A')]),
    ]));
    expect(out.map((l) => l.url), [
      'https://www.jiosaavn.com/album/x/abc',
      'spotify:playlist:37i9dQZF1DXcBWIGoYBM5M',
      null,
    ]);
    expect(out.last.tracks.single.title, 'Song');
  });

  test('a built list with no songs carries nothing, so it is left out', () {
    expect(decodePlaylistBundle(encodePlaylistBundle([list('mehfil:empty')])), isEmpty);
  });
}
