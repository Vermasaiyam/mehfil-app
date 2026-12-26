import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

import 'debug_log.dart';

/// Resolves a song name to a direct, instantly-playable audio URL from
/// JioSaavn's catalogue, using JioSaavn's own API (no third-party wrapper to
/// go down).
///
/// Unlike YouTube, the result is a plain CDN file (aac.saavncdn.com) — no
/// PO-token, no IP-lock, no rate-limit, no signature deciphering — so it plays
/// straight away in the player and in the background. Audio only, catalogue is
/// Indian-music-heavy. This is the primary source; playback falls back to
/// on-device YouTube extraction when JioSaavn has no match.
/// An album or curated playlist from a JioSaavn search — opened through its
/// jiosaavn.com link, exactly like a pasted one.
typedef SaavnList = ({String title, String? subtitle, String? image, String url, String kind});

class JioSaavnService {
  // Albums + playlists matching a query. search.getResults is songs only;
  // autocomplete.get returns albums/playlists/artists alongside, each with its
  // public URL — which the existing link import already opens.
  static const _autocomplete =
      'https://www.jiosaavn.com/api.php?__call=autocomplete.get&_format=json&_marker=0&cursor=&ctx=web6dot0&query=';
  static const _search =
      'https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marker=0&api_version=4&ctx=web6dot0&n=6&p=1&q=';
  // Same endpoint, more hits — for the search RESULTS list (not audio matching).
  static const _searchList =
      'https://www.jiosaavn.com/api.php?__call=search.getResults&_format=json&_marker=0&api_version=4&ctx=web6dot0&n=20&p=1&q=';
  // WHAT IS ACTUALLY TRENDING, in one language — the catalogue's own chart.
  // A search cannot do this job: it is weighted to India, so "top english
  // songs" returns Kiya Kiya and "pop hits" returns Popat Bole. This endpoint
  // takes the language as a parameter, so the chart is real on both sides.
  static const _trending =
      'https://www.jiosaavn.com/api.php?__call=content.getTrending&_format=json&_marker=0'
      '&api_version=4&ctx=web6dot0&entity_type=song&entity_language=';
  // An ARTIST's own catalogue (top songs), by the artist's URL token. The plain
  // song search for a bare artist name returns the same 2–3 mega-hits repeated
  // (see artistSongs) — this returns the real, varied catalogue.
  static String _artistPageUrl(String token, int page) =>
      'https://www.jiosaavn.com/api.php?__call=webapi.get&type=artist&p=$page'
      '&n_song=50&n_album=0&sub_type=&category=popularity&sort_order=desc'
      '&includeMetaTags=0&ctx=web6dot0&api_version=4&_format=json&_marker=0'
      '&token=${Uri.encodeQueryComponent(token)}';

  // Artist name → URL token, memoised (the token never changes for an artist).
  final Map<String, String?> _artistTokenMemo = {};

  // JioSaavn encrypts each song's media URL with single DES-ECB under this fixed
  // key (public — the same key every JioSaavn client uses). pointycastle ships
  // only 3DES (DESedeEngine), so we triple the 8-byte key: 3DES-EDE with
  // K1=K2=K3 is mathematically identical to single DES.
  static final Uint8List _desKey = () {
    final k = utf8.encode('38346591');
    return Uint8List.fromList([...k, ...k, ...k]); // 24 bytes
  }();

  /// A YouTube Short, which is never a song JioSaavn has.
  ///
  /// Shorts are vertical clips under a minute — a dance, a joke, a snippet of
  /// somebody else's record — and a music catalogue holds none of them. The
  /// search cannot succeed, and it runs before anything can start playing, so
  /// it is a round trip the listener waits through for nothing.
  ///
  /// The `#` is required. A bare "short" would catch real titles, and being
  /// wrong is asymmetric: a false positive sends a real song down the slower
  /// YouTube path, a false negative only wastes the trip this exists to save.
  static final _shortRe = RegExp(r'#\s?(?:yt)?shorts?\b', caseSensitive: false);

  @visibleForTesting
  static bool isShort(String title) => _shortRe.hasMatch(title);

  /// Best direct audio URL for a song, or null if JioSaavn has no match / the
  /// request failed (caller then falls back to YouTube). [title] may be a messy
  /// YouTube-style title; it is cleaned before searching.
  /// A short-lived memo of resolved CDN URLs, so pre-warming a track (see
  /// AudioHandler.prewarm) and the play that follows share ONE search+resolve
  /// instead of two. Keyed by the exact query, hits only (a miss re-searches),
  /// TTL well under the CDN URL's own lifetime so a hit is always still playable.
  final Map<String, ({DateTime at, String url})> _urlMemo = {};

  Future<String?> audioUrl(String title,
      {String? artist, int? seconds, bool requireArtist = false,
      bool strictLength = false}) async {
    final key = '$title $artist $seconds $requireArtist $strictLength';
    final m = _urlMemo[key];
    if (m != null && DateTime.now().difference(m.at) < const Duration(minutes: 2)) {
      return m.url;
    }
    final url = await _resolveAudioUrl(title,
        artist: artist, seconds: seconds, requireArtist: requireArtist,
        strictLength: strictLength);
    if (url != null) _urlMemo[key] = (at: DateTime.now(), url: url);
    return url;
  }

