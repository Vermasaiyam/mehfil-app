import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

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
  static final _clientChain = <(String, List<YoutubeApiClient>)>[
    ('android', [YoutubeApiClient.android]),
    ('androidVr', [YoutubeApiClient.androidVr]),
    ('ios', [YoutubeApiClient.ios]),
    ('mediaConnect', [YoutubeApiClient.mediaConnect]),
    ('tv', [YoutubeApiClient.tv]),
  ];
  int _preferred = 0; // index of the last client that worked

  /// The stream manifest for [videoId] from the first client that serves one.
  /// Null if every client failed (a real block/takedown, not just a stale one).
  Future<StreamManifest?> _manifest(String videoId) async {
    for (var i = 0; i < _clientChain.length; i++) {
      final idx = (_preferred + i) % _clientChain.length;
      final (name, clients) = _clientChain[idx];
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
    for (var i = 0; i < _clientChain.length; i++) {
      final idx = (_preferred + i) % _clientChain.length;
      final (name, clients) = _clientChain[idx];
      try {
        final m = await _yt.videos.streamsClient.getManifest(videoId, ytClients: clients);
        final audio = m.audioOnly;
        if (audio.isEmpty) continue;
        final pick = _pickAudio(audio);
        final url = pick.url.toString();
        if (!await _serves(url)) {
          mlog('resolve', 'client "$name" url not playable id=$videoId — next');
          continue;
        }
        if (idx != _preferred) {
          mlog('resolve', 'client → "$name" for $videoId');
          _preferred = idx;
        }
        mlog('resolve', 'audio ok id=$videoId via "$name" ${pick.container.name} ${pick.bitrate}');
        return url;
      } catch (e) {
        mlog('resolve', 'client "$name" failed id=$videoId: ${e.toString().split("\n").first}');
      }
    }
    mlog('resolve', 'no client produced a playable url id=$videoId → skip');
    return null;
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

  /// True if [url] actually returns media bytes to this device (200/206 to a
  /// one-byte range request) — filters out URLs that will 403 in the player.
  Future<bool> _serves(String url) async {
    try {
      final res = await http
          .get(Uri.parse(url), headers: {'range': 'bytes=0-1'})
          .timeout(const Duration(seconds: 8));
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
