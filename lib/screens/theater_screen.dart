import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../main.dart';
import '../nav.dart';
import '../services/blocklist_service.dart';
import '../services/audio_handler.dart' show RepeatMode;
import '../services/debug_log.dart';
import '../state/player_controller.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/seek_overlay.dart';
import 'player_screen.dart' show SpeedSheet;
import 'playlist_share_sheet.dart' show showSongShareSheet, songSharePanel;
import 'queue_sheet.dart';

/// A video-only song keeps playing in the mini bar after you leave the full
/// Theater — the website's persistent mini player. Theater hands its live
/// controller here on minimize (attach) and takes it back on reopen (reclaim);
/// [MiniBar] renders whatever is held. Only one at a time. All the cross-song
/// cleanup funnels through ONE place — the handler's playAt calls
/// [MehfilAudioHandler.onExitMiniVideo] (wired to [clear]) whenever playback
/// moves off this song — so video mode can never linger onto an audio track.
class MiniVideo {
  final ValueNotifier<VideoPlayerController?> notifier =
      ValueNotifier<VideoPlayerController?>(null);
  VoidCallback? _tick;
  int _lastSec = -1;
  bool _ending = false;

  VideoPlayerController? get controller => notifier.value;

  /// Keep [v] playing in the mini bar. Drives the media session from the video's
  /// clock, routes the handler's interruption/seek to this video (it carries the
  /// sound now), and advances the queue when the clip ends.
  void attach(VideoPlayerController v) {
    if (notifier.value != null && notifier.value != v) _teardown();
    _lastSec = -1;
    _ending = false;
    notifier.value = v;
    audioHandler.videoMinimized = true;
    audioHandler.isVideoPlaying = () => v.value.isPlaying;
    audioHandler.onVideoSeek = (pos) async {
      if (!v.value.isInitialized) return;
      await v.seekTo(pos);
      audioHandler.updateVideoProgress(pos);
    };
    audioHandler.onInterruption = (resume) {
      if (!v.value.isInitialized) return;
      resume ? v.play() : v.pause();
      audioHandler.updateVideoProgress(v.value.position);
    };
    _tick = () {
      if (!v.value.isInitialized) return;
      final sec = v.value.position.inSeconds;
      if (sec != _lastSec) {
        _lastSec = sec;
        audioHandler.updateVideoProgress(v.value.position, duration: v.value.duration);
      }
      final d = v.value.duration;
      if (d > Duration.zero &&
          v.value.position >= d - const Duration(milliseconds: 400) &&
          !v.value.isPlaying &&
          !_ending) {
        // Repeat-One replays the SAME clip (the audio engine's repeat-one branch
        // is skipped in video mode), matching Theater's own _onTick — without
        // this a watched song on Repeat-One wrongly advanced.
        if (audioHandler.repeat == RepeatMode.one) {
          v.seekTo(Duration.zero);
          v.play();
        } else {
          _ending = true;
          // Moving to the next song tears this down via playAt -> onExitMiniVideo.
          audioHandler.skipToNext();
        }
      }
    };
    v.addListener(_tick!);
    audioHandler.refreshMediaState();
  }

  /// Theater reopened — hand the controller back (still playing). The mini
  /// ticker is removed so Theater drives it; the notifier clears so the mini bar
  /// stops rendering it. videoMinimized goes false — Theater owns it now.
  VideoPlayerController? reclaim() {
    final v = notifier.value;
    if (v != null && _tick != null) v.removeListener(_tick!);
    _tick = null;
    audioHandler.videoMinimized = false;
    notifier.value = null;
    return v;
  }

  /// Nothing will reclaim it (playback moved on, or the queue was cleared) —
  /// dispose and clear the hooks so the handler reads the audio engine again.
  /// Safe when nothing is held.
  void clear() => _teardown();

  void _teardown() {
    final v = notifier.value;
    if (v != null && _tick != null) v.removeListener(_tick!);
    _tick = null;
    notifier.value = null;
    audioHandler.isVideoPlaying = null;
    audioHandler.onVideoSeek = null;
    audioHandler.onInterruption = null;
    v?.dispose();
  }
}

/// The single mini-bar video holder.
final miniVideo = MiniVideo();

/// Theater — the website's "Watch video". The same song, as video, playing in
/// the app. Audio-only background is untouched: entering here pauses the audio
/// engine and the video carries the sound; leaving hands playback straight back
/// to audio at the same second, so background keeps working the moment you go.
class TheaterScreen extends StatefulWidget {
  const TheaterScreen({super.key});

  static Route<void> route() => MaterialPageRoute(
      settings: const RouteSettings(name: 'theater'),
      builder: (_) => const TheaterScreen());

  @override
  State<TheaterScreen> createState() => _TheaterScreenState();
}