  Future<String?> _resolveAudioUrl(String title,
      {String? artist, int? seconds, bool requireArtist = false,
      bool strictLength = false}) async {
    // See isShort: a Short is never in the catalogue, so skip the trip.
    if (isShort(title)) return null;
    final wantTitle = cleanTitle(title);
    if (wantTitle.isEmpty) return null;

    final found = await _lookup(wantTitle,
        artist: artist, seconds: seconds, context: title,
        requireArtist: requireArtist, strictLength: strictLength);
    if (found != null) return found;

    /// NOTHING UNDER THE WHOLE TITLE — so try it as "artist - song".
    ///
    /// See [titleSides]. Only on a miss, so the common case still costs one
    /// search, and a miss is otherwise a song that loses background playback.
    /// Sequential rather than in parallel: the first side is right about half
    /// the time, and the second search is then never made.
    for (final side in titleSides(wantTitle)) {
      final hit = await _lookup(side,
          artist: artist, seconds: seconds, context: title,
          requireArtist: requireArtist, strictLength: strictLength);
      if (hit != null) return hit;
    }

    /// LAST RESORT: search by TITLE ALONE, but still SCORE with the artist.
    ///
    /// The imported credit is spliced into JioSaavn's search text, and a
    /// verbose or oddly-tagged one ("Rasraj Ji Maharaj, Baljeet Singh Chahal",
    /// "Ravindra Jain") dilutes the query enough to push the real recording out
    /// of the six results the endpoint returns — so a song that IS in the
    /// catalogue is never seen, and loses background playback. The dilution is
    /// purely a SEARCH-TEXT problem: the catalogue's credit for these tracks
    /// still matches, so the artist stays in SCORING, where it keeps rejecting
    /// a cover of an artist the catalogue lacks. Only after every artist-query
    /// attempt missed, so nothing that resolves today pays the extra round trip.
    if (artist != null && artist.isNotEmpty) {
      final bare = await _lookup(wantTitle,
          artist: artist, seconds: seconds, context: title, searchArtist: '',
          requireArtist: requireArtist, strictLength: strictLength);
      if (bare != null) return bare;
    }
    return null;
  }

