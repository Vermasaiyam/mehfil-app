/// Turning a spoken phrase into something the player can act on.
///
/// Kept pure and import-free so it can be unit-tested without a Flutter engine
/// (same shape as `jam.dart`). The wiring that uses it lives in
/// `PlayerController.connectVoice`.
library;

/// Media-id prefixes handed to assistants and Android Auto through the browse
/// tree, and handed back to us on `playFromMediaId`.
const String voiceListPrefix = 'mehfil:list:';
const String voiceSongPrefix = 'mehfil:song:';
const String voiceItemPrefix = 'mehfil:item:';
const String voiceRoot = 'root';

/// `mehfil:item:<index>|<listId>` — one song inside a saved list, so tapping it
/// in a car head unit plays that song AND keeps the rest of the list queued.
String voiceItemId(String listId, int index) => '$voiceItemPrefix$index|$listId';

/// The inverse of [voiceItemId]. Null if [id] isn't one of ours.
({String listId, int index})? readVoiceItemId(String id) {
  if (!id.startsWith(voiceItemPrefix)) return null;
  final rest = id.substring(voiceItemPrefix.length);
  final bar = rest.indexOf('|');
  if (bar <= 0) return null;
  final index = int.tryParse(rest.substring(0, bar));
  if (index == null || index < 0) return null;
  return (listId: rest.substring(bar + 1), index: index);
}

/// Strip the words an assistant wraps around a name. "play my road trip
/// playlist" is spoken by a person; "road trip" is what the library calls it.
String voiceClean(String phrase) {
  var s = phrase.toLowerCase();
  s = s.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final lead in const ['play ', 'start ', 'put on ', 'shuffle ']) {
    if (s.startsWith(lead)) s = s.substring(lead.length);
  }
  if (s.startsWith('my ')) s = s.substring(3);
  if (s.startsWith('the ')) s = s.substring(4);
  for (final tail in const [' playlist', ' list', ' album', ' mix', ' on mehfil']) {
    if (s.endsWith(tail)) s = s.substring(0, s.length - tail.length);
  }
  return s.trim();
}

/// Index of the saved list [names] that [phrase] is asking for, or null when
/// the phrase is about a song instead.
///
/// Exact name wins; otherwise the longest name that is contained in the phrase
/// (or contains it) — longest so "road trip 2" beats "road trip" when both fit.
/// Two characters is too little to be sure someone meant a playlist, so a short
/// phrase is always treated as a song.
int? matchListName(String phrase, List<String> names) {
  final want = voiceClean(phrase);
  if (want.length < 3) return null;
  int? best;
  var bestLen = 0;
  for (var i = 0; i < names.length; i++) {
    final have = voiceClean(names[i]);
    if (have.length < 3) continue;
    if (have == want) return i;
    if (!(want.contains(have) || have.contains(want))) continue;
    if (have.length > bestLen) {
      bestLen = have.length;
      best = i;
    }
  }
  return best;
}
