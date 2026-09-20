import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/playlist_bundle.dart';

/// Our own share links. Pasting one into the queue's merge box used to fail:
/// it rewrites to no source, so it fell through every branch and came back as
/// an error — even though the same link opens fine as a deep link.
///
/// Kept in step with the website's lib/import.test.mts, which asserts the same
/// cases against the same alphabet.
void main() {
  test('a share link is recognised by its code or its bundle', () {
    // Verbatim from the report.
    final a = selfShareLink('https://mehfilmusic.vercel.app/?s=ndi538cid');
    expect(a?.code, 'ndi538cid');
    expect(a?.bundle, isNull);

    final b = selfShareLink('https://mehfil-mu.vercel.app/?s=ndi538cid');
    expect(b?.code, 'ndi538cid');

    final c = selfShareLink('https://mehfilmusic.vercel.app/?bundle=eyJ2IjoxfQ');
    expect(c?.bundle, 'eyJ2IjoxfQ');
    expect(c?.code, isNull);
  });

  test("another site's ?s= is not ours", () {
    // The guard that stops this claiming every short query parameter there is.
    expect(selfShareLink('https://example.com/?s=hello'), isNull,
        reason: 'wrong length');
    expect(selfShareLink('https://example.com/?s=NDI538CID'), isNull,
        reason: 'wrong case');
    expect(selfShareLink('https://example.com/?s=ndi538ci0'), isNull,
        reason: '0 is not in the alphabet');
    expect(selfShareLink('https://example.com/?s=ndi538cil'), isNull,
        reason: 'l is not in the alphabet');
    expect(selfShareLink('https://open.spotify.com/playlist/abc?si=EXdiZRDJ'), isNull,
        reason: 'si, not s');
  });

  test('a link with neither is left alone', () {
    expect(selfShareLink('https://open.spotify.com/playlist/5jsCtcQpuA8G5Awq289f7p'), isNull);
    expect(selfShareLink('https://www.youtube.com/playlist?list=PL123'), isNull);
    expect(selfShareLink('not a url at all'), isNull);
    expect(selfShareLink(''), isNull);
  });

  test('isShareCode is exactly the generator\'s shape', () {
    expect(isShareCode('ndi538cid'), isTrue);
    expect(isShareCode(null), isFalse);
    expect(isShareCode('ndi538ci'), isFalse, reason: 'eight');
    expect(isShareCode('ndi538cidx'), isFalse, reason: 'ten');
  });
}
