import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_service/audio_service.dart';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:home_widget/home_widget.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'nav.dart';
import 'page_links.dart';
import 'screens/force_update_screen.dart';
import 'screens/main_shell.dart';
import 'screens/merge_dialog.dart';
import 'screens/message_screen.dart';
import 'models/broadcast.dart';
import 'models/track.dart';
import 'screens/artist_screen.dart';
import 'screens/player_screen.dart';
import 'screens/theater_screen.dart';
import 'services/blocklist_service.dart';
import 'services/inbox_service.dart';
import 'services/region.dart';
import 'services/audio_handler.dart';
import 'services/auth_service.dart';
import 'services/connectivity_service.dart';
import 'services/crash_triage.dart';
import 'services/debug_log.dart';
import 'services/device_id.dart';
import 'services/network_quality.dart';
import 'services/deep_link_service.dart';
import 'services/voice_intent_service.dart';
import 'services/jam.dart';
import 'services/jam_service.dart';
import 'screens/jam_sheet.dart';
import 'widgets/connectors.dart';
import 'services/background_tasks.dart';
import 'services/firebase_service.dart';
import 'services/home_widget_service.dart';
import 'services/library_service.dart';
import 'services/security_service.dart';
import 'services/settings_service.dart';
import 'services/perf.dart';
import 'services/play_log.dart';
import 'services/push_service.dart';
import 'services/reminder_service.dart';
import 'services/scenes.dart';
import 'services/songs_service.dart';
import 'services/playlist_bundle.dart';
import 'services/stats_service.dart';
import 'services/sync_service.dart';
import 'services/ads_service.dart';
import 'services/update_service.dart';
import 'state/player_controller.dart';
import 'theme.dart';

/// Lets background flows (a sign-in merge prompt) reach a BuildContext.
final navigatorKey = GlobalKey<NavigatorState>();

/// Re-run the guided tour. Set by the home screen (which owns the spotlight
/// targets); called from the account sheet's "Take the tour" entry.
void Function()? replayTour;

/// A gentle, throttled note when an offline track isn't cached yet.
DateTime _lastOfflineNote = DateTime.fromMillisecondsSinceEpoch(0);
/// Re-apply the saved equalizer on launch (Android only; a no-op on platforms
/// with no audio effects). Band gains need the parameters to have loaded, which
/// is async, so this runs fire-and-forget after the handler exists.
Future<void> _applySavedEq() async {
  try {
    await audioHandler.setEqualizerEnabled(settings.eqEnabled);
    await audioHandler.setBassBoost(settings.bassBoost);
    if (settings.eqGains.isNotEmpty) {
      final params = await audioHandler.equalizer.parameters;
      final bands = params.bands;
      for (var i = 0; i < bands.length && i < settings.eqGains.length; i++) {
        await bands[i].setGain(settings.eqGains[i]);
      }
    }
  } catch (_) {/* effects unavailable on this device/platform */}
}

void _offlineMissNote() {
  final now = DateTime.now();
  if (now.difference(_lastOfflineNote).inSeconds < 4) return;
  _lastOfflineNote = now;
  rootMessenger.showSnackBar(const SnackBar(
      content: Text("That one isn't saved for offline yet — skipping to one that is.")));
}

/// A throttled note when YouTube is rate-limiting this network.
DateTime _lastRateLimitNote = DateTime.fromMillisecondsSinceEpoch(0);
void _rateLimitedNote() {
  final now = DateTime.now();
  if (now.difference(_lastRateLimitNote).inSeconds < 8) return;
  _lastRateLimitNote = now;
  rootMessenger.showSnackBar(const SnackBar(
      content: Text('The music service is busy on this network right now. Wait a minute and tap play again.'),
      duration: Duration(seconds: 5)));
}

/// A song's audio couldn't be resolved but its video can play — switch that
/// song into Theater so the listener still hears it, rather than dropping it.
/// Returns false (→ skip as before) if the app can't take over right now:
/// backgrounded, or no navigator. Throttled so a run of unplayable tracks
/// doesn't stack Theater pushes.
DateTime _lastNeedsVideoNote = DateTime.fromMillisecondsSinceEpoch(0);
/// Open the now-playing surface for the current song: the VIDEO (Theater) when
/// the song is video-only — its audio can't play — and the audio player screen
/// otherwise. A video-only song must ALWAYS present as video, from every entry
/// point (tapping the mini bar, resuming after a pause, opening from the
/// library), so every "open the full player" path funnels through here. Mirrors
/// the website, where a video-only song simply shows its video.
void pushNowPlaying(NavigatorState nav) {
  final t = audioHandler.current;
  if (t != null && t.audioUnplayable && t.videoId != null) {
    pushOnceNav(nav, TheaterScreen.route());
  } else {
    pushOnceNav(nav, PlayerScreen.route());
  }
}

bool _audioNeedsVideo(Track track) {
  if (!audioHandler.inForeground) return false;
  final nav = navigatorKey.currentState;
  if (nav == null) return false;
  // A BLOCKED SONG DOES NOT FALL BACK TO VIDEO. The Theater refuses it and
  // closes again, so without this the listener was told "playing the video so
  // you can still enjoy it" about a song that was not going to play at all —
  // a message that is simply untrue, and the only thing left on screen.
  if (BlocklistService.instance.isBlocked(track)) return false;
  final now = DateTime.now();
  if (now.difference(_lastNeedsVideoNote).inSeconds >= 4) {
    _lastNeedsVideoNote = now;
    rootMessenger.showSnackBar(const SnackBar(
        content: Text("Audio isn't available for this song — playing the video so you can still enjoy it.")));
  }
  // The audio player may already be up (opened on the tap, before this song was
  // known to be video-only). Drop it before showing the video, so closing the
  // video returns to where the listener was — not a dead audio screen that
  // bounces straight back to the video.
  if (isRouteLive('player')) nav.popUntil((r) => r.settings.name != 'player');
  pushOnceNav(nav, TheaterScreen.route());
  return true;
}

