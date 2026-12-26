# Mehfil — app context

A Flutter music player that plays any playlist (YouTube / Spotify / Apple Music /
JioSaavn / Gaana / Deezer) **start to finish, with true background audio** — the
one thing the [website](../mehfil) can't do, because a browser tab has no
foreground media service. Ships as an Android APK (not the Play Store — it
extracts YouTube audio). Companion to the Next.js website; shares its backend and
its Firebase project.

## The core idea

- **Playback is on-device.** `youtube_explode_dart` reads YouTube's stream
  manifest on the phone (the on-device equivalent of the cobalt server the
  website would have needed); `just_audio` plays the stream; `audio_service`
  wraps it in a foreground media service + MediaSession, which is what keeps it
  playing with the screen off and drives lock-screen / headset / Bluetooth /
  Android Auto controls.
- **Non-YouTube imports reuse the website's backend.** Spotify/Apple/etc. lists
  are read via `/api/import`, whose responses are RSA+AES encrypted; the app
  speaks that handshake in `ApiClient`. Everything else stays on the phone.
- **Accounts are optional.** With no `google-services.json` the whole Firebase
  layer is a no-op and the app runs guest-only, local-only — and still builds.

## Layout (`lib/`)

**Entry**
- `main.dart` — boots Firebase (optional), the audio service, connectivity, and
  the providers; owns global keys (`navigatorKey`, `scaffoldMessengerKey`),
  `replayTour`, app-lifecycle push-to-account + daily sync, and the text-scale
  cap. Home is `MainShell`.
- `config.dart` — `AppConfig.backendUrl` (override with `--dart-define=BACKEND_URL=…`).
- `theme.dart` — the ink/cream/gold palette, `Glass` tokens, shadows.

**State**
- `state/player_controller.dart` — the brain between UI and engine. Parses input
  (import link / YouTube playlist / video / **mix `RD…`** / plain search) via
  `_resolveInput`; `open`, `addToQueue`, `openSaved`, `openIndexed`; transport;
  library save/pin/rename/auto-remember; Theater enter/exit; volume; search;
  session persist/restore; stats ticker. Guards network actions when `!online`.

**Services**
- `services/audio_handler.dart` — `MehfilAudioHandler` (audio_service). Owns the
  queue, shuffle/repeat/speed, and playback. Resolves each track lazily. **Caches
  audio to disk while playing** (`LockCachingAudioSource`) and **plays from disk
  when offline**. `videoMode` cues audio without playing (Theater drives sound).
- `services/resolver.dart` — youtube_explode wrapper: `audioUrl`, `muxedUrl`
  (Theater video), `searchId`, `playlistTracks`, `videoTrack`.
- `services/api_client.dart` — RSA-OAEP(SHA-256)+AES-256-GCM response handshake
  (pointycastle + asn1lib) → `import`, `mix`, `channelPlaylists`. Mirrors the
  website's `responseCipher` / ecommerce_app's `ResponseEncryptionService`.
- `services/audio_cache.dart` — on-disk audio cache (path_provider), tracks fully
  -downloaded video ids, bounded to 300 files, `sizeBytes`/`clear`.
- `services/connectivity_service.dart` — single online/offline source of truth.
- `services/ads_service.dart` — the `config/ads` listener (see **Ads** below),
  plus the per-session audio-ad counters. Caches the last good document so a
  cold start is never a blank where an ad belongs.
- `services/push_service.dart` — the `all` FCM topic: subscribes on launch
  (guests too), shows a line in-app for a message that arrives while Mehfil is
  open, and routes a tapped one to its link or `screens/message_screen.dart`.
- `services/lyrics_service.dart` — LRCLIB synced lyrics.
- `services/library_service.dart` — `SavedList` + shared_preferences; auto-saved
  playlists, pinned-first, rename/pin.
- `services/song_index.dart` — every played song, for offline search.
- `services/songs_service.dart` — history + liked, one synced store. Keyed by
  `songKey` (`services/own_lists.dart`): the videoId when there is one, else the
  song's NAME (`q:title|artist`). A catalogue song often never resolves a
  videoId — the on-device YouTube search is refused — and keying on one alone
  silently dropped its play and its like. A name key is never played or turned
  into a thumbnail (`SongEntry.toTrack` / `.art` drop it); the website's
  `lib/ownLists.ts` holds the same function, because both write the same doc.
- `services/usb_export.dart` (+ `android/.../UsbExport.kt`) — "Download to
  device" offers a plugged-in pendrive/SD card as the destination, and only
  when one is mounted. A removable volume has no path an app may write to, so
  the platform side is SAF: the system folder picker once, the grant persisted,
  files written through `DocumentsContract` (framework — no new dependency, no
  new manifest permission). Nothing connected → nothing asked, and the download
  goes to MediaStore exactly as before.
- `services/review_prompt.dart` — when to ask for a review: only once a song has
  been counted, then again after a day, three days, a week… until they actually
  send one. Mirrors the website's `lib/reviewPrompt.ts`.
- `services/session_service.dart` — resume the same queue/position on reopen.
- `services/settings_service.dart` — text-scale caps + `tourSeen`.
- `services/security_service.dart` — native root/developer-mode check → warns.
- `services/firebase_service.dart` / `auth_service.dart` / `sync_service.dart` /
  `stats_service.dart` / `feedback_service.dart` / `stations_service.dart` —
  the accounts layer (see Firebase below).
- `services/greeting.dart` — greeting/festival/quote data (ported from the site).

**Screens** (`screens/`)
- `main_shell.dart` — bottom-tab shell (Home / Search / Library) + docked
  `MiniBar` + first-run/re-runnable Tour wiring, and the review ask at the end
  of that flow (banner, never stacked on the wizard/sign-in/tour).
- `player_screen.dart` — full-screen player over a blurred artwork backdrop.
- `theater_screen.dart` — "Watch video" (see below).
- `queue_sheet.dart`, `library_sheet.dart` (`LibraryBody`), `lyrics_sheet.dart`,
  `settings_sheet.dart`, `account_sheet.dart`, `auth_sheet.dart`,
  `feedback_sheet.dart`, `merge_dialog.dart`, `about_screen.dart`, `tour.dart`,
  `home_intro.dart` (Clock, GreetingLine, quote, stations).

**Widgets** (`widgets/`): `glass.dart` (GlassPanel, ArtworkBackdrop), `artwork.dart`,
`song_search.dart`, `connectors.dart`, `offline_banner.dart`, `offline_dialog.dart`.

## Accounts + sync (Firebase — same project as the website)

- Providers: Google + email/password. Firestore schema shared with the website:
  `users/{uid}` (profile + totals), `users/{uid}/playlists`, `feedback`,
  `stations`, `admin/{uid}`. The website's `firestore.rules` cover the app too.
