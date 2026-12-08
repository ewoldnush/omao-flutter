import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_coordinator_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_window_session_provider.dart';
import 'package:omao_app/features/controller/application/services/background_control_bridge.dart';
import 'package:omao_app/features/controller/application/services/background_control_coordinator.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('controller.background-owner.account-change.cleanup-waits-for-explicit-retry', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('com.omao/background_control');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var invalidations = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isOverlayPermissionGranted') return false;
      if (call.method == 'invalidateSession') {
        invalidations++;
        if (invalidations == 1) throw PlatformException(code: 'CLEANUP_FAILED');
      }
      return null;
    });
    final lifecycle = SessionLifecycle()..beginSession('first');
    addTearDown(lifecycle.dispose);
    final transport = BackgroundDeviceControlBridge();
    addTearDown(transport.dispose);
    final bridge = BackgroundControlBridge(transport);
    final products = [BackgroundControlProduct(
      productId: OmaoProductId.omaoMio,
      displayName: 'MIO',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'mio',
      connectionSessionId: 1,
      canControl: true,
      channels: [],
    )];
    final container = ProviderContainer(overrides: [
      sessionLifecycleProvider.overrideWithValue(lifecycle),
      backgroundControlProductsProvider.overrideWithValue(products),
      backgroundCoordinatorFactoryProvider.overrideWithValue((lease, onState, onFailure) =>
          BackgroundControlCoordinator(
            bridge: bridge,
            createSession: (_) => throw StateError('Permission not granted'),
            isLeaseCurrent: () => lease.isCurrent,
            onState: onState,
            onFailure: onFailure,
          )),
    ]);
    addTearDown(container.dispose);
    container.read(backgroundControlCoordinatorProvider);
    final owner = container.read(backgroundControlCoordinatorProvider.notifier);
    await owner.requestEnable(OmaoProductId.omaoMio);
    final termination = lifecycle.beginTermination(SessionTerminationReason.accountSwitch);
    await owner.terminateSessionControl();
    expect(invalidations, 1);
    expect(container.read(backgroundControlCoordinatorProvider).phase, BackgroundControlPhase.cleanupFailed);
    lifecycle.completeTermination(termination);
    lifecycle.beginSession('second');
    await Future<void>.delayed(Duration.zero);
    expect(invalidations, 1);
    expect(container.read(backgroundControlCoordinatorProvider).phase, BackgroundControlPhase.cleanupFailed);
    await owner.retryCleanup();
    expect(invalidations, 2);
    expect(container.read(backgroundControlCoordinatorProvider).phase, BackgroundControlPhase.off);
  });
}
