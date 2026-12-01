import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test('controller.state.product-targets.project-independent-runtimes', () {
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
                  connectionSessionId: 1,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'ONE',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoOne,
                ),
                telemetrySupport: null,
                admissionProductIntent: null,
              ),
              'mio': DeviceRuntimeEntry(
                snapshot: DeviceRuntimeSnapshot(
                  logicalDeviceId: 'mio',
                  connectionSessionId: 2,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'MIO',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoMio,
                ),
                telemetrySupport: null,
                admissionProductIntent: null,
              ),
            },
          ),
        );
    expect(
      container
          .read(controllerProductDeviceContextProvider(OmaoProductId.omaoOne))
          .runtime
          ?.logicalDeviceId,
      'one',
    );
    expect(
      container
          .read(controllerProductDeviceContextProvider(OmaoProductId.omaoMio))
          .runtime
          ?.connectionSessionId,
      2,
    );
  });

  test(
    'controller.state.product-targets.rejects-ambiguous-product-runtime',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState.entries(
              entriesByLogicalDeviceId: const {
                'one-a': DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'one-a',
                    connectionSessionId: 1,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'ONE A',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
                'one-b': DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'one-b',
                    connectionSessionId: 2,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'ONE B',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
              },
            ),
          );

      final context = container.read(
        controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
      );
      expect(context.runtime, isNull);
      expect(context.isOutputAvailable, isFalse);
    },
  );

  test(
    'controller.state.product-targets.tolerates-unavailable-context-during-disconnect',
    () {
      const selected = ControllerSelectedDeviceContext(
        logicalDeviceId: 'mio',
        runtime: DeviceRuntimeSnapshot(
          logicalDeviceId: 'mio',
          connectionSessionId: 3,
          connectionState: DeviceConnectionState.ready,
          displayName: 'MIO',
          isOutputAvailable: true,
          product: OmaoProductId.omaoMio,
        ),
        target: DeviceTargetUnavailable(
          DeviceTargetUnavailableReason.outputUnavailable,
        ),
        context: AsyncData(
          DeviceContextUnavailable(
            logicalDeviceId: 'mio',
            reason: DeviceContextUnavailableReason.bindingNotFound,
          ),
        ),
      );

      expect(selected.product, OmaoProductId.omaoMio);
      expect(selected.capability, isNull);
      expect(selected.configurationScope, isNull);
    },
  );
}
