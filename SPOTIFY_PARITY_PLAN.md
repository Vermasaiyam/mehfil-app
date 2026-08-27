# Mehfil → Spotify layout parity (app)

Goal: make the app feel ~80% like Spotify — same places for the same buttons, so
someone switching from Spotify already knows where everything is. **Pure UI/layout
repositioning. No feature is added or removed; every existing action stays reachable.**

Ground truth: the shell is already Spotify-shaped — 3 bottom tabs (Home / Search /
Library), a docked mini bar, and a full player with Spotify's exact transport order
(shuffle · prev · play · next · repeat). So this is repositioning, not a rebuild.

One screen per commit, in this order (worst pain first, most iconic second):

---

## 1. Sign-in & identity  ← do first (you flagged it)

**Now:** identity hides behind a small person icon sitting among two other gold icons
(text-size, queue) top-**right** of Home → `AccountSheet` → scroll past stats → a button
*"Sign in — carry your library between devices"* → `AuthSheet` with a paragraph of copy.
Two paragraphs of explanation total before you can tap Google.

**Spotify:** a round **profile avatar top-left** of Home is *the* identity entry. The
sign-in screen is almost wordless: logo, **Continue with Google**, **Continue with
email**, one tiny legal line.

**Changes**
- Home header: move identity to a **round avatar at the top-left**, before the title —
  Google photo (or a letter monogram) when signed in, a generic person-circle when a
  guest. Tapping it opens `AccountSheet` exactly as today. (The text-size + queue icons
  stay on the right.)
