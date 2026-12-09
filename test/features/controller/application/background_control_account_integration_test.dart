import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_coordinator_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'controller.background-window.cleanup.blocks-new-account-until-retry',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      var invalidations = 0;
      var shows = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'isOverlayPermissionGranted':
          case 'syncFloatingUi':
            return true;
          case 'showFloatingWindow':
            shows++;
            return true;
          case 'moveAppToBackground':
            final args = Map<String, Object?>.from(call.arguments as Map)
              ..['visibility'] = 'background';
            await messenger.handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                MethodCall('onFloatingHostVisibilityChanged', args),
              ),
              (_) {},
            );
            return null;
          case 'invalidateSession':
            invalidations++;
            if (invalidations == 1) {
              throw PlatformException(code: 'CLEANUP_FAILED');
            }
            return null;
        }
        return null;
      });
      final lifecycle = SessionLifecycle()..beginSession('first');
      addTearDown(lifecycle.dispose);
      final container = ProviderContainer(
        overrides: [
          sessionLifecycleProvider.overrideWithValue(lifecycle),
          backgroundControlProductsProvider.overrideWithValue([
            BackgroundControlProduct(
              productId: OmaoProductId.omaoMio,
              displayName: 'MIO',
              connectionStatus: DeviceConnectionStatus.connected,
              canControl: true,
              logicalDeviceId: 'mio',
              connectionSessionId: 1,
              channels: [],
            ),
          ]),
        ],
      );
      addTearDown(container.dispose);
      final owner = container.read(
        backgroundControlCoordinatorProvider.notifier,
      );
      await owner.requestEnable(OmaoProductId.omaoMio);
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      final old = owner.permissionToken!;
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.accountSwitch,
      );
      await owner.terminateSessionControl();
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.cleanupFailed,
      );
      lifecycle.completeTermination(termination);
      lifecycle.beginSession('second');
      await owner.requestEnable(OmaoProductId.omaoMio);
      expect(shows, 1);
      expect(invalidations, 1);
      await owner.retryCleanup();
      expect(invalidations, 2);
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.off,
      );
      await owner.requestEnable(OmaoProductId.omaoMio);
      expect(shows, 2);
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      final result = Completer<bool>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onOpenAppFromFloating', {
            'sessionGeneration': old.$1,
            'activationGeneration': old.$2,
          }),
        ),
        (reply) =>
            result.complete(channel.codec.decodeEnvelope(reply!) as bool),
      );
      expect(await result.future, isFalse);
      expect(
        container.read(backgroundControlCoordinatorProvider).phase,
        BackgroundControlPhase.on,
      );
      await owner.close();
    },
  );
}
