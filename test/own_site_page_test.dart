import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/deep_link_service.dart';

/// Which of our own links have nothing to play in them.
///
/// This exists because of a real one: a broadcast notification carrying
/// https://mehfilmusic.vercel.app/about opened the app (Android gives our own
/// domain to the app, not to a browser), the link fell through to the search
/// path, and an unrelated song started playing.
void main() {
  const host = 'mehfilmusic.vercel.app';

  test('a page of ours with no payload is a page, not something to play', () {
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/about', host), isTrue);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/privacy', host), isTrue);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/faq/', host), isTrue);
  });

  test('anything carrying a payload still goes down the normal path', () {
    // Share links, artist links, song links — all of them have query
    // parameters, and all of them must keep working as they always did.
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/?s=abc', host), isFalse);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/?list=PL123', host), isFalse);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/?artist=Arijit', host), isFalse);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/about?x=1', host), isFalse);
  });

  test('the home page is the app itself, so it is not a page to open', () {
    expect(isOwnSitePage('https://mehfilmusic.vercel.app', host), isFalse);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/', host), isFalse);
  });

  test('somebody else\'s site is never ours', () {
    expect(isOwnSitePage('https://youtube.com/watch', host), isFalse);
    expect(isOwnSitePage('https://notmehfilmusic.vercel.app/about', host), isFalse);
    expect(isOwnSitePage('not a url at all', host), isFalse);
    expect(isOwnSitePage('https://mehfilmusic.vercel.app/about', ''), isFalse);
  });
}