/// The dismissible "a new version is available" banner, shown once when an
/// OPTIONAL update is found (the forced case gets a blocking screen instead).
/// Public so a manual "Check for updates" can surface it too.
void showUpdateBanner(UpdateService s) {
  const m = rootMessenger;
  final v = s.info?.versionName ?? '';
  m.showMaterialBanner(MaterialBanner(
    backgroundColor: AppInk.c600,
    leading: const Icon(Icons.system_update_rounded, color: Gold.c400),
    content: Text(
      v.isNotEmpty ? 'Version $v is available.' : 'A new version of Mehfil is available.',
      style: const TextStyle(color: Cream.c50),
    ),
    actions: [
      TextButton(
        onPressed: m.hideCurrentMaterialBanner,
        child: const Text('Later', style: TextStyle(color: Cream.c400)),
      ),
      TextButton(
        onPressed: () {
          m.hideCurrentMaterialBanner();
          s.startUpdate(); // in-app download+install; the app blocks while it runs
        },
        child: const Text('Update',
            style: TextStyle(color: Gold.c400, fontWeight: FontWeight.w800)),
      ),
    ],
  ));
}


late final MehfilAudioHandler audioHandler;
final SettingsService settings = SettingsService();
final StatsService statsService = StatsService();
final SongsService songsService = SongsService();
final PlayLog playLog = PlayLog();
final AuthService authService = AuthService();
final ConnectivityService connectivity = ConnectivityService();
final NetworkQualityService networkQuality = NetworkQualityService();
final SyncService syncService =
    SyncService(authService, statsService, LibraryService(), songsService, playLog);
final UpdateService updateService = UpdateService();

/// The NirmaanAI promos. Created always, inert until an admin turns the master
/// switch on in `config/ads` — see services/ads_service.dart.
final AdsService adsService = AdsService();
final ReminderService reminderService = ReminderService();

/// Crash reporting is off unless a DSN is passed at build time:
///   flutter build apk --dart-define=SENTRY_DSN=https://…
/// so the repo ships without a secret and open builds send nothing.
/// Crash reporting (Firebase Crashlytics, free): every uncaught Dart error and
/// every native crash of a RELEASE build lands in Firebase console → Crashlytics,
/// with the stack. Nothing to configure beyond the google-services.json the
/// accounts already need; no user identifiers are attached. Debug builds don't
/// report, so local runs never muddy the dashboard.
bool get _crashReporting => FirebaseService.enabled && !kDebugMode;

/// Set true by an integration test BEFORE calling [bootstrap], so the app does
/// not install its own error zone/handler over the test framework's own — a
/// `runZonedGuarded` + `FlutterError.onError` would otherwise swallow the test
/// runner's exceptions and break Patrol's finders. Never set in production.
bool underTest = false;

void _onZoneError(Object error, StackTrace stack) {
  if (kDebugMode) debugPrint('Mehfil uncaught: $error');
  if (!_crashReporting) return;
  // Reaching here means the app SURVIVED — that is what runZonedGuarded does —
  // so "fatal" is a claim to be earned, not the default. See crash_triage.dart:
  // a superseded track load and a dropped stream are normal for a music player
  // on mobile data, and filing them as crashes buried the real ones.
  final report = triageZoneError(error, stack);
  if (report == CrashReport.ignore) return;
  unawaited(FirebaseCrashlytics.instance
      .recordError(error, stack, fatal: report == CrashReport.fatal));
}

void main() {
  // Catch anything that escapes so a stray error never becomes a blank screen.
  runZonedGuarded(bootstrap, _onZoneError);
}

/// audio_service's native `configure` can throw once at start-up — reported
/// 25 Dec from a Pixel 8 Pro on Android 13 ("Attempt to read from field
/// 'Intent.mAction' on a null object reference"), where nothing in bootstrap
/// caught it and the app never got past the splash. The report has no native
/// frames, so the cause is a guess (a null activity intent that is only briefly
/// null): a short pause and another go; a failure that persists is rethrown
/// exactly as before.
Future<T> _retryAudioInit<T>(Future<T> Function() init) async {
  for (var attempt = 1;; attempt++) {
    try {
      return await init();
    } on PlatformException {
      if (attempt >= 3) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
    }
  }
}

