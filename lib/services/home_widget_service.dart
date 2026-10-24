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
  String? _lastQueueSig;

  /// Set once [pushGone] has run: there is no media session left. The stream
  /// listener behind us can still emit a state or two on the way down, and
  /// those must not advertise a session that has gone — so this outlasts them.
  /// Lifted if something is genuinely playing again, since Android does not
  /// promise the process actually dies after the task is removed.
  bool _gone = false;

  /// [force] pushes even when nothing changed, and [alive] says whether a media
  /// session is still there to receive the widget's buttons. Both are for the
  /// last push of all — see [pushGone].
  Future<void> updateFrom(MehfilAudioHandler handler,
      {bool force = false, bool alive = true}) async {
    final t = handler.current;
    final title = t?.title ?? 'Nothing playing';
    final artist = t?.artist ?? '';
    // The TRUE play state — the same one the notification/lock screen show. Not
    // handler.player.playing: in Theater (video-only songs) the audio engine is
    // paused while the video carries the sound, and while a tap is still
    // resolving; both would leave the widget stuck on the PLAY icon mid-song.
    final playing = handler.playbackState.value.playing;
    final liked = handler.isCurrentLiked?.call() ?? false;
    final artUrl = t?.thumbnail ?? '';
    // The upcoming songs (absolute queue index + cover) for the "up next" strip.
    final upcoming = _upcoming(handler);
    final queueSig = upcoming.map((e) => '${e.key}:${e.value}').join(',');
    if (_gone && playing) _gone = false; // a session is back
    final live = alive && !_gone;
    final key = '$title|$artist|$playing|$liked|$queueSig|$live';
    if (!force && key == _last && artUrl == _lastArtUrl) return;
    _last = key;
    try {
      await HomeWidget.saveWidgetData<bool>('alive', live);
      await HomeWidget.saveWidgetData<String>('title', title);
      await HomeWidget.saveWidgetData<String>('artist', artist);
      await HomeWidget.saveWidgetData<bool>('playing', playing);
      await HomeWidget.saveWidgetData<bool>('liked', liked);
      // A real track owns the widget now — clear the idle "suggestion" mode so
      // its play button controls playback again (not "play a suggestion").
      await HomeWidget.saveWidgetData<bool>('suggest', false);
      // Push the play/pause + text NOW so the button flips instantly — on a slow
      // link the cover download below can take seconds, and the widget must not
      // wait on it to show the right state.
      await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
      // Re-fetch the cover only when it actually changed (not on play/pause),
      // then repaint with it.
      if (artUrl != _lastArtUrl) {
        _lastArtUrl = artUrl;
        final path = await _cachedArt(artUrl) ?? '';
        // A newer song started while this cover downloaded — that push owns the
        // art now, and writing this one would leave the widget on the old cover.
        if (artUrl == _lastArtUrl) {
          await HomeWidget.saveWidgetData<String>('artPath', path);
          await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
        }
      }
      // The "up next" strip — only when the upcoming songs changed (covers are
      // cached per-URL, so this rarely downloads).
      if (queueSig != _lastQueueSig) {
        _lastQueueSig = queueSig;
        final items = <Map<String, dynamic>>[];
        for (final e in upcoming) {
          final p = await _cachedArt(e.value);
          // Keep the song's absolute index with its cover, so a tap plays it.
          if (p != null) items.add({'art': p, 'i': e.key});
        }
        await HomeWidget.saveWidgetData<String>('queueArt', jsonEncode(items));
        await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
      }
    } catch (_) {/* the widget is a bonus — never let it affect playback */}
  }

  /// The upcoming songs (up to six) as (absolute queue index → cover URL) — what
  /// the widget's "up next" strip draws, each tappable to play that exact song.
  /// Songs with no cover are skipped, but every kept entry carries its real index
  /// so the tap target never drifts. Empty when nothing is queued after the
  /// current song.
  List<MapEntry<int, String>> _upcoming(MehfilAudioHandler handler) {
    final all = handler.tracks;
    final cur = handler.currentIndex;
    final out = <MapEntry<int, String>>[];
    for (var i = cur + 1; i < all.length && out.length < 6; i++) {
      final art = all[i].thumbnail;
      if (art.isNotEmpty) out.add(MapEntry(i, art));
    }
    return out;
  }

  /// THE LAST PUSH, AND THE ONE THAT USED TO BE LOST.
  ///
  /// Swiping the app out of recents stops playback, and the widget heard about
  /// it the same way as any other change: through a stream listener nobody
  /// awaits. The process died mid-write, so the widget kept the last state it
  /// had been told — a pause button over a song that had stopped — until
  /// something else happened to play.
  ///
  /// This is that push, awaited by the handler before it lets the service go,
  /// forced past the de-dupe (the listener may already have claimed the same
  /// key without finishing its writes), and carrying `alive: false`: there is
  /// no media session left for a transport button to reach, so the widget
  /// switches its play button to opening the app instead of sending a key into
  /// nothing.
  Future<void> pushGone(MehfilAudioHandler handler) async {
    _gone = true;
    await updateFrom(handler, force: true, alive: false);
    // The playlists widget marks the row that is playing, and it reads the same
    // flag — but it is a different provider, so it has to be told to redraw or
    // it keeps a gold "playing" glyph on a list that stopped.
    try {
      await HomeWidget.updateWidget(
          androidName: _playlistsAndroidName, iOSName: _playlistsIOSName);
    } catch (_) {/* a widget must never hold up a shutdown */}
  }

  /// When nothing is playing, offer the top "On Repeat" recommendation on the
  /// now-playing widget — its play button starts it — instead of a dead-end
  /// "Nothing playing". De-duped by the suggested song, and skipped the moment a
  /// real track is cued (updateFrom then owns the widget). Fail-silent.
  Future<void> updateIdleSuggestion(PlayerController c) async {
    if (c.handler.current != null) return; // something is cued — updateFrom owns it
    try {
      final recs = await c.recommended();
      if (recs.isEmpty) return; // nothing to suggest — leave the plain idle state
      final r = recs.first;
      final title = r.title ?? 'Tap to play';
      final artist = r.artist ?? 'Suggested for you';
      final artUrl = r.art ?? '';
      final key = 'suggest|$title|$artist';
      if (key == _last) return;
      _last = key;
      await HomeWidget.saveWidgetData<String>('title', title);
      await HomeWidget.saveWidgetData<String>('artist', artist);
      await HomeWidget.saveWidgetData<bool>('playing', false);
      await HomeWidget.saveWidgetData<bool>('liked', false);
      // suggest=true tells the provider to make the play button START this
      // recommendation (a widget-launch the app handles), not send a media key.
      await HomeWidget.saveWidgetData<bool>('suggest', true);
      await HomeWidget.saveWidgetData<bool>('alive', true);
      // Nothing is queued in the idle state — clear any leftover "up next" strip.
      _lastQueueSig = '';
      await HomeWidget.saveWidgetData<String>('queueArt', '[]');
      await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
      if (artUrl != _lastArtUrl) {
        _lastArtUrl = artUrl;
        final path = await _cachedArt(artUrl) ?? '';
        if (artUrl != _lastArtUrl) return; // a real song started meanwhile
        await HomeWidget.saveWidgetData<String>('artPath', path);
        await HomeWidget.updateWidget(androidName: _androidName, iOSName: _iOSName);
      }
    } catch (_) {/* the widget is a bonus — never let it affect the app */}
  }

  // ── Playlists widget (a scrollable list of the library) ───────────────────
  static const _playlistsAndroidName = 'MehfilPlaylistsProvider';
  static const _playlistsIOSName = 'MehfilPlaylists';
  String? _lastPlaylistsSig;
  // The library part of the signature (titles/covers) alone, so a play/pause —
  // which changes only a row's state — doesn't trigger cover re-resolution.
  String? _lastLibrarySig;
  // The resolved cover path per row target, reused across play/pause pushes.
  final Map<String, String> _artPathByTarget = {};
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

      // Which list is playing right now, and whether it's actually sounding — so
      // its row shows a "playing" glyph instead of the play triangle, in step
      // with the now-playing widget. Uses the true (video-aware) play state.
      final nowId = c.currentListId;
      final nowPlaying = c.handler.playbackState.value.playing;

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
          // A list's own cover, else its first song's thumbnail — so Mixes and
          // playlists show art instead of a bare kind icon.
          'art': (l.artUrl != null && l.artUrl!.isNotEmpty) ? l.artUrl! : _firstCover(l),
        });
      }
      for (final r in rows) {
        r['state'] = (r['target'] == nowId && nowPlaying) ? 'playing' : '';
      }

      // Two signatures: the library one gates the (heavier) cover work, the full
      // one — which also carries each row's play state — gates the push. So a
      // play/pause re-marks the active row without re-resolving every cover.
      final librarySig = rows.map((r) => '${r['target']}|${r['title']}|${r['art']}').join(';');
      final fullSig = '$librarySig#${rows.map((r) => r['state']).join(',')}';
      if (fullSig == _lastPlaylistsSig) return;
      final libraryChanged = librarySig != _lastLibrarySig;
      _lastPlaylistsSig = fullSig;
      _lastLibrarySig = librarySig;

      for (final r in rows) {
        // Reuse the resolved cover path when only the play state changed.
        r['artPath'] = libraryChanged
            ? (await _cachedArt(r['art'] ?? '') ?? '')
            : (_artPathByTarget[r['target']] ?? '');
        _artPathByTarget[r['target'] ?? ''] = r['artPath'] ?? '';
        r.remove('art'); // the widget reads artPath, not the URL
      }
      await HomeWidget.saveWidgetData<String>('playlists', jsonEncode(rows));
      await HomeWidget.updateWidget(
          androidName: _playlistsAndroidName, iOSName: _playlistsIOSName);
    } catch (_) {/* the widget is a bonus — never let it affect the app */}
  }

  /// The first song's thumbnail — the fallback cover for a list with no art of
  /// its own (Mixes, freshly built playlists). Empty when the list has no songs.
  String _firstCover(SavedList l) => l.tracks.isNotEmpty ? l.tracks.first.thumbnail : '';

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
      // Bounded: the now-playing cover goes through here too, so one file per
      // song would otherwise pile up for as long as the app is installed.
      while (_artFiles.length > 60) {
        final gone = _artFiles.remove(_artFiles.keys.first);
        if (gone != null) {
          try {
            await File(gone).delete();
          } catch (_) {/* already gone */}
        }
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
