/// One entry in the queue.
///
/// A track knows its display fields and, once resolved, the YouTube video it
/// maps to. Imported tracks (from a Spotify/Apple/… list) arrive with only a
/// title+artist and are matched to a [videoId] on demand as the queue reaches
/// them — the same lazy model the website uses.
class Track {
  Track({
    this.videoId,
    required this.title,
    this.artist,
    this.artUrl,
    this.listArt,
    this.query,
    this.sid,
    this.missing = false,
    this.artistIsUploader = false,
    this.seconds,
  });

  /// The YouTube video id, once known. Null for an unresolved import entry.
  String? videoId;

  final String title;
  final String? artist;

  /// The song's OWN cover, when the source gives one per track. Null for a
  /// Spotify import (its embed only carries the playlist's cover), so the
  /// thumbnail then comes from the resolved video — which IS per-song.
  String? artUrl;

  /// The parent playlist's cover, kept as a PLACEHOLDER only. Used while the
  /// track is still unresolved (no per-song art and no video yet), never over a
  /// resolved song's own thumbnail — otherwise every imported song wrongly shows
  /// the playlist image instead of its own art.
  String? listArt;

  /// What to search for when [videoId] is null (artist + title).
  final String? query;

  /// The Spotify track id, when this came from a Spotify import — used to look
  /// up the song's OWN cover (the embed only gives the playlist's).
  final String? sid;

  /// Nothing playable was found for this track; the queue skips it.
  bool missing;

  /// A ready-to-play JioSaavn media URL carried straight from search, so playing
  /// a picked result skips the second search/resolve round-trip. Runtime only,
  /// never persisted (the CDN URL can expire) — a restored track re-resolves.
  String? saavnUrl;

  /// The audio couldn't be resolved (JioSaavn miss + YouTube audio refused) but
  /// a videoId is known, so the song still plays in Theater. Set when we route
  /// it to video mode; runtime only, never persisted. Governs whether exiting
  /// Theater resumes audio (false) or moves on (true, since audio can't play).
  bool audioUnplayable = false;

  /// Known to be unplayable RIGHT NOW — audio and video both need YouTube and
  /// YouTube is refusing us (rate limit / outage) — but not gone: the queue
  /// steps past it until this time, then gives it another chance. Set by the
  /// prewarm chain (so auto-advance never lands on it) and by a failed play (so
  /// a tapped dead song moves on within a couple of seconds). Runtime only.
  DateTime? skipUntil;
  bool get unplayableNow => skipUntil != null && DateTime.now().isBefore(skipUntil!);

  /// How long this song runs, where the source said so — YouTube's own listing
  /// or the import's metadata. The only signal that can tell the song from a
  /// COVER of it, since a cover shares the title; used to check that the audio
  /// resolved for a track is the same recording as the video.
  ///
  /// Mutable (like [videoId]) so the play path can back-fill it for a track that
  /// was saved before its length was fetched — set once, never overwritten — so
  /// replaying such a song resolves against the length gate instead of missing it.
  int? seconds;

  /// True when [artist] is the YouTube UPLOADER'S CHANNEL rather than a credit.
  ///
  /// A track built from a YouTube video gets `v.author` — "T-Series", "Sony
  /// Music India", "YRF" — which is all YouTube returns and is not who sang it.
  /// An imported track carries the real credit. The difference is invisible in
  /// the value, so it is recorded here: searching JioSaavn for "Kesariya
  /// T-Series" matches nothing, and scoring a hit against it treats every real
  /// result as a wrong-artist cover.
  final bool artistIsUploader;

  String get searchQuery =>
      query ?? [artist, title].where((s) => s != null && s.isNotEmpty).join(' ');

  /// Per-song art first (its own cover, else the resolved video's thumbnail);
  /// the playlist cover is only a placeholder while the track is unresolved.
  ///
  /// Treats an EMPTY artUrl/listArt as absent, not present: `??` only catches
  /// null, so an artUrl of "" (a blank image field from JSON / a JioSaavn hit /
  /// the API) used to short-circuit to "" and the song showed no cover even
  /// though its videoId thumbnail was right there. isNotEmpty falls through.
  String get thumbnail {
    if (artUrl != null && artUrl!.isNotEmpty) return artUrl!;
    if (videoId != null) return 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg';
    return (listArt != null && listArt!.isNotEmpty) ? listArt! : '';
  }

  Map<String, dynamic> toJson() => {
        'videoId': videoId,
        'title': title,
        'artist': artist,
        'artUrl': artUrl,
        if (listArt != null) 'listArt': listArt,
        'query': query,
        'sid': sid,
        'missing': missing,
        'artistIsUploader': artistIsUploader,
        if (seconds != null) 'seconds': seconds,
      };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        videoId: j['videoId'] as String?,
        title: (j['title'] as String?) ?? 'Unknown',
        artist: j['artist'] as String?,
        artUrl: j['artUrl'] as String?,
        listArt: j['listArt'] as String?,
        query: j['query'] as String?,
        sid: j['sid'] as String?,
        // Absent on queues saved before this existed; those self-heal when the
        // list is reopened and the resolver rebuilds its tracks.
        artistIsUploader: (j['artistIsUploader'] as bool?) ?? false,
        seconds: (j['seconds'] as num?)?.round(),
        // Deliberately NOT restored. `missing` is a runtime judgment made when a
        // song failed to play THIS session — usually a weak-network blip, not a
        // song that is genuinely gone. Persisting it left songs permanently
        // labelled "Could not find" across restarts even though they play fine
        // once the connection is back. A fresh session gives every song another
        // try; a real failure re-marks it on the spot.
        missing: false,
      );
}

