import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/services/voice_intent_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ai.mehfil/voice');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void nativeReplies(String? pending) {
    messenger.setMockMethodCallHandler(
        channel, (call) async => call.method == 'pending' ? pending : null);
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a phrase the OS launched us with is collected once', () async {
    nativeReplies('  tum se hi  ');
    final got = <String>[];
    await VoiceIntentService().init((q) async => got.add(q));
    expect(got, ['tum se hi']);
  });

  test('nothing pending means nothing plays', () async {
    nativeReplies(null);
    final got = <String>[];
    await VoiceIntentService().init((q) async => got.add(q));
    expect(got, isEmpty);
    nativeReplies('   ');
    await VoiceIntentService().init((q) async => got.add(q));
    expect(got, isEmpty);
  });

  test('a phrase pushed while running plays', () async {
    nativeReplies(null);
    final got = <String>[];
    await VoiceIntentService().init((q) async => got.add(q));
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('play', 'road trip')),
      (_) {},
    );
    expect(got, ['road trip']);
  });

  test('no native side never breaks startup', () async {
    messenger.setMockMethodCallHandler(
        channel, (call) async => throw MissingPluginException());
    await expectLater(
        VoiceIntentService().init((q) async {}), completes);
  });
}
