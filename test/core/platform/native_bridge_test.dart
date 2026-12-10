import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/native_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/native');

  test('core.platform.host-display.preserves-entry-identity', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await NativeBridge().showUnityVisit('1:2:3');
    expect(calls.single.method, 'showUnityVisit');
    expect(calls.single.arguments, {'entryOperationId': '1:2:3'});
    expect(() => NativeBridge().showUnityVisit(' '), throwsFormatException);
    expect(calls, hasLength(1));
  });

  test('core.platform.host-handshake.identity.matches-entry', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'beginUnityVisit') {
        return {
          'entryOperationId': 'entry-1',
          'hostVisitToken': 3,
          'canRelay': false,
        };
      }
      return null;
    });
    final bridge = NativeBridge();
    final handshake = await bridge.beginUnityVisit('entry-1');
    expect(handshake.hostVisitToken, 3);
    expect(handshake.canRelay, isFalse);
    await bridge.cancelUnityVisit('entry-1');
    expect(calls.last.arguments, {'entryOperationId': 'entry-1'});
  });

  test('core.platform.host-handshake.invalid-reply.is-rejected', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'entryOperationId': 'old',
        'hostVisitToken': 3,
        'canRelay': false,
      },
    );
    await expectLater(
      NativeBridge().beginUnityVisit('new'),
      throwsFormatException,
    );
  });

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
