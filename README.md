# Mehfil — app

**[⬇ Download the app](https://mehfilmusic.vercel.app/download)** — the website's
download page always links the latest APK. The APK itself is published to
[mehfil-releases](https://github.com/Vermasaiyam/mehfil-releases), not this
repo's own Releases tab (this repo only tags the source commit).

A cross-platform music player (Flutter): paste any playlist or song link and it
plays start to finish on one quiet screen — and, unlike the website, **keeps
playing on phones with the screen off**, with full lock-screen, headset and
Bluetooth / Android Auto controls.

It is the companion to the web player at <https://mehfilmusic.vercel.app>.

## Why the app exists

The website plays through YouTube's embedded player, which refuses to play music
in the background on phones (that is a YouTube Premium feature, enforced inside
their player). A native app plays a **real audio stream** through the OS media
service, so background playback and lock-screen controls work like any music
app. The audio is resolved on-device — no server to run.

> **Distribution:** this cannot be published on the Google Play Store or the App
> Store (streaming YouTube audio this way is against their policies), so it is
> distributed as a **downloadable APK** from the website. See
> [docs/APP_SETUP.md](docs/APP_SETUP.md).

## Status

Phase 1 (this repo today): YouTube links, playlists and search, playing with
true background audio + lock-screen controls. See [docs/ROADMAP.md](docs/ROADMAP.md)
for what is built and what is next (Spotify/Apple/JioSaavn/Gaana/Deezer import,
synced lyrics, saved library, and the release-signing pipeline).

## Run it

```bash
flutter pub get
flutter run
```

Requires Flutter 3.32+. Background playback only shows on a real device or a
full emulator, not in a headless build.
