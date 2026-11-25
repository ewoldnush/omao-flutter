import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import '../facts/device_profile_fact_catalog.dart';
import 'device_connection_policy.dart';
import 'device_runtime_catalog.dart';

/// Business reason retained for a recently terminated exact session.
enum DeviceConnectionUnavailableReason {
  userDisconnected,
  recoveryExhausted,
  adapterUnavailable,
  transportFailed,
  linkLost,
  unknown,
}

class DeviceTerminalEntry {
  const DeviceTerminalEntry({
    required this.connectionSessionId,
    required this.reason,
    required this.terminatedAt,
  });

  final int connectionSessionId;
  final DeviceConnectionUnavailableReason reason;
  final Duration terminatedAt;
}

/// Immutable, Device-owned directory of accepted runtime connections.
class DeviceRuntimeState {
  DeviceRuntimeState({
    required Map<String, DeviceRuntimeSnapshot> devicesByLogicalDeviceId,
    Map<String, DeviceProfileTelemetrySupport>
        telemetrySupportByLogicalDeviceId =
        const {},
    Map<String, OmaoProductId?> admissionProductIntentByLogicalDeviceId =
        const {},
    Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId =
        const {},
    this.currentLogicalDeviceId,
  }) : devicesByLogicalDeviceId =
           Map<String, DeviceRuntimeSnapshot>.unmodifiable(
             devicesByLogicalDeviceId,
           ),
       telemetrySupportByLogicalDeviceId =
           Map<String, DeviceProfileTelemetrySupport>.unmodifiable(
             telemetrySupportByLogicalDeviceId,
           ),
       admissionProductIntentByLogicalDeviceId =
           Map<String, OmaoProductId?>.unmodifiable(
             admissionProductIntentByLogicalDeviceId,
           ),
       lastUnavailableByLogicalDeviceId =
           Map<String, DeviceTerminalEntry>.unmodifiable(
             lastUnavailableByLogicalDeviceId,
           );

  factory DeviceRuntimeState.empty() =>
      DeviceRuntimeState(devicesByLogicalDeviceId: const {});

  final Map<String, DeviceRuntimeSnapshot> devicesByLogicalDeviceId;
  final Map<String, DeviceProfileTelemetrySupport>
  telemetrySupportByLogicalDeviceId;
  final Map<String, OmaoProductId?> admissionProductIntentByLogicalDeviceId;
  final Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId;
  final String? currentLogicalDeviceId;

  DeviceProfileTelemetrySupport? telemetrySupportOf(String logicalDeviceId) =>
      telemetrySupportByLogicalDeviceId[logicalDeviceId];

  OmaoProductId? admissionProductIntentOf(String logicalDeviceId) =>
      admissionProductIntentByLogicalDeviceId[logicalDeviceId];
}

/// The sole writable holder of Device-confirmed runtime facts.
class DeviceRuntimeStore extends Notifier<DeviceRuntimeState> {
  @override
  DeviceRuntimeState build() => DeviceRuntimeState.empty();

  /// Used only by the Coordinator/Reducer pipeline.
  void replace(DeviceRuntimeState next) =>
      state = DeviceRuntimeState(
        devicesByLogicalDeviceId: next.devicesByLogicalDeviceId,
        telemetrySupportByLogicalDeviceId:
            next.telemetrySupportByLogicalDeviceId,
        admissionProductIntentByLogicalDeviceId:
            next.admissionProductIntentByLogicalDeviceId,
        lastUnavailableByLogicalDeviceId: next.lastUnavailableByLogicalDeviceId,
        currentLogicalDeviceId: next.currentLogicalDeviceId,
      );

  DeviceRuntimeSummary summary() {
    final active = <OmaoProductId, Set<String>>{};
    for (final device in state.devicesByLogicalDeviceId.values) {
      if (device.connectionState == DeviceConnectionState.offline) continue;
      final product = device.product;
      if (product == null) continue;
      (active[product] ??= <String>{}).add(device.logicalDeviceId);
    }
    return DeviceRuntimeSummary(
      activeLogicalDeviceIdsByProduct: Map.unmodifiable(
        active.map(
          (product, ids) => MapEntry(product, Set<String>.unmodifiable(ids)),
        ),
      ),
    );
  }
}

final deviceRuntimeStoreProvider =
    NotifierProvider<DeviceRuntimeStore, DeviceRuntimeState>(
      DeviceRuntimeStore.new,
    );
