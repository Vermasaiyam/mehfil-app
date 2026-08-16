import 'package:flutter/foundation.dart';

import '../models/track.dart';
import '../services/api_client.dart';
import '../services/audio_handler.dart';
import '../services/resolver.dart';

/// The bridge between the UI and the audio service.
///
/// It parses whatever the listener pasted (a YouTube link, a video id, a
/// playlist link, or a plain search) into a queue, hands it to the handler, and
/// exposes the handler's streams to the widgets. Importing from Spotify / Apple
/// Music / JioSaavn / Gaana / Deezer reuses the website's backend and is added
/// in a later phase (see docs/ROADMAP.md); this phase covers YouTube and
/// search, which is what proves background playback end to end.
class PlayerController extends ChangeNotifier {
  PlayerController(this.handler);

  final MehfilAudioHandler handler;
  final Resolver _resolver = Resolver();
  final ApiClient _api = ApiClient();

  bool loading = false;
  String? error;

  List<Track> get tracks => handler.tracks;
  int get currentIndex => handler.currentIndex;
  Track? get current => handler.current;

  /// Accepts a pasted link or a search phrase and starts playing.
  Future<void> open(String input) async {
    final text = input.trim();
    if (text.isEmpty) return;
    loading = true;
    error = null;
    notifyListeners();

    try {
      // A Spotify / Apple Music / JioSaavn / Gaana / Deezer link → read the
      // song list from the backend, then match each to YouTube as it plays.
      if (_isImportLink(text)) {
        final list = await _api.import(text);
        if (list.isEmpty) {
          error = 'That list came back empty. It may be private.';
        } else {
          await handler.setQueue(list);
        }
        return;
      }

      final playlistId = _playlistId(text);
      if (playlistId != null) {
        final list = await _resolver.playlistTracks(playlistId);
        if (list.isEmpty) {
          error = 'That playlist could not be opened. It may be private.';
        } else {
          await handler.setQueue(list);
        }
        return;
      }

      final videoId = _videoId(text);
      if (videoId != null) {
        final track = await _resolver.videoTrack(videoId);
        if (track == null) {
          error = 'That video could not be opened.';
        } else {
          await handler.setQueue([track]);
        }
        return;
      }

      // Plain words → search and play the best match.
      final id = await _resolver.searchId(text);
      if (id == null) {
        error = 'Nothing was found for that. Try a different search.';
        return;
      }
      final track = await _resolver.videoTrack(id) ??
          Track(videoId: id, title: text);
      await handler.setQueue([track]);
    } on ImportException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Something went wrong opening that. Please try again.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> playAt(int index) => handler.playAt(index);
  Future<void> toggle() =>
      handler.player.playing ? handler.pause() : handler.play();
  Future<void> next() => handler.skipToNext();
  Future<void> prev() => handler.skipToPrevious();
  Future<void> seek(Duration to) => handler.seek(to);

  // ── input parsing (mirrors the website's lib/yt parsing) ───────────────────

  static final _idRe = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static final _listRe = RegExp(r'[?&]list=([A-Za-z0-9_-]+)');
  static final _vRe = RegExp(r'[?&]v=([A-Za-z0-9_-]{11})');
  static final _shortRe = RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})');
  static final _shortsRe = RegExp(r'/shorts/([A-Za-z0-9_-]{11})');

  static final _importHostRe = RegExp(
    r'(^|\.)(spotify\.com|music\.apple\.com|jiosaavn\.com|gaana\.com|deezer\.com)',
    caseSensitive: false,
  );

  bool _isImportLink(String s) =>
      s.startsWith('spotify:') || _importHostRe.hasMatch(s);

  String? _playlistId(String s) {
    // A watch URL that also carries &list= is treated as a video (plays that
    // one); a bare list= link opens the playlist.
    if (_vRe.hasMatch(s)) return null;
    final m = _listRe.firstMatch(s);
    final id = m?.group(1);
    // Radio/mix ids (RD…) have no scrapable playlist page here — skip for now.
    if (id != null && !id.startsWith('RD')) return id;
    return null;
  }

  String? _videoId(String s) {
    if (_idRe.hasMatch(s)) return s;
    for (final re in [_vRe, _shortRe, _shortsRe]) {
      final m = re.firstMatch(s);
      if (m != null) return m.group(1);
    }
    return null;
  }

  @override
  void dispose() {
    _resolver.dispose();
    super.dispose();
  }
}
