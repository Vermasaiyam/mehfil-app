import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../config.dart';
import '../models/track.dart';
import 'debug_log.dart';

/// Turns links, ids and song names into playable audio — entirely on-device.
///
/// This is the piece that a phone browser cannot do and that the website needed
/// a server (cobalt) for: it reads YouTube's stream manifest and returns a
/// direct audio URL. Because it runs on the user's own device with their own
/// connection, there is no server to host, no bandwidth to pay for, and no
/// shared IP to get blocked.
class Resolver {
  final YoutubeExplode _yt = YoutubeExplode();

  /// InnerTube clients to read stream manifests from, tried in order until one
  /// serves a playable manifest. YouTube rotates which clients it will serve —
  /// a client that works today starts returning 403 / "unplayable" tomorrow
  /// (and getManifest throws if it can't validate even a video stream we don't
  /// want), which skipped the whole queue without playing. No single client is
  /// reliable, so we fall through the list; the one that works is remembered and
  /// tried first next time, so steady state is still one request.
  // The stream URL a client returns is tied to that client's User-Agent:
  // googlevideo serves it to a request with the matching UA and 403s the
  // player's default UA ("Source error"). So each client carries the UA we must
  // replay to the media player. (These mirror youtube_explode's own clients;
  // androidVr/mediaConnect send no special UA.)
  static const _uaAndroid = 'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
  static const _uaAndroidMusic = 'com.google.android.youtube/19.29.1  (Linux; U; Android 11) gzip';
  static const _uaIos = 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';
  static const _uaTv = 'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version,gzip(gfe)';

  // Lead with the two clients the library builds to NOT need a PO Token
  // (androidSdkless, androidMusic) — the missing 'android'/'androidVr' clients
  // above them demand a token we can't mint on-device, which is what 403'd the
  // byte download ("Source error") even on a residential IP. The token-free
  // clients come first; the rest stay as fallback.
  static final _clientChain = <(String, List<YoutubeApiClient>, String?)>[
    ('androidSdkless', [YoutubeApiClient.androidSdkless], _uaAndroid),
    ('androidMusic', [YoutubeApiClient.androidMusic], _uaAndroidMusic),
    ('ios', [YoutubeApiClient.ios], _uaIos),
    ('android', [YoutubeApiClient.android], _uaAndroid),
    ('androidVr', [YoutubeApiClient.androidVr], null),
    ('mediaConnect', [YoutubeApiClient.mediaConnect], null),
    ('tv', [YoutubeApiClient.tv], _uaTv),
  ];
  int _preferred = 0; // index of the last client that worked
  String? _playbackUa; // UA of the winning client, replayed to the media player

  /// A short-lived memo of the last first-attempt audio candidates per video, so
  /// [prewarm] and the play that follows share one resolve. See audioCandidates.
  final Map<String,
          ({DateTime at, List<({String url, Map<String, String> headers, String client})> cands})>
      _audioMemo = {};

  /// A short-lived memo of the stream MANIFEST per video, for the same reason
  /// as [_audioMemo] and because ONE switch used to read it four times: the
  /// prewarm's audio check, the prewarm's muxed check, then the play path's own
  /// two. A video-only song pays for that at the worst possible moment — the
  /// silence between two songs — for an answer we had already fetched twice.
  /// Same two-minute TTL, far shorter than a googlevideo URL's ~6h expiry.
  final Map<String, ({DateTime at, StreamManifest m})> _manifestMemo = {};

  /// Headers the media player MUST send so the stream URL is served the same
  /// way the resolver fetched it — the same UA that produced the URL. Without
  /// this the player's default UA gets a 403 mid-load ("Source error").
  Map<String, String> get playbackHeaders =>
      _playbackUa == null ? const {} : {'User-Agent': _playbackUa!};

