import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart'
    show BackgroundDeviceControlBridge;
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/services/background_control_bridge.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/background_control');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('controller.background-bridge.action.waits-for-handler-ack', () async {
    final transport = BackgroundDeviceControlBridge();
    final bridge = BackgroundControlBridge(transport);
    addTearDown(transport.dispose);
    addTearDown(bridge.dispose);
    final handled = Completer<bool>();
    final received = Completer<BackgroundControlNativeAction>();
    bridge.installHandler((action) {
      received.complete(action);
      return handled.future;
    });
    final reply = Completer<ByteData?>();
    final delivery = messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('onChannelLevelChanged', {
          'sessionGeneration': 1,
          'activationGeneration': 2,
          'productId': 'omao_mio',
          'logicalDeviceId': 'mio',
          'connectionSessionId': 3,
          'channel': 'vibration',
          'intensity': 66,
        }),
      ),
      reply.complete,
    );
    expect(await received.future, isA<BackgroundControlChannelLevel>());
    expect(reply.isCompleted, isFalse);
    handled.complete(true);
    await delivery;
    expect(channel.codec.decodeEnvelope((await reply.future)!), isTrue);
  });

  test(
    'controller.background-bridge.invalid-event.rejects-without-dispatch',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      addTearDown(bridge.dispose);
      var called = false;
      bridge.installHandler((_) async {
        called = true;
        return true;
      });
      final reply = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onChannelLevelChanged', {
            'productId': 'omao_mio',
            'sessionGeneration': 1,
          }),
        ),
        reply.complete,
      );
      expect(channel.codec.decodeEnvelope((await reply.future)!), isFalse);
      expect(called, isFalse);
    },
  );

  test(
    'controller.background-bridge.commands.propagate-platform-failure',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'failed'),
      );
      await expectLater(bridge.hide(1, 2), throwsA(isA<PlatformException>()));
      await expectLater(
        bridge.moveToBackground(1, 2),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'controller.background-bridge.commands.timeout-without-success',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(
        transport,
        operationTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(transport.dispose);
      final pending = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (_) => pending.future);
      await expectLater(bridge.hide(1, 2), throwsA(isA<TimeoutException>()));
      pending.complete();
    },
  );

  test('controller.background-bridge.hide.timeout-reuses-native-operation', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport, operationTimeout: const Duration(milliseconds: 20));
    final pending = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'hideFloatingWindow');
      calls++;
      return pending.future;
    });
    await expectLater(bridge.hide(2, 3), throwsA(isA<TimeoutException>()));
    final retry = bridge.hide(2, 3);
    expect(calls, 1);
    pending.complete(null);
    await retry;
    expect(calls, 1);
  });

  test('controller.background-bridge.invalidation.timeout-reuses-native-operation', () async {
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport, operationTimeout: const Duration(milliseconds: 20));
    final pending = Completer<Object?>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'invalidateSession');
      calls++;
      return pending.future;
    });
    await expectLater(bridge.invalidateSession(2), throwsA(isA<TimeoutException>()));
    final retry = bridge.invalidateSession(2);
    expect(calls, 1);
    pending.complete(null);
    await retry;
    expect(calls, 1);
  });

  test(
    'controller.background-bridge.permission.reports-query-and-settings-errors',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isOverlayPermissionGranted') return null;
        throw PlatformException(code: 'permission-failed');
      });
      await expectLater(bridge.isOverlayPermissionGranted(), throwsStateError);
      await expectLater(
        bridge.openOverlayPermissionSettings(),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'controller.background-bridge.identity.rejects-invalid-commands',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return null;
      });
      await expectLater(bridge.hide(0, 0), throwsArgumentError);
      await expectLater(bridge.moveToBackground(-1, 1), throwsArgumentError);
      await expectLater(bridge.invalidateSession(-1), throwsArgumentError);
      expect(calls, 0);
    },
  );
  test(
    'controller.background-bridge.snapshot.sends-identities-and-requires-sync-success',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'showFloatingWindow';
      });
      final snapshot = BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 2,
        products: [
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: 'MIO',
            connectionStatus: DeviceConnectionStatus.disconnected,
            canControl: false,
            disabledReason: BackgroundControlDisabledReason.connectionNotReady,
            channels: [],
          ),
        ],
      );
      expect(await bridge.show(snapshot), isTrue);
      await expectLater(bridge.sync(() => snapshot), throwsStateError);
      expect(calls.map((call) => call.method), [
        'showFloatingWindow',
        'syncFloatingUi',
      ]);
      for (final call in calls) {
        final payload = call.arguments as Map;
        expect(payload['sessionGeneration'], 1);
        expect(payload['activationGeneration'], 2);
        expect((payload['products'] as List).single['productId'], 'omao_mio');
      }
    },
  );

  test(
    'controller.background-bridge.response.reads-latest-queued-snapshot',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      final firstSync = Completer<Object?>();
      final sentNames = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final products = (call.arguments as Map)['products'] as List;
        sentNames.add((products.single as Map)['displayName'] as String);
        if (sentNames.length == 1) return firstSync.future;
        return true;
      });
      var displayName = 'initial';
      BackgroundControlSnapshot snapshot() => BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 2,
        products: [
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: displayName,
            connectionStatus: DeviceConnectionStatus.disconnected,
            canControl: false,
            disabledReason: BackgroundControlDisabledReason.connectionNotReady,
            channels: [],
          ),
        ],
      );
      Future<bool> send(bool accepted) => bridge.synchronizeAction(
        sessionGeneration: 1,
        activationGeneration: 2,
        accepted: accepted,
        isCurrent: () => true,
        latestSnapshot: snapshot,
      );
      final first = send(true);
      await Future<void>.delayed(Duration.zero);
      final second = send(false);
      displayName = 'latest';
      firstSync.complete(true);
      expect(await first, isTrue);
      expect(await second, isFalse);
      expect(sentNames, ['initial', 'latest']);
    },
  );

  test(
    'controller.background-bridge.response.rejects-stale-identity',
    () async {
      final transport = BackgroundDeviceControlBridge();
      final bridge = BackgroundControlBridge(transport);
      addTearDown(transport.dispose);
      var sent = false;
      messenger.setMockMethodCallHandler(channel, (_) async {
        sent = true;
        return true;
      });
      final result = await bridge.synchronizeAction(
        sessionGeneration: 1,
        activationGeneration: 2,
        accepted: true,
        isCurrent: () => false,
        latestSnapshot: () => throw StateError('stale snapshot was read'),
      );
      expect(result, isFalse);
      expect(sent, isFalse);
    },
  );
}
