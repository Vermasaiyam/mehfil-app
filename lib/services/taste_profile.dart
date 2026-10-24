import 'dart:math';

import '../models/track.dart';
import 'play_log.dart';

/// WHAT THIS LISTENER ACTUALLY LIKES, worked out from what they do rather than
/// from what they once ticked in the onboarding wizard.
///
/// Everything that recommends music used to count plays: a song became the
/// current one, so its artist gained weight. A song skipped after three
/// seconds counted exactly as much as one played to the end, and a twenty-song
/// radio left running in an empty room counted twenty times. One stray tap on
/// a genre you don't like could steer Daily Mixes, "Because you listened to…"
/// and the radio for weeks, with no way back.
///
/// This turns the play log into a signed score per artist:
///
///  * a real listen (half a minute, or half the song) is positive,
///  * a song left at once is NEGATIVE, not neutral,
///  * a like is worth more than a listen and never fades,
///  * everything else decays with a three-week half-life, so this month's
///    taste outweighs last year's.
///
/// Pure and injected with [nowMs], so every rule here is testable without a
/// clock, a device or a network. The twin on the website is lib/tasteProfile.ts
/// — change one, change the other.
class TasteProfile {
  const TasteProfile({
    required this.artists,
    required this.skippedSongs,
    required this.cooledArtists,
  });

  /// Nothing listened to yet: every score is zero and nothing is held back.
  static const TasteProfile empty =
      TasteProfile(artists: {}, skippedSongs: {}, cooledArtists: {});

  /// Artist name → affinity. Positive is "more of this", negative is "they
  /// keep skipping this".
  final Map<String, double> artists;

  /// `songTitleKey`s of songs the listener walked out of and never sat
  /// through. Kept out of the radio for good — a song you skipped should not
  /// come back round.
  final Set<String> skippedSongs;

  /// Artists skipped so often that seeding anything from them is wrong, even
  /// though they are in the history.
  final Set<String> cooledArtists;

  bool get isEmpty => artists.isEmpty;

  double scoreFor(String artist) => artists[artist.trim()] ?? 0;

  /// The artists worth building a shelf or a radio out of, best first.
  /// Negative and cooled artists are never in here.
  List<String> topArtists({int limit = 5}) {
    final ranked = artists.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in ranked.take(limit)) e.key];
  }

  /// True when this artist is someone the listener keeps skipping.
  bool isCooled(String artist) => cooledArtists.contains(artist.trim());
}

/// How much one play says about taste. A known listen counts fully, a known
/// skip counts against, and an UNKNOWN play — logged before this existed, or
/// by a copy of the app that was killed mid-song — counts a little. Unknown is
/// not the same as bad; refusing to score it at all would throw away every
/// listen recorded before this release.
double playWeight(PlayEvent e) {
  if (e.heardMs == null) return 0.5;
  if (e.listened == true) return 1;
  if (e.skipped) return -0.8;
  return 0.2;
}

/// Older listening counts for less: a three-week half-life, so a taste that
/// changed two months ago is not still steering today's radio.
const double _halfLifeDays = 21;

/// A like is worth more than a listen, and does not fade: it was said on
/// purpose.
const double _likeWeight = 1.5;

/// An artist has to be skipped this many times before being held back — one
/// bad mood is not a verdict.
const int _cooledAfterSkips = 3;

/// Build the profile. [events] is the play log (this device's and, when the
/// account has one, the combined cross-device log); [likedArtists] and
/// [likedSongKeys] come from the liked songs.
TasteProfile buildTasteProfile(
  List<PlayEvent> events, {
  Iterable<String> likedArtists = const [],
  Set<String> likedSongKeys = const {},
  required int nowMs,
}) {
  final scores = <String, double>{};
  final skips = <String, int>{};
  final skipped = <String>{};
  final sat = <String>{}; // song keys actually listened to at least once

  void bump(String artist, double by) {
    final name = artist.trim();
    if (name.isEmpty) return;
    scores[name] = (scores[name] ?? 0) + by;
  }

  for (final e in events) {
    if (e.ts <= 0) continue;
    final ageDays = (nowMs - e.ts) / 86400000;
    // A clock that went backwards (a device with the wrong date, an event
    // synced from the future) must not weigh MORE than today's listening.
    final decay = pow(0.5, (ageDays < 0 ? 0 : ageDays) / _halfLifeDays).toDouble();
    final weight = playWeight(e) * decay;
    final names = artistNames(e.artist);
    for (final n in names) {
      bump(n, weight / names.length);
    }
    final key = songTitleKey(e.title ?? '');
    if (key.isEmpty) continue;
    if (e.listened == true) {
      sat.add(key);
    } else if (e.skipped) {
      skipped.add(key);
      for (final n in names) {
        skips[n] = (skips[n] ?? 0) + 1;
      }
    }
  }

  // A song you have sat through at least once is not a skipped song, whatever
  // happened the other times — some days you are not in the mood for a
  // favourite.
  skipped.removeAll(sat);
  skipped.removeAll(likedSongKeys);

  for (final credit in likedArtists) {
    final names = artistNames(credit);
    for (final n in names) {
      bump(n, _likeWeight / names.length);
    }
  }

  final cooled = <String>{
    for (final e in skips.entries)
      if (e.value >= _cooledAfterSkips && (scores[e.key] ?? 0) < 0) e.key,
  };

  return TasteProfile(
    artists: scores,
    skippedSongs: skipped,
    cooledArtists: cooled,
  );
}
