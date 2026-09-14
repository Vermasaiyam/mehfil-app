/// Daily Mixes — the auto-made playlists on the home screen, one per artist,
/// for EVERY listener (see PlayerController.dailyMixes / artistCircles for who
/// gets which artists). Playing one SAVES it as an own playlist under a stable
/// id, so it sits in "Your playlists", syncs to the account, and can be
/// renamed, pinned, edited or removed like any other.
///
/// Mirrors the website's lib/dailyMix.ts: the id rule is IDENTICAL on both
/// platforms, so the phone and the site share one saved copy through sync.
library;

import 'dart:math';

const String dailyMixPrefix = 'mehfil:mix:';

/// FNV-1a over UTF-16 code units — the same on both platforms.
int fnv1a(String s) {
  var h = 2166136261;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 16777619) & 0xffffffff;
  }
  return h;
}

/// The saved playlist's id for an artist's mix. ASCII names slug ("Arijit
/// Singh" → arijit-singh); a name with no ASCII letters (Devanagari, say)
/// hashes instead, so two such artists never collide on an empty slug.
String dailyMixId(String artist) {
  final lower = artist.trim().toLowerCase();
  final slug = lower
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return dailyMixPrefix + (slug.isNotEmpty ? slug : fnv1a(lower).toRadixString(36));
}

bool isDailyMix(String id) => id.startsWith(dailyMixPrefix);

String dailyMixTitle(String artist) => 'Daily Mix · ${artist.trim()}';

/// Whole days since the epoch — the seed that keeps a mix's order for a day.
int dayStamp([DateTime? now]) =>
    (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 86400000;

/// The artist's songs in today's order for this artist: the same all day,
/// different tomorrow, and different from another artist's mix.
List<T> dailyMixOrder<T>(List<T> tracks, String artist, int day) =>
    List.of(tracks)..shuffle(Random(day ^ fnv1a(artist)));

/// Recommended playlists — the OTHER auto-made kind, one per genre ("Best of
/// Punjabi"), built from that genre's artists. A different section from the
/// per-artist Daily Mixes; same open / save / sync rules, own id prefix.
/// Mirrors the website's REC_PREFIX / recPlaylistId / recPlaylistTitle.
const String recPlaylistPrefix = 'mehfil:rec:';

String recPlaylistId(String genreId) => recPlaylistPrefix + genreId;

bool isRecPlaylist(String id) => id.startsWith(recPlaylistPrefix);

String recPlaylistTitle(String genreLabel) => 'Best of ${genreLabel.trim()}';

/// Whether a saved list is one of the auto-made kinds (a mix or a genre list).
bool isAutoList(String id) => isDailyMix(id) || isRecPlaylist(id);

/// One cover artist per genre, no two the same: the first of a genre's artists
/// not already fronting an earlier genre — Bollywood and Romance both lead with
/// Arijit Singh, and two tiles wearing one face read as a duplicate. Mirrors
/// the website's coverArtists. Takes the artist lists, one per genre.
List<String> coverArtists(List<List<String>> genreArtists) {
  final used = <String>{};
  return [
    for (final artists in genreArtists)
      () {
        final pick = artists.firstWhere((a) => !used.contains(a.toLowerCase()),
            orElse: () => artists.isEmpty ? '' : artists.first);
        used.add(pick.toLowerCase());
        return pick;
      }(),
  ];
}

/// The hits actually CREDITED to [seed], when the seed names an artist and at
/// least one hit is theirs; otherwise the hits unchanged, because the seed was
/// a phrase ("bhajan", "90s hindi hits") that no artist field will match.
///
/// A catalogue search matches titles as well as credits, so asking for "BTS"
/// returns a song merely called "BTS" by somebody else, and "Twice" returns
/// Christina Aguilera. Fine for a song search; wrong for "Best of K-Pop".
/// Mirrors the website's creditedTo.
List<T> creditedTo<T>(List<T> hits, String seed, String? Function(T) artistOf) {
  final want = seed.trim().toLowerCase();
  if (want.isEmpty) return hits;
  final mine = hits
      .where((h) => (artistOf(h) ?? '').toLowerCase().contains(want))
      .toList();
  return mine.isNotEmpty ? mine : hits;
}