  Future<String?> _lookup(String wantTitle,
      {String? artist, int? seconds, String? context, String? searchArtist,
      bool requireArtist = false, bool strictLength = false}) async {
    try {
      // What goes in the SEARCH text, when it must differ from the scoring
      // artist. Defaults to [artist]; passed '' by the last resort so the
      // credit still scores the results without narrowing the search.
      final sa = searchArtist ?? artist;
      final q = (sa != null && sa.isNotEmpty) ? '$wantTitle $sa' : wantTitle;
      final res = await http
          .get(Uri.parse('$_search${Uri.encodeQueryComponent(q)}'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        mlog('jiosaavn', 'search HTTP ${res.statusCode} q="$q"');
        return null;
      }
      final body = jsonDecode(res.body);
      final results = (body is Map ? body['results'] : null) as List?;
      if (results == null || results.isEmpty) {
        mlog('jiosaavn', 'no results q="$q"');
        return null;
      }
      // Score candidates so a cover/remix/same-titled different song doesn't win
      // just for ranking first — the wrong-song bug. Falls back to the first
      // playable hit only when nothing scores.
      // Length first, then without it. Weighing the video's length is what
      // stops a cover of the right name playing over the song — but it can
      // also push the ONLY recording there is below the bar, and no audio is
      // worse than imperfect audio. So the strict pass runs first and a
      // lenient one catches what it dropped.
      // The lenient second pass (no length) exists to rescue the ONLY recording
      // when its length is uncertain — but under strictLength we hold the exact
      // video, so we'd rather fall back to it than accept an off-length cut.
      final song = pickBest(results, wantTitle, artist, seconds?.toDouble(), context, requireArtist, strictLength) ??
          (seconds != null && !strictLength
              ? pickBest(results, wantTitle, artist, null, null, requireArtist, strictLength)
              : null);

      /// THE LAST WORD ON "IS THIS THE SAME RECORDING".
      ///
      /// The lenient second pass deliberately accepts a wrong length so the
      /// only recording there is still plays. [pickBest] now has better
      /// evidence than a duration — whether the video names the film — so the
      /// decision is made once, here, with all of it. Out of tolerance and no
      /// film in common: no audio, and the video's own sound instead. Out of
      /// tolerance and the same soundtrack: the album cut of a song trimmed
      /// for the screen, and worth playing.
      if (song != null && seconds != null && seconds > 0) {
        final mi = song['more_info'];
        final got = double.tryParse('${(mi is Map ? mi['duration'] : null) ?? 0}') ?? 0;
        final off = got > 0 && (got - seconds).abs() > _lengthTolerance(seconds.toDouble());
        // strictLength: we hold the EXACT video (a curated/YouTube track), so a
        // length mismatch is refused outright — the film-cut/album-cut
        // forgiveness is only for imports with no video to fall back to. Without
        // this, a same-title different-length recording played as audio while
        // the video showed the real song ("audio ≠ video").
        final forgiven = !strictLength && namesTheFilm(song, context ?? '', wantTitle);
        if (off && !forgiven) {
          mlog('jiosaavn', 'refused "${song['title']}" ${got.round()}s vs ${seconds}s');
          return null;
        }
      }
      final info = song?['more_info'];
      final enc = info is Map ? info['encrypted_media_url'] as String? : null;
      if (song == null || enc == null) {
        mlog('jiosaavn', 'no playable match q="$q"');
        return null;
      }
      var url = _decrypt(enc);
      // Upgrade from the 96 kbps default when the song offers better — to 160,
      // NOT 320. Measured on one song: 5.3 MB at 160 against 10.5 MB at 320,
      // and every song is stored for offline and streamed over mobile data.
      // 160 kbps AAC is not distinguishable from 320 on a phone speaker or
      // earphones; the extra half is storage and data spent on nothing.
      final has320 = info['320kbps'] == true || info['320kbps'] == 'true';
      if (has320) url = url.replaceFirst('_96.mp4', '_160.mp4');
      mlog('jiosaavn', 'match "${song['title']}" ${has320 ? "320" : "96"}k q="$q"');
      return url;
    } catch (e) {
      mlog('jiosaavn', 'failed title="$wantTitle": ${e.toString().split("\n").first}');
      return null;
    }
  }

  /// DOES THE VIDEO NAME THE SAME FILM THIS RECORDING COMES FROM?
  ///
  /// Ten of twenty-five songs in one real mix were refused on length, and
  /// almost every one was the same story: "Bulleya | Full Song | Sultan" runs
  /// 186s as a film sequence and 373s as the album track. Length alone reads
  /// that as a different recording, which is exactly what it is FOR — a cover
  /// IS a different recording of the same title — but here it is the official
  /// studio version of the very song being asked for, cut down for the screen.
  ///
  /// A Hindi film title almost always names its film, and JioSaavn's `album`
  /// for a film song IS the film. Both saying "Sultan" is a far stronger
  /// statement than two durations disagreeing: a cover does not come from the
  /// same soundtrack.
  ///
  /// The length penalty is FORGIVEN, not overturned — a right-length match
  /// still outscores this one, so where both exist the exact cut still wins.
  ///
  /// Guarded twice. Four characters, because a short album name is inside every
  /// string. And never when the album is just the song's own name, which is
  /// what a single's album field holds — that would wave the length check
  /// through for the entire singles catalogue, and covers are mostly of
  /// singles. Kept in step with the website's namesTheFilm.
  @visibleForTesting
  static bool namesTheFilm(Map<String, dynamic> song, String context, String wantTitle) {
    final haystack = _norm(context);
    if (haystack.isEmpty) return false;
    final info = song['more_info'];
    final album = _norm('${(info is Map ? info['album'] : null) ?? ''}');
    if (album.length < 4 || album == _norm(wantTitle)) return false;
    return haystack.contains(album);
  }

  /// A TITLE THAT NAMES ITS ARTIST, SPLIT BACK INTO PARTS.
  ///
  /// Six of twenty-five songs in one real mix were missed for this alone —
  /// "Anuv Jain - HUSN", "Zaroor – Aparshakti Khurana", "Saiyyan - Kailash
  /// Kher". Searched whole, JioSaavn finds nothing; searched as "Husn" or
  /// "Zaroor", every one of them is there. The catalogue indexes song titles,
  /// and a title with a credit welded onto it is not one.
  ///
  /// WHICH SIDE IS THE SONG CANNOT BE KNOWN. Three of those six put the artist
  /// first and three put it last, and no rule tells them apart — "Saiyyan" and
  /// "Kailash Kher" are both perfectly plausible song titles. So both are
  /// returned, in order, and the caller tries each.
  ///
  /// Trying a side that turns out to be the artist is safe rather than merely
  /// cheap: [pickBest] scores every candidate against the title it was given,
  /// so a search for "Kailash Kher" that returns songs BY Kailash Kher matches
  /// none of them and comes back empty. A wrong side finds nothing; it does not
  /// find the wrong thing.
  ///
  /// Only a dash with space around it. "Spider-Man" and "Lo-fi" are one word.
  /// Kept in step with the website's titleSides (lib/saavnMatch.ts).
  @visibleForTesting
  static List<String> titleSides(String cleaned) {
    final parts = cleaned
        .split(RegExp(r'\s+[-–—]\s+'))
        .map((p) => p.trim())
        .where((p) => p.length >= 4)
        .toList();
    // One part means there was no split worth making. More than two means a
    // string of credits, where the guess is no longer worth the round trips.
    return parts.length == 2 ? parts : const [];
  }

  /// Titles that mean "a different recording of this song". Matched as plain
  /// substrings against the normalised title, so 'mix' also covers 'Club Mix'
  /// and 'Techno Mix'. Kept in step with the website's VARIANTS list.
  static const _variants = [
    'remix', 'mix', 'lofi', 'lo fi', 'cover', 'karaoke', 'instrumental', 'live', 'reverb',
    'slowed', 'sped up', 'mashup', '8d', 'chipmunk', 'unplugged', 'acoustic', 'reprise',
    'recreated', 'revisited', 'version', 'jhankar', 'snippet', 'teaser', 'duet',
  ];

  /// Whole words only. As bare substrings these were landing inside ordinary
  /// titles — 'live' inside "Alive", 'mix' inside "Mixtape" — and quietly
  /// penalising the very song that was asked for.
  static final _variantRe = RegExp(r'\b(' + _variants.join('|') + r')\b');

  /// Big enough to REJECT, not merely to demote: a variant of the right song
  /// outscores nothing at all, so a small penalty still played the LoFi cut
  /// when the original was missing from the catalogue. 9 and not 8 because it
  /// has to outweigh the containment bonus plus an artist match (7 + 5) and
  /// still land under the threshold.
  static const _variantPenalty = 9;

  /// A wrong-artist hit is a cover. Over an 89-song corpus, 54 of 55 correct
  /// picks agreed with the requested artist and the one disagreement was the
  /// bug this stops: "Someone Like You" resolving to a filler cover because
  /// Adele is not in JioSaavn's catalogue at all. Weighted to overcome an exact
  /// title, since an exact title is exactly what a cover has.
  static const _artistMismatchPenalty = 7;

  /// Below this, a hit is a teaser or an interlude rather than the track.
  static const _snippetSeconds = 90;

  /// How far a hit may sit from the video's length and still be the same
  /// recording. Generous: an upload often carries a label sting or a dialogue
  /// lead-in the audio release does not.
  static double _lengthTolerance(double s) => s * 0.08 < 12 ? 12 : s * 0.08;

  /// What a matching length is worth, and what a wrong one costs. The only
  /// signal that can tell a song from a COVER of it — a cover shares the
  /// title, which is what makes it one. Weaker than the variant penalty, so a
  /// live cut closer in length to the video still loses.
  static const _lengthMatch = 4;
  static const _lengthMiss = 5;

  /// Fast catalogue search for the results LIST — one JSON call, no YouTube
  /// scrape, so results appear quickly (the scrape is what people reported as
  /// slow). Playable hits only, in JioSaavn's own order; empty on any failure,
  /// so the caller falls back to YouTube search. Returns display fields only —
  /// no videoId (that resolves on play, like any JioSaavn-first track).
  Future<List<({String title, String? artist, String? image, int? seconds, String? url, String? album})>>
      search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    try {
      final res = await http
          .get(Uri.parse('$_searchList${Uri.encodeQueryComponent(q)}'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        mlog('jiosaavn', 'search HTTP ${res.statusCode} q="$q"');
        return const [];
      }
      return parseSearchResults(jsonDecode(res.body));
    } catch (e) {
      mlog('jiosaavn', 'search failed q="$q": $e');
      return const [];
    }
  }

  /// The catalogue's trending songs for one language — what "Popular right
  /// now" shows a listener who has told us nothing yet (see services/market for
  /// how the language is chosen).
  ///
  /// The body is a bare ARRAY here, not the `{results: []}` a search returns,
  /// but the rows are the same shape — so it goes through the same parser.
  /// Empty on any failure; the caller falls back to the market's artist seeds.
  Future<List<({String title, String? artist, String? image, int? seconds, String? url, String? album})>>
      trending(String language) async {
    final lang = language.trim().toLowerCase();
    if (!RegExp(r'^[a-z]+$').hasMatch(lang)) return const [];
    try {
      final res = await http.get(Uri.parse('$_trending$lang')).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        mlog('jiosaavn', 'trending HTTP ${res.statusCode} $lang');
        return const [];
      }
      final body = jsonDecode(res.body);
      if (body is! List) {
        mlog('jiosaavn', 'trending gave ${body.runtimeType}, not a list ($lang)');
        return const [];
      }
      final out = parseSearchResults({'results': body});
      if (out.isEmpty) mlog('jiosaavn', 'trending parsed 0 of ${body.length} ($lang)');
      return out;
    } catch (e) {
      mlog('jiosaavn', 'trending failed ($lang): $e');
      return const [];
    }
  }

