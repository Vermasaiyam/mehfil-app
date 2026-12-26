import 'dart:async';
import 'dart:io' show File, Platform, exit;
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import '../models/ad_config.dart';
import '../models/track.dart';
import 'blocklist_service.dart';
import 'interruptions.dart';
import 'own_lists.dart';
import 'audio_cache.dart';
import 'debug_log.dart';
import 'firebase_service.dart';
import 'jiosaavn.dart';
import 'resolver.dart';

/// off → play to the end and stop · all → loop the list · one → repeat the song.
/// Matches the website's cycle (off → all → one).
enum RepeatMode { off, all, one }

/// The playback engine, running behind a foreground service + MediaSession.
///
/// THIS is what the website could never have: because playback lives in an OS
/// media service driving a real audio stream, the phone keeps it going with the
/// screen off, and the lock screen / notification / Bluetooth / Android Auto
/// controls all work — like Spotify, and unlike any web page playing YouTube's
/// embed.
///
/// The queue is ours (like the website's "virtual" mode): each track is
/// resolved to an audio URL only when it is about to play, so an imported list
/// of a thousand song names costs nothing until you reach each one.
class MehfilAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  MehfilAudioHandler({this.withAudioEffects = false}) {
    // A BLOCK TAKES EFFECT AT ONCE, WHEREVER IT WAS MADE. Blocking the artist
    // of the song playing — from a search row, a history row, the player, any
    // surface that ever gains a block button — has to move off it, not wait
    // for the song to end. ONE listener here covers every one of those
    // surfaces; a `next()` at each call site covers only the ones that
    // remembered to call it, which is how "blocked but still playing" happened.
    BlocklistService.instance.revision.addListener(_leaveIfBlocked);
    _player.playbackEventStream.listen(_broadcastState, onError: (e, _) {
      mlog('player', 'playbackEvent ERROR $e');
      // A source error means the stream URL died in the player (e.g. a mid-play
      // 403). Don't just stall on it — drop this track and move on, exactly as
      // if it were unplayable. The `missing` guard stops repeat errors for the
      // same source from skipping again. While _loading, playAt is still trying
      // candidate streams for this track (a codec/403 failure just moves to the
      // next stream) — don't let this async error skip the whole song underneath
      // it; playAt decides when a track is truly unplayable.
      // audioUnplayable: already handed to Theater because its audio can't play —
      // a late audio error must not skip it out from under the video switch.
      //
      /// NEVER TOUCH THE PLAYER FROM INSIDE ITS OWN BROADCAST.
      ///
      /// This callback is delivered SYNCHRONOUSLY while just_audio is still
      /// firing the error on its playbackEvent subject. _skipUnplayable is
      /// synchronous too, and so is playAt right up to its `_player.pause()` —
      /// so the whole chain ran inside that broadcast and pause() tried to add
      /// an event to the subject that was mid-fire. Dart's answer to that is
      /// "Bad state: Cannot fire new event. Controller is already firing an
      /// event", and audio_service turns it into a FATAL crash: the app died
      /// on exactly the songs whose stream had failed, which is the worst
      /// possible moment to die.
      ///
      /// A microtask is enough and is the whole fix. It runs once this
      /// synchronous turn unwinds — after the controller has finished firing
      /// and cleared its flag — so the skip happens a hair later and finds the
      /// player willing to be told anything.
      ///
      /// The guards are re-read INSIDE it, not captured out here: a microtask
      /// is a gap, and in that gap the song can change. Deciding on the state
      /// we act in is what stops this skipping a track that has already moved
      /// on underneath us.
      scheduleMicrotask(() {
        final t = current;
        if (t != null && !videoMode && !t.missing && !t.audioUnplayable && !_loading) {
          _skipUnplayable(t);
        }
      });
    });

    // Advance the queue ourselves when a track ends — we own the order, so
    // just_audio plays one source at a time and we decide what comes next.
    _player.processingStateStream.listen((state) {
      mlog('player', 'processingState=${state.name} playing=${_player.playing} '
          'pos=${_player.position.inMilliseconds}ms dur=${_player.duration?.inMilliseconds}ms');
      // Network-quality signal: time each buffering episode. Passive — just_audio
      // reports this anyway, so it costs nothing.
      if (state == ProcessingState.buffering) {
        _bufferStartMs ??= DateTime.now().millisecondsSinceEpoch;
      } else if (_bufferStartMs != null) {
        final ms = DateTime.now().millisecondsSinceEpoch - _bufferStartMs!;
        _bufferStartMs = null;
        if (ms > 400) onBuffering?.call(Duration(milliseconds: ms)); // ignore blips
      }
      // Offline buffering backstop. Arm on any buffering we intend to play; the
      // timer only ACTS if we're still offline and stuck when it fires (a slow
      // ONLINE buffer is normal and left alone). This catches a song that was
      // streaming when the connection dropped — the long stall backstop was
      // already cancelled once it started, so nothing else would.
      if (state == ProcessingState.buffering && !videoMode && _player.playing) {
        _offlineStallTimer ??= Timer(_offlineStallDeadline, _failOfflineStall);
      } else {
        _offlineStallTimer?.cancel();
        _offlineStallTimer = null;
      }
      if (state != ProcessingState.completed) return;
      if (videoMode) return; // Theater's video drives advancement, not audio.
      /// DEFERRED FOR THE SAME REASON AS THE ERROR LISTENER ABOVE.
      ///
      /// processingStateStream is derived from the same playbackEvent subject,
      /// so this callback is inside that broadcast too — and seek/play/_advance
      /// all reach back into the player synchronously. This one has not been
      /// the one to crash, because a stream that ENDS is rarer than a stream
      /// that fails, but it is the same reentrancy and one bad turn from the
      /// same fatal error.
      ///
      /// `completed` persists until a new source loads, so re-checking it in
      /// the microtask cannot drop an advance — it only declines when
      /// something else already moved the player on.
      scheduleMicrotask(() {
        if (_player.processingState != ProcessingState.completed) return;
        if (videoMode) return;
        if (repeat == RepeatMode.one) {
          _player.seek(Duration.zero);
          _resetFade(); // the tail fade left it quiet — restore for the replay
          _fadedInItem = null; // let it fade back in on the replay
          _player.play();
        } else {
          // A song has ENDED — the only moment an audio ad may start. The ad
          // (if any is due) runs first, then the queue advances as always.
          _advanceAfterAd();
        }
      });
    });

    /// THE LOCK SCREEN'S CLOCK STARTS WHEN THE SOUND DOES.
    ///
    /// just_audio's playbackEvent carries the processing state, the position
    /// and the buffer — but NOT whether it is playing, and starting playback
    /// on an already-loaded source emits no event at all. So the state the
    /// media session was left holding was the one published at the START of
    /// the load: buffering, position zero. Android does not advance a clock in
    /// the buffering state, so the notification and the lock screen sat at
    /// 0:00 with a dead bar for the whole song — and pausing and playing again
    /// fixed it, because THAT publishes a fresh state.
    ///
    /// The position tick below was supposed to correct it within a second, and
    /// does while the screen is on. It is a Dart timer, though, and a timer in
    /// a backgrounded process is exactly what Android defers — which is why
    /// this was only ever seen where it matters, on the lock screen.
    _player.playingStream.listen((_) => _broadcastState(_player.playbackEvent));

    // Keep position fresh in the notification/lock screen even mid-track — but
    // at ~1/s, not the ~5/s the position stream ticks at, so we don't spam the
    // platform channel (and the battery). Real changes (play/pause/seek/track)
    // broadcast instantly, above.
    _player.positionStream.listen((pos) {
      // The clock moved past 0 — the source is actually producing audio, so the
      // stall backstop is no longer needed.
      if (_stallTimer != null && pos > const Duration(seconds: 1)) _cancelStall();
      // Crossfade runs off the raw stream (before the 1/s broadcast throttle
      // below) so the fade stays smooth. A no-op unless the listener enabled it.
      _tickCrossfade(pos);
      // How much of this song has actually been heard. Read here because this
      // is the only place that sees the position while the song is still the
      // current one — by the time the next one loads, it is gone.
      if (!adPlaying.value && identical(current, _heardTrack)) {
        final ms = pos.inMilliseconds;
        if (ms > _heardMs) _heardMs = ms;
        final len = _player.duration?.inMilliseconds ?? 0;
        if (len > _heardLenMs) _heardLenMs = len;
      }
      if ((pos - _lastPosBroadcast).abs() < const Duration(milliseconds: 900)) return;
      _lastPosBroadcast = pos;
      _broadcastState(_player.playbackEvent);
    });

    // Another app taking the sound, a call arriving, headphones being pulled
    // out. Set up once here for the life of the handler.
    _listenForInterruptions();

