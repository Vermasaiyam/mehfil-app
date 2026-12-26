/// The NirmaanAI promo configuration — one Firestore document, `config/ads`,
/// read by this app and the website, written only from the admin screen.
///
/// EVERYTHING a listener can see is in here: which formats are on, which
/// screens they appear on, every creative, every link. Nothing about an ad is
/// hardcoded except the built-in house card, which is what "default" means.
///
/// Pure: no Firebase, no widgets, so the parsing, the link rules and the
/// audio-ad timing are testable on their own. The listener lives in
/// services/ads_service.dart.
///
/// Kept in step with the website's lib/adsConfig.ts — the same document feeds
/// both, so a change here is a change there.
library;

import 'dart:convert';

/// What one creative renders as.
enum AdKind { builtin, image, video }

/// Hard caps, mirrored in firestore.rules so a bad write is refused server-side.
const int kMaxAdItems = 20;
const int kMaxAdString = 300;

const String kDefaultAdLink = 'https://nirmaan.ai';

/// Backup URLs per creative — beyond the primary [AdItem.url]. Twin of the
/// website's `MAX_FALLBACK_URLS`.
const int kMaxFallbackUrls = 5;

class AdItem {
  const AdItem({
    this.kind = AdKind.builtin,
    this.url = '',
    this.fallbackUrls = const [],
    this.title = '',
    this.subtitle = '',
    this.cta = '',
    this.link = '',
    this.noLink = false,
    this.overlay = true,
    this.active = true,
    this.showCta = true,
    this.clipUrl = '',
  });

  final AdKind kind;

  /// Image/video URL. Empty for a built-in card.
  final String url;

  /// Backup URLs for the SAME picture/clip, tried in order when [url] (then
  /// each one before it) fails to load — up to [kMaxFallbackUrls]. A second
  /// host for a creative that must not go dark if one host is slow or down
  /// (e.g. a Cloudinary original with a Google Drive copy behind it). Empty
  /// when the admin added none.
  final List<String> fallbackUrls;
  final String title;
  final String subtitle;

  /// Call-to-action label. Empty falls back to the built-in wording.
  final String cta;

  /// Whether the button is drawn at all. Off makes the whole creative the
  /// tap target and nothing else — some artwork wants no button on it.
  final bool showCta;

  /// Tap target. Empty means "use the global default link".
  final String link;

  /// A card that opens NOTHING. Without this, "no link" could only mean
  /// "inherit the default", so a merchant who wanted one plain message among
  /// several linked cards had nowhere to say so. On, the creative is drawn
  /// with no button and no tap target at all, whatever the default is.
  final bool noLink;

  /// Draw the words (and the CTA) over an image or a video. On by default,
  /// so filling the text fields is all it takes; off leaves the picture bare
  /// for a creative that already has its message burnt in.
  final bool overlay;

  /// Off = kept in the list (so it can be switched back on) but never shown.
  final bool active;

  /// The SOUND, for a spot between songs: an https audio file the admin
  /// uploaded somewhere. Empty on an audio creative means the bundled
  /// NirmaanAI spot, which is why "use the built-in" is a creative like any
  /// other and can sit in the rotation beside their own.
  final String clipUrl;

  /// Whether this creative has anything to say over its picture.
  bool get hasWords =>
      title.isNotEmpty || subtitle.isNotEmpty || cta.isNotEmpty;

  bool get isBuiltin => kind == AdKind.builtin;
  bool get isImage => kind == AdKind.image;
  bool get isVideo => kind == AdKind.video;

