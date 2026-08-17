# Status

All the website's music features are in the app, plus true background playback.

## Done

**Playback (the reason the app exists)**
- Background audio via a foreground media service + MediaSession: keeps playing
  with the screen off; lock-screen / headset / Bluetooth / Android Auto controls.
- On-device stream resolution (`youtube_explode_dart`) — no server, no bandwidth
  bill, each phone uses its own connection.

**Everything the website does**
- Open a YouTube link, video, playlist, or plain search.
- Import from Spotify / Apple Music / JioSaavn / Gaana / Deezer (reuses the
  website's `/api/import`, speaking its RSA+AES response handshake).
- Songs matched to YouTube lazily as the queue advances.
- Synced lyrics (LRCLIB) — each line lights up, tap to seek.
- Saved library on-device; save / reopen / remove.
- Shuffle, repeat (off / all / one), playback speed.
- Reorderable queue; share the current list/song.
- Resume the same queue and position on reopen.

**Accounts (the same Firebase project as the website)**
- Sign in with Google or an email + password — an UPGRADE, never a gate.
- Library follows a person between the website and the app: pull on sign-in,
  merge (a typed name and offline tracks are never lost), one write per session
  on going to background. Ported from the site's sync/merge/plan, tests and all.
- Listening stats (songs / time / days), counted on-device, carried to the
  account as totals so a second device shows the true figure.
- Feedback → the `feedback` collection; curated stations from `stations`,
  editable in the console with no release.
- Greeting from your own clock + rotating quotes on the home screen.
- All of it optional: with no `google-services.json` the app is guest-only and
  local-only, exactly as before, and still builds and ships.

**Hardening (from ecommerce_app, where it fits)**
- Font/display-size cap + in-app Normal/Large/Larger text control.
- Developer-mode + root detection → dismissible notice (native, no plugin).
- Global crash guard (runZonedGuarded + FlutterError.onError).

**Ship**
- Branded launcher icon + splash; release signing; APK CI → GitHub Releases;
  website "Get the app" download section.

**Full parity (added later)**
- **Theater ("Watch video")** — plays the muxed stream in-app; pauses the audio
  engine on enter and hands playback straight back on exit, so background audio
  is never compromised (video is a foreground extra, like the website's).
- **Guided tour** — spotlight walkthrough, first-run + re-runnable.
- **Connectors** — bring a YouTube channel's public playlists across.
- **Auto-remember** every played playlist, with pin + rename; add-to-queue;
  search-your-songs; full-screen player over a blurred artwork backdrop.
- Cross-device sync with a first-login **merge choice** (keep both / account /
  device), push-before-logout, once-a-day reconcile.

Also in now: **YouTube Mixes** (`list=RD…`, via the backend), an **About** screen
(how-it-works + FAQ + contact), a **live clock** on the landing, an **offline
banner**, and an in-player **volume slider**.

## Deliberately not included

- **3D parallax backdrop** — the website's scroll-driven perspective scene is a
  desktop flourish; the app uses a calm artwork wash instead.
- **Admin feedback inbox** — reading feedback back is an admin's job behind the
  Firestore rules; it stays on the website, where the admin already is.
- **FLAG_SECURE, cert pinning, App Check, store upgrader / in-app-review** —
  meant for a payment app with accounts on a store. Mehfil has no accounts, no
  payments, and ships by APK, so these would add nothing but friction.

## Later, if wanted

- Test on hardware, then turn R8 minify on with keep rules.
- Optional crash reporting (Sentry) behind a `--dart-define` DSN.
- iOS build via Xcode / TestFlight for personal installs (audio background mode
  is already configured).
- A Flutter web (PWA) target, if the site is ever served from this codebase.
