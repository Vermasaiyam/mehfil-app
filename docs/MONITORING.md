# Monitoring — seeing what breaks in production (all free)

Everything here costs nothing: Firebase Crashlytics, Analytics and Performance
have no paid tier for this usage, the website's error log rides on Firestore's
free quota, and Vercel's runtime logs come with the Hobby plan. Firebase
project: **`mehfil-848bf`** (the one `android/app/google-services.json` and the
website's `NEXT_PUBLIC_FIREBASE_*` point at).

Do the checklist top to bottom once. Steps marked **(once)** never repeat.

---

## 1. App crashes — Firebase Crashlytics

What's wired in the code (commits e0c7454, 34a5fc9, 9efa7cc):

- **Every uncaught Dart error and every native crash** (ExoPlayer, the Flutter
  engine — a SIGSEGV/SIGABRT that just closes the app) is reported, with the
  stack, device model, OS version and app version. Native capture needs the
  Crashlytics NDK, which the Flutter plugin alone does NOT bring — it's added in
  `android/app/build.gradle.kts`.
- **Breadcrumbs:** every `mlog` line (resolve → url → setUrl → play) is attached
  as the report's log, so you see what playback was doing when it died.
- **Keys:** `song`, `song_id`, `online` — the song on deck and the connection
  state at crash time, filterable.
- **User id = install id:** a random per-install id (not a person, not an
  account), shown on the About screen as `device xxxxxxxx`. A tester quotes it,
  you find their report.
- **Only release builds report.** Debug runs and local `flutter run` never
  pollute the dashboard. Reports upload the **next time the app opens** after a
  crash, so a tester has to reopen the app once.
- The release is **no longer `--obfuscate`d** so Dart stacks read as-is (an
  obfuscated build needs a symbol upload on every CI run — a Firebase CLI login
  in CI — and readable crashes matter more here).

### Checklist

1. **(once) Turn Crashlytics on in the console.** Firebase console →
   `mehfil-848bf` → left nav *Release & Monitor* → **Crashlytics** → pick the
   Android app `ai.mehfil.mehfil_app` → **Get started / Enable**. The page says
   "waiting for the first crash" until one arrives — that's normal.
2. **Cut a new release.** GitHub → `mehfil-app` → *Actions* → *Release APK* →
   *Run workflow* (or push a `v*` tag). The currently installed APKs have NO
   Crashlytics in them; every tester must be on the new build (the in-app
   update banner handles that).
3. **(once) Email alerts.** Firebase console → the **bell** (top right) → gear
   *Alert settings* → Crashlytics: turn on **New fatal issue**, **Regressed
   issue**, **Velocity alert** (a crash hitting many users at once) for your
   email. Optional: *Project settings → Integrations* for Slack.
4. **Verify once.** On the new build, reproduce Kunal's "play a song → app
   closes", then reopen the app and wait ~5 minutes. Crashlytics → *Issues*
   shows it. Open the issue: **Logs** tab = the MEHFIL breadcrumbs, **Keys** tab
   = song / song_id / online, **Data** tab = device & OS.
5. **You don't need to ask anyone anything.** Crashlytics → *Issues* already
   lists EVERY crash from EVERY install, grouped by stack, with how many users
   and devices hit it — fix from there. To know *whose* it was: a signed-in
   listener's reports carry their account **uid** (Authentication → Users shows
   the email next to it); a guest's carry the install id shown on their About
   screen as `device xxxxxxxx`. Either goes into *Issues* → *Search by user ID*.
6. **Reading a native crash.** Frames in `libflutter.so` / `libapp.so` show as
   addresses (Google's engine symbols aren't ours to upload); the **signal**
   (SIGSEGV/SIGABRT), the **thread** (ExoPlayer decoder vs UI vs Dart), the
   device, and the breadcrumbs are what tell you the cause. `libapp.so` = Dart
   code; `libexoplayer*`/`libmedia*` = audio decoding.

### Also on in the app already (free)

- **Analytics** (`firebase_analytics`): Firebase → *Analytics → Events*. Use
  **DebugView** (Analytics → DebugView, after
  `adb shell setprop debug.firebase.analytics.app ai.mehfil.mehfil_app`) to
  watch a test phone's events live.