  /// Albums and playlists for the search results — "dhurandhar songs" → the
  /// film's album and the editorial playlists — each with its jiosaavn.com URL.
  /// Opening one goes through the ordinary link import, so it plays and is
  /// remembered like any pasted JioSaavn link. Albums first (a film's soundtrack
  /// is what the words usually mean), then playlists; empty on any failure.
  Future<List<SaavnList>> lists(String query) async {
    final queries = listQueries(query);
    if (queries.isEmpty) return const [];
    // Fuzzy: the words as typed AND with the filler stripped ("dhurandar songs"
    // → "dhurandar"), so a typo or an extra word still finds the album.
    final found = mergeLists(await Future.wait(queries.map(_fetchLists)));
    // Autocomplete forgives a misspelt ALBUM but not a misspelt playlist
    // ("dhurandar" → the Dhurandhar album, no playlists; "dhurandhar" → both).
    // With the album found, its proper title is the spelling that finds them.
    if (!found.any((l) => l.kind == 'Playlist')) {
      final album = found.where((l) => l.kind == 'Album').firstOrNull;
      if (album != null && album.title.toLowerCase() != queries.last.toLowerCase()) {
        final more = await _fetchLists(album.title);
        return mergeLists([found, more.where((l) => l.kind == 'Playlist').toList()]);
      }
    }
    return found;
  }

