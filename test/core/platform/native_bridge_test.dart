import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/native_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/native');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('core.platform.channel.failure-degrades', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = NativeBridge();

    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(
        code: 'init-failed',
        message: 'native unavailable',
      );
    });
    expect(await bridge.tryInitUnityEngine(), isFalse);

    messenger.setMockMethodCallHandler(channel, (_) async {
      throw MissingPluginException('initUnityEngine is not implemented');
    });
    expect(await bridge.tryInitUnityEngine(), isFalse);
  });

  test('core.platform.native.lifecycle.serializes-methods', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final bridge = NativeBridge();

    await bridge.switchToUnity();
    await bridge.switchToFlutter();
    await bridge.initUnityEngine();
    await bridge.destroyUnityEngine();

    expect(calls.map((call) => call.method), [
      'switchToUnity',
      'switchToFlutter',
      'initUnityEngine',
      'destroyUnityEngine',
    ]);
    expect(calls.map((call) => call.arguments), everyElement(isNull));
  });
}
