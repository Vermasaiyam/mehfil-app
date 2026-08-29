# Link handling — deep sanity audit

Written for planning **1.2.1**. Maps every URL shape a listener might paste into
"Paste a link, or search" against what the **app** (`player_controller.dart`
parsing) and the **web** (`lib/yt.ts`, `lib/importParse.ts`) actually accept
today, so the two stay in step and nothing silently falls through to a text
search.

The golden rule: a link we *recognise* must OPEN (or give a clear message) —
never be searched for as if the URL were a song title ("Nothing found").

Legend: ✅ handled · ⚠️ partial · ❌ missing (falls through to search / error).

---

## 1. YouTube (played directly — no import backend)

| URL shape | Example | App | Web |
|---|---|---|---|
| `watch?v=` | `youtube.com/watch?v=VIDEOID` | ✅ | ✅ |
| Short host | `youtu.be/VIDEOID` | ✅ | ✅ |
| `/shorts/` | `youtube.com/shorts/VIDEOID` | ✅ | ✅ |
| `/embed/` | `youtube.com/embed/VIDEOID` | ✅ *(1.2.0)* | ✅ |
| `/v/` (old embed) | `youtube.com/v/VIDEOID` | ✅ *(1.2.0)* | ✅ |
| `/live/` (premiere) | `youtube.com/live/VIDEOID` | ✅ *(1.2.0)* | ✅ |
| Bare 11-char id | `VIDEOID` | ✅ | ✅ |
| Playlist query | `…?list=PL…` / `OLAK5uy_…` (album) | ✅ | ✅ |
| `VL`-prefixed list | `music.youtube.com/playlist?list=VLPL…` | ✅ *(1.2.0)* | ✅ |
| Seeded mix | `…&list=RDMM<seed>` / `RD<seed>` | ✅ | ✅ |
| **Curated radio** | `…?list=RDCLAK5uy_…` (no seed) | ✅ *(1.2.0)* | ⚠️ shows an error (no embed-free way to read it) |
| `music.`/`m.` hosts | `music.youtube.com/watch?v=` | ✅ | ✅ |
| Private lists | `WL` / `LL` / `LM` / `UL` | ✅ rejected cleanly | ✅ rejected cleanly |

**Fixed in 1.2.0** (app was well behind web): `/embed/ /v/ /live/` path ids,
`VL` prefix strip, and curated `RDCLAK5…` radios now enumerate as a playlist
instead of being searched.

**Note on curated radios:** the app enumerates them via `youtube_explode`; the
web has no embed-free reader, so it still shows a "personalised radio" message.
If a given `RD…` id has no fixed track list, both say so — that is a real
YouTube limitation (no seed video), not a bug.

### YouTube — still open for 1.2.1
- **Nothing critical.** Channel / search-result / `/feed/` URLs are correctly
  rejected (nothing playable in them).

---

## 2. Import services (Spotify / Apple / JioSaavn / Gaana / Deezer)

These are read by the **web import route** (`app/api/import` → `lib/importList`,
`lib/importParse`). The app sends the raw URL to that same backend, so **a host
must be recognised in BOTH** `player_controller._isImportLink` (app) **and**
`parseSource` (web) for it to work end-to-end.

| Service | Canonical shapes handled | App detects | Web parses |
|---|---|---|---|
| Spotify | `open.spotify.com/{playlist,album,track}/<id>`, `/embed/…`, `/intl-xx/…`, `spotify:…:` URI | ✅ | ✅ |
| Apple | `music.apple.com/<store>/{playlist,album,song}/…`, `?i=<song>`, `embed./beta./geo.` hosts, **`itunes.apple.com`** | ✅ *(1.2.0)* | ✅ *(1.2.0)* |
| JioSaavn | `jiosaavn.com/{song,album,featured,playlist}/…`, `/s/…`, `m.` host | ✅ | ✅ |
| Gaana | `gaana.com/{song,album,playlist}/<seokey>`, `m.` host | ✅ | ✅ |
| Deezer | `deezer.com[/<lang>]/{playlist,album,track}/<id>` | ✅ | ✅ |

**Fixed in 1.2.0:** Apple `itunes.apple.com` (legacy) + `geo.music.apple.com`
(storefront redirect) — same path shape, so they parse and import.

### Import — the 1.2.1 backlog (need backend work)

All of the below are **short links / redirects**: the pasted URL is an opaque
short code, not an id, so `parseSource` (which is pure, no network) cannot read
them. They need the **import reader to follow the redirect** to the canonical
URL first, then parse that.

| Item | Example | Why it needs 1.2.1 |
|---|---|---|
| Spotify short | `spotify.link/AbCdEf` | Opaque code → must resolve redirect |
| Deezer short (new) | `link.deezer.com/s/xxxx` | Deezer's current share format; redirect |
| Deezer short (old) | `dzr.page.link/…`, `deezer.page.link/…` | Firebase Dynamic Link; redirect |
| JioSaavn old host | `saavn.com/…` | Redirects to jiosaavn.com; verify token shape |

**Implementation sketch for 1.2.1 (one place — the web import route):**
1. In the import reader (server side), if the host is one of the short-link
   hosts above, do a **single `fetch(url, { redirect: 'manual' })`** (or read
   `Location`) to get the canonical URL. **SSRF guard:** only accept a redirect
   target whose host is already on our allow-list (spotify.com / apple.com /
   deezer.com / jiosaavn.com / gaana.com) — never fetch an arbitrary target.
2. Feed the resolved URL back through `parseSource`.
3. App needs **no change** beyond adding the short-link hosts to
   `_isImportLink` so it forwards them to the backend (the backend does the
   resolving). Keep the two host lists identical.
4. Add `parseSource`/reader tests for each short host (mock the redirect).

Cost: ~1 network round-trip per short link (only on paste, not playback). Low.

### Explicitly out of scope (documented "not supported")
`music.amazon.*`, `soundcloud.com`, `tidal.com`, `wynk.in` — they don't expose a
readable track list. The web already shows a helpful "can't open … yet" message
(`lib/yt.ts explainBadLink`); the app should mirror that copy (minor).

---

## 3. Cross-cutting

- **Mehfil self-links** (`?im=`, `?sp=`, `?v=`, `?list=`) are unwrapped before
  parsing on both platforms (`_unwrapSelfLink` / `unwrapSelfLink`). ✅
- **App has no host validation** on YouTube path/query regexes (matches `v=`,
  `/embed/…` anywhere in the string), unlike the web which anchors to YouTube
  hosts. Low risk (a search term rarely looks like `/embed/<11 chars>`), but a
  **1.2.1 hardening** could anchor them.
- **App parsing has no unit tests.** The regexes were verified by mirroring the
  web's tested `lib/yt.ts` + `lib/importParse.ts`. A small **1.2.1** win: extract
  the pure parse helpers and add a `test/link_parse_test.dart` mirroring
  `lib/parse.test.mts` / `lib/import.test.mts`.

---

## Summary — what shipped in 1.2.0 vs planned for 1.2.1

**Done (1.2.0):**
- App: `/embed/ /v/ /live/` YouTube video ids, `VL` list-id strip, curated
  `RDCLAK5…` radios open instead of searching.
- App + web: Apple `itunes.apple.com` / `geo.music.apple.com` legacy hosts.

**Plan for 1.2.1:**
- Short-link resolution (spotify.link, link.deezer.com, dzr/deezer.page.link,
  saavn.com) via SSRF-guarded redirect-follow in the web import reader.
- Mirror the web's "service not supported yet" copy into the app.
- Optional hardening: anchor the app's YouTube regexes to YouTube hosts; add
  app-side parse unit tests.