  Future<List<SaavnList>> _fetchLists(String q) async {
    try {
      final res = await http
          .get(Uri.parse('$_autocomplete${Uri.encodeQueryComponent(q)}'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];
      return parseLists(jsonDecode(res.body));
    } catch (_) {
      return const [];
    }
  }

  /// The albums and playlists out of an autocomplete response: up to four of
  /// each, titles HTML-decoded, covers bumped to 500×500, entries with no public
  /// URL dropped (nothing to open). Split out so it can be tested offline.
  @visibleForTesting
  List<SaavnList> parseLists(dynamic body) {
    if (body is! Map) return const [];
    final out = <SaavnList>[];
    for (final section in const ['albums', 'playlists']) {
      final block = body[section];
      final data = block is Map ? block['data'] : null;
      if (data is! List) continue;
      for (final r in data.take(4)) {
        if (r is! Map) continue;
        final title = _unescape((r['title'] ?? '').toString());
        final url = (r['url'] ?? r['perma_url'] ?? '').toString();
        if (title.isEmpty || !url.startsWith('http')) continue;
        // An album credits its composer under `music`; a playlist only carries
        // a description ("Saavn Editor").
        final sub = _unescape((r['music'] ?? r['description'] ?? '').toString());
        out.add((
          title: title,
          subtitle: sub.isEmpty ? null : sub,
          image: _hiRes((r['image'] ?? '').toString()),
          url: url,
          kind: section == 'albums' ? 'Album' : 'Playlist',
        ));
      }
    }
    return out;
  }

  /// An artist's real catalogue (top songs), for the artist screen. The plain
  /// [search] of a bare artist name is a relevance search of the SONG index,
  /// which returns the same 2–3 mega-hits over and over (e.g. "Arijit Singh" →
  /// "Apna Bana Le" ×15) — so it collapses to a near-empty list after title
  /// dedup. This resolves the artist's URL token and reads their artist page,
  /// which lists many distinct songs. Empty on any failure — the caller then
  /// falls back to the plain search, so this never returns *fewer* songs.
  /// [page] pages through the catalogue (50 per page) — the artist screen loads
  /// more as you scroll; an empty page means there are no more.
  Future<List<({String title, String? artist, String? image, int? seconds, String? url, String? album})>>
      artistSongs(String name, {int page = 0}) async {
    final token = await _artistToken(name);
    if (token == null) return const [];
    try {
      final res = await http
          .get(Uri.parse(_artistPageUrl(token, page)))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body);
      final top = body is Map ? body['topSongs'] : null;
      final songs = top is Map ? top['songs'] : top; // {songs:[…]} or a bare list
      // topSongs rows have the SAME shape as search results, so reuse the parser.
      return parseSearchResults({'results': songs});
    } catch (_) {
      return const [];
    }
  }