- **Sync** (`sync_service.dart`, ported from the site's sync/merge/plan): device
  is the source of truth, the account a replica; writes only when something
  changed. First sign-in with data on **both** sides shows a **merge-choice**
  dialog (keep both / account / device). Sign-out pushes first, then clears the
  device copy. A once-a-day opportunistic reconcile (`maybeDailySync`, on
  open/resume after a target hour — not a timer) keeps free-tier reads/writes low.
- Merge logic is the data-loss-risk path, so it's unit-tested:
  `test/sync_merge_test.dart`.
- **Sign-in nudge** (`main_shell.dart`'s first-run flow, `login_prompt.dart`):
  shown to a guest after the taste wizard, on a cold start. Backs off on a
  pass the same way the review ask does — 1, 3, 7, 14, then every 30 days —
  instead of re-asking on every single cold start. Stops once signed in.

## Theater (Watch video), honestly

Video needs a foreground player, which is the one thing that breaks background
audio. So Theater plays the **muxed** stream (`video_player`) **only while you're
in it**: entering pauses the audio engine and sets `videoMode`; leaving hands
playback straight back to audio at the video's position — background audio is
never compromised. Same posture as the website's video mode.

If a song can't play as **audio and** its video also fails, playback moves on
to the next song that CAN play, within a beat, foreground or background alike.
Two flavours: a **genuine** failure marks the song `missing` (dropped); YouTube
**refusing us** (rate limit / outage — `resolverBusy`) marks it `skipUntil` the
back-off ends (`Track.skipUntil`, runtime only) — stepped past, never dropped,
its chance comes back. The handler never opens a video it already knows can't
play (rate-limited, or no muxed stream in the memoised manifest) — it skips at
once rather than watching a 12s video load fail. A normal song whose video fails
falls back to audio.

**The queue looks ahead.** While a song plays, `prewarmNext` resolves the song
the queue will advance to; if that one is unplayable right now it's marked and
the one after is warmed (up to three hops), so the natural end of a song lands
on a song that plays — no gap, no dead song tried first. It pulls the **bytes**,
not just the address: a JioSaavn hit (most songs) is fetched from its CDN during
the previous song and played with `setFilePath`, and a **video-only** song (no
audio stream at all) has its lowest-quality muxed file pulled the same way.
Resolving ahead only ever saved the lookup; the wait was always the first
buffer. Those files are named outside the space of video ids (`pre_…`, `….mux`),
so the offline index never lists or counts them, and a directory sweep on each
pull clears what a previous run left behind. YouTube-audio bytes are still only
pulled for offline backup — googlevideo serves that download at about playback
speed, so it would rarely finish in time and the direct stream is quick. The manifest itself is memoised for two minutes,
so one switch reads it once instead of the four times it used to. Rate-limit
skips are
bounded to one sweep of the queue (`keepLooking`), then pause with the
"YouTube is busy" note; a jam follower never skips the room's song.

## Offline model

- Every played song caches to disk; offline it replays from disk. Search still
  works (local index) and a cached hit plays straight from disk.
- **How a song is kept, and under what name.** The primary source streams
  through `LockCachingAudioSource`, which is the same single fetch written to
  disk as it plays — the part already heard and the rest of the song, which
  keeps coming down while paused. A song pulled ahead by the prewarm is kept
  too, rather than swept after use. Both land under `prewarmName(songKey)`,
  because the cache's own key is the videoId and the primary source resolves
  by NAME with no videoId at all — which is why, before this, nothing played
  from it was ever kept despite the line above.
  - The name is **FNV-1a, not `String.hashCode`**: these files outlive the
    process, and Dart does not promise hashCode is the same next run. A test
    pins the literal.
  - A song is looked up under **both** of its keys (videoId and
    `q:title|artist`). `songKey` prefers the videoId and a track GAINS one when
    the resolver fills it in, so a song kept while nameless was later asked for
    by id and downloaded all over again.
  - All three read paths must agree — the play path, the restore path and the
    **offline branch**, which returns early and so needs its own copy of the
    lookup. It had only the videoId check, so with no connection the app
    skipped past songs sitting on its own disk.
  - `autoBackup` off means stream and keep nothing: the switch says "keeps the
    app from using storage on its own", so the streaming path falls back to
    plain `setUrl`. Pinned downloads are unaffected either way.
- **Blocked offline, with a friendly popup** (`blockedOffline` → `offline_dialog`):
  opening new music (paste / stations / mix / import), Add to queue, Connectors,
  sign-in, sign-out (it must push first), and loading a not-yet-downloaded synced
  list. Uncached tracks skip with a quiet throttled note.

## Security posture

A keyless music player, sideloaded (not Play Store), no payments, no sensitive
PII; Firebase owns its own auth token. So the hardening is scoped to what fits:
- **Response encryption** (RSA+AES handshake, `api_client.dart`) on backend calls.
- **Cleartext blocked in release**, system-CAs-only (`network_security_config.xml`);
  `allowBackup=false` + `data_extraction_rules.xml` so `adb backup` / cloud
  backup can't pull the local library and cache.
- **Crash reporting** via Firebase Crashlytics (free, same project): release
  builds report uncaught Dart errors and native crashes with readable stacks —
  which is why the release is NOT `--obfuscate`d any more (obfuscated traces
  need a symbol upload on every build). Native symbols are uploaded
  (`nativeSymbolUploadEnabled` in the release build type), so a SIGSEGV names
  functions rather than a bare address — for the libraries this build produces:
  a frame inside the engine's own stripped `libflutter.so` still needs that
  engine's `symbols.zip` uploaded by hand. R8/minify stays OFF — the audio libs
  use reflection; needs keep-rules + hardware testing first.
- **FLAG_SECURE** on the sign-in sheet only (the one password screen) via the
  native `ai.mehfil/security` channel.
- **Root / developer-mode** native check → a **dismissible warning**, never a
  block (a music player must never lock anyone out).
- `kDebugMode`-gated logging; global crash guard.

Deliberately skipped as payment-app-only or unsuitable for a sideloaded APK:
freerasp RASP, Firebase App Check / Play Integrity (unreliable off-Play), TLS
cert pinning (managed-cert lockout risk; payload already encrypted), password
RSA-in-transit (Firebase Auth handles it), at-rest PII crypto + secure-storage
(no PII at rest), biometric app-lock.

## Build & release

- `flutter analyze` clean and a real `flutter build apk --release` at every step.
- Android: minSdk 23, `ndkVersion 27.0.12077973`, minify OFF (R8 strips
  reflection used by just_audio/audio_service/youtube_explode — turn on only with
  keep rules, after hardware testing). Release signing via `key.properties`.
- Firebase's google-services plugin is applied **only if** `google-services.json`
  exists, so the app builds before Firebase is set up.
- CI: `.github/workflows/release-apk.yml` → signed APK → GitHub Releases.
- **Manual steps**: `docs/APP_SETUP.md` (§0 = Firebase). Roadmap: `docs/ROADMAP.md`.
- **How hard the app pushes its own updates is a DOCUMENT, not a constant.**
  `config/updates` (`models/update_policy.dart`, read by `UpdateService.loadPolicy`
  on launch, cached in prefs) carries a master switch and the three allowances —
  launches a major / minor / patch update may be passed over before it is forced.
  The defaults are the old hardcoded 0 / 6 / 12, so an app that never reads the
  document behaves exactly as it did; `-1` means never force. Edited in
  `screens/update_admin_screen.dart` or on the website at `/admin/updates`, and
  bounded by the Firestore rules because this is the one setting that can lock a
  listener out of their music. The manual "check for updates" row ignores the
  master switch — the listener asked — but never forces.

## Where the listener is, and what leads the home

`lib/services/market.dart` answers one question — lead with Indian music or
with global? — from the **clock and the phone's language**, with no location
permission and nothing sent anywhere. (Firebase Analytics does derive a country
from the IP, but it keeps that server-side for its own reports and never hands
it to the app, so it cannot be used for this.)

The order of its three tests is the whole design, and it is load-bearing:

1. An **Indian language** settles it anywhere on earth — a phone set to Hindi
   wants Hindi music in Ohio too.
2. Otherwise the **UTC offset**, because it is the only signal that says where
   the person actually is. +4:00 to +6:00 is `Market.india`, the rest `global`.
3. Only with no clock at all does the locale's **region** get a say.

Never take the locale's region literally on its own: plenty of phones in India
are set to `en-US` or `en-GB`, and reading that as "American" would move the
entire home audience off Bollywood. That is what test 2 is protecting.

What the market changes is the **seeds**, never the listener's own choices —
`lib/data/taste_genres.dart`. `genresFor(m)` returns the same genres in a
market's order, with a global twelve for the genres whose artist lists were
Indian by default (hip-hop, dance, workout, lo-fi, romance, indie, 90s, rock,
classical); `popularSeedsFor(m)` is the "Popular right now" fallback. Both take
the market as an argument rather than reading it, so they stay pure and
testable; callers pass `market()`. Picked artists always win — region only
fills the gap where nothing has been chosen.

**The listening baseline is frozen once, and guarded twice.** `_ensureBaseline`
is the app's only Firestore transaction, and it used to run on every push. Two
crashes came out of that — cloud_firestore completing its Dart completer twice,
and the Java SDK hard-asserting in `Transaction.ensureCommitNotCalled`, which
kills the process outright — both from the same race: the native transaction
ending (timeout, or the network vanishing) while the Dart handler is still
awaiting `tx.get`. It now runs only when a local flag says this install has
never seen it done AND a `Source.server` read says the baseline is genuinely
absent. That read doubles as the connectivity test: if the server cannot be
reached, no transaction is started and the next push tries again.

**Request headers never go through just_audio's proxy**
(`useProxyForRequestHeaders: false` on the `AudioPlayer`). The YouTube direct
stream must carry the same User-Agent that resolved it or googlevideo answers
403 mid-load; by default just_audio delivers that header by streaming the whole
file through a localhost HTTP server whose handler lookup is a `!` on a map
that can legitimately miss (`just_audio.dart:2158`) — the top crash in
Crashlytics, 98 events across 4 listeners on 1.4.8+33. With the proxy off,
ExoPlayer sets the header itself and the audio stops taking a detour through a
local socket. Anything that adds headers to a source must keep this in mind:
the native path is the supported one on Android and iOS 16+/macOS 13+.

**Which recording plays**: `JioSaavnService.pickBest` scores every hit and
mirrors the website's `lib/saavnMatch.ts` line for line — the two have to agree
or the phone and the site play different audio. A hit must share a word of the
title, and a hit that **names its artists and agrees with none of them is
skipped**, not merely penalised: five of the first eight reports from the report
button were a same-title recording by another band whose length happened to fit
(Muse's *Hysteria* at 227 seconds against another band's 226). A song imported
by name has no videoId, so `requireArtist`'s strict every-word mode was off and
a penalty still lost to a perfect title. Refusing costs nothing — the caller
searches YouTube by name next — and one name in common is still enough.

**A global seed is an artist's NAME, never a description.** JioSaavn's search is
weighted to India: `top english songs` returns *Kiya Kiya*, `pop hits` returns
*Popat Bole*. Every global name in that file was checked against the live
catalogue, and the ones that came back as something else (Drake → a Punjabi song
called Drake, Queen → a Haryanvi one, Erik Satie → a Tamil one) are deliberately
absent. Check any new one the same way before adding it.

**"Popular right now" is the catalogue's own chart**, not a search —
`JioSaavnService.trending` → `content.getTrending&entity_language=…`. That
parameter is the only way to get a *current* English list: the ordinary search
is India-weighted, so no wording works (see above). The body is a bare array
rather than the `{results: []}` a search returns, but the rows are the same
shape, so it reuses `parseSearchResults`. Empty chart → the market's artist
seeds, exactly as before. Only the no-taste shelf is the chart; once somebody
has picked artists that row is about them.

**Which chart** is `chartLanguageFor(locale, market)`: the phone's own language
when the catalogue carries it — a Tamil phone gets the Tamil chart in Chennai
or in Toronto — else the market's, Hindi or English. `_chartLanguage` holds the
sixteen Indian languages the source actually answers to, each one checked
against the live endpoint; **there is no Spanish, Korean, Japanese, French,
Arabic or Portuguese chart at the source**, so the rest of the world gets
English rather than an empty shelf. `en` is deliberately not a key: most phones
in India are set to en-US or en-GB, so English can only ever be the market
default, never something a language code asks for. The names are fixed because
they are the catalogue's own spelling — nothing about what plays is.

**Listening outranks the market everywhere except the chart.** Daily Mixes and
"Artists for you" already run one waterfall (played artists → taste → one lead
artist per genre, `PlayerController.artistCircles`), and the Recommended row now
runs picked genres → **genres the plays imply** (`genresFromArtists`, matched
against every market's artist lists so an American playing Divine still gets
Hip-Hop) → the market's order. A picked genre still beats a played one: a tick
is a statement, a play is evidence. `recGenres` is called from `build`, so it
reads `SongsService.playedArtistsNow` — an in-memory view that never triggers a
load and is empty until one of the async rows has brought the store in.

**The auto-radio is deliberately NOT deterministic.** It used to take the
first six hits of each seed artist's name search, which is a pure function of
the seeds — the same twenty songs in the same order every time, so a searched
song led into one fixed list that came back again and again. `_radioTracks`
seeds each REAL artist name out of the credit (`artistNames` — an artist page
is found by exact name, so a joined "Pritam, Arijit Singh" matched nobody),
reads each one's own CATALOGUE (`jioSaavnArtistSongs`, 50 a page; a search of
an artist's NAME only repeats their mega-hits) and hands the lists to
`PlayerController.pickRadio`: interleaved by rank, the last 80 played songs
dropped, then a random draw biased toward the front. Up to three more seeds come
from the GENRE the current artists belong to (`genresFromArtists` → that
genre's other artists, drawn at random) and are read with a PLAIN SEARCH,
their best-known songs: a catalogue read of a genre mate goes deep enough to
surface their devotional and qawwali work, which a Bollywood song does not
lead into (measured — "Kesariya" came back with bhajans). History seeds are a
fallback now, not a co-seed. So a searched song leads into its own kind of
music, and into a different corner of it each run — the seeds vary, not just
the order. Relevance kept, repetition gone. Mirrored in the website's `lib/radioPick.ts` — change one and
change the other, or the same listener gets a different radio on each device.

`tasteForEditing` validates a saved taste against **every** market's artists, not
the current one's — a taste picked in Delhi and edited in Toronto must come back
ticked as it was left. Mirrored in the website's `lib/market.ts` and
`lib/tasteGenres.ts`; the two rules must stay identical or the same person gets
a different home on their phone and their laptop.

## Adding a widget without finding the launcher's drawer

Both widgets shipped long before anyone could find them: finding them meant
knowing to touch and hold the home screen and scroll a drawer. `Settings → Home
screen widgets` (`screens/widgets_screen.dart`) shows a card each, with a
DRAWING of what you get — not a screenshot, which would go stale the first time
a widget's layout changed — and one button that asks the launcher to add it.

`requestPinAppWidget` (MainActivity, `ai.mehfil/widgets`) raises the launcher's
own "Add widget?" prompt. Two things it cannot do, and the screen is written
around both:
- It is **API 26+ and optional**: a launcher may refuse to support it at all.
  `supported` is asked FIRST, and when the answer is no the card shows **no
  button at all** — the directions to the drawer take its place, in the card,
  where the button would have been. A greyed pill reading "Add it from your
  home screen" was the first thing anyone asked about this screen: it reads as
  a broken button, and the explanation sat at the foot of the page where
  nobody looked. On a phone with no handler for `CONFIRM_PIN_APPWIDGET` at all
  (`adb shell cmd package query-activities -a
  android.content.pm.action.CONFIRM_PIN_APPWIDGET` prints nothing) there is no
  API that can put a widget on a home screen, so saying so IS the feature.
- It **never reports whether the person accepted**. The platform takes an
  optional callback and does not say yes or no, so `pin` answers "the prompt
  was raised", and the snackbar says exactly that ("Look for the Add widget
  prompt") rather than claiming a widget now exists.

The preview plates state a MINIMUM height, never a fixed one. The plate's
height is what says which widget this is (4×2 is shorter than 4×3), but a fixed
height does not complain when the drawing outgrows it — it clips. That is what
happened: the playlists plate gave its rows 94 of room and they needed 119, so
the third row was cut in half on a real phone while every wide window looked
fine.

## The home-screen widgets outlive the app, so they must be told when it goes

Both widgets (`MehfilWidgetProvider`, `MehfilPlaylistsProvider`) are fed by
`HomeWidgetService` from the `mediaItem` / `playbackState` streams, through
listeners **nobody awaits** — fine for every change except the last one. On a
swipe out of recents the process died mid-write and the widget kept a pause
button over a stopped song, so `onTaskRemoved` awaits one final push
(`pushGone`) before letting the service go.

That push also writes `alive: false`. There is no media session left once the
app is gone, so a transport key would land nowhere: the widget's buttons open
the app instead (`mehfil://widget/resume` picks the queue up, waiting out the
asynchronous session restore), and the playlists widget stops marking a row as
playing. Anything that starts playing again lifts the flag. A process Android
kills for memory never runs `onTaskRemoved`, so that case can still go stale —
nothing is alive to say otherwise.

**A cover belongs to one song.** Every cover the widgets show is downloaded to
a file named after its URL (`_cachedArt`), never to one shared name. The
now-playing cover used to go to a single `widget_art.jpg`: two songs in quick
succession raced for that one file, and a download that finished late left the
previous song's picture under the path the widget had just been handed — the
widget then showed the right title over the wrong artwork. The path a push
writes now always holds that song's own bytes, and a cover that arrives after
the song has changed is dropped rather than published.

## What the recommendations are built on

Everything that recommends music — the auto-radio, "Because you listened to…",
the Daily Mix row, the artist circles — used to count PLAYS: a song became the
current one, so its artist gained weight. A song skipped after three seconds
counted exactly as much as one played to the end, and a twenty-song radio left
running in an empty room counted twenty times. One stray tap could steer the
whole home screen for weeks.

- `services/play_log.dart` now records **how much of each song was heard**.
  `PlayEvent.heardMs`/`lengthMs` are written by `noteHeard` when the song stops
  being the current one; `MehfilAudioHandler.onSongLeft` reports it, measured
  from the position stream (the furthest point reached, so seeking back is not
  "leaving early"). Both fields are optional, so an event from before this —
  or from a copy of the app that was killed mid-song — is simply *unknown*,
  which is scored lower than a listen but is not a skip.
- `services/taste_profile.dart` turns that log into a signed score per artist:
  a real listen (30 s, or half the song) is positive, a song left at once is
  negative, a like is worth more and never fades, and everything else decays
  with a three-week half-life. It is pure and injected with `nowMs`.
  `PlayerController.taste()` builds it from this device's log plus the
  account's combined one, caches it, and clears the cache when a song is heard
  out, liked, or the cross-device log is refreshed.
- `topArtists`, `artistCircles` and the radio seeds all read it, so an artist
  the listener keeps skipping stops being seeded anywhere at once.
- `pickRadio` keeps the station listenable: a song they walked out of never
  comes back (never relaxed), the same artist never plays twice running, no
  artist takes more than an even share, and one slot in four goes to an artist
  they have never played. Each rule gives way in that order rather than
  handing back a short radio.

The website mirrors all of it (`lib/tasteProfile.ts`, `lib/radioPick.ts`), and
the two share the account's event log, so a skip recorded on the phone cools
that artist on the website too. The web only logs a play after thirty seconds,
so it contributes listens rather than skips — the app is where the negative
signal comes from.

There is no collaborative filtering here and there cannot be: Mehfil has no
cross-user listening data, so this is content-based ranking over one
listener's own history. Say that plainly rather than implying parity with a
service that has millions of users to compare against.

## Scheduled notifications run on the phone's clock, not UTC

`tzdata.initializeTimeZones()` loads the database and leaves **`tz.local` as
UTC**. Every clock-time schedule is built in `tz.local` (`_nextAt`), so the
daily good-morning nudge — 09:00 — fired at **2:30pm in India** and the
good-evening one at half past one in the morning. Nothing the app draws itself
was ever wrong (that reads the device clock), which is exactly why it went
unnoticed for so long: only the things Android fires for us were off.

`services/device_zone.dart` fixes it by asking Android for
`TimeZone.getDefault().id` over the `ai.mehfil/device` channel and calling
`tz.setLocalLocation`. Dart cannot read an IANA name on its own —
`DateTime.now().timeZoneName` is "IST" or "GMT+05:30", which the database
cannot look up — and one string is not worth a dependency. It is applied in
`init()` **and** again in `scheduleDailyNudges()`, so somebody who flies
somewhere else gets their morning hello in the morning they are actually in.

Fails open everywhere: the workmanager isolate has no activity to answer the
channel, but it only ever `show()`s notifications and never schedules one, so
leaving `tz.local` alone there costs nothing. `test/device_zone_test.dart`
mocks the channel and holds the contract.

**Anything built from clock components must go through `tz.local`**;
`TZDateTime.from` (the festivals) was always right because it preserves an
instant, and a relative `now().add(...)` (the come-back nudges) never cared.
Verified against `adb shell dumpsys alarm`: 09:00 and 20:00 local, where they
used to sit at 14:30 and 01:30.

## A message to everyone, and the one topic behind it

`services/push_service.dart` subscribes every copy of the app to a single FCM
topic, `all`, on launch — signed in or not, because word of a new release is
not an account feature. There is no device list anywhere and no per-person
send; the topic IS the audience, which is also why none of this knows who
anybody is.

**The app never sends.** Sending is `/api/push/send` on the website, which
mints an OAuth token from a service account (FCM's HTTP v1 API takes nothing
else since the legacy server key went) and checks the caller's ID token
against `admin/{uid}` itself. `screens/notify_admin_screen.dart` is a compose
screen that posts there — with the `Origin` header, like every other call out
of this app.

Three arrivals, two paths: Android draws the notification itself when the app
is not in front (hence the `com.google.firebase.messaging.default_*` meta-data
and the `mehfil_broadcast` channel in the manifest), and a tap comes back
through `onMessageOpenedApp` or `getInitialMessage`. In the foreground the
system draws NOTHING — it hands the message to the app instead — so
`PushService._alert` posts the notification itself, on the same channel, from
`onMessage`. It cannot double-notify: `onMessage` fires only while the app is
in front, which is exactly when Android has drawn nothing. One id for all of
them (`_alertId`), so a burst replaces itself instead of stacking a column.
The in-app card stays as well; the shade entry is what makes Mehfil behave
like every other app, with the channel's own sound, rather than being the one
app that goes quiet while you are looking at it.

**A link in a message never goes through Android.** Mehfil is a VERIFIED
app-link handler for `mehfilmusic.vercel.app` (`adb shell pm get-app-links`
says so), which means Android hands every link to our own domain back to this
app rather than to a browser — including links the app itself asks to open. An
external launch therefore came back in through `app_links` and the deep-link
fallthrough searched for the URL and played an unrelated song; a custom tab did
the same and then looped, ten intents a second, because each arrival launched
it again. `_openWebPage` in main.dart therefore splits on the host:

- **Our own host** is not a promise that the app can show the page. A message
  pointing at a song, playlist or artist of ours never gets this far —
  `_onBroadcast` sends it to `_onDeepLink`, which plays or opens the thing
  itself. Of the rest, only `/about`, `/privacy` and `/terms` (`isInAppSitePage`)
  stay inside, in the web view, which starts an activity by explicit component
  and so cannot resolve back to us. **Every other page of ours goes to a real
  browser** — `/download` is the one that prompted it: a page that exists only
  on the website reads wrongly in a view with no address bar, and a download
  belongs to the browser.

  Sending our OWN link to a browser cannot be done with `launchUrl`, because we
  are the verified handler for that domain and Android hands it straight back.
  `openInBrowser` (`services/device_zone.dart` → MainActivity) resolves the
  browsers by querying a bare `http:` intent — which only browsers answer —
  and sets the package on the intent, and an intent with a package skips
  app-link matching altogether. It needs the `<queries>` entry in the manifest
  or Android 11+ returns an empty list, i.e. "this phone has no browser". It
  returns false rather than throwing, and the in-app view is the fallback.
- **Anybody else's host** goes out to the real browser
  (`LaunchMode.externalApplication`), the way every other app sends a link out.
  A web view with no address bar, no history and none of their sign-ins is a
  worse place to read someone else's site, and people lose track of whose page
  they are even on. If no browser takes it, the in-app view is the fallback
  rather than a tap that does nothing.

Both halves were found on a phone, and neither shows up in a test.

**A tap that cold-launches the app** arrives before the widget tree has a
navigator, so the message is held in `_heldMessage` and shown on the first
frame. Without that the commonest case of all — app killed, tap the
notification — opened Home and showed nothing.

**The daily hellos are kept too, written down after the fact.** The good-morning
and good-evening nudges are handed to Android with `zonedSchedule` and fire with
the app killed, so no Dart runs at the moment somebody sees one: they appeared in
the shade, were swiped away, and existed nowhere afterwards, which read as the
Notifications screen quietly missing messages. `ReminderService._recordFired`
writes the LAST occurrence of each into the inbox on the next open — today's if
that hour has passed, otherwise yesterday's — with the rotating line that was
used on that day and stamped with when it actually fired, not when the app
opened (`InboxService.add` takes an `at` for exactly this). De-duped on a
per-day id, and only the most recent of each: a week away from the phone does
not deserve fourteen rows of hello. `lastDailyFire` and `nudgeIndex` are pure
and tested (`test/daily_nudge_test.dart`), because this file has been wrong
about time before.

The ONE-SHOT local notifications — the 24h and 3-day come-back nudges, the
festival hellos, the guest nudge — take the other route, because they are not
on a clock the app can reconstruct. `_remember` writes each one into a pending
list in prefs AS IT IS SCHEDULED (keyed by notification id, so re-arming the
same nudge replaces it rather than stacking), and `_drainFired` moves anything
whose time has passed into the inbox on the next open, before anything is
re-armed — so a nudge that has NOT fired is still in the future and is simply
replaced. Both fail open: a hello that cannot be written down is still a hello
that fired.

**The shade is not storage, so the app keeps its own copy.** A notification is
gone the moment it is swiped, and these carry the offers — so every broadcast
is written to `services/inbox_service.dart` and listed by
`screens/notifications_screen.dart`, reached from the bell in the home header
(a dot on it while any are unread). Three ways in, one row: the foreground
snackbar path, a tap, and `mehfilPushBackgroundHandler` — an
`@pragma('vm:entry-point')` FCM background handler that records messages which
arrive while the app is shut, so the screen is not missing exactly the ones
nobody was there to see. It **draws nothing**; Android already drew it from the
`notification` block, and a second one is how an app double-notifies. The
handler runs in its own isolate with its own `SharedPreferences` cache, so
every read in `InboxService` calls `reload()` first and the shell refreshes the
badge on resume — without that, the badge counts only what this isolate saw.

**How a broadcast LOOKS is settled on the server, not here.** A message with a
`notification` block is drawn by Android without Dart ever waking, so nothing
about its appearance can be fixed in the app. `fcmTopicMessage` in the
website's `lib/broadcast.ts` therefore carries the lot: `image` (what makes it
expand to a picture), `icon`, `color`, `notification_priority`,
`default_sound`, `default_vibrate_timings` and `visibility`. The manifest's
`default_notification_color` is the same gold, for a sender that sets none.
Before that the small icon came through in the system's default grey and the
message read like a line of plain text.

`models/broadcast.dart` is the pure twin of the website's `lib/broadcast.ts`:
same limits, same https-only rule on every link, same video-by-extension test.
Everything in a message is untrusted text off the network, so a bad link means
a message with no button, never a crash (`test/broadcast_test.dart`).

## Reviews and reports, from the phone

`screens/moderation_admin_screen.dart` (Account → **Reviews & reports**, admins
only) lists what came back: `feedback` — what people wrote about the app — and
`errors`, which is every report from `services/report_service.dart`, whether it
names a song, names nothing, or carries a crash. The website has had this from
the start; a phone could not read a word of it, so answering anybody meant
being at a desk.

`services/moderation_service.dart` is the whole of it: read both collections,
hide or unhide a review, delete a review, delete a report. Every button returns
a bool rather than throwing, because a button that throws is worse than one
that says it did not work.

**What it cannot do is the point.** `firestore.rules` lets an admin update a
review only when the change touches `hidden` and nothing else, so no screen, no
console and no compromised session can rewrite what somebody wrote and leave it
looking original. `errors` is not editable at all — `allow update: if false` is
also what makes the exactly-once id work, since a repeat report arrives as an
update and is refused. Hiding is reversible, deleting is permanent, and those
are the only two things that can happen to a review.

Copy is the feature, not a convenience: **Copy** on one report and **Copy all**
produce plain text meant to be pasted into a message to somebody — which is
what anyone actually does with a bug report.

## Never play this — blocked songs and artists

`services/blocklist_service.dart` holds two lists, both local to the phone:
songs by NAME (with the title and credit kept beside them, so the Blocked
screen is readable rather than a column of `dQw4w9WgXcQ`) and artists by name.
Blocking is done from a song's "…" menu — the list row's and the player's,
which are two different menus; undoing it lives in `Settings → Blocked songs &
artists`, because without somewhere to undo it a block made by accident is
permanent and invisible.

**A song is keyed by its name, not its video id, and this was learned twice.**
A song only gets a video id when it PLAYS: most songs come from the catalogue
and the id arrives from a separate on-device YouTube search. Keying blocks on
the id meant a song could not be blocked until it had already been heard once
(the "Never play this song" row simply vanished from the menu of anything
unplayed), and a song blocked while playing went unrecognised the next time it
appeared unresolved in a list. Likes and history hit exactly this and answered
it with `own_lists.dart`'s `nameKey` — the blocklist now uses the same key, and
still honours a bare video id so nothing blocked under the old scheme leaks.
A phone found this, not the test suite: see `docs/DEVICE_CHECKS.md`.

**NOTHING BLOCKED MAY SOUND, BY ANY ROUTE.** A listener who blocks a song and
then hears it has been told the feature works and watched it not work, so the
engine refuses it at every point a song can start — not once, hopefully, where
the bug was reported from. All four live in `MehfilAudioHandler`:

- `playableNow` (static, so it can be read and tested without an engine) is
  where the queue asks "can this play right now". `_nextPlayable` walks it for
  next, previous, the end of a track and the pre-warm, so it covers every route
  that CHOOSES a song, including the ones that never go near a visible list.
- `playAt` refuses a blocked index outright. A list played from its own Play
  button, a song tapped in a list, a share link, a voice "play …", Android Auto
  and a jam all come STRAIGHT here, past `_nextPlayable` — Liked Songs holding
  one blocked song played it, which is what sent this back for a second fix.
- `play()` refuses to RESUME a blocked song. Blocked while it sat paused, it
  used to come back on the play button — on screen, on the lock screen, in the
  notification, over a headset or from Android Auto, none of which go near a
  list anyone can see.
- A listener on `BlocklistService.revision` leaves the song the MOMENT a block
  reaches it, wherever that block was made. One listener covers every surface;
  the `next()` each block button used to call covered only the buttons that
  remembered to call it — which is how blocking an artist from a search row left
  their song playing. Paused is left alone on purpose: nothing is being heard,
  and `play()` will refuse it, so blocking never STARTS audio.

**A blocked song also LOOKS blocked — not merely unavailable.**
`widgets/blocked_block.dart` dims any row it wraps, marks it with a ⊘, swallows
the tap and offers to lift the block — naming what is
actually in the way (`blockedArtistsOf`), because "unblock this song" on a song
held back by its artist is a button that leaves the row exactly as grey as it
was. Every surface that lists songs wraps its rows in it: `SongTile` (so
history, Liked and every list built on it), the home cards and shelves, a
playlist, the queue, up next, search results and an artist's page — including
the **From your library** rows in search, which were the one list that drew a
blocked song like any other (the search found it in your own history, so it
looked playable, and tapping it landed on a player that refused).

**The VIDEO is a second way to play, and it had no guard at all.** Every
refusal lived on the audio engine — `playableNow`, `playAt`, `play` — so a
blocked song that could not make a sound still played in the Theater, picture
and all, with the queue behind it showing that same song greyed and marked ⊘.
Found on a phone, after the audio side had been proven. `TheaterScreen` now
listens to the same `BlocklistService.revision` as every row, covering both
ways in: a song already blocked when it opens (the automatic
audio-unavailable switch can land on one), and a block that arrives while
somebody is watching. It pauses the video first, then leaves through `_exit`
— never a bare pop, which skips the orientation restore and the handback —
with `drop: true`, because a plain exit hands a video-only song to the mini
bar STILL PLAYING, which is the same loophole one screen further down.

**The player says it too.** Landing on a blocked song — from a list that did
not gate it, a share link, an assistant — showed the cover, the title and a
play button that quietly refused, with one line of snackbar that was gone three
seconds later. `_BlockedNotice` in `screens/player_screen.dart` draws the cover
dimmed under a ⊘ and a row naming what is in the way, with the only button that
changes anything. It renders nothing when the song is not blocked, so the
player is unchanged for everybody else.

The ⊘ exists because dimming was already taken: `OfflineBlock` greys a song
that cannot stream right now with exactly the same `Opacity(0.4)`, so a blocked
song and a song waiting for a connection were the same picture — two problems
with completely different answers. Blocked now carries ⊘, offline carries a
crossed-out cloud, and both are drawn OUTSIDE the dimmed layer at full
strength, because a mark faded to 40% beside faded artwork is the thing nobody
could read. Unblocking
lifts everything holding that song (`allowAgain`), then plays it, because one
confirmation has to be enough — with an Undo in the snackbar, since unblocking
an ARTIST is a bigger change than the one row they tapped.

**An artist is matched per NAME, not per credit.** "Arijit Singh, Pritam" is two
artists, and blocking one must not depend on the other being there, so
`artistNames` splits the credit first — the same split the app shows artists
with.

**Lowercase is the whole of the matching.** No fuzzy matching, no aliases:
blocking "Honey Singh" does not block "Yo Yo Honey Singh". Guessing would
silently hide songs nobody chose to hide, which is the one failure a listener
cannot diagnose.

`load()` is **awaited** at startup, not fired and forgotten: `isBlocked` is read
synchronously from the playback path, so a queue built before it returned would
happily play something the listener had blocked. A store that cannot be read is
an EMPTY blocklist — erring toward playing something unwanted rather than toward
silence, because the opposite failure is a queue that skips every song it has.

The twin on the website is `lib/blocked.ts`, with the same rules and the same
tests (`test/blocklist_test.dart` ↔ `lib/blocked.test.mts`).

**Blocks follow the account now, and the sign of a timestamp is why.** They
used to be device-only: "never play this" held on one phone, not on the
website, and a new phone started hearing everything again. They ride in the
SAME account document as history and liked songs (`users/{uid}/data/songs`,
field `blocked`) — one read, one write — and merge by the same rule as a like:
every row carries a SIGNED timestamp, `+ms` blocked then, `−ms` unblocked
then, and the larger magnitude wins.

The sign is the whole design. A present/absent set merges as a union, so a
block made anywhere would stick forever and lifting it would be undone by the
next sync — the bug likes already had, fixed the same way. An unblock
therefore writes a TOMBSTONE (a negative row) rather than deleting: a deleted
row is one the next sync cannot tell from one this device never heard of, and
the account would hand the block straight back. Tombstones are capped at the
newest 300; blocks are never capped, because somebody who blocked four hundred
songs meant all four hundred.

On the website the live lists (`blockedSongs` / `blockedArtists`) are
unchanged and still what every matcher reads; `blockedLog` is the ledger
behind them, and the lists are derived from it so the two cannot drift. A
browser that blocked things before the ledger existed is migrated on the first
touch (`lib/blockedSync.ts`, `logFromLegacy`), at a timestamp any real
decision out-votes.

## One way to open a web page

`services/deep_link_service.dart` → `openLink(url)` is the only thing in the
app that opens a web address, and everything routes through it: a tapped
notification, a broadcast's "Open", an ad, the About screen's links, the
update fallback. Each of those used to call `launchUrl` itself and each got
the routing slightly differently.

It matters because Mehfil is a VERIFIED app-link handler for its own domain,
so asking Android to open one of our URLs launches US again — the two hand it
back and forth, ten intents a second, until the app is killed (measured on a
Redmi). `openWebsiteDownload()` did exactly that. So:

  * one of the three pages the app can actually show (`/about`, `/privacy`,
    `/terms`) → the in-app web view, which resolves nothing and cannot come
    back;
  * any other page of OURS (`/download` and everything that only exists on the
    website) → `openInBrowser`, which queries the browsers, picks the default
    and `setPackage`s the intent so our own handler never sees it;
  * somebody else's page → the browser, like every other app.

## Memory: why reels are asked for at phone size

v1.7.0 crashed on a Vivo V2576 (Android 16) with `OutOfMemoryError: Failed to
allocate … 15KB until OOM, target footprint 268435456` and a SIGABRT. The
256 MB is the app's JAVA heap, and 213 threads were alive 34 seconds after
launch — 24 of them MediaCodec threads. The first uploaded reel was 23 MB of
full-resolution video; the video player keeps what it is playing in that heap,
and swiping creates the next player before the last is gone.

Two changes: `android:largeHeap="true"` (the ceiling, roughly double), and
`reelMediaUrl` (`models/ad_config.dart`, twin `lib/adsConfig.ts`), which asks
Cloudinary for the same file at 720 px wide (images 1080) by inserting a
transformation after `/upload/`. Only a plain versioned URL is rewritten — one
that already carries a transformation was chosen by whoever wrote it and is
left exactly as given, as is any other host. Reel images also decode at no more
than 1080 px (`memCacheWidth`). Not verified on that phone: the cause is read
from the crash dump and the file sizes, not reproduced.

## Ads, and the switch that has to leave no trace

One Firestore document, `config/ads`, decides everything a listener can see:
which formats are on, which screens show them, every image, every link. There
is nothing about an ad in the code except the built-in house card, which is
what an admin sees before they have artwork. The website reads the same
document, so one change lands on both.

**The Spotlight feed is the one format with a tab of its own.** Every other
format meets the listener somewhere they went for something else, so all of
them are small, muted and easy to ignore. This one is the opposite: a
full-screen vertical feed (`screens/reels_screen.dart`), swiped like
Instagram, that the listener chooses to open — so a creative gets the whole
screen and may have sound once they ask for it. Each entry is an ordinary
`AdItem`: `kind` picks video or image, `url` is the file (Cloudinary or
anywhere https; a public Google Drive, Dropbox, OneDrive (1drv.ms / onedrive.live.com) or
GitHub blob share link is rewritten to the file itself by `safeMediaLink`, twin of the web's; public files only,
big videos can hit the host's quota, so Cloudinary stays the better home), the words and the link are the same fields every other
format uses.

Three rules it is built on, and the first two are what keep it from being
obnoxious: only the reel on screen plays (off-screen, off-tab and backgrounded
all stop it, and leaving rewinds it); the sound starts off, and turning it on
PAUSES the music, with the music given back on mute or on leaving — but only
if the feed is what stopped it. The third is that the TAB ONLY EXISTS when the
format is on and has at least one playable item, so with the switch off the
app is the three-tab app it has always been. Its name is configurable
(`reels.label`, default "Spotlight") because the feed is whatever the merchant
fills it with. The website twin is `components/Reels.tsx` at `/spotlight`,
linked from the footer only while the feed is on, and `noindex`.

- `models/ad_config.dart` — the whole brain, and pure: no Firebase, no widgets.
  The built-in creatives live here as `kHouseAdsById` and are themselves a
  choice: the document's `house` list says which ones an admin kept, parsed
  back into canonical order so a stored list can never reorder or inject.
  Keeping none is a real answer — a format with no creatives of its own then
  shows nothing, and `creativesFor` must not "helpfully" fall back.
  Parsing, the https-only link rule, the frequency caps, the audio-ad
  arithmetic. Twin of the website's `lib/adsConfig.ts`; change one, change the
  other.
- `services/ads_service.dart` — the listener, the device cache, the admin flag
  (`admin/{uid}`), the popup/audio-ad bookkeeping, and `MEHFIL_ADS_OVERRIDE`, a
  `--dart-define` used for testing that makes the app ignore the live document
  entirely. Nothing in a shipped build passes it.
- Every format carries `app` / `web` switches (both on by default), so one
  document runs a format on the phone, on the website, or both; the app reads
  `app` and the website reads `web`, in `creativesFor`.
- `widgets/ads.dart` — every format. An image or video whose text fields are
  filled draws those words over the picture under a scrim (`AdItem.overlay`,
  off for artwork that already carries its message), so an admin never has to
  choose between their own picture and the wording. **Each one returns `SizedBox.shrink()`
  when it has nothing to show**, so an app with ads off is the app exactly as it
  was: not a thinner gap, not an empty box with padding. `test/ads_widget_test.dart`
  asserts `Size.zero` at 320 / 390 / 768 / 1440, because a promise that
  something does nothing is the kind that rots quietly.
- `screens/ads_admin_screen.dart` — reachable from the account sheet, and only
  for an admin. The rules gate the write; the UI gate is just manners.

**The spots rotate.** `audio.items` is a LIST of creatives, each with its own
sound (`AdItem.clipUrl`) and its own card, and `audio.useBuiltin` keeps the
bundled `assets/audio/nirmaan_spot.m4a` in that rotation rather than instead of
it. `AdsConfig.audioCreatives` resolves the order (built-in first, then theirs,
with the old single `clipUrl` document folded in as one spot) and the service
walks it one per break, remembering where it got to in
`mehfil.ads.audio.ix.v1`. Keeping none is a real answer: no spot plays.

**Three repeat modes, three glyphs.** The media notification tints every action
icon to one colour, so a mode cannot be shown there the way the in-app button
shows it — and off and all shared `ic_repeat`, which left the button looking
identical whether repeat was on or off, with no way to tell from the shade what
pressing it would do. Off is now `ic_repeat_off`, the arrows struck through
(the strike is drawn as a wide diagonal cut out of the arrows with `evenOdd`
and a narrower one filled inside it, so the bar does not merge into the
arrowheads at notification size). The label names the mode that is ON —
"Repeat all", not "Repeat" — which is the half a screen reader gets, and what a
long press shows. `playbackState` also carries `repeatMode` and `shuffleMode`
now: Android Auto, Assistant and the lock screens that draw their own repeat
control read those, and with them unset every one of those surfaces showed
repeat as off whatever the app was doing.

**An ad is never a song.** Audio ads play on a second `AudioPlayer` inside
`MehfilAudioHandler`, so the queue, history, On Repeat, the song index and the
listening stats never see one. The notification is the exception that has to
know: while a spot is on air `_broadcastState` publishes the AD player's clock
and only play/pause (plus Skip once allowed), because reading the music engine
there published the finished song's position against the spot's length and the
lock-screen timeline froze. They are blocked during a jam, during the
first-run tour, in Theater, and offline. While one plays, seeking and next are
frozen and the transport shows `Ad · 0:12` with a Skip that appears after the
admin's delay.

**The reel sits above the mini player**, which is why `AdCornerReel` takes a
`bottomInset` from `MainShell` rather than guessing: an ad that covers the
pause button is worse than no ad.

## Conventions / gotchas

- Commit as `Saiyam Verma <vermasaiyam9@gmail.com>`, no co-author trailer, push
  to `main` on `Vermasaiyam/mehfil-app`.
- IDE diagnostics often go stale right after `flutter pub get` (imports flagged
  "doesn't exist"); trust `flutter analyze`, not the inline squiggles.
- `Ink` collides with a Flutter widget — the palette class is `AppInk`.
- **`just_audio`'s `play()` completes when playback STOPS, not when it starts.**
  Awaiting it inside a load path parks that path for the whole song: the
  `finally` that clears `_loading` never runs, and while `_loading` the
  broadcast deliberately reports position zero and a null duration — a
  notification and lock screen frozen at 0:00 for the entire song, and the
  microtask that skips a stream which dies mid-play stays disabled with it.
  Start playback with `unawaited(_player.play())`; the end of a song is
  detected by the `playbackEventStream` listener, never by that future.
- Video ids are filesystem-safe, so they're the cache filenames directly.
- **Reporting a bad song** — the player's More menu has "Report a problem"
  (`screens/report_sheet.dart`): four buttons, no free text, and everything else
  captured automatically (song + id, position, playing/video state, queue and
  list, connection, device, build, and `recentLog()` — the tail of `mlog`, which
  is the part that usually explains "it keeps stopping"). It writes the same
  Firestore `errors` document the website does. **Exactly once is enforced by
  the server**: the document id is derived from (issue, song, install, hour) in
  `ReportService.reportId`, and the rules allow `create` but forbid `update`, so
  a double tap or a retry is refused rather than duplicated. The id algorithm is
  byte-identical to the website's `reportId`.
- **Reporting a problem that is NOT about a song** — `showReportSheet(context,
  c, general: true)` drops the song the sheet was about and offers `appIssues`
  instead (something is broken, a sign-in or account problem, something looks
  wrong, something else). It is reached from **Settings → Report a problem**:
  until it existed the only way to tell us anything was to be playing something,
  because the reporter lived behind the player's "…". Everything else is
  unchanged — same collection, same once-per-hour id, same automatic context.
  The website's twin is `components/ReportProblem.tsx` with `general`.
- **Scheduled notifications need receivers in our own manifest.** Since
  flutter_local_notifications v16 the plugin declares only `POST_NOTIFICATIONS`
  and `VIBRATE`; `ScheduledNotificationReceiver`,
  `ScheduledNotificationBootReceiver` and `ActionBroadcastReceiver` are the
  app's job. Miss them and `zonedSchedule` still succeeds and the alarm still
  fires — the broadcast just resolves to nothing, so nothing is ever shown and
  nothing ever errors. `test/notification_receivers_test.dart` guards it.
  `show()` is unaffected, which is why the download/update/jam notifications
  worked throughout and only the scheduled ones were missing.

## Storage and data: what was cut and why
- Songs are fetched at 160 kbps (was 320 when the flag was on). Measured on one real track: 96=3.19 MB, 160=5.29 MB, 320=10.53 MB. Halves downloads and the cache.
- Auto audio cache has a 400 MB ceiling on top of the 300-file one; pinned downloads are never evicted.
- `UpdateService.sweepLeftovers()` runs at launch and deletes old update APKs and staged downloads; songs live in `mehfil_audio` and survive updates, so storage does not double.
- Reels load the lite rendition (`q_auto:low,w_480`) off wifi or on a poor network, show an offline state, time out after 25 s, and retry on tap or when the connection returns.
- Not device-tested: 160 kbps playback, the sweep, the OOM fix on the Vivo.

## Local shelves (region)
Home gets extra shelves for the listener's area: language charts from the IP's state (`services/region.dart` `localLanguages`) and artist shelves the backend chooses (`/api/region` → `themes`, built in the website's `lib/regionThemes.ts`, the single source). The app keeps no place table. Cached in prefs as `mehfil.region.v2`. New admin creatives are inserted at the top (latest first).

## Notifications: who gets a message
- Every install subscribes to topics that describe it (`all`, `p_app`, `u_member`/`u_guest`, and the place topics `/api/region` names); `PushService.syncTopics` keeps them right when the person signs in or out or moves. The admin chooses an audience (app/website, signed in/not, country/state/city); the server turns it into one FCM target.
- Publishing a reel can notify everyone (ticked by default in the admin; never from a test build with an override). A tap lands on the Spotlight tab: our own `/spotlight` link, or `mehfil://spotlight`, sets `tabRequest` which the shell takes.
- No limit on the number of reels or creatives; the only ceiling is Firestore's 1 MiB per document.

## Links: one rule, both hosts
`AppConfig.isOwnHost` covers every host the site answers on; a link to either is opened in the app, never bounced to a browser. A web link nothing can open gets an honest message instead of a search for the URL. Bare playlist ids and `/playlist/<id>` paths work as on the website. `?q=` is only honoured on `mehfil://` links.

## In-app update: verified before it is installed
`UpdateService` no longer installs whatever it just downloaded. `services/apk_probe.dart`
asks Android (MainActivity `apkInfo`, the PackageManager) what the file is: its package,
its versionCode and whether its signer matches the installed app. A prefetched or
downloaded APK older than the manifest's `versionCode` (GitHub serves a cached copy for a
while after a release) is deleted and fetched again once with a changed URL; a damaged
file or a different signing key stops with a plain message instead of a silent failed
install. A prefetched APK is only marked ready after it passes. 32-bit-only phones are
given `mehfil-arm32.apk` (the manifest names the 64-bit one). Audio: ad and reel videos
use `mixWithOthers`, so a video can never take audio focus from the song.

## December Recap nudge
`ReminderService.planRecapNudge` (called on open and resume from `main.dart`) schedules, ON THE
DEVICE, one 7:30pm notification in December `kRecapYear` and one gentle follow-up five days later
(`recapNudgeAt` / `recapFollowUpAt`, pure and tested). Only for someone whose Recap is ready (same
test as the Home card), planned once a year, never re-armed by later opens, and cancelled for good
the moment `RecapScreen` opens (`markRecapOpened`) from any route. Its own channel ("Your Recap") so it
can be muted alone; the tap carries payload `recap` and opens `/recap`. Never more than two.
Web has no equivalent schedule: the owner can send a broadcast from the admin with the `/recap` link.

## Play on another device
The full player's "Play on" button and the widget's speaker button open the phone's audio-output
picker (`OutputSwitcher.kt`: Android 14+ `MediaRouter2.showSystemOutputSwitcher`, else the Settings
media-output panel, else the volume panel / Bluetooth settings). The system does the routing. The
notification has no button of its own: Android 13+ puts an output chip on any media notification.

## Playback hand-offs
- Minimizing Theater keeps the video sounding until the audio engine's clock moves, then mutes it and
  catches the audio up to the video, so the song does not go silent for the seconds the audio track
  needs to reopen.
- `prewarm` marks a song with muxed streams but no audio as video-only, so its real play skips the
  audio ladder; a downloaded muxed file keeps such a song playable in the background queue.
- `rescueVideoOnlyInBackground` plays a video-only song's muxed sound when the app is backgrounded
  before Theater could show its video (the OS stops that video and nothing else would play).

## Start-up audio init retry
`AudioService.init` (main.dart `bootstrap`) goes through `_retryAudioInit`: up to 3 tries, 0.4 s / 0.8 s apart, on a
`PlatformException` only. Crashlytics 25 Dec (Pixel 8 Pro, Android 13): the plugin's native `configure` threw a null
`Intent.mAction` NPE and, with nothing catching it, the app never got past the splash. The report has no native frames, so
the cause is unconfirmed; a failure on all three tries is rethrown as before. Not reproduced on a device.