    // The real duration only arrives once a new source loads — push it into the
    // current media item so the notification/lock screen show the right length
    // (and don't keep the previous song's).
    _player.durationStream.listen((d) {
      // A null means "not known yet", which arrives on EVERY new source before
      // the real figure does. Written through, it wiped the length the queue
      // already knew and the lock screen lost its timeline until the file had
      // loaded — or for good, when the file never reported one.
      if (d == null) return;
      final item = mediaItem.value;
      if (item != null && item.duration != d) mediaItem.add(item.copyWith(duration: d));
    });
  }

  // handleInterruptions: false — WE own what a phone call or another app
  // means, in _handleInterruption below. just_audio's built-in handling covers
  // its own player only, which is not enough here: the Theater's video runs on
  // video_player, and the two must never disagree about whether the sound has
  // been taken away. One owner, one policy (see interruptions.dart).
  // Equalizer + bass boost (Android only — no-ops on other platforms). Declared
  // before _player so they exist when its lazy initializer builds the pipeline.
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudness = AndroidLoudnessEnhancer();
  AndroidEqualizer get equalizer => _equalizer;

  /// WHETHER THE ANDROID AUDIO EFFECTS ARE IN THIS SESSION'S PIPELINE AT ALL.
  ///
  /// They used to be, always — and an effect in the pipeline is CREATED on the
  /// device whether or not anything has it enabled. On a Galaxy Tab A9 that
  /// killed the app outright: building the loudness enhancer threw
  /// "AudioEffect: set/get parameter error" from `LoudnessEnhancer.setTargetGain`
  /// inside just_audio's own player initialisation, where no `catch` of ours can
  /// reach it, so every attempt to play anything crashed (1.4.8+33).
  ///
  /// Both features are OFF by default, so for almost everyone this was a
  /// native object built, and a crash risked, for nothing. [main] passes true
  /// only when the listener's saved settings actually use one of them; the
  /// equalizer sheet says so and asks for a restart on the session that turns
  /// them on.
  final bool withAudioEffects;

  /// THE AUDIO AD BETWEEN SONGS.
  ///
  /// Asked at a natural track boundary — and nowhere else, so a song is never
  /// cut and a user's own skip is never interrupted. Returns the spot to play,
  /// or null for "not this time", which is what every guard rail (caps, gaps,
  /// a jam, offline, the first songs of a session) comes back as. Set by main;
  /// null in tests, which is also "never".
  Future<AudioAdSpec?> Function()? audioAdAt;

  /// A SECOND player, on purpose: the ad never enters the queue, the history,
  /// the stats or the cross-device log, and the music player keeps its loaded
  /// source so the next song starts as quickly as it always did.
  AudioPlayer? _adPlayer;
  AudioAdSpec? _adSpec;
  MediaItem? _adPreviousItem;
  Timer? _adCap;
  final ValueNotifier<bool> adPlaying = ValueNotifier<bool>(false);

  /// Whether the listener may skip the spot yet (configurable; 0 = never).
  bool get adSkippable =>
      _adSpec != null &&
      _adSpec!.skipAfterSeconds > 0 &&
      (_adPlayer?.position ?? Duration.zero).inSeconds >= _adSpec!.skipAfterSeconds;

  /// What is left of the spot, for the "Ad · 0:12" label.
  Duration get adRemaining {
    final p = _adPlayer;
    if (p == null) return Duration.zero;
    final total = p.duration ?? Duration(seconds: _adSpec?.maxSeconds ?? 30);
    final left = total - p.position;
    return left.isNegative ? Duration.zero : left;
  }

  AdItem? get adItem => _adSpec?.item;

  /// Where the spot is and how long it runs — the player screen draws the
  /// same progress bar it draws for a song.
  Duration get adPosition => _adPlayer?.position ?? Duration.zero;
  Duration get adDuration =>
      _adPlayer?.duration ?? Duration(seconds: _adSpec?.maxSeconds ?? 30);

  /// True while the spot itself is sounding (as opposed to paused by hand).
  bool get adIsPlaying => _adPlayer?.playing ?? false;

  // `late final` so the initializer may reference the effects above; it still
  // builds once, on first access in the constructor body.
  late final AudioPlayer _player = AudioPlayer(
    handleInterruptions: false,
    // THE TOP CRASH, AND IT IS IN THE PACKAGE, NOT HERE: by default just_audio
    // sends request headers (the YouTube direct stream needs them) by proxying
    // the whole audio stream through a localhost HTTP server, and that server
    // answers every GET with `_handlerMap[uriPath]!` (just_audio.dart:2158,
    // unchanged in the current release). A request whose path was never
    // registered — a retry, a stale connection — makes that `!` throw, which
    // our zone guard reports as a fatal crash. 98 events, 4 listeners, on
    // 1.4.8+33.
    //
    // Off, the headers go to ExoPlayer itself (`setUserAgent` +
    // `setDefaultRequestProperties`, AudioPlayer.java:732) and the proxy is
    // never started: the crash cannot happen, and the audio stops making a
    // round trip through a local socket on its way to the player.
    useProxyForRequestHeaders: false,
    audioPipeline: AudioPipeline(
      androidAudioEffects: withAudioEffects ? [_loudness, _equalizer] : const [],
    ),
  );

  /// Turn the equalizer on/off. Off (the default) leaves the audio untouched.
  Future<void> setEqualizerEnabled(bool on) => _equalizer.setEnabled(on);

  /// Bass boost via the loudness enhancer, 0..1 → 0..10 dB. 0 (default) is a
  /// flat, disabled effect.
  Future<void> setBassBoost(double amount) async {
    final a = amount.clamp(0.0, 1.0);
    await _loudness.setEnabled(a > 0);
    await _loudness.setTargetGain(a * 10); // target gain is in decibels
  }
  final Resolver _resolver = Resolver();
  final JioSaavnService _jiosaavn = JioSaavnService();
  final AudioCache audioCache = AudioCache();

  /// Whether the audio engine holds no source. just_audio's `stop()` does NOT
  /// zero its position — `_player.position` keeps the PREVIOUS song's value until
  /// a new source loads. So after switching to a song that fails to load
  /// (rate-limited / busy), the engine sits idle at the old position, and any bar
  /// reading position would show the last song's time on the new one. The UI and
  /// the broadcast treat idle as position 0.
  bool get engineIdle => _player.processingState == ProcessingState.idle;

  /// Set by [main] from the connectivity service. Offline, playback only uses
  /// what's already cached — nothing is resolved or streamed.
  bool Function() isOnline = () => true;

  /// Raised when an offline track cannot play because it isn't cached, so the UI
  /// can say so once rather than silently skipping everything.
  /// A song (never an ad) started playing. The ads service counts these to
  /// decide when a spot is due; nothing else listens.
  void Function()? onSongStarted;

  /// A song stopped being the current one, with how far the listener actually
  /// got in it and how long it was (both in ms). This is the difference
  /// between "they played it" and "they skipped it three seconds in" — the
  /// signal every recommendation downstream needs and never used to have.
  void Function(Track track, int heardMs, int lengthMs)? onSongLeft;

  /// The song being timed, and the furthest point reached in it. Furthest,
  /// not last: seeking back to hear a bit again must not count as leaving
  /// early.
  Track? _heardTrack;
  int _heardMs = 0;
  int _heardLenMs = 0;

  void Function()? onOfflineMiss;

  /// Raised when playback stopped because YouTube is rate-limiting this IP, so
  /// the UI can tell the user to wait/retry rather than showing a silent stall.
  void Function()? onRateLimited;

  /// True while YouTube is rate-limiting this IP (the "server busy" wall), or in
  /// the cooldown after. A video failure during this window is TRANSIENT — retry,
  /// don't auto-skip — so Theater can tell a busy failure from a truly dead song.
  bool get rateLimited => _resolver.rateLimited || _resolver.coolingDown;

  /// Called when a list plays to its end with repeat off — the controller uses
  /// it to roll on into the next saved playlist. Null → just stop at the end.
  Future<void> Function()? onQueueEnd;

  /// A short line for the listener, shown wherever the app shows snackbars.
  /// Wired in main.dart; null in tests and before the UI exists.
  void Function(String message)? onNotice;

  /// The audio couldn't be resolved but a videoId IS known, so the song can
  /// still play as video. The UI switches to Theater and returns true; false
  /// (e.g. app in background) means it declined and the track is skipped as
  /// before. Wired in main.
  bool Function(Track track)? onAudioNeedsVideo;

  /// True while a video-only song is playing MINIMIZED — Theater is closed but
  /// its video keeps going in the mini bar. Set by the mini-video holder. Read
  /// in [playAt] to end that video the moment playback moves to another song.
  bool videoMinimized = false;

  /// Tear down the minimized mini-bar video (dispose its controller, clear its
  /// hooks). Called from [playAt]/[clearQueue] when playback leaves the song the
  /// minimized video belongs to. Wired in main to the mini-video holder.
  void Function()? onExitMiniVideo;

  /// Fires with the length of each playback buffering episode — a passive
  /// network-quality signal (see NetworkQualityService). Wired in main.
  void Function(Duration bufferedFor)? onBuffering;
  int? _bufferStartMs;

  // ── Voice assistants ───────────────────────────────────────────────────────
  // Google Assistant, Bixby, Android Auto and any car/watch head unit never
  // touch our UI — they talk to this MediaSession. Play/pause/next/seek already
  // arrive as the transport calls below; these three hooks are what turns
  // "play <something> on Mehfil" and browsing the library into real playback.
  // The controller registers them (see PlayerController.connectVoice) because
  // it is the piece that knows how to turn words into a queue.

  /// A spoken phrase or a link: "tum se hi", "my road trip playlist", a URL.
  Future<void> Function(String query)? onVoicePlay;

  /// A media id we handed out earlier through [onBrowse] / [search].
  Future<void> Function(String mediaId)? onVoicePlayId;

  /// The browse tree an assistant or Android Auto walks. `root` → the library.
  Future<List<MediaItem>> Function(String parentMediaId)? onBrowse;

  /// Search results as media items, for an assistant that shows a picker.
  Future<List<MediaItem>> Function(String query)? onVoiceSearch;

  /// The position last pushed to the MediaSession, to throttle position-only
  /// broadcasts to ~1/s (see the positionStream listener).
  Duration _lastPosBroadcast = Duration.zero;

  final List<Track> _queue = [];
  int _index = 0;
  /// Guards against a slow resolve for track A winning after the user has
  /// already skipped to track B.
  int _loadToken = 0;
  /// Whether the app is on screen. Set from the lifecycle observer in main.dart.
  ///
  /// Every audio path here ends at just_audio, so anything that plays at all
  /// plays with the screen off — the app has no foreground-only source the way
  /// the website has the YouTube embed. The one place the music dies in the
  /// background is the rate-limit pause below, and that is what this gates —
  /// and it decides whether a video-only song opens as VIDEO (a screen to show
  /// it on) or plays its muxed sound through the audio engine (no screen).
  ///
  /// FALSE UNTIL THE SCREEN SAYS OTHERWISE. A media key or the home-screen
  /// widget with the app closed starts the audio service HEADLESS: main() runs,
  /// the widget tree builds, but nothing is on screen and no `resumed` ever
  /// arrives. Born `true`, this handler took that for the foreground and sent a
  /// video-only song to a Theater nobody could see — silence, where the
  /// background path would have played its muxed audio. The observer flips it
  /// to true the moment the app is genuinely in front.
  bool inForeground = false;

  /// In a jam. Set by JamService, and it means one thing here: this device does
  /// not get to choose a different song from the rest of the room. The
  /// keep-looking skip below is right when nobody is watching and wrong when
  /// four other phones are playing the track it would pass over.
  bool inJam = false;

  /// Tracks passed over in a row because YouTube is rate-limiting us. Reset the
  /// moment anything actually plays (see _broadcastState).
  int _rateLimitSkips = 0;

  /// Whether to keep looking for a playable track instead of pausing.
  ///
  /// A YouTube rate limit says nothing about the REST of the queue: JioSaavn is
  /// a different service and never touched by it, so the next track may well
  /// play. So keep looking — in front of the listener as much as behind a
  /// locked phone: they asked for music, not for a paused screen about YouTube.
  ///
  /// Bounded to a single sweep of the queue so a wholly rate-limited list comes
  /// to rest instead of spinning through itself (the transient marks expire, so
  /// without this bound a long queue could circle forever).
  static bool keepLooking({required int queueLength, required int skipsSoFar}) =>
      skipsSoFar < queueLength - 1;

  /// True while playAt is still trying candidate streams for the current track,
  /// so the playbackEventStream's async source-errors don't skip the song out
  /// from under the retry loop (see the listener in the constructor).
  bool _loading = false;

  /// When the current load began — the switch stopwatch. The gap between songs
  /// is the number people actually feel, so the log states it outright rather
  /// than leaving it to be worked out from two timestamps.
  DateTime _loadStartedAt = DateTime.now();

  /// Whether the track now loading is meant to START PLAYING once its source is
  /// ready (a tap / skip / auto-advance), as opposed to being merely cued (the
  /// cold-start restore, which sits paused at a saved position). `just_audio`
  /// only reports `playing == true` AFTER play() is called — which is after the
  /// resolve+setUrl, seconds later — so until then the play/pause button showed
  /// PLAY even though the song was opened to play (the "tap a song, it opens on
  /// the play button, not pause" report). While this is set and we're still
  /// loading, the button reports PLAYING optimistically, so a tapped song shows
  /// pause the instant it opens. Cleared by an explicit pause and by restore().
  bool _intendPlaying = false;

  /// Set by an explicit [stop] (notification swiped away, headset STOP, app
  /// swiped out of recents, queue cleared) and cleared by the next [playAt].
  /// Only then is the engine's idle reported as idle — which is what makes
  /// audio_service tear the notification down. See [reportedState].
  bool _stopped = false;

  /// A ceiling on any single `setUrl`. A JioSaavn CDN redirect (or a googlevideo
  /// URL) can connect and then deliver nothing — `setUrl` never returns, no error
  /// fires, and the track sits at 0:00 with `--:--` forever (the "waited minutes
  /// and it never played" report). On timeout the source is treated as failed, so
  /// the play ladder falls through to the next source and, in the end, to video.
  static const _setUrlTimeout = Duration(seconds: 12);

  /// Backstop for a source that LOADS but then never plays: `setUrl` returns,
  /// `play()` is called, no error ever fires — yet the position stays at 0:00,
  /// buffering forever (the "waited minutes, stuck at 0:00, never switched to
  /// video" report). The `setUrl` timeout above only catches a source that never
  /// finishes loading; this catches one that loaded and then stalled. Armed when
  /// a track is told to play; disarmed the instant the clock actually moves. If
  /// it fires, the source is dead → fall into video (or skip), same as an audio
  /// failure. Generous enough to clear the resolve+buffer ladder on a slow
  /// network before it trips.
  static const _stallDeadline = Duration(seconds: 22);
  Timer? _stallTimer;

  /// A much shorter backstop for playing OFFLINE: a stream that buffers dry with
  /// no connection (the network dropped mid-song, and there's no local copy)
  /// never recovers, so there's no reason to wait out the long deadline. Switch
  /// to the cached-songs backup within a few seconds.
  static const _offlineStallDeadline = Duration(seconds: 6);
  Timer? _offlineStallTimer;

  /// Arm the stall backstop for the track at [token]. Cancels any prior arming.
  /// On fire: if this is still the current track, we asked it to play, we're not
  /// in Theater, and the clock is still pinned at ~0 — the source loaded but
  /// produced no audio, so hand off to video (or skip).
  void _armStall(int token) {
    _stallTimer?.cancel();
    _stallTimer = Timer(_stallDeadline, () {
      if (token != _loadToken || videoMode) return;
      final t = current;
      if (t == null || t.missing || t.audioUnplayable) return;
      // Only a source we WANTED playing that never moved is a stall — a user
      // pause legitimately sits at 0, and must not be skipped.
      if (!_player.playing) return;
      if (_player.position > const Duration(seconds: 1)) return;
      mlog('play',
          'STALL: "${t.title}" loaded but stuck at 0:00 for ${_stallDeadline.inSeconds}s → video/skip');
      unawaited(_failIntoVideoOrSkip(t, token));
    });
  }

  void _cancelStall() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _offlineStallTimer?.cancel();
    _offlineStallTimer = null;
  }

  /// The offline buffering backstop fired. If we're genuinely offline and still
  /// stuck buffering a song we want to play, switch away FAST — mark it a miss
  /// and skip to the next cached song, which cascades to the offline backup when
  /// nothing in the queue is cached. A slow ONLINE buffer is left alone.
  void _failOfflineStall() {
    _offlineStallTimer = null;
    if (isOnline() || videoMode || !_player.playing) return;
    if (_player.processingState != ProcessingState.buffering) return;
    final t = current;
    if (t == null || t.missing) return;
    mlog('play',
        'OFFLINE STALL: "${t.title}" stuck buffering with no connection ${_offlineStallDeadline.inSeconds}s → next cached / offline backup');
    onOfflineMiss?.call();
    _skipUnplayable(t);
  }

  /// Whether the player can stream googlevideo URLs directly on this device:
  /// null = not yet known, true = works, false = refused (use download-and-play
  /// straight away). Learned once per session so we don't retry a dead path on
  /// every track.
  bool? _directStreamOk;

  // Default off, so a finished list rolls on into the next saved playlist
  // (all → loop this one · one → repeat the song) — the home-tab flow.
  RepeatMode repeat = RepeatMode.off;
  bool shuffle = false;
  final _rng = Random();

  /// While Theater is open the video carries the sound, so the audio player is
  /// cued and seeked but never told to play, and it does not auto-advance. On
  /// leaving Theater the controller resumes it at the video's position.
  bool get videoMode => _videoMode;
  set videoMode(bool on) {
    // Entering Theater: arm the handoff guard. When video_player starts it
    // grabs audio focus, which the OS reports to us as an interruption — our
    // OWN video, which _handleInterruption would otherwise "pause" a second
    // after it started (the "plays a second then stops" bug). Swallow that one
    // event; a real interruption (an actual call) comes later, unarmed.
    if (on && !_videoMode) _swallowHandoff = true;
    if (!on) _swallowHandoff = false;
    if (on) _cancelStall(); // Theater drives the sound; audio sits cued at 0
    _videoMode = on;
  }

  bool _videoMode = false;

  /// Whether songs played via the download fallback are kept for offline
  /// afterwards (the automatic offline backup). Kept in sync with the listener's
  /// setting; off means play-and-forget. Manual "Save offline" is unaffected.
  bool autoBackup = true;

  /// One-shot: absorbs the single focus-loss the audio→video handoff produces.
  /// ponytail: swallows exactly the first interruption per Theater session; a
  /// device that never emits that handoff event would let one real call slip
  /// through unpaused — acceptable versus the video stopping every time.
  bool _swallowHandoff = false;

  /// Re-arm the audio-focus handoff swallow. Entering Theater arms it once (the
  /// setter above), but every video (re)load — a skip, an auto-advance, a
  /// quality change — restarts video_player, which grabs audio focus again and
  /// re-emits the same handoff interruption; without re-arming, _handleInterruption
  /// pauses the video a beat after it started (the "plays a second then stops"
  /// bug, recurring on every song after the first).
  void armVideoHandoff() {
    if (_videoMode) _swallowHandoff = true;
  }

  void setRepeat(RepeatMode mode) => repeat = mode;

  /// Turn shuffle on/off. Shuffle REORDERS the queue itself (current song kept
  /// first), so the "up next" list the listener sees is the order that actually
  /// plays — the old random-bag jumped around while the queue view stayed in
  /// original order, which never matched. Turning it off restores the original
  /// order, keeping anything added while shuffled. Playback then just steps
  /// linearly through whichever order is in effect.
  void setShuffle(bool on) {
    if (on == shuffle) return;
    shuffle = on;
    if (_queue.isEmpty) return; // nothing to reorder; a later setQueue does it
    if (on) {
      _applyShuffle(lead: _index);
    } else {
      _restoreOrder();
    }
    _publishQueue();
  }

  /// The queue's order before shuffle, so turning shuffle off can restore it.
  /// Null when not shuffled. Not persisted — shuffle is a per-session mode, so
  /// after a restart a shuffled queue simply stays in its shuffled order.
  List<Track>? _unshuffledOrder;

  void _applyShuffle({required int lead}) {
    if (_queue.isEmpty) return;
    _unshuffledOrder = List.of(_queue);
    final shuffled = shuffledWithLead(_queue, lead, _rng);
    _queue
      ..clear()
      ..addAll(shuffled);
    _index = 0; // the lead song is first
  }

  void _restoreOrder() {
    final orig = _unshuffledOrder;
    _unshuffledOrder = null;
    if (orig == null) return;
    final curr = current;
    _queue
      ..clear()
      ..addAll(reconcileUnshuffled(orig, _queue));
    _index = curr == null ? 0 : _queue.indexWhere((t) => identical(t, curr));
    if (_index < 0) _index = 0;
  }

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);
  double get speed => _player.speed;

  /// Set the output volume (0..1) — used by the Recap's mute toggle. Kept as the
  /// listener's base level; the crossfade fader multiplies on top of it.
  Future<void> setVolume(double v) async {
    _userVolume = v.clamp(0.0, 1.0);
    await _applyVolume();
  }

  // ── crossfade (opt-in; 0 = off, the default) ───────────────────────────────
  // Eases the outgoing track's volume down over its last N seconds and the
  // incoming track's up over its first N. A pure volume fade on the one player —
  // no overlap, no second source — so it never touches the queue/advance/media
  // -session logic. When [crossfadeSeconds] is 0 the fader multiplier stays 1
  // and playback is byte-for-byte what it was.
  int crossfadeSeconds = 0;
  void setCrossfade(int s) {
    crossfadeSeconds = s.clamp(0, 12);
    if (crossfadeSeconds == 0) _resetFade();
  }

  double _userVolume = 1.0; // the listener's chosen level
  double _fadeMul = 1.0; // 0..1 crossfade multiplier
  Timer? _fadeTimer;
  bool _fadingOut = false;
  String? _fadedInItem; // media id we've already faded in, so it runs once

  Future<void> _applyVolume() =>
      _player.setVolume((_userVolume * _fadeMul).clamp(0.0, 1.0));

  void _resetFade() {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _fadingOut = false;
    _fadeMul = 1.0;
    _applyVolume();
  }

  void _startFadeIn() {
    _fadeTimer?.cancel();
    _fadingOut = false;
    if (crossfadeSeconds <= 0) {
      _fadeMul = 1.0;
      _applyVolume();
      return;
    }
    final total = crossfadeSeconds * 1000;
    final start = DateTime.now();
    _fadeMul = 0.0;
    _applyVolume();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 80), (t) {
      final e = DateTime.now().difference(start).inMilliseconds;
      _fadeMul = (e / total).clamp(0.0, 1.0);
      _applyVolume();
      if (e >= total) {
        _fadeMul = 1.0;
        _applyVolume();
        t.cancel();
      }
    });
  }

  void _startFadeOut() {
    if (_fadingOut || crossfadeSeconds <= 0) return;
    _fadingOut = true;
    _fadeTimer?.cancel();
    final total = crossfadeSeconds * 1000;
    final startMul = _fadeMul;
    final start = DateTime.now();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 80), (t) {
      final e = DateTime.now().difference(start).inMilliseconds;
      _fadeMul = (startMul * (1 - e / total)).clamp(0.0, 1.0);
      _applyVolume();
      if (e >= total) t.cancel();
    });
  }

  /// Drive the crossfade off the position stream: fade a fresh track in, and
  /// begin fading out once it's inside its last [crossfadeSeconds]. A no-op when
  /// crossfade is off. Called from the position listener.
  void _tickCrossfade(Duration pos) {
    if (crossfadeSeconds <= 0 || videoMode || !_player.playing) return;
    final itemId = mediaItem.value?.id;
    if (itemId != null && itemId != _fadedInItem && pos < const Duration(seconds: 2)) {
      _fadedInItem = itemId;
      _startFadeIn();
    }
    final dur = _player.duration;
    if (dur != null) {
      final remaining = dur - pos;
      if (remaining > Duration.zero &&
          remaining <= Duration(seconds: crossfadeSeconds)) {
        _startFadeOut();
      }
    }
  }

  List<Track> get tracks => List.unmodifiable(_queue);
  int get currentIndex => _index;
  Track? get current => _index >= 0 && _index < _queue.length ? _queue[_index] : null;
  AudioPlayer get player => _player;

  /// Replace the whole queue and start at [startIndex].
  Future<void> setQueue(List<Track> tracks, {int startIndex = 0}) async {
    _queue
      ..clear()
      ..addAll(tracks);
    if (shuffle && _queue.isNotEmpty) {
      // Shuffle is on (e.g. Shuffle-play a list): reorder into play order with
      // the chosen song leading, so the queue shown is the order that plays.
      _applyShuffle(lead: startIndex);
      startIndex = 0;
    } else {
      _unshuffledOrder = null;
    }
    _publishQueue();
    await playAt(startIndex);
  }

  /// Add to the end without disturbing what is playing.
  /// Merge tracks into the queue, skipping songs already in it. Returns how
  /// many were actually added.
  ///
  /// [sameSong] rather than a plain id compare, and the difference is the whole
  /// reason anyone merges. A song met in a YouTube list knows its video id; the
  /// same song arriving from a Spotify import knows only a title and an artist
  /// until the queue reaches it. Comparing ids alone, those are two different
  /// songs — so every overlapping song came through twice, in exactly the
  /// situation two lists overlap in.
  ///
  /// Never the title alone: a cover shares it, and swallowing a cover as a
  /// duplicate of the song it covers is its own bug.
  int addAll(List<Track> tracks) {
    final added = <Track>[];
    for (final t in tracks) {
      if (_queue.any((have) => sameSong(have, t))) continue;
      if (added.any((have) => sameSong(have, t))) continue;
      added.add(t);
    }
    if (added.isEmpty) return 0;
    _queue.addAll(added);
    _publishQueue();
    return added.length;
  }

  /// Insert [tracks] right AFTER the current song — Spotify's "play next" / the
  /// manual queue. Returns how many landed.
  ///
  /// [manual] is a song the listener just asked for by name, from a menu. It
  /// goes in EVEN IF the queue already holds it somewhere: tapping "Add to
  /// queue" on a song further down the playlist you are playing means "play
  /// that next", and the dedupe below used to drop it on the floor while the
  /// toast still said it had been added — the "add to queue does nothing for
  /// some songs" report. Carrying a prepared manual queue across a new context
  /// is the other caller, and that one still skips what the new queue holds,
  /// or every overlapping song would arrive twice.
  int insertNext(List<Track> tracks, {bool manual = false}) {
    final toAdd = <Track>[];
    for (final t in tracks) {
      if (!manual && _queue.any((have) => sameSong(have, t))) continue;
      if (toAdd.any((have) => sameSong(have, t))) continue;
      toAdd.add(t);
    }
    if (toAdd.isEmpty) return 0;
    final at = (_queue.isEmpty ? 0 : _index + 1).clamp(0, _queue.length);
    _queue.insertAll(at, toAdd);
    _publishQueue();
    return toAdd.length;
  }

  /// Reorder the queue, keeping the currently-playing track current.
  void moveTrack(int from, int to) {
    if (from < 0 || from >= _queue.length || to < 0 || to >= _queue.length) return;
    final moved = _queue.removeAt(from);
    _queue.insert(to, moved);
    // Follow the current track to its new position so nothing restarts.
    if (from == _index) {
      _index = to;
    } else if (from < _index && to >= _index) {
      _index -= 1;
    } else if (from > _index && to <= _index) {
      _index += 1;
    }
    _publishQueue();
  }

  /// Restore a saved queue at [index]/[position] WITHOUT playing — a cold start
  /// has no user gesture yet, so the track is loaded and seeked, and the first
  /// tap on Play resumes it exactly where it stopped.
  Future<void> restore(List<Track> tracks, int index, Duration position) async {
    if (tracks.isEmpty) return;
    _queue
      ..clear()
      ..addAll(tracks);
    _index = index.clamp(0, tracks.length - 1);
    _publishQueue();

    final token = ++_loadToken;
    final track = _queue[_index];
    mlog('restore', 'restore idx=$_index "${track.title}" pos=${position.inMilliseconds}ms');
    _setMediaItem(track, buffering: true);

    final online = isOnline();
    var videoId = track.videoId;
    _setMediaItem(track, buffering: false);
    // _loading stops the playbackEventStream listener from skipping this track
    // if the cue errors (a cued source that fails is not an unplayable song —
    // we just fall through, and cold start has no gesture to skip on anyway).
    _loading = true;
    _intendPlaying = false; // cold start cues at the saved position, paused
    try {
      var cued = false;

      // Offline: only a cached file (videoId-keyed) can resume.
      if (!online) {
        if (videoId != null &&
            await audioCache.isCached(videoId) &&
            await (await audioCache.fileFor(videoId)).exists()) {
          await _player.setFilePath((await audioCache.fileFor(videoId)).path);
          cued = true;
          mlog('restore', 'offline cued from cache id=$videoId');
        } else {
          mlog('restore', 'offline, nothing cached — left idle');
          return; // transport still works; first Play does nothing until online
        }
      } else {
        // 1. Cached bytes on disk (needs videoId).
        if (videoId != null &&
            await audioCache.isCached(videoId) &&
            await (await audioCache.fileFor(videoId)).exists()) {
          await _player.setFilePath((await audioCache.fileFor(videoId)).path);
          cued = true;
          mlog('restore', 'cued from cache id=$videoId');
        }
        // 1b. Kept from an earlier listen. The same lookup the play path uses,
        //     so reopening the app resumes from a local file rather than
        //     resolving and streaming the song over again — and it is what
        //     makes a restart work with no connection at all.
        if (!cued) {
          for (final k in _songKeys(track)) {
            final name = prewarmName(k);
            if (!await audioCache.isCached(name)) continue;
            await _player.setFilePath((await audioCache.fileFor(name)).path);
            cued = true;
            mlog('restore', 'cued from kept "${track.title}"');
            break;
          }
        }
        // 2. JioSaavn cue (primary; title only, no autoplay on cold start).
        if (!cued && await _playViaJioSaavn(track, token, play: false)) {
          if (token != _loadToken) return;
          cued = true;
          mlog('restore', 'cued via jiosaavn "${track.title}"');
        }
        // 3+4. YouTube fallback — need a videoId (search by name if missing).
        if (!cued) {
          if (videoId == null) {
            videoId = await _resolver.ensureVideoId(track);
            if (token != _loadToken) return;
            // An import arrives with no videoId, and the thumbnail is derived
            // from it — so until now this song had no picture to show and the
            // notification kept the previous one.
            if (videoId != null) _setMediaItem(track, buffering: true);
          }
          if (videoId != null && _directStreamOk != false) {
            final url = await _resolver.audioUrl(videoId);
            if (token != _loadToken) return;
            if (url != null) {
              try {
                await _player.setUrl(url, headers: _resolver.playbackHeaders);
                cued = true;
                _directStreamOk = true;
                mlog('restore', 'cued via direct stream id=$videoId');
              } catch (e) {
                mlog('restore', 'direct cue failed id=$videoId: ${e.toString().split("\n").first}');
                _directStreamOk = false;
              }
            }
          }
          // Deliberately NO full-download cue here. A cold start must be quick,
          // and a download is served at ~playback speed — minutes for one song,
          // and on a device where streaming is refused it just fails slowly (the
          // "reopened the app, waited two minutes, nothing played" report). If
          // the fast paths above miss, leave the engine idle: pressing Play then
          // resolves the song from scratch (see PlayerController.toggle), which
          // also routes a video-only song straight to its video.
        }
      }
      if (token != _loadToken) return;
      if (!cued) {
        mlog('restore', 'could not cue "${track.title}" — left idle');
        return;
      }
      if (position > Duration.zero) await _player.seek(position);
    } catch (e) {
      mlog('restore', 'FAILED "${track.title}" error=${e.toString().split("\n").first} — left cued');
      /* leave it cued; the transport still works */
    } finally {
      _endLoading(token);
    }
  }

  /// The load for [token] is over — and the media session is told AT ONCE.
  ///
  /// While [_loading] the broadcast deliberately reports the new song at zero
  /// and the state as loading (so the outgoing song's figures never show
  /// against the incoming one). Clearing the flag without saying so left that
  /// standing until something else happened to publish — see the playingStream
  /// listener above for what that cost.
  void _endLoading(int token) {
    if (token != _loadToken || !_loading) return;
    _loading = false;
    mlog('SWITCH',
        'READY in ${DateTime.now().difference(_loadStartedAt).inMilliseconds}ms');
    _broadcastState(_player.playbackEvent);
  }

  Future<void> playAt(int index) async {
    if (index < 0 || index >= _queue.length) {
      mlog('play', 'playAt($index) out of range (queue=${_queue.length}) — ignored');
      return;
    }
    // NEVER PLAY A BLOCKED SONG, however the queue arrived here. _nextPlayable
    // guards next, previous, the end of a track and the pre-warm — but a list
    // played from its own Play button, or a song tapped in a list, comes
    // STRAIGHT to playAt. Found on a phone: Liked Songs holding one blocked
    // song played it, flatly contradicting what the Blocked screen promises
    // ("not in a mix, not on the radio, not when a playlist reaches them").
    if (BlocklistService.instance.isBlocked(_queue[index])) {
      _index = index;
      final allowed = _nextPlayable(forward: true, loop: false);
      if (allowed != null && allowed != index) return playAt(allowed);
      mlog('play', 'playAt($index) refused — blocked, and nothing here can play');
      onNotice?.call('Everything here is blocked. Unblock something to play it.');
      await pause();
      return;
    }
    _index = index;
    _stopped = false;
    _loadStartedAt = DateTime.now();
    final token = ++_loadToken;
    final track = _queue[index];
    mlog('play', 'playAt($index) "${track.title}" videoId=${track.videoId} token=$token');
    mlog('SWITCH',
        'BEGIN idx=$index "${track.title}" vid=${track.videoId} token=$token | '
        'BEFORE reset: playerPos=${_player.position.inMilliseconds}ms '
        'item=${mediaItem.value?.id} itemDur=${mediaItem.value?.duration?.inMilliseconds}ms '
        'videoMode=$videoMode videoMinimized=$videoMinimized coolingDown=${_resolver.coolingDown}');

    // A minimized video (a video-only song playing in the mini bar) is tied to
    // the song it belongs to. Moving to ANY new song — a tap, prev/next, or that
    // clip ending — ends it here, in the ONE place every song change funnels
    // through, so the mini video is torn down and video mode cleared BEFORE the
    // short-circuit below decides how to play the new song. Without this, video
    // mode would linger and the next (audio) song would cue silently.
    if (videoMinimized) {
      onExitMiniVideo?.call();
      videoMinimized = false;
      videoMode = false;
    }

    // Silence the outgoing track and zero its clock up front. Until the new
    // source loads, just_audio keeps PLAYING the previous one and reporting its
    // position — so the header and art changed to the new song while the old one
    // kept playing and its timeline kept ticking (worst on an unplayable track,
    // which resolves for a beat before it skips, and on any switch for as long
    // as the resolve takes — the "took 2 seconds and didn't reset" report).
    //
    // PAUSED AND REWOUND, NOT STOPPED. stop() does more than silence the song:
    // just_audio takes the engine to idle and DESTROYS the native player, and
    // the next song has to build one again under the same id. When the teardown
    // was slow or failed — a phone under load, a system that delayed the call —
    // the rebuild was refused ("Platform player … already exists") and the song
    // simply never loaded. Pausing silences the outgoing track just as well and
    // a seek to zero resets its clock, without destroying a player we are about
    // to use again a moment later. While [_loading] is set the broadcast
    // reports position/length as the new song's anyway (see _broadcastState).
    _loading = true;
    _intendPlaying = true; // a tap/skip/auto-advance opens the song to PLAY
    _videoPos = Duration.zero; // reset the video clock so the timeline restarts
    _cancelStall(); // a new load supersedes any pending stall check
    _broadcastState(_player.playbackEvent); // flip the button to pause at once
    await _player.pause();
    // NOT AWAITED. Rewinding a stream makes just_audio re-buffer at position
    // zero — measured at ~370ms on a real phone (12:49:13 on the Redmi) — and
    // every millisecond of it is spent on the song we are about to throw away,
    // before the new one is even asked for. The clock still resets, we just
    // stop queueing behind it; while [_loading] is set the broadcast reports
    // the new song's position anyway, and the new source starts at zero.
    unawaited(_player.seek(Duration.zero).catchError((_) {
      /* nothing loaded yet — there is no clock to rewind */
    }));
    if (token != _loadToken) {
      mlog('SWITCH', 'SUPERSEDED during reset token=$token — aborting (a newer tap won)');
      return; // a newer tap superseded us while the old song was being silenced
    }

    _setMediaItem(track, buffering: true);
    mlog('SWITCH',
        'AFTER reset: playerPos=${_player.position.inMilliseconds}ms '
        'item=${mediaItem.value?.id} itemDur=${mediaItem.value?.duration?.inMilliseconds}ms '
        '(timeline should now read 0 for the new song)');

    final online = isOnline();
    var videoId = track.videoId;

    // ── Offline: only what's already cached can play (cache is videoId-keyed) ──
    if (!online) {
      // Local playback from here; the online resolve's loading guard doesn't
      // apply, and the returns below don't run its finally, so clear it now.
      _loading = false;
      // EVERYTHING WE ACTUALLY HOLD, not just the videoId file. This asked
      // only the videoId-keyed cache, and a song kept from the primary source
      // has no videoId at all — so with no connection the app skipped past
      // songs that were sitting on the disk, and "offline" meant almost
      // nothing. Measured on the Redmi: `offline id=cl0a3i2wFcc cached=false`
      // for a song played off that very disk a minute earlier.
      File? local;
      if (videoId != null) {
        final f = await audioCache.fileFor(videoId);
        if (await audioCache.isCached(videoId) && await f.exists()) local = f;
      }
      if (local == null) {
        for (final k in _songKeys(track)) {
          if (!await audioCache.isCached(prewarmName(k))) continue;
          local = await audioCache.fileFor(prewarmName(k));
          break;
        }
      }
      mlog('play', 'offline "${track.title}" local=${local != null}');
      if (local == null) {
        onOfflineMiss?.call();
        return _skipUnplayable(track);
      }
      _setMediaItem(track, buffering: false);
      try {
        await _player.setFilePath(local.path);
        await _startIfWanted();
        mlog('play', 'offline setFilePath+play ok "${track.title}"');
      } catch (e) {
        mlog('play', 'offline setFilePath FAILED "${track.title}" error=$e → skip');
        return _skipUnplayable(track);
      }
      return;
    }

    // ── Online ──
    _setMediaItem(track, buffering: false);
    // Already known this session to be video-only (its audio failed before) and
    // we still hold its videoId — go straight to Theater instead of grinding
    // through the same failing audio attempts again. This is what makes a
    // recurring video-only song open the video INSTANTLY, so it never feels like
    // a network stall. Background (onAudioNeedsVideo returns false) still resolves
    // audio normally so a locked phone isn't yanked into video.
    if (track.audioUnplayable && track.videoId != null && !videoMode) {
      _endLoading(token); // returning before the try/finally
      if (onAudioNeedsVideo != null && onAudioNeedsVideo!(track)) {
        mlog('play', 'known video-only "${track.title}" → straight to video');
        return;
      }
      // Background: no screen to show video on — but we can still play its SOUND
      // by streaming the muxed (video+audio) file through the audio engine, which
      // IS the media service and keeps going behind a locked screen. Only if that
      // has no stream do we step PAST it (kept in place — it plays as video the
      // moment the app is in front again; _advance skips it via _playableNow).
      if (!inForeground) {
        if (await _playMuxedInBackground(track, token)) return;
        mlog('play', 'video-only "${track.title}" in background, no muxed → skip, keep for video');
        unawaited(_advance());
        return;
      }
      track.audioUnplayable = false; // no nav in front (rare) — resolve as usual
    }
    // _loading tells the event-stream listener not to skip this track while
    // we're still resolving it — a source's async "Source error" (or a stale one
    // from a prior attempt) must not skip the song out from under the fallbacks.
    _loading = true;
    // Backstop: whichever source wins below, if it loads but never leaves 0:00
    // this fires and hands off to video/skip. Disarmed the moment the clock
    // moves (positionStream) or a source errors. Not armed in Theater (the video
    // carries the sound; audio legitimately sits cued at 0).
    if (!videoMode) _armStall(token);
    try {
      // 1. Instant replay if we already have the bytes on disk (needs videoId).
      if (videoId != null) {
        final file = await audioCache.fileFor(videoId);
        if (await audioCache.isCached(videoId) && await file.exists()) {
          try {
            await _player.setFilePath(file.path);
            await _startIfWanted();
            mlog('play', 'played from cache id=$videoId');
            return;
          } catch (e) {
            mlog('play', 'cache play failed id=$videoId: ${e.toString().split("\n").first} — re-fetch');
          }
        }
      }

      // 1a. Kept from an earlier listen. Step 1 can only look a song up by
      //     videoId, which the primary source never has — so without this a
      //     song you have played a hundred times still streamed every time.
      String? keptName;
      for (final k in _songKeys(track)) {
        if (await audioCache.isCached(prewarmName(k))) {
          keptName = prewarmName(k);
          break;
        }
      }
      if (keptName == null) {
        mlog('play', 'kept miss "${track.title}" keys=${_songKeys(track)}');
      }
      if (keptName != null) {
        final kept = await audioCache.fileFor(keptName);
        try {
          await _player.setFilePath(kept.path);
          await _startIfWanted();
          mlog('play', 'played from kept "${track.title}"');
          mlog('SWITCH', 'KEPT "${track.title}" straight off disk');
          return;
        } catch (e) {
          mlog('play', 'kept file failed "${track.title}": '
              '${e.toString().split("\n").first} — resolving');
        }
      }

      // 1b. Pulled by the prewarm while the song before this one played: the
      //     same bytes the source below would fetch, already on disk.
      final warmKey = _songKeys(track).firstWhere(
          (k) => _prewarmed.containsKey(k),
          orElse: () => songKey(track) ?? '');
      final warm = _prewarmed[warmKey];
      final warmHere = warm != null && await warm.exists();
      // A MISS IS THE INTERESTING CASE and it used to say nothing at all: the
      // switch simply took the slow path and the log looked normal. Say why.
      if (!warmHere) {
        mlog('play', 'prewarm miss "${track.title}" key=$warmKey '
            'inMap=${warm != null} held=${_prewarmed.length}');
      }
      if (warmHere) {
        try {
          await _player.setFilePath(warm.path);
          await _startIfWanted();
          mlog('play', 'played from prewarm "${track.title}"');
          mlog('SWITCH', 'PREWARMED "${track.title}" straight off disk');
          // 'play_source': cache / jiosaavn / youtube, fired once per real play at
          // each of this function's success returns — not the restore/cue-only
          // path above (play: false), which isn't a listen. Measures how much
          // actual playback leans on the YouTube fallback vs JioSaavn's direct
          // CDN, since nothing did before this.
          FirebaseService.track('play_source', {'source': 'cache'});
          // These bytes were about to be swept. They are a whole song, already
          // downloaded and just listened to — keep them, under the cache's own
          // ceiling, and the next play of this song is a local file read.
          if (warmKey.isNotEmpty && autoBackup) {
            unawaited(audioCache.markCached(prewarmName(warmKey)));
          }
          return;
        } catch (e) {
          mlog('play', 'prewarm file failed "${track.title}": '
              '${e.toString().split("\n").first} — resolving');
        }
      }

      // 2. JioSaavn — the primary source. A direct CDN URL that plays instantly
      //    in the player, with none of YouTube's PO-token/IP-lock/rate-limit
      //    problems, and it needs only the song name (no videoId). Falls through
      //    to YouTube when the song isn't in JioSaavn's (Indian-heavy) catalogue.
      if (await _playViaJioSaavn(track, token)) {
        FirebaseService.track('play_source', {'source': 'jiosaavn'});
        return;
      }

      // ── YouTube fallback — now we need a videoId (search by name if needed) ──
      if (videoId == null) {
        mlog('play', 'no JioSaavn match — searching YouTube by name "${track.searchQuery}"');
        videoId = await _resolver.ensureVideoId(track);
        if (token != _loadToken) return;
        // See above: the art is derived from the videoId, so an imported track
        // has none to show until this point.
        if (videoId != null) _setMediaItem(track, buffering: true);
      }
      if (videoId == null) {
        // YouTube refusing us: nothing here can play right now — move on to a
        // song that can (JioSaavn's are untouched by the limit).
        if (_resolver.rateLimited) return _skipTransient(track, token);
        mlog('play', 'no source (JioSaavn miss + no videoId) for "${track.title}" → skip');
        mlog('SWITCH', 'NO-SOURCE "${track.title}" → skip');
        return _skipUnplayable(track);
      }

      // Does this video even HAVE audio? An empty set — and NOT just a rate-limit
      // blip — means it's video-only, so switch to video RIGHT AWAY instead of
      // grinding through direct → progressive → download (all of which read the
      // same manifest and would fail the same way) before finally offering video.
      // That grind is exactly the "why is it stuck?" wait. (audioCandidates is
      // memoised — prewarm already fetched it — so this costs nothing.)
      final audioStreams = await _resolver.audioCandidates(videoId);
      if (token != _loadToken) return;
      mlog('SWITCH',
          'audioCandidates "${track.title}" → ${audioStreams.length} streams, '
          'rateLimited=${_resolver.rateLimited} coolingDown=${_resolver.coolingDown}');
      if (audioStreams.isEmpty && !_resolver.rateLimited) {
        mlog('play', 'no audio streams for "${track.title}" → straight to video');
        mlog('SWITCH', 'NO-AUDIO "${track.title}" → video fallback');
        await _failIntoVideoOrSkip(track, token);
        return;
      }
      // Cooling down / rate-limited AND no cached streams: the video needs
      // YouTube just as much, so don't grind and don't park — step past this
      // song until the limit clears and play the next one that can.
      if (audioStreams.isEmpty) return _skipTransient(track, token);

      // 3. Stream the googlevideo URL DIRECTLY through the player — instant, no
      //    disk — UNLESS we've already learned it doesn't work on this device.
      //    On some devices/networks the player's native HTTP is refused by
      //    googlevideo ("Source error") even for AAC-LC, while youtube_explode's
      //    Dart HTTP reaches it fine. Then we skip straight to download so every
      //    track doesn't waste time failing here.
      // A video we can fall back to: don't spend the extra client round-trips
      // chasing audio — reach the video sooner (the "took too long to switch to
      // video" report).
      final canShowVideo =
          inForeground && onAudioNeedsVideo != null && track.videoId != null;
      if (_directStreamOk != false) {
        var candidates = audioStreams;
        if (candidates.isNotEmpty) {
          if (await _tryCandidates(videoId, candidates, token)) {
            _directStreamOk = true;
            FirebaseService.track('play_source', {'source': 'youtube'});
            return;
          }
          // The first client's ranked list already spans codecs; a SECOND client
          // is worth trying ONLY when there's no video to fall back to, since a
          // refusal is usually per-IP (every client 403s) and the retry just
          // delays the video.
          if (!canShowVideo) {
            final more = await _resolver.audioCandidates(videoId, skip: {candidates.first.client});
            if (token != _loadToken) return;
            if (more.isNotEmpty && await _tryCandidates(videoId, more, token)) {
              _directStreamOk = true;
              FirebaseService.track('play_source', {'source': 'youtube'});
              return;
            }
          }
        }
        if (token != _loadToken) return;
        if (_directStreamOk == null) {
          mlog('play', 'direct streaming refused by player on this device — trying progressive, then video');
        }
        _directStreamOk = false;
      }

      // 4. Progressive stream through Dart HTTP — plays as bytes arrive, so it
      //    starts almost at once instead of waiting for a whole file that
      //    googlevideo serves at ~playback speed (the "audio takes minutes while
      //    video is instant" report).
      if (await _playViaProgressive(videoId, track, token)) {
        FirebaseService.track('play_source', {'source': 'youtube'});
        return;
      }
      if (token != _loadToken) return;

      // Rate-limited by YouTube mid-ladder: step past this song (marked, not
      // dropped) to the next that can play — JioSaavn songs are unaffected, and
      // the sweep is bounded so a wholly-YouTube queue comes to rest.
      if (_resolver.rateLimited) return _skipTransient(track, token);

      // A song we can show as VIDEO (canShowVideo, computed above) should switch
      // to it NOW, not after a slow full-file download: that download is served
      // at ~playback speed, so trying it first made switching to video take over
      // a minute. The full download stays the last resort ONLY when there is no
      // video to show — in the background, or a song with no muxed stream —
      // where it's the one path left before skipping.
      if (!canShowVideo) {
        // 5. Download the bytes with youtube_explode (its Dart HTTP works where
        //    the player's doesn't) and play the local file — and cache it.
        if (await _playViaDownload(videoId, track, token)) {
          FirebaseService.track('play_source', {'source': 'youtube'});
          return;
        }
        if (token != _loadToken) return;
      }
      // Every fast audio path failed — hand off to video (or skip if none).
      await _failIntoVideoOrSkip(track, token);
    } finally {
      _endLoading(token);
    }
  }

  /// Resolve the track on JioSaavn and play its direct CDN URL (starting
  /// playback unless [play] is false, or Theater owns the sound). Returns true
  /// Resolve a track's audio AHEAD of the tap, so playing it is instant. Mirrors
  /// the play path's order — JioSaavn first (the primary), YouTube only on a miss
  /// — and populates each source's memo, so the actual play reuses this one
  /// resolve instead of doing its own. It therefore adds no work when the song is
  /// played; only when a browsed list is never opened. Best-effort and silent:
  /// offline, already-cached, or any failure just leaves the play path to resolve
  /// as it always did.
  /// The artist to VERIFY a JioSaavn match against, or null when there's none we
  /// trust. A title-parsed artist is trusted outright. An uploader-derived one
  /// is trusted ONLY when the video title also names them — an indie single like
  /// "Long Time No See - Taimour Baig" (where the uploader IS the artist) — but
  /// NOT a label channel ("T-Series"), whose name never appears in a song title.
  /// This is what lets us reject a wrong same-title JioSaavn recording and fall
  /// back to the exact video's own audio, WITHOUT pushing every label-uploaded
  /// Bollywood song off JioSaavn (which would defeat the JioSaavn-first design).
  String? _artistForMatch(Track t) {
    final a = (t.artist ?? '').trim();
    if (a.isEmpty) return null;
    if (!t.artistIsUploader) return a;
    return titleNamesArtist(t.title, a) ? a : null;
  }

  /// A track we opened by its exact video id, with an artist we trust
  /// ([_artistForMatch]), should only accept a JioSaavn match that agrees on
  /// that artist — otherwise it's a wrong same-title recording and the exact
  /// video is the truth. The video is our fallback, so refusing costs nothing
  /// but a slower-but-right start.
  bool _requireArtist(Track t) => t.videoId != null && _artistForMatch(t) != null;

  /// Pre-warm the song the queue will advance to — and if THAT one turns out
  /// to be unplayable right now, the one after it, a few hops — so the natural
  /// end of this song lands on a song that plays: no gap, no dead song tried
  /// first, in the background as much as the foreground. Each hop is one
  /// resolve; a marked song is stepped over by [nextPlayableIndex] itself.
  Future<void> prewarmNext() async {
    for (var hop = 0; hop < 3; hop++) {
      final i = nextPlayableIndex;
      if (i == null || i == _index) return;
      final t = _queue[i];
      await prewarm(t);
      if (_playableNow(t)) return;
    }
  }

  Future<void> prewarm(Track track) async {
    try {
      final videoId = track.videoId;
      if (videoId != null &&
          await audioCache.isCached(videoId) &&
          await (await audioCache.fileFor(videoId)).exists()) {
        return; // bytes already on disk — the play is instant anyway
      }
      // A track picked from JioSaavn search already carries the exact URL the
      // play path will use — no search needed, just the bytes.
      final hint = track.saavnUrl;
      if (hint != null) return _prefetchAudio(track, hint);
      // Primary: JioSaavn (memoised). A hit means YouTube is never used, so stop.
      // Keep the duration gate even for an uploader single (see _playViaJioSaavn)
      // so a wrong-length cover of the same title is refused here too — else this
      // warm memoises the wrong URL and the play path reuses it.
      final js = await _jiosaavn.audioUrl(
        track.title,
        artist: _artistForMatch(track),
        seconds: track.seconds,
        requireArtist: _requireArtist(track),
        // We hold the exact video whenever there's a videoId, so refuse a
        // length-mismatched JioSaavn match instead of playing a different-length
        // recording over the real song — audio then always matches the video.
        strictLength: track.videoId != null,
      );
      if (js != null) return _prefetchAudio(track, js);
      // Backing off after a rate limit — do NOT warm YouTube; a prewarm request
      // during the limit only restarts its clock. A JioSaavn miss under the
      // back-off means this song can't play right now (audio AND video both
      // need YouTube), so mark it: the queue advances past it to one that can,
      // and it gets its chance back when the limit clears.
      if (_resolver.coolingDown) return _markTransient(track);
      // JioSaavn miss → YouTube WILL be used, so warming it is not wasted.
      final vid = videoId ?? await _resolver.ensureVideoId(track);
      if (vid == null) return _markTransient(track); // nothing found (or the search was refused)
      // Warm the next song's audio candidates — MEMOISED, so the actual play (or
      // the play-path's own video-only check) reuses this resolve instead of a
      // second round-trip, making the switch fast whether it ends up audio or
      // video. Deliberately NOT marking audioUnplayable here: an empty result
      // can be a transient network failure as well as a genuine video-only song,
      // and pinning a good song to video for the whole session on one bad
      // moment is worse than a slightly slower first play. The play path decides
      // (and marks) video-only at the tap, where it's certain.
      final cands = await _resolver.audioCandidates(vid);
      if (cands.isEmpty) {
        // No audio: refused (rate-limited), or genuinely video-only. Video-only
        // still plays (Theater / muxed in the background); refused — or nothing
        // muxed either — can't, so mark it and let the queue step past.
        if (_resolver.rateLimited) return _markTransient(track);
        final muxed = await _resolver.muxedVariants(vid);
        if (muxed.isEmpty) return _markTransient(track);
        // Video-only AND warmable: pull its file now. This is the song that
        // used to arrive late — see [_prefetchMuxed]. Mark it too: the muxed
        // list answering while the audio list is empty is a real video-only
        // song, not a network blip, and the play then goes straight to the
        // video (or the prefetched muxed file in the background) instead of
        // grinding the whole audio ladder first.
        track.audioUnplayable = true;
        await _prefetchMuxed(vid, muxed);
        return;
      }
      // The big switch gap is here: a song JioSaavn doesn't have pays the whole
      // YouTube stream/download ladder AT the skip. Warming the candidates above
      // still leaves the bytes to fetch. So fetch them NOW, during the current
      // song — it's the same file the skip would download anyway, just earlier,
      // and the next play then reuses it as an instant local file (setFilePath).
      // Gated to the offline-backup setting so a play-and-forget user isn't made
      // to keep it; markCached only after a COMPLETE download, so an interrupted
      // warm never leaves a truncated file behind to be played.
      if (autoBackup) {
        final file = await audioCache.fileFor(vid);
        if (!(await audioCache.isCached(vid) && await file.exists())) {
          if (await _resolver.downloadTo(vid, file, video: false)) {
            await audioCache.markCached(vid);
          }
        }
      }
    } catch (_) {/* best-effort */}
  }

  /// The JioSaavn CDN URL for a track, or null if it's not in the catalogue —
  /// the same resolution the play path uses, exposed so an offline SAVE can pull
  /// the fast CDN file instead of the slow on-device YouTube stream.
  /// Fast search over JioSaavn for the results list (no YouTube scrape). The
  /// hits carry no videoId — it resolves on play, exactly like any other
  /// JioSaavn-first track. Empty on failure, so the caller falls back to YouTube.
  Future<List<Track>> jioSaavnSearch(String query) async {
    return _dedupHits(await _jiosaavn.search(query));
  }

  /// The catalogue's trending songs for a language — see JioSaavnService.trending.
  Future<List<Track>> jioSaavnTrending(String language) async {
    return _dedupHits(await _jiosaavn.trending(language));
  }

  /// Albums and playlists matching a search — see JioSaavnService.lists.
  Future<List<SaavnList>> jioSaavnLists(String query) => _jiosaavn.lists(query);

  /// An artist's real catalogue for the artist screen (many distinct songs),
  /// falling back to the plain song search when the artist page can't be reached
  /// — so it's never worse than the old behaviour. See JioSaavnService.artistSongs.
  Future<List<Track>> jioSaavnArtistSongs(String name, {int page = 0}) async {
    final artist = _dedupHits(await _jiosaavn.artistSongs(name, page: page));
    if (artist.isNotEmpty) return artist;
    // Fall back to the plain search only for the first page; a later empty page
    // just means the catalogue is exhausted.
    return page == 0 ? jioSaavnSearch(name) : const [];
  }

  // De-duplicate by song name — JioSaavn returns the same title as many album
  // and compilation versions, which otherwise fill the queue with the same
  // song over and over (see songTitleKey). Keep the first (best-ranked) of each.
  List<Track> _dedupHits(
      List<({String title, String? artist, String? image, int? seconds, String? url, String? album})> hits) {
    final pos = <String, int>{}; // title key → its index in [out]
    final keptAlbum = <String, String?>{}; // the album we kept for that title
    final out = <Track>[];
    Track toTrack(({String title, String? artist, String? image, int? seconds, String? url, String? album}) h) =>
        Track(title: h.title, artist: h.artist, artUrl: h.image, seconds: h.seconds)
          ..saavnUrl = h.url;
    for (final h in hits) {
      final key = songTitleKey(h.title);
      if (key.isEmpty) continue;
      final at = pos[key];
      if (at == null) {
        pos[key] = out.length;
        keptAlbum[key] = h.album;
        out.add(toTrack(h));
      } else if (isCompilationAlbum(keptAlbum[key]) && !isCompilationAlbum(h.album)) {
        // JioSaavn returns the same song several times — compilation entries
        // ("World Music Day - Best Of Bollywood", "Best Of <artist>") often rank
        // ABOVE the original release, and their cover is a generic collage, not
        // the film/album art. When the original turns up later, swap it in so the
        // cover (and the recording) come from the real release. See the curl in
        // the commit: "Tum Hi Ho" surfaced as a compilation before Aashiqui 2.
        keptAlbum[key] = h.album;
        out[at] = toTrack(h);
      }
    }
    return out;
  }

  /// A compilation / "best of" release rather than an original album — its cover
  /// is a generic collage, so an original of the same song is preferred for the
  /// artwork. Matched loosely on the album name.
  @visibleForTesting
  static bool isCompilationAlbum(String? album) {
    if (album == null || album.isEmpty) return false;
    final a = album.toLowerCase();
    const hints = [
      'best of', 'hits', 'collection', 'trending', 'chartbuster', 'top ',
      'mashup', 'nonstop', 'non stop', 'non-stop', 'greatest', 'compilation',
      'classics', 'world music day', 'dil se dance', 'love songs', 'jukebox',
      'party mix', 'bollywood', 'romantic',
    ];
    return hints.any(a.contains);
  }

  Future<String?> jioSaavnAudioUrl(Track track) => _jiosaavn.audioUrl(
        track.title,
        artist: track.artistIsUploader ? null : track.artist,
        seconds: track.seconds,
        requireArtist: _requireArtist(track),
        // We hold the exact video whenever there's a videoId, so refuse a
        // length-mismatched JioSaavn match instead of playing a different-length
        // recording over the real song — audio then always matches the video.
        strictLength: track.videoId != null,
      );

  /// Fetch and store a track's length when it has a videoId but none recorded —
  /// a song saved before the length was ever fetched. Without it the length gate
  /// is off and a different-length JioSaavn recording plays over the real song,
  /// so healing the replay of an old saved song depends on this. Set once (never
  /// over an existing value), best-effort, and skipped entirely for the common
  /// case (length already known, or a JioSaavn-search track with no videoId).
  Future<void> _ensureLength(Track track) async {
    final vid = track.videoId;
    if (vid == null || (track.seconds != null && track.seconds! > 0)) return;
    final s = await _resolver.videoLength(vid);
    if (s != null && s > 0) track.seconds = s;
  }

  /// once playing/cued (or superseded by a newer track); false when JioSaavn has
  /// no match, so the caller falls back to YouTube.
  /// The file a song is KEPT in once it has been heard, and the name the
  /// pull-ahead already uses — so a song pulled early and a song kept after
  /// listening are the same file, never two copies.
  ///
  /// It cannot be the cache's usual key. That is the videoId, and the primary
  /// source resolves by NAME with no videoId at all, so every song played from
  /// it was invisible to the cache and nothing you listened to was ever kept.
  String? _keptName(Track track) {
    final key = songKey(track);
    return key == null ? null : prewarmName(key);
  }

  /// EVERY KEY THIS SONG COULD HAVE BEEN FILED UNDER.
  ///
  /// [songKey] prefers the videoId, and a track GAINS a videoId part way
  /// through its life — the resolver fills it in the first time the song is
  /// looked up on YouTube, and a radio queue arrives carrying ids a search
  /// result did not have. So a song pulled ahead (or kept) while it was still
  /// nameless is filed under `q:title|artist`, and the next play asks for
  /// `<videoId>` and finds nothing: it downloads a song that was already on
  /// disk, which is exactly the miss measured on 24 Oct 2026
  /// (`key=5PoptCZnS6A`, kept as the name key). Looking under both names costs
  /// one map read and makes the hit rate what it was supposed to be.
  List<String> _songKeys(Track track) {
    final keys = <String>[];
    final id = track.videoId;
    if (id != null && id.isNotEmpty) keys.add(id);
    final named = nameKey(track.title, track.artist);
    if (named != null && !keys.contains(named)) keys.add(named);
    return keys;
  }

  /// The file currently being written by a streaming play, which the sweep
  /// must not delete out from under the download.
  String? _writingName;
  StreamSubscription<double>? _writeWatch;

  /// PLAY IT AND KEEP IT, IN ONE FETCH.
  ///
  /// `setUrl` streams and keeps nothing: the bytes arrive, play once and are
  /// gone, so the same song streamed again from scratch every time and nothing
  /// you had actually listened to worked offline. just_audio's
  /// LockCachingAudioSource is the same single download, written to disk as it
  /// plays — the part already heard AND the rest of the song, which keeps
  /// coming down even while paused. No second request, no extra data.
  ///
  /// It is marked cached only when the download REALLY finishes: just_audio
  /// writes to a `.part` file and renames on completion, so a song abandoned
  /// halfway can never be mistaken for a complete one and played truncated.
  Future<void> _setStreamingSource(Track track, String url) async {
    final name = _keptName(track);
    // "Off keeps the app from using storage on its own" — so when automatic
    // backup is off we stream and keep nothing, exactly as before. Writing the
    // file anyway would be using their storage against the switch they set.
    if (name == null || !autoBackup) {
      await _player.setUrl(url).timeout(_setUrlTimeout);
      return;
    }
    final file = await audioCache.fileFor(name);
    // A LEFTOVER THAT NOBODY VOUCHED FOR IS NOT A SONG. LockCachingAudioSource
    // trusts an existing cache file to be complete — it only ever creates one
    // by renaming its own finished `.part`. The pull-ahead writes this same
    // filename directly, so a pull cancelled mid-song can leave a truncated
    // file here, and serving that would play a song that stops early. Anything
    // the cache has not marked complete is deleted before we start.
    if (await file.exists() && !audioCache.isCachedSync(name)) {
      try {
        await file.delete();
      } catch (_) {/* gone already, or in use — the source will re-fetch */}
    }
    final source = LockCachingAudioSource(Uri.parse(url), cacheFile: file);
    _writingName = name;
    await _writeWatch?.cancel();
    _writeWatch = source.downloadProgressStream.listen((p) {
      if (p < 1.0) return;
      unawaited(audioCache.markCached(name));
      mlog('play', 'kept "${track.title}" offline');
      unawaited(_writeWatch?.cancel());
      _writeWatch = null;
    }, onError: (Object e) {
      // THE DOWNLOAD DIED, THE SONG DID NOT. just_audio writes to a `.part`
      // and renames it when the bytes are all here; if that file went away
      // underneath it — Clear offline, an eviction, the prewarm sweep — the
      // rename throws PathNotFoundException. With no handler the stream error
      // has nowhere to go and the zone turns it into a FATAL crash, in the
      // middle of listening, over a file nobody asked to keep. Playback holds
      // (ExoPlayer still has the handle); the song simply is not kept.
      mlog('play', 'keep failed "${track.title}": ${e.toString().split("\n").first}');
      unawaited(_writeWatch?.cancel());
      _writeWatch = null;
      if (_writingName == name) _writingName = null;
    });
    await _player.setAudioSource(source).timeout(_setUrlTimeout);
  }

  Future<bool> _playViaJioSaavn(Track track, int token, {bool play = true}) async {
    // Fast path: a track picked from JioSaavn search already carries its exact
    // media URL, so play it straight away — no second search/resolve round-trip
    // (the delay people felt after searching). A stale URL just falls through to
    // a fresh resolve below.
    final hint = track.saavnUrl;
    if (hint != null) {
      try {
        if (token != _loadToken) return true;
        await _setStreamingSource(track, hint);
        if (token != _loadToken) return true;
        if (play) await _startIfWanted();
        mlog('play', 'jiosaavn hint ${play ? "playing" : "cued"} "${track.title}"');
        return true;
      } catch (e) {
        track.saavnUrl = null; // don't retry a URL that just failed (or timed out)
        mlog('play', 'jiosaavn hint failed "${track.title}" — re-resolving: ${e.toString().split("\n").first}');
      }
    }
    try {
      // Back-fill the length of a song saved BEFORE it was fetched (Liked /
      // Mixes / History from an older build), so replaying it now resolves
      // against the length gate instead of missing it and playing the wrong
      // recording — the fix has to reach the replay path, not just fresh opens.
      await _ensureLength(track);
      // NOT track.artist when that is the uploader's channel: JioSaavn is
      // searched for "<title> <artist>", so "Kesariya T-Series" finds nothing,
      // and scoring a hit against a channel name reads every real result as a
      // wrong-artist cover. The title alone resolves it. See Track.
      // The duration gate stays ON, even for a lone uploader single. Dropping it
      // (to let the best-titled match play when on-device YouTube is flaky) let a
      // same-title JioSaavn COVER — a different song, wrong length — play when the
      // real track isn't in JioSaavn's catalogue: the "wrong audio" bug. With the
      // gate on, that cover is refused and we fall through to the exact YouTube
      // video (the id we already hold), or safely skip if even that fails. A
      // wrong song is worse than a slower-but-right one. See jiosaavn length gate.
      final url = await _jiosaavn.audioUrl(
        track.title,
        artist: _artistForMatch(track),
        seconds: track.seconds,
        requireArtist: _requireArtist(track),
        // We hold the exact video whenever there's a videoId, so refuse a
        // length-mismatched JioSaavn match instead of playing a different-length
        // recording over the real song — audio then always matches the video.
        strictLength: track.videoId != null,
      );
      if (url == null) return false;
      if (token != _loadToken) return true; // superseded — stop, don't skip
      mlog('play', 'jiosaavn setUrl "${track.title}"');
      await _setStreamingSource(track, url); // plain CDN — no headers
      if (token != _loadToken) return true;
      if (play) await _startIfWanted();
      mlog('play', 'jiosaavn ${play ? "playing" : "cued"} "${track.title}" '
          'state=${_player.processingState.name}');
      return true;
    } catch (e) {
      mlog('play', 'jiosaavn play failed "${track.title}": ${e.toString().split("\n").first}');
      return false;
    }
  }

  /// Fetch a track's audio with youtube_explode into the cache and cue the local
  /// file (starting playback unless [play] is false, or Theater owns the sound).
  /// Returns true once cued/playing (or superseded by a newer track).
  Future<bool> _playViaDownload(String videoId, Track track, int token,
      {bool play = true}) async {
    try {
      final file = await audioCache.fileFor(videoId);
      final have = await audioCache.isCached(videoId) && await file.exists();
      if (!have) {
        mlog('play', 'download-and-play: fetching bytes id=$videoId');
        final ok = await _resolver.downloadTo(videoId, file, video: false);
        if (!ok) {
          mlog('play', 'download-and-play FAILED to fetch id=$videoId');
          return false;
        }
        // The automatic offline backup: remember this song only when it's on.
        // Off means play-and-forget — the file stays on disk untracked and a
        // later cache clear removes it (clear() sweeps the dir, not just ids).
        // ponytail: tiny orphan for a play-once-via-download song; download is
        // the fallback path so it's rare, and Clear offline wipes it.
        if (autoBackup) await audioCache.markCached(videoId);
      }
      if (token != _loadToken) return true; // superseded — stop, don't skip
      final size = await file.exists() ? await file.length() : -1;
      mlog('play', 'download-and-play: file ready id=$videoId bytes=$size — setFilePath');
      await _player.setFilePath(file.path);
      if (play) await _startIfWanted();
      mlog('play', 'download-and-play ${play ? "playing" : "cued"} id=$videoId '
          'playing=${_player.playing} state=${_player.processingState.name}');
      return true;
    } catch (e) {
      mlog('play', 'download-and-play error id=$videoId: ${e.toString().split("\n").first}');
      return false;
    }
  }

  /// Stream the audio PROGRESSIVELY through Dart HTTP — the stack that reaches
  /// googlevideo on devices where the player's own (ExoPlayer) HTTP is refused,
  /// which otherwise forces a full download before playback. That download is
  /// served at roughly playback speed, so it took as long as the song ("audio
  /// takes minutes while video is instant"). Streaming plays as bytes arrive.
  /// Returns false on any failure so the caller falls back to download-and-play.
  Future<bool> _playViaProgressive(String videoId, Track track, int token,
      {bool play = true}) async {
    try {
      final src = await _resolver.bestAudioSource(videoId);
      if (src == null || token != _loadToken) return false;
      await _player.setAudioSource(
          _ProgressiveAudioSource(src.url, src.headers, src.total, src.mime));
      if (token != _loadToken) return true;
      if (play) await _startIfWanted();
      mlog('play', 'progressive ${play ? "playing" : "cued"} "${track.title}"');
      return true;
    } catch (e) {
      mlog('play', 'progressive failed "${track.title}": ${e.toString().split("\n").first}');
      return false;
    }
  }

  /// Try each candidate stream in the player until one plays. Returns true once
  /// a stream loads (and, off Theater, starts) — or if the load was superseded
  /// by a newer track (stale token), so the caller stops without skipping.
  /// False means every candidate failed and the caller should try another
  /// client or skip the song.
  Future<bool> _tryCandidates(String videoId,
      List<({String url, Map<String, String> headers, String client})> candidates,
      int token) async {
    for (final c in candidates) {
      if (token != _loadToken) return true; // superseded — stop, don't skip
      try {
        mlog('play', 'setUrl id=$videoId client=${c.client} host=${Uri.tryParse(c.url)?.host}');
        // Send the client User-Agent so googlevideo serves the same stream it
        // handed us (default UA → 403 "Source error").
        await _player.setUrl(c.url, headers: c.headers).timeout(_setUrlTimeout);
        if (token != _loadToken) return true;
        // In Theater the video plays the sound; the audio is only cued so
        // leaving Theater can resume it instantly at the right spot.
        await _startIfWanted();
        mlog('play', 'playing id=$videoId via ${c.client} '
            'playing=${_player.playing} state=${_player.processingState.name}');
        return true;
      } catch (e) {
        mlog('play', 'candidate failed id=$videoId client=${c.client}: '
            '${e.toString().split("\n").first} — next');
      }
    }
    return false;
  }

  /// How long a song stays stepped-past when YouTube refused it outside a
  /// known back-off window (no cooldown end to borrow).
  static const _transientSkip = Duration(minutes: 2);

  /// Mark [track] unplayable right now — until YouTube's back-off ends — never
  /// `missing`: the limit clears, and a song dropped for a passing 429 would
  /// never come back.
  void _markTransient(Track track) {
    track.skipUntil = _resolver.cooldownUntil ?? DateTime.now().add(_transientSkip);
    mlog('play', 'unplayable right now "${track.title}" — stepped past until ${track.skipUntil}');
  }

  /// This song can't play RIGHT NOW — audio and video both need YouTube and
  /// YouTube is refusing us — so mark it (see [_markTransient]) and move straight
  /// on to the next song that CAN play, in the foreground as much as the
  /// background: a tapped dead song moves on within a couple of seconds instead
  /// of parking on a paused screen. Bounded to one sweep of the queue; when
  /// nothing is left to try, pause and say why (onRateLimited).
  void _skipTransient(Track track, int token) {
    _markTransient(track);
    _endLoading(token);
    // The room's song is not this device's to change — see [inJam]. It waits,
    // and the timeline puts it back in step when the limit clears.
    final next = inJam ? null : _nextPlayable(forward: true, loop: repeat == RepeatMode.all);
    if (next != null &&
        next != _index &&
        keepLooking(queueLength: _queue.length, skipsSoFar: _rateLimitSkips)) {
      _rateLimitSkips++;
      mlog('SWITCH',
          'TRANSIENT-SKIP "${track.title}" → idx=$next ($_rateLimitSkips/${_queue.length - 1})');
      unawaited(playAt(next));
      return;
    }
    mlog('play', 'nothing else can play right now — pausing on "${track.title}"');
    unawaited(_player.pause());
    onRateLimited?.call();
  }

  /// Called when the whole current queue is unplayable AND the phone is offline:
  /// fall back to the offline backup (every cached song) so the listener is
  /// never left stuck on a track that cannot play without a network. Returns
  /// true if backup playback started. Set by the controller.
  Future<bool> Function()? onOfflineExhausted;

  /// Give every song marked unplayable this session another chance — called
  /// when the connection recovers, since most such marks are weak-network blips
  /// rather than songs that are truly gone. Republishes so the queue drops the
  /// stale "Could not find" labels at once.
  void clearMissing() {
    var any = false;
    for (final t in _queue) {
      if (t.missing) {
        t.missing = false;
        any = true;
      }
    }
    if (any) _publishQueue();
  }

  /// Skip a track that can't play. If that empties the queue while offline, jump
  /// to the offline backup rather than stopping in silence.
  /// Neither audio nor video could play the current song (video fallback also
  /// failed) — mark it and move on, exactly as an audio-only failure would.
  void skipCurrentUnplayable() {
    final t = current;
    if (t == null) return;
    // YouTube refusing us is a passing state, not a dead song — step past it
    // for now rather than dropping it from the queue.
    if (rateLimited) return _skipTransient(t, _loadToken);
    _skipUnplayable(t);
  }

  /// Audio can't play this track. If we hold a videoId the muxed VIDEO still can,
  /// so remember it needs video (never re-ground for audio, never lost) and:
  /// in the FOREGROUND open it in Theater right away; in the BACKGROUND (no video
  /// there) step PAST it — kept in the queue — onto the next audio-playable track.
  /// With no videoId there's nothing to play, so drop it.
  Future<void> _failIntoVideoOrSkip(Track track, int token) async {
    final vid = track.videoId;
    if (vid != null) {
      // YouTube is refusing us: the video needs it exactly as the audio did, so
      // opening Theater would only fail slower (12s). Step past for now.
      if (_resolver.rateLimited) return _skipTransient(track, token);
      // No muxed stream either (memoised manifest — no extra request): nothing
      // can play this song, so skip NOW instead of watching a video fail.
      final muxed = await _resolver.muxedVariants(vid);
      if (token != _loadToken) return;
      if (_resolver.rateLimited) return _skipTransient(track, token);
      if (muxed.isEmpty) {
        mlog('play', 'no audio and no video streams for "${track.title}" → skip');
        return _skipUnplayable(track);
      }
      track.audioUnplayable = true; // learned: this song needs video
      // Cleared here (not just in the caller's finally) because the UI is about
      // to load the video and this playAt is done — leaving it set would block
      // the event-stream skip guard against the wrong track.
      _endLoading(token);
      if (onAudioNeedsVideo != null && onAudioNeedsVideo!(track)) {
        mlog('play', 'no audio → switching to video "${track.title}"');
        FirebaseService.track('play_source', {'source': 'youtube'});
        return;
      }
      // Background: play the muxed file's sound through the audio engine (the
      // media service, so it survives a locked screen); only skip if there's no
      // muxed stream. Kept in place either way — plays as video once in front.
      mlog('play', 'no audio in background → try muxed audio, else skip "${track.title}"');
      unawaited(() async {
        if (await _playMuxedInBackground(track, token)) {
          FirebaseService.track('play_source', {'source': 'youtube'});
          return;
        }
        unawaited(_advance());
      }());
      return;
    }
    mlog('play', 'no audio and no video for "${track.title}" → skip');
    _skipUnplayable(track);
  }

  /// songKey → audio bytes already on disk, pulled by the prewarm. At most a
  /// couple at a time: each new pull drops every file that is neither itself
  /// nor the song currently playing.
  final Map<String, File> _prewarmed = {};

  /// The song a pull is running for. A pull for a different song replaces it,
  /// which cancels the old one — a skip must not leave the song nobody is
  /// waiting for still downloading.
  String? _pullingKey;

  /// The filename a prewarmed audio file is kept under. Hashed because a song
  /// key can be a NAME (`q:title|artist`, with characters a filename cannot
  /// take), and prefixed with a DOT because that is the one character a video
  /// id cannot contain: the sweep deletes by this prefix, and a saved song
  /// whose id merely began with the same letters ("pre_abc1234" is a perfectly
  /// legal id) would otherwise be deleted out from under its owner. Being
  /// outside id-space also keeps these files out of the offline index, so they
  /// are never listed, counted or evicted as saved songs — Clear offline
  /// sweeps them with everything else in the directory.
  @visibleForTesting
  static String prewarmName(String songKey) {
    // FNV-1a, NOT String.hashCode. These files outlive the process now that a
    // song you have listened to is kept, and Dart does not promise hashCode is
    // the same in the next run — a name that changes at restart is a song
    // silently downloaded all over again, and an orphan left on disk. This is
    // the same number on every run, every platform.
    var h = 0x811c9dc5;
    for (final unit in songKey.codeUnits) {
      h = ((h ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'pre.${h.toRadixString(16)}';
  }

  /// PULL THE NEXT SONG'S BYTES, NOT JUST ITS ADDRESS.
  ///
  /// Resolving a song ahead of time only ever saved the lookup; the player
  /// still opened a connection and waited for its first buffer at the gap
  /// between two songs, which is where the whole wait was. JioSaavn is a plain
  /// CDN, so its file comes down in a fraction of a song — fetch it during the
  /// previous one and the switch is a local file read.
  ///
  /// The same bytes either way, moved earlier. Best-effort in every direction:
  /// no pull while one is running for another song, none for a song already
  /// saved offline (a file read already), and a failure just leaves the play
  /// path to stream as it always did.
  Future<void> _prefetchAudio(Track track, String url) async {
    final key = songKey(track);
    if (key == null || _prewarmed.containsKey(key) || _pullingKey == key) return;
    if (_songKeys(track).any((k) => audioCache.isCachedSync(prewarmName(k)))) {
      return; // already kept from an earlier listen, under either name
    }
    if (prewarmName(key) == _writingName) {
      return; // the song playing is already writing this very file
    }
    final vid = track.videoId;
    if (vid != null &&
        await audioCache.isCached(vid) &&
        await (await audioCache.fileFor(vid)).exists()) {
      return; // already on disk as a saved song
    }
    _pullingKey = key;
    try {
      final file = await audioCache.fileFor(prewarmName(key));
      final ok = await _resolver.downloadUrlTo(url, file,
          cancelled: () => _pullingKey != key);
      if (!ok || _pullingKey != key) return;
      _prewarmed[key] = file;
      mlog('play', 'prewarm: audio ready "${track.title}" bytes=${await file.length()}');
    } catch (_) {/* best-effort */} finally {
      if (_pullingKey == key) _pullingKey = null;
      await _dropPrewarmed(keep: key);
    }
  }

  /// Delete every pulled-ahead file except [keep], the one the player may be
  /// reading right now — the song playing — and the muxed file waiting for a
  /// video-only song.
  ///
  /// It sweeps the directory too, not just this run's map: the map is memory,
  /// so after a restart nothing claims the files the last run left and nothing
  /// would ever delete them. They are not in the offline index either, so the
  /// cache's own eviction does not see them — this is the only thing that does.
  Future<void> _dropPrewarmed({required String keep}) async {
    final current =
        _index >= 0 && _index < _queue.length ? songKey(_queue[_index]) : null;
    final live = <String>{};
    for (final k in _prewarmed.keys.toList()) {
      if (k == keep || k == current) {
        live.add(_prewarmed[k]!.path);
        continue;
      }
      final f = _prewarmed.remove(k);
      final name = f?.uri.pathSegments.last;
      // Kept songs belong to the cache now, which has its own ceiling and its
      // own eviction — this sweep only owns the pulls nobody kept.
      if (name != null && audioCache.isCachedSync(name)) continue;
      try {
        await f?.delete();
      } catch (_) {/* already gone */}
    }
    final mux = _muxedReady?.file.path;
    if (mux != null) live.add(mux);
    try {
      await for (final e in (await audioCache.fileFor('x')).parent.list()) {
        final name = e.path.split('/').last;
        // A kept song is the cache's to evict, and the file a streaming play
        // is writing right now (plus just_audio's `.part` for it) must survive
        // or the download dies mid-song.
        if (!isPrewarmFile(name) ||
            live.contains(e.path) ||
            audioCache.isCachedSync(name) ||
            (_writingName != null && name.startsWith(_writingName!))) {
          continue;
        }
        try {
          await e.delete();
        } catch (_) {/* already gone */}
      }
    } catch (_) {/* a sweep is never worth an error */}
  }

  /// A file this class pulled ahead, rather than a song saved offline. Both
  /// shapes are outside the space of video ids — the only thing the offline
  /// index holds — so nothing saved can ever match.
  @visibleForTesting
  static bool isPrewarmFile(String name) =>
      name.startsWith('pre.') || name.endsWith('.mux');

  /// The cache key a prewarmed muxed file is kept under. A dot cannot appear in
  /// a YouTube video id, so this file can never be taken for the song's cached
  /// AUDIO — and it is never added to the cache index, so the offline library
  /// neither lists it nor counts it against the ceiling.
  @visibleForTesting
  static String muxedKey(String videoId) => '$videoId.mux';

  /// The one video-only song whose muxed file is already on disk, waiting for
  /// [_playMuxedInBackground] to play it.
  ({String id, File file})? _muxedReady;
  bool _muxedPulling = false;

  /// PULL A VIDEO-ONLY SONG'S FILE WHILE THE SONG BEFORE IT IS STILL PLAYING.
  ///
  /// A song with no audio stream is played in the background from its muxed
  /// (video+audio) file, and starting that meant opening a multi-megabyte video
  /// over the network at the one moment nothing can cover the wait — the gap
  /// between two songs. Warming its URL does not help: the delay is the bytes,
  /// not the address. So fetch them here instead, during the previous song,
  /// where the wait costs nothing and the file is ready the instant it is
  /// needed.
  ///
  /// It is the same traffic either way — the lowest-quality variant, the one
  /// [_playMuxedInBackground] would have streamed — moved earlier rather than
  /// added, and only ever for the next song. The previous pull is deleted as
  /// this one lands, so at most one of these files is on disk; Clear offline
  /// sweeps the directory, so neither outlives the cache.
  Future<void> _prefetchMuxed(String videoId, List<({String label, String url})> muxed) async {
    if (_muxedPulling || _muxedReady?.id == videoId || muxed.isEmpty) return;
    _muxedPulling = true;
    try {
      final file = await audioCache.fileFor(muxedKey(videoId));
      if (!await file.exists()) {
        // Lowest quality: this file is wanted for its SOUND, so the smallest
        // picture carrying it is the cheapest way to have it — and it is the
        // variant the background play picks anyway.
        if (!await _resolver.downloadTo(videoId, file, video: true, quality: muxed.last.label)) {
          mlog('play', 'prewarm: muxed pull failed id=$videoId');
          return;
        }
      }
      final old = _muxedReady;
      _muxedReady = (id: videoId, file: file);
      if (old != null && old.id != videoId) {
        try {
          await old.file.delete();
        } catch (_) {/* already gone */}
      }
      mlog('play', 'prewarm: muxed file ready for video-only id=$videoId '
          'bytes=${await file.length()}');
    } catch (_) {/* best-effort */} finally {
      _muxedPulling = false;
    }
  }

  /// Play a video-only song's audio in the BACKGROUND by streaming its muxed
  /// (video+audio) URL through the audio engine — just_audio plays the file's
  /// audio track and, being the media service, keeps going behind a locked
  /// screen where video_player cannot. Foreground still opens Theater (video);
  /// this is only for when there's no screen to show it on. Returns false when
  /// there's no muxed stream (caller then skips, keeping the song for video).
  ///
  /// ponytail: streams the muxed file, so it pulls the video bytes too for
  /// audio we alone need — picks the LOWEST quality to keep that small; a
  /// separate audio extraction would save bandwidth but this reuses the same
  /// stream Theater already resolves.
  Future<bool> _playMuxedInBackground(Track track, int token) async {
    final vid = track.videoId;
    if (vid == null) return false;
    // Pulled by prewarm while the last song played: no manifest, no download,
    // no buffering — this starts as fast as any local file.
    final ready = _muxedReady;
    final local = ready != null && ready.id == vid && await ready.file.exists() ? ready.file : null;
    if (token != _loadToken) return true; // superseded by a newer play — handled
    String? url;
    if (local == null) {
      final variants = await _resolver.muxedVariants(vid);
      if (token != _loadToken) return true;
      if (variants.isEmpty) return false;
      url = variants.last.url; // lowest quality = least bandwidth
    }
    _loading = true; // protect from the event-stream skip while we set up
    try {
      if (local != null) {
        await _player.setFilePath(local.path);
      } else {
        await _player.setUrl(url!, headers: _resolver.playbackHeaders).timeout(_setUrlTimeout);
      }
      if (token != _loadToken) return true;
      await _startIfWanted();
      _endLoading(token);
      mlog('play', 'video-only "${track.title}" → muxed audio in background');
      mlog('SWITCH', 'BG-MUXED "${track.title}" playing audio from the muxed '
          '${local != null ? "file (prewarmed)" : "stream"}');
      return true;
    } catch (e) {
      _loading = false;
      mlog('play', 'muxed background audio failed "${track.title}": ${e.toString().split("\n").first}');
      return false;
    }
  }

  /// The app went to the background while a video-only song was handed to the
  /// video (Theater / mini video) — the OS stops that video, and nothing else
  /// was told to play, so the song never started. After a beat (Theater's own
  /// exit settles first), if nothing is sounding, play its muxed sound through
  /// the audio engine — the same path a song that turned video-only in the
  /// background takes.
  Future<void> rescueVideoOnlyInBackground() async {
    await Future.delayed(const Duration(milliseconds: 1500));
    final t = current;
    if (inForeground || t == null || !t.audioUnplayable || t.videoId == null) return;
    if (!_intendPlaying || _player.playing || (isVideoPlaying?.call() ?? false)) return;
    onExitMiniVideo?.call();
    videoMode = false;
    await _playMuxedInBackground(t, _loadToken);
  }

  void _skipUnplayable(Track track) {
    track.missing = true;
    _publishQueue();
    final playable = _queue.where((t) => !t.missing).length;
    mlog('play', 'skipUnplayable "${track.title}" — $playable/${_queue.length} still playable');
    if (playable > 0) {
      skipToNext();
      return;
    }
    // Nothing left in this queue. Offline → hand off to the backup of cached
    // songs; the callback restarts the queue with those, so this cannot loop
    // (it declines when the current queue already IS the backup).
    if (!isOnline() && onOfflineExhausted != null) {
      mlog('play', 'queue exhausted offline → offline backup');
      onOfflineExhausted!().then((started) {
        if (!started) mlog('play', 'no cached songs for the offline backup — stopping');
      });
      return;
    }
    mlog('play', 'whole queue unplayable — nothing to skip to, stopping');
  }

  // ── Interruptions: calls, other apps, headphones ───────────────────────────

  /// True while playback is stopped because something else took the sound —
  /// NOT because the listener pressed pause. Only an interruption we caused is
  /// ours to undo, which is what stops a call ending from restarting music the
  /// listener had deliberately stopped.
  bool _interrupted = false;

  /// Volume before a duck, so it can be put back exactly.
  double _preDuckVolume = 1;

  /// Set by the Theater while a video is on screen. The video runs on
  /// video_player, which this handler does not own, so an interruption reaches
  /// it through here — `true` to carry on, `false` to stop.
  void Function(bool resume)? onInterruption;

  /// Whether the thing making sound right now is playing, video included.
  bool Function()? isVideoPlaying;

  /// Seek the on-screen video (Theater), so a lock-screen/Bluetooth seek moves
  /// the thing actually making sound, not the cued-and-silent audio engine.
  Future<void> Function(Duration position)? onVideoSeek;

  /// The video's live clock, pushed by the Theater so the media notification's
  /// timeline advances while the audio engine is only cued (position frozen).
  Duration _videoPos = Duration.zero;

  /// Called by the Theater / mini-bar video on each tick so the lock screen and
  /// the mini progress bar show the video's real position, duration and play
  /// state — not the cued (idle) audio engine's. The video's own duration, when
  /// known, becomes the media item's length so every timeline reads correctly.
  void updateVideoProgress(Duration position, {Duration? duration}) {
    _videoPos = position;
    if (duration != null && duration > Duration.zero) {
      final item = mediaItem.value;
      if (item != null && item.duration != duration) {
        mediaItem.add(item.copyWith(duration: duration));
      }
    }
    refreshMediaState();
  }

  Future<void> _listenForInterruptions() async {
    try {
      final session = await AudioSession.instance;
      // Headphones pulled out / Bluetooth walked away from. Every player stops
      // — never resumes: the sound is now coming out of the speaker, and
      // nobody wants their music suddenly public.
      session.becomingNoisyEventStream.listen((_) {
        mlog('audio', 'becoming noisy → pause');
        _interrupted = false;
        // In Theater the sound comes from the video, not _player — so pause()
        // alone would leave it blasting out the speaker. Stop the video too
        // (no-op outside Theater, where onInterruption is null).
        onInterruption?.call(false);
        pause();
        // A platform event channel can deliver an ERROR as well as an event,
        // and a stream error nobody handles is an app-wide crash report (see
        // the download watcher above for the same lesson). Nothing here is
        // worth more than a line in the log: the session is advisory, and
        // playback carries on without it.
      }, onError: (Object e) => mlog('audio', 'noisy stream error: $e'));
      session.interruptionEventStream.listen(_handleInterruption,
          onError: (Object e) => mlog('audio', 'interruption stream error: $e'));
    } catch (e) {
      // No session (or a platform without one) must never stop playback.
      mlog('audio', 'audio session unavailable: $e');
    }
  }

  void _handleInterruption(AudioInterruptionEvent event) {
    // The audio→video handoff's own focus grab, not a real interruption: let it
    // pass so it doesn't pause the very video it just handed off to.
    if (event.begin && _swallowHandoff) {
      _swallowHandoff = false;
      mlog('audio', 'interruption ignored: Theater handoff');
      return;
    }
    final playing =
        _player.playing || (videoMode && (isVideoPlaying?.call() ?? false));
    final step = interruptStep(
      begin: event.begin,
      canDuck: event.type == AudioInterruptionType.duck,
      // `pause` is the transient kind — a call, a navigation prompt. `unknown`
      // is Android's permanent AUDIOFOCUS_LOSS: another app is playing now.
      transient: event.type == AudioInterruptionType.pause,
      playing: playing,
      wasInterrupted: _interrupted,
    );
    mlog('audio',
        'interruption begin=${event.begin} type=${event.type.name} playing=$playing → ${step.name}');
    switch (step) {
      case InterruptStep.duck:
        _preDuckVolume = _player.volume;
        _player.setVolume(_preDuckVolume * 0.3);
      case InterruptStep.unduck:
        _player.setVolume(_preDuckVolume);
      case InterruptStep.pause:
        // Set BEFORE pausing: pause() clears the flag, since a pause is
        // normally the listener's own.
        _player.pause();
        onInterruption?.call(false);
        _interrupted = true;
      case InterruptStep.resume:
        _interrupted = false;
        if (videoMode) {
          onInterruption?.call(true);
        } else {
          _player.play();
        }
      case InterruptStep.nothing:
        break;
    }
  }

  @override
  Future<void> play() async {
    // While a spot is sounding it IS the thing playing, so the play button —
    // on screen, on the lock screen, on a headset — resumes the spot, not the
    // song waiting underneath it.
    if (adPlaying.value) {
      final ad = _adPlayer;
      if (ad != null) {
        unawaited(ad.play());
        _broadcastState(_player.playbackEvent);
        return;
      }
    }
    // Deliberate: from here on this is the listener's choice, so a later
    // interruption ending has nothing of ours to undo.
    _interrupted = false;
    _intendPlaying = true;
    // A SONG BLOCKED WHILE IT SAT PAUSED MUST NOT COME BACK on the play
    // button — on screen, on the lock screen, in the notification, over a
    // headset or Bluetooth, or from Android Auto. Those transports call
    // straight in here, nowhere near a list anyone can see. playAt refuses it
    // and moves to something that can play (or stops, and says why).
    final onDeck = current;
    if (onDeck != null && BlocklistService.instance.isBlocked(onDeck)) {
      return playAt(_index);
    }
    // In Theater the video carries the sound and the audio engine is only cued —
    // a lock-screen / Bluetooth / Android Auto play must resume the VIDEO, not
    // start the silent engine on top of it (two streams at once).
    // `onInterruption != null` is the second half of the test, not tidiness.
    // Video mode with nobody holding a video — Theater gone without handing off,
    // a hand-off that lost its race — used to make this a NO-OP: the button did
    // nothing, forever, with no way back from the notification. Falling through
    // reloads the song below, which is the recovery.
    if (videoMode && onInterruption != null) {
      onInterruption!.call(true);
      refreshMediaState();
      return;
    }
    // Nothing loaded (the source was dropped after a long pause, or the song
    // never loaded) but a song is on deck: a lock-screen / notification play
    // must reload it — `_player.play()` on an idle engine does nothing, which
    // read as a dead play button. Mirrors PlayerController.toggle().
    if (engineIdle && current != null) return playAt(_index);
    // Not awaited: see _startIfWanted. A transport play() that only returns
    // when the song ends blocks whoever pressed it — audio_service, the
    // lock screen, Android Auto — for the whole song.
    unawaited(_player.play());
  }

  @override
  Future<void> pause() async {
    if (adPlaying.value) {
      final ad = _adPlayer;
      if (ad != null) {
        await ad.pause();
        _broadcastState(_player.playbackEvent);
        return;
      }
    }
    _interrupted = false;
    _intendPlaying = false; // an explicit pause overrides the loading optimism
    // Freeze any in-progress crossfade so a pause inside the fade-out tail
    // doesn't keep ramping to silence while stopped — clearing _fadingOut lets
    // _tickCrossfade re-arm the fade from the current level on resume.
    if (crossfadeSeconds > 0) {
      _fadeTimer?.cancel();
      _fadingOut = false;
    }
    if (videoMode && onInterruption != null) {
      onInterruption!.call(false);
      refreshMediaState();
      return;
    }
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) {
    // Seeking is off while a spot plays — there is nothing to seek in, and the
    // music player underneath is holding the finished song.
    if (adPlaying.value) return Future<void>.value();
    if (videoMode) return onVideoSeek?.call(position) ?? Future<void>.value();
    // A manual seek can jump out of (or into) the crossfade tail — clear the
    // fade state so a scrub back from the end doesn't leave the volume ducked.
    if (crossfadeSeconds > 0) _resetFade();
    return _player.seek(position);
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    await _player.stop();
    _broadcastState(_player.playbackEvent); // report idle → notification down
    await super.stop();
  }

  /// Stop and empty the queue entirely — used when the listener swipes the mini
  /// player away. Clears the notification and the current item, and bumps the
  /// load token so any in-flight resolve is discarded.
  Future<void> clearQueue() async {
    if (videoMinimized) {
      onExitMiniVideo?.call();
      videoMinimized = false;
      videoMode = false;
    }
    _loadToken++;
    await stop();
    _queue.clear();
    _index = 0;
    _publishQueue();
    mediaItem.add(null);
  }

  /// Swiping the app out of the recents list stops playback and clears the
  /// notification — "remove from history = music stops", like most players.
  /// (Background playback still works while the app is merely backgrounded;
  /// this only fires on an explicit task removal.)
  @override
  Future<void> onTaskRemoved() async {
    await stop();
    // AWAITED, unlike every other state push. The home-screen widget hears
    // about playback through a stream listener nobody waits for, and the
    // process is about to end — so the widget kept showing a pause button over
    // a song that had stopped. This is the one push that must land first.
    try {
      await onPlaybackGone?.call();
    } catch (_) {/* a widget must never hold up a shutdown */}
    await super.onTaskRemoved();
    // End the process. The playback service kept it (and the Flutter engine,
    // with the tab and screens the listener had open) alive after the swipe, so
    // the next launch re-attached to that old state instead of starting at Home.
    if (Platform.isAndroid) {
      Future<void>.delayed(const Duration(milliseconds: 300), () => exit(0));
    }
  }

  /// Called once playback is over for good — the app swiped out of recents —
  /// while there is still a moment to tell anything outside the app. Awaited:
  /// see [onTaskRemoved].
  Future<void> Function()? onPlaybackGone;

  /// The index the queue would advance to next — honouring shuffle order and
  /// wrap-around under Repeat-All — so the controller can PRE-WARM that exact
  /// song while the current one plays (including the last→first wrap, which a
  /// plain forward scan misses). Null when there's nothing next.
  int? get nextPlayableIndex =>
      _nextPlayable(forward: true, loop: repeat == RepeatMode.all);

  @override
  Future<void> skipToNext() {
    // Next is off while a spot plays, except as "skip the ad" once the
    // configured seconds have passed — which is what every player that has
    // this format does.
    if (adPlaying.value) {
      return adSkippable ? skipAudioAd() : Future<void>.value();
    }
    return _advance();
  }

  /// The natural end-of-track / Next step: honours shuffle and repeat, and
  /// stops at the end when repeat is off.
  /// A natural boundary: play the spot if one is due, then advance. Any
  /// failure at all falls through to the ordinary advance, so the worst case
  /// of this whole feature is that no ad plays.
  Future<void> _advanceAfterAd() async {
    try {
      mlog('ad', 'boundary: asking (hooked=${audioAdAt != null})');
      final spec = await audioAdAt?.call();
      if (spec != null) await _playAudioAd(spec);
    } catch (_) {/* never let a promo stop the music */}
    await _advance();
  }

  /// Play one spot on the second player, with the music player left alone.
  Future<void> _playAudioAd(AudioAdSpec spec) async {
    final player = AudioPlayer(handleInterruptions: false);
    _adPlayer = player;
    _adSpec = spec;
    _adPreviousItem = mediaItem.valueOrNull;
    try {
      if (spec.assetPath != null) {
        await player.setAsset(spec.assetPath!);
      } else {
        await player.setUrl(spec.url!).timeout(const Duration(seconds: 8));
      }
      // Normalised against the music, never louder than it.
      await player.setVolume(_player.volume.clamp(0.0, 1.0));
      // The lock screen says what this is, in words, while it plays.
      mediaItem.add(MediaItem(
        id: 'mehfil-ad',
        title: spec.item.title.isEmpty ? 'Advertisement' : spec.item.title,
        artist: spec.item.subtitle.isEmpty ? 'Mehfil' : spec.item.subtitle,
        duration: player.duration ?? Duration(seconds: spec.maxSeconds),
      ));
      adPlaying.value = true;
      _broadcastState(_player.playbackEvent);
      unawaited(player.play());
      // The notification needs a fresh anchor as the spot runs, or Android has
      // nothing to extrapolate from and the bar stands still. Same ~1/s as the
      // music broadcast, for the same battery reason.
      var lastAdBroadcast = Duration.zero;
      final ticks = player.positionStream.listen((pos) {
        if ((pos - lastAdBroadcast).abs() < const Duration(milliseconds: 900)) {
          return;
        }
        lastAdBroadcast = pos;
        _broadcastState(_player.playbackEvent);
      });
      // Two ways out: the clip ends, or the configured ceiling is reached. The
      // ceiling is why a mis-encoded ten-minute "clip" cannot hold the queue.
      final done = Completer<void>();
      _adCap = Timer(Duration(seconds: spec.maxSeconds), () {
        if (!done.isCompleted) done.complete();
      });
      final sub = player.processingStateStream.listen((st) {
        if (st == ProcessingState.completed && !done.isCompleted) {
          done.complete();
        }
      });
      await done.future;
      await sub.cancel();
      await ticks.cancel();
    } catch (_) {
      /* a missing or broken clip is simply no ad */
    } finally {
      _adCap?.cancel();
      _adCap = null;
      adPlaying.value = false;
      _adSpec = null;
      _adPlayer = null;
      await player.dispose();
      final prev = _adPreviousItem;
      _adPreviousItem = null;
      if (prev != null) mediaItem.add(prev);
      // The spot's state was the last thing published; hand the notification
      // back to the music before the next song starts loading.
      _broadcastState(_player.playbackEvent);
    }
  }

  /// The listener skipped the spot (only offered once [adSkippable]).
  Future<void> skipAudioAd() async {
    final p = _adPlayer;
    if (p == null) return;
    await p.stop();
    _adCap?.cancel();
    if (_adCap != null) {
      _adCap = null;
    }
  }

  Future<void> _advance() async {
    if (_queue.isEmpty) return;
    // Shuffle reorders the queue itself (see _applyShuffle), so advancing is
    // always a linear step — the order shown is the order that plays.
    final next = _nextPlayable(forward: true, loop: repeat == RepeatMode.all);
    if (next != null) {
      await playAt(next); // clears any minimized video via its videoMinimized guard
      return;
    }
    // Nothing to advance to. If a minimized mini-bar video was playing, tear it
    // down and leave video mode HERE — the terminal branches below never reach
    // playAt, so without this the finished video would stay frozen in the mini
    // bar with video mode stuck on (and a later Play couldn't restart cleanly).
    if (videoMinimized) {
      onExitMiniVideo?.call();
      videoMinimized = false;
      videoMode = false;
    }
    if (onQueueEnd != null) {
      // End of the list, repeat off — hand off to the library chain.
      await onQueueEnd!();
    } else {
      await _player.pause();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    // There is nothing before a spot. Previous does nothing until it ends.
    if (adPlaying.value) return;
    if (_queue.isEmpty) return;
    // Restart the track if we're more than 3s in — the universal behaviour. Only
    // for audio: in video mode the engine is paused and its position is stale (it
    // holds where audio was when Theater opened), so Theater does the restart
    // from the VIDEO's position and calls this only when it wants the prev track.
    if (!videoMode && _player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final prev = _nextPlayable(forward: false, loop: repeat == RepeatMode.all);
    if (prev != null) {
      await playAt(prev);
    } else if (_queue.length <= 1 && onQueueEnd != null) {
      // A lone song (from search or a one-song link) has nothing before it, so
      // Previous replayed nothing — the "stuck on one song" case. Flow into the
      // saved library, exactly as the end of the queue does. Only for a single
      // song: Previous at the start of a real playlist still stays put, as
      // before, rather than jumping to another list.
      await onQueueEnd!();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => playAt(index);

  // ── MediaSession voice / browse surface ────────────────────────────────────

  /// "Hey Google, play Tum Se Hi on Mehfil" lands here. An empty phrase means
  /// a bare "play music on Mehfil" — resume what's loaded rather than search
  /// for nothing.
  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async {
    final q = query.trim();
    mlog('voice', 'playFromSearch "$q"');
    if (q.isEmpty) {
      if (_queue.isEmpty) return;
      await play();
      return;
    }
    await onVoicePlay?.call(q);
  }

  /// Assistants that stage a request before committing to it. We have nothing
  /// cheaper than loading it, so preparing IS playing.
  @override
  Future<void> prepareFromSearch(String query, [Map<String, dynamic>? extras]) =>
      playFromSearch(query, extras);

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    mlog('voice', 'playFromMediaId "$mediaId"');
    await onVoicePlayId?.call(mediaId);
  }

  @override
  Future<void> prepareFromMediaId(String mediaId, [Map<String, dynamic>? extras]) =>
      playFromMediaId(mediaId, extras);

  /// A link handed straight to the session (Assistant sometimes does this with
  /// a YouTube/share URL). `open()` already parses every form we support.
  @override
  Future<void> playFromUri(Uri uri, [Map<String, dynamic>? extras]) async {
    mlog('voice', 'playFromUri "$uri"');
    await onVoicePlay?.call(uri.toString());
  }

  @override
  Future<void> prepareFromUri(Uri uri, [Map<String, dynamic>? extras]) =>
      playFromUri(uri, extras);

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId,
          [Map<String, dynamic>? options]) async =>
      await onBrowse?.call(parentMediaId) ?? const [];

  @override
  Future<List<MediaItem>> search(String query,
          [Map<String, dynamic>? extras]) async =>
      await onVoiceSearch?.call(query) ?? const [];

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    for (final t in _queue) {
      if ((t.videoId ?? t.searchQuery) == mediaId) return _itemFor(t);
    }
    return mediaItem.value?.id == mediaId ? mediaItem.value : null;
  }

  /// "Shuffle my songs" / "repeat this" over voice — the same two switches the
  /// UI buttons flip, so the UI and the assistant can never disagree.
  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode mode) async {
    setShuffle(mode != AudioServiceShuffleMode.none);
    onRemoteModeChange?.call();
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    setRepeat(switch (repeatMode) {
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.none => RepeatMode.off,
      _ => RepeatMode.all,
    });
    onRemoteModeChange?.call();
    _broadcastState(_player.playbackEvent);
  }

  /// Raised when shuffle/repeat were changed from outside the app, so the UI
  /// buttons repaint.
  void Function()? onRemoteModeChange;

  /// Whether the current song is liked, and a toggle — for the media
  /// notification's like button. Wired in main to the controller.
  bool Function()? isCurrentLiked;
  Future<void> Function()? onToggleLike;

  /// The notification's custom buttons (like, repeat) route here. Standard
  /// transport buttons keep going to their own overrides.
  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    switch (name) {
      case 'like':
        await onToggleLike?.call();
        break;
      case 'repeat':
        setRepeat(RepeatMode.values[(repeat.index + 1) % RepeatMode.values.length]);
        onRemoteModeChange?.call();
        break;
    }
    _broadcastState(_player.playbackEvent); // repaint the button's icon
  }

  /// START PLAYING, UNLESS THE LISTENER SAID OTHERWISE WHILE WE WERE LOADING.
  ///
  /// Every source below resolves asynchronously, and a pause pressed during
  /// that window — on the notification, the lock screen, a headset button or
  /// in the app — used to be undone the moment the source landed: the load
  /// ended in an unconditional play and the song started anyway. That is the
  /// "the controls don't always work" case, and it is worst exactly when the
  /// resolve is slow enough for anyone to reach for pause.
  ///
  /// [_intendPlaying] is the listener's last word: set when a song is opened or
  /// play is pressed, cleared by an explicit pause. Theater is excluded as
  /// everywhere else — there the video carries the sound and the engine only
  /// sits cued.
  Future<void> _startIfWanted() async {
    if (!startAfterLoad(videoMode: videoMode, intendPlaying: _intendPlaying)) return;
    // NOT AWAITED, AND THIS IS THE WHOLE POINT. just_audio's play() completes
    // when playback STOPS, not when it starts. Awaiting it parked every load
    // path here for the length of the song, so the `finally` that calls
    // _endLoading never ran while music was playing — _loading stayed true,
    // and the broadcast reports position zero and a null duration while
    // loading. That is a lock screen and a notification whose timeline sits at
    // 0:00 for the entire song, measured on the Redmi on 24 Oct 2026
    // (state=PLAYING, position=0). The song end is detected by the
    // playbackEventStream listener, never by this future.
    unawaited(_player.play());
  }

  /// Repaint the media notification now — used when like/repeat change from the
  /// in-app buttons (which fire no playback event of their own).
  void refreshMediaState() => _broadcastState(_player.playbackEvent);

  /// THREE MODES, THREE GLYPHS.
  ///
  /// The notification tints every action icon to a single colour, so the state
  /// cannot be shown the way the in-app button shows it. Off and all used to
  /// share this glyph, which left the button looking the same whether repeat
  /// was on or off — there was no way to tell from the shade what pressing it
  /// would do. Off is now struck through.
  String get _repeatIcon => switch (repeat) {
        RepeatMode.one => 'drawable/ic_repeat_one',
        RepeatMode.all => 'drawable/ic_repeat',
        RepeatMode.off => 'drawable/ic_repeat_off',
      };

  /// Names the mode that is ON, not the button. Android reads this aloud and
  /// shows it on a long press, which is the other half of telling the three
  /// apart — and the only half a screen reader gets.
  String get _repeatLabel => switch (repeat) {
        RepeatMode.one => 'Repeat one',
        RepeatMode.all => 'Repeat all',
        RepeatMode.off => 'Repeat off',
      };

  /// Can this track play RIGHT NOW? No if it's gone (missing). No, either, if
  /// it's a known video-only song while the app is BACKGROUNDED — video can't
  /// play behind a locked screen, so playback steps PAST it (it stays in the
  /// queue, ready to play as video the moment the app is in front again) rather
  /// than stalling on it. In the foreground a video-only song IS playable — it
  /// opens in Theater — so it's never skipped there.
  ///
  /// A BLOCKED song or artist is not playable, ever. This is the one place the
  /// whole queue asks "can this play right now" — `_nextPlayable` walks it for
  /// next, previous, the end of a track and the pre-warm — so blocking here
  /// covers every route into a song, including the ones that never go near a
  /// list the listener can see.
  /// A video-only song whose muxed file is already pulled (see [_prefetchMuxed])
  /// plays its sound in the background too, so it is not stepped past there.
  bool _playableNow(Track t) => playableNow(t,
      inForeground: inForeground ||
          (t.audioUnplayable && t.videoId != null && _muxedReady?.id == t.videoId));

  /// Static and pure so the rule can be read — and tested — without an engine:
  /// building a handler needs the platform, and this is the one decision no
  /// blocked song may ever come out of on the right side of.
  static bool playableNow(Track t, {required bool inForeground}) =>
      !t.missing &&
      !t.unplayableNow &&
      !(t.audioUnplayable && !inForeground) &&
      !BlocklistService.instance.isBlocked(t);

  /// The song playing has just been blocked — directly, or by one of its
  /// artists. Leave it.
  ///
  /// Paused is left alone on purpose: nothing is being heard, and [play]
  /// refuses to resume a blocked song — so blocking never starts audio nobody
  /// asked for.
  void _leaveIfBlocked() {
    final t = current;
    if (t == null || !BlocklistService.instance.isBlocked(t)) return;
    if (!_player.playing && !_intendPlaying) return;
    unawaited(playAt(_index));
  }

  int? _nextPlayable({required bool forward, required bool loop}) {
    final step = forward ? 1 : -1;
    for (var i = _index + step; i >= 0 && i < _queue.length; i += step) {
      if (_playableNow(_queue[i])) return i;
    }
    if (!loop) return null;
    // Wrap around.
    if (forward) {
      for (var i = 0; i < _index; i++) {
        if (_playableNow(_queue[i])) return i;
      }
    } else {
      for (var i = _queue.length - 1; i > _index; i--) {
        if (_playableNow(_queue[i])) return i;
      }
    }
    // Repeat-all with only the current track playable (e.g. a one-song queue)
    // loops it, rather than falling through to the next saved playlist. Bounds
    // checked: this is also read as [nextPlayableIndex] from the pre-warm, which
    // can fire in the instant after the queue was cleared — and an index into an
    // empty queue is a crash, not a missing song.
    if (_index >= 0 && _index < _queue.length && _playableNow(_queue[_index])) {
      return _index;
    }
    return null;
  }


  /// One track as a MediaItem — what the lock screen, Android Auto and an
  /// assistant's browse tree all read.
  MediaItem _itemFor(Track t) => MediaItem(
        id: t.videoId ?? t.searchQuery,
        title: t.title,
        artist: t.artist ?? 'Mehfil',
        artUri: t.thumbnail.isNotEmpty ? Uri.parse(t.thumbnail) : null,
        duration: t.seconds != null ? Duration(seconds: t.seconds!) : null,
        playable: true,
      );

  /// The song being timed has changed: report how much of the previous one was
  /// heard, then start timing the new one. Called with the song that is taking
  /// over — identical ones (a buffering update for the same track) are a no-op,
  /// so a single play is reported once.
  void _noteSongLeft(Track next) {
    if (identical(next, _heardTrack)) return;
    final left = _heardTrack;
    final heard = _heardMs;
    final len = _heardLenMs;
    _heardTrack = next;
    _heardMs = 0;
    _heardLenMs = 0;
    if (left != null && heard > 0) onSongLeft?.call(left, heard, len);
  }

  void _setMediaItem(Track track, {required bool buffering}) {
    onSongStarted?.call();
    _noteSongLeft(track);
    mediaItem.add(MediaItem(
      id: track.videoId ?? track.searchQuery,
      title: track.title,
      artist: track.artist ?? 'Mehfil',
      artUri: track.thumbnail.isNotEmpty ? Uri.parse(track.thumbnail) : null,
      // The player still holds the PREVIOUS track's duration at the moment a
      // new one is announced, so the queue's own figure goes first — otherwise
      // the notification shows the last song's length until this one loads.
      duration: track.seconds != null
          ? Duration(seconds: track.seconds!)
          : null,
    ));
    // A new track starts at zero. just_audio still reports the PREVIOUS source's
    // position until the new one finishes loading, so zero the broadcast
    // timeline now — otherwise the lock screen/notification show the last song's
    // elapsed time and a full-looking bar against the new song for a beat. The
    // real position resumes from the next playback event once the source is up.
    _lastPosBroadcast = Duration.zero;
    playbackState.add(playbackState.value.copyWith(
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
    ));
  }

  void _publishQueue() {
    queue.add(_queue.map(_itemFor).toList());
  }

  /// Mirror just_audio's state into the MediaSession so the lock screen,
  /// notification and remote controls stay correct.
  void _broadcastState(PlaybackEvent event) {
    // In Theater the video makes the sound, so the notification/lock screen must
    // show ITS play state and clock — the audio engine is paused-and-cued, so
    // reading _player here froze the icon on "paused" and stuck the seek bar.
    final vid = videoMode;
    // AN AD IS THE TRACK WHILE IT PLAYS, on the lock screen too.
    //
    // The spot runs on its own player, and the music engine sits at the END of
    // the song that just finished. Reading the music engine here published
    // that finished song's position against the SPOT's length, so the
    // notification's timeline froze — "it stopped and the song is playing".
    // Measured on the device: position stuck at 235866 for the whole spot.
    final ad = _adPlayer;
    if (adPlaying.value && ad != null) {
      playbackState.add(playbackState.value.copyWith(
        // Play/pause, and Skip once the configured seconds have passed —
        // exactly what the player screen and the mini bar show. No next and
        // no previous: a spot is not a song you can move through.
        controls: [
          ad.playing ? MediaControl.pause : MediaControl.play,
          if (adSkippable) MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.playPause},
        androidCompactActionIndices: adSkippable ? const [0, 1] : const [0],
        processingState: AudioProcessingState.ready,
        playing: ad.playing,
        updatePosition: ad.position,
        bufferedPosition: ad.bufferedPosition,
        speed: 1,
        queueIndex: _index,
      ));
      return;
    }
    // While a tapped/skipped song is still resolving, just_audio hasn't been
    // told to play yet (that happens after setUrl), so _player.playing is false
    // and the button would read PLAY on a song opened to play. Report the intent
    // optimistically until the real source takes over. Cleared by an explicit
    // pause and by the cold-start restore (which cues paused).
    final playing = reportedPlaying(
      videoMode: vid,
      videoSays: isVideoPlaying?.call(),
      audioPlaying: _player.playing,
      loading: _loading,
      intendPlaying: _intendPlaying,
    );
    // Sound is ACTUALLY coming out (not the optimistic flag above, which is on
    // while every hop of a skip-sweep loads), so the rate limit is behind us —
    // a later one starts its own sweep rather than inheriting this one's count.
    if (vid ? playing : (_player.playing && !_loading)) _rateLimitSkips = 0;

    // Make sure the lock screen always has a track length. The durationStream
    // updates it when the source reports one, but a CDN file that never emits a
    // duration (or a race where the update was missed) left Android's scrubber at
    // "--:--" and un-draggable while the in-app bar — reading the player directly
    // — was fine. Fall back to the queue's own figure for this track.
    final item = mediaItem.value;
    // In video mode the video's own length is the truth (pushed via
    // updateVideoProgress); don't overwrite it with the audio track's figure.
    // While a switch is loading, the engine still holds the PREVIOUS song's
    // source (it is paused, not torn down), so its length would be published
    // against the new song for as long as the resolve takes. The queue's own
    // figure stands in until the new source reports its own.
    final knownDur = vid
        ? null
        : ((_loading ? null : _player.duration) ??
            (current?.seconds != null ? Duration(seconds: current!.seconds!) : null));
    if (item != null && knownDur != null && knownDur > Duration.zero &&
        item.duration != knownDur) {
      mediaItem.add(item.copyWith(duration: knownDur));
    }
    final liked = isCurrentLiked?.call() ?? false;
    final controls = <MediaControl>[
      MediaControl.custom(
        androidIcon: liked ? 'drawable/ic_liked' : 'drawable/ic_like',
        label: liked ? 'Unlike' : 'Like',
        name: 'like',
      ),
      MediaControl.skipToPrevious,
      if (playing) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
      MediaControl.custom(androidIcon: _repeatIcon, label: _repeatLabel, name: 'repeat'),
    ];
    playbackState.add(playbackState.value.copyWith(
      // Like on the left, repeat on the right, transport in the middle — the
      // Spotify layout. Like and repeat reach the media session as custom
      // actions (see compactIndices).
      controls: controls,
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: compactIndices(controls),
      // The session's OWN repeat/shuffle state. Our custom button is an Android
      // notification detail; Android Auto, Assistant and the lock screens that
      // draw their own repeat control read these instead, and with them unset
      // every one of those surfaces showed repeat as off whatever the app was
      // doing.
      repeatMode: switch (repeat) {
        RepeatMode.one => AudioServiceRepeatMode.one,
        RepeatMode.all => AudioServiceRepeatMode.all,
        RepeatMode.off => AudioServiceRepeatMode.none,
      },
      shuffleMode:
          shuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
      processingState: reportedState(_player.processingState,
          loading: _loading, hasSong: current != null, stopped: _stopped),
      playing: playing,
      // Idle = no source loaded; _player.position is the PREVIOUS song's stale
      // value (stop() doesn't zero it), so report 0 for the new/failed song.
      updatePosition:
          vid ? _videoPos : (_loading || engineIdle ? Duration.zero : _player.position),
      bufferedPosition:
          _loading || engineIdle ? Duration.zero : _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _index,
    ));
  }

  Future<void> disposeHandler() async {
    _cancelStall();
    await _player.dispose();
    _resolver.dispose();
  }
}

/// Which buttons the COLLAPSED notification shows, as indices Android will
/// accept.
///
/// THIS IS WHY THE APP USED TO CLOSE ITSELF MID-SONG. The indices count the
/// notification's own buttons, and a CUSTOM control is not one of them:
/// audio_service sends it to the media session as a custom action instead, so
/// our five controls — like, previous, play/pause, next, repeat — become three
/// notification buttons. A fixed `[0, 2, 3]` therefore asked for a fourth
/// button that does not exist, and Android does not shrug that off: it refuses
/// the notification and KILLS THE APP ("Bad notification … Couldn't inflate
/// contentViews … Index 3 out of bounds for length 3"), which is the app
/// vanishing the moment a song changed. Android 13 and later ignore these
/// indices entirely, which is why only older phones died.
///
/// Counting only the controls that really become buttons cannot overflow, and
/// three is all Android shows collapsed.
List<int> compactIndices(List<MediaControl> controls) {
  final buttons = controls.where((c) => c.customAction == null).length;
  return [for (var i = 0; i < buttons && i < 3; i++) i];
}

/// WHAT THE MEDIA SESSION SHOULD SAY IS PLAYING.
///
/// [videoSays] is the on-screen video's own answer, or null when video mode is
/// on but nothing owns a video yet — the gap between Theater deciding to play
/// and its controller existing, which for a video-only song is a network
/// resolve plus `initialize()` and can run to seconds.
///
/// Both branches fall back to the INTENT for exactly that reason. The audio
/// branch always has: a tapped song reads PLAY on the notification for the
/// whole of its load without it. The video branch did not, so every video-only
/// song opened with the notification saying paused at 0:00 and the timeline
/// standing still until the first frame arrived — which is the whole of the
/// wait, and the only part of it anyone is looking at the notification for.
///
/// Pure, so the rule is testable without a player or a video — see
/// test/broadcast_state_test.dart.
/// Should a source that has just finished loading start playing?
///
/// Only if the listener still wants it to. A load is asynchronous and every
/// control stays live while it runs, so a pause pressed during the wait — on
/// the notification, the lock screen, a headset or in the app — has to survive
/// the load landing; it used to be overwritten by the unconditional play at the
/// end of each source path. In Theater the answer is always no: the video makes
/// the sound and the engine only sits cued behind it.
bool startAfterLoad({required bool videoMode, required bool intendPlaying}) =>
    !videoMode && intendPlaying;

bool reportedPlaying({
  required bool videoMode,
  required bool? videoSays,
  required bool audioPlaying,
  required bool loading,
  required bool intendPlaying,
}) =>
    videoMode
        ? (videoSays ?? intendPlaying)
        : (audioPlaying || (loading && intendPlaying));

/// What the MediaSession is told about the engine's state. Reported as idle,
/// audio_service STOPS the service and Android tears the media notification
/// down — so idle is reserved for when there is genuinely nothing to control:
/// an empty queue, or an explicit stop. Every other idle engine is a song on
/// deck that isn't loaded (just_audio drops to idle for an instant between one
/// setUrl and the next; a long pause drops the stale source; a load failed) and
/// is reported as loading / paused, so the notification and lock-screen
/// controls stay up to resume from — `play` then reloads the song.
AudioProcessingState reportedState(ProcessingState engine,
    {required bool loading, required bool hasSong, required bool stopped}) {
  return switch (engine) {
    ProcessingState.idle => loading
        ? AudioProcessingState.loading
        : (hasSong && !stopped)
            ? AudioProcessingState.ready
            : AudioProcessingState.idle,
    ProcessingState.loading => AudioProcessingState.loading,
    ProcessingState.buffering => AudioProcessingState.buffering,
    ProcessingState.ready => AudioProcessingState.ready,
    ProcessingState.completed => AudioProcessingState.completed,
  };
}

/// A shuffled copy of [tracks] with the song at [lead] kept first, so shuffle
/// starts on the song the listener chose; the rest follow in random order.
/// Pure, so the ordering is unit-testable without the player.
List<Track> shuffledWithLead(List<Track> tracks, int lead, Random rng) {
  if (tracks.isEmpty) return const [];
  final i = lead.clamp(0, tracks.length - 1);
  final rest = [for (var j = 0; j < tracks.length; j++) if (j != i) tracks[j]]
    ..shuffle(rng);
  return [tracks[i], ...rest];
}

/// Turning shuffle off: put the songs still present back into their [original]
/// order, then append any added while shuffled and drop any removed — so
/// un-shuffling never loses or duplicates a song. Pure and unit-testable.
List<Track> reconcileUnshuffled(List<Track> original, List<Track> current) {
  bool has(List<Track> xs, Track t) =>
      xs.any((x) => identical(x, t) || sameSong(x, t));
  return [
    for (final t in original) if (has(current, t)) t,
    for (final t in current) if (!has(original, t)) t,
  ];
}

/// A just_audio source that streams a googlevideo audio URL through Dart HTTP,
/// so playback starts as bytes arrive instead of after a full download (which
/// googlevideo serves at ~playback speed, so it took as long as the song).
/// Ranged via the `&range=` query param — googlevideo's own mechanism; the
/// Range header is not reliably honoured. The client is closed when the range's
/// stream ends.
class _ProgressiveAudioSource extends StreamAudioSource {
  _ProgressiveAudioSource(this.url, this.headers, this.total, this.mime);
  final String url;
  final Map<String, String> headers;
  final int total;
  final String mime;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    start ??= 0;
    end ??= total;
    final client = http.Client();
    final http.StreamedResponse res;
    try {
      final ranged = '$url&range=$start-${end - 1}';
      res = await client
          .send(http.Request('GET', Uri.parse(ranged))..headers.addAll(headers));
    } catch (_) {
      client.close(); // the cleanup() below isn't wired yet if send() throws
      rethrow;
    }
    // Forward the bytes through a controller so the client is closed whether the
    // range finishes normally OR just_audio cancels it (a seek mid-stream).
    final controller = StreamController<List<int>>();
    StreamSubscription<List<int>>? sub;
    void cleanup() {
      sub?.cancel();
      client.close();
    }

    // A googlevideo read can stall after the headers (throttling / a half-open
    // socket) with neither error nor done — bound it so a stall surfaces as a
    // source error and the play chain skips / falls back instead of buffering
    // forever.
    sub = res.stream
        .timeout(const Duration(seconds: 20),
            onTimeout: (sink) => sink.addError(TimeoutException('progressive read stalled')))
        .listen(
      controller.add,
      onError: (Object e, StackTrace s) {
        controller.addError(e, s);
        controller.close();
        cleanup();
      },
      onDone: () {
        controller.close();
        cleanup();
      },
      cancelOnError: true,
    );
    controller.onCancel = cleanup;
    return StreamAudioResponse(
      sourceLength: total,
      contentLength: end - start,
      offset: start,
      stream: controller.stream,
      contentType: res.headers['content-type'] ?? mime,
    );
  }
}
