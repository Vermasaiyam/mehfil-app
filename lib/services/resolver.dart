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
      // Prefer mp4/AAC. iOS's AVPlayer (just_audio's iOS engine) cannot decode
      // opus/webm, which is exactly what the highest-bitrate audio-only stream
      // usually is — so the plain "loudest" pick sits stuck at 0:00 on iPhone.
      // mp4 plays on both iOS and Android; fall back to anything if there's no mp4.
      final mp4 = audio.where((s) => s.container == StreamContainer.mp4).toList();
      final pick = (mp4.isEmpty ? audio.toList() : mp4).sortByBitrate();
      return pick.last.url.toString();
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

  void dispose() => _yt.close();
}