  /// The artist's URL token (the last path segment of their perma_url), found
  /// from a song search's artistMap by exact name. Memoised. Null when no artist
  /// of that exact name is credited on the first results — the caller then falls
  /// back to the plain song search rather than opening a wrong artist.
  Future<String?> _artistToken(String name) async {
    final key = name.toLowerCase().trim();
    if (_artistTokenMemo.containsKey(key)) return _artistTokenMemo[key];
    String? token;
    try {
      final res = await http
          .get(Uri.parse('$_searchList${Uri.encodeQueryComponent(name)}'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final results = (body is Map ? body['results'] : null) as List?;
        outer:
        for (final r in results ?? const []) {
          final map = r is Map && r['more_info'] is Map
              ? r['more_info']['artistMap']
              : null;
          if (map is! Map) continue;
          // An artist can be credited as PRIMARY, FEATURED, or in the flat
          // `artists` list — check all three, not just primary. A singer who only
          // features on the songs that top their name search would otherwise miss
          // their own page, and lose its popularity-sorted order to the plain
          // relevance fallback (the "famous songs not at the top" report).
          for (final role in const ['primary_artists', 'featured_artists', 'artists']) {
            final list = map[role];
            if (list is! List) continue;
            for (final a in list) {
              if (a is! Map) continue;
              if ((a['name'] ?? '').toString().toLowerCase().trim() == key) {
                final url = (a['perma_url'] ?? '').toString();
                final seg = url.split('/').where((s) => s.isNotEmpty).toList();
                if (seg.isNotEmpty) {
                  token = seg.last;
                  break outer;
                }
              }
            }
          }
        }
      }
    } catch (_) {/* leave token null → caller falls back */}
    // Cache ONLY a real resolved token. A null here can be a timeout / non-200 /
    // transient empty search — caching that would degrade the artist for the
    // whole session (every retry, pull-to-refresh included, would get the cached
    // null and never page). Leaving it uncached lets a later open re-resolve.
    if (token != null) _artistTokenMemo[key] = token;
    return token;
  }

  /// Map JioSaavn's search JSON to display rows — playable hits only, titles and
  /// artists HTML-decoded, cover art bumped to 500×500. Split out so it can be
  /// tested without a network call.
  @visibleForTesting
  List<({String title, String? artist, String? image, int? seconds, String? url, String? album})>
      parseSearchResults(dynamic body) {
    final results = (body is Map ? body['results'] : null) as List?;
    if (results == null) return const [];
    final out = <({String title, String? artist, String? image, int? seconds, String? url, String? album})>[];
    for (final r in results) {
      if (r is! Map) continue;
      final info = r['more_info'];
      final enc = info is Map ? info['encrypted_media_url'] : null;
      if (enc is! String || enc.isEmpty) continue; // unplayable
      final title = _unescape((r['title'] ?? '').toString());
      if (title.isEmpty) continue;
      // Resolve the media URL now, from the search response itself, so playing
      // this pick needs no second search — the exact same steps audioUrl uses.
      String? url;
      try {
        url = _decrypt(enc);
        final has320 = info['320kbps'] == true || info['320kbps'] == 'true';
        if (has320) url = url.replaceFirst('_96.mp4', '_160.mp4'); // see above: half the bytes
      } catch (_) {
        url = null; // couldn't decrypt — play falls back to a fresh resolve
      }
      out.add((
        title: title,
        artist: _artistOf(r),
        image: _hiRes((r['image'] ?? '').toString()),
        seconds: int.tryParse('${info['duration'] ?? ''}'),
        url: url,
        // The album/release this entry belongs to, used to prefer an original
        // over a compilation when the same song appears more than once (dedup).
        album: _unescape((info['album'] ?? '').toString()),
      ));
    }
    return out;
  }

  String? _artistOf(Map r) {
    final info = r['more_info'];
    final map = info is Map ? info['artistMap'] : null;
    final primary = map is Map ? map['primary_artists'] : null;
    if (primary is List && primary.isNotEmpty) {
      final names = primary
          .whereType<Map>()
          .map((a) => _unescape((a['name'] ?? '').toString()))
          .where((s) => s.isNotEmpty)
          .toList();
      if (names.isNotEmpty) return names.take(2).join(', ');
    }
    final sub = _unescape((r['subtitle'] ?? '').toString());
    if (sub.isEmpty) return null;
    final dash = sub.indexOf(' - ');
    return dash > 0 ? sub.substring(0, dash) : sub;
  }

  String? _hiRes(String url) {
    if (url.isEmpty) return null;
    return url.replaceAll('50x50', '500x500').replaceAll('150x150', '500x500');
  }

  /// Minimal HTML-entity decode for JioSaavn's titles ("&amp;", "&#039;", …).
  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  /// Choose the result best matching [wantTitle] (+ [artist]); null-safe. Mirrors
  /// the website's scorer (lib/saavnMatch.ts).
  @visibleForTesting
  Map<String, dynamic>? pickBest(List results, String wantTitle, String? artist,
      [double? wantSeconds, String? context, bool requireArtist = false,
      bool strictLength = false]) {
    final wt = _norm(wantTitle);
    final wtTokens = wt.split(' ').where((s) => s.isNotEmpty).toList();
    final wa = artist != null ? _norm(artist) : '';

    Map<String, dynamic>? best;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final info = r['more_info'];
      if (info is! Map || info['encrypted_media_url'] == null) continue; // unplayable
      final rt = _norm((r['title'] ?? '').toString());

      // The shorter of the two as a fraction of the longer — so a one-word hit
      // like "War" being a substring of a long Short title does NOT count as a
      // match (it used to score +6 and play a wrong song).
      final ratio = rt.isEmpty || wt.isEmpty
          ? 0.0
          : (rt.length < wt.length ? rt.length : wt.length) /
              (rt.length > wt.length ? rt.length : wt.length);
      final rtTokens = rt.split(' ').where((s) => s.isNotEmpty).toList();
      final rtSet = rtTokens.toSet();
      // Every word of the wanted title present in the hit's. This is what makes
      // a pasted YouTube title work: "Kesariya - Brahmastra" against JioSaavn's
      // "Kesariya (From \"Brahmastra\")" is far too long a hit to clear the
      // ratio below, and used to score 2.5 on word overlap alone — under the
      // bar, so a perfectly good match resolved to nothing. Two words minimum:
      // on one word it fires for any hit containing it, which is how "War"
      // became a song from the film War.
      final covers = wtTokens.length >= 2 && wtTokens.every(rtSet.contains);
      // The other direction: every word of the HIT appears in the wanted
      // title. YouTube titles carry the film and the cast — "Tera Hone Laga
      // Hoon Lyrical - Ajab Prem Ki Ghazab Kahani" — and JioSaavn holds the
      // song under its bare name. Four of nine words scored 2.2 and lost, so
      // the song was called missing and the queue skipped it.
      final explained = rtSet.length >= 2 && rtTokens.every(wtTokens.contains);
      // The same song, transliterated twice. Neither word breaks nor doubled
      // letters survive the trip from Devanagari: JioSaavn writes "Buttabomma"
      // where Spotify writes "Butta Bomma", and "Dil Kaa Jo Haal Hai" where
      // YouTube writes "Dil Ka Jo Haal Hai" — the second cost the worst kind of
      // miss, the real Besharam track losing to an 8D cover spelled exactly.
      final looseEqual = _loosen(rt) == _loosen(wt);

      final double titleScore;
      if (rt == wt || looseEqual) {
        titleScore = 10;
      } else if (covers) {
        titleScore = 7;
      } else if (explained) {
        titleScore = 6;
      } else if ((rt.contains(wt) || wt.contains(rt)) && ratio >= 0.5) {
        titleScore = 6;
      } else {
        final shared = rtTokens.where(wtTokens.contains).length;
        titleScore = (shared / (wtTokens.isEmpty ? 1 : wtTokens.length)) * 5;
      }

      // No agreement on the title at all is not a match, whatever else lines
      // up. The artist bonus alone cleared the threshold, so "Neene Modalu Sonu
      // Nigam" returned "Falak Dekhun" — a different song that happens to be
      // his. A hit must share at least one word of the title to be in it.
      if (titleScore <= 0) continue;

      var score = titleScore - i * 0.5;

      if (wa.isNotEmpty) {
        // primary_artists and the subtitle only — deliberately NOT
        // more_info['music'], which is the composer credit and still names the
        // original artist on a cover, so it matches everything and
        // distinguishes nothing.
        final primary = (info['artistMap']?['primary_artists'] as List?) ?? const [];
        final names = _norm(primary.map((a) => (a is Map ? a['name'] : '') ?? '').join(' '));
        final ra = names.isNotEmpty ? names : _norm((r['subtitle'] ?? '').toString());
        final waTokens = wa.split(' ').where((t) => t.length > 2).toList();
        // Only when the hit carries artist data — with nothing to compare,
        // silence is not evidence (default). In [requireArtist] mode we DO have
        // a fallback (the exact video the listener opened), so a hit that can't
        // corroborate the artist is refused rather than gambled on.
        if (ra.isNotEmpty) {
          // Default: ANY distinctive token agreeing is a match. Strict: EVERY
          // one must — so a shared surname ("… Sharma") can't stand in for a
          // different singer, the app-only "wrong song" bug for known videos.
          final matched = requireArtist
              ? (waTokens.isNotEmpty && waTokens.every(ra.contains))
              : waTokens.any(ra.contains);
          score += matched ? 5 : -_artistMismatchPenalty;
          // A HIT THAT NAMES ITS ARTISTS AND AGREES WITH NONE OF THEM IS A
          // DIFFERENT RECORDING. Five of the first eight "wrong song" reports
          // were this one thing: a song imported by name has no videoId, so
          // [requireArtist] was off, and a penalty is only a penalty — a
          // same-title recording of nearly the right length still won on
          // score. Muse's "Hysteria" played as another band's; Sir Chloe's
          // "Too Close", HMLTD's "Pictures of You" the same.
          //
          // Refusing costs nothing, which is why this is not a penalty: the
          // caller's next step is a YouTube search by name, and that finds the
          // real song. Only when YouTube is also refusing us does the song
          // skip instead — and a wrong song is worse than a missing one.
          //
          // Still only when there is something to compare: an artist of no
          // distinctive word ("U2") cannot disagree with anything, and a hit
          // that names nobody is unproven rather than wrong (unless
          // [requireArtist], where the exact video is already in hand).
          if (!matched && (waTokens.isNotEmpty || requireArtist)) continue;
        } else if (requireArtist) {
          continue; // no artist to verify against, and we have the real video
        }
      }

      // Load-bearing, not decoration: a variant's title is SHORTER than the
      // real thing's ("Tere Vaaste - Unplugged" against "Tere Vaaste (From
      // \"Zara Hatke Zara Bachke\")"), so it wins the substring bonus the full
      // official title is too long to qualify for. Without a penalty here the
      // variant beats the song, and an import plays a 55-second unplugged cut
      // of a three-minute track.
      final askedForVariant = _variantRe.hasMatch(wt);
      if (_variantRe.hasMatch(rt) && !askedForVariant) score -= _variantPenalty;

      // The album often admits what the title hides: nothing in "Dil Ka Jo Haal
      // Hai" says 8D, but its album "8d Fever Of Love" does. Half weight — an
      // album name is weaker evidence than a title, and a real song can sit on
      // a compilation called "Party Mix" — so it breaks ties away from covers
      // without rejecting anything on its own.
      final album = _norm((info['album'] ?? '').toString());
      if (album.isNotEmpty && _variantRe.hasMatch(album) && !askedForVariant) {
        score -= _variantPenalty / 2;
      }

      // A snippet is not the song. JioSaavn carries genuine sub-minute cuts and
      // reports their length truthfully, which catches the ones whose titles do
      // not say what they are. A penalty rather than a filter, so a genuinely
      // short album interlude still wins when nothing else matches.
      final seconds = double.tryParse('${info['duration'] ?? 0}') ?? 0;
      if (seconds > 0 && seconds < _snippetSeconds) score -= 5;

      /// Same song, or a cover of it? Length is the only thing that can say —
      /// UNLESS the video names the film, in which case something better can.
      if (wantSeconds != null && wantSeconds > 0 && seconds > 0) {
        final fits = (seconds - wantSeconds).abs() <= _lengthTolerance(wantSeconds);
        // strictLength (we hold the exact video): only an exact-length match may
        // substitute — a different-length recording is rejected outright rather
        // than played over the real song, and there's no film-cut forgiveness.
        // The exact video is the fallback, so refusing costs only a slower start.
        if (!fits && strictLength) continue;
        final forgiven = !strictLength &&
            namesTheFilm(r.cast<String, dynamic>(), context ?? '', wantTitle);
        score += fits ? _lengthMatch : (forgiven ? 0 : -_lengthMiss);
      }

      if (score > bestScore) {
        bestScore = score;
        best = r.cast<String, dynamic>();
      }
    }
    // Only a CONFIDENT match. Below the threshold the title barely relates to
    // any result (a Short, a non-song video), and returning the top hit anyway
    // played a completely wrong song — so return nothing and let the caller
    // fall back to YouTube, which plays the real audio. Exact (+10) or a real
    // substring (+6) clears 4 easily; a weak word overlap does not.
    return bestScore >= 4 ? best : null;
  }

