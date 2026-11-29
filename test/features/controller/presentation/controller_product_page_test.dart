import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test(
    'controller.product-page.fixture.uses-controller-local-runtime-target',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState.entries(
              entriesByLogicalDeviceId: const {
                'one': DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'one',
                    connectionSessionId: 4,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'ONE',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
              },
            ),
          );
      container.read(controllerSelectedLogicalDeviceIdProvider.notifier).state =
          'one';

      final runtime = container.read(controllerSelectedDeviceRuntimeProvider);
      expect(runtime?.logicalDeviceId, 'one');
      expect(runtime?.connectionSessionId, 4);
    },
  );
}
