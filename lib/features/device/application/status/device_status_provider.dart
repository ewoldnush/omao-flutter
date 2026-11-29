import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/device_connection_state.dart';
import '../../domain/models/device_status.dart';
import '../connection/device_runtime_catalog.dart';
import '../connection/device_runtime_store.dart';
import '../facts/device_profile_fact_catalog.dart';
import '../facts/device_telemetry_fact_mapper.dart';
import 'device_telemetry_store.dart';

/// Stateless projection from exact-session runtime and telemetry facts.
class DeviceStatusResolver {
  const DeviceStatusResolver();

  DeviceStatusSnapshot resolve({
    required DeviceRuntimeSnapshot? runtime,
    required DeviceProfileTelemetrySupport? telemetrySupport,
    required DeviceTelemetryFacts? telemetry,
  }) {
    if (runtime == null) {
      return _unavailable(DeviceStatusUnavailableReason.deviceMissing);
    }
    if (runtime.connectionState != DeviceConnectionState.ready) {
      return _unavailable(DeviceStatusUnavailableReason.connectionNotReady);
    }
    // A ready runtime entry is created only from confirmed profile facts.
    if (telemetrySupport == null) {
      return _unavailable(DeviceStatusUnavailableReason.deviceMissing);
    }
    return DeviceStatusSnapshot(
      batteryLevel: _resolveField(
        supported: telemetrySupport.batteryLevel,
        observation: telemetry?.batteryLevel,
      ),
      remainingTime: _resolveField(
        supported: telemetrySupport.remainingTime,
        observation: telemetry?.remainingTimeMinutes,
      ),
    );
  }

  DeviceStatusSnapshot _unavailable(DeviceStatusUnavailableReason reason) =>
      DeviceStatusSnapshot(
        batteryLevel: DeviceStatusUnavailable<int>(reason),
        remainingTime: DeviceStatusUnavailable<int>(reason),
      );

  DeviceStatusValue<int> _resolveField({
    required bool supported,
    required DeviceTelemetryObservation<int>? observation,
  }) {
    if (!supported) return const DeviceStatusUnsupported<int>();
    return switch (observation) {
      null => const DeviceStatusNotObserved<int>(),
      DeviceTelemetryAvailable(:final value) => DeviceStatusAvailable(value),
      DeviceTelemetryReadFailed(:final failure) => DeviceStatusReadFailed(
        failure.kind,
      ),
    };
  }
}

const _deviceStatusResolver = DeviceStatusResolver();

/// The independent Device status-read entry point for one logical device.
final deviceStatusProvider = Provider.family<DeviceStatusSnapshot, String>((
  ref,
  logicalDeviceId,
) {
  final runtimeState = ref.watch(deviceRuntimeStoreProvider);
  // Runtime entries are the atomic Device fact source. Do not project the
  // compatibility snapshot map here: support facts and the exact session must
  // come from the same admitted entry.
  final entry = runtimeState.entriesByLogicalDeviceId[logicalDeviceId];
  final runtime = entry?.snapshot;
  final telemetry =
      runtime == null
          ? null
          : ref.watch(
            deviceTelemetryStoreProvider.select(
              (state) =>
                  state.factsOf(logicalDeviceId, runtime.connectionSessionId),
            ),
          );
  return _deviceStatusResolver.resolve(
    runtime: runtime,
    telemetrySupport: entry?.telemetrySupport,
    telemetry: telemetry,
  );
});
