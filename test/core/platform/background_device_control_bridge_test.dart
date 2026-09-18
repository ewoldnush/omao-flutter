import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/background_control');

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'core.platform.background-control.outbound.serializes-contract',
    () async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'isOverlayPermissionGranted') return null;
        if (call.method == 'showFloatingWindow') return true;
        return null;
      });
      final bridge = BackgroundDeviceControlBridge();
      addTearDown(bridge.dispose);

      expect(await bridge.isOverlayPermissionGranted(), isFalse);
      await bridge.openOverlayPermissionSettings();
      expect(await bridge.showFloatingWindow(sessionGeneration: 7), isTrue);
      await bridge.hideFloatingWindow();
      await bridge.invalidateSession(7);
      await bridge.moveAppToBackground(sessionGeneration: 7);
      await bridge.syncFloatingUi(
        sessionGeneration: 7,
        swingStatus: 'running',
        vibrationStatus: 'idle',
        isConnected: true,
      );

      expect(calls.map((call) => call.method), [
        'isOverlayPermissionGranted',
        'openOverlayPermissionSettings',
        'showFloatingWindow',
        'hideFloatingWindow',
        'invalidateSession',
        'moveAppToBackground',
        'syncFloatingUi',
      ]);
      expect(calls[2].arguments, {'sessionGeneration': 7});
      expect(calls[4].arguments, {'sessionGeneration': 7});
      expect(calls[5].arguments, {'sessionGeneration': 7});
      expect(calls[6].arguments, {
        'sessionGeneration': 7,
        'swingStatus': 'running',
        'vibrationStatus': 'idle',
        'isConnected': true,
      });
    },
  );

  test('core.platform.background-control.inbound.maps-valid-actions', () async {
    final bridge = BackgroundDeviceControlBridge();
    addTearDown(bridge.dispose);
    final actions = <BackgroundControlNativeAction>[];
    final subscription = bridge.actionStream.listen(actions.add);
    addTearDown(subscription.cancel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    for (final call in [
      const MethodCall('onChannelLevelChanged', {
        'channel': 'swing',
        'intensity': 9,
        'sessionGeneration': 4,
      }),
      const MethodCall('onOpenAppFromFloating', {'sessionGeneration': 4}),
      const MethodCall('onOverlayPermissionGranted'),
    ]) {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(call),
        (_) {},
      );
    }
    await Future<void>.delayed(Duration.zero);

    expect(actions.map((action) => action.type), [
      BackgroundControlActionType.channelLevel,
      BackgroundControlActionType.openApp,
      BackgroundControlActionType.overlayPermissionGranted,
    ]);
    expect(actions.first.channel, 'swing');
    expect(actions.first.intensity, 9);
    expect(actions.first.sessionGeneration, 4);
  });

  test('core.platform.background-control.inbound.invalid-is-ignored', () async {
    final bridge = BackgroundDeviceControlBridge();
    addTearDown(bridge.dispose);
    final actions = <BackgroundControlNativeAction>[];
    final subscription = bridge.actionStream.listen(actions.add);
    addTearDown(subscription.cancel);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    for (final call in [
      const MethodCall('onChannelLevelChanged', {'channel': 'swing'}),
      const MethodCall('onChannelLevelChanged', 3),
      const MethodCall('futureNativeMethod', {'ignored': true}),
    ]) {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(call),
        (_) {},
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(actions, isEmpty);
  });

  test('core.platform.background-control.dispose.clears-inbound-handler',
      () async {
    final bridge = BackgroundDeviceControlBridge();
    bridge.dispose();
    final reply = Completer<ByteData?>();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            const MethodCall('onOverlayPermissionGranted'),
          ),
          reply.complete,
        );
    expect(await reply.future, isNull);
  });

  test(
    'core.platform.background-control.failure-and-missing-plugin-degrade',
    () async {
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bridge = BackgroundDeviceControlBridge();
      addTearDown(bridge.dispose);

      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'overlay-failed'),
      );
      await expectLater(
        bridge.showFloatingWindow(sessionGeneration: 1),
        completes,
      );

      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      await expectLater(bridge.hideFloatingWindow(), completes);
    },
  );
}
