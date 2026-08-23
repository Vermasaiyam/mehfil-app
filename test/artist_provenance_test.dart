import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';

/// `Track.artist` means two different things and the value does not say which:
/// an import carries a real credit, a YouTube video carries the uploader's
/// channel. Searching JioSaavn for "Kesariya T-Series" finds nothing, and
/// scoring against a channel name reads every real hit as a wrong-artist cover.
void main() {
  test('a YouTube-built track knows its artist is the uploader', () {
    final yt = Track(
        videoId: 'abc', title: 'Kesariya', artist: 'T-Series', artistIsUploader: true);
    expect(yt.artistIsUploader, isTrue);
    // What audio_handler passes to JioSaavn.
    expect(yt.artistIsUploader ? null : yt.artist, isNull);
  });

  test('an imported track keeps its credit', () {
    final imported = Track(title: 'Kesariya', artist: 'Arijit Singh');
    expect(imported.artistIsUploader, isFalse);
    expect(imported.artistIsUploader ? null : imported.artist, 'Arijit Singh');
  });

  test('the flag survives a round trip through storage', () {
    final yt = Track(
        videoId: 'abc', title: 'Kesariya', artist: 'T-Series', artistIsUploader: true);
    expect(Track.fromJson(yt.toJson()).artistIsUploader, isTrue);
  });

  test('a queue saved before the flag existed reads as a credit', () {
    // Those self-heal when the list is reopened and the resolver rebuilds it.
    final old = Track.fromJson({'videoId': 'abc', 'title': 'Kesariya', 'artist': 'T-Series'});
    expect(old.artistIsUploader, isFalse);
  });
}
