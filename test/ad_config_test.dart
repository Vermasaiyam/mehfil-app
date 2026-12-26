import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/ad_config.dart';

void main() {
  test('a public cloud share link in a media field becomes the file itself', () {
    const d =
        'https://drive.usercontent.google.com/download?id=AbC_123-x&export=download&confirm=t';
    expect(safeMediaLink('https://drive.google.com/file/d/AbC_123-x/view?usp=sharing'), d);
    expect(safeMediaLink('https://drive.google.com/open?id=AbC_123-x'), d);
    expect(safeMediaLink('https://drive.google.com/uc?export=download&id=AbC_123-x'), d);
    expect(safeMediaLink('https://docs.google.com/uc?id=AbC_123-x'), d);
    expect(safeMediaLink('https://drive.google.com/drive/folders/AbC_123-x'),
        'https://drive.google.com/drive/folders/AbC_123-x');
    expect(safeMediaLink('https://www.dropbox.com/scl/fi/abc/clip.mp4?rlkey=xyz&dl=0'),
        'https://www.dropbox.com/scl/fi/abc/clip.mp4?rlkey=xyz&raw=1');
    expect(safeMediaLink('https://www.dropbox.com/s/abc/p.png'),
        'https://www.dropbox.com/s/abc/p.png?raw=1');
    for (final link in [
      'https://1drv.ms/v/s!AbCdEf?e=x',
      'https://onedrive.live.com/redir?resid=A!1&authkey=!B',
    ]) {
      final tok = base64Url.encode(utf8.encode(Uri.parse(link).toString())).replaceAll('=', '');
      expect(safeMediaLink(link), 'https://api.onedrive.com/v1.0/shares/u!$tok/root/content');
    }
    expect(safeMediaLink('https://github.com/o/r/blob/main/ads/a.png'),
        'https://raw.githubusercontent.com/o/r/main/ads/a.png');
    expect(safeMediaLink('https://github.com/o/r'), 'https://github.com/o/r');
    expect(safeMediaLink('https://res.cloudinary.com/x/a.mp4'), 'https://res.cloudinary.com/x/a.mp4');
    expect(safeMediaLink('http://drive.google.com/file/d/A/view'), '');
    expect(safeMediaLink('not a url'), '');
  });
  test('no document, junk or missing fields → everything off', () {
    for (final raw in [null, 'nope', 42, <String, Object?>{}, {'enabled': 'yes'}]) {
      final cfg = AdsConfig.parse(raw);
      expect(cfg.enabled, isFalse);
      expect(cfg.creativesFor('banner'), isEmpty);
    }
  });

  test('only https links survive', () {
    expect(safeAdLink('https://nirmaan.ai'), 'https://nirmaan.ai');
    for (final bad in [
      'javascript:alert(1)', 'http://nirmaan.ai', 'data:text/html,x',
      'intent://x', '', 'nirmaan.ai', 'https://',
    ]) {
      expect(safeAdLink(bad), '', reason: bad);
    }
  });

  test('an image with no usable url is dropped, not half-rendered', () {
    expect(AdItem.parse({'kind': 'image', 'url': 'javascript:x'}), isNull);
    expect(AdItem.parse({'kind': 'video', 'url': ''}), isNull);
    expect(AdItem.parse({'kind': 'builtin'})?.kind, AdKind.builtin);
    expect(AdItem.parse('nope'), isNull);
  });

  test('fallback links: https only, capped at 5, in order after the primary', () {
    final many = List.generate(8, (i) => 'https://cdn.example.com/$i.mp4');
    final item = AdItem.parse({
      'kind': 'video',
      'url': 'https://cdn.example.com/0main.mp4',
      'fallbackUrls': many,
    })!;
    expect(item.fallbackUrls.length, kMaxFallbackUrls);
    expect(item.fallbackUrls, many.take(kMaxFallbackUrls).toList());
    expect(item.mediaCandidates,
        ['https://cdn.example.com/0main.mp4', ...many.take(kMaxFallbackUrls)]);

    // A bad one among good ones is dropped, not kept as a dead candidate.
    final mixed = AdItem.parse({
      'kind': 'image',
      'url': 'https://cdn.example.com/a.png',
      'fallbackUrls': ['javascript:x', 'https://cdn.example.com/b.png', ''],
    })!;
    expect(mixed.fallbackUrls, ['https://cdn.example.com/b.png']);

    // None given: the primary is the only candidate.
    final none = AdItem.parse({'kind': 'image', 'url': 'https://cdn.example.com/a.png'})!;
    expect(none.fallbackUrls, isEmpty);
    expect(none.mediaCandidates, ['https://cdn.example.com/a.png']);
  });

  test('strings are clamped and lists are not capped', () {
    final long = 'x' * 500;
    final cfg = AdsConfig.parse({
      'enabled': true,
      'banner': {
        'enabled': true,
        'items': List.generate(50, (_) => {'kind': 'builtin', 'title': long}),
      },
    });
    expect(cfg.banner.items.length, 50);
    expect(cfg.banner.items.first.title.length, kMaxAdString);
  });

  test('a format with no items shows the house cards; master off shows nothing', () {
    final on = AdsConfig.parse({'enabled': true, 'banner': {'enabled': true}});
    expect(on.creativesFor('banner'), kHouseAds);
    final off = AdsConfig.parse({'enabled': false, 'banner': {'enabled': true}});
    expect(off.creativesFor('banner'), isEmpty);
  });

  test('links carry UTM and fall back to the global default', () {
    final cfg = AdsConfig.parse({
      'enabled': true,
      'defaultLink': 'https://nirmaan.ai/x',
      'utmCampaign': 'diwali',
    });
    final uri = Uri.parse(cfg.linkFor(const AdItem(), 'popup'));
    expect('${uri.origin}${uri.path}', 'https://nirmaan.ai/x');
    expect(uri.queryParameters['utm_source'], 'mehfil');
    expect(uri.queryParameters['utm_medium'], 'popup');
    expect(uri.queryParameters['utm_campaign'], 'diwali');
  });

  group('an ad does not have to go anywhere', () {
    test('a default link cleared by the admin stays cleared', () {
      final cfg = AdsConfig.parse({'enabled': true, 'defaultLink': ''});
      expect(cfg.defaultLink, '');
      expect(cfg.linkFor(const AdItem(), 'popup'), '');
    });

    test('a document that never mentions one still gets the built-in link', () {
      final cfg = AdsConfig.parse({'enabled': true});
      expect(cfg.defaultLink, kDefaultAdLink);
    });

    test('one plain card among linked ones opens nothing', () {
      final cfg = AdsConfig.parse({
        'enabled': true,
        'defaultLink': 'https://nirmaan.ai',
      });
      expect(cfg.linkFor(const AdItem(noLink: true), 'banner'), '');
      // Its neighbours are untouched.
      expect(cfg.linkFor(const AdItem(), 'banner'), startsWith('https://nirmaan.ai'));
    });

    test('no link survives a round trip through the document', () {
      const item = AdItem(kind: AdKind.image, url: 'https://x.test/a.png', noLink: true);
      final back = AdItem.parse(item.toMap());
      expect(back?.noLink, isTrue);
      // And the default — false — is not written at all.
      expect(const AdItem().toMap().containsKey('noLink'), isFalse);
    });
  });

  test('placement: nothing ticked means nowhere', () {
    expect(screenTicked(const [], 'home'), isFalse);
    expect(screenTicked(const ['home'], 'home'), isTrue);
    expect(screenTicked(const ['home'], 'search'), isFalse);
  });

  test('popup frequency caps', () {
    const hour = 3600 * 1000;
    expect(
        popupAllowed(frequency: 'session', everyHours: 6, shownThisSession: true, lastShownAt: null, now: 100 * hour),
        isFalse);
    expect(
        popupAllowed(frequency: 'session', everyHours: 6, shownThisSession: false, lastShownAt: 99 * hour, now: 100 * hour),
        isTrue);
    expect(
        popupAllowed(frequency: 'daily', everyHours: 6, shownThisSession: false, lastShownAt: 99 * hour, now: 100 * hour),
        isFalse);
    expect(
        popupAllowed(frequency: 'daily', everyHours: 6, shownThisSession: false, lastShownAt: 70 * hour, now: 100 * hour),
        isTrue);
    expect(
        popupAllowed(frequency: 'hours', everyHours: 6, shownThisSession: false, lastShownAt: 95 * hour, now: 100 * hour),
        isFalse);
  });

  test('audio ad: off unless the admin said when', () {
    final cfg = AdsConfig.parse({'enabled': true, 'audio': {'enabled': true}}).audio;
    bool due(AudioAdConfig c) => audioAdDue(
        cfg: c, songsThisSession: 50, songsSinceAd: 50, minutesSinceAd: 999,
        minutesSinceStart: 999, adsThisHour: 0, adsToday: 0);
    expect(due(cfg), isFalse);
    expect(
        audioAdDue(cfg: AdsConfig.parse({'enabled': true, 'audio': {'enabled': true, 'everySongs': 3}}).audio,
            songsThisSession: 50, songsSinceAd: 50, minutesSinceAd: 999,
            minutesSinceStart: 999, adsThisHour: 0, adsToday: 0),
        isTrue);
  });

  test('audio ad: every guard rail can say no', () {
    final cfg = AdsConfig.parse({
      'enabled': true,
      'audio': {
        'enabled': true, 'everySongs': 3, 'notBeforeSongs': 2,
        'minGapMinutes': 15, 'maxPerHour': 2, 'maxPerDay': 8,
      },
    }).audio;
    bool due({
      int songsThisSession = 10, int songsSinceAd = 3, int minutesSinceAd = 20,
      int adsThisHour = 0, int adsToday = 0, bool blocked = false,
    }) =>
        audioAdDue(
            cfg: cfg, songsThisSession: songsThisSession, songsSinceAd: songsSinceAd,
            minutesSinceAd: minutesSinceAd, minutesSinceStart: 20,
            adsThisHour: adsThisHour, adsToday: adsToday, blocked: blocked);
    expect(due(), isTrue);
    expect(due(songsThisSession: 1), isFalse); // first songs of a session
    expect(due(songsSinceAd: 2), isFalse); // not enough songs yet
    expect(due(minutesSinceAd: 5), isFalse); // minimum gap
    expect(due(adsThisHour: 2), isFalse); // hourly cap
    expect(due(adsToday: 8), isFalse); // daily cap
    expect(due(blocked: true), isFalse); // jam / offline / tour
  });

  test('audio clip url must be https, and the card falls back to a builtin', () {
    final cfg = AdsConfig.parse({
      'enabled': true,
      'audio': {'enabled': true, 'clipUrl': 'http://x/a.mp3', 'item': 'junk'},
    }).audio;
    expect(cfg.clipUrl, '');
    expect(cfg.item.kind, AdKind.builtin);
    expect(cfg.maxSeconds, 30);
  });

  group('a picture can carry the words too', () {
    test('an image keeps its text and overlays it by default', () {
      final item = AdItem.parse({
        'kind': 'image',
        'url': 'https://cdn.example.com/a.png',
        'title': 'Diwali sale',
        'cta': 'Shop',
      })!;
      expect(item.isImage, isTrue);
      expect(item.overlay, isTrue);
      expect(item.hasWords, isTrue);
    });

    test('an admin can turn the overlay off for burnt-in artwork', () {
      final item = AdItem.parse({
        'kind': 'image',
        'url': 'https://cdn.example.com/a.png',
        'title': 'Diwali sale',
        'overlay': false,
      })!;
      expect(item.overlay, isFalse);
      // ...and it survives a save/load round trip, which is the whole point
      // of a setting.
      expect(AdItem.parse(item.toMap())!.overlay, isFalse);
    });

    test('a picture with no words has none to overlay', () {
      final item = AdItem.parse({
        'kind': 'image',
        'url': 'https://cdn.example.com/a.png',
      })!;
      expect(item.hasWords, isFalse);
    });
  });

  group('the built-in creatives are a choice, not a given', () {
    const on = {
      'enabled': true,
      'banner': {'enabled': true, 'appScreens': ['home']},
    };

    test('no house key = every default, so old documents are unchanged', () {
      final c = AdsConfig.parse(on);
      expect(c.houseAds, kHouseAdIds);
      expect(c.creativesFor('banner').length, kHouseAdIds.length);
      expect(c.creativesFor('banner').map((i) => i.title),
          contains('Coming soon'));
    });

    test('keeping one keeps exactly that one', () {
      final c = AdsConfig.parse({...on, 'house': ['coming-soon']});
      expect(c.creativesFor('banner').map((i) => i.title), ['Coming soon']);
    });

    test('unknown ids are dropped and the order is ours', () {
      final c = AdsConfig.parse({
        ...on,
        'house': ['nope', 'coming-soon', 'own-app'],
      });
      expect(c.houseAds, ['own-app', 'coming-soon']);
    });

    test('keeping none shows nothing, rather than falling back', () {
      final c = AdsConfig.parse({...on, 'house': <String>[]});
      expect(c.houseAds, isEmpty);
      expect(c.creativesFor('banner'), isEmpty);
    });

    test("a format's own creatives are untouched by the selection", () {
      final c = AdsConfig.parse({
        ...on,
        'house': <String>[],
        'banner': {
          'enabled': true,
          'appScreens': ['home'],
          'items': [
            {'kind': 'image', 'url': 'https://cdn.example.com/a.png'}
          ],
        },
      });
      expect(c.creativesFor('banner').length, 1);
    });
  });

  test('website-only settings survive a trip through the app', () {
    // The phone never renders these, but the admin screen rebuilds the whole
    // document from this model when it saves. Dropping them here meant saving
    // from the phone silently wiped the website's pages and its announcement
    // bar.
    final c = AdsConfig.parse({
      'enabled': true,
      'banner': {
        'enabled': true,
        'appScreens': ['home'],
        'webPages': ['/', '/faq'],
      },
      'listCard': {'enabled': true, 'webPages': ['/download']},
      'announce': {
        'enabled': true,
        'items': [
          {'kind': 'builtin', 'title': 'We are live'}
        ],
      },
    });
    expect(c.banner.webPages, ['/', '/faq']);
    expect(c.listCard.webPages, ['/download']);
    expect(c.announce.enabled, isTrue);
    expect(c.announce.items.single.title, 'We are live');
  });

  group('a format can run on one platform only', () {
    test('both by default', () {
      final c = AdsConfig.parse({
        'enabled': true,
        'banner': {'enabled': true, 'appScreens': ['home']},
      });
      expect(c.banner.app, isTrue);
      expect(c.banner.web, isTrue);
      expect(c.creativesFor('banner'), isNotEmpty);
    });

    test('website only shows nothing in the app', () {
      final c = AdsConfig.parse({
        'enabled': true,
        'banner': {'enabled': true, 'app': false, 'appScreens': ['home']},
      });
      expect(c.creativesFor('banner'), isEmpty);
    });

    test('app only still shows in the app', () {
      final c = AdsConfig.parse({
        'enabled': true,
        'banner': {'enabled': true, 'web': false, 'appScreens': ['home']},
      });
      expect(c.creativesFor('banner'), isNotEmpty);
    });
  });

  group('the spots between songs rotate', () {
    AdsConfig withAudio(Map<String, Object?> audio) =>
        AdsConfig.parse({'enabled': true, 'audio': {'enabled': true, ...audio}});

    test('the built-in NirmaanAI spot is there by default', () {
      final spots = withAudio(const {}).audioCreatives;
      expect(spots, hasLength(1));
      expect(spots.first.clipUrl, isEmpty); // empty = the bundled clip
      expect(spots.first.title, kHouseAds.first.title);
    });

    test('their own spots play in turn, after the built-in one', () {
      final spots = withAudio({
        'items': [
          {'kind': 'builtin', 'title': 'One', 'clipUrl': 'https://x.test/1.mp3'},
          {'kind': 'builtin', 'title': 'Two', 'clipUrl': 'https://x.test/2.mp3'},
        ],
      }).audioCreatives;
      expect(spots.map((s) => s.title), ['Want your own app?', 'One', 'Two']);
      expect(spots.map((s) => s.clipUrl),
          ['', 'https://x.test/1.mp3', 'https://x.test/2.mp3']);
    });

    test('the built-in one can be dropped, leaving only theirs', () {
      final spots = withAudio({
        'useBuiltin': false,
        'items': [
          {'kind': 'builtin', 'title': 'Mine', 'clipUrl': 'https://x.test/1.mp3'},
        ],
      }).audioCreatives;
      expect(spots.map((s) => s.title), ['Mine']);
    });

    test('no built-in and no spots of their own means no spot at all', () {
      expect(withAudio(const {'useBuiltin': false}).audioCreatives, isEmpty);
    });

    test('a spot with words but no file of its own plays the built-in clip', () {
      final spots = withAudio({
        'useBuiltin': false,
        'items': [
          {'kind': 'builtin', 'title': 'Words only'},
        ],
      }).audioCreatives;
      expect(spots, hasLength(1));
      expect(spots.first.clipUrl, isEmpty);
    });

    test('a sound file must be https, like every other link', () {
      final spots = withAudio({
        'useBuiltin': false,
        'items': [
          {'kind': 'builtin', 'title': 'Bad', 'clipUrl': 'javascript:alert(1)'},
        ],
      }).audioCreatives;
      expect(spots.first.clipUrl, isEmpty);
    });

    test('a document from before this folds its single clip in as one spot', () {
      final spots = withAudio({
        'useBuiltin': false,
        'clipUrl': 'https://x.test/old.mp3',
        'item': {'kind': 'builtin', 'title': 'Old card'},
      }).audioCreatives;
      expect(spots, hasLength(1));
      expect(spots.first.title, 'Old card');
      expect(spots.first.clipUrl, 'https://x.test/old.mp3');
    });

    test('the sound file survives a save and load', () {
      final item = AdItem.parse(
          {'kind': 'builtin', 'title': 'A', 'clipUrl': 'https://x.test/a.mp3'})!;
      expect(AdItem.parse(item.toMap())!.clipUrl, 'https://x.test/a.mp3');
    });
  });

  test('the button on a creative is a choice', () {
    expect(AdItem.parse({'kind': 'builtin', 'title': 'Hi'})!.showCta, isTrue);
    final off = AdItem.parse({
      'kind': 'builtin',
      'title': 'Hi',
      'showCta': false,
    })!;
    expect(off.showCta, isFalse);
    // ...and it survives a save/load round trip.
    expect(AdItem.parse(off.toMap())!.showCta, isFalse);
  });

  /// THE SPOTLIGHT FEED. A format that takes over a whole tab has to be
  /// impossible to turn on by accident and impossible to open empty: those are
  /// the two ways a full-screen ad goes wrong, and both are decided here.
  group('phone-sized reels', () {
    const v = 'https://res.cloudinary.com/demo/video/upload/v1795/promo.mp4';
    test('a plain Cloudinary video is asked for at screen size', () {
      expect(reelMediaUrl(v, video: true),
          'https://res.cloudinary.com/demo/video/upload/q_auto,w_720,c_limit/v1795/promo.mp4');
    });
    test('an image gets its own, larger size', () {
      expect(
          reelMediaUrl('https://res.cloudinary.com/demo/image/upload/v1/a.jpg', video: false),
          'https://res.cloudinary.com/demo/image/upload/q_auto,w_1080,c_limit/v1/a.jpg');
    });
    test('the light version for a weak or metered connection is smaller still', () {
      expect(reelMediaUrl(v, video: true, lite: true),
          'https://res.cloudinary.com/demo/video/upload/q_auto:low,w_480,c_limit/v1795/promo.mp4');
      expect(
          reelMediaUrl('https://res.cloudinary.com/demo/image/upload/v1/a.jpg',
              video: false, lite: true),
          'https://res.cloudinary.com/demo/image/upload/q_auto:low,w_720,c_limit/v1/a.jpg');
    });
    test('a URL someone already transformed is left exactly as given', () {
      const t = 'https://res.cloudinary.com/demo/video/upload/c_fill,ar_9:16,w_720/dog.mp4';
      expect(reelMediaUrl(t, video: true), t);
    });
    test('another host, or the wrong kind, is untouched', () {
      expect(reelMediaUrl('https://x.test/video/upload/v1/a.mp4', video: true),
          'https://x.test/video/upload/v1/a.mp4');
      expect(reelMediaUrl(v, video: false), v);
    });
  });

  group('the spotlight feed', () {
    test('is off, unnamed and empty by default', () {
      final cfg = AdsConfig.parse({'enabled': true});
      expect(cfg.reels.enabled, isFalse);
      expect(cfg.reels.label, kDefaultReelsLabel);
      expect(cfg.reels.startMuted, isFalse);
      expect(cfg.creativesFor('reels'), isEmpty);
    });

    test('a switched-off reel is kept in the list but never played', () {
      final cfg = AdsConfig.parse({
        'enabled': true,
        'reels': {
          'enabled': true,
          'items': [
            {'kind': 'video', 'url': 'https://x.test/a.mp4', 'active': false},
            {'kind': 'video', 'url': 'https://x.test/b.mp4'},
          ],
        },
      });
      expect(cfg.reels.items, hasLength(2));
      expect(cfg.reels.items.first.toMap()['active'], isFalse);
      expect(cfg.creativesFor('reels').map((i) => i.url), ['https://x.test/b.mp4']);
    });

    test('a reel needs a real file — house cards are never a feed', () {
      final cfg = AdsConfig.parse({
        'enabled': true,
        'reels': {
          'enabled': true,
          'items': [
            {'kind': 'builtin', 'title': 'Words only'},
            {'kind': 'video', 'url': 'https://x.test/a.mp4', 'title': 'A reel'},
            {'kind': 'image', 'url': 'javascript:alert(1)', 'title': 'Nope'},
          ],
        },
      });
      final items = cfg.creativesFor('reels');
      expect(items.length, 1, reason: 'the builtin and the bad url are both out');
      expect(items.single.title, 'A reel');
    });

    test('obeys the platform switch and the master switch', () {
      Map<String, Object?> doc(bool app, bool master) => {
            'enabled': master,
            'reels': {
              'enabled': true,
              'app': app,
              'items': [
                {'kind': 'image', 'url': 'https://x.test/a.jpg'}
              ],
            },
          };
      expect(AdsConfig.parse(doc(false, true)).creativesFor('reels'), isEmpty,
          reason: 'website-only means no tab on the phone');
      expect(AdsConfig.parse(doc(true, true)).creativesFor('reels').length, 1);
      expect(AdsConfig.parse(doc(true, false)).creativesFor('reels'), isEmpty,
          reason: 'the master switch still wins');
    });

    test('a blank name falls back, a real one is kept', () {
      expect(AdsConfig.parse({'reels': {'label': '   '}}).reels.label,
          kDefaultReelsLabel);
      expect(AdsConfig.parse({'reels': {'label': ' Nazara '}}).reels.label,
          'Nazara');
    });

    test('a reel carries its own link, and may carry none', () {
      final cfg = AdsConfig.parse({
        'enabled': true,
        'defaultLink': 'https://nirmaan.ai',
        'reels': {
          'enabled': true,
          'items': [
            {'kind': 'video', 'url': 'https://x.test/a.mp4', 'link': 'https://example.test/a'},
            {'kind': 'video', 'url': 'https://x.test/b.mp4', 'noLink': true},
            {'kind': 'video', 'url': 'https://x.test/c.mp4'},
          ],
        },
      });
      final items = cfg.creativesFor('reels');
      expect(cfg.linkFor(items[0], 'reels'), startsWith('https://example.test/a'));
      expect(cfg.linkFor(items[1], 'reels'), '', reason: 'a poster opens nothing');
      expect(cfg.linkFor(items[2], 'reels'), startsWith('https://nirmaan.ai'));
    });
  });
}
