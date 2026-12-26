import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:video_player/video_player.dart';

import '../main.dart';
import '../models/track.dart';
import '../services/ads_service.dart';
import '../services/inbox_service.dart';
import '../services/playlist_bundle.dart' show selfShareLink;
import '../services/debug_log.dart';
import 'theater_screen.dart' show miniVideo;
import '../nav.dart';
import '../services/auth_service.dart';
import '../services/security_service.dart';
import '../services/jam_service.dart';
import '../state/player_controller.dart';
import '../services/perf.dart';
import '../theme.dart';
import '../widgets/branded_footer.dart';
import 'jam_sheet.dart';
import 'reels_screen.dart';
import '../widgets/artwork.dart';
import '../widgets/auto_playlists.dart';
import '../widgets/connectors.dart';
import '../widgets/ads.dart';
import '../widgets/glass.dart';
import '../widgets/taste_shelf.dart';
import '../services/network_quality.dart';
import '../widgets/offline_banner.dart';
import '../widgets/offline_dialog.dart';
import '../widgets/profile_avatar.dart';
import 'home_intro.dart';
import 'library_sheet.dart';
import 'notifications_screen.dart';
import 'artist_screen.dart';
import 'playlist_detail_screen.dart';
import 'queue_sheet.dart';
import 'search_results_sheet.dart';
import 'settings_sheet.dart';
import 'feedback_sheet.dart';
import '../services/review_prompt.dart';
import '../services/login_prompt.dart';
import 'auth_sheet.dart';
import 'onboarding_screen.dart';
import 'songs_sections.dart';
import 'tour.dart';

