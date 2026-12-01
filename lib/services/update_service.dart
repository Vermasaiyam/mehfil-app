import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'deep_link_service.dart' show openLink;
import 'firebase_service.dart';
import 'apk_probe.dart';
import 'reminder_service.dart';

import '../config.dart';
import '../models/update_policy.dart';

/// IN-APP UPDATE for the sideloaded APK.
///
/// The app is built by hand and published to the public `mehfil-releases` repo
/// (see .github/workflows/release-apk.yml). There is no Play Store to nudge
/// people, so the app nudges itself: on launch it reads a tiny manifest
/// published alongside the APK and compares it to the installed build —
///   • a newer build available  → an OPTIONAL "Update" banner
///   • ignored for long enough  → a FORCED, blocking update (the app is not
///     usable until it is updated)
///
/// HOW LONG IS ONLY EVER COUNTED IN LAUNCHES, never in builds behind. There used
/// to be a second rule: the manifest carried a `minVersionCode` and anyone more
/// than a few builds behind was gated at once, whatever the update actually
/// contained. Because every CI build reuses the pubspec version name and only
/// moves the build number, that rule — not this one — was what fired in
/// practice, so a routine build could lock someone out of their music. It is
/// gone; the size of the version-NAME jump now decides, and it always gives the
/// listener some launches first.
///
/// The manifest (`latest.json`, a release asset on the rolling `latest`
/// release) carries `versionCode` (the newest), `versionName`, `apkUrl` and
/// optional release `notes`. `versionCode` is the CI run number,
/// which is exactly the Android versionCode the APK was built with, so comparing
/// it to the installed build number is a clean monotonic check.
///
/// FAILS OPEN by design: any error — offline, blocked, malformed — leaves the
/// app fully usable. Only a SUCCESSFUL read of a too-old build ever blocks, so a
/// network hiccup can never brick the app.
enum UpdateStatus { none, optional, forced }

class UpdateInfo {
  const UpdateInfo({
    required this.status,
    required this.versionName,
    required this.apkUrl,
    required this.notes,
  });
  final UpdateStatus status;
  final String versionName;
  final String apkUrl;
  final String notes;
}

class UpdateService extends ChangeNotifier {
  /// The rolling `latest` release always serves these fixed names (the workflow
  /// re-uploads them each build), so the URLs never change.
  static const _base =
      'https://github.com/Vermasaiyam/mehfil-releases/releases/latest/download';
  static const _manifestUrl = '$_base/latest.json';
  static const _apkFallbackUrl = '$_base/mehfil.apk';

  UpdateInfo? _info;
  UpdateInfo? get info => _info;

  bool _optionalShown = false;
  // The version the optional banner was last shown for. When a re-check (e.g. on
  // resume) finds a DIFFERENT version, the banner is allowed to surface again.
  String? _shownVersion;

  // ── in-app update (download + install) state ───────────────────────────────
  bool _updating = false;
  bool _installing = false;
  double _progress = 0.0; // 0..1
  String? _updateError;
  http.Client? _client; // the in-flight download; closing it aborts the stream
  bool _cancelRequested = false;

  // ── background prefetch ────────────────────────────────────────────────────
  // When an update is found AND the phone is on WiFi, the APK is pulled down
  // quietly in the background, so tapping "Update" jumps straight to the install
  // prompt with no download wait. Strictly best-effort: WiFi only (never spends
  // mobile data), and any failure just leaves the normal on-tap download to run.
  int _latestCode = 0;
  // A "wait" is one launch on which an available update was not taken. Counted
  // once per app session (not per re-check) so the tally reflects launches.
  bool _waitsCounted = false;
  http.Client? _prefetchClient;
  int? _prefetchedCode; // the versionCode whose APK is fully downloaded and ready
  String? _prefetchedPath;
  bool _prefetching = false;

  // ── auto-update (opt-in) ───────────────────────────────────────────────────
  // When on, a found update is downloaded in the background and handed straight
  // to Android's installer — no "Update" tap first. Android still shows its own
  // one-tap install confirmation (a sideloaded app can never skip that), so this
  // makes updating as hands-off as the platform allows, not fully silent.
  static const _autoKey = 'mehfil.update.auto.v1';
  bool _autoUpdate = false;
  bool get autoUpdate => _autoUpdate;
  bool _autoInstalling = false;
  // The versionCode already handed to the installer this session, so a re-check
  // on resume doesn't pop the install prompt again and again. In-memory only —
  // a fresh launch retries if the update is still not applied.
  int? _autoInstalledCode;

