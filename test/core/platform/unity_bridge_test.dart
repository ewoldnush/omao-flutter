import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/unity_bridge.dart';
import 'package:omao_app/core/platform/unity_message.dart';
import 'package:omao_app/core/platform/unity_ingress_message.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/unity');

  test(
    'core.platform.unity-ingress.consumer.routes-before-broadcast',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = UnityBridge();
      addTearDown(bridge.dispose);
      final events = <String>[];
      bridge.setIngressConsumer(
        clock: () => 42,
        consumer: (ingress) {
          events.add('${ingress.message.type}:${ingress.dartReceivedAtMs}');
          return ingress.message.type == UnityToFlutterMessages.bluetoothToggle;
        },
      );
      final subscription = bridge.messages.listen(
        (message) => events.add('broadcast:${message.type}'),
      );
      addTearDown(subscription.cancel);
      for (final raw in [
        '{"type":"bluetoothToggle","data":{"enabled":true}}',
        '{"type":"unityReady","data":{}}',
      ]) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('onUnityMessage', raw)),
          (_) {},
        );
      }
      await _flush();
      expect(events, [
        'bluetoothToggle:42',
        'unityReady:42',
        'broadcast:unityReady',
      ]);
    },
  );

  test(
    'core.platform.unity-ingress.consumer-failure.does-not-forward',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = UnityBridge();
      addTearDown(bridge.dispose);
      bridge.setIngressConsumer(
        clock: () => 0,
        consumer: (_) => throw StateError('failed'),
      );
      final received = <UnityMessage>[];
      final subscription = bridge.messages.listen(received.add);
      addTearDown(subscription.cancel);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall(
            'onUnityMessage',
            '{"type":"bluetoothToggle","data":{}}',
          ),
        ),
        (_) {},
      );
      await _flush();
      expect(received, isEmpty);
    },
  );

  test('core.platform.unity-ingress.pending-relay.preserves-host', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    final received = <UnityIngressMessage>[];
    bridge.setIngressEnvelopeReceiver(clock: () => 0, receiver: received.add);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onUnityIngress', {
          'json': '{"type":"bluetoothSignalEnded","data":{}}',
          'evidence': {
            'ingressSequence': 1,
            'hostVisitToken': 7,
            'allowedAtIngress': false,
          },
        }),
      ),
      (_) {},
    );
    expect(received.single.nativeEvidence?.hostVisitToken, 7);
    expect(received.single.nativeEvidence?.relayedRevision, isNull);
  });

  test(
    'core.platform.unity-ingress.old-unregister.preserves-current',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = UnityBridge();
      addTearDown(bridge.dispose);
      final received = <UnityIngressMessage>[];
      final unregisterOld = bridge.setIngressEnvelopeReceiver(
        clock: () => 1,
        receiver: (_) {},
      );
      bridge.setIngressEnvelopeReceiver(clock: () => 2, receiver: received.add);
      unregisterOld();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onUnityMessage', '{"type":"unityReady","data":{}}'),
        ),
        (_) {},
      );
      expect(received.single.dartReceivedAtMs, 2);
    },
  );

  test(
    'core.platform.unity-ingress.evidence.preserves-native-context',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = UnityBridge();
      addTearDown(bridge.dispose);
      final received = <UnityIngressMessage>[];
      bridge.setIngressEnvelopeReceiver(
        clock: () => 17,
        receiver: received.add,
      );
      final evidence = <String, Object>{
        'ingressSequence': 3,
        'hostVisitToken': 4,
        'gateGeneration': 5,
        'allowedAtIngress': false,
        'closedSyncGeneration': 6,
        'relayedRevision': 7,
      };
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onUnityIngress', {
            'json': '{"type":"bluetoothToggle","data":{"enabled":true}}',
            'evidence': evidence,
          }),
        ),
        (_) {},
      );
      expect(received.single.dartReceivedAtMs, 17);
      expect(received.single.nativeEvidence!.hostVisitToken, 4);
      expect(received.single.nativeEvidence!.allowedAtIngress, isFalse);
      expect(received.single.nativeEvidence!.gateGeneration, 5);
    },
  );

  test('core.platform.unity-ingress.bad-evidence.is-unavailable', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    final received = <UnityIngressMessage>[];
    bridge.setIngressEnvelopeReceiver(clock: () => 0, receiver: received.add);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onUnityIngress', {
          'json': '{"type":"bluetoothToggle","data":{}}',
          'evidence': {'allowedAtIngress': true},
        }),
      ),
      (_) {},
    );
    expect(received.single.nativeEvidence, isNull);
  });

  test('core.platform.unity-ingress.envelope.keeps-receipt-time', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    var now = 100;
    var reads = 0;
    UnityIngressMessage? captured;
    bridge.setIngressEnvelopeReceiver(
      clock: () {
        reads++;
        return now;
      },
      receiver: (value) {
        captured = value;
        now = 900;
      },
    );
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall(
          'onUnityMessage',
          '{"type":"bluetoothSignal","data":{"swing":70}}',
        ),
      ),
      (_) {},
    );
    await _flush();
    expect(reads, 1);
    expect(captured!.dartReceivedAtMs, 100);
    expect(captured!.message.data['swing'], 70);
  });

  test('core.platform.unity-ingress.records-before-broadcast', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    final events = <String>[];
    var now = 42;
    bridge.setIngressReceiver(
      clock: () => now,
      receiver: (message, receivedAtMs) {
        events.add('${message.type}:$receivedAtMs');
        now = 99;
      },
    );
    final subscription = bridge.messages.listen(
      (message) => events.add('broadcast'),
    );
    addTearDown(subscription.cancel);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall(
          'onUnityMessage',
          '{"type":"bluetoothSignal","data":{}}',
        ),
      ),
      (_) {},
    );
    await _flush();
    expect(events, ['bluetoothSignal:42', 'broadcast']);
  });

  test('core.platform.unity-ingress.failure-preserves-broadcast', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final bridge = UnityBridge();
    addTearDown(bridge.dispose);
    bridge.setIngressReceiver(
      clock: () => 0,
      receiver: (_, __) => throw StateError('failed'),
    );
    final received = <UnityMessage>[];
    final subscription = bridge.messages.listen(received.add);
    addTearDown(subscription.cancel);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onUnityMessage', '{"type":"unityReady","data":{}}'),
      ),
      (_) {},
    );
    await _flush();
    expect(received.single.type, UnityToFlutterMessages.unityReady);
  });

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