  /// The stream manifest for [videoId] from the first client that serves one.
  /// Null if every client failed (a real block/takedown, not just a stale one).
  Future<StreamManifest?> _manifest(String videoId) async {
    // Still cooling down from a recent rate limit — don't touch YouTube at all.
    // Every request during the limit resets its clock, so hammering it (via the
    // play path AND prewarm) kept it alive forever: "server busy, try in a
    // minute" on every song. Refuse fast; the limit then actually clears.
    // A memo hit costs no request, so it is served even while cooling down —
    // exactly as audioCandidates serves its own.
    final memo = _manifestMemo[videoId];
    if (memo != null && DateTime.now().difference(memo.at) < const Duration(minutes: 2)) {
      return memo.m;
    }
    if (_coolingDown) {
      rateLimited = true;
      return null;
    }
    rateLimited = false;
    for (var i = 0; i < _clientChain.length; i++) {
      final idx = (_preferred + i) % _clientChain.length;
      final (name, clients, _) = _clientChain[idx];
      final t = DateTime.now();
      try {
        final m = await _yt.videos.streamsClient.getManifest(videoId, ytClients: clients);
        if (m.audioOnly.isEmpty && m.muxed.isEmpty) continue;
        final ms = DateTime.now().difference(t).inMilliseconds;
        if (idx != _preferred) {
          mlog('resolve', 'client → "$name" (others failed) for $videoId');
          _preferred = idx;
        }
        mlog('resolve', 'manifest ok id=$videoId via "$name" audio=${m.audioOnly.length} in ${ms}ms');
        _cooldownUntil = null; // a success means the limit has cleared
        _manifestMemo[videoId] = (at: DateTime.now(), m: m);
        return m;
      } catch (e) {
        mlog('resolve', 'client "$name" failed id=$videoId: ${e.toString().split("\n").first}');
        if (_isRateLimit(e)) {
          _enterCooldown();
          mlog('resolve', 'rate-limited — stop trying other clients id=$videoId');
          break;
        }
      }
    }
    mlog('resolve', 'no client could load id=$videoId → skip');
    return null;
  }

  /// True when the most recent resolve failed because YouTube is rate-limiting
  /// this IP. The handler reads it to STOP advancing the queue (each skip is
  /// another request that keeps the limit alive) and pause instead.
  bool rateLimited = false;

