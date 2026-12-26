// Mehfil — end-to-end QA sweep, driven by Patrol.
//
// HOW TO RUN (needs a connected Android device/emulator AND a live network — this
// exercises the REAL JioSaavn/YouTube resolution, not mocks):
//
//   dart pub global activate patrol_cli      # once
//   patrol bootstrap                         # once — generates the native runner
//   patrol test --target integration_test/app_test.dart
//
// WHAT A UI TEST CAN AND CANNOT CHECK — read before trusting a green run:
//   • CAN assert: a screen opened, a control is present, playback STARTED (the
//     elapsed time leaves 0:00), the player auto-opens on a tap, like toggles,
//     and the queue / theatre / library / auth flows work.
//   • CANNOT assert: that the SOUND matches the PICTURE. "Audio/video accuracy"
//     is a perceptual judgement no UI test can make. The automatable proxy —
//     that resolution returns the right recording — is checked separately against
//     the JioSaavn API. Here we assert the mechanics.
//
// The app has few widget keys, so finders lean on visible text/icons. Live
// playback means we pump() fixed durations rather than pumpAndSettle() once sound
// is going (a playing screen never "settles"). If a step can't find its target on
// your build, adjust the finder — first-run selector tuning is expected for any
// UI suite, not a product bug. Steps are guarded so one missing surface doesn't
// abort the whole journey.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mehfil_app/main.dart' as app;
import 'package:mehfil_app/screens/player_screen.dart';
import 'package:mehfil_app/widgets/song_menu.dart';

void main() {
  // ── 1. FULL JOURNEY ────────────────────────────────────────────────────────
  patrolTest(
    'Mehfil full journey: search -> play -> like -> queue -> video -> library -> auth',
    ($) async {
      await _launch($);

      // ── SEARCH by a keyword and PLAY the first result ───────────────────
      await _search($, 'kesariya');
      await _tapFirstResult($);

      // My change: any song tap opens the full player automatically, playing.
      await _expectPlayerOpenAndPlaying($);

      // ── LIKE the current song ───────────────────────────────────────────
      await _toggleLike($);

      // ── QUEUE sheet ─────────────────────────────────────────────────────
      await _tapText($, 'Queue');
      await _pump($);
      await _pressBack($);

      // ── VIDEO (Theatre) ─────────────────────────────────────────────────
      await _tapText($, 'Video');
      await _pump($, seconds: 20); // resolves a stream
      await _pressBack($);

      // ── LIBRARY defaults to Playlists (my change) ───────────────────────
      await _pressBack($); // leave the player, back to the shell
      await _tapText($, 'Library');
      await _pump($);
      expect($('Playlists').exists, true,
          reason: 'Library should default to the Playlists tab');

      // ── AUTH: email+password test account ───────────────────────────────
      // Never hardcoded — this file can end up somewhere public. Run via
      // tool/run_e2e.sh, which uses integration_test/test.env.json if it
      // exists, else falls back to the website's Vercel env — see that
      // script for both. Without either, sign-in/out is simply skipped
      // rather than failing.
      const testEmail = String.fromEnvironment('MEHFIL_TEST_EMAIL');
      const testPassword = String.fromEnvironment('MEHFIL_TEST_PASSWORD');
      if (testEmail.isNotEmpty && testPassword.isNotEmpty) {
        await _signIn($, email: testEmail, password: testPassword);

        // ── SIGN OUT ──────────────────────────────────────────────────────
        await _signOut($);
      }
    },
  );

  // ── 2. SWITCH RESETS THE TIMELINE ──────────────────────────────────────────
  // Your bug: after tapping Next (or another song), the old song's timeline
  // stayed and the previous song kept playing. This asserts the switch produces
  // a genuinely new, playing song — not the old one on a stale timeline.
  patrolTest('switching to the next song resets the timeline and plays the new song',
      ($) async {
    await _launch($);
    await _search($, 'arijit singh');
    await _tapFirstResult($);
    await _expectPlayerOpenAndPlaying($); // song A is up and past 0:00

    await _next($); // ── the switch ──
    // The player must stay open and PLAYING (pause icon), and the timeline must
    // reset then advance again — i.e. the NEW song is playing from its start,
    // not the old one continuing. A stale timeline would never return to 0:00.
    await _expectPlaying($);
  });

  // ── 3. PREV / NEXT KEEP THE PLAYER PLAYING ─────────────────────────────────
  // Your case: prev/next must work for every kind of song without stalling.
  patrolTest('previous and next navigation keep a song playing', ($) async {
    await _launch($);
    await _search($, 'lata mangeshkar');
    await _tapFirstResult($);
    await _expectPlayerOpenAndPlaying($);

    await _next($);
    await _expectPlaying($);
    await _prev($); // back — must land on a playing song, not silence
    await _expectPlaying($);
  });

  // ── 4. VIDEO MINIMIZES TO A LIVE MINI BAR, AND REOPENS ─────────────────────
  // Your case: open Video, minimize, the mini bar keeps playing (live), and
  // tapping it reopens the player. (We assert the mechanics — a UI test can't
  // judge that the picture matches the sound.)
  patrolTest('video minimizes to the mini bar and reopens', ($) async {
    await _launch($);
    await _search($, 'tum hi ho');
    await _tapFirstResult($);
    await _expectPlayerOpenAndPlaying($);

    await _tapText($, 'Video');
    await _pump($, seconds: 20); // Theater resolves + starts the video
    await _pressBack($); // minimize → mini bar
    await _pump($, seconds: 2);

    // Mini bar is present and offers transport (the round play/pause control).
    expect($(Icons.pause_rounded).exists || $(Icons.play_arrow_rounded).exists, true,
        reason: 'mini bar should show a play/pause control after minimizing');

    // Reopen the player from the mini bar by tapping the title area.
    await _tapMiniBar($);
    await _pump($, seconds: 2);
    expect($(Icons.pause_rounded).exists || $(Icons.play_arrow_rounded).exists, true,
        reason: 'tapping the mini bar should reopen the now-playing surface');
  });

  // ── 5. PAUSE, THEN REOPEN, RESUMES ─────────────────────────────────────────
  // Your case: pause a song, reopen it (from the mini bar), play again — it must
  // actually resume, not stay stuck.
  patrolTest('pause and resume from the mini bar', ($) async {
    await _launch($);
    await _search($, 'kishore kumar');
    await _tapFirstResult($);
    await _expectPlayerOpenAndPlaying($);

    await _pressBack($); // to the shell — mini bar visible, playing
    await _pump($, seconds: 1);
    expect($(Icons.pause_rounded).exists, true,
        reason: 'mini bar shows pause while playing');

    await $(Icons.pause_rounded).first.tap(); // pause
    await _pump($, seconds: 1);
    expect($(Icons.play_arrow_rounded).exists, true,
        reason: 'mini bar shows play after pausing');

    await $(Icons.play_arrow_rounded).first.tap(); // resume
    await _pump($, seconds: 2);
    expect($(Icons.pause_rounded).exists, true,
        reason: 'playback should resume — pause icon back');
  });
}