  /// One creative, or null when it could not be trusted — a bad entry is
  /// dropped, never rendered half-built.
  static AdItem? parse(Object? raw) {
    if (raw is! Map) return null;
    final kindRaw = _str(raw['kind']).toLowerCase();
    final kind = switch (kindRaw) {
      'image' => AdKind.image,
      'video' => AdKind.video,
      _ => AdKind.builtin,
    };
    final url = kind == AdKind.builtin ? '' : safeMediaLink(raw['url']);
    // An image or video with no usable URL has nothing to show.
    if (kind != AdKind.builtin && url.isEmpty) return null;
    final fallbackUrls = raw['fallbackUrls'] is List
        ? (raw['fallbackUrls'] as List)
            .map(safeMediaLink)
            .where((u) => u.isNotEmpty)
            .take(kMaxFallbackUrls)
            .toList()
        : const <String>[];
    return AdItem(
      kind: kind,
      url: url,
      fallbackUrls: fallbackUrls,
      title: _str(raw['title']),
      subtitle: _str(raw['subtitle']),
      cta: _str(raw['cta']),
      link: safeAdLink(raw['link']),
      noLink: raw['noLink'] == true,
      overlay: raw['overlay'] != false,
      active: raw['active'] != false,
      showCta: raw['showCta'] != false,
      clipUrl: safeMediaLink(raw['clipUrl']),
    );
  }

  /// [url], then each fallback, in the order to try them — the twin of the
  /// website's `mediaCandidates`. Empty entries never make it this far (parsed).
  List<String> get mediaCandidates =>
      [url, ...fallbackUrls].where((u) => u.isNotEmpty).toList();

  Map<String, Object?> toMap() => {
        'kind': kind.name,
        if (url.isNotEmpty) 'url': url,
        if (fallbackUrls.isNotEmpty) 'fallbackUrls': fallbackUrls,
        if (title.isNotEmpty) 'title': title,
        if (subtitle.isNotEmpty) 'subtitle': subtitle,
        if (cta.isNotEmpty) 'cta': cta,
        if (link.isNotEmpty) 'link': link,
        if (noLink) 'noLink': true,
        if (!overlay) 'overlay': false,
        if (!active) 'active': false,
        if (!showCta) 'showCta': false,
        if (clipUrl.isNotEmpty) 'clipUrl': clipUrl,
      };
}

/// The built-in house creatives — what "default" shows. Ported from the
/// ecommerce app's house ads so the two look like one product.
/// The built-in creatives, by id. An admin picks which of these to run from
/// the Ads screen — all of them to begin with — so "default" is itself a
/// choice rather than something baked in. Insertion order is display order.
const Map<String, AdItem> kHouseAdsById = {
  'own-app': AdItem(
    title: 'Want your own app?',
    subtitle: 'Build it in 10 minutes with Nirmaan AI',
    cta: 'Get started',
    link: kDefaultAdLink,
  ),
  'no-code': AdItem(
    title: 'No code. No agency.',
    subtitle: 'Launch your app with Nirmaan AI',
    cta: 'Get started',
    link: kDefaultAdLink,
  ),
  'coming-soon': AdItem(
    title: 'Coming soon',
    subtitle: 'Something new from Nirmaan AI',
    cta: 'Tell me more',
    link: kDefaultAdLink,
  ),
};

/// Every built-in id, in order — also the default selection.
const List<String> kHouseAdIds = ['own-app', 'no-code', 'coming-soon'];

/// All of them, used as the last-resort fallback when a creative is missing.
const List<AdItem> kHouseAds = [
  AdItem(
    title: 'Want your own app?',
    subtitle: 'Build it in 10 minutes with Nirmaan AI',
    cta: 'Get started',
    link: kDefaultAdLink,
  ),
  AdItem(
    title: 'No code. No agency.',
    subtitle: 'Launch your app with Nirmaan AI',
    cta: 'Get started',
    link: kDefaultAdLink,
  ),
  AdItem(
    title: 'Coming soon',
    subtitle: 'Something new from Nirmaan AI',
    cta: 'Tell me more',
    link: kDefaultAdLink,
  ),
];

class BannerConfig {
  const BannerConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.screens = const [],
    this.webPages = const [],
    this.position = 'bottom',
    this.rotateSeconds = 8,
    this.items = const [],
  });
  final bool enabled;

  /// Whether this format runs in the app / on the website. Both by default.
  final bool app;
  final bool web;

  /// Screen ids the admin ticked (home, search, library, playlist, account).
  final List<String> screens;

  /// Website paths the admin ticked. The app never reads this — it carries it
  /// so that saving from the phone cannot wipe the website's choice.
  final List<String> webPages;
  final String position; // top | bottom
  final int rotateSeconds;
  final List<AdItem> items;
}

