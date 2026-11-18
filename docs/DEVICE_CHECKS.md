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

Answered on a Redmi (klein_in) against the 22:40 build on 18 Nov; what is left
here is what that walk did NOT cover.

1. The snackbar's **Undo** after blocking a song, and after blocking an artist.
2. `Settings → Blocked songs & artists` → **Unblock everything** empties the
   list. (A single row's **Unblock** was exercised through the dialog instead.)

## A block has no way round it — what is still unanswered

The 18 Nov walk answered: blocked rows dim in a home shelf and on an artist's
page; tapping one asks first and **Keep it blocked** leaves it alone; a song by
a blocked artist dims on every credit he shares and the prompt names HIM, not
the song; blocking an artist from ANOTHER song's menu moved playback off the
song that was playing within the same second; the mini-bar play button and the
media-button transport (headset / Bluetooth / lock screen) both refused a
blocked song; **Unblock and play** lifted it and played it. The engine's own
line, twice, was `playAt(0) refused — blocked, and nothing here can play`.

What a phone still has to answer:

1. The **notification's own play button**, tapped in the shade. The media-button
   path was proven; the notification action is a different Android surface,
   though it reaches the same `play()`.
2. **Android Auto**, if a head unit is ever to hand.
3. Let a queue run to its end and roll into a recommended list, with one song in
   it blocked: the blocked one never comes back round.
4. Open a **share link** to a blocked song, and ask the assistant to play it by
   name. Both should refuse — it is the only song in that queue, so the app
   stops and says everything here is blocked.

## Why these are not automated

These are the launcher's side of a platform call, or a sequence of taps across
three screens. `test/blocklist_test.dart` covers the rules the blocklist
applies; `_playableNow` and `playAt` are where playback consults them. No test
can press a button on a home screen.

The guards themselves have no unit test: they live on `MehfilAudioHandler`,
which needs the audio platform to construct. A phone is their test, and a phone
is what caught both of the bugs they exist for — Liked Songs playing a blocked
song, and an artist blocked from a search row leaving their song playing.

The RULE those guards consult IS testable and tested:
`MehfilAudioHandler.playableNow` is static for that reason, and
`test/blocklist_test.dart` holds it to every spelling of a shared credit
(`,` `&` `;` ` x ` `feat.` `ft.`, in any case). What stays a device question is
the transports — a notification action, a lock screen, Android Auto — which
call `play()` directly, nowhere near a list anyone can see.