/// The app shell: three tabs (Home / Search / Library) with the mini player
/// docked above the bottom bar — a real app shape, not a single web page.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  final _pasteKey = GlobalKey();
  final _queueKey = GlobalKey();
  final _accountKey = GlobalKey();
  var _searchKey = GlobalKey<_SearchTabState>();
  // Bumped when a tab is re-tapped: a new key remounts that tab from scratch.
  final _tabGen = <int>[0, 0, 0, 0];
  // The three tabs live in a swipeable PageView (Home ↔ Search ↔ Library, like
  // WhatsApp/Instagram); the bottom bar animates it and a swipe drives the bar.
  final _pageController = PageController();

  /// Open the Search tab and focus its bar — from the Home search launcher. The
  /// focus is deferred a frame so the tab is on screen first.
  void _goToSearch() {
    if (_index != 1) _pageController.jumpToPage(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchKey.currentState?.focusInput();
    });
  }

  /// Switch bottom tabs — animate the PageView; [_onPageChanged] syncs the rest.
  void _selectTab(int i) {
    if (_index == i) {
      // Re-tapping the tab you're on starts it over — scrolled to the top, a
      // search cleared, its screens back to their first state — by REMOUNTING
      // it (a fresh key = a fresh widget tree), the way Instagram / YouTube
      // treat a tap on the current tab. The search tab's GlobalKey is renewed
      // too, else Flutter would reparent the old state into the new tree.
      setState(() {
        _tabGen[i]++;
        if (i == 1) _searchKey = GlobalKey<_SearchTabState>();
      });
      return;
    }
    _pageController.animateToPage(i,
        duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  /// A tab became current (via tap-animate or a swipe): close the keyboard (an
  /// outside tap) and, when leaving Search, clear its box into the history.
  void _onPageChanged(int i) {
    if (_index == i) return;
    // previouslyFocusedChild (not the default scope disposition), so the search
    // field is NOT remembered as the scope's focusedChild — otherwise popping a
    // pushed route (e.g. a playlist opened from Home) restored its focus and the
    // keyboard reopened unprompted on a tab with no text field.
    FocusScope.of(context).unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    if (_index == 1 && i != 1) _searchKey.currentState?.commitAndClear();
    setState(() => _index = i);
  }

  @override
  void initState() {
    super.initState();
    replayTour = _startTour;
    _initShortcuts();
    tabRequest.addListener(_onTabRequest);
    visitStarted.addListener(_onNewVisit);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onTabRequest());
    // Wait for auth to settle before the first-run flow, so a signed-in user
    // reinstalling isn't wrongly shown the wizard (their taste comes from their
    // account) and the sign-in nudge never fires at a signed-in listener. A
    // guest reaches `ready` just as fast (the auth listener fires with null).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (authService.ready) {
        _startFirstRunFlow();
      } else {
        authService.addListener(_onAuthReady);
      }
    });
  }

  @override
  void dispose() {
    tabRequest.removeListener(_onTabRequest);
    visitStarted.removeListener(_onNewVisit);
    try {
      context.read<AdsService>().removeListener(_onTabRequest);
    } catch (_) {}
    _pageController.dispose();
    super.dispose();
  }

  /// Land on the tab something outside asked for (Spotlight, from a
  /// notification), closing anything open on top of the shell first.
  DateTime? _tabWaitSince;

  void _onTabRequest() {
    final t = tabRequest.value;
    if (t == null || !mounted) return;
    final ads = context.read<AdsService>();
    if (t == 3 && ads.config.creativesFor('reels').isEmpty) {
      // Cold start: the ads config may not have loaded yet. Keep the request
      // and retry when it arrives, for at most 30 s.
      _tabWaitSince ??= DateTime.now();
      if (DateTime.now().difference(_tabWaitSince!) > const Duration(seconds: 30)) {
        tabRequest.value = null;
        _tabWaitSince = null;
        return;
      }
      ads.removeListener(_onTabRequest);
      ads.addListener(_onTabRequest);
      return;
    }
    context.read<AdsService>().removeListener(_onTabRequest);
    _tabWaitSince = null;
    tabRequest.value = null;
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    _goToTab(t);
  }

  bool _nudging = false;

  /// Opened again after being swiped away while the process lived on: the
  /// first-run flow does not run again (it is once per process), so a guest is
  /// asked to sign in here, exactly as on a cold start.
  Future<void> _onNewVisit() async {
    if (_nudging || !mounted || !authService.ready || authService.user != null) return;
    _nudging = true;
    try {
      if (await _askToSignIn() && mounted) await showAuthSheet(context);
    } finally {
      _nudging = false;
    }
  }

  void _onAuthReady() {
    if (!authService.ready) return;
    authService.removeListener(_onAuthReady);
    if (mounted) _startFirstRunFlow();
  }

  /// First-run: personalize (anyone with little listening and no taste yet),
  /// then nudge sign-in, then the guided tour — one at a time so they never stack.
  Future<void> _startFirstRunFlow() async {
    if (!mounted) return;
    // Taste wizard for ANYONE (guest or signed-in) with no taste yet and too
    // little listening to personalize from (< 10 songs). With more it's skipped:
    // the home's "Because you listened" + the auto-radio take over from habits.
    //
    // The decision is made from LOCAL data — no Firebase read on a returning
    // device. The one read is ONLY when a signed-in listener looks sparse locally
    // (< 10 songs, no taste): that can't tell a brand-new account from a fresh
    // device whose account hasn't synced down yet, so we confirm against the
    // account before deciding.
    if (!settings.tasteSeen && !settings.hasTaste) {
      var songs = (await songsService.all()).length;
      if (!mounted) return;
      // A signed-in listener we can't verify offline is left UNDECIDED: showing
      // the wizard could re-ask an onboarded account and overwrite its taste on
      // reconnect. Defer the whole first-run flow to the next (online) launch.
      if (authService.user != null &&
          songs < 10 &&
          !context.read<PlayerController>().online) {
        return;
      }
      if (authService.user != null && songs < 10) {
        final remote = await syncService.pullTaste();
        if (!mounted) return;
        if (remote != null) {
          await settings.applyRemoteTaste(remote.genres, remote.artists);
        } else {
          await syncService.pullSongs();
          songs = (await songsService.all()).length;
        }
        if (!mounted) return;
      }
      if (!settings.hasTaste) {
        if (songs < 10) {
          await Navigator.of(context).push(OnboardingScreen.route());
        } else {
          settings.markTasteSkipped();
        }
      }
    }
    if (!mounted) return;
    // Sign-in nudge for a guest — the app was opened fresh (this flow runs once
    // per cold launch via _onAuthReady, never on a resume-from-background), so
    // a guest CAN be asked again each cold start, but LoginPrompt.claim() backs
    // that off the same way the review ask does (ask, then wait a day, then
    // longer) instead of asking every single time forever. A signed-in listener
    // is never nagged, and _onAuthReady already waited for the session restore
    // to settle so a returning account isn't asked in the flash before it loads.
    // For a brand-new guest it lands AFTER the taste wizard above (they never
    // stack). `shownWizard` is unused now the wizard no longer gates it.
    if (authService.user == null && await LoginPrompt().claim()) {
      if (!mounted) return;
      settings.markLoginPromptSeen();
      if (await _askToSignIn() && mounted) await showAuthSheet(context);
      // Falls through to the tour rather than returning: first run reads
      // genres → home → sign-in → tour, in one launch. Returning here used to
      // push the tour to the NEXT launch for a brand-new guest, which is the
      // one listener it was written for. The website now runs this same order.
    }
    if (!settings.tourSeen && mounted) {
      settings.markTourSeen();
      _startTour();
      return; // the tour owns this launch; the review ask waits for the next
    }
    // The promo popup, if an admin turned it on, comes LAST and only on a
    // launch the first-run sequence did not take over: a listener being shown
    // the genre wizard, the sign-in nudge or the tour never meets an ad on
    // top of it. It is its own await so the review ask still follows.
    if (mounted) await maybeShowAdPopup(context);
    if (mounted) await _maybeAskForReview();
  }

  /// The ask for a word about Mehfil, once it has actually played something for
  /// them (see ReviewPrompt for the whole rule).
  ///
  /// A banner and not a dialog: a review is a favour, and a favour is asked
  /// from the side of the room. It also means it can share a launch with
  /// anything else that came first without stacking on top of it.
  Future<void> _maybeAskForReview() async {
    // Straight off the disk, not statsService.stats: the totals load
    // asynchronously at boot and may not have arrived by this point in the
    // flow, which would read as "never listened to anything" every time.
    final songs = (await statsService.read()).songs;
    if (!await ReviewPrompt().claim(songs: songs)) return;
    if (!mounted) return;
    const m = rootMessenger;
    m.showMaterialBanner(MaterialBanner(
      backgroundColor: AppInk.c600,
      leading: const Icon(Icons.star_rounded, color: Gold.c400),
      content: const Text(
        'Enjoying Mehfil? A word about it goes further than you would think.',
        style: TextStyle(color: Cream.c50),
      ),
      actions: [
        TextButton(
          onPressed: m.hideCurrentMaterialBanner,
          child: const Text('Not now', style: TextStyle(color: Cream.c400)),
        ),
        TextButton(
          onPressed: () {
            m.hideCurrentMaterialBanner();
            showModalBottomSheet(
              context: context,
              backgroundColor: Colors.transparent,
              isScrollControlled: true,
              builder: (_) => const FeedbackSheet(),
            );
          },
          child: const Text('Rate it',
              style: TextStyle(color: Gold.c400, fontWeight: FontWeight.w800)),
        ),
      ],
    ));
  }

  /// The one-time first-run nudge. Returns true if the listener chose to sign in.
  Future<bool> _askToSignIn() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppInk.c700,
        title: const Text('Save your music', style: TextStyle(color: Cream.c50)),
        content: const Text(
          'Sign in to keep your playlists, likes and taste across your phone and the website. '
          'It stays free — everything works without an account too.',
          style: TextStyle(color: Cream.c200, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not now', style: TextStyle(color: Cream.c400)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Gold.c400, foregroundColor: AppInk.c900),
            child: const Text('Sign in'),
          ),
        ],
      ),
    );
    return go ?? false;
  }

  // ── launcher shortcuts (long-press the app icon) — ported from ecommerce_app ─
  // A native convenience; a failure here must never affect launch.
  static const _shortcutPlay = 'action_play';
  static const _shortcutSearch = 'action_search';
  static const _shortcutLibrary = 'action_library';

  void _initShortcuts() {
    if (kIsWeb) return; // native-only
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        const quickActions = QuickActions();
        await quickActions.initialize(_onShortcut);
        await quickActions.setShortcutItems(const [
          ShortcutItem(type: _shortcutPlay, localizedTitle: 'Play'),
          ShortcutItem(type: _shortcutSearch, localizedTitle: 'Search'),
          ShortcutItem(type: _shortcutLibrary, localizedTitle: 'Library'),
        ]);
      } catch (_) {/* shortcuts are a nicety — never break launch over them */}
    });
  }

  /// Move to a tab from a launcher shortcut. The tabs live in a PageView, so it
  /// is the PAGE that must move — setting `_index` alone only lit the bottom bar
  /// while the screen stayed on Home (the "wrong screen under the right tab"
  /// bug). On a cold launch the PageView may not be attached yet, so defer the
  /// jump a frame; `_onPageChanged` then syncs `_index`.
  void _goToTab(int i) {
    if (_pageController.hasClients) {
      _pageController.jumpToPage(i);
    } else {
      setState(() => _index = i);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) _pageController.jumpToPage(i);
      });
    }
  }

  /// Focus the search box (and pop the keyboard) once the Search tab exists.
  /// From a launcher shortcut the app may be COLD — the PageView hasn't built
  /// tab 1 yet, so its state is momentarily null; retry a few times until it is.
  void _focusSearchSoon([int tries = 0]) {
    if (!mounted) return;
    final st = _searchKey.currentState;
    if (st != null) {
      st.focusInput();
      return;
    }
    if (tries < 12) {
      Future.delayed(const Duration(milliseconds: 100),
          () => _focusSearchSoon(tries + 1));
    }
  }

  void _onShortcut(String type) {
    if (!mounted) return;
    switch (type) {
      case _shortcutSearch:
        _goToTab(1);
        // Land IN the box with the keyboard up — the point of a Search shortcut.
        _focusSearchSoon();
      case _shortcutLibrary:
        _goToTab(2);
      case _shortcutPlay:
        _goToTab(0);
        final c = context.read<PlayerController>();
        if (c.tracks.isNotEmpty) {
          if (!c.playing) c.toggle();
          pushNowPlaying(Navigator.of(context));
        }
    }
  }

  void _startTour() {
    setState(() => _index = 0); // the tour's targets live on Home
    showTour(context, [
      const TourStep(
        title: 'Welcome to Mehfil',
        body:
            'Play any playlist — Spotify, Apple Music, Gaana, Deezer and more — as audio or video, save it for offline, and listen together in a jam. A quick look around; leave any time.',
      ),
      TourStep(
        target: _pasteKey,
        title: 'Start with a link',
        body:
            'Tap here to search — paste a playlist or song link, or just type. Results appear as you go, and a link opens straight away.',
      ),
      TourStep(
        target: _queueKey,
        title: 'Everything coming up',
        body:
            'The whole queue, in order. Drag to reorder, add a song or merge a playlist — the music keeps playing.',
      ),
      TourStep(
        target: _accountKey,
        title: 'You',
        body:
            'Your picture, top-left. Tap it to sign in (optional), see your listening, and learn more. Signing in keeps your library on every device.',
      ),
      const TourStep(
        title: 'Search and Library',
        body:
            'The tabs below: Search finds songs you have played and brings in the playlists of a whole channel. Library keeps your playlists, pinned first.',
      ),
      const TourStep(
        title: 'The full player',
        body:
            'What is playing sits above the tabs — tap it for the full player. The heart likes the song; the “⋯” holds add to playlist, lyrics, speed, video and share.',
      ),
      // The four below have no spotlight target on purpose: they live on other
      // screens, and a tour that walks somebody away from Home loses them.
      // They are here because none of them was findable — the first question
      // asked about each was "where is that?".
      const TourStep(
        title: 'Never play this again',
        body:
            'A song you cannot stand, or a whole artist: the “⋯” on any song blocks it. It then never plays — not in a mix, not on the radio, not when a playlist reaches it — and it shows up greyed with a ⊘ wherever it is listed. Settings → Blocked songs & artists takes any of it back.',
      ),
      const TourStep(
        title: 'Not available offline',
        body:
            'A greyed song with a crossed-out cloud is one this phone has not saved yet — it needs a connection, nothing more. Save a song or a playlist for offline from its “⋯” and it plays with no network at all.',
      ),
      const TourStep(
        title: 'Messages are kept',
        body:
            'The bell at the top holds everything Mehfil has sent you — news, and the good-morning and good-evening hellos — so nothing is lost when a notification is swiped away. A dot on the bell means something is unread.',
      ),
      const TourStep(
        title: 'On your home screen, and telling us things',
        body:
            'Settings → Home screen widgets puts what is playing, or your playlists, a tap away. And Settings → Report a problem reaches us about anything at all — it does not have to be about a song.',
      ),
    ]);
  }

  final _barKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // Tell the snackbar host how tall the docked bar is (mini player + tabs), so
    // toasts float above it — see SnackHost in nav.dart.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final h = _barKey.currentContext?.size?.height ?? 0;
      if (h != shellBarHeight.value) shellBarHeight.value = h;
    });
    // The offline/poor-network strip takes the status-bar inset itself; when
    // it's showing, the tabs must NOT also add it, or the page (and its pinned
    // title) slid down by a whole extra inset — the "app bar slides down".
    final bannerShowing =
        context.watch<NetworkQualityService>().quality != NetworkQuality.good;
    // Device back from a non-Home tab goes HOME, not out of the app — the
    // expected Android behaviour (leaving Search shouldn't exit). Only Home
    // itself lets the back fall through to the system (which then leaves).
    // The corner reel floats over everything, but never over the transport:
    // it is offset by whatever is docked at the bottom (mini player + tabs).
    final reelInset =
        MediaQuery.paddingOf(context).bottom + 64 + (c.tracks.isEmpty ? 0 : 76);
    // THE FOURTH TAB ONLY EXISTS WHEN THERE IS A FEED TO PUT IN IT. With the
    // format off — which is how it ships — this is false and the app is the
    // three-tab app it has always been, down to the last pixel of the bar.
    final adsService = context.watch<AdsService>();
    final reels = adsService.config.reels;
    final showReels = adsService.config.creativesFor('reels').isNotEmpty;
    // The feed can go away under a listener standing on it (the admin turns it
    // off while the app is open). Fall back to Home rather than leaving the
    // bar pointing at a tab that is no longer there.
    if (!showReels && _index > 2) {
      _index = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) _pageController.jumpToPage(0);
      });
    }
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(0);
      },
      child: Stack(children: [
      Scaffold(
      // NO TOP INSET HERE ANY MORE.
      //
      // `SafeArea` reserved the status bar for the whole shell, so that strip
      // was painted by the Scaffold — flat `AppInk.c900` — while the home tab's
      // backdrop only started underneath it. The join showed as a black band
      // above a lighter page: the odd strip at the top of the screen.
      //
      // Each tab takes the inset itself now. The home tab lets its backdrop run
      // full-bleed and pads its own pinned title row; the other two keep a
      // plain `SafeArea` and look exactly as they did.
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            // NOT wrapped in a `SafeArea` here — that was the black strip.
            // `SafeArea` pads whether or not its child has any size, so with
            // the banner collapsed (the normal state, i.e. online) the Column
            // still began with a status-bar-tall empty box painted by the
            // Scaffold's flat ink, and the backdrop started below it again.
            // The banner takes the inset itself, only when it is actually on.
            const OfflineBanner(),
            Expanded(
              // When the banner is up it already consumed the status-bar inset,
              // so strip the top inset from the tabs to stop the double gap.
              child: MediaQuery.removePadding(
                context: context,
                removeTop: bannerShowing,
                child: PageView(
                  controller: _pageController,
                  onPageChanged: _onPageChanged,
                  // Keep every tab alive across swipes, like the old IndexedStack,
                  // so scroll positions and the search box survive a tab change.
                  children: [
                    _KeepAlive(
                      key: ValueKey('home${_tabGen[0]}'),
                      child: AdBannerWrap(
                        screen: 'home',
                        child: _HomeTab(
                            pasteKey: _pasteKey,
                            queueKey: _queueKey,
                            accountKey: _accountKey,
                            onSearchTap: _goToSearch),
                      ),
                    ),
                    _KeepAlive(
                        key: ValueKey('search${_tabGen[1]}'),
                        child: AdBannerWrap(
                            screen: 'search',
                            child: _SearchTab(key: _searchKey))),
                    _KeepAlive(
                        key: ValueKey('library${_tabGen[2]}'),
                        child: AdBannerWrap(
                            screen: 'library',
                            child: _LibraryTab(active: _index == 2))),
                    // No AdBannerWrap: a banner ad over the ad feed.
                    if (showReels)
                      _KeepAlive(
                          key: ValueKey('reels${_tabGen[3]}'),
                          child: ReelsTab(active: _index == 3)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Column(
        key: _barKey,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.tracks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              // Isolate the docked player's raster from the nav bar beside it.
              child: RepaintBoundary(child: MiniBar(controller: c)),
            ),
          NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: _selectTab,
            backgroundColor: AppInk.c800,
            indicatorColor: Gold.c400.withValues(alpha: 0.18),
            height: 64,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: [
              const NavigationDestination(
                  icon: Icon(Icons.home_outlined, color: Cream.c400),
                  selectedIcon: Icon(Icons.home_rounded, color: Gold.c400),
                  label: 'Home'),
              const NavigationDestination(
                  icon: Icon(Icons.search_outlined, color: Cream.c400),
                  selectedIcon: Icon(Icons.search_rounded, color: Gold.c400),
                  label: 'Search'),
              const NavigationDestination(
                  icon: Icon(Icons.library_music_outlined, color: Cream.c400),
                  selectedIcon: Icon(Icons.library_music_rounded, color: Gold.c400),
                  label: 'Library'),
              if (showReels)
                NavigationDestination(
                    icon: const Icon(Icons.play_circle_outline_rounded,
                        color: Cream.c400),
                    selectedIcon: const Icon(Icons.play_circle_fill_rounded,
                        color: Gold.c400),
                    label: reels.label),
            ],
          ),
        ],
      ),
      ),
      AdCornerReel(bottomInset: reelInset),
      ]),
    );
  }
}

