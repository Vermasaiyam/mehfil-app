# Device checks waiting for a phone or an emulator

Things the analyzer and the unit tests cannot answer, because they are a
launcher's behaviour or a tap. Tick one off by deleting it and saying in the
commit what the device did.

Nothing here is known to be broken — it is unverified, which is not the same
thing.

## Adding a widget from Settings (`f99da28`)

`Settings → Home screen widgets`, on Android.

1. Open the screen. Each card draws the widget it offers.
2. Tap **Add to home screen**.
   - A launcher that supports pinning raises its own "Add widget?" prompt, and
     the snackbar says to look for it. **It does not say the widget was added**
     — the platform never tells us whether the prompt was accepted, so neither
     do we.
   - A launcher that does not support pinning must leave the button
     **disabled**, with the drawer directions shown instead. That is a pass. A
     button that can be tapped and does nothing is the failure this check is
     looking for.
3. Accept the prompt and confirm the widget lands on the home screen and shows
   the right thing.

Worth running on more than one launcher if there is a spare minute: pinning is
API 26+ and optional, and the stock emulator launcher is not what most people
have.

## Blocking a song or an artist (`3986879`)

1. Play something. Open a song's **…** menu → **Never play this song**.
   - Playback moves to the next allowed song.
   - The snackbar's **Undo** puts it back.
2. Block an artist from the same menu on a song with two or more credits
   ("Arijit Singh, Pritam"). Only the one chosen goes.
3. `Settings → Blocked songs & artists` lists both, by title and name rather
   than by id. **Unblock** on a row restores it; **Unblock everything** empties
   the list.
4. Force-stop and reopen the app: the lists survive, and a blocked song is
   still skipped on the first queue built after launch (`load()` is awaited at
   startup for exactly this).
5. Block every song in a short playlist and press play: it stops with the line
   saying everything here is blocked, rather than spinning through the queue.

## Why these are not automated

Both are the launcher's side of a platform call, or a sequence of taps across
three screens. `test/blocklist_test.dart` covers the rules the blocklist
applies; `_playableNow` is where playback consults them. Neither test can press
a button on a home screen.