  /// A title reduced to its bones: word breaks removed and runs of the same
  /// letter collapsed, so aa/a, ee/e, oo/o and ll/l all read alike.
  ///
  /// Only for the title-equality test, never inside [_norm]: collapsing runs
  /// everywhere would turn 'unplugged' into 'unpluged' and the variant list
  /// would stop matching the words it exists to catch.
  /// replaceAllMapped, not replaceAll: Dart does not expand `$1` in a plain
  /// string replacement, so the pattern version silently wrote a literal "$1".
  String _loosen(String s) => s
      .replaceAll(' ', '')
      .replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);

  /// Lowercase, strip punctuation/diacritics to bare words for comparison.
  static String _norm(String s) => s
      // JioSaavn ships titles HTML-escaped: `Tere Vaaste (From &quot;Zara…`.
      // Left alone, `&quot;` becomes a stray 'quot' token in every comparison.
      .replaceAll(RegExp(r'&(?:quot|apos|amp|lt|gt|nbsp|#0?39);'), ' ')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// DES-ECB (PKCS7) decrypt of JioSaavn's `encrypted_media_url` → the real
  /// CDN URL.
  String _decrypt(String encB64) {
    final cipher = PaddedBlockCipherImpl(PKCS7Padding(), ECBBlockCipher(DESedeEngine()))
      ..init(false, PaddedBlockCipherParameters(KeyParameter(_desKey), null));
    return utf8.decode(cipher.process(base64.decode(encB64)));
  }

  /// Trim a messy YouTube-style title into a clean search term: drop
  /// "(Official Video)", "Lyrical", everything after a | / [ separator.
  static final _junk = RegExp(
      r'\b(full video song|full video|video song|official video|official audio|official music video|lyrical video|lyric video|lyrical|official|video|audio|song|hd|4k)\b',
      caseSensitive: false);

  String _strip(String s) =>
      s.replaceAll(_junk, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// A messy, YouTube-style title reduced to something worth searching for.
  ///
  /// The first segment is NOT always the song. "Lyrical | Tum Ho Toh Song | …"
  /// cleaned to the EMPTY STRING under the old rule — "Lyrical" is a junk word
  /// and nothing else was tried — and "KK | Zara Sa …" refused to cut at all,
  /// because a two-letter first segment tripped a guard meant to protect short
  /// titles. So every segment is tried and the first with something left in it
  /// wins. Three characters is the bar: it clears a two-letter initialism ("KK
  /// | Zara Sa …") while keeping a real three-letter title — "WOH", "Woh" and
  /// their like are common song names, and a 4-char floor dropped them, leaving
  /// only the welded-on artist string to search, which found a different song.
  @visibleForTesting
  String cleanTitle(String title) {
    final segments = <String>[];
    for (final segment in title.split(RegExp(r'[|(\[]'))) {
      final s = _strip(segment);
      if (s.length >= 3) segments.add(s);
    }
    // Some uploads LEAD with a descriptor — "90s Romantic Song | Madhosh Dil Ki
    // Dhadkan | …". The first segment then names no song, and searching it
    // picked a random compilation. Prefer the first segment that still has real
    // words once the generic ones are removed; fall back to the first when every
    // segment reads generic. Mirrors web lib/saavnMatch.ts clean().
    for (final s in segments) {
      if (!_isGeneric(s)) return s;
    }
    if (segments.isNotEmpty) return segments.first;
    final whole = _strip(title);
    return whole.isEmpty ? title.trim() : whole;
  }

  /// A segment with no actual song words left once generic ones are removed
  /// ("90s Romantic Song", "Superhit Bollywood Songs") — a descriptor, not a
  /// title. Deliberately conservative (best/old/love/classic are NOT generic).
  static final _generic = RegExp(
      r'\b(full|video|songs?|audio|lyrical|lyrics?|official|music|hd|4k|remaster(?:ed)?|hits?|superhits?|blockbuster|evergreen|jukebox|collection|nonstop|non stop|romantic|romance|melody|melodies|bollywood|hindi|90s|80s|70s|60s|title|track|dance|item)\b',
      caseSensitive: false);

  bool _isGeneric(String segment) =>
      _norm(segment)
          .replaceAll(_generic, ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim()
          .length <
      3;
}

/// Filler a listener types around a film/album/artist name that only narrows
/// JioSaavn's autocomplete ("dhurandar songs", "animal movie all songs").
final _listFiller = RegExp(
    r'\b(songs?|playlists?|albums?|movie|film|all|full|hits?|music|ost|soundtrack|gaane|gane|ke|ka|ki)\b',
    caseSensitive: false);

/// The queries worth asking for [query]: as typed, then with the filler
/// stripped when that leaves something different. Empty for a blank query.
List<String> listQueries(String query) {
  final q = query.trim();
  if (q.isEmpty) return const [];
  final bare = q.replaceAll(_listFiller, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (bare.isEmpty || bare.toLowerCase() == q.toLowerCase()) return [q];
  return [q, bare];
}

/// One list per URL across several autocomplete answers, albums first then
/// playlists, keeping the order each answer ranked them in.
List<SaavnList> mergeLists(Iterable<List<SaavnList>> batches) {
  final seen = <String>{};
  final out = <SaavnList>[];
  for (final kind in const ['Album', 'Playlist']) {
    for (final b in batches) {
      for (final l in b) {
        if (l.kind == kind && seen.add(l.url)) out.add(l);
      }
    }
  }
  return out;
}
