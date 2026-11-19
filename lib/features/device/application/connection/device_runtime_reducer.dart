import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import '../facts/device_profile_fact_catalog.dart';
import 'device_runtime_catalog.dart';
import 'device_runtime_store.dart';

sealed class DeviceRuntimeEvent {
  const DeviceRuntimeEvent();
}

class RuntimeConnectionConfirmed extends DeviceRuntimeEvent {
  const RuntimeConnectionConfirmed({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.connectionState,
    required this.displayName,
    required this.isOutputAvailable,
    required this.product,
    this.telemetrySupport = const DeviceProfileTelemetrySupport(
      batteryLevel: true,
      remainingTime: true,
    ),
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceConnectionState connectionState;
  final String displayName;
  final bool isOutputAvailable;
  final OmaoProductId product;
  final DeviceProfileTelemetrySupport telemetrySupport;
}

class RuntimeConnectionStateUpdated extends DeviceRuntimeEvent {
  const RuntimeConnectionStateUpdated({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.connectionState,
    required this.displayName,
    required this.isOutputAvailable,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceConnectionState connectionState;
  final String displayName;
  final bool isOutputAvailable;
}

class RuntimeConnectionDisconnected extends DeviceRuntimeEvent {
  const RuntimeConnectionDisconnected({
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
}

class RuntimeCurrentDeviceSelected extends DeviceRuntimeEvent {
  const RuntimeCurrentDeviceSelected(this.logicalDeviceId);

  final String? logicalDeviceId;
}

/// Pure reducer for accepted Device runtime facts.
class DeviceRuntimeReducer {
  const DeviceRuntimeReducer();

  DeviceRuntimeState reduce({
    required DeviceRuntimeState current,
    required DeviceRuntimeEvent event,
  }) => switch (event) {
    RuntimeConnectionConfirmed() => _confirm(current, event),
    RuntimeConnectionStateUpdated() => _update(current, event),
    RuntimeConnectionDisconnected() => _disconnect(current, event),
    RuntimeCurrentDeviceSelected() => _select(current, event),
  };

  DeviceRuntimeState _confirm(
    DeviceRuntimeState current,
    RuntimeConnectionConfirmed event,
  ) {
    if (event.logicalDeviceId.trim().isEmpty ||
        event.connectionSessionId <= 0) {
      return current;
    }
    final existing = current.devicesByLogicalDeviceId[event.logicalDeviceId];
    if (existing != null &&
        existing.connectionSessionId > event.connectionSessionId) {
      return current;
    }
    final devices = Map<String, DeviceRuntimeSnapshot>.of(
      current.devicesByLogicalDeviceId,
    );
    final telemetrySupport = Map<String, DeviceProfileTelemetrySupport>.of(
      current.telemetrySupportByLogicalDeviceId,
    );
    devices[event.logicalDeviceId] = DeviceRuntimeSnapshot(
      logicalDeviceId: event.logicalDeviceId,
      connectionSessionId: event.connectionSessionId,
      connectionState: event.connectionState,
      displayName: event.displayName,
      isOutputAvailable: event.isOutputAvailable,
      product: event.product,
    );
    telemetrySupport[event.logicalDeviceId] = event.telemetrySupport;
    return DeviceRuntimeState(
      devicesByLogicalDeviceId: devices,
      telemetrySupportByLogicalDeviceId: telemetrySupport,
      currentLogicalDeviceId: current.currentLogicalDeviceId,
    );
  }

  DeviceRuntimeState _update(
    DeviceRuntimeState current,
    RuntimeConnectionStateUpdated event,
  ) {
    if (event.logicalDeviceId.trim().isEmpty ||
        event.connectionSessionId <= 0) {
      return current;
    }
    final existing = current.devicesByLogicalDeviceId[event.logicalDeviceId];
    if (existing == null ||
        existing.connectionSessionId != event.connectionSessionId) {
      return current;
    }
    final devices = Map<String, DeviceRuntimeSnapshot>.of(
      current.devicesByLogicalDeviceId,
    );
    devices[event.logicalDeviceId] = DeviceRuntimeSnapshot(
      logicalDeviceId: existing.logicalDeviceId,
      connectionSessionId: existing.connectionSessionId,
      connectionState: event.connectionState,
      displayName: event.displayName,
      isOutputAvailable: event.isOutputAvailable,
      product: existing.product,
    );
    return DeviceRuntimeState(
      devicesByLogicalDeviceId: devices,
      telemetrySupportByLogicalDeviceId:
          current.telemetrySupportByLogicalDeviceId,
      currentLogicalDeviceId: current.currentLogicalDeviceId,
    );
  }

  DeviceRuntimeState _disconnect(
    DeviceRuntimeState current,
    RuntimeConnectionDisconnected event,
  ) {
    if (event.logicalDeviceId.trim().isEmpty ||
        event.connectionSessionId <= 0) {
      return current;
    }
    final existing = current.devicesByLogicalDeviceId[event.logicalDeviceId];
    if (existing == null ||
        existing.connectionSessionId != event.connectionSessionId) {
      return current;
    }
    final devices = Map<String, DeviceRuntimeSnapshot>.of(
      current.devicesByLogicalDeviceId,
    )..remove(event.logicalDeviceId);
    final telemetrySupport = Map<String, DeviceProfileTelemetrySupport>.of(
      current.telemetrySupportByLogicalDeviceId,
    )..remove(event.logicalDeviceId);
    return DeviceRuntimeState(
      devicesByLogicalDeviceId: devices,
      telemetrySupportByLogicalDeviceId: telemetrySupport,
      currentLogicalDeviceId:
          current.currentLogicalDeviceId == event.logicalDeviceId
          ? null
          : current.currentLogicalDeviceId,
    );
  }

  DeviceRuntimeState _select(
    DeviceRuntimeState current,
    RuntimeCurrentDeviceSelected event,
  ) {
    if (event.logicalDeviceId != null &&
        !current.devicesByLogicalDeviceId.containsKey(event.logicalDeviceId)) {
      return current;
    }
    return DeviceRuntimeState(
      devicesByLogicalDeviceId: current.devicesByLogicalDeviceId,
      telemetrySupportByLogicalDeviceId:
          current.telemetrySupportByLogicalDeviceId,
      currentLogicalDeviceId: event.logicalDeviceId,
    );
  }
}
