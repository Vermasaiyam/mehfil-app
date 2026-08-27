import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// IN-APP UPDATE for the sideloaded APK.
///
/// The app is built by hand and published to the public `mehfil-releases` repo
/// (see .github/workflows/release-apk.yml). There is no Play Store to nudge
/// people, so the app nudges itself: on launch it reads a tiny manifest
/// published alongside the APK and compares it to the installed build —
///   • a newer build available  → an OPTIONAL "Update" banner
///   • too far behind            → a FORCED, blocking update (the app is not
///     usable until it is updated), so very old builds cannot linger
///
/// The manifest (`latest.json`, a release asset on the rolling `latest`
/// release) carries `versionCode` (the newest), `minVersionCode` (below which an
/// update is forced — the workflow sets it a few builds back), `versionName`,
/// `apkUrl` and optional release `notes`. `versionCode` is the CI run number,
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

  // ── in-app update (download + install) state ───────────────────────────────
  bool _updating = false;
  bool _installing = false;
  double _progress = 0.0; // 0..1
  String? _updateError;
  StreamSubscription<OtaEvent>? _sub;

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

  void markOptionalShown() => _optionalShown = true;

  Future<void> check() async {
    // A debug build's versionCode is a placeholder (1), not the CI run number a
    // release APK carries — so it always reads as "behind latest" and nags for
    // an update that would only replace it with a release build. Never check on
    // debug; the update flow is for the sideloaded release APK only.
    if (kDebugMode) return;
    // Sideloaded APK updates are Android-only; iOS cannot install one this way.
    if (!Platform.isAndroid) return;
    try {
      final res = await http
          .get(Uri.parse(_manifestUrl))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final j = jsonDecode(res.body) as Map<String, dynamic>;

      final latestCode = (j['versionCode'] as num?)?.toInt() ?? 0;
      final minCode = (j['minVersionCode'] as num?)?.toInt() ?? 0;
      if (latestCode <= 0) return; // a manifest we can't trust — do nothing

      final pkg = await PackageInfo.fromPlatform();
      final installed = int.tryParse(pkg.buildNumber) ?? 0;

      final UpdateStatus status;
      if (installed < minCode) {
        status = UpdateStatus.forced;
      } else if (installed < latestCode) {
        status = UpdateStatus.optional;
      } else {
        status = UpdateStatus.none;
      }

      final apk = (j['apkUrl'] as String?);
      _info = UpdateInfo(
        status: status,
        versionName: (j['versionName'] as String?) ?? '',
        apkUrl: (apk != null && apk.isNotEmpty) ? apk : _apkFallbackUrl,
        notes: (j['notes'] as String?) ?? '',
      );
      notifyListeners();
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: update check failed (ignored): $e');
    }
  }

  /// Download the new APK IN-APP and install it — the blocking update flow.
  ///
  /// The download runs through Android's DownloadManager (via ota_update), so it
  /// keeps going, with a system notification, EVEN IF THE APP IS KILLED partway;
  /// reopening simply finds the newer build again and can restart. On completion
  /// Android shows its install confirmation — the one tap no sideloaded app can
  /// skip (only a system/device-owner app could install silently). The UI blocks
  /// on [updating] throughout, so nothing else can be done while it happens.
  Future<void> startUpdate() async {
    if (!Platform.isAndroid || _updating) return;
    _updating = true;
    _installing = false;
    _progress = 0.0;
    _updateError = null;
    notifyListeners();

    final url = _info?.apkUrl ?? _apkFallbackUrl;
    try {
      await _sub?.cancel();
      _sub = OtaUpdate()
          .execute(url, destinationFilename: 'mehfil-latest.apk')
          .listen(
        (event) {
          switch (event.status) {
            case OtaStatus.DOWNLOADING:
              final pct = double.tryParse(event.value ?? '') ?? 0;
              _progress = (pct / 100.0).clamp(0.0, 1.0);
              notifyListeners();
            case OtaStatus.INSTALLING:
              // Download done, Android's installer is up. Keep blocking: if the
              // listener cancels the install they land back here and can retry.
              _progress = 1.0;
              _installing = true;
              notifyListeners();
            case OtaStatus.ALREADY_RUNNING_ERROR:
              break; // a second trigger while one runs — ignore, stay blocking
            case OtaStatus.CANCELED:
              // The download was cancelled: leave the blocking flow with no error,
              // back to the prompt (a forced update simply shows its gate again).
              _updating = false;
              _installing = false;
              notifyListeners();
            case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
              _fail('Allow installing apps from Mehfil, then try again.');
            case OtaStatus.DOWNLOAD_ERROR:
              _fail('Download failed. Check your connection and try again.');
            case OtaStatus.CHECKSUM_ERROR:
              _fail('The downloaded update was corrupted. Try again.');
            case OtaStatus.INTERNAL_ERROR:
              _fail('Update failed. Try again, or use the browser download.');
          }
        },
        onError: (Object e) {
          if (kDebugMode) debugPrint('Mehfil: OTA error: $e');
          _fail('Update failed. Try again, or use the browser download.');
        },
        cancelOnError: true,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not start the update: $e');
      _fail('Update failed. Try again, or use the browser download.');
    }
  }

  void _fail(String message) {
    _updating = false;
    _installing = false;
    _updateError = message;
    notifyListeners();
  }

  /// Reset and start over — used by "Try again" / "Retry install" after a failed
  /// or cancelled attempt (which is why it clears [updating] before restarting).
  Future<void> retryUpdate() async {
    await _sub?.cancel();
    _updating = false;
    _installing = false;
    _updateError = null;
    notifyListeners();
    await startUpdate();
  }

  /// Leave the blocking flow (an optional update the listener chose not to finish
  /// after all). Never offered for a forced update. Any DownloadManager download
  /// already in flight finishes on its own in the background regardless.
  Future<void> dismissUpdating() async {
    await _sub?.cancel();
    _updating = false;
    _installing = false;
    _updateError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// Open the APK download in the browser — the fallback when the in-app
  /// install cannot run (a device that blocks it, or a repeated OTA error).
  /// Android then prompts to install it over the current app.
  Future<bool> openUpdate() async {
    final url = _info?.apkUrl ?? _apkFallbackUrl;
    try {
      return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (kDebugMode) debugPrint('Mehfil: could not open the update: $e');
      return false;
    }
  }
}