  // ── the merchant's policy ─────────────────────────────────────────────────
  /// How hard to push an update, read from `config/updates`. The standard
  /// policy is the behaviour this app has always had, so nothing changes until
  /// an admin writes the document.
  UpdatePolicy policy = UpdatePolicy.standard;
  static const _policyKey = 'mehfil.update.policy.v1';

  /// Read the policy before the first [check]. The last one read is cached, so
  /// a launch with no network still uses the merchant's numbers rather than
  /// silently reverting to the built-in ones; a device that has never managed
  /// to read it uses the standard policy, which is the gentler default anyway.
  Future<void> loadPolicy() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_policyKey);
      if (cached != null) {
        policy = UpdatePolicy.parse(jsonDecode(cached) as Object?);
      }
    } catch (_) {/* no cache — the standard policy stands */}
    if (!FirebaseService.enabled) return;
    try {
      final snap = await FirebaseFirestore.instance
          .collection('config')
          .doc('updates')
          .get()
          .timeout(const Duration(seconds: 8));
      final data = snap.data();
      if (data == null) return; // no document = the standard policy
      policy = UpdatePolicy.parse(data);
      await prefs?.setString(_policyKey, jsonEncode(policy.toMap()));
    } catch (_) {/* offline, or rules said no: the cache (or standard) stands */}
  }

  /// Load the saved auto-update choice (call once at startup so the toggle shows
  /// the right state). Cheap and fail-soft.
  Future<void> loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _autoUpdate = prefs.getBool(_autoKey) ?? false;
      notifyListeners();
    } catch (_) {/* default off */}
  }

  Future<void> setAutoUpdate(bool on) async {
    _autoUpdate = on;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoKey, on);
    } catch (_) {/* best-effort */}
    // Turned on with an update already waiting → act on it now.
    if (on && _info != null && _info!.status != UpdateStatus.none) {
      unawaited(_autoInstall());
    }
  }

  /// Background download + launch the installer, no user tap to start it. Reuses
  /// a WiFi prefetch if one is ready; else pulls the APK on any connection. Best
  /// -effort — a failure just leaves the normal banner/gate to update by hand.
  Future<void> _autoInstall() async {
    if (!Platform.isAndroid || _updating || _installing || _autoInstalling) return;
    if (_autoInstalledCode == _latestCode) return; // already prompted this session
    _autoInstalling = true;
    try {
      if (_prefetchedCode != _latestCode || _prefetchedPath == null) {
        await _maybePrefetch(_latestCode, _info!.apkUrl, force: true);
      }
      if (_prefetchedCode != _latestCode || _prefetchedPath == null) return;
      final file = File(_prefetchedPath!);
      if (!file.existsSync() || file.lengthSync() <= 0) return;
      if (await verifyApk(file.path, _latestCode) != ApkCheck.ok) {
        _prefetchedCode = null;
        try {
          await file.delete();
        } catch (_) {}
        return;
      }
      _installing = true;
      notifyListeners();
      final open = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (open.type == ResultType.done) {
        _autoInstalledCode = _latestCode;
        _installLaunched();
      } else {
        _installing = false;
        notifyListeners();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: auto-update failed (ignored): $e');
      _installing = false;
      notifyListeners();
    } finally {
      _autoInstalling = false;
    }
  }

  /// True while the blocking update flow is running — the whole app is gated on
  /// it so nothing else can be done meanwhile.
  bool get updating => _updating;

  /// True once the download is done and Android's installer has been launched.
  bool get installing => _installing;

  /// Download progress, 0..1.
  double get progress => _progress;

  /// A human message when the update failed, else null.
  String? get updateError => _updateError;

  bool get forced => _info?.status == UpdateStatus.forced;

  /// An optional update is available and its banner has not been shown yet this
  /// session — so it appears once, not on every rebuild.
  bool get hasOptionalToShow =>
      _info?.status == UpdateStatus.optional && !_optionalShown;

  void markOptionalShown() {
    _optionalShown = true;
    _shownVersion = _info?.versionName;
  }

  /// [major, minor, patch] from a version name, or null if it doesn't parse.
  static List<int>? _parseSemver(String v) {
    final m = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(v.trim());
    if (m == null) return null;
    return [int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)];
  }

  /// Which digit moved UP going from [from] to [to]:
  /// 3 = major, 2 = minor, 1 = patch, 0 = same or older (no update).
  /// Is an update of this [bump] size, ignored on [waits] launches so far, now
  /// forced? Pulled out of the check because it is the whole of the "when does
  /// Mehfil stop letting you say later" rule, and because the comparison is a
  /// `>`: an allowance of 6 means six launches pass and the SEVENTH is gated.
  /// A test pins that, since being one out here locks someone out of their music.
  ///
  ///   • major (1.x.x → 2.x.x)  → forced on the 1st launch that sees it
  ///   • minor (x.1.x → x.2.x)  → forced on the 7th
  ///   • patch (x.x.1 → x.x.2)  → forced on the 13th
  @visibleForTesting
  static bool forcedAfterWaits(int bump, int waits,
          [UpdatePolicy policy = UpdatePolicy.standard]) =>
      policy.forced(bump, waits);

  static int _bumpKind(List<int> from, List<int> to) {
    if (to[0] != from[0]) return to[0] > from[0] ? 3 : 0;
    if (to[1] != from[1]) return to[1] > from[1] ? 2 : 0;
    if (to[2] != from[2]) return to[2] > from[2] ? 1 : 0;
    return 0;
  }

  /// Record that this launch passed with [target] available and not taken, and
  /// return how many launches that now is. Resets when the target version
  /// changes, and counts once per app session (not once per re-check).
  Future<int> _bumpWaits(String target) async {
    final prefs = await SharedPreferences.getInstance();
    const targetKey = 'mehfil.update.waitTarget';
    const countKey = 'mehfil.update.waits';
    var count = prefs.getInt(countKey) ?? 0;
    if (prefs.getString(targetKey) != target) {
      count = 0;
      await prefs.setString(targetKey, target);
      await prefs.setInt(countKey, 0);
    }
    if (!_waitsCounted) {
      _waitsCounted = true;
      count += 1;
      await prefs.setInt(countKey, count);
    }
    return count;
  }

  /// [manual] is the Settings row's own "check for updates": the listener
  /// asked, so it runs even when the merchant has the prompts switched off —
  /// it just never gates them.
  /// DELETE WHAT AN UPDATE LEFT BEHIND. The update APK is downloaded into the
  /// app's own storage folder and nothing ever removed it, so after installing
  /// a new version the phone held the old APK as well — the same 60+ MB again,
  /// forever, on top of the app. The "downloaded and ready" flag lives in
  /// memory only, so at launch any APK on disk is unusable by definition and
  /// safe to delete. Also clears the staging folder of a download that was
  /// cancelled or failed half-way.
  static Future<void> sweepLeftovers() async {
    if (!Platform.isAndroid) return;
    try {
      final ext = await getExternalStorageDirectory();
      final dirs = <Directory>[if (ext != null) ext, await getApplicationSupportDirectory()];
      for (final d in dirs) {
        for (final name in const ['mehfil-latest.apk', 'mehfil-prefetch.apk']) {
          final f = File('${d.path}/$name');
          if (await f.exists()) await f.delete();
        }
      }
      final staged = Directory('${(await getTemporaryDirectory()).path}/downloads');
      if (await staged.exists()) await staged.delete(recursive: true);
    } catch (_) {/* housekeeping: never worth a crash */}
  }

  Future<void> check({bool manual = false}) async {
    // A debug build's versionCode is a placeholder (1), not the CI run number a
    // release APK carries — so it always reads as "behind latest" and nags for
    // an update that would only replace it with a release build. Never check on
    // debug; the update flow is for the sideloaded release APK only.
    if (kDebugMode) return;
    // Sideloaded APK updates are Android-only; iOS cannot install one this way.
    if (!Platform.isAndroid) return;
    // The merchant has turned the whole thing off for now (config/updates).
    // Nothing is checked, nothing is offered, nothing is forced — unless the
    // listener asked in person.
    if (!policy.enabled && !manual) return;
    try {
      final res = await http
          .get(Uri.parse(_manifestUrl))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final j = jsonDecode(res.body) as Map<String, dynamic>;

      final latestCode = (j['versionCode'] as num?)?.toInt() ?? 0;
      if (latestCode <= 0) return; // a manifest we can't trust — do nothing

      final pkg = await PackageInfo.fromPlatform();
      final installed = int.tryParse(pkg.buildNumber) ?? 0;

      // A build that never went through CI carries the placeholder versionCode
      // (<= 1) from pubspec, not the CI run number a real release has. Left to
      // run, it reads as "far too old" and sits on the FORCED update screen on
      // every launch — the "app keeps opening itself on this screen" a locally
      // built (debug OR release) APK shows. Only CI releases (run-number
      // versionCode) ever take the update flow; real users are unaffected.
      if (installed <= 1) return;

      // How urgent the update is comes from the version-NAME (semver) jump:
      //   • major (1.x.x → 2.x.x)  → mandatory at once (0 waits)
      //   • minor (x.1.x → x.2.x)  → allow 6 launches, forced on the 7th
      //   • patch (x.x.1 → x.x.2)  → allow 12 launches, forced on the 13th
      // A "wait" is one launch on which the update was available and not taken,
      // counted once per app SESSION — so a listener who opens Mehfil once a
      // week has weeks, not days. This is the only thing that forces an update.
      // Falls back to the plain versionCode comparison when either version name
      // won't parse.
      final from = _parseSemver(pkg.version);
      final to = _parseSemver((j['versionName'] as String?) ?? '');
      final bump = (from != null && to != null) ? _bumpKind(from, to) : -1;

      final UpdateStatus status;
      if (bump > 0) {
        final waits = await _bumpWaits((j['versionName'] as String?) ?? '');
        status = (policy.enabled && forcedAfterWaits(bump, waits, policy))
            ? UpdateStatus.forced
            : UpdateStatus.optional;
      } else if (installed < latestCode) {
        // Same version NAME (bump == 0) is the NORMAL state: every CI build
        // reuses the pubspec name and only moves the build number. Such a build
        // is OFFERED and never forced — nothing about a build-number bump says
        // the old one stopped working. Only a version-name bump above can gate.
        status = UpdateStatus.optional;
      } else {
        status = UpdateStatus.none;
      }

      final apk = (j['apkUrl'] as String?);
      _latestCode = latestCode;
      final versionName = (j['versionName'] as String?) ?? '';
      // A newer version than the one whose banner was already shown → let it
      // surface again (so a re-check on resume nudges about a fresh build).
      if (versionName != _shownVersion) _optionalShown = false;
      var apkUrl = (apk != null && apk.isNotEmpty) ? apk : _apkFallbackUrl;
      // A 32-bit-only phone cannot install the 64-bit APK the manifest names.
      if (apkUrl.endsWith('/mehfil.apk') && await needsArm32Apk()) {
        apkUrl = apkUrl.replaceFirst(RegExp(r'mehfil\.apk$'), 'mehfil-arm32.apk');
      }
      _info = UpdateInfo(
        status: status,
        versionName: versionName,
        apkUrl: apkUrl,
        notes: (j['notes'] as String?) ?? '',
      );
      notifyListeners();
      // A new version is available → also nudge in the notification tray (once
      // per version), so someone who doesn't open the app still hears about it.
      // Tapping it opens the app, where the banner/gate is already waiting.
      if (status != UpdateStatus.none) {
        unawaited(ReminderService().notifyUpdateAvailable(
            versionCode: latestCode, versionName: _info!.versionName));
      }
      // Auto-update on? Download in the background and launch the installer with
      // no tap. Else warm the APK on WiFi so a manual "Update" is instant. Both
      // fire-and-forget.
      if (status != UpdateStatus.none) {
        if (_autoUpdate) {
          unawaited(_autoInstall());
        } else {
          unawaited(_maybePrefetch(latestCode, _info!.apkUrl));
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: update check failed (ignored): $e');
    }
  }

  /// A context-free update check for the BACKGROUND task (no UI, no instance
  /// state, safe from a headless isolate): fetch the releases manifest, compare
  /// the installed CI build, and return the newer {code, name} or null. Mirrors
  /// [check]'s guards — Android only, and never a non-CI (versionCode ≤ 1) build.
  static Future<({int code, String name})?> backgroundCheck() async {
    if (kDebugMode) return null; // never nag from a dev build, same as check()
    if (!Platform.isAndroid) return null;
    try {
      final res =
          await http.get(Uri.parse(_manifestUrl)).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final latestCode = (j['versionCode'] as num?)?.toInt() ?? 0;
      if (latestCode <= 0) return null;
      final pkg = await PackageInfo.fromPlatform();
      final installed = int.tryParse(pkg.buildNumber) ?? 0;
      if (installed <= 1) return null; // a local/dev build never gets nagged
      if (latestCode > installed) {
        return (code: latestCode, name: (j['versionName'] as String?) ?? '');
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// A MANUAL "check for updates" (the Settings row): runs [check] and returns a
  /// short line to show the listener. Unlike the silent startup check, this one
  /// always says something back — up to date, an update found, or it couldn't
  /// reach the server.
  Future<String> checkNow() async {
    if (!Platform.isAndroid) return 'Updates are only available on Android.';
    if (kDebugMode) return 'This is a development build — updates are off here.';
    try {
      final pkg = await PackageInfo.fromPlatform();
      final installed = int.tryParse(pkg.buildNumber) ?? 0;
      if (installed <= 1) return "This build doesn't receive updates.";
    } catch (_) {/* fall through and try the real check */}
    await check(manual: true);
    final i = _info;
    if (i == null) {
      return "Couldn't check right now — check your connection and try again.";
    }
    if (i.status != UpdateStatus.none) return 'Version ${i.versionName} is available.';
    return "You're on the latest version.";
  }

  /// Quietly pre-download the APK, WiFi only, so a later "Update" tap installs
  /// with no wait. Never spends mobile data, never surfaces progress, and any
  /// failure is swallowed — the on-tap download in [startUpdate] is the real one.
  Future<void> _maybePrefetch(int code, String url, {bool force = false}) async {
    if (!Platform.isAndroid || _prefetching || _prefetchedCode == code) return;
    // `force` (auto-update) pulls on any connection; the plain prefetch is WiFi
    // only so it never spends mobile data behind the listener's back.
    if (!force) {
      try {
        final conn = await Connectivity().checkConnectivity();
        final onWifi = conn.contains(ConnectivityResult.wifi) ||
            conn.contains(ConnectivityResult.ethernet);
        if (!onWifi) return; // mobile data or none — let the user pull it on tap
      } catch (_) {
        return;
      }
    }
    _prefetching = true;
    final client = http.Client();
    _prefetchClient = client;
    try {
      final res = await client.send(_apkRequest(url));
      if (res.statusCode != 200) return;
      final dir = await getExternalStorageDirectory() ??
          await getApplicationSupportDirectory();
      // A DIFFERENT file from the on-tap download's `mehfil-latest.apk`. If the
      // two shared a name, a tap that arrives mid-prefetch would open its own
      // sink on the same path while this one is still writing, interleaving the
      // bytes into a corrupt APK — the installer then opens and silently does
      // nothing. Separate files can never collide.
      final file = File('${dir.path}/mehfil-prefetch.apk');
      final total = res.contentLength ?? 0;
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in res.stream) {
          sink.add(chunk);
          received += chunk.length;
        }
      } finally {
        await sink.close();
      }
      // A stream that ended early (dropped WiFi) can finish without throwing,
      // leaving a short file. Don't trust a partial APK as "ready".
      if (total > 0 && received < total) {
        _prefetchedCode = null;
        return;
      }
      // Trust the file only if Android says it is the promised build: a cached
      // download is the OLD APK, and marking it "ready" made every later tap
      // reinstall it until the app was restarted.
      if (await verifyApk(file.path, code) != ApkCheck.ok) {
        _prefetchedCode = null;
        try {
          await file.delete();
        } catch (_) {}
        return;
      }
      _prefetchedCode = code;
      _prefetchedPath = file.path;
    } catch (_) {
      _prefetchedCode = null; // a partial file is not trusted; startUpdate re-pulls
    } finally {
      client.close();
      if (identical(_prefetchClient, client)) _prefetchClient = null;
      _prefetching = false;
    }
  }

  /// Download the new APK IN-APP and install it — the blocking update flow.
  ///
  /// The APK is streamed straight down the connection with a plain HTTP client,
  /// which saturates the link — Android's DownloadManager (the old path) is
  /// throttled and deprioritised by the OS, so a fast line still crawled. The
  /// `apkUrl` always points at the ROLLING `latest` release, so a phone several
  /// builds behind still downloads the newest one, never an in-between. On
  /// completion open_filex hands the file to Android's package installer — the
  /// one tap no sideloaded app can skip. Cancellable at any point (see
  /// [dismissUpdating]); the UI blocks on [updating] throughout.
  ///
  /// The trade-off vs the old DownloadManager path: this runs in-process, so it
  /// does NOT survive the app being killed mid-download. Reopening simply finds
  /// the newer build again and restarts, so nothing is lost — it just starts
  /// over rather than resuming.
  Future<void> startUpdate() async {
    if (!Platform.isAndroid || _updating) return;
    _updating = true;
    _installing = false;
    _progress = 0.0;
    _updateError = null;
    _cancelRequested = false;
    notifyListeners();

    // Already warmed on WiFi (see _maybePrefetch)? Skip straight to the install
    // prompt — the whole point of the prefetch, no download wait.
    if (_prefetchedCode == _latestCode && _prefetchedPath != null) {
      final ready = File(_prefetchedPath!);
      final good = ready.existsSync() &&
          ready.lengthSync() > 0 &&
          await verifyApk(ready.path, _latestCode) == ApkCheck.ok;
      if (!good) {
        _prefetchedCode = null;
        _prefetchedPath = null;
        try {
          if (ready.existsSync()) await ready.delete();
        } catch (_) {}
      }
      if (good) {
        _progress = 1.0;
        _installing = true;
        notifyListeners();
        try {
          final open = await OpenFilex.open(ready.path,
              type: 'application/vnd.android.package-archive');
          if (open.type != ResultType.done) {
            _fail('Could not open the installer. Try again, or use the browser download.');
          } else {
            _installLaunched();
          }
        } catch (e) {
          if (kDebugMode) debugPrint('Mehfil: prefetched install failed: $e');
          _fail('Could not open the installer. Try again, or use the browser download.');
        }
        return;
      }
    }

    // A prefetch may still be in flight — cancel it so the two don't fight over
    // the same file, and download here with progress the user can watch.
    _prefetchClient?.close();

    final baseUrl = _info?.apkUrl ?? _apkFallbackUrl;
    // Two goes: the first is the plain URL; if Android says what came back is an
    // OLDER build (GitHub serves a cached copy for a while after a release), the
    // second asks again with a changed URL so no cache can answer it.
    ApkCheck? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      final url = attempt == 0
          ? baseUrl
          : '$baseUrl${baseUrl.contains('?') ? '&' : '?'}cb=${DateTime.now().millisecondsSinceEpoch}';
      final client = http.Client();
      _client = client;
      try {
        // Redirects (the GitHub release → CDN 302) are followed by the client.
        final res = await client.send(_apkRequest(url));
        if (res.statusCode != 200) {
          if (_cancelRequested) return;
          if (attempt == 0) continue; // one more go, with a changed URL
          _fail('Download failed (${res.statusCode}). Try again, or use the browser download.');
          return;
        }
        final total = res.contentLength ?? 0;
        // App-specific external files dir: no storage permission needed, and the
        // open_filex FileProvider can hand a file there to the system installer.
        final dir = await getExternalStorageDirectory() ??
            await getApplicationSupportDirectory();
        final file = File('${dir.path}/mehfil-latest.apk');
        final sink = file.openWrite();
        var received = 0;
        try {
          await for (final chunk in res.stream) {
            if (_cancelRequested) break;
            sink.add(chunk);
            received += chunk.length;
            if (total > 0) {
              _progress = (received / total).clamp(0.0, 1.0);
              notifyListeners();
            }
          }
        } finally {
          await sink.close();
        }
        if (_cancelRequested) {
          try {
            await file.delete();
          } catch (_) {/* best-effort cleanup */}
          return; // dismissUpdating has already reset the UI
        }

        // The stream can end early without throwing (a dropped connection),
        // leaving a truncated APK that the installer opens and silently rejects —
        // the "100% then nothing" symptom. Catch it here and let the user retry.
        if (total > 0 && received < total) {
          _fail('Download was incomplete. Check your connection and try again.');
          return;
        }

        // Ask Android what this file is BEFORE handing it over. A stale, damaged
        // or differently-signed APK used to be installed anyway and fail (or
        // quietly reinstall the old build), which is why updating "needed five or
        // six tries and then a delete".
        last = await verifyApk(file.path, _latestCode);
        if (last != ApkCheck.ok) {
          try {
            await file.delete();
          } catch (_) {}
          if (last == ApkCheck.otherSigner) break; // retrying cannot change the signer
          continue;
        }

        _progress = 1.0;
        _installing = true;
        notifyListeners();

        final open = await OpenFilex.open(
          file.path,
          type: 'application/vnd.android.package-archive',
        );
        if (open.type != ResultType.done) {
          if (kDebugMode) debugPrint('Mehfil: installer open: ${open.type} ${open.message}');
          _fail('Could not open the installer. Try again, or use the browser download.');
        } else {
          _installLaunched();
        }
        return;
      } catch (e) {
        if (_cancelRequested) return; // a cancel closed the client mid-stream
        if (kDebugMode) debugPrint('Mehfil: update download failed: $e');
        _fail('Download failed. Check your connection and try again.');
        return;
      } finally {
        client.close();
        if (identical(_client, client)) _client = null;
      }
    }
    switch (last) {
      case ApkCheck.otherSigner:
        _fail('This update is signed with a different key, so Android will not install it '
            'over this app. Uninstall Mehfil once, then install the new version from the '
            'website — your account and synced music come back when you sign in.');
      case ApkCheck.stale:
        _fail('The new version is still being published. Please try again in a few minutes.');
      case ApkCheck.unreadable:
        _fail('The download was damaged. Check your connection and try again.');
      default:
        _fail('Download failed. Try again, or use the browser download.');
    }
  }

  /// A request for the APK that no cache is allowed to answer from memory.
  static http.Request _apkRequest(String url) => http.Request('GET', Uri.parse(url))
    ..headers['Cache-Control'] = 'no-cache'
    ..headers['Pragma'] = 'no-cache';

  void _fail(String message) {
    _updating = false;
    _installing = false;
    _updateError = message;
    notifyListeners();
  }

  /// The OS package installer is now open over the app — stop blocking on the
  /// in-app "installing" screen so a FOREGROUNDED app isn't left stuck on it
  /// ("100% then nothing"). The OS finishes the install and relaunches the new
  /// version; a forced gate, if any, reappears underneath until then. On a
  /// cold-launch install the process is replaced, so this was never seen there.
  void _installLaunched() {
    _updating = false;
    _installing = false;
    notifyListeners();
  }

  /// Reset and start over — used by "Try again" / "Retry install" after a failed
  /// or cancelled attempt (which is why it clears [updating] before restarting).
  Future<void> retryUpdate() async {
    _cancelRequested = true;
    _client?.close();
    _updating = false;
    _installing = false;
    _updateError = null;
    notifyListeners();
    await startUpdate();
  }

  /// Cancel / leave the blocking flow — the listener stopping an update, or
  /// choosing not to finish an optional one. Aborts any download in flight
  /// (closing the client ends the stream) and clears the partial file on the
  /// next loop turn. Never offered for a forced update.
  Future<void> dismissUpdating() async {
    _cancelRequested = true;
    _client?.close();
    _updating = false;
    _installing = false;
    _updateError = null;
    _progress = 0.0;
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _client?.close();
    _prefetchClient?.close();
    super.dispose();
  }

  /// Open the APK download in the browser — the fallback when the in-app
  /// install cannot run (a device that blocks it, or a repeated OTA error).
  /// Android then prompts to install it over the current app.
  Future<bool> openUpdate() async {
    final url = _info?.apkUrl ?? _apkFallbackUrl;
    try {
      return await openLink(url);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not open the update: $e');
      return false;
    }
  }

  /// Open the website's "Get the app" page in the browser — the download page
  /// with the button and the one-time install steps, rather than a raw APK link.
  /// The friendlier fallback: it lands somewhere that explains what to do.
  Future<bool> openWebsiteDownload() async {
    final url = '${AppConfig.backendUrl}/download';
    try {
      return await openLink(url);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not open the download page: $e');
      return false;
    }
  }
}
