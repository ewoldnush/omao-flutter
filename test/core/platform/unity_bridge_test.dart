import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/unity');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('core.platform.unity-bridge.forwards-valid-channel-message', () async {
    final sentCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sentCalls.add(call);
      return null;
    });

    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    final received = <UnityMessage>[];
    final subscription = bridge.messages.listen(received.add);
    addTearDown(subscription.cancel);

    const incoming = UnityMessage(
      type: UnityToFlutterMessages.storyEntered,
      data: {'storyId': 'story-1', 'unityStoryId': 1},
    );
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('onUnityMessage', jsonEncode(incoming.toJson())),
      ),
      (_) {},
    );
    await _flush();

    expect(received, [incoming]);

    const outgoing = UnityMessage(
      type: FlutterToUnityMessages.enterScene,
      data: {'storyId': 'story-1'},
    );
    await bridge.sendToUnity(outgoing);

    expect(sentCalls, hasLength(1));
    expect(sentCalls.single.method, 'sendToUnity');
    expect(sentCalls.single.arguments, outgoing.toJson());
  });

  test(
    'core.platform.unity-bridge.contains-malformed-or-unknown-message',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = UnityBridge();
      addTearDown(bridge.dispose);
      final received = <UnityMessage>[];
      final subscription = bridge.messages.listen(received.add);
      addTearDown(subscription.cancel);

      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onUnityMessage', '{bad'),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('onUnityMessage', 42)),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall(
            'onUnityMessage',
            jsonEncode(const UnityMessage(type: 'futureUnityMessage').toJson()),
          ),
        ),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('unknownUnityMethod', 'ignored'),
        ),
        (_) {},
      );
      await _flush();

      // Parsing failures and unknown channel methods are contained. Unknown
      // valid message types may reach consumers, which must safely ignore them
      // at the business layer.
      expect(received, const [UnityMessage(type: 'futureUnityMessage')]);
    },
  );

  test('core.platform.unity-bridge.send.failure-is-contained', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    final received = <UnityMessage>[];
    final subscription = bridge.messages.listen(received.add);
    addTearDown(subscription.cancel);

    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sendToUnity') {
        throw PlatformException(code: 'host-unavailable');
      }
      return null;
    });

    await bridge
        .sendToUnity(
          const UnityMessage(
            type: FlutterToUnityMessages.bluetoothState,
            data: {'connected': false},
          ),
        )
        .timeout(const Duration(seconds: 1));

    const incoming = UnityMessage(type: UnityToFlutterMessages.unityReady);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('onUnityMessage', jsonEncode(incoming.toJson())),
      ),
      (_) {},
    );
    await _flush();

    expect(received, [incoming]);
  });

  test('core.platform.unity-bridge.send.missing-plugin-is-contained', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw MissingPluginException('sendToUnity is unavailable');
    });
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);

    await bridge.sendToUnity(
      const UnityMessage(type: FlutterToUnityMessages.enterScene),
    );
  });

  test('core.platform.unity-bridge.dispose.clears-inbound-handler', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    bridge.dispose();
    final reply = Completer<ByteData?>();

    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onUnityMessage', '{"type":"unityReady","data":{}}'),
      ),
      reply.complete,
    );

    expect(await reply.future, isNull);
  });
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
