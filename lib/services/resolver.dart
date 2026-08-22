import 'dart:io';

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

  /// Headers the media player MUST send so the stream URL is served the same
  /// way the resolver fetched it — the same UA that produced the URL. Without
  /// this the player's default UA gets a 403 mid-load ("Source error").
  Map<String, String> get playbackHeaders =>
      _playbackUa == null ? const {} : {'User-Agent': _playbackUa!};

  /// The stream manifest for [videoId] from the first client that serves one.
  /// Null if every client failed (a real block/takedown, not just a stale one).
  Future<StreamManifest?> _manifest(String videoId) async {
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
        return m;
      } catch (e) {
        mlog('resolve', 'client "$name" failed id=$videoId: ${e.toString().split("\n").first}');
      }
    }
    mlog('resolve', 'no client could load id=$videoId → skip');
    return null;
  }

  /// A direct, playable audio-only stream URL for a video id, from the first
  /// client whose URL actually serves bytes to THIS device.
  ///
  /// Getting a manifest is not enough: on a throttled/blocked network YouTube
  /// hands back a URL that then 403s when the player fetches it ("Source
  /// error"), stalling the song. So for each client we pick the best audio
  /// stream and probe its URL with a one-byte ranged GET; only a URL that
  /// answers 200/206 is returned. The winning client is remembered.
  Future<String?> audioUrl(String videoId) async {
    // 0. Prefer the backend's server-side stream when it's available. It
    // extracts on the server (via cobalt), so the audio comes from the server's
    // IP — the only thing that works when YouTube blocks/degrades this device's
    // own requests (403 "Source error" on every on-device URL). Off by default
    // (backend returns 501 until STREAM_ENDPOINT is set); then we fall through
    // to on-device extraction below, so nothing regresses.
    final server = await _serverStreamUrl(videoId);
    if (server != null) {
      _playbackUa = null; // a cobalt tunnel needs no client UA
      mlog('resolve', 'audio ok id=$videoId via backend /api/stream');
      return server;
    }
    for (var i = 0; i < _clientChain.length; i++) {
      final idx = (_preferred + i) % _clientChain.length;
      final (name, clients, ua) = _clientChain[idx];
      try {
        final m = await _yt.videos.streamsClient.getManifest(videoId, ytClients: clients);
        final audio = m.audioOnly;
        if (audio.isEmpty) continue;
        final pick = _pickAudio(audio);
        final url = pick.url.toString();
        // Probe with the SAME UA the player will use — otherwise the probe
        // passes on a URL the player then 403s.
        if (!await _serves(url, ua)) {
          mlog('resolve', 'client "$name" url not playable id=$videoId — next');
          continue;
        }
        if (idx != _preferred) {
          mlog('resolve', 'client → "$name" for $videoId');
          _preferred = idx;
        }
        _playbackUa = ua;
        mlog('resolve', 'audio ok id=$videoId via "$name" ${pick.container.name} ${pick.bitrate}');
        return url;
      } catch (e) {
        mlog('resolve', 'client "$name" failed id=$videoId: ${e.toString().split("\n").first}');
      }
    }
    mlog('resolve', 'no client produced a playable url id=$videoId → skip');
    return null;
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

  /// Best audio stream for playback: on iOS prefer mp4/AAC (AVPlayer can't
  /// decode opus/webm); elsewhere the highest bitrate.
  AudioOnlyStreamInfo _pickAudio(List<AudioOnlyStreamInfo> audio) {
    if (Platform.isIOS) {
      final mp4 = audio.where((s) => s.container == StreamContainer.mp4).toList();
      if (mp4.isNotEmpty) return mp4.sortByBitrate().last;
    }
    return audio.sortByBitrate().last;
  }

  /// True if [url] actually returns media bytes to this device — a 64 KB range
  /// request sent with the client's [ua], mirroring the player's own request so
  /// a pass here predicts the player will play it (not just a 1-byte peek).
  Future<bool> _serves(String url, String? ua) async {
    try {
      final res = await http.get(
        Uri.parse(url),
        headers: {
          'range': 'bytes=0-65535',
          if (ua != null) 'user-agent': ua,
        },
      ).timeout(const Duration(seconds: 8));
      return res.statusCode == 200 || res.statusCode == 206;
    } catch (_) {
      return false;
    }
  }

  /// A direct, playable VIDEO+audio (muxed) stream URL, for Theater mode. Muxed
  /// streams top out around 720p — plenty for a phone, and a single URL a plain
  /// video player can take. Null if none (then Theater falls back to audio).
  Future<String?> muxedUrl(String videoId) async {
    final manifest = await _manifest(videoId);
    if (manifest == null) return null;
    final muxed = manifest.muxed.sortByVideoQuality();
    if (muxed.isEmpty) return null;
    return muxed.first.url.toString();
  }

  /// Best matching video id for a song name. Null when nothing was found.
  Future<String?> searchId(String query) async {
    try {
      final results = await _yt.search.search(query);
      if (results.isEmpty) {
        mlog('resolve', 'searchId no results q="$query"');
        return null;
      }
      final id = results.first.id.value;
      mlog('resolve', 'searchId q="$query" → $id');
      return id;
    } catch (e) {
      mlog('resolve', 'searchId FAILED q="$query" error=$e');
      return null;
    }
  }

  /// A list of matches for a song name — so the listener can pick which to play,
  /// instead of auto-playing the first. Empty on failure.
  Future<List<Track>> searchResults(String query, {int limit = 25}) async {
    try {
      final results = await _yt.search.search(query);
      return results
          .take(limit)
          .map((v) => Track(videoId: v.id.value, title: v.title, artist: v.author))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Ensures a track has a [videoId], searching by name if needed. Returns the
  /// id, or null if the track could not be matched.
  Future<String?> ensureVideoId(Track track) async {
    if (track.videoId != null) return track.videoId;
    final id = await searchId(track.searchQuery);
    track.videoId = id;
    return id;
  }

  /// A single video's metadata → a Track (for a pasted single-video link).
  Future<Track?> videoTrack(String videoId) async {
    try {
      final v = await _yt.videos.get(videoId);
      return Track(
        videoId: v.id.value,
        title: v.title,
        artist: v.author,
      );
    } catch (_) {
      return null;
    }
  }

  /// Every video in a public YouTube playlist, in order.
  Future<List<Track>> playlistTracks(String playlistId) async {
    final out = <Track>[];
    try {
      await for (final v in _yt.playlists.getVideos(playlistId)) {
        out.add(Track(videoId: v.id.value, title: v.title, artist: v.author));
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

  /// Download a song's audio (.m4a) or muxed video (.mp4) to [file]. Uses
  /// youtube_explode's own downloader (handles ranges/throttling). [onProgress]
  /// reports 0..1 when the total size is known. Returns false on any failure.
  Future<bool> downloadTo(String videoId, File file,
      {required bool video, void Function(double)? onProgress}) async {
    try {
      final manifest = await _manifest(videoId);
      if (manifest == null) return false;
      final StreamInfo? info = video
          ? (manifest.muxed.isEmpty ? null : manifest.muxed.sortByVideoQuality().first)
          : _bestAudio(manifest);
      if (info == null) return false;

      final total = info.size.totalBytes;
      var received = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in _yt.videos.streamsClient.get(info)) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call((received / total).clamp(0.0, 1.0));
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return true;
    } catch (_) {
      // Clean up a half-written file so a failed download leaves nothing behind.
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return false;
    }
  }

  void dispose() => _yt.close();
}
