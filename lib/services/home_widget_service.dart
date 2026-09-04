import 'dart:io';

import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'audio_handler.dart';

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
}
