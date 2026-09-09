# Setup & release — everything you do by hand

The code is done; these are the one-time human steps. Nothing here is urgent for
development (`flutter run` works without any of it) — it's for cutting a signed
APK people can download.

## 0. Accounts — connect Firebase (once)

Sign-in, the library following a person between the website and the app, listening
stats, feedback and curated stations all run on **the same Firebase project the
website already uses**. That shared project is the whole point: a playlist saved
on the website shows up in the app, and the other way round.

Until this is done the app still runs perfectly — it just stays guest-only and
local-only (no sign-in, no cross-device library). Nothing below is required to
ship the APK; it's required to turn accounts *on*.

1. **Add an Android app to the website's Firebase project.** Firebase console →
   the existing Mehfil project → Project settings → *Your apps* → Add app →
   Android. Use this exact package name:
   ```
   ai.mehfil.mehfil_app
   ```
2. **Download `google-services.json`** and put it at `android/app/google-services.json`.
   Commit it — it isn't a secret (it ships inside every APK anyway; access is
   protected by the Firestore rules and the SHA restriction below), and the
   release pipeline needs it in the repo to build a Firebase-enabled APK. Without
   the file the build still succeeds — as a guest-only app.
3. **Turn on the sign-in methods.** Console → Authentication → Sign-in method →
   enable **Google** and **Email/Password**.
4. **Register the app's signing fingerprints** (Google Sign-In refuses to work
   without them). Console → Project settings → your Android app → *Add
   fingerprint*, and add the SHA-1 (and SHA-256) of both keystores:
   ```bash
   # debug key — for `flutter run` on your own phone
   keytool -list -v -alias androiddebugkey -keystore ~/.android/debug.keystore \
     -storepass android -keypass android | grep -E 'SHA1|SHA256'

   # release key — for the downloadable APK (the keystore from step 1 below)
   keytool -list -v -alias upload -keystore upload-keystore.jks | grep -E 'SHA1|SHA256'
   ```
5. **Firestore rules.** The website already deploys rules that cover the app too
   (`users/{uid}`, `feedback`, `stations`, `admin`) — nothing to change. If they
   aren't live yet, paste the website repo's `firestore.rules` into console →
   Firestore → Rules → Publish.
6. **(Optional) iOS.** Add an iOS app (bundle id from `ios/Runner`), download
   `GoogleService-Info.plist` into `ios/Runner/`, and add it in Xcode.

7. **Crash reports (free).** Console → **Crashlytics** → *Get started* for the
   Android app. That's the whole setup: every release build already reports
   uncaught Dart errors and native crashes there (with device, OS and stack),
   within a few minutes of the app reopening after the crash. Debug builds stay
   out. Open the dashboard whenever a tester says "it crashed".

That's it — rebuild and the person icon in the app signs in, the library syncs
both ways, and stats/feedback/stations light up. Curated stations are rows you
add in console → Firestore → `stations` collection (`list`, `title`, `subtitle`,
`order`); they appear on the home screen with no release.

## 1. Make a signing key (once, ~2 minutes)

An Android release APK must be signed with a key that never changes (or updates
won't install over old ones). Create it once and keep it safe:

```bash
keytool -genkey -v -keystore upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

It asks for a password and a few details. **Keep `upload-keystore.jks` and the
passwords somewhere safe and private — losing them means you can never update the
app.** Do not commit them (they're already git-ignored).

## 2. Give the key to GitHub Actions (once)

The release pipeline builds and signs the APK in the cloud, so it needs the key
as repository secrets. In **github.com/Vermasaiyam/mehfil-app → Settings →
Secrets and variables → Actions → New repository secret**, add four:

| Secret name | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | run `base64 -i upload-keystore.jks \| pbcopy` and paste |
| `ANDROID_KEYSTORE_PASSWORD` | the store password you chose |
| `ANDROID_KEY_PASSWORD` | the key password you chose (often the same) |
| `ANDROID_KEY_ALIAS` | `upload` |

## 3. Cut a release (each time you want a new APK)

Either:

- **Tag it** — bump `version:` in `pubspec.yaml`, then:
  ```bash
  git tag v1.0.0 && git push origin v1.0.0
  ```
- **Or click it** — GitHub → Actions → "Release APK" → Run workflow.

Either way, in ~5 minutes a **Release** appears at
`github.com/Vermasaiyam/mehfil-app/releases` with the APK attached. The download
link the website uses is always:

```
https://github.com/Vermasaiyam/mehfil-app/releases/latest/download/mehfil.apk
```

## 4. Point the website at it (once)

In the **website's** Vercel project (the `player` repo), add an env var:

```
NEXT_PUBLIC_APK_URL = https://github.com/Vermasaiyam/mehfil-app/releases/latest/download/mehfil.apk
```

Redeploy. A "Get the app" download button appears on the site. (Until it's set,
the button simply stays hidden — nothing breaks.)

## 5. Replace the logo (optional)

The launcher icon is generated from `assets/images/logo.png` (full tile) and
`assets/images/logo_foreground.png` (transparent mark for the adaptive icon and
splash), currently a generated mark matching the website. To use different
artwork, drop in square PNGs (1024×1024) and run:

```bash
dart run flutter_launcher_icons
dart run flutter_native_splash:create
```

## iOS notes

Building an iOS `.ipa` needs an Apple Developer account and a Mac, and it can't
be side-loaded as freely as an Android APK — Apple has no equivalent of "install
from a link" for the general public. The Android APK is the practical
distribution path; iOS is best kept for personal installs via Xcode/TestFlight.
The audio background mode is already configured (`UIBackgroundModes: audio`).