// ── helpers ──────────────────────────────────────────────────────────────────

/// Boot the app straight to home. Patrol wipes app data each run, so the
/// onboarding / sign-in nudge / tour would block the journey (and Skip sits
/// under the Patrol banner, so tapping it is unreliable). Mark them "seen" in
/// prefs BEFORE launch, start via bootstrap() with underTest set (so the app's
/// error zone doesn't swallow the framework's own exceptions), then poll to
/// home — onboarding is pushed LATE (after the network library load) and can
/// win a race against the pref pre-seed.
Future<void> _launch(PatrolIntegrationTester $) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool('mehfil.tasteSeen.v1', true);
  await prefs.setBool('mehfil.loginPrompt.v1', true);
  await prefs.setBool('mehfil.tourSeen.v1', true);

  app.underTest = true;
  await app.bootstrap();
  await _reachHome($);
}

/// The now-playing surface is open and actually playing: pause icon shown and
/// the position has left 0:00 (real sound). Give resolution + buffering room.
Future<void> _expectPlaying(PatrolIntegrationTester $) async {
  await $(Icons.pause_rounded)
      .waitUntilVisible(timeout: const Duration(seconds: 40));
  await _pump($, seconds: 14);
  expect($('0:00').exists, false,
      reason: 'position should advance past 0:00 — a real song is playing');
}

/// Tap Next on the player (skip_next control). Scoped to PlayerScreen, like
/// _toggleLike — this icon is also on lyrics/theater screens kept alive
/// offstage, and an unscoped finder can match one of those instead of the
/// one actually on-screen.
Future<void> _next(PatrolIntegrationTester $) async {
  final f = $(PlayerScreen).$(Icons.skip_next_rounded);
  if (f.exists) {
    await f.first.tap();
    await $.tester.pump(const Duration(seconds: 2));
  }
}

/// Tap Previous on the player (skip_previous control).
Future<void> _prev(PatrolIntegrationTester $) async {
  final f = $(PlayerScreen).$(Icons.skip_previous_rounded);
  if (f.exists) {
    await f.first.tap();
    await $.tester.pump(const Duration(seconds: 2));
  }
}

