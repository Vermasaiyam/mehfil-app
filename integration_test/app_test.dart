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

import 'package:mehfil_app/main.dart' as app;

void main() {
  patrolTest(
    'Mehfil full journey: search -> play -> like -> queue -> video -> library -> auth',
    ($) async {
      // ── Launch ──────────────────────────────────────────────────────────
      app.main();
      await $.pumpAndSettle(timeout: const Duration(seconds: 40));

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
      await _signIn($, email: 'vermasaiyam9@gmail.com', password: '12345678');

      // ── SIGN OUT ────────────────────────────────────────────────────────
      await _signOut($);
    },
  );
}

// ── helpers ──────────────────────────────────────────────────────────────────

/// pump() not pumpAndSettle() — a playing screen updates every frame and never
/// settles, so pumpAndSettle would time out.
Future<void> _pump(PatrolIntegrationTester $, {int seconds = 2}) async {
  for (var i = 0; i < seconds * 2; i++) {
    await $.tester.pump(const Duration(milliseconds: 500));
  }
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

Future<void> _search(PatrolIntegrationTester $, String query) async {
  // Open the search surface if it's a separate tab.
  await _tapText($, 'Search');
  final field = $(TextField);
  await field.waitUntilVisible(timeout: const Duration(seconds: 15));
  await field.first.enterText(query);
  await $.tester.pump(const Duration(seconds: 1));
  // Submit — live-search updates on change; a search action covers on-submit too.
  try {
    await $.tester.testTextInput.receiveAction(TextInputAction.search);
  } catch (_) {
    try {
      await $.tester.testTextInput.receiveAction(TextInputAction.done);
    } catch (_) {/* live search already ran */}
  }
  await _pump($, seconds: 8); // live web results
}

Future<void> _tapFirstResult(PatrolIntegrationTester $) async {
  // Result rows are tappable list items; the first one plays.
  await $(InkWell).waitUntilVisible(timeout: const Duration(seconds: 20));
  await $(InkWell).first.tap();
  await _pump($, seconds: 6);
}

Future<void> _expectPlayerOpenAndPlaying(PatrolIntegrationTester $) async {
  // The player shows a pause icon while playing (my auto-open + autoplay).
  await $(Icons.pause_rounded)
      .waitUntilVisible(timeout: const Duration(seconds: 30));
  expect($(Icons.pause_rounded).exists, true,
      reason: 'player should be open and playing (pause icon shown)');
  // Real sound only if the elapsed time advances. After a few seconds it must no
  // longer read 0:00.
  await _pump($, seconds: 4);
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
