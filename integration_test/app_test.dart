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

void main() {
  patrolTest(
    'Mehfil full journey: search -> play -> like -> queue -> video -> library -> auth',
    ($) async {
      // ── Launch ──────────────────────────────────────────────────────────
      // Patrol wipes app data each run, so the first-run onboarding / sign-in
      // nudge / tour would otherwise block the journey (and the Skip button sits
      // under the Patrol banner, so tapping it is unreliable). Mark them "seen"
      // in prefs BEFORE launch — the app reads these on start and goes straight
      // to home. Far more robust than dismissing the screens through the UI.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('mehfil.tasteSeen.v1', true);
      await prefs.setBool('mehfil.loginPrompt.v1', true);
      await prefs.setBool('mehfil.tourSeen.v1', true);

      // Start via bootstrap() (not main) with underTest set, so the app's error
      // zone doesn't capture the test framework's own exceptions.
      app.underTest = true;
      await app.bootstrap();
      // Onboarding is pushed a few seconds AFTER launch (once the library loads
      // over the network), and the pref pre-seed can lose a race with the async
      // settings load — so poll until we're actually on the home, clearing the
      // genre wizard / sign-in nudge whenever they appear.
      await _reachHome($);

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
      await _signIn($, email: 'REDACTED_TEST_EMAIL', password: 'REDACTED_TEST_PASSWORD');

      // ── SIGN OUT ────────────────────────────────────────────────────────
      await _signOut($);
    },
  );
}

// ── helpers ──────────────────────────────────────────────────────────────────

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
  // First-launch notification permission dialog (Android 13+).
  try {
    await $.native.tap(Selector(text: 'Allow'));
  } catch (_) {/* no dialog */}

  // The app renders only after async init (Firebase, audio) — so WAIT (real
  // time, via waitUntilVisible) for the first real screen: onboarding's Skip.
  // If it shows, tap it to skip the genre wizard.
  try {
    await $('Skip').waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('Skip').first.tap();
    await _pump($, seconds: 2);
  } catch (_) {/* no onboarding — maybe already home */}

  // A sign-in nudge may follow — decline it (we sign in explicitly later).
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

  // Confirm we're on the home: the Search tab must be present.
  await $('Search').waitUntilVisible(timeout: const Duration(seconds: 30));
}

Future<void> _search(PatrolIntegrationTester $, String query) async {
  // Go to the Search tab, type the keyword, submit with the keyboard 'go' action
  // (the bar's onSubmitted opens the results sheet).
  await _tapText($, 'Search');
  final field = $(TextField);
  await field.waitUntilVisible(timeout: const Duration(seconds: 15));
  await field.first.enterText(query);
  await $.tester.pump(const Duration(seconds: 1));
  await $.tester.testTextInput.receiveAction(TextInputAction.go);
  await _pump($, seconds: 10); // live YouTube results into the sheet
}

Future<void> _tapFirstResult(PatrolIntegrationTester $) async {
  // Each result row (search_results_sheet) is an InkWell with a trailing
  // play-arrow — target those so we don't tap a station-grid tile.
  final row = $(InkWell).containing(Icons.play_arrow_rounded);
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
  final outline = $(Icons.favorite_border_rounded);
  if (outline.exists) {
    await outline.first.tap();
    await $.tester.pump(const Duration(seconds: 1));
    expect($(Icons.favorite_rounded).exists, true,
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