/// A normalized key for "the same song", used to de-duplicate search results so
/// the same title doesn't fill a queue as a dozen album/compilation versions
/// ("Tum Hi Ho", "Tum Hi Ho (From \"Aashiqui 2\")" and "Apna Bana Le" ×7 all
/// collapse to one). Drops any parenthetical suffix ("(From …)", "(Unplugged)"),
/// lowercases, and strips punctuation. Empty for a title with no letters/digits.
String songTitleKey(String title) {
  var s = title.toLowerCase();
  s = s.replaceAll(RegExp(r'\([^)]*\)'), ' '); // "(From …)", "(Reprise)" …
  s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  return s;
}

/// [title] names at least ONE of the people credited in [artist] — strong
/// evidence the video really is this song, as opposed to a different song with
/// the same title. Used to reject wrong same-titled recordings when matching
/// JioSaavn audio and when resolving a videoId to save (Liked / a playlist).
///
/// EVERY WORD OF ONE NAME, NOT EVERY WORD OF THE CREDIT. Within a single name
/// the test is still `every`, so a shared surname ("… Sharma") cannot stand in
/// for a different singer — that is the wrong-song guard and it is unchanged.
/// What changed is that a credit listing SEVERAL people is no longer treated as
/// one long name. An imported playlist carries the full credit — "Mohit
/// Lalwani, Bharat Kamal", "Vipul, Shradey gaurav krishna goswami, Gaurav
/// Krishan Goswami" — and demanding all of those words appear in one video
/// title is a bar almost nothing clears: a title names the lead, not the whole
/// session. So songs that were correctly credited were judged wrongly credited,
/// and [Resolver.ensureVideoId] returned null for them — which is what made an
/// offline backup of a 36-song imported playlist save only a handful.
///
/// Measured against that playlist: of 36 songs, requiring every word of the
/// credit accepted 28 of the YouTube matches; requiring one complete name
/// accepts 34. One named artist really did work on the song, which a cover by
/// someone else cannot claim.
bool titleNamesArtist(String title, String artist) {
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
  final titleWords = norm(title).split(RegExp(r'\s+')).toSet();
  bool named(String name) {
    final words =
        norm(name).split(RegExp(r'\s+')).where((w) => w.length > 2).toSet();
    return words.isNotEmpty && words.every(titleWords.contains);
  }
  // artistNames splits on comma/&/x/feat — a single plain name comes back as a
  // one-element list, so a lone credit behaves exactly as it always did.
  return artistNames(artist).any(named);
}

/// The individual artists named in a joined credit — "Ikka, Dino James &
/// Badshah", "Lashcurry x Aditya Pushkarna", "Arijit Singh feat. Shreya" — so
/// tapping the credit can offer each one on its own (the "open this artist"
/// sheet). Splits on comma, ampersand, semicolon, a spaced "x", and feat/ft;
/// trims, drops empties and de-duplicates case-insensitively, keeping order.
/// A single plain name comes back as a one-element list. Kept in step with the
/// website's artistNames (lib/format.ts).
List<String> artistNames(String? credit) {
  if (credit == null) return const [];
  final parts = credit.split(
      RegExp(r',|&|;|\s+x\s+|\s+feat\.?\s+|\s+ft\.?\s+', caseSensitive: false));
  final out = <String>[];
  final seen = <String>{};
  for (final p in parts) {
    final name = p.trim();
    if (name.isEmpty) continue;
    if (seen.add(name.toLowerCase())) out.add(name);
  }
  return out;
}

/// The real singer/author hidden in a YouTube music title, or null when the
/// title doesn't reveal one.
///
/// Channel-uploaded music videos title themselves "Song | Artist | Show/Album"
/// — "Chitthi | QK, UK Rapi Boy | Hustle 2.0" — where the UPLOADER is a label
/// ("T-Series"), not who sang it, and the middle segment is the credit. Only the
/// three-part shape is trusted: a two-part "Song | Label" would misread the
/// label as the artist, so it's left alone. The [uploader], when known, is
/// rejected as a false middle segment ("Song | T-Series | Album").
///
/// Used both to show the right artist (and Recap) and to give JioSaavn a real
/// artist, so a wrong same-title cover is scored down instead of played.
String? artistFromVideoTitle(String title, [String? uploader]) {
  final parts =
      title.split('|').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  if (parts.length < 3) return null;
  final candidate = parts[1];
  if (candidate.isEmpty || candidate.length > 40) return null;
  final lc = candidate.toLowerCase();
  // A descriptor or format word sitting in the artist slot, not a credit.
  if (lc.contains('official') || lc.contains('lyric')) return null;
  const descriptors = {
    'audio', 'video', 'video song', 'full song', 'full video', 'song',
    'reprise', 'unplugged', 'cover', 'remix'
  };
  if (descriptors.contains(lc)) return null;
  String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  if (uploader != null && norm(candidate) == norm(uploader)) return null;
  return candidate;
}