class _TheaterScreenState extends State<TheaterScreen> with WidgetsBindingObserver {
  VideoPlayerController? _video;
  StreamSubscription<MediaItem?>? _trackSub;
  String? _currentId;
  bool _loading = true;
  bool _fullscreen = false;
  bool _exiting = false;
  bool _resumePlaying = true;
  /// The video was handed to the mini-bar holder on minimize, so dispose() must
  /// not tear it (or the handler's video hooks) down — the mini bar owns it now.
  bool _handedOff = false;
  /// An interruption (e.g. headphones unplugged) that arrived while a video was
  /// still loading, so onInterruption couldn't reach it — honoured by _load so
  /// the freshly-loaded video doesn't start playing out the speaker.
  bool _pausePending = false;
  /// Video-quality variants for the current song (best first) and the label the
  /// listener picked. The choice is remembered across songs; when a song lacks
  /// that exact label it falls back to the highest it does have.
  List<({String label, String url})> _variants = const [];
  String? _quality;
  /// Whether the floating chrome (title + transport) shows over a fullscreen
  /// video. A tap toggles it — the way every full-screen player, and the
  /// website's own immersive mode, work. A tap must NOT collapse fullscreen;
  /// that reads as the video exiting on you. Exit is the explicit button.
  bool _chrome = true;
  // Auto-hide the fullscreen chrome after a few idle seconds, like YouTube — the
  // picture goes edge-to-edge and a tap brings the controls back.
  Timer? _chromeTimer;
  // Fullscreen "zoom to fill": crop the letterbox so the video fills the screen,
  // like YouTube's landscape pinch-zoom. Off by default (fit / letterboxed).
  bool _zoomFill = false;

  /// Fullscreen's right-hand panel (the share card) — YouTube's landscape
  /// pattern: the picture slides left to make room, the panel slides in from
  /// the right. [_panelOpen] drives both animations; [_panelChild] is kept
  /// until the slide-out has finished so it doesn't vanish mid-motion.
  bool _panelOpen = false;
  Widget? _panelChild;
  static const _panelSlide = Duration(milliseconds: 280);

  void _openPanel(Widget child) {
    setState(() {
      _panelChild = child;
      _panelOpen = true;
    });
  }

  void _closePanel() {
    if (!_panelOpen) return;
    setState(() => _panelOpen = false);
  }