class PopupConfig {
  const PopupConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.delaySeconds = 2,
    this.closeAfterSeconds = 1,
    this.frequency = 'session', // session | daily | hours
    this.everyHours = 6,
    this.items = const [],
  });
  final bool enabled;
  final bool app;
  final bool web;
  final int delaySeconds;
  final int closeAfterSeconds;
  final String frequency;
  final int everyHours;
  final List<AdItem> items;
}

class CornerConfig {
  const CornerConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.side = 'right',
    this.items = const [],
  });
  final bool enabled;
  final bool app;
  final bool web;
  final String side; // left | right
  final List<AdItem> items;
}

/// A sponsored row inside a list — Home shelves, search results, Library.
class ListCardConfig {
  const ListCardConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.screens = const [],
    this.webPages = const [],
    this.everyRows = 6,
    this.items = const [],
  });
  final bool enabled;
  final bool app;
  final bool web;
  final List<String> screens;

  /// Website paths, carried for round-tripping — see BannerConfig.webPages.
  final List<String> webPages;
  final int everyRows;
  final List<AdItem> items;
}

/// A one-slot format with no placement list of its own (the player strip, the
/// search empty state).
class SlotConfig {
  const SlotConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.items = const [],
  });
  final bool enabled;

  /// Whether this format runs in the app / on the website. Both by default;
  /// either can be turned off so a format runs on one platform only.
  final bool app;
  final bool web;
  final List<AdItem> items;
}

/// Audio ads between songs. Every number here is a guard rail: the clip only
/// ever starts at a track boundary, and these decide whether this boundary is
/// one of them.
class AudioAdConfig {
  const AudioAdConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.everySongs = 0,
    this.everyMinutes = 0,
    this.minGapMinutes = 15,
    this.maxPerHour = 2,
    this.maxPerDay = 8,
    this.notBeforeSongs = 2,
    this.skipAfterSeconds = 5,
    this.clipUrl = '',
    this.useBuiltin = true,
    this.maxSeconds = 30,
    this.item = const AdItem(),
    this.items = const [],
  });
  final bool enabled;
  final bool app;
  final bool web;

  /// Play after every N songs (0 = don't count songs).
  final int everySongs;

  /// …or after M minutes of listening (0 = don't count minutes). Whichever
  /// comes first when both are set.
  final int everyMinutes;
  final int minGapMinutes;
  final int maxPerHour;
  final int maxPerDay;

  /// Leave the first K songs of a session alone.
  final int notBeforeSongs;

  /// Skippable after this many seconds; 0 = not skippable (clip ≤ 15 s).
  final int skipAfterSeconds;
  /// A single clip — the ONLY way to set a sound before an admin could add
  /// more than one. Still read, so a document written by the old screen keeps
  /// playing; [AdsConfig.audioCreatives] folds it into the rotation.
  final String clipUrl;

  /// Keep the bundled NirmaanAI spot in the rotation. On by default, so there
  /// is always something to play, and it sits alongside the admin's own clips
  /// rather than instead of them.
  final bool useBuiltin;

  /// Longest a clip may run; the player stops it at this regardless.
  final int maxSeconds;

  /// The card shown while the single [clipUrl] plays. Superseded by [items].
  final AdItem item;

  /// The spots, rotated one per break the way a real ad server does: each one
  /// its own sound ([AdItem.clipUrl]) and its own card.
  final List<AdItem> items;
}

/// A FULL-SCREEN VERTICAL FEED — its own tab in the app, its own page on the
/// website. The format every other one here is not: the listener goes TO it
/// rather than meeting it between songs, so a creative can be a 30-second clip
/// with sound instead of a card squeezed under a shelf.
///
/// Each entry is an ordinary [AdItem]: `kind` picks video or image, `url` is
/// the file (Cloudinary, or anywhere https), `title`/`subtitle` are the words
/// over it, and `link`/`cta` make it tappable. Nothing new to learn, and the
/// admin screen's creative editor already writes all of it.
///
/// THE TAB ONLY EXISTS WHEN THIS IS ON AND HAS SOMETHING TO SHOW. A feed with
/// no reels is a tab that opens on an empty screen, which is worse than no tab
/// at all — so the app stays on three tabs until the document says otherwise.
class ReelsConfig {
  const ReelsConfig({
    this.enabled = false,
    this.app = true,
    this.web = true,
    this.label = kDefaultReelsLabel,
    this.startMuted = false,
    this.items = const [],
  });