/// All app startup — bindings, services, the audio handler, then runApp. An
/// integration test calls this DIRECTLY (after setting [underTest]) instead of
/// [main], so the error zone above never captures the test's own exceptions.
Future<void> bootstrap() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Draw behind the status/nav bars so the transparent overlay style shows
    // the app's backdrop instead of a black strip.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    // Portrait only, like Spotify's phone app — the whole UI (home grids, the
    // player, the recap story) is designed as a tall single column, and Spotify
    // itself doesn't rotate to landscape, so neither do we.
    unawaited(SystemChrome.setPreferredOrientations(
        const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]));

    // Not under an integration test, which owns error handling itself.
    if (!underTest) {
      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        if (kDebugMode) debugPrint('Mehfil error: ${details.exception}');
        if (_crashReporting) {
          unawaited(FirebaseCrashlytics.instance.recordFlutterError(details));
        }
      };
      // Errors that surface through engine/platform callbacks can bypass the
      // runZonedGuarded boundary — catch those too so nothing vanishes silently.
      WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
        _onZoneError(error, stack);
        return true;
      };
      // A widget-build exception in release otherwise shows Flutter's grey error
      // box. Replace it with a plain branded panel so a failed subtree reads as a
      // hiccup, not the app breaking. (Left default in debug for the real error.)
      if (!kDebugMode) {
        ErrorWidget.builder = (_) => Container(
              color: AppInk.c900,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: const Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  'Something went wrong here.\nTry again in a moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Cream.c400, fontSize: 14),
                ),
              ),
            );
      }
    }

    // Firebase first, but optional: with no config the whole accounts layer is
    // a no-op and the app runs exactly as before (guest, local-only).
    await FirebaseService.init();
    if (FirebaseService.enabled) {
      // Release builds report; debug runs stay out of the crash dashboard.
      unawaited(FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(!kDebugMode));
    }
    if (_crashReporting) {
      final crash = FirebaseCrashlytics.instance;
      // Every mlog line rides along as a breadcrumb, so a report shows what
      // playback was doing when it died, not just where.
      crashBreadcrumb = crash.log;
      // This install's random id (not a person, not an account): shown on the
      // About screen, so a tester's "it crashed" can be matched to its report.
      unawaited(DeviceId.get().then(crash.setUserIdentifier));
      connectivity.addListener(
          () => unawaited(crash.setCustomKey('online', connectivity.online)));
    }
    await settings.load();
    await statsService.load();
    // AWAITED, not fired and forgotten: `isBlocked` is read synchronously from
    // the playback path, so a queue built before this returned would happily
    // play something the listener had blocked.
    await BlocklistService.instance.load();
    // The ads config: the cached copy first (instant), then a live listener.
    // Everything about it is off until an admin says otherwise, so this can
    // never delay or change a first launch.
    unawaited(adsService.init());
    authService.addListener(
        () => unawaited(adsService.refreshAdmin(authService.user?.uid)));
    // New error/review reports page the admin, not just anyone: join/leave
    // that topic the moment admin status is known or changes.
    adsService.addListener(() => PushService.instance.setAdmin(adsService.isAdmin));
    // Integrity check runs in the background; the UI reads the result later and
    // only ever shows a dismissible notice.
    unawaited(SecurityService.check());

    // Tell the OS what kind of sound this is, BEFORE anything plays. Without
    // it the category is only guessed at on the first play, which is what
    // decides whether a phone call interrupts us and whether another app
    // starting takes the sound away.
    await (await AudioSession.instance)
        .configure(const AudioSessionConfiguration.music());

    audioHandler = await _retryAudioInit(() => AudioService.init(
      // The Android audio effects go in the pipeline only when the listener
      // already uses one of them: an effect that is merely PRESENT is still
      // created on the device, and on some phones creating the loudness
      // enhancer throws where nothing can catch it and no song can play. See
      // MehfilAudioHandler.withAudioEffects. `settings` is loaded above.
      builder: () => MehfilAudioHandler(
          withAudioEffects: settings.eqEnabled || settings.bassBoost > 0),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'ai.mehfil.audio',
        androidNotificationChannelName: 'Mehfil playback',
        // Keep the notification/lock-screen controls up while PAUSED, the way
        // Spotify does, so a pause (manual or from a call) leaves the controls
        // there to resume from — `stopForegroundOnPause: true` dismissed them
        // "too early". `ongoing` must be false for that: audio_service asserts
        // ongoing ⇒ stopForegroundOnPause, and ongoing only makes the
        // notification non-swipeable while playing anyway.
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: false,
        // Our own white mark. Without this, audio_service falls back to
        // mipmap/ic_launcher — the leftover DEFAULT FLUTTER icon — and the
        // media notification showed the Flutter logo.
        androidNotificationIcon: 'drawable/ic_stat_mehfil',
      ),
    ));

    // Offline, the handler plays only what's cached; a miss shows a quiet note.
    audioHandler.isOnline = () => connectivity.online;
    if (_crashReporting) {
      // The song on deck at crash time, as filterable keys on the report.
      audioHandler.mediaItem.listen((item) {
        final crash = FirebaseCrashlytics.instance;
        unawaited(crash.setCustomKey('song', item?.title ?? ''));
        unawaited(crash.setCustomKey('song_id', item?.id ?? ''));
      });
    }
    // Warm the offline cache index up front so offline-mode greying is right from
    // the first frame (the sync cached-checks read an in-memory set).
    await audioHandler.audioCache.ensureLoaded();
    // Android MediaStore, so "Download to device" can drop the file straight into
    // the public Downloads/Mehfil folder. Android-only; a no-op elsewhere.
    if (Platform.isAndroid) {
      MediaStore.appFolder = 'Mehfil';
      await MediaStore.ensureInitialized();
    }
    // Network-quality layer: offline from connectivity, "slow" from buffering —
    // both passive, no extra requests. Kept separate from the player state.
    networkQuality.setOnline(connectivity.online);
    connectivity.addListener(() => networkQuality.setOnline(connectivity.online));
    audioHandler.onBuffering = networkQuality.reportBuffering;
    audioHandler.onOfflineMiss = _offlineMissNote;
    audioHandler.onRateLimited = _rateLimitedNote;
    audioHandler.onAudioNeedsVideo = _audioNeedsVideo;
    // Keep automatic offline backup in step with the listener's setting.
    audioHandler.autoBackup = settings.autoBackupEnabled;
    settings.addListener(() => audioHandler.autoBackup = settings.autoBackupEnabled);
    audioHandler.setCrossfade(settings.crossfadeSeconds);
    settings.onCrossfadeChanged = audioHandler.setCrossfade;
    unawaited(_applySavedEq()); // restore the equalizer (Android; no-op elsewhere)

    // Keep the home-screen widget in step with what's playing (de-duped inside).
    final homeWidget = HomeWidgetService();
    audioHandler.mediaItem.listen((_) => homeWidget.updateFrom(audioHandler));
    audioHandler.playbackState.listen((_) => homeWidget.updateFrom(audioHandler));
    // The last word, awaited by the handler before the service goes: those two
    // listeners are fire-and-forget, so on a swipe-out of recents the process
    // died mid-write and the widget kept a pause button over a stopped song.
    audioHandler.onPlaybackGone = () => homeWidget.pushGone(audioHandler);

    // Analytics: count a LISTENER as an active user, even in the background.
    // Firebase auto-logs engagement only while the app is in the FOREGROUND, so a
    // long listen with the screen off (the normal way music is used) would drop
    // out of the "active users in the last 30 minutes" view — even though the
    // person is very much using the app. Listening IS activity, so log a light
    // heartbeat: once when playback starts, then every few minutes while it's
    // still playing. Fire-and-forget; a no-op when Firebase isn't configured.
    // A clean per-launch "app opened" marker (plus a one-time first-run), so
    // install→use funnels don't have to lean on the automatic first_open alone.
    unawaited(FirebaseService.markOpen());
    var wasPlaying = false;
    void beat() {
      if (audioHandler.playbackState.value.playing) FirebaseService.track('listening');
    }
    audioHandler.playbackState.listen((s) {
      if (s.playing && !wasPlaying) beat(); // the moment playback starts
      wasPlaying = s.playing;
    });
    // 5 min keeps a continuous listen inside the 30-minute realtime window with
    // margin to spare, without chattering an event every song/tick.
    Timer.periodic(const Duration(minutes: 5), (_) => beat());
    // The core music-analytics event: one `play` per song. Deduped by the media
    // id so a same-song mediaItem update (e.g. a duration back-fill) doesn't
    // re-log it. Fire-and-forget, like every other event here.
    String? lastPlayed;
    audioHandler.mediaItem.listen((item) {
      final id = item?.id;
      if (id != null && id != lastPlayed) {
        lastPlayed = id;
        FirebaseService.track('play');
      }
    });

    // Watch real frame times for the first couple of seconds and take the blur
    // off if this phone cannot keep up. Fire-and-forget: it must never hold up
    // the first frame, and doing nothing simply leaves the full look on.
    unawaited(Perf.start());

    runApp(const MehfilApp());
}