  /// How wide the panel is on this screen: a good third, never wider than a
  /// phone's own portrait width, so the video keeps most of the screen.
  double _panelWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * 0.4).clamp(280.0, 400.0);

  PlayerController get _c => context.read<PlayerController>();

  /// Show the fullscreen chrome and arm its auto-hide; call on any interaction
  /// so the controls linger while the listener is using them.
  void _showChrome() {
    _chromeTimer?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _chromeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _fullscreen) setState(() => _chrome = false);
    });
  }

  /// A tap on the film: hide the chrome if it's showing, else show it (and let
  /// it auto-hide). Matches YouTube's tap-to-toggle.
  void _tapChrome() {
    if (_chrome) {
      _chromeTimer?.cancel();
      setState(() => _chrome = false);
    } else {
      _showChrome();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Theater is a full-screen takeover with its OWN sound, pushed as a route
    // on top of whatever's showing — including Spotlight, which keeps its
    // active reel "active" the whole time (tab index doesn't change for a
    // pushed route). Same shared flag the corner ad's modal uses; deferred a
    // frame since this runs mid-build of the pushed route.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) adsService.backgroundVideoSuspended = true;
    });
    _currentId = _mediaKey(_c.current);
    // THE VIDEO IS A SECOND WAY TO PLAY, AND IT HAD NO BLOCK GUARD. Every
    // refusal lived on the audio engine (playableNow, playAt, play), so a
    // blocked song that could not make a sound still PLAYED HERE, picture and
    // all — found on a phone, with the queue showing the same song greyed and
    // marked ⊘ behind it. Both ways in are covered: this listener catches a
    // block that lands while somebody is watching, and the check in
    // `_leaveIfBlockedNow` runs for the song that is on screen right now.
    BlocklistService.instance.revision.addListener(_leaveIfBlockedNow);
    // Reopening a video that was playing MINIMIZED in the mini bar: take that
    // live controller back (still playing, at its spot) instead of building a
    // fresh one. Video mode is already on, so we do NOT re-enter it (that would
    // pause the very video we're adopting).
    final adopted = miniVideo.reclaim();
    // While the video carries the sound, IT is what a phone call or another app
    // has to stop — the handler owns that decision for both players, so tell it
    // how to reach this video and how to see whether it is playing.
    // `?? (_loading && _resumePlaying)` — NOT `?? false`.
    //
    // `_video` is null for the whole of a load: a variant resolve over the
    // network, then `initialize()`, which is bounded only by a 12s timeout. A
    // bare false meant the notification said PAUSED at 0:00, with the timeline
    // stopped, for every second of that — and a video-only song comes STRAIGHT
    // here, so that was its whole opening. Answering with the intent is what
    // the audio engine's own broadcast has always done while it loads.
    audioHandler.isVideoPlaying =
        () => _video?.value.isPlaying ?? (_loading && _resumePlaying);
    audioHandler.onInterruption = (resume) {
      final v = _video;
      if (v == null || !v.value.isInitialized) {
        // No video to act on yet (still loading) — remember a pause so _load
        // doesn't start it playing when it finishes.
        _pausePending = !resume;
        return;
      }
      if (resume) {
        v.play();
      } else {
        v.pause();
      }
      audioHandler.updateVideoProgress(v.value.position); // sync the lock-screen icon
      if (mounted) setState(() {}); // the play/pause button follows
    };
    // A lock-screen / Bluetooth seek moves the VIDEO (the audio engine is cued
    // and silent here), so the scrubber controls what's actually playing.
    audioHandler.onVideoSeek = (pos) async {
      final v = _video;
      if (v == null || !v.value.isInitialized) return;
      await v.seekTo(pos);
      audioHandler.updateVideoProgress(pos);
      if (mounted) setState(() {});
    };
    if (adopted != null && adopted.value.isInitialized) {
      // Adopt the minimized video as-is — still playing, at its position.
      _video = adopted;
      _loading = false;
      _resumePlaying = adopted.value.isPlaying;
      adopted.addListener(_onTick);
      unawaited(_loadVariantsOnly()); // repopulate the quality menu
      audioHandler.refreshMediaState();
    } else {
      // Fresh open — switching into video mode is an intent to WATCH, so the
      // video just plays, no extra tap. (It used to only auto-play a video-only
      // or already-playing song; a paused song opened here stayed paused and
      // made the listener press play.)
      _resumePlaying = true;
      final startAt = audioHandler.player.position;
      _c.enterVideoMode(); // pause the audio engine; the video carries the sound
      _load(startAt, play: _resumePlaying);
    }
    // Follow prev/next (and auto-advance): reload when the track changes. Key off
    // the MediaItem's own id (videoId OR searchQuery — always present), NOT the
    // track's videoId, which is null for JioSaavn/imported songs until resolved:
    // that null made next/prev change the heading while the video and its
    // timeline stayed on the old song until you left to audio.
    // A song that is already blocked when this opens (the automatic
    // audio-unavailable switch can land on one) never gets to start.
    _leaveIfBlockedNow();
    _trackSub = audioHandler.mediaItem.listen((item) {
      final id = item?.id;
      if (id == null || id == _currentId) return;
      // Don't start a second load over one already running (fast double-Next):
      // that stranded the video on an intermediate song while the title showed
      // the newest. _load's tail reconciles to whatever is current when it ends.
      if (!_loading) _load(Duration.zero);
    });
  }

  /// A song's stable MediaItem id — the same one [MehfilAudioHandler] publishes.
  static String? _mediaKey(track) =>
      track == null ? null : (track.videoId ?? track.searchQuery) as String?;

  /// LEAVING THE APP ON A VIDEO, WHICH CANNOT FOLLOW YOU.
  ///
  /// `video_player` stops the moment the app goes behind — it is not the media
  /// service, and nothing keeps it alive with the screen off. Staying here is
  /// therefore silence until you come back.
  ///
  /// So going behind leaves theater, which hands the sound to the audio engine
  /// at the exact second the video reached. That engine IS the media service,
  /// so the song simply carries on, lock screen controls and all — the same
  /// hand-off the website does when its page is hidden.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(_exit());
    }
  }

  Future<void> _load(Duration at, {bool play = true}) async {
    setState(() => _loading = true);
    final old = _video;
    _video = null;
    await old?.dispose();
    if (!mounted) return;

    // The song this load is FOR. If the queue advances again while we resolve
    // and initialise (a fast double-Next), the video we build is already stale —
    // the tail below reloads to whatever is current by then.
    final loadingKey = _mediaKey(_c.current);
    final variants = await _c.currentVideoVariants();
    if (!mounted) return;
    if (variants.isEmpty) {
      await _failIntoAudio();
      return;
    }
    // Honour the remembered quality if this song has it, else the best on offer.
    final chosen = variants.firstWhere((x) => x.label == _quality,
        orElse: () => variants.first);
    // ONLY for a video-only song: it's kept alive in the mini bar (see MiniVideo)
    // when you leave Theater, and this keeps its AUDIO playing behind a locked
    // screen / switched app instead of going silent — the media session (wired in
    // MiniVideo.attach) still shows and controls it. A NORMAL song watched here
    // must keep it OFF: on leaving, its audio engine resumes and the video is
    // disposed, so background playback of the video would briefly double the
    // sound. Gated on audioUnplayable so only the video-only case is affected.
    final videoOnly = _c.current?.audioUnplayable ?? false;
    final v = VideoPlayerController.networkUrl(
      Uri.parse(chosen.url),
      videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: videoOnly),
    );
    try {
      // Bounded: a video URL that connects but never finishes initialising used
      // to hang the loading spinner forever (neither plays nor skips). Time it out
      // so a dead/stuck video falls into _failIntoAudio (→ skip or audio) instead.
      await v.initialize().timeout(const Duration(seconds: 12));
      if (!mounted) {
        await v.dispose();
        return;
      }
      await v.seekTo(at);
      // Play only if the song was playing (a paused song opened in Theater, or a
      // quality switch while paused, must stay paused), and not if an interruption
      // (headphones unplugged) landed while this was still loading.
      final shouldPlay = play && !_pausePending;
      _pausePending = false;
      if (shouldPlay) {
        // Re-arm the focus-handoff swallow: this play() re-grabs audio focus and
        // re-emits the handoff the handler must ignore, on every (re)load — not
        // just the first when entering Theater.
        audioHandler.armVideoHandoff();
        await v.play();
      }
      // Honour the speed the listener chose in the player — the video ignored
      // it before, playing at 1x however fast the audio was set to go.
      await v.setPlaybackSpeed(_c.speed);
      if (!mounted) {
        await v.dispose();
        return;
      }
      v.addListener(_onTick);
      setState(() {
        _video = v;
        _loading = false;
        _currentId = loadingKey; // this song is now the one on screen
        _variants = variants;
        _quality = chosen.label;
      });
      // Advanced again during the load? Reconcile to the current song.
      if (_mediaKey(_c.current) != loadingKey) unawaited(_load(Duration.zero));
    } catch (_) {
      await v.dispose();
      if (mounted) await _failIntoAudio();
    }
  }

  /// Repopulate the quality menu when we adopt a minimized video (which skips
  /// the normal _load that would have fetched the variants). Best-effort — the
  /// menu just stays hidden if it can't be built.
  Future<void> _loadVariantsOnly() async {
    final variants = await _c.currentVideoVariants();
    if (!mounted || variants.isEmpty) return;
    setState(() {
      _variants = variants;
      _quality =
          variants.firstWhere((x) => x.label == _quality, orElse: () => variants.first).label;
    });
  }

  /// Switch the video to another quality, keeping the same spot and play state.
  Future<void> _setQuality(String label) async {
    if (label == _quality || _loading) return;
    _resumePlaying = _video?.value.isPlaying ?? true;
    _quality = label;
    await _load(_video?.value.position ?? Duration.zero, play: _resumePlaying);
  }

  bool _advancing = false;
  int _lastPushedSecond = -1;
  void _onTick() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    // The video errored AFTER it started (black screen, frozen clock): _onTick is
    // the only place that would ever notice, so treat it as a video failure —
    // skip a dead song / fall back to audio instead of sitting stuck on it.
    if (v.value.hasError && !_advancing && !_exiting) {
      unawaited(_failIntoAudio());
      return;
    }
    // Feed the video's clock to the media notification, but only when the whole
    // second changes — the listener fires many times a second and each push
    // republishes the whole playback state.
    final sec = v.value.position.inSeconds;
    if (sec != _lastPushedSecond) {
      _lastPushedSecond = sec;
      audioHandler.updateVideoProgress(v.value.position, duration: v.value.duration);
    }
    final d = v.value.duration;
    if (d > Duration.zero &&
        v.value.position >= d - const Duration(milliseconds: 400) &&
        !v.value.isPlaying &&
        !_advancing) {
      // Repeat-One replays the SAME song here too — the audio engine's repeat-one
      // branch is skipped in video mode, so without this a watched song on
      // Repeat-One wrongly advanced to the next track.
      if (_c.repeat == RepeatMode.one) {
        v.seekTo(Duration.zero);
        v.play();
      } else {
        _advancing = true;
        _c.next().then((_) => _advancing = false);
      }
    }
    if (mounted) setState(() {}); // keep the seek bar live
  }

  Future<void> _exit({bool drop = false}) async {
    if (_exiting) return;
    _exiting = true;
    final c = _c; // capture before pop — context is unsafe once we're gone
    final pos = _video?.value.position ?? audioHandler.player.position;
    final wasPlaying = _video?.value.isPlaying ?? _resumePlaying;
    BlocklistService.instance.revision.removeListener(_leaveIfBlockedNow);
    _trackSub?.cancel();
    final v = _video;

    // Minimizing a video-only song: there's no audio to hand back to, so keep
    // the video PLAYING in the mini bar instead of stopping. Hand the live
    // controller to the holder (video mode stays on) and leave — dispose() must
    // not tear it down, so null our reference and mark it handed off.
    final videoOnly = c.current?.audioUnplayable ?? false;
    if (!drop && videoOnly && v != null && v.value.isInitialized) {
      _video = null;
      _handedOff = true;
      v.removeListener(_onTick);
      miniVideo.attach(v);
      await _restoreOrientation();
      if (mounted) Navigator.of(context).pop();
      return;
    }

    _video?.removeListener(_onTick);
    // Hand the sound back to the audio engine at the video's position, time-
    // boxed so a slow/stale source can't hang the exit. The video keeps playing
    // until the audio is up (then is muted), so the song doesn't go silent for
    // the seconds the audio engine needs to seek + buffer. Never trap the user:
    // after 1.5 s we leave regardless; the hand-off finishes in the background.
    final handoff = c.exitVideoMode(pos, play: wasPlaying, drop: drop);
    if (!drop && wasPlaying) {
      try {
        await handoff.timeout(const Duration(milliseconds: 1500));
      } catch (_) {}
      // exitVideoMode returns once play() is issued, but the audio track still
      // needs ~1-2 s to reopen: keep the video sounding until the audio's clock
      // actually moves.
      final p0 = audioHandler.player.position;
      for (var i = 0;
          i < 40 &&
              audioHandler.player.position < p0 + const Duration(milliseconds: 250);
          i++) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
      try {
        // The audio started at the old position; catch it up to the video.
        final vp = v?.value.position;
        if (vp != null &&
            (vp - audioHandler.player.position).abs() >
                const Duration(milliseconds: 800)) {
          await audioHandler.seek(vp);
        }
        await v?.setVolume(0);
      } catch (_) {}
    }
    // The State's dispose() tears down the video controller.
    if (mounted) Navigator.of(context).pop();
    try {
      await _restoreOrientation();
      await handoff.timeout(const Duration(seconds: 3));
    } catch (_) {/* videoMode is already cleared; resuming exactly matters less */}
  }

  /// Previous, from the VIDEO's clock: restart if we're past 3s in, otherwise
  /// step to the previous track. (The audio engine is paused here, so its own
  /// position is stale — see MehfilAudioHandler.skipToPrevious.)
  void _prev() {
    final v = _video;
    if (v != null &&
        v.value.isInitialized &&
        v.value.position > const Duration(seconds: 3)) {
      v.seekTo(Duration.zero);
    } else {
      _c.prev();
    }
  }

  /// No playable video for this song. Never strand the listener on a dead screen
  /// with the music paused: hand straight back to the audio engine so the song
  /// keeps playing, and say why. Used instead of the old paused "_failed" screen.
  bool _handledFail = false;
  Future<void> _failIntoAudio() async {
    if (!mounted || _exiting || _handledFail) return;
    _handledFail = true;
    const messenger = rootMessenger;
    // We only reached Theater for THIS song because its audio couldn't play; now
    // the video failed too. Leave WITHOUT dropping: exitVideoMode keeps a
    // video-only song as the current, PAUSED song (a normal song resumes its
    // audio). Dropping used to skip to the next playable track — which, when the
    // video merely failed because YouTube was busy, jumped playback back to a
    // previously-playing song and left its stale timeline on screen (the "the
    // past active song was playing / timeline didn't reset" report). Staying put
    // keeps the song the listener picked on screen, at 0:00, ready to retry.
    final audioBad = _c.current?.audioUnplayable ?? false;
    // Unplayable as audio AND now as video → move on to the next song that
    // plays, within a beat, instead of parking silent. Under YouTube's
    // rate-limit wall the handler steps PAST the song (marked until the limit
    // clears, never dropped — see skipCurrentUnplayable), so the queue can't be
    // blown through and the song comes back; a genuine failure drops it.
    if (audioBad) {
      mlog('SWITCH',
          'VIDEO+AUDIO both dead for "${_c.current?.title}" (busy=${_c.resolverBusy}) → next playable');
      await _exit(drop: true); // → skipCurrentUnplayable → the next playable song
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't play this one — skipping to the next.")));
      return;
    }
    mlog('SWITCH', 'VIDEO FAILED for "${_c.current?.title}" → back to its audio');
    await _exit(drop: false); // pops + exitVideoMode → audio resumes
    messenger.showSnackBar(
        const SnackBar(content: Text('No video for this one — playing as audio.')));
  }

  /// Seek the video by a signed [delta], clamped to its length. Drives the
  /// double-tap-to-seek zones over the picture.
  void _seekVideoBy(Duration delta) {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    var t = v.value.position + delta;
    if (t < Duration.zero) t = Duration.zero;
    if (t > v.value.duration) t = v.value.duration;
    v.seekTo(t);
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    _chrome = true; // controls always visible when the screen state changes
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _showChrome(); // then let it fade after a few idle seconds, like YouTube
    } else {
      _chromeTimer?.cancel();
      _zoomFill = false; // zoom-to-fill is a fullscreen-only crop
      _panelOpen = false; // the side panel is a fullscreen-only layout
      _panelChild = null;
      await _restoreOrientation();
    }
    if (mounted) setState(() {});
  }

  Future<void> _restoreOrientation() async {
    // BACK TO PORTRAIT, not "any orientation". The app is portrait-only
    // (main.dart sets exactly this at boot) and fullscreen video is the one
    // exception. Allowing every orientation here left the phone lying in
    // landscape after leaving fullscreen — the whole app sideways, with
    // nothing but a physical turn of the handset to get it back.
    await SystemChrome.setPreferredOrientations(
        const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  /// Stop and leave if what is on screen is blocked.
  ///
  /// Pauses the video FIRST — popping alone leaves the controller playing
  /// while the screen tears down, which is a song still making sound after a
  /// block — then hands back to audio, which refuses it in its own turn.
  void _leaveIfBlockedNow() {
    final t = _c.current;
    if (t == null || !BlocklistService.instance.isBlocked(t)) return;
    // Pause FIRST: _exit hands the position back to the audio engine, and a
    // video left running for those few frames is a blocked song still making
    // sound. The audio engine refuses it in its own turn (playableNow), so
    // nothing resumes on the other side.
    unawaited(_video?.pause());
    if (!mounted) return;
    // _exit, never a bare pop: it is what restores the orientation, releases
    // the video and tells the handler the Theater is gone. DROP, because the
    // plain exit hands a video-only song to the mini bar still playing — which
    // would be the same loophole one screen further down.
    unawaited(_exit(drop: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Also removed in _exit; removeListener is safe twice, and this is the
    // belt for any route out that does not run _exit.
    BlocklistService.instance.revision.removeListener(_leaveIfBlockedNow);
    _chromeTimer?.cancel();
    // The belt to _restoreOrientation's braces: whatever route out of here was
    // taken — minimize, back, a pop from somewhere else — the app must not be
    // left lying in landscape. Idempotent, so calling it twice costs nothing.
    unawaited(_restoreOrientation());
    // If the video was handed to the mini bar, the holder owns it AND the
    // handler's video hooks now — leave both alone. Otherwise hand interruptions
    // back to the audio player and tear the controller down.
    if (!_handedOff) {
      audioHandler.onInterruption = null;
      audioHandler.isVideoPlaying = null;
      audioHandler.onVideoSeek = null;
      _video?.removeListener(_onTick);
      _video?.dispose();
    }
    _trackSub?.cancel();
    // Same reason as initState's postFrameCallback: a pop tears this down with
    // the tree locked, and notifyListeners during that throws.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      adsService.backgroundVideoSuspended = false;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    final track = c.current;
    final v = _video;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Back closes the side panel first, then leaves — like YouTube.
        if (_panelOpen) {
          _closePanel();
        } else {
          _exit();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // Windowed: the same blurred-artwork wash the player screen uses, so the
        // letterbox around the video isn't dead black and — because both screens
        // share this backdrop of the same song — leaving the video dissolves
        // straight into the player with no black flash in between. Fullscreen
        // stays pure black: that's the cinema, and its own exit is a rotation.
        body: _fullscreen
            ? SafeArea(top: false, bottom: false, child: _fullscreenView(v))
            : ArtworkBackdrop(
                imageUrl: track?.thumbnail,
                child: SafeArea(
                  child: Column(
                    children: [
                      _header(track),
                      Expanded(child: Center(child: _stage(v))),
                      if (track != null) _controls(c, track),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _header(track) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Row(
        children: [
          IconButton(
            onPressed: _exit,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Cream.c200, size: 30),
          ),
          Expanded(
            child: Text(
              track?.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Cream.c50, fontSize: 15, fontFamily: 'Montserrat', fontWeight: FontWeight.w700),
            ),
          ),
          _qualityButton(),
          _shareButton(),
          // "Just listen" switches to audio — but a video-only song HAS no
          // audio (that's why it's here), so offering it would only bounce the
          // listener to a song that can't play. For those, show the Queue in its
          // place instead (a video-only song still has a queue behind it).
          if (!(track?.audioUnplayable ?? false))
            TextButton.icon(
              onPressed: _exit,
              icon: const Icon(Icons.headphones_rounded, size: 16, color: Cream.c200),
              label: const Text('Just listen', style: TextStyle(color: Cream.c200, fontSize: 12)),
            )
          else
            IconButton(
              tooltip: 'Queue',
              onPressed: () {
                final c = _c;
                openOnce('queue', () => showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.transparent,
                      isScrollControlled: true,
                      builder: (_) =>
                          ChangeNotifierProvider.value(value: c, child: const QueueSheet()),
                    ));
              },
              icon: const Icon(Icons.queue_music_rounded, color: Cream.c200, size: 22),
            ),
        ],
      ),
    );
  }

  /// Share what's playing — top-right of the header in the window, and of the
  /// floating bar in fullscreen/landscape, beside the quality pick, where the
  /// eye goes for "about this video" controls. The same share CARD sheet the
  /// player screen opens (cover, title, story-sized image), not a bare link.
  Widget _shareButton() {
    return IconButton(
      tooltip: 'Share',
      visualDensity: VisualDensity.compact,
      onPressed: () {
        final t = _c.current;
        if (t == null) {
          _c.shareCurrent();
        } else if (_fullscreen) {
          // Landscape has no height for a bottom sheet — it overflowed the
          // screen. Open the card as a side panel instead.
          _openPanel(songSharePanel(_c, t, onClose: _closePanel));
        } else {
          showSongShareSheet(context, t);
        }
      },
      icon: const Icon(Icons.share_rounded, color: Cream.c200, size: 20),
    );
  }

  /// Video-quality picker — only when the song offers more than one muxed
  /// quality (they top out around 720p). The choice is remembered across songs.
  Widget _qualityButton() {
    if (_variants.length < 2) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      tooltip: 'Video quality',
      color: AppInk.c800,
      initialValue: _quality,
      onSelected: _setQuality,
      itemBuilder: (_) => [
        for (final x in _variants)
          PopupMenuItem(
            value: x.label,
            child: Text(x.label,
                style: TextStyle(
                    color: x.label == _quality ? Gold.c400 : Cream.c200,
                    fontSize: 13,
                    fontWeight: x.label == _quality ? FontWeight.w700 : FontWeight.w400)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.hd_rounded, size: 16, color: Cream.c200),
          const SizedBox(width: 3),
          Text(_quality ?? '', style: const TextStyle(color: Cream.c200, fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _stage(VideoPlayerController? v) {
    if (_loading) {
      return const CircularProgressIndicator(color: Gold.c400, strokeWidth: 2);
    }
    if (v == null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('No video for this one.',
                style: TextStyle(color: Cream.c200, fontSize: 15)),
            const SizedBox(height: 6),
            Text('It plays as audio — tap Just listen to go back.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Cream.c600, fontSize: 12.5)),
          ],
        ),
      );
    }
    return AspectRatio(
      aspectRatio: v.value.aspectRatio == 0 ? 16 / 9 : v.value.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        // Double-tap left/right to seek (10s); a single tap toggles fullscreen.
        child: DoubleTapSeek(
          onSeek: _seekVideoBy,
          onTap: _toggleFullscreen,
          child: VideoPlayer(v),
        ),
      ),
    );
  }

  Widget _fullscreenView(VideoPlayerController? v) {
    if (v == null) {
      return GestureDetector(
        onTap: _tapChrome,
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          child: const CircularProgressIndicator(color: Gold.c400),
        ),
      );
    }
    final track = _c.current;
    final panelW = _panelWidth(context);
    // With the panel open the picture and its chrome keep to the left of it.
    final reserved = _panelOpen ? panelW : 0.0;
    return Container(
      color: Colors.black,
      child: Stack(
        children: [
          // The picture fills the screen. Double-tap left/right seeks; a single
          // tap toggles the chrome; a two-finger pinch zooms to fill / fit —
          // YouTube's landscape zoom. The pinch is gated to 2 fingers so it
          // never eats the single/double taps.
          AnimatedPositioned(
            duration: _panelSlide,
            curve: Curves.easeOutCubic,
            left: 0,
            top: 0,
            bottom: 0,
            right: reserved,
            child: GestureDetector(
              onScaleUpdate: (d) {
                if (d.pointerCount < 2) return;
                if (d.scale > 1.15 && !_zoomFill) {
                  setState(() => _zoomFill = true);
                } else if (d.scale < 0.9 && _zoomFill) {
                  setState(() => _zoomFill = false);
                }
              },
              child: DoubleTapSeek(
                onSeek: _seekVideoBy,
                onTap: _tapChrome,
                child: _videoFill(v),
              ),
            ),
          ),
          // Floating chrome, over the film, toggled by the tap above. The only
          // way out of fullscreen is the button here — matching the website's
          // immersive mode, where tapping never collapses the video.
          if (_chrome) ...[
            AnimatedPositioned(
              duration: _panelSlide,
              curve: Curves.easeOutCubic,
              top: 0,
              left: 0,
              right: reserved,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 24),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: _toggleFullscreen,
                        icon: const Icon(Icons.fullscreen_exit_rounded,
                            color: Cream.c200, size: 28),
                      ),
                      Expanded(
                        child: Text(
                          track?.title ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Cream.c50, fontSize: 15, fontFamily: 'Montserrat', fontWeight: FontWeight.w700),
                        ),
                      ),
                      _qualityButton(),
                      _shareButton(),
                    ],
                  ),
                ),
              ),
            ),
            if (track != null)
              AnimatedPositioned(
                duration: _panelSlide,
                curve: Curves.easeOutCubic,
                left: 0,
                right: reserved,
                bottom: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    // Touching the controls keeps them on screen (re-arms the
                    // auto-hide) so they don't vanish mid-scrub.
                    child: Listener(
                      onPointerDown: (_) => _showChrome(),
                      child: _controlsCompact(_c, track),
                    ),
                  ),
                ),
              ),
          ],
          // The side panel, sliding in from the right edge (and out again).
          if (_panelChild != null)
            AnimatedPositioned(
              duration: _panelSlide,
              curve: Curves.easeOutCubic,
              top: 0,
              bottom: 0,
              width: panelW,
              right: _panelOpen ? 0 : -panelW,
              onEnd: () {
                if (!_panelOpen && mounted) setState(() => _panelChild = null);
              },
              child: _panelChild!,
            ),
        ],
      ),
    );
  }

  /// The fullscreen picture — fit (letterboxed) or, when zoomed, cover the whole
  /// screen and crop the bars (YouTube's landscape zoom-to-fill).
  Widget _videoFill(VideoPlayerController v) {
    final ar = v.value.aspectRatio == 0 ? 16 / 9 : v.value.aspectRatio;
    if (!_zoomFill) {
      return Center(child: AspectRatio(aspectRatio: ar, child: VideoPlayer(v)));
    }
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(width: ar * 1000, height: 1000, child: VideoPlayer(v)),
      ),
    );
  }

  /// A slim control bar for fullscreen, so it takes little of the picture — a
  /// one-line seek (elapsed · bar · total) and a tight row of smaller controls,
  /// aligned like YouTube's. No glass panel: the chrome gradient is the scrim.
  Widget _controlsCompact(PlayerController c, track) {
    final v = _video;
    final pos = v?.value.position ?? Duration.zero;
    final dur = v?.value.duration ?? Duration.zero;
    final max = dur.inMilliseconds.toDouble();
    final playing = v?.value.isPlaying ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(_fmt(pos), style: const TextStyle(color: Cream.c200, fontSize: 11)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                ),
                child: Slider(
                  value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
                  max: max <= 0 ? 1 : max,
                  onChanged: (v?.value.isInitialized ?? false)
                      ? (x) => _video?.seekTo(Duration(milliseconds: x.toInt()))
                      : null,
                ),
              ),
            ),
            Text(max <= 0 ? '--:--' : _fmt(dur),
                style: const TextStyle(color: Cream.c200, fontSize: 11)),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: c.toggleLikeCurrent,
              tooltip: c.isCurrentLiked ? 'Unlike' : 'Like',
              icon: Icon(c.isCurrentLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: c.isCurrentLiked ? Gold.c400 : Cream.c200, size: 22),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _prev,
              icon: const Icon(Icons.skip_previous_rounded, color: Cream.c50, size: 30),
            ),
            GestureDetector(
              onTap: () {
                if (v == null) return;
                v.value.isPlaying ? v.pause() : v.play();
                setState(() {});
              },
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(color: Cream.c50, shape: BoxShape.circle),
                child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: AppInk.c900, size: 28),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: c.next,
              icon: const Icon(Icons.skip_next_rounded, color: Cream.c50, size: 30),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _zoomFill = !_zoomFill),
              tooltip: _zoomFill ? 'Fit' : 'Zoom to fill',
              icon: Icon(_zoomFill ? Icons.fullscreen_exit_rounded : Icons.aspect_ratio_rounded,
                  color: _zoomFill ? Gold.c400 : Cream.c200, size: 22),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _toggleFullscreen,
              tooltip: 'Exit full screen',
              icon: const Icon(Icons.fullscreen_exit_rounded, color: Cream.c200, size: 24),
            ),
          ],
        ),
      ],
    );
  }

  Widget _controls(PlayerController c, track) {
    final v = _video;
    final pos = v?.value.position ?? Duration.zero;
    final dur = v?.value.duration ?? Duration.zero;
    final max = dur.inMilliseconds.toDouble();
    final playing = v?.value.isPlaying ?? false;

    return GlassPanel(
      radius: 20,
      strong: true,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (track.artist != null)
            Text(track.artist!.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Cream.c400, fontSize: 10.5, letterSpacing: 1.5)),
          // Said before it happens rather than discovered after. The video
          // cannot play behind the app; the song can, and does — leaving here
          // hands it to the audio engine at the same second.
          if (!_fullscreen)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 2),
              child: Text(
                'Video stops when you leave the app — the song keeps playing.',
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(color: Cream.c600, fontSize: 10.5, height: 1.3),
              ),
            ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max.toInt()).toDouble(),
              max: max <= 0 ? 1 : max,
              onChanged: (v?.value.isInitialized ?? false)
                  ? (x) => _video?.seekTo(Duration(milliseconds: x.toInt()))
                  : null,
            ),
          ),
          // Elapsed and total, the same pair the audio player and the website
          // show. Without them the bar said only "somewhere in the middle",
          // which is not enough to know how much song is left.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_fmt(pos),
                    style: const TextStyle(color: Cream.c600, fontSize: 11)),
                Text(max <= 0 ? '--:--' : _fmt(dur),
                    style: const TextStyle(color: Cream.c600, fontSize: 11)),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                onPressed: c.toggleLikeCurrent,
                tooltip: c.isCurrentLiked ? 'Unlike' : 'Like',
                icon: Icon(
                    c.isCurrentLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: c.isCurrentLiked ? Gold.c400 : Cream.c200,
                    size: 26),
              ),
              IconButton(
                onPressed: _prev,
                icon: const Icon(Icons.skip_previous_rounded, color: Cream.c50, size: 34),
              ),
              GestureDetector(
                onTap: () {
                  if (v == null) return;
                  v.value.isPlaying ? v.pause() : v.play();
                  setState(() {});
                },
                child: Container(
                  width: 62,
                  height: 62,
                  decoration: const BoxDecoration(color: Cream.c50, shape: BoxShape.circle),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: AppInk.c900, size: 34),
                ),
              ),
              IconButton(
                onPressed: c.next,
                icon: const Icon(Icons.skip_next_rounded, color: Cream.c50, size: 34),
              ),
              IconButton(
                onPressed: _openSpeed,
                tooltip: 'Playback speed',
                icon: Icon(Icons.speed_rounded,
                    color: c.speed == 1.0 ? Cream.c200 : Gold.c400, size: 26),
              ),
              IconButton(
                onPressed: _toggleFullscreen,
                tooltip: _fullscreen ? 'Exit full screen' : 'Full screen',
                icon: Icon(
                    _fullscreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    color: Cream.c200,
                    size: 26),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The player's own speed picker, reused. Whatever it sets has to be pushed
  /// at the video too: in theater the audio engine is paused, so the controller
  /// alone changes nothing you can hear.
  Future<void> _openSpeed() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SpeedSheet(controller: _c),
    );
    if (!mounted) return;
    await _video?.setPlaybackSpeed(_c.speed);
    if (mounted) setState(() {});
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    // h:mm:ss past an hour, else m:ss (a long video showed "305:48").
    if (h > 0) {
      final m = (d.inMinutes % 60).toString().padLeft(2, '0');
      return '$h:$m:$s';
    }
    return '${d.inMinutes}:$s';
  }
}