  final bool enabled;
  final bool app;
  final bool web;

  /// What the tab is called. Settable because the feed is whatever the
  /// merchant fills it with, and "Reels" is not always the right word for it.
  final String label;

  /// Sound off until the listener asks for it — the same rule every feed uses,
  /// and here it also means a reel cannot talk over the song that is playing
  /// until somebody taps the speaker.
  final bool startMuted;

  final List<AdItem> items;

  /// Only the entries that can actually be rendered as a reel: a video or an
  /// image with a real URL. A built-in house card has no picture and would be
  /// a blank full-screen page.
  List<AdItem> get playable =>
      [for (final i in items) if (i.active && !i.isBuiltin && i.url.isNotEmpty) i];
}

/// A PHONE-SIZED COPY OF A CLOUDINARY REEL.
///
/// A reel uploaded as-is can be 20 MB+ of full-resolution video (the first one
/// was 23 MB). The video player holds what it is playing in the app's Java
/// heap — 256 MB on most phones — so a few of those, with swiping creating the
/// next before the last is gone, ran a Vivo out of memory ("OutOfMemoryError:
/// Failed to allocate", SIGABRT, v1.7.0). Cloudinary can serve the same file
/// at screen size, so ask it to.
///
/// Only a plain versioned URL (`/upload/v123/…`) is rewritten. One that already
/// carries a transformation was written by someone who chose it, and is left
/// exactly as given; so is anything not on Cloudinary.
///
/// [lite] is the slow-or-metered-connection version: smaller and lower quality,
/// so a reel starts quickly on a weak signal and a phone on mobile data spends
/// a fraction of the bytes (a 23 MB original comes down to roughly 1–2 MB).
String reelMediaUrl(String url, {required bool video, bool lite = false}) {
  final host = Uri.tryParse(url)?.host;
  if (host != 'res.cloudinary.com') return url;
  final marker = video ? '/video/upload/' : '/image/upload/';
  final at = url.indexOf(marker);
  if (at < 0) return url;
  final head = url.substring(0, at + marker.length);
  final rest = url.substring(at + marker.length);
  if (!RegExp(r'^v\d+/').hasMatch(rest)) return url;
  final t = video
      ? (lite ? 'q_auto:low,w_480,c_limit' : 'q_auto,w_720,c_limit')
      : (lite ? 'q_auto:low,w_720,c_limit' : 'q_auto,w_1080,c_limit');
  return '$head$t/$rest';
}

/// The tab's name when the document does not give one.
const String kDefaultReelsLabel = 'Spotlight';

class AdsConfig {
  const AdsConfig({
    this.enabled = false,
    this.defaultLink = kDefaultAdLink,
    this.utmCampaign = '',
    this.banner = const BannerConfig(),
    this.popup = const PopupConfig(),
    this.corner = const CornerConfig(),
    this.listCard = const ListCardConfig(),
    this.playerStrip = const SlotConfig(),
    this.searchEmpty = const SlotConfig(),
    this.audio = const AudioAdConfig(),
    this.reels = const ReelsConfig(),
    this.announce = const SlotConfig(),
    this.houseAds = kHouseAdIds,
  });

  /// The master switch. OFF means not one pixel changes anywhere.
  final bool enabled;
  final String defaultLink;
  final String utmCampaign;
  final BannerConfig banner;
  final PopupConfig popup;
  final CornerConfig corner;
  final ListCardConfig listCard;
  final SlotConfig playerStrip;
  final SlotConfig searchEmpty;
  final AudioAdConfig audio;

  /// The full-screen vertical feed — a tab of its own, see [ReelsConfig].
  final ReelsConfig reels;

