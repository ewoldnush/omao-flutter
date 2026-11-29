import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  test('device.runtime-catalog.availability-projects-runtime-and-terminal', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final clock = container.read(deviceRuntimeClockProvider);
    final store = container.read(deviceRuntimeStoreProvider.notifier);

    store.replace(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: const {
          'one': DeviceRuntimeEntry(
            snapshot: _runtime,
            telemetrySupport: null,
            admissionProductIntent: null,
          ),
        },
      ),
    );
    expect(
      container.read(deviceConnectionAvailabilityProvider('one')),
      isA<DeviceConnectionAvailable>().having(
        (availability) => availability.runtime.connectionSessionId,
        'session',
        4,
      ),
    );

    store.replace(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: const {},
        lastUnavailableByLogicalDeviceId: {
          'one': DeviceTerminalEntry(
            connectionSessionId: 4,
            reason: DeviceConnectionUnavailableReason.linkLost,
            terminatedAt: clock.now,
          ),
        },
      ),
    );
    expect(
      container.read(deviceConnectionAvailabilityProvider('one')),
      isA<DeviceConnectionUnavailable>()
          .having(
            (availability) => availability.reason,
            'reason',
            DeviceConnectionUnavailableReason.linkLost,
          )
          .having(
            (availability) => availability.connectionSessionId,
            'session',
            4,
          ),
    );
    expect(
      container.read(deviceConnectionAvailabilityProvider('unknown')),
      isA<DeviceConnectionUnavailable>()
          .having(
            (availability) => availability.reason,
            'reason',
            DeviceConnectionUnavailableReason.unknown,
          )
          .having(
            (availability) => availability.connectionSessionId,
            'session',
            isNull,
          ),
    );
  });
}

const _runtime = DeviceRuntimeSnapshot(
  logicalDeviceId: 'one',
  connectionSessionId: 4,
  connectionState: DeviceConnectionState.reconnecting,
  displayName: 'One',
  isOutputAvailable: false,
  product: OmaoProductId.omaoOne,
);
