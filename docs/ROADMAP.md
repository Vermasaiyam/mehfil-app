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

**Hardening (from ecommerce_app, where it fits)**
- Font/display-size cap + in-app Normal/Large/Larger text control.
- Developer-mode + root detection → dismissible notice (native, no plugin).
- Global crash guard (runZonedGuarded + FlutterError.onError).

**Ship**
- Branded launcher icon + splash; release signing; APK CI → GitHub Releases;
  website "Get the app" download section.

## Deliberately not included

- **Video / theater mode** — the app plays *audio* so it can run in the
  background; showing the video would put playback back inside a foreground
  player and defeat the whole point.
- **YouTube "mixes" (`list=RD…`)** — these are generated radio with no fixed
  list; the website reads them from an internal endpoint. Low value for the app;
  a normal playlist or a search covers the same ground.
- **Guided tour, rotating quotes, greeting, stats, feedback form** — website
  chrome, not playback; skipped to keep the app quiet and focused.
- **FLAG_SECURE, cert pinning, App Check, store upgrader / in-app-review** —
  meant for a payment app with accounts on a store. Mehfil has no accounts, no
  payments, and ships by APK, so these would add nothing but friction.

## Later, if wanted

- Test on hardware, then turn R8 minify on with keep rules.
- Optional crash reporting (Sentry) behind a `--dart-define` DSN.
- iOS build via Xcode / TestFlight for personal installs (audio background mode
  is already configured).
- A Flutter web (PWA) target, if the site is ever served from this codebase.