  /// The website's announcement bar. Never rendered here — the app keeps it
  /// so that saving from the phone does not wipe it.
  final SlotConfig announce;

  /// Which built-in creatives an admin kept, in display order. Empty means
  /// "none of them": a format with no creatives of its own then shows
  /// nothing, which is a real choice and not a bug.
  final List<String> houseAds;

  /// The built-in creatives the admin kept, as creatives.
  List<AdItem> get houseCreatives =>
      [for (final id in houseAds) if (kHouseAdsById[id] != null) kHouseAdsById[id]!];

  /// THE SPOTS BETWEEN SONGS, in the order they rotate.
  ///
  /// The bundled NirmaanAI clip comes first whenever it is kept, so there is
  /// always something to play and an admin who has uploaded nothing still
  /// gets a working spot. Their own clips follow, and the player walks the
  /// list one per break — the way an ad server rotates creatives, rather than
  /// playing the same thirty seconds every time.
  ///
  /// A creative with no sound of its own plays the bundled clip, so a card
  /// without a file is still a usable spot rather than silence. The old
  /// single-clip document (`clipUrl` + `item`, written before an admin could
  /// add more than one) folds in here as one creative.
  List<AdItem> get audioCreatives {
    final out = <AdItem>[];
    if (audio.useBuiltin) {
      // The built-in spot wears whichever built-in card the admin kept, so
      // the words on screen are the ones they chose.
      final card = houseCreatives.isNotEmpty ? houseCreatives.first : kHouseAds.first;
      out.add(AdItem(
        title: card.title,
        subtitle: card.subtitle,
        cta: card.cta,
        link: card.link,
        showCta: card.showCta,
      ));
    }
    for (final i in audio.items) {
      if (i.active) out.add(i);
    }
    if (audio.items.isEmpty && audio.clipUrl.isNotEmpty) {
      final card = audio.item;
      out.add(AdItem(
        kind: card.kind,
        url: card.url,
        title: card.title,
        subtitle: card.subtitle,
        cta: card.cta,
        link: card.link,
        overlay: card.overlay,
        showCta: card.showCta,
        clipUrl: audio.clipUrl,
      ));
    }
    return out;
  }

  /// Everything off — what the app renders with no document, a broken
  /// document, or no network and nothing cached.
  static const AdsConfig off = AdsConfig();

