import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart';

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

  test(
    'core.platform.background-control.transport.propagates-platform-errors',
    () async {
      final bridge = BackgroundDeviceControlBridge();
      addTearDown(bridge.dispose);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'failed'),
      );
      await expectLater(
        bridge.invokeMultiProduct<void>('hideFloatingWindow', {
          'sessionGeneration': 1,
          'activationGeneration': 2,
        }),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'core.platform.background-control.unhandled-event.rejects-operation',
    () async {
      final bridge = BackgroundDeviceControlBridge();
      addTearDown(bridge.dispose);
      final reply = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onChannelLevelChanged'),
        ),
        reply.complete,
      );
      expect(channel.codec.decodeEnvelope((await reply.future)!), isFalse);
    },
  );

  test(
    'core.platform.background-control.dispose.clears-inbound-handler',
    () async {
      final bridge = BackgroundDeviceControlBridge();
      bridge.dispose();
      final reply = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('onOverlayPermissionGranted'),
        ),
        reply.complete,
      );
      expect(await reply.future, isNull);
    },
  );
}
