import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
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

  bool get forced => _info?.status == UpdateStatus.forced;

  /// An optional update is available and its banner has not been shown yet this
  /// session — so it appears once, not on every rebuild.
  bool get hasOptionalToShow =>
      _info?.status == UpdateStatus.optional && !_optionalShown;

  void markOptionalShown() => _optionalShown = true;

  Future<void> check() async {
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

  /// Open the APK download. The browser / download manager fetches it and
  /// Android then prompts to install it over the current app. url_launcher only
  /// — no extra install permission or native plugin — which is the reliable
  /// sideload-update path.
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
