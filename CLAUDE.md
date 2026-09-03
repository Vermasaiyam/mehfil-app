# Mehfil app — engineering checklist for AI agents

The Flutter Android player (true background audio). Companion to the Next.js
[website](../mehfil); they share a backend + Firebase project and are expected to
stay **feature-consistent**. Read this before implementing **any** feature or fix,
and run the checklist before declaring work done. These are defaults, not dogma —
deviating should be a conscious, explained choice.

> **Read [CONTEXT.md](CONTEXT.md) first** — it maps the architecture (on-device
> playback, JioSaavn-first resolution, the encrypted backend handshake, the
> `lib/` layout, cross-device sync). Two standing rules: (1) **keep CONTEXT.md
> updated whenever functionality or conventions change** — that's part of "done";
> (2) **anything shared with the website** (playback rules, dedup/identity logic,
> a new feature) should land on **both** repos or be a conscious app-only choice.

## Definition of done (every change)
- [ ] `flutter analyze <changed files>` reports **0 errors**. Pre-existing
      `info`/`warning` lints elsewhere are fine; don't fix unrelated ones.
- [ ] The change is **additive / non-breaking**: existing playback and flows
      behave identically. A new feature is **opt-in / default-off** or gated (a
      setting, a "present only when X" guard) so the default path is unchanged.
- [ ] Verified the real behavior where feasible (build/run/observe), not just that
      it compiles. If it couldn't be verified, say so plainly.
- [ ] Non-trivial logic (a branch/parser/money-or-identity path) mirrors the
      website's when shared, and keeps a runnable check where one exists
      (`test/`), so the two stay in sync.

## Before you touch playback
`services/audio_handler.dart` (`MehfilAudioHandler`) is deliberately a **single
source + manual advance-on-completed** engine, not a `ConcatenatingAudioSource`.
A lot rides on it and is easy to break:
- **Background audio + MediaSession** (lock screen / headset / Bluetooth / Auto),
  **skip-unplayable**, the **offline disk cache** (`LockCachingAudioSource`, plays
  from disk when offline), the **audio→video (Theater) handoff** (`videoMode`),
  and **rate-limit/stall backstops**.
- Resolution is **JioSaavn-first** (direct CDN, no videoId) then **on-device
  YouTube** (`youtube_explode`, per-IP rate-limited → the "server busy" wall).
  Because extraction is on-device, load does **not** compound across users.
- Reproduce a playback bug before changing the engine; fix the root cause in the
  one shared place, not per-caller. Keep new work (crossfade, EQ, sleep timer,
  canvas) **off the default path** so the engine behaves exactly as before when
  the feature is off.

## Do NOT
- **Do not run `dart format` on whole files.** This repo isn't format-clean;
  formatting buries the real change. Make minimal, manual edits and match the
  surrounding style, comment density, and naming.
- **Do not change unrelated functionality** while implementing something. No
  drive-by refactors, no "while I'm here" edits. The user says this often —
  honor it.
- **Do not weaken security.** Backend responses are **RSA-OAEP + AES-GCM**
  encrypted (`services/api_client.dart`); keep the handshake intact. The app must
  send an **Origin** header (the Vercel firewall 403s API calls without a browser
  Origin). Don't add client secrets or log PII.
- **Do not break the deploy toolchain pin.** Vercel `build.sh` pins Flutter to
  the `pubspec.lock` version (3.32.8) — never chase latest-stable (`pub get`
  fails on `_macros`/version-solving). Touch deps → re-lock on that SDK and
  commit `pubspec.lock` together.
- **Do not break the release APK.** `ota_update` needs `compileSdk` bumped to 34
  (root gradle `subprojects afterEvaluate`) or it fails on `android:attr/lStar`.

## UI rules (mandatory)
- **SafeArea**: wrap every **new full screen and bottom sheet** in `SafeArea`
  (embedded widgets inherit the parent's — don't double-wrap). Prefer a real
  screen over a cramped fixed-height sheet when a feature has many controls.
- **Text overflow**: every `Text` that shows a song / artist / playlist / user
  value needs `maxLines` + `overflow: TextOverflow.ellipsis`; guard `Row`s
  against RenderFlex overflow (`Expanded`/`Flexible`, or a scroll view).
- **Theme**: use the `theme.dart` ink / cream / gold palette and `.withValues(alpha:)`
  (not `withOpacity`). New home-screen shelves follow the existing shelf pattern.
- **Identity/dedup stays in sync with the website**: `models/track.dart`
  (`songTitleKey`, `titleNamesArtist`, `sameSong`) and `services/own_lists.dart`
  mirror `mehfil/lib/*`; change both together and keep the tests.

## Commits (only when the user asks)
- Author as **vermasaiyam9@gmail.com**, **no `Co-Authored-By` trailer** (standing
  user preference). Conventional messages (`feat(...)`, `fix(...)`), one logical
  change per commit.
- Push **directly to `main`** — never a feature branch. The website pushes to its
  own `main`.
- Deliver docs as **repo markdown**, never a published claude.ai artifact (this is
  a shared work account).
