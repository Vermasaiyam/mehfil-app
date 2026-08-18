import 'dart:io';

import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/track.dart';

/// Turns links, ids and song names into playable audio — entirely on-device.
///
/// This is the piece that a phone browser cannot do and that the website needed
/// a server (cobalt) for: it reads YouTube's stream manifest and returns a
/// direct audio URL. Because it runs on the user's own device with their own
/// connection, there is no server to host, no bandwidth to pay for, and no
/// shared IP to get blocked.
class Resolver {
  final YoutubeExplode _yt = YoutubeExplode();

  /// A direct, playable audio-only stream URL for a video id. Highest-bitrate
  /// audio, which for music is what matters; video tracks are never fetched.
  Future<String?> audioUrl(String videoId) async {
    try {
      final manifest = await _yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [YoutubeApiClient.androidVr, YoutubeApiClient.ios],
      );
      final audio = manifest.audioOnly;
      if (audio.isEmpty) return null;
      // iOS ONLY: prefer mp4/AAC. iOS's AVPlayer can't decode opus/webm, so the
      // highest-bitrate pick (usually opus) sits stuck at 0:00 on iPhone. On
      // Android, ExoPlayer plays webm fine, so keep the original highest-bitrate
      // pick there — forcing mp4 changed which stream Android used and could pick
      // one that fails.
      if (Platform.isIOS) {
        final mp4 = audio.where((s) => s.container == StreamContainer.mp4).toList();
        if (mp4.isNotEmpty) return mp4.sortByBitrate().last.url.toString();
      }
      return audio.sortByBitrate().last.url.toString();
    } catch (_) {
      // Region block, takedown, or a manifest shape change — the caller treats
      // a null as "skip this track", exactly like the website does.
      return null;
    }
  }

  /// A direct, playable VIDEO+audio (muxed) stream URL, for Theater mode. Muxed
  /// streams top out around 720p — plenty for a phone, and a single URL a plain
  /// video player can take. Null if none (then Theater falls back to audio).
  Future<String?> muxedUrl(String videoId) async {
    try {
      final manifest = await _yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [YoutubeApiClient.androidVr, YoutubeApiClient.ios],
      );
      final muxed = manifest.muxed.sortByVideoQuality();
      if (muxed.isEmpty) return null;
      return muxed.first.url.toString();
    } catch (_) {
      return null;
    }
  }

  /// Best matching video id for a song name. Null when nothing was found.
  Future<String?> searchId(String query) async {
    try {
      final results = await _yt.search.search(query);
      if (results.isEmpty) return null;
      return results.first.id.value;
    } catch (_) {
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
      final manifest = await _yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [YoutubeApiClient.androidVr, YoutubeApiClient.ios],
      );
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
