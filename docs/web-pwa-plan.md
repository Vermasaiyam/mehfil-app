# The app as the website (PWA) — findings and plan

Goal: `mehfilmusic.vercel.app` serves the Flutter app as a PWA, and the current
Next.js player moves to `/web`.

## What was measured (28 Nov 2026)
- `flutter build web --release` **compiles clean** on the current tree (rc=0, 33 s).
- Weight: `main.dart.js` 6.5 MB (1.7 MB gzipped) + CanvasKit 19 MB (fetched once,
  then cached) + 6.9 MB assets. The current Next.js player is far lighter on a
  weak phone, which is why it stays at `/web`.

## What will NOT work in a browser (switch off with `kIsWeb`)
Offline downloads and the audio disk cache (`audio_cache`, `download_sheet`,
`usb_export`), home-screen widgets, in-app updater (`ota_update`,
`update_service`), workmanager background tasks, lock-screen/notification
controls beyond the browser's own media session, quick actions, biometric/root
checks, QR scanner, local scheduled notifications. 16 files import `dart:io`;
`Platform.*` THROWS on web, so every use needs a `kIsWeb` guard first.

## The one real blocker: finding the audio
The app resolves songs on the phone, calling JioSaavn and YouTube directly. A
browser blocks those calls (CORS). The website already solves this with its own
routes (`/api/saavn-search`, `/api/resolve`, `/api/stream`, `/api/meta`,
`/api/list`). So a web build needs a second resolver that calls those routes,
selected with `kIsWeb`, and leaves the phone resolver untouched.

## Phases (each shippable, nothing live changes until phase 5)
1. Guard every native-only call with `kIsWeb`; app runs in Chrome without a crash.
2. Web resolver + search through the site's `/api/*`; play, queue, background
   media session; prove with the real player in a browser.
3. Sign-in (Google popup instead of the native flow), Firestore sync, push (web
   push already exists in the site) — parity with the app screens.
4. PWA shell: manifest, icons, service worker with a small cache (NO music),
   install prompt, safe update flow (versioned, never a stale shell).
5. Cut-over. **Revised after the SEO check (see mehfil/docs/SEO-AUDIT.md): keep the
   Next.js site at `/` (it is server-rendered, which is what Google reads) and put
   the Flutter PWA at `/app`.** Putting the canvas app at `/` would hide the site from
   search. If `/` must show the app anyway: Next.js player under `/web` (basePath/rewrites), app at `/`;
   redirect old share links (`/?list=`, `/?song=`, `/?artist=`, `/?s=`) so they
   keep opening what they did; keep `/api/*`, `/spotlight`, `/faq`, `/privacy`,
   `/terms`, `/.well-known/assetlinks.json` exactly where they are; update
   sitemap, canonical tags and robots; Vercel build must install the pinned
   Flutter (3.32.8) and run `flutter build web`.

## Risks to settle before phase 5
- **Search ranking:** the Next.js pages are what Google indexes today; a Flutter
  canvas is nearly invisible to crawlers. Keep the indexable pages (FAQ, how it
  works, playlist pages) as real HTML and put only the player behind the app.
- **Android app links:** the app is a verified handler for the whole host.
  Opening `/` or `/web` in a browser is unaffected, but links tapped on a phone
  with the app installed open the APP; `/web` links must not loop back to it.
- **Share links:** every old link shape must still open the same song or list.
- **Vercel build time and size limits** with Flutter; rollback = revert the
  rewrite, the old site stays intact at `/web`.
- **iOS Safari audio rules:** playback must start from a tap; background audio
  differs from Android.
- **Cost of two codebases staying alike** is lower, not zero: the resolver and
  the web-only guards are the parts that differ.