// ── Home tab ─────────────────────────────────────────────────────────────────

class _HomeTab extends StatefulWidget {
  const _HomeTab(
      {required this.pasteKey,
      required this.queueKey,
      required this.accountKey,
      required this.onSearchTap});
  final GlobalKey pasteKey;
  final GlobalKey queueKey;
  final GlobalKey accountKey;
  /// Tapping the Home search bar jumps to the Search tab and focuses its field —
  /// so links and text follow the one search flow there, not a second one here.
  final VoidCallback onSearchTap;

  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  void _sheet(Widget child) => openOnce(
        child.runtimeType.toString(), // one open per sheet type — no double-tap stack
        () => showModalBottomSheet(
          context: context,
          backgroundColor: Colors.transparent,
          isScrollControlled: true,
          // Keep sheet content clear of the status bar and the home indicator.
          builder: (_) => SafeArea(top: false, child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PlayerController>();
    // The landing breathes with whatever is playing — a soft wash of its art,
    // or a calm gold glow on ink when nothing is. The title row pins at the top;
    // the clock and greeting scroll away beneath it; then the search bar pins
    // just below the title; the rest scrolls under both.
    // The status bar's height, taken here rather than by a `SafeArea` around
    // the whole shell. The backdrop then reaches the very top of the screen and
    // the pinned title row simply grows by that much and pads its contents
    // down — so the strip behind the clock is the same wash as the page,
    // instead of the Scaffold's flat ink showing above it.
    final inset = MediaQuery.paddingOf(context).top;

    return ArtworkBackdrop(
      imageUrl: c.current?.thumbnail,
      child: CustomScrollView(
          slivers: [
            SliverPersistentHeader(
                pinned: true,
                delegate: _PinnedBar(58 + inset,
                    Padding(padding: EdgeInsets.only(top: inset), child: _titleRow(c)))),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Clock(),
                    SizedBox(height: 16),
                    GreetingLine(),
                    _SecurityNotice(),
                  ],
                ),
              ),
            ),
            SliverPersistentHeader(pinned: true, delegate: _PinnedBar(78, _pasteBar(c))),
            if (c.error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                  child: Text(c.error!,
                      style: const TextStyle(color: Color(0xFFE58B8B), fontSize: 13)),
                ),
              ),
            const SliverToBoxAdapter(child: HomeIntro()),
          ],
      ),
    );
  }

  Widget _titleRow(PlayerController c) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 10, 0),
        child: Row(
          children: [
            // Identity lives here now — a round avatar top-left, the way Spotify
            // puts it. Same "You" sheet the old person-icon opened.
            Padding(
              key: widget.accountKey,
              padding: const EdgeInsets.only(right: 12),
              child: const ProfileAvatar(),
            ),
            // THE NAME IS NEVER CUT. It is the app's own name, so it shrinks
            // before it shortens: FittedBox scales it down on a narrow phone
            // rather than handing back "मह…".
            //
            // Expanded, and no Spacer after it: a Flexible name beside a
            // Spacer are both flex 1, so they SPLIT the leftover width and the
            // name got half of what was free — enough to ellipsize it on a
            // 360dp screen even though the whole word fitted. Expanded takes
            // that space itself and the icons still sit hard right, because the
            // text inside is left-aligned and the box fills the gap.
            const Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('महफ़िल',
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 26,
                          color: Cream.c50,
                          height: 1,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ),
            // What Mehfil has sent this phone. A dot while any are unread —
            // the shade forgets them, this does not.
            ValueListenableBuilder<int>(
              valueListenable: InboxService.instance.unread,
              builder: (context, unread, _) => IconButton(
                tooltip: unread > 0 ? 'Notifications ($unread new)' : 'Notifications',
                onPressed: () => Navigator.of(context)
                    .push(NotificationsScreen.route())
                    .then((_) => InboxService.instance.refresh()),
                visualDensity: VisualDensity.compact,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.notifications_none_rounded, color: Gold.c400),
                    if (unread > 0)
                      Positioned(
                        right: -1,
                        top: -1,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: Lamp.flame,
                            shape: BoxShape.circle,
                            // Ringed in the bar's own colour so the dot reads
                            // as separate from the bell behind it.
                            border: Border.all(color: AppInk.c900, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Take a tour',
              onPressed: () => replayTour?.call(),
              icon: const Icon(Icons.help_outline_rounded, color: Gold.c400),
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: () => Navigator.of(context).push(SettingsScreen.route()),
              icon: const Icon(Icons.settings_rounded, color: Gold.c400),
              visualDensity: VisualDensity.compact,
            ),
            IconButton(
              key: widget.queueKey,
              tooltip: 'Up next',
              onPressed: () => _sheet(ChangeNotifierProvider.value(
                  value: c, child: const QueueSheet())),
              icon: const Icon(Icons.queue_music_rounded, color: Gold.c400),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      );

  // A launcher, not an input: tapping it opens the Search tab and focuses its
  // bar (Spotify's Home search). The one search flow — links and text — lives
  // there, so Home no longer has a second, parallel one.
  Widget _pasteBar(PlayerController c) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
        child: GestureDetector(
          onTap: widget.onSearchTap,
          child: GlassPanel(
            key: widget.pasteKey,
            radius: 30,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              children: const [
                // A leading search glyph, matching the Search tab's bar so the
                // two hero search fields read the same.
                Icon(Icons.search_rounded, color: Cream.c400, size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Text('Paste a link, or search',
                      style: TextStyle(color: Cream.c600, fontSize: 15)),
                ),
              ],
            ),
          ),
        ),
      );
}

/// A fixed-height header that pins to the top as the page scrolls. Painted with
/// the app's ink so scrolling content never shows through it.
class _PinnedBar extends SliverPersistentHeaderDelegate {
  _PinnedBar(this.height, this.child);
  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    // A frosted bar: blur PLUS a soft ink scrim.
    //
    // Blur alone (the previous version) did not fully hide fast-scrolling or
    // over-scrolled content — playlists read as sitting ON TOP of the bar. A
    // scrim was avoided before because a flat 0.6 near-black over the backdrop
    // showed as a black band; the fix for THAT is a top-to-bottom GRADIENT
    // (lighter where it meets the page above, stronger over the incoming
    // content below), so there is no hard seam but nothing bleeds through
    // either. Over the already-dark artwork backdrop this reads as a gentle
    // frost, not a block.
    // TWO of these are pinned on the home screen at once, and a blur behind a
    // pinned bar is the worst case there is: it re-samples what is scrolling
    // past on EVERY frame of every scroll, which is exactly when a dropped
    // frame gets noticed. Lite mode drops the filter and leans on the scrim,
    // which was already doing the real work of hiding the content below and is
    // simply darkened to finish the job on its own.
    return ValueListenableBuilder<bool>(
      valueListenable: Perf.lite,
      builder: (context, lite, _) {
        // The blur re-samples what scrolls behind it every frame; a
        // RepaintBoundary caches the bar's own text/icons so they aren't
        // re-rastered along with it.
        final bar = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: lite
                  ? [AppInk.c900.withValues(alpha: 0.86), AppInk.c900.withValues(alpha: 0.96)]
                  : [AppInk.c900.withValues(alpha: 0.45), AppInk.c900.withValues(alpha: 0.72)],
            ),
          ),
          child: RepaintBoundary(child: SizedBox(height: height, child: child)),
        );
        if (lite) return ClipRect(child: bar);
        return ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: bar,
          ),
        );
      },
    );
  }

  @override
  bool shouldRebuild(_PinnedBar old) => old.child != child || old.height != height;
}

