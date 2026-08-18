import 'package:home_widget/home_widget.dart';

import 'audio_handler.dart';

/// Pushes what's playing to the home-screen widget. Text-only (title + artist +
/// a playing dot) so it needs no bitmap plumbing; tapping it opens the app.
///
/// Fail-silent and de-duped: it only writes when the song or play state actually
/// changes, so the frequent playback ticks don't hammer the widget.
class HomeWidgetService {
  static const _androidName = 'MehfilWidgetProvider';
  static const _iOSName = 'MehfilWidget';

  String? _last;

  Future<void> updateFrom(MehfilAudioHandler handler) async {
    final t = handler.current;
    final title = t?.title ?? 'Nothing playing';
    final artist = t?.artist ?? '';
    final playing = handler.player.playing;
    final key = '$title|$artist|$playing';
    if (key == _last) return;
    _last = key;
    try {
      await HomeWidget.saveWidgetData<String>('title', title);
      await HomeWidget.saveWidgetData<String>('artist', artist);
      await HomeWidget.saveWidgetData<bool>('playing', playing);
      await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
    } catch (_) {/* the widget is a bonus — never let it affect playback */}
  }
}
