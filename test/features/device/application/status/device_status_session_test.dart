import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/status/device_status_provider.dart';
import 'package:omao_app/features/device/application/status/device_telemetry_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';

void main() {
  test('device.status.session.replacement-isolates-observations', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final runtime = container.read(deviceRuntimeStoreProvider.notifier);
    final telemetry = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    telemetry.bindRuntimeScope(scope);
    final subscription = container.listen(
      deviceStatusProvider('one'),
      (_, __) {},
    );
    addTearDown(subscription.close);

    void setSession(int session) {
      runtime.replace(
        DeviceRuntimeState.entries(
          entriesByLogicalDeviceId: {
            'one': DeviceRuntimeEntry(
              snapshot: DeviceRuntimeSnapshot(
                logicalDeviceId: 'one',
                connectionSessionId: session,
                connectionState: DeviceConnectionState.ready,
                displayName: 'One',
                isOutputAvailable: true,
                product: OmaoProductId.omaoOne,
              ),
              telemetrySupport: const DeviceProfileTelemetrySupport(
                batteryLevel: true,
                remainingTime: true,
              ),
              admissionProductIntent: null,
            ),
          },
        ),
      );
    }

    setSession(1);
    telemetry.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(50),
      ),
      scope: scope,
    );
    expect(
      container.read(deviceStatusProvider('one')).batteryLevel,
      isA<DeviceStatusAvailable<int>>().having(
        (value) => value.value,
        'value',
        50,
      ),
    );

    setSession(2);
    expect(
      container.read(deviceStatusProvider('one')).batteryLevel,
      isA<DeviceStatusNotObserved<int>>(),
    );
    telemetry.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 2,
        batteryLevel: DeviceTelemetryAvailable(80),
      ),
      scope: scope,
    );
    expect(
      container.read(deviceStatusProvider('one')).batteryLevel,
      isA<DeviceStatusNotObserved<int>>(),
    );
    telemetry.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 2,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(0),
      ),
      scope: scope,
    );
    expect(
      container.read(deviceStatusProvider('one')).batteryLevel,
      isA<DeviceStatusAvailable<int>>().having(
        (value) => value.value,
        'value',
        0,
      ),
    );

    runtime.replace(DeviceRuntimeState.empty());
    expect(
      container.read(deviceStatusProvider('one')).batteryLevel,
      isA<DeviceStatusUnavailable<int>>().having(
        (value) => value.reason,
        'reason',
        DeviceStatusUnavailableReason.deviceMissing,
      ),
    );
  });

  test(
    'device.status.remaining-time.reports-value-pending-and-read-failure',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final runtime = container.read(deviceRuntimeStoreProvider.notifier);
      final telemetry = container.read(deviceTelemetryStoreProvider.notifier);
      final scope = Object();
      telemetry.bindRuntimeScope(scope);

      expect(
        container.read(deviceStatusProvider('one')).remainingTime,
        isA<DeviceStatusUnavailable<int>>().having(
          (value) => value.reason,
          'reason',
          DeviceStatusUnavailableReason.deviceMissing,
        ),
      );

      runtime.replace(
        DeviceRuntimeState.entries(
          entriesByLogicalDeviceId: {
            'one': const DeviceRuntimeEntry(
              snapshot: DeviceRuntimeSnapshot(
                logicalDeviceId: 'one',
                connectionSessionId: 7,
                connectionState: DeviceConnectionState.ready,
                displayName: 'One',
                isOutputAvailable: true,
                product: OmaoProductId.omaoOne,
              ),
              telemetrySupport: DeviceProfileTelemetrySupport(
                batteryLevel: true,
                remainingTime: true,
              ),
              admissionProductIntent: null,
            ),
          },
        ),
      );
      expect(
        container.read(deviceStatusProvider('one')).remainingTime,
        isA<DeviceStatusNotObserved<int>>(),
      );

      telemetry.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
        scope: scope,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 1,
          remainingTimeMinutes: DeviceTelemetryAvailable(24),
        ),
      );
      expect(
        container.read(deviceStatusProvider('one')).remainingTime,
        isA<DeviceStatusAvailable<int>>().having(
          (value) => value.value,
          'value',
          24,
        ),
      );

      telemetry.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: 7,
        scope: scope,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 2,
          remainingTimeMinutes: DeviceTelemetryReadFailed(
            DeviceTelemetryFailure(
              DeviceStatusReadFailureReason.transportReadFailed,
            ),
          ),
        ),
      );
      expect(
        container.read(deviceStatusProvider('one')).remainingTime,
        isA<DeviceStatusReadFailed<int>>().having(
          (value) => value.reason,
          'reason',
          DeviceStatusReadFailureReason.transportReadFailed,
        ),
      );
    },
  );
}