// ── Search tab ───────────────────────────────────────────────────────────────

/// Keeps a PageView child alive when swiped off-screen (so a tab's scroll and
/// state survive), matching the old IndexedStack's keep-everything behaviour.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({super.key, required this.child});
  final Widget child;
  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _SearchTab extends StatefulWidget {
  const _SearchTab({super.key});
  @override
  State<_SearchTab> createState() => _SearchTabState();
}

class _SearchTabState extends State<_SearchTab> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  // The debounced query that drives the live results. Empty = show the browse
  // page. Updated a short beat after typing stops so we don't fire a search on
  // every keystroke (Spotify-style live search).
  Timer? _debounce;
  String _query = '';
  // Bumped when a term is added to the history, so the recent-searches chips
  // (keyed on it) reload the next time the browse page shows.
  int _historyVersion = 0;
  // Clears a stale "Nothing was found" once the box has been empty a moment —
  // that message is about a search, so it shouldn't linger over an empty box.
  Timer? _clearErrorTimer;

  @override
  void initState() {
    super.initState();
    // A left-over error from an earlier search shouldn't greet an empty box on
    // open — clear it shortly after we settle, if the box is still empty.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleErrorClearIfEmpty());
  }

  /// If the box is empty, clear any search error after a short grace period (so
  /// a just-shown "Nothing was found" fades rather than vanishing instantly, and
  /// a stale one never sits over an empty box). No-op while the box has text.
  void _scheduleErrorClearIfEmpty() {
    _clearErrorTimer?.cancel();
    if (_input.text.trim().isNotEmpty) return;
    _clearErrorTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _input.text.trim().isEmpty) {
        context.read<PlayerController>().clearError();
      }
    });
  }

  /// Focus the search bar — called by the shell when the Home launcher or the
  /// Search tab is opened.
  void focusInput() {
    if (mounted) _focus.requestFocus();
  }

  /// Leaving the Search tab: the just-searched text goes into the recent-search
  /// history (the keyword chips) and the box clears — the shell calls this on a
  /// bottom-tab switch away from Search.
  void commitAndClear() {
    final q = _input.text.trim();
    if (q.isNotEmpty && !context.read<PlayerController>().looksLikeLink(q)) {
      // A link isn't a "search term" — only plain searches become keywords.
      context.read<PlayerController>().searchHistory.add(q);
      _historyVersion++;
    }
    _debounce?.cancel();
    _input.clear();
    // Drop focus off the search node itself (not just the scope) so it isn't
    // restored when a pushed route later pops — the "keyboard reopens on Home"
    // bug. previouslyFocusedChild clears it as the scope's focusedChild.
    _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    if (_query.isNotEmpty && mounted) setState(() => _query = '');
    // The box is now empty (tab switched away) — let a stale error clear itself.
    _scheduleErrorClearIfEmpty();
  }

  /// Tap a recent-search chip: put it back in the box, run it, and focus.
  void _pickRecent(String q) {
    _input.text = q;
    _input.selection = TextSelection.collapsed(offset: q.length);
    setState(() => _query = q);
    _focus.requestFocus();
  }

  // As-you-type: debounce the box text into [_query] so results refresh on each
  // change without a request per keystroke. A link is left to the Open-link card
  // (see build) — we don't text-search a URL.
  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final q = _input.text.trim();
      if (q != _query) setState(() => _query = q);
    });
    // Emptying the box arms the error's grace-period clear; typing cancels it.
    _scheduleErrorClearIfEmpty();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _clearErrorTimer?.cancel();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (blockedOffline(context,
        'You can play saved music offline, but opening new music needs a connection.')) {
      return;
    }
    final c = context.read<PlayerController>();
    // A plain search already shows its results live below the box — so submit
    // just flushes the query (no debounce wait) and drops the keyboard, rather
    // than opening a second results sheet on top. A link opens straight away.
    if (!c.looksLikeLink(text)) {
      _debounce?.cancel();
      c.cancelOpen(); // don't leave the button stuck on "Stop" from a prior open
      c.clearError();
      if (text != _query) setState(() => _query = text);
      FocusScope.of(context).unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
      return;
    }
    FocusScope.of(context).unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    var link = text;
    // A MEHFIL SHARE LINK carries a whole library (or one list): bring its
    // playlists in, as a tapped link does. Only a share that is ONE source list
    // carries on below, to be opened and played like any pasted link.
    if (selfShareLink(text) != null) {
      final r = await c.importShareLink(text);
      if (!mounted) return;
      if (r.failed) {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that link.')));
        return;
      }
      if (r.openUrl == null) {
        _input.clear();
        setState(() => _query = '');
        rootMessenger.showSnackBar(SnackBar(
            content: Text(r.added > 0
                ? '${r.added} playlist${r.added == 1 ? '' : 's'} added to your library'
                : 'Those playlists are already in your library')));
        return;
      }
      link = r.openUrl!;
    }
    // A spotify.link mobile short link hides the real entity behind a redirect —
    // expand it, then treat the canonical URL like any other link below.
    final short = c.spotifyShortLink(link);
    if (short != null) {
      final resolved = await c.expandSpotifyShortLink(short);
      if (!mounted) return;
      if (resolved == null) {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that Spotify link.')));
        return;
      }
      link = resolved;
    }
    // An artist link (any platform) has no track list — resolve it to a name and
    // open the artist screen instead of trying to import it.
    final artist = c.artistLink(link);
    if (artist != null) {
      final name = await c.resolveArtistName(artist);
      if (!mounted) return;
      if (name != null) {
        _input.clear();
        setState(() => _query = '');
        pushOnce(context, ArtistScreen.route(name));
      } else {
        rootMessenger.showSnackBar(
            const SnackBar(content: Text('Could not open that artist.')));
      }
      return;
    }
    // A YouTube channel link has no single playable item — open the connector
    // (pre-filled) so its public playlists can be brought across.
    if (c.channelLink(link) != null) {
      _input.clear();
      setState(() => _query = '');
      showConnectorsSheet(context, link);
      return;
    }
    await c.open(link);
    if (!mounted) return;
    if (c.tracks.isNotEmpty && c.error == null) {
      _debounce?.cancel();
      _input.clear();
      setState(() => _query = ''); // link consumed — back to the browse page
      // A playlist link opens its detail screen (its 1st song is already playing
      // from open()); a single song or video opens the player as before.
      final list = c.currentList;
      if (c.tracks.length > 1 && list != null) {
        pushOnce(context, PlaylistDetailScreen.route(list));
      } else {
        pushNowPlaying(Navigator.of(context));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // The search bar pins to the top; the title scrolls away above it and the
    // songs/playlists scroll beneath it. `SafeArea` here rather than around the
    // whole shell — see the Scaffold. This tab looks exactly as it did.
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 10, 8),
            child: Row(
              children: [
                const Text('Search',
                    style: TextStyle(color: Cream.c50, fontSize: 26, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                const Spacer(),
                // The queue, reachable from the Search top bar too.
                Consumer<PlayerController>(
                  builder: (_, c, __) => IconButton(
                    tooltip: 'Up next',
                    onPressed: () => openOnce('queue', () => showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          isScrollControlled: true,
                          builder: (_) =>
                              ChangeNotifierProvider.value(value: c, child: const QueueSheet()),
                        )),
                    icon: const Icon(Icons.queue_music_rounded, color: Gold.c400),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPersistentHeader(pinned: true, delegate: _PinnedBar(78, _searchBar())),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: _query.isEmpty ? _browse() : _liveResults(),
          ),
        ),
      ],
      ),
    );
  }

  // The Search page when the box is empty — browse stations + your library +
  // recommendations, exactly as before.
  Widget _browse() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Recent searches — the terms you searched before, as tappable
          // keyword chips (keyed so they reload after a new one is added).
          _RecentSearches(key: ValueKey(_historyVersion), onPick: _pickRecent),
          // Admin-configurable promo for the empty search page. Nothing when
          // the format is off, so this page is unchanged.
          const AdSearchEmpty(),
          const SizedBox(height: 18),
          // "Browse all" — the colourful station grid Spotify fills its
          // Search page with. Hides itself when no stations are set.
          const BrowseAllGrid(),
          // The auto-made playlists — mixes per artist, playlists per genre —
          // so the Search page is a place to browse, never an empty box.
          const DailyMixesRow(),
          const RecommendedPlaylistsRow(limit: 6),
          // No second "Search your songs" box here — the bar at the top already
          // searches your songs live (its results show your library first), so a
          // duplicate field only ate space.
          const Divider(color: Colors.white10, height: 34),
          const PlaylistCarousel(),
          const SongCarousel(title: 'Songs you love', liked: true),
          const SizedBox(height: 22),
          const RecentlyPlayedList(),
          // Recommendations fill the search page too — personalized from
          // taste, then what you've been playing.
          const TasteShelf(),
          const ArtistShelves(),
          // The same sign-off the home feed ends on, so a browse that scrolls
          // this far finishes rather than just stopping. Browse only — under
          // three live search hits it would read as noise, not an ending.
          const BrandedFooter(message: 'The rest is a search away.'),
        ],
      );

  // Live results as you type. A link isn't text-searched — it gets a single
  // "Open link" card instead (auto-detected, opened on tap so an in-progress
  // paste is never opened half-typed).
  Widget _liveResults() {
    final c = context.read<PlayerController>();
    if (c.looksLikeLink(_query)) {
      return Padding(
        padding: const EdgeInsets.only(top: 18),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _play,
          child: GlassPanel(
            radius: 14,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(Icons.link_rounded, color: Gold.c400, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Open this link',
                          style: TextStyle(
                              color: Cream.c50, fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(_query,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Cream.c600, fontSize: 12)),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_rounded, color: Cream.c400, size: 20),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: SearchResultsBody(query: _query),
    );
  }

  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: GlassPanel(
          radius: 30,
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              // A leading search glyph, the way Spotify's search field opens.
              const Icon(Icons.search_rounded, color: Cream.c400, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  style: const TextStyle(color: Cream.c50),
                  textInputAction: TextInputAction.go,
                  onChanged: _onChanged,
                  onSubmitted: (_) => _play(),
                  decoration: const InputDecoration(
                    hintText: 'What do you want to listen to?',
                    hintStyle: TextStyle(color: Cream.c600),
                    border: InputBorder.none,
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 46,
                child: Consumer<PlayerController>(
                  builder: (_, c, __) => FilledButton(
                    onPressed: c.loading ? c.cancelOpen : _play,
                    style: FilledButton.styleFrom(
                      backgroundColor: Cream.c50,
                      foregroundColor: AppInk.c900,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                    ),
                    child: c.loading
                        ? const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: AppInk.c900)),
                              SizedBox(width: 8),
                              Text('Stop'),
                            ],
                          )
                        : const Text('Play'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

/// The recent-search keyword chips on the Search page — the terms you searched
/// before, newest first (SearchHistoryService). Tapping one re-runs it; Clear
/// empties the list. Hidden when there's no history.
class _RecentSearches extends StatefulWidget {
  const _RecentSearches({super.key, required this.onPick});
  final void Function(String) onPick;

  @override
  State<_RecentSearches> createState() => _RecentSearchesState();
}

class _RecentSearchesState extends State<_RecentSearches> {
  List<String> _items = const [];

  @override
  void initState() {
    super.initState();
    context.read<PlayerController>().searchHistory.all().then((v) {
      if (mounted) setState(() => _items = v);
    });
  }

  Future<void> _removeOne(String q) async {
    await context.read<PlayerController>().searchHistory.remove(q);
    if (mounted) setState(() => _items = _items.where((e) => e != q).toList());
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Row(
          children: [
            Text('Recent searches',
                style: TextStyle(color: Cream.c400, fontSize: 12, letterSpacing: 0.5)),
            const Spacer(),
            TextButton(
              onPressed: () async {
                await context.read<PlayerController>().searchHistory.clear();
                if (mounted) setState(() => _items = const []);
              },
              style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
              child: Text('Clear', style: TextStyle(color: Cream.c600, fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // One line, scrolled sideways — the chips no longer wrap down the page.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final q in _items)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () => widget.onPick(q),
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(20)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.history_rounded, size: 14, color: Cream.c400),
                            const SizedBox(width: 6),
                            Text(q, style: const TextStyle(color: Cream.c200, fontSize: 13)),
                          ],
                        ),
                      ),
                    ),
                    // Remove just this one term.
                    InkWell(
                      onTap: () => _removeOne(q),
                      borderRadius: const BorderRadius.horizontal(right: Radius.circular(20)),
                      child: const Padding(
                        padding: EdgeInsets.fromLTRB(2, 8, 12, 8),
                        child: Icon(Icons.close_rounded, size: 14, color: Cream.c400),
                      ),
                    ),
                  ],
                ),
              ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── Library tab ──────────────────────────────────────────────────────────────

class _LibraryTab extends StatefulWidget {
  const _LibraryTab({this.active = false});
  /// Whether the Library tab is the one on screen. Kept alive by the shell's
  /// IndexedStack, so it must reset to Playlists each time it's re-opened.
  final bool active;
  @override
  State<_LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<_LibraryTab> {
  int _tab = 0;

  @override
  void didUpdateWidget(covariant _LibraryTab old) {
    super.didUpdateWidget(old);
    // Re-opening the Library always lands on Playlists.
    if (widget.active && !old.active && _tab != 0) setState(() => _tab = 0);
  }

  static const _labels = ['Playlists', 'Liked', 'History'];

  @override
  Widget build(BuildContext context) {
    // `SafeArea` here rather than around the whole shell — see the Scaffold.
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            child: Row(
              children: [
                // Same avatar identity entry as Home, top-left — Spotify's
                // "Your Library" header shape.
                const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: ProfileAvatar(size: 28),
                ),
                const Text('Library',
                    style: TextStyle(color: Cream.c50, fontSize: 24, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
                const Spacer(),
                const _JamButton(),
                const _SyncButton(),
              ],
            ),
          ),
          // Pill filter chips instead of an underlined tab bar — the control
          // Spotify uses to switch what the library shows.
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                for (var i = 0; i < _labels.length; i++) _chip(_labels[i], i),
              ],
            ),
          ),
          Expanded(
            // IndexedStack keeps all three alive so switching a chip doesn't
            // rebuild the list or lose scroll — the way tabs behaved.
            child: IndexedStack(
              index: _tab,
              children: [
                LibraryBody(onOpen: () => pushNowPlaying(Navigator.of(context))),
                const LikedSongsBody(),
                const HistoryBody(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, int i) {
    final sel = _tab == i;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () {
          FocusScope.of(context).unfocus(disposition: UnfocusDisposition.previouslyFocusedChild); // a tab switch closes the keyboard
          setState(() => _tab = i);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: sel ? Gold.c400 : AppInk.c700,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label,
              style: TextStyle(
                  color: sel ? AppInk.c900 : Cream.c200,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

/// "Sync all to your profile" — a manual, forced two-way reconcile. Only shown
/// when signed in; otherwise a nudge to sign in.
/// Start or join a jam — the room several devices play from together.
///
/// Shows the CODE once there is one, not the word: it is the thing being read
/// out across the room, and hunting for it inside a sheet is the moment
/// somebody gives up on the feature.
class _JamButton extends StatelessWidget {
  const _JamButton();

  @override
  Widget build(BuildContext context) {
    final jam = context.watch<JamService>();
    final room = jam.room;
    return TextButton.icon(
      // A jam needs an account (it must know who is who) — a guest gets the
      // sign-in prompt instead of a sheet that only says "sign in".
      onPressed: () async {
        if (await requireSignIn(context, 'start a jam') && context.mounted) {
          showJamSheet(context);
        }
      },
      icon: Icon(Icons.groups_rounded,
          color: room != null ? Gold.c400 : Cream.c600, size: 18),
      label: Text(room?.code ?? 'Jam',
          style: TextStyle(
              color: room != null ? Gold.c400 : Cream.c400,
              fontSize: 12.5,
              letterSpacing: room != null ? 2 : 0)),
    );
  }
}

class _SyncButton extends StatefulWidget {
  const _SyncButton();
  @override
  State<_SyncButton> createState() => _SyncButtonState();
}

class _SyncButtonState extends State<_SyncButton> {
  bool _busy = false;
  // True once a sync finds nothing to send — shows "100% synced" until the next
  // press. Reset by [_sync] so a real change re-enables a normal sync.
  bool _upToDate = false;

  Future<void> _sync() async {
    // Syncing needs an account — prompt sign-in instead of a dead-end snackbar.
    if (context.read<AuthService>().user == null) {
      await requireSignIn(context, 'sync your library to your profile');
      return;
    }
    final c = context.read<PlayerController>();
    final messenger = rootMessenger;
    if (!c.online) {
      messenger.showSnackBar(const SnackBar(
          content: Text("You're offline — connect to sync to your profile.")));
      return;
    }
    setState(() {
      _busy = true;
      _upToDate = false;
    });
    // A throw or a network hang mid-sync must never leave the button stuck on the
    // "Syncing…" spinner (it's disabled while busy, with no cancel): catch, and
    // bound it so a stalled connection can't hang it forever. n == -2 → failed.
    int n;
    try {
      n = await c.syncNow().timeout(const Duration(seconds: 45));
    } catch (_) {
      n = -2;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _upToDate = n == 0; // nothing needed sending
    });
    messenger.showSnackBar(SnackBar(
        content: Text(n == -2
            ? "Couldn't sync — check your connection and try again."
            : n < 0
                ? 'Sign in first to sync to your profile.'
                : n == 0
                    ? "You're 100% synced — nothing to sync."
                    : 'Synced to your profile.')));
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = context.watch<AuthService>().user != null;
    return TextButton.icon(
      onPressed: _busy ? null : _sync,
      icon: _busy
          ? const SizedBox(
              width: 15, height: 15,
              child: CircularProgressIndicator(strokeWidth: 2, color: Gold.c400))
          : Icon(
              _upToDate
                  ? Icons.cloud_done_rounded
                  : (signedIn ? Icons.cloud_sync_rounded : Icons.cloud_off_rounded),
              color: Gold.c400, size: 18),
      label: Text(
          _busy
              ? 'Syncing'
              : _upToDate
                  ? '100% synced'
                  : 'Sync',
          style: TextStyle(color: Gold.c400, fontSize: 12.5)),
    );
  }
}

// ── Docked mini player ───────────────────────────────────────────────────────

class MiniBar extends StatelessWidget {
  const MiniBar({super.key, required this.controller});
  final PlayerController controller;

  @override
  Widget build(BuildContext context) {
    final track = controller.current;
    // Swipe the bar sideways to stop and clear, the way the website dismisses it:
    // it follows your finger and fades, and past ~40% it's gone — the now-playing
    // highlight clears across home and library. A Dismissible gives that drag-to-
    // follow feel, not just the old fast-flick.
    return Dismissible(
      key: const ValueKey('mehfil-mini-bar'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => controller.clearQueue(),
      child: GestureDetector(
      onTap: () => pushNowPlaying(Navigator.of(context)),
      child: GlassPanel(
        radius: 16,
        strong: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // While a spot is sounding the bar shows the spot, the same way
            // the player screen does — no like, no next. The song's row is
            // built once and kept underneath it.
            ValueListenableBuilder<bool>(
              valueListenable: audioHandler.adPlaying,
              builder: (context, onAir, child) =>
                  onAir ? AdMiniBar(handler: audioHandler) : child!,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            _MiniProgress(),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
              child: Row(
                children: [
                  _MiniArt(track: track),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(track?.title ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Cream.c50, fontSize: 13.5)),
                        if (track?.artist != null)
                          Text(track!.artist!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Cream.c400, fontSize: 11.5)),
                      ],
                    ),
                  ),
                  // Like the current song, in place of Previous — a one-tap
                  // like from the mini bar (Consumer so the heart repaints on
                  // toggle without the whole bar rebuilding).
                  Consumer<PlayerController>(
                    builder: (context, c, _) {
                      final liked = c.isCurrentLiked;
                      return IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: liked ? 'Unlike' : 'Like',
                        onPressed: c.toggleLikeCurrent,
                        icon: Icon(
                            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                            color: liked ? Gold.c400 : Cream.c200),
                      );
                    },
                  ),
                  StreamBuilder<bool>(
                    stream: audioHandler.playbackState.map((s) => s.playing).distinct(),
                    builder: (context, snap) {
                      final playing = snap.data ?? false;
                      return GestureDetector(
                        onTap: controller.toggle,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: const BoxDecoration(color: Cream.c50, shape: BoxShape.circle),
                          child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: AppInk.c900, size: 24),
                        ),
                      );
                    },
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: controller.next,
                    icon: const Icon(Icons.skip_next_rounded, color: Cream.c200),
                  ),
                ],
              ),
            ),
              ]),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// The mini-bar leading tile: the song's artwork normally, but the LIVE video
/// for a video-only song that's playing minimized — the website's persistent
/// mini player. Rebuilds when the holder gains or loses a controller.
class _MiniArt extends StatelessWidget {
  const _MiniArt({required this.track});
  final Track? track;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerController?>(
      valueListenable: miniVideo.notifier,
      builder: (_, vc, __) {
        if (vc != null &&
            vc.value.isInitialized &&
            (track?.audioUnplayable ?? false)) {
          final size = vc.value.size;
          return ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: SizedBox(
              width: 56,
              height: 40,
              child: FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: size.width <= 0 ? 16 : size.width,
                  height: size.height <= 0 ? 9 : size.height,
                  child: VideoPlayer(vc),
                ),
              ),
            ),
          );
        }
        return Artwork(track: track, size: 40, radius: 9, shadow: false);
      },
    );
  }
}

class _MiniProgress extends StatefulWidget {
  @override
  State<_MiniProgress> createState() => _MiniProgressState();
}

class _MiniProgressState extends State<_MiniProgress> {
  Duration _pos = Duration.zero;
  Duration? _dur;
  String? _itemId;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<MediaItem?>? _itemSub;
  StreamSubscription<PlaybackState>? _stateSub;

  @override
  void initState() {
    super.initState();
    _pos = audioHandler.engineIdle ? Duration.zero : audioHandler.player.position;
    _dur = audioHandler.mediaItem.value?.duration ?? audioHandler.player.duration;
    _itemId = audioHandler.mediaItem.value?.id;
    // Duration comes from the media item (which flips atomically on a track
    // change) and position resets to zero the instant the track changes —
    // otherwise the bar keeps the previous song's fill until the new source
    // loads. Same fix as the full player's seek bar.
    _itemSub = audioHandler.mediaItem.listen((m) {
      if (!mounted) return;
      // Cleared (queue emptied / mini bar closed): forget the old song so that
      // replaying the SAME song later still counts as an id change and resets —
      // otherwise its stale time/bar would carry over (the "closed the bar,
      // played it again, wrong timeline" report).
      if (m == null) {
        _itemId = null;
        setState(() {
          _pos = Duration.zero;
          _dur = null;
        });
        return;
      }
      if (m.id != _itemId) {
        mlog('SWITCH',
            'mini bar RESET timeline for new item=${m.id} dur=${m.duration?.inMilliseconds}ms '
            '(was item=$_itemId)');
        _itemId = m.id;
        setState(() {
          _pos = Duration.zero;
          _dur = m.duration;
        });
      } else if (m.duration != null && m.duration != _dur) {
        setState(() => _dur = m.duration);
      }
    });
    _posSub = audioHandler.player.positionStream.listen((p) {
      // In video mode the audio engine is paused/idle — the VIDEO carries the
      // clock, so ignore the engine here and take position from the media state
      // (below), which the video ticker keeps current.
      // Idle = no source loaded; stop() leaves the PREVIOUS song's position on
      // the stream, which would overwrite the reset-to-0 on a switch that failed
      // to load (rate-limited / busy). Ignore the stream while idle.
      if (mounted && !audioHandler.videoMode && !audioHandler.engineIdle) {
        setState(() => _pos = p);
      }
    });
    // Video mode (Theater, or a minimized mini-bar video): the media state's
    // updatePosition IS the video's clock, and its duration follows the song.
    _stateSub = audioHandler.playbackState.listen((s) {
      if (!mounted || !audioHandler.videoMode) return;
      setState(() {
        _pos = s.updatePosition;
        final d = audioHandler.mediaItem.value?.duration;
        if (d != null) _dur = d;
      });
    });
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _itemSub?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final durMs = _dur?.inMilliseconds ?? 0;
    final frac =
        durMs <= 0 ? 0.0 : (_pos.inMilliseconds / durMs).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      child: LinearProgressIndicator(
        value: frac,
        minHeight: 2.5,
        backgroundColor: Colors.white.withValues(alpha: 0.10),
        valueColor: const AlwaysStoppedAnimation(Gold.c400),
      ),
    );
  }
}

class _SecurityNotice extends StatefulWidget {
  const _SecurityNotice();
  @override
  State<_SecurityNotice> createState() => _SecurityNoticeState();
}

class _SecurityNoticeState extends State<_SecurityNotice> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final status = SecurityService.last;
    if (_dismissed || !status.anyFlag) return const SizedBox.shrink();
    final what = status.rooted && status.developerMode
        ? 'Developer options and a rooted device'
        : status.rooted
            ? 'A rooted device'
            : 'Developer options';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Gold.c400.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Gold.c400.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: Gold.c400, size: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$what detected. Music still plays — but such settings can make some phones stop background audio.',
              style: TextStyle(color: Cream.c200, fontSize: 11.5, height: 1.35),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _dismissed = true),
            child: Icon(Icons.close, color: Cream.c600, size: 16),
          ),
        ],
      ),
    );
  }
}