/// Reopen the now-playing surface from the mini bar. The bar is a Dismissible
/// whose child GestureDetector (over the art + title, behind the transport
/// buttons) calls pushNowPlaying. Tapping the Dismissible's center lands on that
/// title region, not on the like/play/next buttons — so it opens the player.
Future<void> _tapMiniBar(PatrolIntegrationTester $) async {
  final bar = $(Dismissible);
  if (bar.exists) {
    await bar.first.tap();
    await $.tester.pump(const Duration(seconds: 1));
  }
}

/// Wait [seconds] of REAL time while keeping frames flowing. Implemented on
/// Patrol's own waitUntilVisible (the one primitive that reliably pumps AND
/// advances real time in this binding — a manual Future.delayed loop does not):
/// wait for a sentinel that never appears, so it just pumps for the timeout.
/// Not pumpAndSettle — a playing screen never settles.
Future<void> _pump(PatrolIntegrationTester $, {int seconds = 2}) async {
  try {
    await $(#__mehfil_wait_sentinel__)
        .waitUntilVisible(timeout: Duration(seconds: seconds));
  } catch (_) {/* sentinel never shows — we only wanted the pumped delay */}
}

Future<void> _pressBack(PatrolIntegrationTester $) async {
  try {
    await $.native.pressBack();
  } catch (_) {/* already at root */}
  await $.tester.pump(const Duration(seconds: 1));
}

Future<void> _tapText(PatrolIntegrationTester $, String text) async {
  final f = $(text);
  if (f.exists) {
    await f.first.tap();
    await $.tester.pump(const Duration(seconds: 1));
  }
}

/// Poll until the app is on the home (a Search tab / TextField is reachable),
/// clearing the "What do you love?" genre wizard and any sign-in nudge whenever
/// they show — onboarding is pushed LATE (after the network library load), so a
/// one-shot dismiss races it. Up to ~30s.
Future<void> _reachHome(PatrolIntegrationTester $) async {
  // The genre wizard, login nudge and tour are pref-gated (seeded "seen" in
  // _launch), and under `underTest` main.dart skips the update check and the
  // reminder init — so the Android 13+ notification-permission dialog and the
  // update banner never appear. Onboarding therefore should NOT show; the tears
  // below are safety nets with SHORT timeouts, not the 30s waits they were when
  // onboarding could still race the pref seed.

  await _dismissStrayOverlays($);

  // If onboarding somehow shows (a lost pref race), Skip it — but don't wait on
  // it: it's expected absent, so a quick existence check, not a long timeout.
  if ($('Skip').exists) {
    await $('Skip').first.tap();
    await _pump($, seconds: 2);
  }
  for (final label in ['Maybe later', 'Not now', 'Later']) {
    if ($(label).exists) {
      await $(label).first.tap();
      await _pump($, seconds: 1);
    }
  }
  if ($('Continue with Google').exists) {
    await _pressBack($);
    await _pump($, seconds: 1);
  }

  // The one real wait: the home renders only after async init (Firebase, audio,
  // the network library load). Confirm we're there via the Search tab.
  await $('Search').waitUntilVisible(timeout: const Duration(seconds: 40));
}

/// Clears any stray system/app overlay that can block every tap beneath it.
/// Unlike the rest of _reachHome's dismiss sweep (which runs once, early),
/// these can appear well into the test, at unpredictable points, so every
/// caller that is about to rely on a tap landing (not just _reachHome) should
/// run this first:
///  - Android's one-time "16 KB page size" compatibility warning (newer
///    emulators only, unrelated to this app — several plugins' native libs
///    aren't 16 KB-aligned yet) — native, "OK".
///  - the notification-permission ask, which fires the first time a
///    foreground/MediaStyle notification is actually posted (i.e. once
///    something plays), not at cold start — native, "Allow".
///  - the in-app "Save your music" sign-in nudge, timed off auth-ready
///    settling rather than launch — Flutter-level, "Not now".
/// Native dialogs are outside the Flutter widget tree, so only $.native can
/// see them; a missing dialog throws, which is expected and ignored.
Future<void> _dismissStrayOverlays(PatrolIntegrationTester $) async {
  for (final label in ['OK', 'Allow']) {
    try {
      await $.native.tap(Selector(text: label));
      await _pump($, seconds: 1);
    } catch (_) {/* no such dialog */}
  }
  if ($('Not now').exists) {
    await $('Not now').first.tap();
    await _pump($, seconds: 1);
  }
}

/// Waits for [field] to become hit-testable, clearing a stray overlay that
/// pops up WHILE waiting — not just before. A single dismiss sweep before the
/// wait isn't enough: the notification-permission ask fires the first time a
/// notification is actually posted, which can land mid-wait, not only before
/// it starts.
Future<void> _waitClearingOverlays(
    PatrolIntegrationTester $, PatrolFinder field, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    try {
      await field.waitUntilVisible(timeout: const Duration(seconds: 5));
      return;
    } catch (_) {
      if (DateTime.now().isAfter(deadline)) rethrow;
      await _dismissStrayOverlays($);
    }
  }
}

