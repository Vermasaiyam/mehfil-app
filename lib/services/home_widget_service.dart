import 'dart:convert';
import 'dart:io';

import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'audio_handler.dart';
import 'library_service.dart';
import '../state/player_controller.dart';

/// Pushes what's playing to the home-screen widget: album art, title, artist and
/// the play state (the widget draws play/pause · prev · next controls that drive
/// the same media session). Tapping the art/text opens the app.
///
/// Fail-silent and de-duped: it only writes when the song, art or play state
/// actually changes, so the frequent playback ticks don't hammer the widget, and
/// the (heavier) art download only runs when the cover URL changes.
class HomeWidgetService {
  static const _androidName = 'MehfilWidgetProvider';
  static const _iOSName = 'MehfilWidget';

  String? _last;
  String? _lastArtUrl;

  Future<void> updateFrom(MehfilAudioHandler handler) async {
    final t = handler.current;
    final title = t?.title ?? 'Nothing playing';
    final artist = t?.artist ?? '';
    final playing = handler.player.playing;
    final liked = handler.isCurrentLiked?.call() ?? false;
    final artUrl = t?.thumbnail ?? '';
    final key = '$title|$artist|$playing|$liked';
    if (key == _last && artUrl == _lastArtUrl) return;
    _last = key;
    try {
      await HomeWidget.saveWidgetData<String>('title', title);
      await HomeWidget.saveWidgetData<String>('artist', artist);
      await HomeWidget.saveWidgetData<bool>('playing', playing);
      await HomeWidget.saveWidgetData<bool>('liked', liked);
      // Re-fetch the cover only when it actually changed (not on play/pause).
      if (artUrl != _lastArtUrl) {
        _lastArtUrl = artUrl;
        await HomeWidget.saveWidgetData<String>('artPath', await _downloadArt(artUrl) ?? '');
      }
      await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
    } catch (_) {/* the widget is a bonus — never let it affect playback */}
  }

  /// Download the cover to a file the widget's Android provider can decode.
  /// Best-effort — a failure just leaves the app icon as the art.
  Future<String?> _downloadArt(String url) async {
    if (url.isEmpty || !url.startsWith('http')) return null;
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/widget_art.jpg');
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  // ── Playlists widget (a scrollable list of the library) ───────────────────
  static const _playlistsAndroidName = 'MehfilPlaylistsProvider';
  static const _playlistsIOSName = 'MehfilPlaylists';
  String? _lastPlaylistsSig;
  // Cover file per URL, so an unchanged library doesn't re-download every cover.
  final Map<String, String> _artFiles = {};

  /// Push the library to the playlists widget: Liked Songs first, then Mixes,
  /// then the rest — each with a cover and the id its tap should play. De-duped
  /// by a signature so it only writes (and downloads covers) when the library
  /// actually changes. Fail-silent, like the now-playing widget.
  Future<void> updatePlaylists(PlayerController c) async {
    try {
      final ordered = <SavedList>[];
      final mixes = c.savedLists.where((l) => l.id == PlayerController.mixesId);
      final rest = c.savedLists.where((l) => l.id != PlayerController.mixesId);
      ordered
        ..addAll(mixes)
        ..addAll(rest);

      final rows = <Map<String, String>>[];
      // Liked Songs on top, only when there are any (else the row plays nothing).
      if (c.likedCount > 0) {
        rows.add({'title': 'Liked Songs', 'target': PlayerController.likedId, 'kind': 'liked', 'art': ''});
      }
      for (final l in ordered) {
        rows.add({
          'title': l.label,
          'target': l.id,
          'kind': l.id == PlayerController.mixesId ? 'mixes' : 'list',
          'art': l.artUrl ?? '',
        });
      }

      final sig = rows.map((r) => '${r['target']}|${r['title']}|${r['art']}').join(';');
      if (sig == _lastPlaylistsSig) return;
      _lastPlaylistsSig = sig;

      for (final r in rows) {
        r['artPath'] = await _cachedArt(r['art'] ?? '') ?? '';
        r.remove('art'); // the widget reads artPath, not the URL
      }
      await HomeWidget.saveWidgetData<String>('playlists', jsonEncode(rows));
      await HomeWidget.updateWidget(
          androidName: _playlistsAndroidName, iOSName: _playlistsIOSName);
    } catch (_) {/* the widget is a bonus — never let it affect the app */}
  }

  /// A cover downloaded to a file the widget's list factory can decode, cached
  /// by URL so an unchanged library costs no downloads. Null when there's no
  /// usable cover (the row then shows its kind icon).
  Future<String?> _cachedArt(String url) async {
    if (url.isEmpty || !url.startsWith('http')) return null;
    final hit = _artFiles[url];
    if (hit != null && await File(hit).exists()) return hit;
    try {
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/widget_pl_${url.hashCode.toUnsigned(32)}.jpg');
      await file.writeAsBytes(res.bodyBytes, flush: true);
      _artFiles[url] = file.path;
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