class MehfilApp extends StatefulWidget {
  const MehfilApp({super.key});

  @override
  State<MehfilApp> createState() => _MehfilAppState();
}

class _MehfilAppState extends State<MehfilApp> with WidgetsBindingObserver {
  late final PlayerController _controller;
  late final JamService _jam;
  final DeepLinkService _deepLinks = DeepLinkService();
  final VoiceIntentService _voiceIntents = VoiceIntentService();
  // Keeps the home-screen PLAYLISTS widget in step with the library (its own
  // instance; the now-playing widget is driven from main()). De-duped inside.
  final HomeWidgetService _playlistsWidget = HomeWidgetService();
  // A jam code from a link/QR opened while signed out — joined once they sign in.
  String? _pendingJamJoin;
  // When the app last went to background — to tell a short switch-away from a
  // long one (a long one likely expired the paused stream URL). See freshenAfterBackground.
  DateTime? _pausedAt;
  // The activity was destroyed (swiped from recents) while the process and its
  // shared engine lived on: the next resume is a NEW visit, and starts at Home.
  bool _wasDetached = false;

  @override
  void initState() {
    super.initState();
    _controller = PlayerController(audioHandler,
        stats: statsService, songs: songsService, sync: syncService, playLog: playLog);
    // The media notification's like button ↔ the current song's liked state.
    audioHandler.isCurrentLiked = () => _controller.isCurrentLiked;
    audioHandler.onToggleLike = () => _controller.toggleLikeCurrent();
    // A song started from a tap (search, a playlist, Liked, history, a
    // recommendation, the queue) brings the full player up on its own, so the
    // now-playing screen is one action away everywhere. Auto-advance, radio and
    // the playlist roll never call this. pushOnceNav de-dupes, so an already-open
    // player is left as it is.
    _controller.onUserPlay = () {
      final nav = navigatorKey.currentState;
      if (nav != null) pushNowPlaying(nav);
    };
    // When playback leaves a minimized video-only song (a new song, prev/next,
    // or that clip ending), the handler tears its mini-bar video down here — the
    // one cleanup path, so video mode can never linger onto an audio track.
    audioHandler.onExitMiniVideo = miniVideo.clear;
    // Feed the graded network state into the player so its offline-mode gating
    // (Spotify-style: only cached content stays live) tracks the connection.
    _controller.setNetworkQuality(networkQuality.quality);
    networkQuality.addListener(
        () => _controller.setNetworkQuality(networkQuality.quality));
    _jam = JamService(authService, _controller);
    // THE AUDIO SPOT'S ONE QUESTION, answered here because this is the only
    // place that can see all of it: the config and counters (adsService), the
    // room (a jam is shared listening — never an ad), and the first-run tour.
    // Everything else about WHEN lives in audioAdDue, which is pure and tested.
    audioHandler.onSongStarted = adsService.noteSongStarted;
    audioHandler.audioAdAt = () async => adsService.nextAudioAd(
          blocked: _jam.inJam ||
              !settings.tourSeen ||
              audioHandler.videoMode ||
              connectivity.offline,
        );
    // The jam publishes off the player's own notifications rather than the
    // player knowing anything about jams — `publish` is a no-op outside a room,
    // and `jamChanged` decides whether a change is worth a write.
    _controller.addListener(_jam.publish);
    // Declined by the host, or removed later. Said out loud, because a guest
    // whose music never started has no way to tell that from a bad connection.
    _jam.onDeclined = () => rootMessenger.showSnackBar(
        const SnackBar(content: Text('The host did not let you into that jam.')));
    _jam.onSay = (message) => rootMessenger.showSnackBar(SnackBar(content: Text(message)));
    // The handler's own line to the listener — currently only "everything
    // here is blocked", which has to be said rather than looking like a
    // Play button that did nothing.
    audioHandler.onNotice =
        (message) => rootMessenger.showSnackBar(SnackBar(content: Text(message)));
    // Someone new is asking to join THIS host's jam → a notification with a
    // "Let them in" button, so the host can approve without the sheet open.
    _jam.onJoinRequest = (code, uid, name) =>
        unawaited(reminderService.notifyJamRequest(code: code, uid: uid, name: name));
    // A shared playlist/song link (mehfil://… or the web URL) opens in-app.
    unawaited(_deepLinks.init(_onDeepLink));
    // A message sent to everyone with Mehfil. A tap goes to its link, or to
    // the message itself; one that arrives while the app is open is a line at
    // the bottom rather than a system notification over the screen in use.
    PushService.instance.onOpened = _onBroadcast;
    PushService.instance.current.addListener(() {
      final m = PushService.instance.current.value;
      if (m == null) return;
      PushService.instance.dismiss();
      rootMessenger.showSnackBar(SnackBar(
        content: Text(m.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        action: SnackBarAction(label: 'See', onPressed: () => _onBroadcast(m)),
        duration: const Duration(seconds: 8),
      ));
    });
    unawaited(PushService.instance.start());
    // The badge on the bell, from what the background isolate recorded while
    // the app was shut.
    unawaited(InboxService.instance.refresh());
    // A tap that COLD-LAUNCHED the app arrives before this widget has built a
    // navigator, so the push in _onBroadcast lands on nothing and the message
    // is silently lost — the commonest way a notification is opened, and it
    // did exactly that on a Redmi. Anything held back is shown on the first
    // frame instead.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showHeldMessage());
    // The home-screen widget's like button routes here — toggle the CURRENT
    // song's like through the running player, so the app, the notification and
    // the widget all stay in step (a background isolate could not, see the
    // widget provider). Both the launch that started the app and later taps.
    // Both guarded: these come over a platform channel, and an error from one
    // — a widget tap arriving while the engine is still starting, say — is an
    // unhandled stream error, which is reported as a crash. A missed tap is a
    // missed tap.
    HomeWidget.widgetClicked.listen(_onWidgetAction, onError: (_) {});
    unawaited(HomeWidget.initiallyLaunchedFromHomeWidget()
        .then(_onWidgetAction)
        .catchError((_) {}));
    // Refresh the playlists widget whenever the library or likes change (the
    // controller notifies on both). Cheap: it returns early unless the list of
    // playlists actually changed. Once now, so the widget fills on first run.
    _controller.addListener(() {
      unawaited(_playlistsWidget.updatePlaylists(_controller));
      // When nothing is playing, put a suggested song on the now-playing widget
      // instead of "Nothing playing" (de-duped; a no-op once a song is cued).
      unawaited(_playlistsWidget.updateIdleSuggestion(_controller));
    });
    unawaited(_playlistsWidget.updatePlaylists(_controller));
    unawaited(_playlistsWidget.updateIdleSuggestion(_controller));
    // Siri / Bixby / Assistant waking the app with a spoken phrase.
    unawaited(_voiceIntents.init(_controller.voicePlay));
    // The library follows a listener between devices: pull the account down and
    // push this device up on sign-in, reload the UI after a pull, and wipe the
    // device copy on sign-out.
    syncService.onLibraryChanged = _controller.reloadLibrary;
    // When both the phone and the account hold playlists on a first sign-in,
    // ask which to keep. A dialog needs a BuildContext, hence the navigator key.
    syncService.askMergeChoice = (device, account) async {
      final ctx = navigatorKey.currentContext;
      if (ctx == null) return MergeChoice.merge;
      return showMergeChoice(ctx, device, account);
    };
    // Text size follows the listener across the app and the website: push their
    // choice to the account, and adopt the account's on sign-in.
    settings.onScaleChanged = (scale) => unawaited(syncService.pushTextScale(scale));
    settings.onTasteChanged =
        (genres, artists) => unawaited(syncService.pushTaste(genres, artists));
    authService.onSignedIn = () async {
      // A signed-in listener's crash reports carry their account uid, so a
      // crash can be matched to a tester from Authentication → Users without
      // asking anyone for a device id. Guests stay under the install id.
      final uid = authService.user?.uid;
      if (_crashReporting && uid != null) {
        unawaited(FirebaseCrashlytics.instance.setUserIdentifier(uid));
      }
      final outcome = await syncService.syncOnSignIn();
      if (outcome.accountCount > 0 && outcome.choice != MergeChoice.keepDevice) {
        rootMessenger.showSnackBar(SnackBar(
            content: Text(
                '${outcome.accountCount} playlist${outcome.accountCount == 1 ? '' : 's'} restored from your account.')));
      }
      // Adopt the account's text-size choice (set on the website or another
      // device); if this device has one but the account doesn't yet, seed it.
      final remoteScale = await syncService.pullTextScale();
      if (remoteScale != null) {
        await settings.applyRemoteScale(remoteScale);
      } else if (settings.userScale != 1.0) {
        unawaited(syncService.pushTextScale(settings.userScale));
      }
      // Refresh "On Repeat" from the now-signed-in account's combined log.
      unawaited(_controller.warmRecommendations());
      // Adopt the account's onboarding taste (picked on the website or another
      // device); if this device has one but the account doesn't yet, seed it.
      final remoteTaste = await syncService.pullTaste();
      if (remoteTaste != null) {
        await settings.applyRemoteTaste(remoteTaste.genres, remoteTaste.artists);
      } else if (settings.hasTaste) {
        unawaited(syncService.pushTaste(settings.tasteGenres, settings.tasteArtists));
      }
      // Adopt the account's recently-opened artists (searched on another device);
      // merge with this device's, then push the union back so both converge.
      final remoteArtists = await syncService.pullRecentArtists();
      if (remoteArtists != null) {
        await _controller.recentArtists.merge(remoteArtists);
        _controller.bumpArtists();
        unawaited(syncService.pushRecentArtists(await _controller.recentArtists.all()));
      } else {
        final local = await _controller.recentArtists.all();
        if (local.isNotEmpty) unawaited(syncService.pushRecentArtists(local));
      }
      // They have an account now — drop the "create an account" nudge.
      unawaited(reminderService.cancelGuestNudge());
      // Signed in specifically to join a jam they opened a link/QR for → do it now.
      final pendingJam = _pendingJamJoin;
      if (pendingJam != null) {
        _pendingJamJoin = null;
        unawaited(_jam.join(pendingJam));
      }
    };
    authService.onBeforeSignOut = () async {
      await syncService.pushEverything(force: true);
      await syncService.pushSongs(force: true);
      await syncService.pushDeviceStats(force: true);
    };
    authService.onSignedOut = (uid) async {
      if (_crashReporting) {
        unawaited(DeviceId.get().then(FirebaseCrashlytics.instance.setUserIdentifier));
      }
      await syncService.clearLocalAfterSignOut(uid);
    };
    // A daily reconcile, opportunistically, to keep read/write counts tiny.
    unawaited(syncService.maybeDailySync());
    // Under integration tests, skip the two startup side-effects that raise
    // blocking UI over the home and make the automation non-deterministic: the
    // update check (its prompt / forced-gate banner) and the reminder init (the
    // Android 13+ notification-permission system dialog). Neither is under test.
    if (!underTest) {
      // Check for a newer APK on the releases repo. Fails open — a hiccup never
      // blocks the app — and only surfaces a prompt (or the forced gate) if there
      // genuinely is a newer/too-old build. See UpdateService.
      // Load the auto-update choice first so the check can act on it, then check.
      // The policy (config/updates) first, then the check — otherwise the
      // first launch after a merchant changes the numbers would still use the
      // built-in ones, which is the launch that matters most.
      // Before anything can start a new download: the last update's APK and any
      // half-finished staging files are dead weight at this point.
      unawaited(UpdateService.sweepLeftovers());
      unawaited(loadRegion());
      unawaited(updateService
          .loadPrefs()
          .then((_) => updateService.loadPolicy())
          .then((_) => updateService.check())
          .catchError((_) {}));
      // Also check for an update in the BACKGROUND on a schedule (every ~6h) so a
      // build shipped while the app is closed still gets its notification — the
      // on-open check above can't fire when the app isn't open. See
      // background_tasks.dart. Android only; a no-op elsewhere.
      unawaited(registerBackgroundUpdateCheck());
      // On-device "come back" reminder: schedule a nudge a day out, then act on a
      // reminder that just launched the app (its "Play On Repeat" action). Local
      // only — no server, no Firebase. See ReminderService.
      unawaited(reminderService.init().then((_) async {
        reminderService.bumpActivity(favArtist: await _favArtist());
        // Schedule the upcoming festival hellos ahead of time, so "Happy Diwali"
        // & co. land on the day even if the app is never opened in between.
        unawaited(reminderService.scheduleFestivals());
        // Arm the daily good-morning / good-evening nudges — they repeat every
        // day and fire with the app killed, so a listener gets a daily hello.
        unawaited(reminderService.scheduleDailyNudges());
        // Still a guest? Queue the one-time "create a free account" nudge. If a
        // saved session restores in a moment, onSignedIn cancels it.
        if (authService.user == null) {
          unawaited(reminderService.scheduleGuestNudge());
        }
        final launchAction = reminderService.consumePendingAction();
        if (launchAction == 'play') {
          unawaited(_controller.playRecommended());
        } else if (launchAction == 'recap') {
          // The December Recap nudge was tapped (maybe cold-launching the app).
          WidgetsBinding.instance.addPostFrameCallback((_) => openPagePath('/recap'));
        }
        unawaited(_planRecapNudge());
        // If a "download saved" notification cold-launched the app, open that
        // file now (a tap while running opens it straight away in ReminderService).
        unawaited(reminderService.openPendingDownload());
        // The host tapped "Let them in" on a join-request notification (maybe
        // cold-launching the app) → approve that person now.
        final approve = reminderService.consumePendingJamApprove();
        if (approve != null) unawaited(_jam.approveJoin(approve.code, approve.uid));
        // Notifications are the most device-specific thing the app touches —
        // a manufacturer that refuses an exact alarm, a channel a ROM will not
        // create. None of that is worth a crash report, and none of it stops
        // the music.
      }).catchError((_) {}));
    }
    WidgetsBinding.instance.addObserver(this);
    // The handler starts out "not on screen" (see MehfilAudioHandler.inForeground)
    // and normally learns otherwise from the `resumed` event below — but the
    // engine may have delivered its initial `resumed` before this observer
    // existed, so read the current state once here. Headless (a widget or media
    // key with the app closed) never reads as resumed, which is the point.
    audioHandler.inForeground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Going to background is the one moment a phone tab is guaranteed to run
    // code, and the website's one-write-per-session point — push then.
    // The handler also reads this to decide whether a video-only song can show
    // its video (foreground) or must play its muxed sound / be stepped past.
    audioHandler.inForeground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused) unawaited(audioHandler.rescueVideoOnlyInBackground());
    // Stop rotating the backdrop painting while nobody is looking — see
    // SceneRotation.setForeground.
    SceneRotation.setForeground(state == AppLifecycleState.resumed);
    // Battery saver can have been switched on while we were away, which is the
    // one moment it changes without the app hearing about it.
    if (state == AppLifecycleState.resumed) {
      unawaited(Perf.refreshBatterySaver());
      // Somebody who travelled while the app slept gets the new place's shelves.
      unawaited(refreshRegionIfStale());
    }
    // Back on screen: ask the room where it is now, rather than waiting up to
    // three seconds for the tick — a device that has just woken is the one
    // furthest out of step.
    if (state == AppLifecycleState.resumed) _jam.resync();
    // Messages that landed while the app was away were written by another
    // isolate, so the count in this one is stale until it reads the store
    // again.
    if (state == AppLifecycleState.resumed) {
      unawaited(InboxService.instance.refresh());
    }
    // A text box left focused with its keyboard already dismissed would bring
    // the keyboard back on resume — see dropStaleFocusOnLeave.
    if (state == AppLifecycleState.inactive) dropStaleFocusOnLeave();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // detached: the engine is being torn down (swiped from recents, killed).
      // Usually too late for a network write to finish, but Firestore queues
      // it and the periodic push while listening has already covered all but
      // the last half hour — so this is the last, cheap, best-effort send.
      _pausedAt = DateTime.now();
      if (state == AppLifecycleState.detached) _wasDetached = true;
      unawaited(_controller.pushToAccount());
    } else if (state == AppLifecycleState.resumed) {
      // Re-read connectivity first: after a long background the OS may not have
      // delivered the transition, leaving us wrongly "offline" — which blocks
      // search, open, radio and the home shelves (the "nothing works" symptom).
      unawaited(connectivity.refresh());
      // If the audio service was killed during a long background pause, the
      // queue was lost from memory — re-cue the saved session so the app doesn't
      // come back to a "nothing playing" screen. No-op when the queue survived.
      unawaited(_controller.restoreIfLost());
      // If the queue survived but the app was away long enough that the paused
      // stream URL likely expired, drop the stale source so the next play
      // re-resolves it fresh (rather than erroring and dead-ending to silence).
      final away = _pausedAt == null ? Duration.zero : DateTime.now().difference(_pausedAt!);
      // A new visit: reopened after being swiped away (always Home), or after a
      // real absence. The corner reel the listener closed comes back with it.
      final newVisit = _wasDetached;
      _wasDetached = false;
      if (newVisit) {
        openPagePath('/');
        visitStarted.value++;
      }
      if (newVisit || away >= const Duration(seconds: 30)) adsService.reopenCorner();
      unawaited(_controller.freshenAfterBackground(away));
      // Coming back after the day's target hour reconciles once — a phone left
      // open across midnight, or reopened next morning, still catches up.
      unawaited(syncService.maybeDailySync());
      // Any return pushes the "come back" reminder another day out, so it only
      // fires after a real day of not opening the app.
      unawaited(_favArtist().then((a) => reminderService.bumpActivity(favArtist: a)));
      final action = reminderService.consumePendingAction();
      if (action == 'play') unawaited(_controller.playRecommended());
      if (action == 'recap') openPagePath('/recap');
      unawaited(_planRecapNudge());
      // The host tapped "Let them in" on a join-request notification → approve.
      final approve = reminderService.consumePendingJamApprove();
      if (approve != null) unawaited(_jam.approveJoin(approve.code, approve.uid));
      // Reopening from the background is a natural moment to re-check for a new
      // build — a fresh one then surfaces the banner automatically (the build in
      // MyApp watches UpdateService). Not under test (its dialog is not tested).
      if (!underTest) unawaited(updateService.check());
    }
  }

  /// December: tell the reminder service whether the Recap is ready (the same
  /// test as the Home card), so it can plan its one gentle nudge. A no-op the
  /// rest of the year and for anyone without enough listening.
  Future<void> _planRecapNudge() async {
    try {
      final recs = await _controller.recommended();
      await reminderService.planRecapNudge(eligible: recs.length >= 5);
    } catch (_) {/* a nudge is never worth a crash */}
  }

  /// The widget's play button after the app was swiped out of recents: there
  /// was no media session left to take a transport key, so the button opened
  /// the app instead (see MehfilWidgetProvider) and lands here.
  ///
  /// The saved queue is restored asynchronously during startup, so this
  /// usually arrives before there is anything to play. Waiting for the restore
  /// — briefly, and only until the first song appears — is the difference
  /// between the button working and the app opening on a silent player.
  void _resumeFromWidget() {
    void start() {
      if (_controller.playing || _controller.tracks.isEmpty) return;
      unawaited(_controller.toggle().then((_) {
        if (!mounted) return;
        final nav = navigatorKey.currentState;
        if (nav != null) pushOnceNav(nav, PlayerScreen.route());
      }));
    }

    if (_controller.tracks.isNotEmpty) return start();
    Timer? giveUp;
    void onReady() {
      if (_controller.tracks.isEmpty) return;
      _controller.removeListener(onReady);
      giveUp?.cancel();
      start();
    }

    _controller.addListener(onReady);
    // Nothing to resume (no saved session, or a restore that failed): stop
    // listening rather than playing something minutes later out of nowhere.
    giveUp = Timer(const Duration(seconds: 8), () => _controller.removeListener(onReady));
  }

  /// The listener's most-recent artist (for a personalised come-back nudge), or
  /// null when none is known yet. Fails soft — a nudge without it is generic.
  Future<String?> _favArtist() async {
    try {
      final list = await _controller.recentArtists.all();
      return list.isNotEmpty ? list.first.name : null;
    } catch (_) {
      return null;
    }
  }

  /// A tap on the home-screen widget's like button (mehfil://widget/like).
  /// Toggles the current song's like on the running player — the single source
  /// of truth, so the notification heart and the widget heart both follow.
  void _onWidgetAction(Uri? uri) {
    if (uri == null || uri.host != 'widget' || uri.pathSegments.isEmpty) return;
    switch (uri.pathSegments.first) {
      case 'like':
        unawaited(_controller.toggleLikeCurrent());
      case 'resume':
        _resumeFromWidget();
      case 'open':
        break; // the launch itself is the whole action
      case 'play-recommended':
        // The now-playing widget's idle suggestion: start On Repeat and show the
        // player. A media key can't do this with no queue, so it launches here.
        unawaited(_controller.playRecommended().then((ok) {
          if (!mounted || !ok) return;
          final nav = navigatorKey.currentState;
          if (nav != null) pushOnceNav(nav, PlayerScreen.route());
        }));
      case 'play':
        // The playlists widget: play the tapped list by its id (Liked, Mixes or
        // any saved playlist). Show the player once it starts.
        final id = uri.queryParameters['t'];
        if (id != null && id.isNotEmpty) {
          unawaited(_controller.playSavedById(id).then((_) {
            if (!mounted) return;
            if (_controller.tracks.isNotEmpty && _controller.error == null) {
              final nav = navigatorKey.currentState;
              if (nav != null) pushOnceNav(nav, PlayerScreen.route());
            }
          }));
        }
    }
  }

  /// Open a link that launched or was sent to the app, then show the player.
  /// A broadcast whose notification was tapped: its own link if it has one,
  /// otherwise the message screen. Link-opening failures are the launcher's to
  /// report — a message is not worth a crash.
  void _onBroadcast(Broadcast m) {
    if (m.link.isNotEmpty) {
      // OUR OWN LINK MIGHT BE A DEEP LINK. A notification pointing at a song,
      // a playlist or an artist should land on that thing INSIDE the app, so
      // our host goes to _onDeepLink, which plays or opens it.
      //
      // Our host is NOT a promise that the app can show the page, though: a
      // page that exists only on the website (/download) falls through
      // _onDeepLink to openLink, which sends it to a browser. Only /about,
      // /privacy and /terms stay inside. Anything on somebody else's host goes
      // straight out.
      final host = Uri.tryParse(m.link)?.host;
      final ours = AppConfig.isOwnHost(host);
      unawaited(ours ? _onDeepLink(m.link) : openLink(m.link));
      return;
    }
    final nav = navigatorKey.currentState;
    if (nav == null) {
      // Too early: a cold-launch tap. Held for the first frame.
      _heldMessage = m;
      return;
    }
    nav.push(MessageScreen.route(m));
  }

  /// A message that arrived before there was anywhere to put it.
  Broadcast? _heldMessage;

  void _showHeldMessage() {
    final m = _heldMessage;
    if (m == null) return;
    _heldMessage = null;
    navigatorKey.currentState?.push(MessageScreen.route(m));
  }

  Future<void> _onDeepLink(String url) async {
    if (url.trim().isEmpty) return;
    // Our Spotlight page IS the app's Spotlight tab.
    if (Uri.tryParse(url)?.path == '/spotlight') {
      tabRequest.value = 3;
      return;
    }
    // Every other screen has its own link too (see page_links.dart).
    final uri = Uri.tryParse(url);
    if (uri != null && AppConfig.isOwnHost(uri.host) && uri.queryParameters.isEmpty &&
        openPagePath(uri.path)) {
      return;
    }
    // A "share all playlists" link carries the whole library — a short ?s=code
    // (fetched from the account) or a self-contained ?bundle=. Either way,
    // import them all rather than trying to play the link.
    final code = shareCodeOf(url);
    final bundle = bundleParamOf(url);
    if ((code != null && code.isNotEmpty) || (bundle != null && bundle.isNotEmpty)) {
      final b = code != null && code.isNotEmpty
          ? await _controller.fetchShareBundle(code)
          : bundle;
      if (b == null || b.isEmpty) {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that link.')));
        return;
      }
      final n = await _controller.importPlaylistBundle(b);
      // ONE shared source list is an invitation to listen, not a library copy
      // (a playlist share carries its source hidden in the bundle): it is saved
      // above, and now opens and plays like any pasted link.
      final lists = decodePlaylistBundle(b);
      if (lists.length == 1 && lists.single.url != null) {
        return _onDeepLink(lists.single.url!);
      }
      rootMessenger.showSnackBar(SnackBar(
          content: Text(n > 0
              ? '$n playlist${n == 1 ? '' : 's'} added to your library'
              : 'Those playlists are already in your library')));
      return;
    }
    // A shared artist link (our own /?artist=<name>) opens that artist's screen.
    final sharedArtist = Uri.tryParse(url)?.queryParameters['artist']?.trim();
    if (sharedArtist != null && sharedArtist.isNotEmpty) {
      final nav = navigatorKey.currentState;
      if (nav != null) pushOnceNav(nav, ArtistScreen.route(sharedArtist));
      return;
    }
    // A shared SONG that had no video id to name it by (our own
    // /?song=<title>&by=<who>) — see PlayerController.linkForTrack. Played by
    // name, exactly as picking it out of the search results is.
    final shared = Uri.tryParse(url);
    final sharedSong = shared?.queryParameters['song']?.trim();
    if (sharedSong != null && sharedSong.isNotEmpty) {
      final by = shared?.queryParameters['by']?.trim();
      await _controller.playSearchResult(Track(
        title: sharedSong.length > 200 ? sharedSong.substring(0, 200) : sharedSong,
        artist: (by == null || by.isEmpty) ? null : by,
      ));
      return;
    }
    /// A JAM LINK IS NOT A REQUEST TO PLAY SOMETHING — it is a request to join a
    /// room that is already playing. Whatever this phone was listening to is
    /// left where it was; the room's timeline arrives in a moment and takes over.
    ///
    /// Signed in → send the join request now (the host still approves, and this
    /// device hears nothing until they do — so auto-join is safe). Not signed in
    /// → remember the code and open the sheet's sign-in prompt; the join fires
    /// the moment they're in (see [authService.onSignedIn] + [_pendingJamJoin]).
    final jam = jamFromUrl(url);
    if (jam != null) {
      _jam.invite = jam;
      if (authService.user != null) {
        unawaited(_jam.join(jam));
      } else {
        _pendingJamJoin = jam;
      }
      final ctx = navigatorKey.currentContext;
      if (ctx != null) unawaited(showJamSheet(ctx));
      return;
    }
    // A spotify.link mobile short link hides the real entity behind a redirect —
    // expand it, then treat the canonical URL like any other link below.
    var link = url;
    final short = _controller.spotifyShortLink(url);
    if (short != null) {
      final resolved = await _controller.expandSpotifyShortLink(short);
      if (resolved == null) {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that Spotify link.')));
        return;
      }
      link = resolved;
    }
    // An artist link (any platform) has no track list — resolve it to a name and
    // open the artist screen instead of trying to import it.
    final artist = _controller.artistLink(link);
    if (artist != null) {
      final name = await _controller.resolveArtistName(artist);
      final nav = navigatorKey.currentState;
      if (name != null && nav != null) {
        pushOnceNav(nav, ArtistScreen.route(name));
      } else {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that artist.')));
      }
      return;
    }
    // A YouTube channel link has no single playable item — open the connector
    // (pre-filled) so its public playlists can be brought across.
    if (_controller.channelLink(link) != null) {
      final ctx = navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) unawaited(showConnectorsSheet(ctx, link));
      return;
    }
    // Our own site, with nothing in it to play (/about, /privacy, the page a
    // notification pointed at). These reach the app rather than a browser
    // because Mehfil is a verified handler for that domain — see
    // isOwnSitePage — and searching for the URL plays something unrelated.
    final linkHost = Uri.tryParse(link)?.host ?? '';
    if (AppConfig.isOwnHost(linkHost)) {
      if (isOwnSitePage(link, linkHost)) await openLink(link);
      // Our own site with nothing in it to play (the home page, or a link with
      // only tracking parameters): the app is already open — never search for
      // the URL as if it were words.
      return;
    }
    // voicePlay, not open: an assistant's App Action arrives here as the words
    // that were spoken (DeepLinkService unwraps ?q=), and "my road trip
    // playlist" should open the saved list rather than search for those words.
    // A real link goes straight through to open() inside voicePlay.
    await _controller.voicePlay(link);
    if (!mounted) return;
    if (_controller.tracks.isNotEmpty && _controller.error == null) {
      final nav = navigatorKey.currentState;
      if (nav != null) pushOnceNav(nav, PlayerScreen.route());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deepLinks.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: _controller),
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: statsService),
        ChangeNotifierProvider.value(value: authService),
        ChangeNotifierProvider.value(value: connectivity),
        ChangeNotifierProvider.value(value: networkQuality),
        ChangeNotifierProvider.value(value: _jam),
        ChangeNotifierProvider.value(value: updateService),
        ChangeNotifierProvider.value(value: adsService),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [navTracker],
        scaffoldMessengerKey: scaffoldMessengerKey,
        title: 'Mehfil',
        debugShowCheckedModeBanner: false,
        theme: mehfilTheme(),
        home: const MainShell(),
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          final set = context.watch<SettingsService>();
          final update = context.watch<UpdateService>();

          // Too far behind → a blocking gate OVER the whole app, so a very old
          // build cannot keep running. A merely-available update instead shows a
          // dismissible banner, once. See UpdateService.
          if (update.hasOptionalToShow) {
            update.markOptionalShown();
            WidgetsBinding.instance.addPostFrameCallback((_) => showUpdateBanner(update));
          }
          final Widget content;
          if (update.updating) {
            // The blocking download/install screen — nothing else is usable while
            // an update runs (which is the point).
            content = UpdatingScreen(service: update, forced: update.forced);
          } else if (update.forced) {
            content = ForceUpdateScreen(service: update);
          } else {
            content = child ?? const SizedBox.shrink();
          }

          // Cap the OS "Font size": a huge one otherwise overflows rows and
          // buttons. Device scale is clamped, then the listener's own
          // Normal/Large/Larger step applies on top, bounded again. The OS
          // "Display size" is capped separately in MainActivity (densityDpi) —
          // both mirror ecommerce_app's clamped scaling.
          final deviceScale = mq.textScaler.scale(1.0);
          final finalScale = set.effectiveScale(deviceScale);

          // Status/nav bars blend into the app's ink backdrop, and a tap on any
          // empty area drops the keyboard — the two basics every screen expects.
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              // Stop Android painting a grey contrast scrim behind the bars —
              // that's the odd band; let the app's backdrop show through.
              systemStatusBarContrastEnforced: false,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
              systemNavigationBarIconBrightness: Brightness.light,
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              // previouslyFocusedChild so a tapped-away search field isn't kept as
              // the scope's focusedChild and restored (reopening the keyboard).
              onTap: () => FocusManager.instance.primaryFocus
                  ?.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild),
              child: MediaQuery(
                data: mq.copyWith(textScaler: TextScaler.linear(finalScale)),
                child: SnackHost(viewInsetBottom: mq.viewInsets.bottom, child: content),
              ),
            ),
          );
        },
      ),
    );
  }
}
