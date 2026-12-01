import 'package:flutter/services.dart';

/// What Android itself says about a downloaded APK — asked of the PackageManager
/// (see MainActivity `apkInfo`), not guessed from file sizes.
///
/// WHY: the update used to trust whatever file it had just downloaded. GitHub's
/// download redirect is cached, so for a while after a release the manifest says
/// "build N+1" while `mehfil.apk` is still build N; the app installed that,
/// still saw an update, and — worse — kept the stale copy as "ready", so every
/// further tap installed the same old build until the process died. Truncated
/// files and a build signed with another key failed just as silently, and the
/// only cure was deleting the app.
enum ApkCheck {
  /// The right app, at least the version the manifest promised, same signer.
  ok,

  /// Android cannot read it: truncated, damaged, or not an APK at all.
  unreadable,

  /// A real Mehfil APK, but older than the manifest said (a cached download).
  stale,

  /// Signed with a different key, so Android will refuse to update over the
  /// installed app — only an uninstall first can fix that.
  otherSigner,
}

const MethodChannel _device = MethodChannel('ai.mehfil/device');

/// Check the APK at [path] against the version [expectedCode] the manifest names.
/// FAILS OPEN on a channel error (returns ok): a broken probe must never be what
/// stops an update that would have worked.
Future<ApkCheck> verifyApk(String path, int expectedCode) async {
  try {
    final r = await _device.invokeMapMethod<String, Object?>('apkInfo', {'path': path});
    if (r == null) return ApkCheck.unreadable;
    if (r['pkg'] != null && (r['pkg'] as String).isNotEmpty && r['mine'] != null &&
        r['pkg'] != r['mine']) {
      return ApkCheck.unreadable;
    }
    final code = (r['code'] as num?)?.toInt() ?? 0;
    if (code < expectedCode) return ApkCheck.stale;
    if (r['sameSigner'] == false) return ApkCheck.otherSigner;
    return ApkCheck.ok;
  } on MissingPluginException {
    return ApkCheck.ok;
  } catch (_) {
    return ApkCheck.ok;
  }
}

/// True on a phone that cannot run the 64-bit APK (an old 32-bit-only device),
/// which needs `mehfil-arm32.apk`. The manifest always named the 64-bit file, so
/// those phones downloaded something Android refused to install.
Future<bool> needsArm32Apk() async {
  try {
    final abis = await _device.invokeListMethod<String>('abis') ?? const <String>[];
    if (abis.isEmpty) return false;
    return !abis.contains('arm64-v8a') && !abis.contains('x86_64') && abis.contains('armeabi-v7a');
  } catch (_) {
    return false;
  }
}