  /// The stored document → a config this code can render, with every field
  /// clamped. Anything unrecognised falls back to the "off" value, so a
  /// document written by a newer admin screen can never turn something on here
  /// by accident.
  static AdsConfig parse(Object? raw) {
    if (raw is! Map) return off;
    final banner = _map(raw['banner']);
    final popup = _map(raw['popup']);
    final corner = _map(raw['corner']);
    final listCard = _map(raw['listCard']);
    final playerStrip = _map(raw['playerStrip']);
    final searchEmpty = _map(raw['searchEmpty']);
    final audio = _map(raw['audio']);
    final freq = _str(popup['frequency']).toLowerCase();
    return AdsConfig(
      enabled: raw['enabled'] == true,
      // A document that CARRIES the key is obeyed, including when it is
      // empty: that is the merchant saying "these ads go nowhere" — a poster,
      // not a button. Only a document that never mentions a default (an old
      // one, or none at all) falls back to the built-in link, so the house
      // cards keep working exactly as before.
      defaultLink: raw.containsKey('defaultLink')
          ? safeAdLink(raw['defaultLink'])
          : kDefaultAdLink,
      utmCampaign: _str(raw['utmCampaign']),
      banner: BannerConfig(
        enabled: banner['enabled'] == true,
        app: banner['app'] != false,
        web: banner['web'] != false,
        screens: _list(banner['appScreens']),
        webPages: _list(banner['webPages']),
        position: _str(banner['position']) == 'top' ? 'top' : 'bottom',
        rotateSeconds: _num(banner['rotateSeconds'], 8, 3, 60),
        items: _items(banner['items']),
      ),
      popup: PopupConfig(
        enabled: popup['enabled'] == true,
        app: popup['app'] != false,
        web: popup['web'] != false,
        delaySeconds: _num(popup['delaySeconds'], 2, 0, 30),
        closeAfterSeconds: _num(popup['closeAfterSeconds'], 1, 0, 5),
        frequency: (freq == 'daily' || freq == 'hours') ? freq : 'session',
        everyHours: _num(popup['everyHours'], 6, 1, 168),
        items: _items(popup['items']),
      ),
      corner: CornerConfig(
        enabled: corner['enabled'] == true,
        app: corner['app'] != false,
        web: corner['web'] != false,
        side: _str(corner['side']) == 'left' ? 'left' : 'right',
        items: _items(corner['items']),
      ),
      listCard: ListCardConfig(
        enabled: listCard['enabled'] == true,
        app: listCard['app'] != false,
        web: listCard['web'] != false,
        screens: _list(listCard['appScreens']),
        webPages: _list(listCard['webPages']),
        everyRows: _num(listCard['everyRows'], 6, 2, 50),
        items: _items(listCard['items']),
      ),
      playerStrip: SlotConfig(
        enabled: playerStrip['enabled'] == true,
        app: playerStrip['app'] != false,
        web: playerStrip['web'] != false,
        items: _items(playerStrip['items']),
      ),
      searchEmpty: SlotConfig(
        enabled: searchEmpty['enabled'] == true,
        app: searchEmpty['app'] != false,
        web: searchEmpty['web'] != false,
        items: _items(searchEmpty['items']),
      ),
      reels: ReelsConfig(
        enabled: _map(raw['reels'])['enabled'] == true,
        app: _map(raw['reels'])['app'] != false,
        web: _map(raw['reels'])['web'] != false,
        // Clamped like every other string: a label is a tab, not an essay,
        // and an over-long one would push the other three off the bar.
        label: _str(_map(raw['reels'])['label']).trim().isEmpty
            ? kDefaultReelsLabel
            : _str(_map(raw['reels'])['label']).trim(),
        startMuted: _map(raw['reels'])['startMuted'] == true,
        items: _items(_map(raw['reels'])['items']),
      ),
      announce: SlotConfig(
        enabled: _map(raw['announce'])['enabled'] == true,
        app: false, // website only, by nature
        web: _map(raw['announce'])['web'] != false,
        items: _items(_map(raw['announce'])['items']),
      ),
      houseAds: raw['house'] is List
          // Only ids we know, always in the canonical order, so a stored list
          // from an older or newer build cannot reorder or inject anything.
          ? [for (final id in kHouseAdIds) if ((raw['house']! as List).contains(id)) id]
          : kHouseAdIds,
      audio: AudioAdConfig(
        enabled: audio['enabled'] == true,
        app: audio['app'] != false,
        web: audio['web'] != false,
        everySongs: _num(audio['everySongs'], 0, 0, 50),
        everyMinutes: _num(audio['everyMinutes'], 0, 0, 240),
        minGapMinutes: _num(audio['minGapMinutes'], 15, 0, 240),
        maxPerHour: _num(audio['maxPerHour'], 2, 0, 20),
        maxPerDay: _num(audio['maxPerDay'], 8, 0, 100),
        notBeforeSongs: _num(audio['notBeforeSongs'], 2, 0, 20),
        skipAfterSeconds: _num(audio['skipAfterSeconds'], 5, 0, 30),
        clipUrl: safeMediaLink(audio['clipUrl']),
        useBuiltin: audio['useBuiltin'] != false,
        maxSeconds: _num(audio['maxSeconds'], 30, 5, 30),
        item: AdItem.parse(audio['item']) ?? const AdItem(),
        items: _items(audio['items']),
      ),
    );
  }

