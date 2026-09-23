import 'dart:ui' show PlatformDispatcher;

/// WHERE THE LISTENER IS, WITHOUT ASKING THEM ANYTHING.
///
/// Mehfil's seed lists are India-first, because that is where it was written
/// and where most of its listeners are. Opened in Ohio that is simply wrong:
/// the first thing a new listener saw was a Bollywood picker, and "Popular
/// right now" was Arijit Singh. This decides, from what the phone already
/// knows, which of two shelves to lead with.
///
/// NO LOCATION PERMISSION, and nothing sent anywhere. The signals are the clock
/// and the language the phone is set to — both already in memory, both free,
/// both available before the first frame. (Firebase Analytics does work out a
/// country from the IP, but it keeps that on the server for its own reports and
/// never hands it to the app, so it is no use here.)
///
/// TWO MARKETS ONLY, on purpose. The question this answers is "lead with Indian
/// music or with global?" — not "which of 190 countries is this". A third would
/// need its own curated seed lists to mean anything.
///
/// Mirrors the website's lib/market.ts — keep the two rules identical, or the
/// same person gets a different home on their phone and their laptop.
enum Market {
  /// Indian music leads. The website calls this `'in'`.
  india,

  /// Global music leads; the Indian genres are still all there, further down.
  global,
}

/// UTC offsets, in minutes, of the places where Indian music is the local
/// music: the Gulf (+4), Pakistan (+5), India and Sri Lanka (+5:30), Nepal
/// (+5:45), Bangladesh (+6). A range rather than a list of countries, because
/// the clock is all we have and it is enough to separate this band from the
/// Americas, Europe, Africa and East Asia.
const int _southAsiaMin = 240;
const int _southAsiaMax = 360;

/// THE CATALOGUE'S OWN LANGUAGES, by the language code a phone asks in.
///
/// Sixteen Indian languages, and that is the whole of it — checked one by one
/// against the live chart endpoint. There is no Spanish chart, no Korean, no
/// Japanese, French, Arabic or Portuguese: the source carries English and
/// India, so everywhere else gets English rather than an empty shelf or a
/// pretence.
///
/// `en` is deliberately absent. An English phone in Chennai is still in India —
/// most phones there are set to en-US or en-GB — so English is only ever the
/// market default, never something a language code can ask for.
///
/// The NAMES are fixed because they are the catalogue's own spelling; nothing
/// about what plays is. Every chart is fetched live, and a language that stops
/// answering simply falls back to the market default.
const Map<String, String> _chartLanguage = {
  'hi': 'hindi',
  'pa': 'punjabi',
  'ta': 'tamil',
  'te': 'telugu',
  'mr': 'marathi',
  'gu': 'gujarati',
  'bn': 'bengali',
  'kn': 'kannada',
  'ml': 'malayalam',
  'ur': 'urdu',
  'or': 'odia',
  'ory': 'odia',
  'as': 'assamese',
  'bho': 'bhojpuri',
  'raj': 'rajasthani',
  'bgc': 'haryanvi',
};

/// Languages that settle the MARKET whatever the clock says — see [marketFor].
/// Every language with a chart, plus the South Asian ones the catalogue does
/// not carry (Nepali, Sinhala, Sindhi, Konkani, Maithili): somebody reading
/// those still belongs on the Indian shelves, they just get the Hindi chart.
final Set<String> _southAsianLanguages = {
  ..._chartLanguage.keys,
  'ne', 'si', 'sd', 'kok', 'mai',
};

/// Regions, for the tie-break when there is no clock to read.
const Set<String> _southAsianRegions = {
  'IN', 'PK', 'BD', 'LK', 'NP', 'BT', 'MV', 'AE', 'SA', 'QA', 'KW', 'OM', 'BH', 'MU', 'FJ',
};

/// The market for a listener whose phone is set to [locale] and whose clock is
/// [offsetMinutes] ahead of UTC (either may be unknown).
///
/// THE ORDER OF THE THREE TESTS IS THE WHOLE DESIGN:
///
/// 1. An Indian LANGUAGE settles it anywhere on earth. Somebody whose phone is
///    in Hindi wants Hindi music in Ohio too.
/// 2. Otherwise the CLOCK, because it is the only signal that says where the
///    person actually is. The locale's region cannot be trusted for this:
///    plenty of phones in India are set to en-US or en-GB, and taking that
///    literally would have moved the entire home audience off Bollywood.
/// 3. Only with no clock at all does the locale's region get a say.
///
/// Unknown everything → [Market.india], which is what Mehfil has always done.
Market marketFor(int? offsetMinutes, String? locale) {
  final tag = (locale ?? '').replaceAll('_', '-');
  final parts = tag.split('-');
  final language = parts.isEmpty ? '' : parts.first.toLowerCase();
  if (_southAsianLanguages.contains(language)) return Market.india;

  if (offsetMinutes != null) {
    return offsetMinutes >= _southAsiaMin && offsetMinutes <= _southAsiaMax
        ? Market.india
        : Market.global;
  }

  // A region subtag is two letters ('en-US'); a four-letter one is a script
  // ('sr-Latn'), which says nothing about where anybody is.
  for (final part in parts) {
    if (part.length == 2 && part == part.toUpperCase() && RegExp(r'^[A-Za-z]{2}$').hasMatch(part)) {
      return _southAsianRegions.contains(part) ? Market.india : Market.global;
    }
  }

  return Market.india;
}

Market? _cached;

/// This phone's market, worked out once. Called during build, so it must never
/// throw: a platform that refuses either reading lands on [Market.india].
Market market() {
  final known = _cached;
  if (known != null) return known;
  try {
    return _cached = marketFor(
      DateTime.now().timeZoneOffset.inMinutes,
      PlatformDispatcher.instance.locale.toLanguageTag(),
    );
  } catch (_) {
    return _cached = Market.india;
  }
}

/// WHICH CHART TO SHOW SOMEBODY WHO HAS TOLD US NOTHING YET.
///
/// The phone's own language first: set to Tamil, it gets the Tamil chart, in
/// Chennai or in Toronto, because that is a person telling us what they listen
/// to in the only way they have. Otherwise the market decides — Hindi across
/// South Asia, English everywhere else.
///
/// ONE language, not a blend: a chart mixed out of five languages is nobody's
/// chart. And only until they have listened to something — after that the rows
/// are built from what they actually played. Mirrors the website's
/// chartLanguageFor.
String chartLanguageFor(String? locale, Market m) {
  final tag = (locale ?? '').replaceAll('_', '-');
  final parts = tag.split('-');
  final own = _chartLanguage[parts.isEmpty ? '' : parts.first.toLowerCase()];
  if (own != null) return own;
  return m == Market.global ? 'english' : 'hindi';
}

/// This phone's chart language. Never throws; falls back to the market's.
String chartLanguage() {
  try {
    return chartLanguageFor(PlatformDispatcher.instance.locale.toLanguageTag(), market());
  } catch (_) {
    return market() == Market.global ? 'english' : 'hindi';
  }
}
