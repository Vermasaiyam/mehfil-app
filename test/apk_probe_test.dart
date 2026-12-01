import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/apk_probe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('ai.mehfil/device');

  Future<ApkCheck> probe(Object? reply, {int expected = 40}) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (_) async => reply);
    return verifyApk('/x.apk', expected);
  }

  test('a current, same-signer Mehfil APK is ok', () async {
    expect(await probe({'pkg': 'a', 'mine': 'a', 'code': 40, 'sameSigner': true}), ApkCheck.ok);
    expect(await probe({'pkg': 'a', 'mine': 'a', 'code': 41, 'sameSigner': true}), ApkCheck.ok);
  });

  test('an older build than the manifest promised is stale', () async {
    expect(await probe({'pkg': 'a', 'mine': 'a', 'code': 39, 'sameSigner': true}), ApkCheck.stale);
  });

  test('a different signer is named, not installed', () async {
    expect(await probe({'pkg': 'a', 'mine': 'a', 'code': 40, 'sameSigner': false}), ApkCheck.otherSigner);
  });

  test('an unreadable file or another app is unreadable', () async {
    expect(await probe(null), ApkCheck.unreadable);
    expect(await probe({'pkg': 'b', 'mine': 'a', 'code': 99, 'sameSigner': true}), ApkCheck.unreadable);
  });
}