  /// The creatives a format should rotate: what the admin configured, else the
  /// house cards (that is what "default" means). Empty when the format is off.
  List<AdItem> creativesFor(String format) {
    if (!enabled) return const [];
    // `app` is the platform switch: this is the app, so a format an admin
    // turned on for the website only renders nothing here.
    final (on, items) = switch (format) {
      'banner' => (banner.enabled && banner.app, banner.items),
      'popup' => (popup.enabled && popup.app, popup.items),
      'corner' => (corner.enabled && corner.app, corner.items),
      'listCard' => (listCard.enabled && listCard.app, listCard.items),
      'playerStrip' => (playerStrip.enabled && playerStrip.app, playerStrip.items),
      'searchEmpty' => (searchEmpty.enabled && searchEmpty.app, searchEmpty.items),
      // The feed never falls back to the house cards: they have no picture,
      // and a full screen of a text card is not a reel.
      'reels' => (reels.enabled && reels.app, reels.playable),
      _ => (false, const <AdItem>[]),
    };
    if (!on) return const [];
    if (items.isEmpty) return houseCreatives;
    // All switched off by hand means off, not "fall back to the house card".
    return [for (final i in items) if (i.active) i];
  }

  /// Where a tap goes: the item's own link, else the global default, with the
  /// UTM fields appended when a campaign is set. Empty when nothing is
  /// tappable, and the caller then renders the ad without a tap target.
  String linkFor(AdItem item, String medium) {
    if (item.noLink) return ''; // a card that is only a message
    final base = item.link.isNotEmpty ? item.link : defaultLink;
    final safe = safeAdLink(base);
    if (safe.isEmpty) return '';
    final uri = Uri.tryParse(safe);
    if (uri == null) return '';
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'utm_source': 'mehfil',
      'utm_medium': medium,
      if (utmCampaign.isNotEmpty) 'utm_campaign': utmCampaign,
    }).toString();
  }
}

/// An https link, or '' — the only two things that ever reach a tap handler.
///
/// `javascript:`, `data:`, `intent:` and friends are refused outright rather
/// than escaped: an ad link is always an ordinary web page, so anything else
/// is either a mistake or an attack, and both deserve the same answer.
String safeAdLink(Object? raw) {
  final s = _str(raw);
  if (s.isEmpty) return '';
  final uri = Uri.tryParse(s);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    return '';
  }
  return uri.toString();
}

/// A media field ([AdItem.url], clipUrl): [safeAdLink], plus the share link of
/// a public cloud file turned into the address of the file itself. Twin of the
/// web's `safeMediaLink` (same cases, same tests): Google Drive, Dropbox,
/// OneDrive (1drv.ms / onedrive.live.com) and GitHub blob links; anything else
/// passes through. Public files only; big videos from a consumer drive can hit
/// the host's bandwidth quota, so Cloudinary stays the better home.
String safeMediaLink(Object? raw) {
  final s = safeAdLink(raw);
  final uri = Uri.tryParse(s);
  if (uri == null) return s;
  final host = uri.host.toLowerCase();

  if (host == 'drive.google.com' || host == 'docs.google.com') {
    final id = RegExp(r'^/file/d/([\w-]+)').firstMatch(uri.path)?.group(1) ??
        uri.queryParameters['id'];
    return id != null && RegExp(r'^[\w-]+$').hasMatch(id)
        ? 'https://drive.usercontent.google.com/download?id=$id&export=download&confirm=t'
        : s;
  }
  if (host == 'dropbox.com' || host == 'www.dropbox.com') {
    final q = Map<String, String>.of(uri.queryParameters)
      ..remove('dl')
      ..['raw'] = '1';
    return uri.replace(queryParameters: q).toString();
  }
  if (host == '1drv.ms' || host == 'onedrive.live.com') {
    final token =
        base64Url.encode(utf8.encode(s)).replaceAll('=', '');
    return 'https://api.onedrive.com/v1.0/shares/u!$token/root/content';
  }
  if (host == 'github.com') {
    final m = RegExp(r'^/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$').firstMatch(uri.path);
    return m == null
        ? s
        : 'https://raw.githubusercontent.com/${m[1]}/${m[2]}/${m[3]}/${m[4]}';
  }
  return s;
}

/// Does this screen carry the format? An empty tick list means NOWHERE — the
/// admin has to choose, because a banner that appears by default is exactly
/// the surprise this whole feature is built to avoid.
bool screenTicked(List<String> ticked, String screen) =>
    screen.isNotEmpty && ticked.contains(screen);