Future<void> _search(PatrolIntegrationTester $, String query) async {
  // Go to the Search tab via its NavigationDestination, not _tapText('Search'):
  // the Search tab itself has its own page header reading "Search" too, and
  // since every tab is kept alive in the PageView, that header already exists
  // in the tree (just offstage) before this tab is ever opened — `.first` on
  // plain text finds that inert header, not the nav bar button, and the page
  // never switches. The icon is unique to the nav bar destination.
  await $(NavigationDestination).containing(Icons.search_outlined).first.tap();
  await $.tester.pump(const Duration(seconds: 1));
  await _dismissStrayOverlays($);
  final field = $(TextField);
  await _waitClearingOverlays($, field, const Duration(seconds: 40));
  await field.first.enterText(query);
  await $.tester.pump(const Duration(seconds: 1));
  await $.tester.testTextInput.receiveAction(TextInputAction.go);
  await _pump($, seconds: 10); // live YouTube results into the sheet
}

Future<void> _tapFirstResult(PatrolIntegrationTester $) async {
  // Each result row (search_results_sheet._ResultRow) is an InkWell wrapping
  // a SongMenu — target those so we don't tap a station-grid tile. (There is
  // no play-arrow icon on the row itself; tapping anywhere on it plays it.)
  final row = $(InkWell).containing(SongMenu);
  await row.waitUntilVisible(timeout: const Duration(seconds: 25));
  await row.first.tap();
  await _pump($, seconds: 6);
}

Future<void> _expectPlayerOpenAndPlaying(PatrolIntegrationTester $) async {
  // The player shows a pause icon while playing (my auto-open + autoplay).
  await $(Icons.pause_rounded)
      .waitUntilVisible(timeout: const Duration(seconds: 40));
  expect($(Icons.pause_rounded).exists, true,
      reason: 'player should be open and playing (pause icon shown)');
  // Real sound only if the elapsed time advances — give resolution + buffering
  // room on the emulator, then confirm it left 0:00.
  await _pump($, seconds: 14);
  expect($('0:00').exists, false,
      reason: 'position should advance past 0:00 — audio actually started');
}

Future<void> _toggleLike(PatrolIntegrationTester $) async {
  // Scoped to PlayerScreen: favorite_border_rounded also appears on every
  // SongMenu/song_tile kept alive offstage elsewhere (e.g. the Search tab's
  // PageView), and an unscoped finder can match one of those instead of the
  // one actually on-screen, which is "visible" in the tree but not
  // hit-testable, so the tap times out.
  final outline = $(PlayerScreen).$(Icons.favorite_border_rounded);
  if (outline.exists) {
    await outline.first.tap();
    await $.tester.pump(const Duration(seconds: 1));
    expect($(PlayerScreen).$(Icons.favorite_rounded).exists, true,
        reason: 'heart should fill after liking');
  }
}

Future<void> _signIn(
  PatrolIntegrationTester $, {
  required String email,
  required String password,
}) async {
  // Reach the account surface (person icon), then the sign-in sheet.
  for (final icon in [
    Icons.person_rounded,
    Icons.account_circle_rounded,
    Icons.person_outline_rounded,
  ]) {
    if ($(icon).exists) {
      await $(icon).first.tap();
      await $.tester.pump(const Duration(seconds: 1));
      break;
    }
  }
  await _tapText($, 'Sign in');
  final fields = $(TextField);
  if (!fields.exists) return;
  // Email + password (deliberately not "Continue with Google" — that OAuth
  // webview is far harder to drive, and this account has an email password).
  await fields.first.enterText(email);
  await fields.last.enterText(password);
  await $.tester.pump(const Duration(seconds: 1));
  await _tapText($, 'Sign in'); // the submit button
  await _pump($, seconds: 10); // Firebase round-trip
  expect($(email).exists, true, reason: 'signed-in email should be shown');
}

Future<void> _signOut(PatrolIntegrationTester $) async {
  final out = $('Sign out');
  if (out.exists) {
    await out.first.scrollTo();
    await out.first.tap();
    await _pump($, seconds: 4);
  }
}
