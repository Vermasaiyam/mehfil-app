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

4. **Read the preview plates themselves, on a phone, not a wide window.** The
   playlists plate used to clip its third row: the drawing needed 119 of height
   inside a plate that gave it 94, and a fixed height does not complain, it
   cuts. The plate is a MINIMUM height now, so what to look for is a card that
   grew rather than a row sliced in half.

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

0. **A blocked row and an unavailable one do not read the same.** Turn off the
   network, find a song that was never cached, and put it beside a blocked one:
   one carries ⊘, the other a crossed-out cloud, and both are legible over
   their own artwork at a glance rather than on inspection.

1. The **notification's own play button**, tapped in the shade. The media-button
   path was proven; the notification action is a different Android surface,
   though it reaches the same `play()`.
2. **Android Auto**, if a head unit is ever to hand.
3. Let a queue run to its end and roll into a recommended list, with one song in
   it blocked: the blocked one never comes back round.
4. Open a **share link** to a blocked song, and ask the assistant to play it by
   name. Both should refuse — it is the only song in that queue, so the app
   stops and says everything here is blocked.

## Reviews & reports, from the phone (admin only)

`Account → Reviews & reports`, signed in as an admin. The rules this needs
(`feedback` update/delete, `errors` delete) were published on 19 Nov; before
that every button here failed with permission-denied, so a failure now is a
real one.

1. Both lists load and say plainly when they are empty — an admin screen that
   shows nothing on an empty collection and nothing on a failed read is a
   screen that cannot be trusted either way.
2. **Hide** a review, leave the screen, come back: it is still hidden, marked
   as hidden, and **Unhide** puts it back.
3. **Delete** a review and a report. Both ask first. Both are gone after a
   reload, not just from the list in front of you.
4. **Copy** one report, and **Copy all**. Paste somewhere and read it: a song
   report carries the song, an app report carries no song, and a crash carries
   its trace. This is the whole point of the screen — the text has to be
   usable in a message to somebody.
5. Try to EDIT a review. There is no way to, and there must not be: the rules
   refuse any update that touches anything but `hidden`, so the only honest
   outcomes are hidden or gone.

## A notification that behaves like every other app's

1. With Mehfil **in front**, send a broadcast. It must appear in the
   notification bar with sound, like any other app's — not only as a card
   inside the app. Android never draws an FCM notification for an app that is
   in the foreground, which is why the app draws this one itself.
2. With Mehfil in the **background**, send another. Exactly ONE notification —
   if the same message is drawn twice, the foreground path is running when it
   should not be.
3. A broadcast carrying **our own link** opens inside the app, on the thing it
   points at.
4. A broadcast carrying **someone else's link** opens the real browser, with
   its address bar and their sign-ins — not a web view with no way out. This is
   the one that cannot be checked on a desktop: link handling is the launcher's
   and the browser's decision, not ours.
5. A broadcast carrying **our own host but a web-only page** —
   `https://mehfilmusic.vercel.app/download` — also opens the real browser, and
   does NOT bounce back into the app. The bounce is the failure to watch for:
   we are the verified handler for that domain, so a wrong implementation
   relaunches the app in a loop. `/about` and `/privacy` must still open
   inside.
6. The **daily hellos reach the Notifications screen**. Wait until past 9am or
   8pm (or set the phone's clock forward), open the app, and the bell holds the
   hello that fired, timed when it fired rather than when the app opened —
   once, however many times the app is reopened.

## A blocked song cannot look ordinary anywhere

1. Search for a blocked song by name. The **From your library** rows at the top
   must grey it with a ⊘ exactly like the catalogue rows beneath — this was the
   one list that did not.
2. Reach the player with a blocked song some other way (a share link, or the
   assistant). The cover is dimmed under a ⊘ and a row says what is in the way:
   the song, or the artist by name. **Unblock** there plays it.
3. **Video.** Open a song in the Theater, then block it from the player's
   menu: the video stops and the screen closes. Then block a song FIRST and
   open it in the Theater: it must not start. Both were a real hole — every
   guard was on the audio engine, so the picture played on.
4. Block the song that is playing, from the player's own menu. Playback leaves
   it within the second, and the notice appears on whatever it moves to only if
   that is blocked too.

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
