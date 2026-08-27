# Future scope

Things intentionally deferred, with enough context to pick them up later.

## B — Serve the update APK from a fast CDN (not GitHub Releases)

**Status:** deferred. Option A (a direct streamed in-app download, replacing
Android's DownloadManager) is done and shipped — see
`lib/services/update_service.dart`.

**Why:** the in-app update download was slow even on fast connections. Two
causes: (1) Android's DownloadManager is throttled/deprioritised by the OS
(fixed by A), and (2) GitHub Releases assets are served via Fastly and can be
slow/throttled from some regions (notably India). A dedicated CDN close to the
users fixes (2) — usually the bigger real-world win.

**What to do:**
1. Pick a CDN/object store: Cloudflare R2 (+ public bucket or Worker), Vercel
   Blob, or Bunny.net. R2 has no egress fees and a global edge.
2. In the release workflow (`.github/workflows/release-apk.yml`, "Publish"
   step), after building the split APK, also upload `mehfil.apk` (and
   `mehfil-arm32.apk`) to the bucket at a stable path, e.g.
   `https://dl.mehfil.app/latest/mehfil.apk`.
3. Point the update manifest at the CDN: change `apkUrl` in the `latest.json`
   the workflow writes to the CDN URL. The app already downloads whatever
   `apkUrl` says (`update_service.dart`), so no app change is needed.
4. Keep the GitHub release as the archival/versioned copy and as a fallback —
   `_apkFallbackUrl` in `update_service.dart` can stay pointed at GitHub.

**Verification:** download the APK from the CDN URL on a phone on the target
network and compare wall-clock time to the current GitHub path.
