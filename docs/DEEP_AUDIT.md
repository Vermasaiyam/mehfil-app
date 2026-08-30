# Deep audit — production edge cases (Aug 2026)

Five parallel read-only audits across the risky subsystems (playback/theater,
sync/merge, link parsing/import, UI/nav/scroll, offline/downloads/insights).
Every finding was re-verified against the code before acting. The common thread
in what reached production: **runtime/UX behaviours that pass `flutter analyze`,
`tsc`, and the tests** — gesture edges, async races, null/empty resolves,
context-after-await, sheet occlusion, and data-loss paths. Static checks and a
CI without a device can't see those.

Legend: ✅ fixed this pass · 📝 documented (deferred, with the recommended fix).

---

## Fixed this pass

### Sync (data-loss / staleness)
- ✅ **Likes & history only synced at 3am / sign-out.** `toggleLike` scheduled
  no sync, and both the debounced edit-sync and the on-background flush called
  only `pushEverything` (playlists+totals), never `pushSongs`/`pushDeviceStats`.
  A like made and never re-synced lagged up to a day, or was lost if data was
  cleared first. Now `toggleLike` schedules a push, the debounce pushes songs
  too, and backgrounding flushes songs + this device's listening. All are
  fingerprint-guarded no-ops when unchanged.
- ✅ **Device baseline "frozen once" was a read-then-write race.** Two devices
  first-pushing at the same instant both wrote the baseline; the smaller totals
  won and permanently undercounted the combined figure. Now a Firestore
  transaction.

### Playback / Theater
- ✅ **Fast double-Next stranded the video** on the intermediate song while the
  title showed the newest (the reload was dropped while a load was in flight).
  `_load` now reconciles to the current song when it finishes.
- ✅ **Repeat-One in Theater advanced** to the next track (the audio engine's
  repeat-one branch is skipped in video mode); the video now replays the song.
- ✅ **Repeat-All on a one-song queue** fell through to the next saved playlist
  instead of looping.
- ✅ **Next-song pre-warm skipped for JioSaavn/imported queues** (it sat behind a
  `videoId != null` gate; those play with a null videoId), so every skip paid
  the full resolve. Now runs for them too, deduped by index.
- ✅ **`_load` context/mounted guards** after each await (narrow crash window
  when leaving Theater mid-load).

### UI
- ✅ **Snackbars hidden behind open sheets.** Add-to-playlist and Jam confirmations/
  errors rendered behind the still-open sheet and were never seen — now shown as
  an inline note inside the sheet. Set-password closes the account sheet first
  (as Check-for-updates already did) before its snackbar.
- ✅ **Double-open sheets.** The queue row in Now Playing and the song "…" menu
  used raw `showModalBottomSheet`, so a double-tap stacked two — both now go
  through `openOnce`.

### Links / open
- ✅ **Import & video-id detection ran against the whole pasted string.** A search
  containing a service host ("best of gaana.com songs") was force-routed to
  `/api/import`; a non-YouTube `/embed/<11>` (vimeo) opened as a YouTube video.
  Now matched against the parsed **host**, anchored, YouTube-only for URL ids.
- ✅ **Albums (OLAK5…) had no backend fallback** — now fall back to the `/api/ytlist`
  page-scraper like the radio branch, instead of "may be private".
- ✅ **UL / LM** (uploads, Liked Music) join WL/LL as closed lists never opened.

### Insights
- ✅ **Recap card hid when a range chip narrowed.** The card gated on
  range-scoped `recapReady`, but the Recap is always all-time — "Today" (few
  distinct songs) hid an available Recap. Now gated on all-time readiness.
- ✅ **Empty-log RangeError landmine.** `favoriteHour`/`favoriteWeekday` index
  `hourly[0..23]`/`weekday[0..6]`, but the empty branch returned zero-length
  lists. Now filled with 24/7 zeros.

---

## Deferred (documented, with the fix)

These are real but either need a small refactor to fix *correctly* (a rushed
patch would risk worse behaviour) or are low-severity / by-design.