- **Performance Monitoring** (`firebase_performance`, enabled in
  `FirebaseService`): Firebase → *Performance* — app start time, screen
  rendering (slow/frozen frames), custom traces. Data appears ~12h after the
  first sessions.
- **Local trace without any of this:** `adb logcat | grep MEHFIL` on a plugged-in
  phone prints the same breadcrumbs live, debug or release.

---

## 2. Website errors — Firestore `errors` collection + admin panel

Crashlytics has **no web SDK**, so the website (repo `mehfil`, commit 51bab7d)
writes its own crash log to Firestore — same posture as feedback:

- **Every uncaught page error, unhandled promise rejection and React
  error-boundary catch** becomes one bounded document in `errors`: kind,
  message, stack, URL path (never the query string), browser, deploy stamp
  (`prod-… sha`, so you know the build), and the **tail of the playback flight
  recorder** (`lib/diagnostics`) — the state that led to the failure.
- **De-duped and capped:** one report per distinct error per session, max 10 a
  session, so a throwing render loop is one write, not ten thousand.
- **Write-only for the world, read by admins** (`firestore.rules`), every field
  size-checked in the browser AND the rules.
- Also fires an Analytics **`exception`** event so spikes show in *Analytics →
  Events* next to the listening events.
- **No identity fields at all** — a report is about the page, not the person.

### Checklist

1. **Publish the updated rules (required, once per rules change).** Open
   `mehfil/firestore.rules` → copy all → Firebase console → *Firestore Database*
   → **Rules** → paste → **Publish**. (Or `firebase deploy --only
   firestore:rules` from the `mehfil` repo if the CLI is logged in.) Without
   this the browser's writes are refused and silently dropped.
2. **Deploy the website.** Push to `main` deploys on Vercel automatically (done
   with commit 51bab7d). Check *Vercel → player project → Deployments* is green.
3. **(once, if not already) Be the admin.** Sign in to the website once, then
   Firebase console → Firestore → collection `admin` → add a document whose ID
   is your uid (Authentication → Users → copy UID). Contents don't matter.
4. **Where to look.** Signed in as admin, scroll to the *Tell us what you think*
   section above the footer → **Errors** panel (under the Inbox). Each row opens
   to stack, trace and browser. Raw data: Firestore → `errors`.
5. **Server-side (API routes on Vercel):** Vercel → project → **Logs** shows
   runtime errors of `/api/*` (Hobby plan keeps them ~1 hour, so look soon after
   a report). Optional free extras: *Vercel Web Analytics* and *Speed Insights*
   toggles on the project (Hobby quota is small but fine for this traffic).
6. **Local trace without any of this:** open the browser console on the site and
   run `mehfilDiag()` — prints and copies the playback report.

### Also on for the website already (free)

- **Analytics**: `web_opened`, `play`, `skip`, … + now `exception`.
- **Performance Monitoring** (`initPerformance()` in `PlayerHost`): Firebase →
  *Performance* → **Web**: page load, first paint, and every network request's
  latency (`/api/import`, `/api/stream`, JioSaavn, LRCLIB). This is where "the
  site is slow" gets a number.

---

## 3. What you will still not see, and what to do then

- **The app killed by the OS** (low memory, battery optimiser) is not a crash and
  produces no report. Symptom: reopen → splash → last song restored (the session
  now saves the moment a song changes, commit 6ef3280). If Crashlytics shows
  nothing for a "crash", it was this.
- **ANRs** (app frozen, "isn't responding") ARE reported by Crashlytics as a
  separate *ANR* issue type on Android 11+.
- **A tester's phone in hand:** `adb shell dumpsys dropbox --print | grep -A40
  mehfil` still lists the last crashes/ANRs with stacks, even without Crashlytics.

## 4. Optional, also free — not set up

- **Firebase App Distribution**: hand testers builds with an install link +
  tester feedback; redundant with the in-app updater, skip unless wanted.
- **Crashlytics → BigQuery export** (sandbox is free): only for custom crash
  analytics across many users. Not needed at this scale.
- **Remote Config kill switch** for a feature that turns out to crash: worth it
  only once a crash is known and a release can't wait.
