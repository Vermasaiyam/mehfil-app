/// Playlists the listener builds themselves, out of songs they meet anywhere —
/// a track in a queue, something in their history, a liked song.
///
/// The same shape as any other saved list (`source: 'own'`), which is what
/// gives these the library, the ordering, pinning, renaming, deleting and the
/// account sync already written. What is new is only that the songs live ON the
/// list rather than being fetched from a source when it opens — because there
/// is no source. Mirrors the website's lib/ownLists.ts, rule for rule.
library;

import '../models/track.dart';
/// Beyond this a list stops accepting songs. Firestore documents cap at 1MB.
const int ownTrackMax = 500;

/// Bare words, for comparing two songs the listener already has in hand.
///
/// Deliberately not the JioSaavn matcher's normaliser: that one answers a
/// different question — which of a search's hits is this song — and is tuned
/// for it. Here both sides came out of the listener's own library.
String _bare(String? s) =>
    (s ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// Where a song's history/like entry lives.
///
/// A YouTube video id when one is known — but a like and a play are the
/// LISTENER'S, not YouTube's. Most songs now play from the catalogue and only
/// ever get a video id from a separate on-device YouTube search, which is
/// routinely refused (PO-token / IP limits) or declines to name a match. Those
/// songs used to have no key at all, so the play was never written to history
/// and the heart did nothing — the intermittent "like doesn't work / the song
/// isn't in history" report. They file under their NAME instead, which needs no
/// network and works offline.
///
/// The `q:` prefix keeps a name key apart from a video id (11 characters, never
/// a colon) so a name key is never handed to a player or a thumbnail URL — see
/// [isNameKey]. Null only when there is no title either, which is nothing.
String? songKey(Track t) {
  final id = t.videoId;
  if (id != null && id.isNotEmpty) return id;
  return nameKey(t.title, t.artist);
}

/// [songKey]'s name half, for a stored entry that has no Track around it.
String? nameKey(String title, String? artist) {
  final t = _bare(title);
  if (t.isEmpty) return null;
  final a = _bare(artist);
  return a.isEmpty ? 'q:$t' : 'q:$t|$a';
}

/// True for a [songKey] that is a name, not a YouTube video id — so callers
/// know not to play it, fetch a thumbnail for it, or send it to YouTube.
bool isNameKey(String? key) => key != null && key.startsWith('q:');

/// THE SAME SONG, TWICE, IS THE WHOLE PROBLEM HERE.
///
/// A song arrives from several places and does not look the same in each. From
/// a YouTube queue it has a video id; from an import it has none until the
/// queue reaches it, only a title and an artist. So an id alone cannot decide,
/// and neither can a title: two different songs share a title all the time,
/// which is what a cover IS.
///
/// Both, then — the same video id, or failing that the same title AND artist
/// with the punctuation and capitals taken out. Never the title alone.
bool sameSong(Track a, Track b) {
  if (a.videoId != null && b.videoId != null) return a.videoId == b.videoId;
  final title = _bare(a.title);
  if (title.isEmpty || title != _bare(b.title)) return false;
  final aa = _bare(a.artist);
  final ba = _bare(b.artist);
  // Both artists known → they must AGREE. If ONE side knows the artist and the
  // other doesn't, they are NOT the same song — otherwise "Long Time No See" by
  // a new artist merges with a same-titled song by another artist already saved
  // (adding one is refused as a duplicate, removing one removes the wrong one).
  // Only when NEITHER side knows the artist does a shared title stand in.
  if (aa.isEmpty && ba.isEmpty) return true;
  return aa.isNotEmpty && ba.isNotEmpty && aa == ba;
}

/// What happened when a song was offered to a list.
enum AddOutcome { added, duplicate, full }

bool ownHas(List<Track> tracks, Track track) => tracks.any((t) => sameSong(t, track));

/// A key stable enough for a Firestore document id and unique per list.
String newOwnId(int now, double rand) =>
    'own:${now.toRadixString(36)}${(rand * 1679616).round().toRadixString(36)}';

/// Both sides' songs, in [newer]'s order, with anything only [older] has
/// appended.
///
/// Used when the phone and the account disagree. Everything else about a list
/// is decided by which copy was played most recently, and for a playlist the
/// listener BUILDS that rule loses their work: adding a song does not touch
/// `playedAt`, so a device that merely played the list counts as newer than one
/// that added to it, and the addition disappears with nothing to show it ever
/// existed. The honest cost is that a removal comes back until the other device
/// syncs — visible, and undone with one tap, where a lost addition is neither.
List<Track> unionTracks(List<Track> newer, List<Track> older) {
  final out = [...newer];
  for (final t in older) {
    if (!out.any((x) => sameSong(x, t))) out.add(t);
  }
  return out;
}

/// A short hash of a list's songs, for deciding whether to upload it.
///
/// Their contents have to count or an added song would never reach the account:
/// the length alone misses a swap, a reorder, and a remove-then-add. But a
/// fingerprint is kept on the device for every list, so it cannot BE the songs.
String hashTracks(List<Track> tracks) {
  if (tracks.isEmpty) return '';
  var h = 0;
  for (final t in tracks) {
    for (final code in '${t.videoId ?? ''}${t.title}|'.codeUnits) {
      h = (h * 31 + code) & 0x7fffffff;
    }
  }
  return '${tracks.length}.${h.toRadixString(36)}';
}
