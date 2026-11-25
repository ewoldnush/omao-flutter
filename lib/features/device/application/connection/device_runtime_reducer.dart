import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_connection_state.dart';
import '../facts/device_profile_fact_catalog.dart';
import 'device_runtime_catalog.dart';
import 'device_runtime_store.dart';

sealed class DeviceRuntimeEvent {
  const DeviceRuntimeEvent();
}

/// A confirmed session is always admitted as ready. Mutable connection state
/// arrives only through [RuntimeConnectionStateUpdated].
class RuntimeConnectionConfirmed extends DeviceRuntimeEvent {
  const RuntimeConnectionConfirmed({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.displayName,
    required this.isOutputAvailable,
    required this.product,
    required this.admissionProductIntent,
    required this.telemetrySupport,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final String displayName;
  final bool isOutputAvailable;
  final OmaoProductId product;
  final OmaoProductId? admissionProductIntent;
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
    this.reason = DeviceConnectionUnavailableReason.unknown,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceConnectionUnavailableReason reason;
}

class RuntimeTerminalExpiryChecked extends DeviceRuntimeEvent {
  const RuntimeTerminalExpiryChecked();
}

/// Kept temporarily for the legacy selected-device UI projection.
class RuntimeCurrentDeviceSelected extends DeviceRuntimeEvent {
  const RuntimeCurrentDeviceSelected(this.logicalDeviceId);

  final String? logicalDeviceId;
}

/// Pure reducer for accepted Device runtime facts.
class DeviceRuntimeReducer {
  const DeviceRuntimeReducer();

  static const terminalTtl = Duration(minutes: 5);
  static const terminalCapacity = 64;
  static const _unset = Object();

  DeviceRuntimeState reduce({
    required DeviceRuntimeState current,
    required DeviceRuntimeEvent event,
    required Duration now,
  }) => switch (event) {
    RuntimeConnectionConfirmed() => _confirm(current, event, now),
    RuntimeConnectionStateUpdated() => _update(current, event),
    RuntimeConnectionDisconnected() => _disconnect(current, event, now),
    RuntimeTerminalExpiryChecked() => _expireTerminals(current, now),
    RuntimeCurrentDeviceSelected() => _select(current, event),
  };

  DeviceRuntimeState _confirm(
    DeviceRuntimeState current,
    RuntimeConnectionConfirmed event,
    Duration now,
  ) {
    if (!_validKey(event.logicalDeviceId, event.connectionSessionId)) {
      return current;
    }
    final existing = current.devicesByLogicalDeviceId[event.logicalDeviceId];
    if (existing != null) {
      if (event.connectionSessionId < existing.connectionSessionId) {
        return current;
      }
      if (event.connectionSessionId == existing.connectionSessionId) {
        return current;
      }
    } else {
      final terminal =
          current.lastUnavailableByLogicalDeviceId[event.logicalDeviceId];
      if (terminal != null &&
          event.connectionSessionId <= terminal.connectionSessionId) {
        return current;
      }
    }

    final devices = Map<String, DeviceRuntimeSnapshot>.of(
        current.devicesByLogicalDeviceId,
      )
      ..[event.logicalDeviceId] = DeviceRuntimeSnapshot(
        logicalDeviceId: event.logicalDeviceId,
        connectionSessionId: event.connectionSessionId,
        connectionState: DeviceConnectionState.ready,
        displayName: event.displayName,
        isOutputAvailable: event.isOutputAvailable,
        product: event.product,
      );
    final support = Map<String, DeviceProfileTelemetrySupport>.of(
      current.telemetrySupportByLogicalDeviceId,
    )..[event.logicalDeviceId] = event.telemetrySupport;
    final intents = Map<String, OmaoProductId?>.of(
      current.admissionProductIntentByLogicalDeviceId,
    )..[event.logicalDeviceId] = event.admissionProductIntent;
    final terminals = _withoutExpired(
      current.lastUnavailableByLogicalDeviceId,
      now,
    )..remove(event.logicalDeviceId);
    return _state(
      current,
      devices: devices,
      telemetrySupport: support,
      admissionIntents: intents,
      terminals: terminals,
    );
  }

  DeviceRuntimeState _update(
    DeviceRuntimeState current,
    RuntimeConnectionStateUpdated event,
  ) {
    if (!_validKey(event.logicalDeviceId, event.connectionSessionId) ||
        !_isRuntimeState(event.connectionState)) {
      return current;
    }
    final existing = current.devicesByLogicalDeviceId[event.logicalDeviceId];
    if (existing == null ||
        existing.connectionSessionId != event.connectionSessionId) {
      return current;
    }
    final devices = Map<String, DeviceRuntimeSnapshot>.of(
        current.devicesByLogicalDeviceId,
      )
      ..[event.logicalDeviceId] = DeviceRuntimeSnapshot(
        logicalDeviceId: existing.logicalDeviceId,
        connectionSessionId: existing.connectionSessionId,
        connectionState: event.connectionState,
        displayName: event.displayName,
        isOutputAvailable: event.isOutputAvailable,
        product: existing.product,
      );
    return _state(current, devices: devices);
  }

  DeviceRuntimeState _disconnect(
    DeviceRuntimeState current,
    RuntimeConnectionDisconnected event,
    Duration now,
  ) {
    if (!_validKey(event.logicalDeviceId, event.connectionSessionId)) {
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
    final support = Map<String, DeviceProfileTelemetrySupport>.of(
      current.telemetrySupportByLogicalDeviceId,
    )..remove(event.logicalDeviceId);
    final intents = Map<String, OmaoProductId?>.of(
      current.admissionProductIntentByLogicalDeviceId,
    )..remove(event.logicalDeviceId);
    final terminals = _withoutExpired(
        current.lastUnavailableByLogicalDeviceId,
        now,
      )
      ..[event.logicalDeviceId] = DeviceTerminalEntry(
        connectionSessionId: event.connectionSessionId,
        reason: event.reason,
        terminatedAt: now,
      );
    _trimTerminals(terminals);
    return _state(
      current,
      devices: devices,
      telemetrySupport: support,
      admissionIntents: intents,
      terminals: terminals,
      currentLogicalDeviceId:
          current.currentLogicalDeviceId == event.logicalDeviceId
              ? null
              : current.currentLogicalDeviceId,
    );
  }

  DeviceRuntimeState _expireTerminals(
    DeviceRuntimeState current,
    Duration now,
  ) {
    final terminals = _withoutExpired(
      current.lastUnavailableByLogicalDeviceId,
      now,
    );
    if (terminals.length == current.lastUnavailableByLogicalDeviceId.length) {
      return current;
    }
    return _state(current, terminals: terminals);
  }

  DeviceRuntimeState _select(
    DeviceRuntimeState current,
    RuntimeCurrentDeviceSelected event,
  ) {
    if (event.logicalDeviceId != null &&
        !current.devicesByLogicalDeviceId.containsKey(event.logicalDeviceId)) {
      return current;
    }
    return _state(current, currentLogicalDeviceId: event.logicalDeviceId);
  }

  DeviceRuntimeState _state(
    DeviceRuntimeState current, {
    Map<String, DeviceRuntimeSnapshot>? devices,
    Map<String, DeviceProfileTelemetrySupport>? telemetrySupport,
    Map<String, OmaoProductId?>? admissionIntents,
    Map<String, DeviceTerminalEntry>? terminals,
    Object? currentLogicalDeviceId = _unset,
  }) => DeviceRuntimeState(
    devicesByLogicalDeviceId: devices ?? current.devicesByLogicalDeviceId,
    telemetrySupportByLogicalDeviceId:
        telemetrySupport ?? current.telemetrySupportByLogicalDeviceId,
    admissionProductIntentByLogicalDeviceId:
        admissionIntents ?? current.admissionProductIntentByLogicalDeviceId,
    lastUnavailableByLogicalDeviceId:
        terminals ?? current.lastUnavailableByLogicalDeviceId,
    currentLogicalDeviceId:
        identical(currentLogicalDeviceId, _unset)
            ? current.currentLogicalDeviceId
            : currentLogicalDeviceId as String?,
  );

  Map<String, DeviceTerminalEntry> _withoutExpired(
    Map<String, DeviceTerminalEntry> source,
    Duration now,
  ) =>
      Map<String, DeviceTerminalEntry>.of(source)
        ..removeWhere((_, entry) => now >= entry.terminatedAt + terminalTtl);

  void _trimTerminals(Map<String, DeviceTerminalEntry> terminals) {
    if (terminals.length <= terminalCapacity) return;
    final ordered =
        terminals.entries.toList()..sort(
          (left, right) =>
              left.value.terminatedAt.compareTo(right.value.terminatedAt),
        );
    for (final entry in ordered.take(terminals.length - terminalCapacity)) {
      terminals.remove(entry.key);
    }
  }

  bool _validKey(String logicalDeviceId, int connectionSessionId) =>
      logicalDeviceId.trim().isNotEmpty && connectionSessionId > 0;

  bool _isRuntimeState(DeviceConnectionState state) =>
      state == DeviceConnectionState.ready ||
      state == DeviceConnectionState.reconnecting ||
      state == DeviceConnectionState.disconnecting;
}