  /// After a rate limit, refuse ALL YouTube requests until this time — the limit
  /// is per-IP and each request during it restarts the clock, so backing off is
  /// what lets it clear. JioSaavn (the primary source) is a different service and
  /// keeps working throughout, so most songs still play.
  DateTime? _cooldownUntil;
  bool get _coolingDown =>
      _cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!);

  /// Whether we're currently backing off YouTube after a rate limit — read by
  /// the handler to skip prewarm (which would only keep the limit alive).
  bool get coolingDown => _coolingDown;

  /// When the back-off ends, while one is in force — the natural "try this
  /// song again after" for a track skipped because YouTube was refusing us.
  DateTime? get cooldownUntil => _coolingDown ? _cooldownUntil : null;

  void _enterCooldown() {
    rateLimited = true;
    _cooldownUntil = DateTime.now().add(const Duration(seconds: 60));
    mlog('SWITCH', 'YOUTUBE RATE-LIMITED → backing off for 60s (no YouTube requests until then)');
  }

  /// YouTube throttling this IP for too many requests. It's per-IP, so once one
  /// client hits it every other client will too — no point trying the rest.
  static bool _isRateLimit(Object e) =>
      e is RequestLimitExceededException ||
      e.toString().contains('RequestLimitExceeded');

  /// Ranked, playable audio candidates for [videoId] — best-first — drawn from
  /// ONE client (the preferred one, falling through to the next only if a client
  /// yields no audio). Each entry carries the headers the player must replay so
  /// googlevideo serves the same stream we read.
  ///
  /// Why a LIST, not one URL: only the player can say whether a stream actually
  /// plays. A URL that downloads bytes fine (a Dart probe passes) can still fail
  /// in the player — googlevideo 403s it, or the device/emulator lacks the codec
  /// (HE-AAC `mp4a.40.5` and opus have no decoder on many emulators → "Source
  /// error"). So we hand the player several streams, most-decodable first, and
  /// let it try them in order; [_rankAudio] puts AAC-LC ahead of opus/HE-AAC.
  ///
  /// Pass the client names already tried in [skip] so a retry moves to a fresh
  /// client when every stream from the first one failed to play.
  Future<List<({String url, Map<String, String> headers, String client})>>
      audioCandidates(String videoId, {Set<String> skip = const {}}) async {
    // Backing off after a rate limit — a memo hit is still fine (no request),
    // but do NOT hit YouTube. Return empty so the play path goes to video/skip
    // and the limit is left alone to clear.
    if (_coolingDown) {
      final m = skip.isEmpty ? _audioMemo[videoId] : null;
      if (m != null && DateTime.now().difference(m.at) < const Duration(minutes: 2)) {
        _playbackUa = m.cands.first.headers['User-Agent'];
        return m.cands;
      }
      rateLimited = true;
      return const [];
    }
    rateLimited = false;
    // Reuse a very recent resolution of the SAME video's first-attempt
    // candidates. This is what makes [prewarm] free: expanding a list resolves
    // its first track, and tapping it moments later hits this memo instead of a
    // second network round-trip — so pre-warming adds NO traffic when the song
    // is actually played, only moves the one resolve earlier. Skipped on a
    // retry (skip non-empty), which deliberately wants a fresh client, and the
    // TTL is far shorter than a googlevideo URL's ~6h expiry, so a hit is always
    // still playable; a stale one would fall to the handler's existing retry.
    if (skip.isEmpty) {
      final m = _audioMemo[videoId];
      if (m != null && DateTime.now().difference(m.at) < const Duration(minutes: 2)) {
        _playbackUa = m.cands.first.headers['User-Agent'];
        return m.cands;
      }
    }
    final out = <({String url, Map<String, String> headers, String client})>[];

    // Backend server-side stream first, if configured. It extracts on the
    // server (via cobalt), so audio comes from the server's IP — the fallback
    // for when YouTube blocks this device. Off by default (501 → learned once).
    // Trust its tunnel; no need to also extract on-device.
    if (skip.isEmpty) {
      final server = await _serverStreamUrl(videoId);
      if (server != null) {
        mlog('resolve', 'candidate id=$videoId via backend /api/stream');
        final cands = [(url: server, headers: const <String, String>{}, client: 'backend')];
        _audioMemo[videoId] = (at: DateTime.now(), cands: cands);
        return cands;
      }
    }

    for (var i = 0; i < _clientChain.length; i++) {
      final idx = (_preferred + i) % _clientChain.length;
      final (name, clients, ua) = _clientChain[idx];
      if (skip.contains(name)) continue;
      try {
        final m = await _yt.videos.streamsClient.getManifest(videoId, ytClients: clients);
        final ranked = _rankAudio(m.audioOnly);
        if (ranked.isEmpty) continue;
        _preferred = idx;
        final headers = ua == null ? const <String, String>{} : {'User-Agent': ua};
        for (final s in ranked) {
          out.add((url: s.url.toString(), headers: headers, client: name));
        }
        mlog('resolve',
            'candidates id=$videoId via "$name": ${ranked.map((s) => "${s.container.name}/${s.bitrate.kiloBitsPerSecond.round()}k/${s.audioCodec}").join(", ")}');
        if (skip.isEmpty) _audioMemo[videoId] = (at: DateTime.now(), cands: out);
        _cooldownUntil = null; // a success means the limit has cleared
        return out;
      } catch (e) {
        mlog('resolve', 'client "$name" failed id=$videoId: ${e.toString().split("\n").first}');
        // A rate-limit is per-IP, not per-client — every other client will hit
        // the same wall. Stop hammering (which only deepens the limit) and bail.
        if (_isRateLimit(e)) {
          _enterCooldown();
          mlog('resolve', 'rate-limited — stop trying other clients id=$videoId');
          break;
        }
      }
    }
    mlog('resolve', 'no client produced audio id=$videoId');
    return out;
  }

  /// A single best audio URL (for the cold-start restore path, which only cues
  /// one source). Sets [playbackHeaders] to match. Null if nothing resolved.
  /// Resolve [videoId]'s audio ahead of the tap and stash it in the memo, so
  /// playing it moments later is instant. Best-effort: never resolves while
  /// rate-limited (an extra request only deepens the limit) and swallows every
  /// error — a failed pre-warm just means the play path resolves as it always
  /// did.
  Future<void> prewarm(String videoId) async {
    if (rateLimited) return;
    try {
      await audioCandidates(videoId);
    } catch (_) {/* best-effort */}
  }

  Future<String?> audioUrl(String videoId) async {
    final c = await audioCandidates(videoId);
    if (c.isEmpty) return null;
    _playbackUa = c.first.headers['User-Agent'];
    return c.first.url;
  }

  /// Audio streams ordered for maximum player compatibility, best-first:
  /// AAC-LC (`mp4a.40.2`) — decodes on every device incl. emulators — then
  /// opus/webm, then HE-AAC (`mp4a.40.5`) last (flaky on emulators). Ties break
  /// on higher bitrate. On iOS, AVPlayer can't decode opus/webm, so mp4 only.
  List<AudioOnlyStreamInfo> _rankAudio(List<AudioOnlyStreamInfo> audio) {
    if (audio.isEmpty) return const [];
    int rank(AudioOnlyStreamInfo s) {
      final codec = s.audioCodec.toLowerCase();
      if (codec.contains('mp4a.40.2')) return 0; // AAC-LC — plays everywhere
      if (codec.contains('mp4a.40.5')) return 3; // HE-AAC — flaky on emulators
      if (codec.startsWith('opus') || s.container == StreamContainer.webM) return 1;
      return 2;
    }

    var list = audio.toList();
    if (Platform.isIOS) {
      final mp4 = list.where((s) => s.container == StreamContainer.mp4).toList();
      if (mp4.isNotEmpty) list = mp4;
    }
    list.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
    });
    return list;
  }

  /// The backend's server-side stream URL for [videoId], if that endpoint is
  /// live. Returns the `/api/stream` URL itself (the player follows its 302 to
  /// the cobalt tunnel, keeping the short-lived token fresh), or null when the
  /// backend has no stream service configured (501) — learned once per session
  /// so we don't re-probe a disabled endpoint on every track.
  bool _serverStreamOff = false;
  Future<String?> _serverStreamUrl(String videoId) async {
    if (_serverStreamOff) return null;
    final url = '${AppConfig.backendUrl}/api/stream?v=$videoId';
    try {
      final req = http.Request('GET', Uri.parse(url))..followRedirects = false;
      final res = await http.Client().send(req).timeout(const Duration(seconds: 8));
      if (res.statusCode == 501) {
        _serverStreamOff = true; // not configured — stop asking this session
        mlog('resolve', 'backend stream not configured (501) — using on-device');
        return null;
      }
      // 302/redirect (or a direct 200) → playable through the backend.
      return (res.statusCode == 302 || res.statusCode == 301 || res.statusCode == 200)
          ? url
          : null;
    } catch (e) {
      mlog('resolve', 'backend stream probe failed id=$videoId: ${e.toString().split("\n").first}');
      return null;
    }
  }

  /// The muxed variants for Theater's quality menu, best first, one per quality
  /// label (e.g. "720p", "360p"). Empty when none — Theater then falls to audio.
  Future<List<({String label, String url})>> muxedVariants(String videoId) async {
    final manifest = await _manifest(videoId);
    if (manifest == null) return const [];
    final seen = <String>{};
    final out = <({String label, String url})>[];
    for (final s in manifest.muxed.sortByVideoQuality()) {
      if (seen.add(s.qualityLabel)) {
        out.add((label: s.qualityLabel, url: s.url.toString()));
      }
    }
    return out;
  }

  /// Best matching video id for a song name. Null when nothing was found.
  Future<String?> searchId(String query) async {
    // Backing off after a rate limit — a YouTube search is exactly the kind of
    // request that keeps the limit alive. Skip it.
    if (_coolingDown) {
      rateLimited = true;
      return null;
    }
    try {
      final results = await _yt.search.search(query);
      if (results.isEmpty) {
        mlog('resolve', 'searchId no results q="$query"');
        return null;
      }
      final id = results.first.id.value;
      mlog('resolve', 'searchId q="$query" → $id');
      _cooldownUntil = null; // a success means the limit has cleared
      return id;
    } catch (e) {
      mlog('resolve', 'searchId FAILED q="$query" error=$e');
      if (_isRateLimit(e)) _enterCooldown();
      return null;
    }
  }

  /// Build a Track from a YouTube video's fields, recovering the real artist
  /// from a "Song | Artist | Show" title when the channel [author] is only a
  /// label. The credit then shows correctly and reaches JioSaavn; otherwise the
  /// uploader stays flagged as not-a-credit, exactly as before.
  Track _ytTrack(
      {required String videoId, required String title, String? author, int? seconds}) {
    final parsed = artistFromVideoTitle(title, author);
    return Track(
      videoId: videoId,
      title: title,
      artist: parsed ?? author,
      artistIsUploader: parsed == null,
      seconds: seconds,
    );
  }

  /// A list of matches for a song name — so the listener can pick which to play,
  /// instead of auto-playing the first. Empty on failure.
  Future<List<Track>> searchResults(String query, {int limit = 25}) async {
    try {
      final results = await _yt.search.search(query);
      return results
          .take(limit)
          .map((v) => _ytTrack(
              videoId: v.id.value,
              title: v.title,
              author: v.author,
              seconds: songSeconds(v.duration?.inSeconds)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Ensures a track has a [videoId], searching by name if needed. Returns the
  /// id, or null if the track could not be matched.
  Future<String?> ensureVideoId(Track track) async {
    if (track.videoId != null) return track.videoId;
    final id = await _matchedSearchId(track);
    track.videoId = id;
    return id;
  }

  /// The id of a YouTube result that actually IS this track — one whose title or
  /// channel names the track's artist, not merely the first hit for a common
  /// title. When the track has no real (non-uploader) artist to verify against,
  /// it falls back to the top hit as before. Null when nothing confidently
  /// matches: better no id than a WRONG same-titled video, which — because this
  /// resolution mutates track.videoId — would otherwise be saved to Liked / a
  /// playlist and play back as a different song. (The "saved the wrong song" bug:
  /// a JioSaavn track like "Long Time No See – Taimour Baig" resolved to a
  /// different artist's "Long Time No See".)
  Future<String?> _matchedSearchId(Track track) async {
    final results = await searchResults(track.searchQuery, limit: 12);
    if (results.isEmpty) return null;
    final artist = (track.artist ?? '').trim();
    // No real artist to verify against (an uploader-only credit) → top hit, as
    // before. Otherwise require a result whose title/channel names the artist.
    if (track.artistIsUploader || artist.isEmpty) return results.first.videoId;
    for (final r in results) {
      if (titleNamesArtist('${r.title} ${r.artist ?? ''}', artist)) return r.videoId;
    }
    return null; // no result names the artist — don't gamble on a wrong recording
  }

  /// A single video's metadata → a Track (for a pasted single-video link).
  Future<Track?> videoTrack(String videoId) async {
    // Full metadata via youtube_explode first — title AND author.
    try {
      final v = await _yt.videos.get(videoId);
      return _ytTrack(
          videoId: v.id.value,
          title: v.title,
          author: v.author,
          seconds: songSeconds(v.duration?.inSeconds));
    } catch (_) {
      // On-device YouTube extraction is often blocked (PO-token / IP limits) —
      // and for a Short or a fresh upload it fails outright. Don't fail the
      // whole open over METADATA: fetch the title from oEmbed (token-free and
      // reliable) so JioSaavn can be searched, and let the play chain resolve
      // the audio. A bare track is the last resort so the song can still open.
      //
      // Fetch the LENGTH too (token-free, from the watch page): it is the one
      // signal that keeps the played audio matching the video — without it the
      // length gate is off, and JioSaavn hands back a different-length recording
      // (a cover, a studio cut of a live performance) that plays over the real
      // song ("wrong audio"). Both run in parallel so the fallback stays quick.
      final metaF = _oembed(videoId);
      final lenF = videoLength(videoId);
      final meta = await metaF;
      final seconds = await lenF;
      return _ytTrack(
        videoId: videoId,
        title: meta?.title ?? 'YouTube video',
        author: meta?.author,
        seconds: seconds,
      );
    }
  }

  /// The video's length in seconds, scraped token-free from the watch page's
  /// `lengthSeconds` — the one field oEmbed omits. It matters because the length
  /// gate that rejects a different-length JioSaavn recording is OFF when the
  /// length is unknown, and youtube_explode's metadata (which carries it) is
  /// exactly what is blocked on the devices that fall back to here. Null on any
  /// failure, so the gate simply stays off as it did before. Public so the play
  /// path can back-fill the length of a SAVED track that was stored without one
  /// (before this existed), so replaying it from Liked/Mixes/History heals.
  /// A SONG'S LENGTH, or null when YouTube's number is not one.
  ///
  /// A live stream reports how long it has been broadcasting. A lofi radio
  /// link pasted on 24 Oct 2026 came back as 121,601,512 seconds — about 3.85
  /// years — which went straight into the track and sat in the timeline as the
  /// song's length. Nothing anyone listens to as a single song runs for hours,
  /// so a number that big means "not a song", not "a long song": better an
  /// unknown length than a false one, and the length gate then stops a wrong
  /// recording being matched against it.
  static const int maxSongSeconds = 6 * 60 * 60;

  @visibleForTesting
  static int? songSeconds(int? seconds) =>
      (seconds == null || seconds <= 0 || seconds > maxSongSeconds)
          ? null
          : seconds;

  Future<int?> videoLength(String videoId) async {
    try {
      final res = await http
          .get(Uri.parse('https://www.youtube.com/watch?v=$videoId'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final m = RegExp(r'"lengthSeconds":"(\d+)"').firstMatch(res.body);
      final s = m == null ? 0 : (int.tryParse(m.group(1)!) ?? 0);
      return songSeconds(s);
    } catch (_) {
      return null;
    }
  }

  /// Title + author from YouTube's public oEmbed endpoint — no API key, no
  /// player token, so it works where stream extraction is blocked. Null on any
  /// failure.
  Future<({String title, String? author})?> _oembed(String videoId) async {
    try {
      final res = await http.get(Uri.parse(
          'https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=$videoId&format=json'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final title = (data['title'] as String?)?.trim();
      if (title == null || title.isEmpty) return null;
      final author = (data['author_name'] as String?)?.trim();
      return (title: title, author: (author?.isEmpty ?? true) ? null : author);
    } catch (_) {
      return null;
    }
  }

  /// Every video in a public YouTube playlist, in order.
  Future<List<Track>> playlistTracks(String playlistId) async {
    final out = <Track>[];
    try {
      await for (final v in _yt.playlists.getVideos(playlistId)) {
        out.add(_ytTrack(
            videoId: v.id.value,
            title: v.title,
            author: v.author,
            seconds: songSeconds(v.duration?.inSeconds)));
      }
    } catch (_) {
      // Partial list is still better than none.
    }
    return out;
  }

  /// Highest-bitrate mp4/AAC audio stream (falls back to any), so a downloaded
  /// .m4a plays everywhere — same pick as playback.
  AudioOnlyStreamInfo? _bestAudio(StreamManifest manifest) {
    final audio = manifest.audioOnly;
    if (audio.isEmpty) return null;
    final mp4 = audio.where((s) => s.container == StreamContainer.mp4).toList();
    return (mp4.isEmpty ? audio.toList() : mp4).sortByBitrate().last;
  }

  /// The best audio stream's URL + size, for PROGRESSIVE playback (streaming it
  /// via Dart HTTP through a StreamAudioSource, so play starts as bytes arrive
  /// instead of after the whole file). Headers match [playbackHeaders]. Null if
  /// no manifest / no audio. Bounded so a bad network can't hang.
  Future<({String url, Map<String, String> headers, int total, String mime})?>
      bestAudioSource(String videoId) async {
    final manifest =
        await _manifest(videoId).timeout(const Duration(seconds: 20), onTimeout: () => null);
    if (manifest == null) return null;
    final info = _bestAudio(manifest);
    if (info == null || info.size.totalBytes <= 0) return null;
    final mime = info.container == StreamContainer.webM ? 'audio/webm' : 'audio/mp4';
    return (
      url: info.url.toString(),
      headers: playbackHeaders,
      total: info.size.totalBytes,
      mime: mime,
    );
  }

  /// Download a song's audio (.m4a) or muxed video (.mp4) to [file]. Uses
  /// youtube_explode's own downloader (handles ranges/throttling). [onProgress]
  /// reports 0..1 when the total size is known. Returns false on any failure.
  /// Downloads one track to [file]. Returns false on any failure, cancel, or if
  /// it takes too long — NEVER hangs. [cancelled] is polled so the user can stop
  /// mid-download even while the network is stalled and no bytes are arriving.
  /// Download a direct media URL (a JioSaavn CDN file) straight to [file] — the
  /// FAST path for an offline save. JioSaavn is a plain CDN with none of
  /// YouTube's throttling/manifest dance, so this is what the play chain already
  /// uses; pulling the same file for offline makes a backup as quick as a play,
  /// instead of the slow on-device YouTube stream. Streamed, with progress and
  /// cancel, bounded so a stall can't hang forever; cleans up on any failure.
  Future<bool> downloadUrlTo(String url, File file,
      {void Function(double)? onProgress, bool Function()? cancelled}) async {
    final client = http.Client();
    IOSink? sink;
    try {
      final res = await client
          .send(http.Request('GET', Uri.parse(url)))
          .timeout(const Duration(seconds: 25));
      if (res.statusCode != 200) return false;
      final total = res.contentLength ?? 0;
      var received = 0;
      final out = file.openWrite();
      sink = out;
      var cancelledMid = false;
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        if (cancelled?.call() ?? false) {
          cancelledMid = true;
          break;
        }
        out.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
      }
      await out.flush();
      await out.close();
      sink = null;
      if (cancelledMid) {
        if (await file.exists()) await file.delete();
        return false;
      }
      return true;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return false;
    } finally {
      client.close();
    }
  }

  /// What a download of [videoId] would weigh, for the format picker: the audio
  /// export's size and every muxed video quality (best first) with its size.
  /// Null when the manifest can't be read (rate limit / offline / takedown).
  Future<({int? audio, List<({String label, int bytes})> video})?> downloadSizes(
      String videoId) async {
    final manifest =
        await _manifest(videoId).timeout(const Duration(seconds: 20), onTimeout: () => null);
    if (manifest == null) return null;
    final seen = <String>{};
    final video = <({String label, int bytes})>[];
    for (final s in manifest.muxed.sortByVideoQuality()) {
      if (seen.add(s.qualityLabel)) video.add((label: s.qualityLabel, bytes: s.size.totalBytes));
    }
    final a = _bestAudio(manifest);
    return (audio: a == null || a.size.totalBytes <= 0 ? null : a.size.totalBytes, video: video);
  }

  /// The byte size a direct media URL (a JioSaavn CDN file) reports, or null.
  Future<int?> contentLength(String url) async {
    try {
      final res = await http.head(Uri.parse(url)).timeout(const Duration(seconds: 8));
      final n = res.contentLength;
      return (res.statusCode == 200 && n != null && n > 0) ? n : null;
    } catch (_) {
      return null;
    }
  }

  /// [quality]: a muxed quality label ("720p") the listener picked for a video
  /// download; the best on offer when null or no longer available.
  Future<bool> downloadTo(String videoId, File file,
      {required bool video,
      String? quality,
      void Function(double)? onProgress,
      bool Function()? cancelled}) async {
    IOSink? sink;
    StreamSubscription<List<int>>? sub;
    Timer? poll;
    try {
      // A manifest fetch can hang on a bad network — bound it.
      final manifest =
          await _manifest(videoId).timeout(const Duration(seconds: 25), onTimeout: () => null);
      if (manifest == null) return false;
      final StreamInfo? info = video
          ? (manifest.muxed.isEmpty
              ? null
              : (manifest.muxed.where((m) => m.qualityLabel == quality).firstOrNull ??
                  manifest.muxed.sortByVideoQuality().first))
          : _bestAudio(manifest);
      if (info == null) return false;

      final total = info.size.totalBytes;
      var received = 0;
      sink = file.openWrite();
      final done = Completer<bool>();
      void finish(bool ok) {
        if (!done.isCompleted) done.complete(ok);
      }

      sub = _yt.videos.streamsClient.get(info).listen(
        (chunk) {
          if (cancelled?.call() ?? false) return finish(false);
          sink!.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
        },
        onError: (_) => finish(false),
        onDone: () => finish(true),
        cancelOnError: true,
      );

      // Notice a cancel even when no chunk arrives (a stalled connection).
      poll = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (cancelled?.call() ?? false) finish(false);
      });

      // Hard ceiling: a stuck stream can NEVER hang the download forever.
      final ok = await done.future
          .timeout(Duration(seconds: video ? 300 : 120), onTimeout: () => false);

      await sub.cancel();
      poll.cancel();
      await sink.flush();
      await sink.close();
      sink = null;

      if (!ok && await file.exists()) await file.delete();
      return ok;
    } catch (_) {
      try {
        await sub?.cancel();
      } catch (_) {}
      poll?.cancel();
      try {
        await sink?.close();
      } catch (_) {}
      // Clean up a half-written file so a failed download leaves nothing behind.
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return false;
    }
  }

  void dispose() => _yt.close();
}