- `AuthSheet`: cut the paragraph to **one short line** ("Your library follows you
  everywhere."). Google button stays first — it already is.
- `AccountSheet`: shorten the sign-in button to **"Log in"** and lift it above the stats
  card so a guest sees it immediately instead of scrolling to it.
- No change to any auth logic (`AuthService`, Google, email/password, set-password).

---

## 2. Full player  ← most iconic screen

**Now**
```
 ⌄     NOW PLAYING · List · 3/12      ⇄  ☰queue
              [  big artwork  ]
              Title (centered)
              ARTIST (centered)
       ───────●──────────  1:12   3:40
        🔀   ⏮    ( ▶ )   ⏭   🔁
        volume ──────●──────
   [ ❤Like  Add  Lyrics  Video  Speed  Save  Share ]   ← 7-icon strip
```
**Spotify**
```
 ⌄     PLAYING FROM PLAYLIST · List        ⋯
              [  big artwork  ]
 Title (left)                          ❤
 ARTIST (left)
       ───────●──────────  1:12   3:40
        🔀   ⏮    ( ▶ )   ⏭   🔁
                          ☰queue   video
```

**Changes**
- **Top row:** replace the two right icons (swap-playlist ⇄ + queue ☰) with a single
  **"⋯" overflow menu**. Keep ⌄ and the centered context label.
- **Move ❤ Like up onto the title row** (right side), and **left-align** the title/artist —
  Spotify's single most recognizable arrangement.
- **Remove the 7-icon glass strip.** Its actions move into the ⋯ menu: *Change playlist*
  (the old ⇄), *Add to playlist*, *Lyrics*, *Watch video*, *Playback speed*, *Save*,
  *Share*. Nothing is lost — same callbacks, one menu instead of a strip.
- Below the transport, a **slim quick-row**: **queue** + **video** (the two things you reach
  for mid-song). Keep the **volume slider** above it (Spotify phone hides it, but removing
  it would drop a real control — it stays).

---

## 3. Home

**Now:** title `महफ़िल` + 3 gold icons → clock → greeting → pinned paste bar → quote →
`On Repeat` → carousels → saved-playlist cards → stations.

**Spotify:** avatar + greeting → filter chips → a **2-column grid of recent tiles** → then
horizontal shelves.

**Changes (light — Home is already close)**
- Header gets the **avatar** (from screen 1) and keeps the greeting/clock.
- Add a **2-column "Jump back in" grid** of your recent playlists at the top of the scroll
  (Spotify's "shortcuts"), built from the same `savedLists` — the existing vertical
  `_SavedPlaylists` cards stay below for the expand-in-place song view.
- **Keep the paste bar.** It is Mehfil's core feature and has no Spotify equivalent — this
  is the deliberate 20% that stays different. It stays pinned where it is.

---

## 4. Search

**Now:** "Search" title → pinned search bar → "Your songs" carousels → recently played.

**Spotify:** search field → **"Browse all"** heading → grid of colorful category cards.

**Change**
- Under the search bar, surface the console-set **Stations as a "Browse all" tile grid**
  (2 columns, colored cards) — reusing existing `StationsService` data, no new backend.
  The "your songs" carousels stay below it. If no stations are configured, the grid simply
  doesn't render (as stations do today).

---

## 5. Library  ← already ~90% there

**Now:** "Library" + Jam/Sync → **TabBar** (Playlists / Liked / History) → cover-art rows
with a "…" menu (pin/rename/remove). Genuinely close already.

**Change**
- Swap the underlined **TabBar for Spotify-style pill filter chips** (Playlists · Liked ·
  History). Same three views, same rows, same menus — just the chip affordance Spotify
  users expect. Jam/Sync stay.

---

---

# Part 2 — the remaining surfaces

Same rule throughout: reposition to Spotify's placement; where Mehfil has something Spotify
doesn't, keep it but style it into the same scheme. No behavior changes.

## 6. Liked Songs
**Spotify:** a first-class playlist with a **purple→blue gradient header**, big cover, title
"Liked Songs", count, a large green **Play/Shuffle** button, then the song list.
**Change:** give `LikedSongsBody` that **gradient detail header** (gold→ink to match our
theme) with a **Play all** button on top of the existing liked-song list rows. Rows keep the
"…" menu. Pure presentation.

## 7. History (Recently played)
**Spotify:** a plain "Recently played" list, most-recent first, cover + title + artist rows.
**Change:** `HistoryBody` already is a list — align row spacing/typography to the standard
song row and add the section title "Recently played". Minimal.

## 8. Queue
**Spotify:** a "Queue" screen with **Now playing** pinned at top, then **Next up**, rows
drag-reorderable, a Clear button.
**Change:** `QueueSheet` header → **"Now playing" / "Next up"** section labels; keep the
existing reorder + add/merge. Just the two labels and header styling.

## 9. Video (Theater) — *Mehfil-only, reposition in-theme*
Spotify has no full video player. Keep the YouTube-style full-bleed theater with
hover/tap controls; make its top bar (back ⌄ + title + speed) match the player's chrome so
it reads as the same app. Reached from the player's ⋯ → "Watch video".

## 10. Playback speed — *podcast-only in Spotify*
Keep `SpeedSheet` as a bottom sheet (Spotify shows speed as a sheet too). Reached from the
player's ⋯ → "Playback speed" and from the theater. Style the chips to match Library's
filter chips so all pill controls look alike.

## 11. Download / Save offline
**Spotify:** a **download toggle** per playlist — a down-arrow that fills **green** when
done. Mehfil already does this (`_OfflineButton`: Save offline → Saving n/m → green
Downloaded). Keep as-is; just align the idle icon to Spotify's outline down-arrow and keep
the green done-state. "Export" (share files) is Mehfil-only — keep, smaller/secondary.

## 12. Jam — *Spotify HAS this*
**Spotify:** a "Jam" sheet — host at top, participant avatars, a big **share-link/scan**
control, "Everyone can add to the queue". Mehfil's `JamSheet` is the same idea.
**Change:** restyle to Spotify's jam sheet shape — code/link prominent at top, participants
listed, one primary share action. Same `JamService` logic.

## 13. About / Settings / Tour  (the "You" area)
**Spotify:** a gear **Settings** list; About lives inside it; onboarding is a few minimal
slides.
**Change:**
- Fold **About** and **text-size (`SettingsSheet`)** under one **Settings** entry in
  `AccountSheet`, list-row styled (Spotify's settings rows). About stays a pushed screen.
- **Tour:** keep the coach-mark tour but restyle its cards to the sheet scheme (rounded
  dark card, gold accent) so it matches. Same steps/targets.
- Insights / Recap already read as their own screens — leave, they have no Spotify analog
  and are self-consistent.

## 14. App bars / chrome (global)
Standardize every screen's top bar to one shape: **left action (⌄ back or avatar) · centered
or left title · right actions**. Section headings use one style (small, letter-spaced,
`Cream.c400`). Pill/chip controls (library filters, speed) share one look. This falls out of
the per-screen commits — no separate pass.

---

## Commit order
1. `ui(auth): avatar entry point + trim sign-in copy`
2. `ui(player): like on title row, ⋯ overflow menu, Spotify layout`
3. `ui(library): filter chips instead of tabs`
4. `ui(liked): gradient detail header + play-all`
5. `ui(home): recent-tiles grid + avatar header`
6. `ui(search): stations as a Browse-all grid`
7. `ui(queue): Now-playing / Next-up sections`
8. `ui(jam): Spotify jam-sheet shape`
9. `ui(chrome): unify theater/speed/settings/tour styling`

Each is self-contained and reversible. Web parity can follow the same map afterward if you
want it — this plan is app-only.