- 📝 **`removeListDownload` can delete bytes another list still needs** (MED).
  List-download pins and single-song "Save offline" both live in the shared
  `_pinned` set with **no per-owner attribution**, so removing a list can delete
  an individually-saved song or another list's auto-cached copy.
  *Fix:* reference-count pins per owner (a `Map<id, Set<listId/‘song’>>`), and
  only delete the file when the last owner is removed. Not patched here because
  a naive `keep`-set change could delete an explicit single-song save.
- 📝 **History/liked/Mixes never captured for imported songs** (MED). `SongEntry`
  is keyed by `videoId`, and JioSaavn/imported tracks play with a null videoId,
  so `record`/`toggleLike` no-op until (if ever) the song is matched to YouTube.
  *Fix:* give the song model a stable fallback key (e.g. `searchQuery`) shared by
  history, liked, Mixes, and sync — a cross-cutting change; verify web parity.
- 📝 **Bare / path-form playlist ids don't open** (MED). `music.youtube.com/
  browse/VLPL…`, `youtube.com/playlist/PL…`, and bare `OLAK5…`/`PL…` ids fall to
  text search — only `[?&]list=` is recognised. The web accepts a bare LIST_ID
  and a `/playlist//browse/` path segment. *Fix:* add a path/bare-id branch —
  **add app-side parse tests first** (see below).
- 📝 **An 11-char search term is opened as a video id** (MED). The single
  paste/search box funnels through `looksLikeLink`, so a query that happens to
  be 11 chars ("Heartlander") is opened then fails. Shape-indistinguishable from
  a real id; needs a UX decision (e.g. an explicit "open link" vs "search" hint)
  rather than a heuristic.
- 📝 **App has no parse unit tests** (the web's `lib/yt.ts`/`importParse.ts` are
  tested). The host-anchoring fixes above were verified by reading + `analyze`,
  not tests. *Fix:* extract the pure parse helpers and mirror the web's tests —
  do this **before** the bare/path-id work.
- 📝 **Account `songs` doc grows unbounded** (LOW). Every like-state, including
  "unlike" tombstones, is kept forever in one doc; a years-old account could
  approach Firestore's 1MB cap and the write throws silently. *Fix:* TTL old
  unlike-tombstones (drop after N months).
- 📝 **Later-joining device's pre-join history is omitted** from the combined
  total (LOW, by-design of the frozen-baseline model). A device that signs in
  later contributes only its post-join delta.
- 📝 **Controller holds a second `Resolver`** (LOW). Theater's `currentVideoUrl`
  uses a controller-owned Resolver separate from the handler's, so they don't
  share the rate-limit flag, and it isn't disposed. *Fix:* share one Resolver.
- 📝 **JioSaavn `downloadUrlTo` has no total timeout** (LOW). The outer 90s abort
  leaves a partial in the cache dir (orphan, re-downloaded next run, bounded —
  space waste, not corruption). *Fix:* add an overall ceiling like the YouTube
  `downloadTo` path already has.
- 📝 **Single `downloadSongOffline` not in a saved list is invisible in
  Downloads** (LOW). `offlineTracks` iterates only saved-list tracks. *Fix:*
  also surface pinned songs that aren't in any list.
- 📝 **`lyrics_sheet` calls `_fetch()` from `build()`** (LOW, latent). It begins
  with `setState` before its await; safe today only because the widget rarely
  rebuilds. *Fix:* move to `didChangeDependencies`/a listener.

## Pre-existing test failure (not a regression)
- `test/offline_banner_test.dart` (2 cases) fails on a clean checkout too:
  `OfflineBanner` reads `Provider<NetworkQualityService>` the test doesn't
  supply. It's a broken test setup, not app behaviour — worth fixing so the
  suite is green.

## Checked and confirmed SAFE (no change needed)
Like/unlike cross-device resolution (signed `likedAt`, larger-magnitude wins);
Firestore `undefined`-field guards; playAt stale-token discipline; the
delete-then-resync-then-relogin flow; download cancel/timeout not counting a
partial as cached; re-backup skipping already-cached; insights math on single/
empty/all-same-day logs; Mixes merging under one canonical key.
