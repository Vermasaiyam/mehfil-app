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

  group('and which of OUR pages the app can actually show', () {
    // The reported one: our host, so the app gets the link, but there is no
    // /download screen in the app — it belongs in a browser, with an address
    // bar and the person's own sign-ins.
    test('a page that only exists on the website is not an in-app page', () {
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/download'), isFalse);
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/blog/anything'), isFalse);
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/'), isFalse);
    });

    test('the three the app does show stay inside it', () {
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/about'), isTrue);
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/privacy'), isTrue);
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/terms/'), isTrue);
      // Case and a trailing slash are the same page to a person.
      expect(isInAppSitePage('https://mehfilmusic.vercel.app/About'), isTrue);
    });

    test('a page of ours is still a page, whichever way it opens', () {
      // isOwnSitePage decides "do not search for this"; isInAppSitePage
      // decides "show it here or hand it to a browser". /download is both a
      // page of ours AND one the app cannot show.
      const download = 'https://mehfilmusic.vercel.app/download';
      expect(isOwnSitePage(download, 'mehfilmusic.vercel.app'), isTrue);
      expect(isInAppSitePage(download), isFalse);
    });
  });
}
