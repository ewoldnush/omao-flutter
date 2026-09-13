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
}
