# Roadmap

The app was built in phases so the riskiest thing — background playback — was
proven before the rest was layered on. This tracks what is done and what is next.

## Phase 1 — foundation & background playback ✅ (done)

- On-device stream resolution (`youtube_explode_dart`) — no server needed.
- Background playback via `audio_service` + `just_audio`: keeps playing with the
  screen off, with lock-screen / headset / Bluetooth / Android Auto controls.
- Queue with lazy per-track resolution (imports stay cheap until reached).
- Paste a YouTube link, a playlist, or plain search words.
- Now-playing controls, queue list, Mehfil theme, launcher icon + splash.
- Release-APK signing + CI pipeline; website download button.

## Phase 2 — import the other services

Reuse the **website's existing backend** (`/api/import`) rather than re-writing
the Spotify / Apple Music / JioSaavn / Gaana / Deezer parsers in Dart. The app
sends the pasted link, gets back the list of song names, and its existing lazy
resolver matches each to YouTube as the queue advances — exactly the website's
model. The one piece of work is speaking the backend's encrypted-response
handshake in Dart (`pointycastle`, mirrored from ecommerce_app), or exposing an
app-scoped endpoint.

## Phase 3 — parity polish

- Synced lyrics (the website's `/api/lyrics` → LRCLIB), tap-to-seek.
- Saved library (local, `shared_preferences`), resume-on-open.
- Shuffle / repeat controls surfaced in the UI (the engine already loops).
- Share sheet, the quotes, the guided tour equivalent — the non-essential
  niceties from the site.
- The "why is this song unavailable / how it works" plain-language copy.

## Phase 4 — hardening

- Test on real hardware, then turn R8 minify back on with proper keep rules.
- Crash reporting (Sentry, as in ecommerce_app).
- iOS build via Xcode/TestFlight for personal installs.
- A Flutter web (PWA) build target, if the site is to be served from this
  codebase too.

## Not planned

- Play Store / App Store listings — streaming YouTube audio this way is against
  their policies; distribution is by APK download from the website, on purpose.