/// Is the popup allowed to show now?
///
/// [shownThisSession] is held in memory, [lastShownAt] on the device — so a
/// daily cap survives a restart and a session cap does not, which is what
/// those two words mean to the admin ticking them.
bool popupAllowed({
  required String frequency,
  required int everyHours,
  required bool shownThisSession,
  required int? lastShownAt,
  required int now,
}) {
  if (shownThisSession) return false;
  final last = lastShownAt ?? 0;
  if (last == 0) return true;
  if (frequency == 'session') return true;
  final gapMs = frequency == 'daily'
      ? 24 * 60 * 60 * 1000
      : (everyHours < 1 ? 1 : everyHours) * 60 * 60 * 1000;
  return now - last >= gapMs;
}

/// Is this track boundary one where an audio ad may play?
///
/// Pure on purpose: every rule the admin can set is a number, and the whole
/// point of the format is that it is predictable. The caller supplies what it
/// knows — songs played this session, minutes listened, when the last ad ran,
/// how many ran this hour and today — and gets one yes or no.
///
/// A "no" for any reason means the song after the boundary starts normally, so
/// the worst failure mode of this function is silence, never a cut-off song.
bool audioAdDue({
  required AudioAdConfig cfg,
  required int songsThisSession,
  required int songsSinceAd,
  required int minutesSinceAd,
  required int minutesSinceStart,
  required int adsThisHour,
  required int adsToday,
  bool blocked = false,
}) {
  if (!cfg.enabled || blocked) return false;
  if (songsThisSession < cfg.notBeforeSongs) return false;
  if (cfg.maxPerHour > 0 && adsThisHour >= cfg.maxPerHour) return false;
  if (cfg.maxPerDay > 0 && adsToday >= cfg.maxPerDay) return false;
  if (minutesSinceAd < cfg.minGapMinutes) return false;
  // Neither counter set means the admin turned the format on without saying
  // when — treat that as "not yet", never as "every single boundary".
  if (cfg.everySongs <= 0 && cfg.everyMinutes <= 0) return false;
  final bySongs = cfg.everySongs > 0 && songsSinceAd >= cfg.everySongs;
  final byMinutes = cfg.everyMinutes > 0 && minutesSinceStart >= cfg.everyMinutes;
  return bySongs || byMinutes;
}

String _str(Object? v) {
  if (v is! String) return '';
  final t = v.trim();
  return t.length <= kMaxAdString ? t : t.substring(0, kMaxAdString);
}

Map<Object?, Object?> _map(Object? v) => v is Map ? v : const {};

int _num(Object? v, int fallback, int lo, int hi) {
  final n = v is num ? v.round() : int.tryParse('$v');
  if (n == null) return fallback;
  return n < lo ? lo : (n > hi ? hi : n);
}

List<String> _list(Object? v) {
  if (v is! List) return const [];
  final out = <String>[];
  for (final e in v.take(kMaxAdItems)) {
    final s = _str(e);
    if (s.isNotEmpty) out.add(s);
  }
  return out;
}

List<AdItem> _items(Object? v) {
  if (v is! List) return const [];
  final out = <AdItem>[];
  // No count limit: as many creatives and reels as the admin adds.
  for (final e in v) {
    final item = AdItem.parse(e);
    if (item != null) out.add(item);
  }
  return out;
}

/// One audio spot, resolved: where the sound comes from, what card goes with
/// it, and the two numbers the player enforces while it runs.
///
/// Built here (not in the handler) so the decision "what would play" stays
/// testable and the handler only has to play it.
class AudioAdSpec {
  const AudioAdSpec({
    this.assetPath,
    this.url,
    required this.item,
    required this.skipAfterSeconds,
    required this.maxSeconds,
  });

  /// A bundled clip (the built-in NirmaanAI spot), or…
  final String? assetPath;

  /// …an https clip the admin supplied. Exactly one of the two is set.
  final String? url;

  /// The card shown while it plays — title, subtitle, CTA and link.
  final AdItem item;
  final int skipAfterSeconds;
  final int maxSeconds;
}
