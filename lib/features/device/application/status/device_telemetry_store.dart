import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../facts/device_telemetry_fact_mapper.dart';

typedef DeviceTelemetrySessionKey =
    ({String logicalDeviceId, int connectionSessionId});

class DeviceTelemetryStoreState {
  DeviceTelemetryStoreState({
    Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts> factsBySession =
        const {},
  }) : factsBySession = Map.unmodifiable(factsBySession);

  final Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts> factsBySession;

  DeviceTelemetryFacts? factsOf(
    String logicalDeviceId,
    int connectionSessionId,
  ) =>
      factsBySession[(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      )];
}

class DeviceTelemetryStore extends Notifier<DeviceTelemetryStoreState> {
  @override
  DeviceTelemetryStoreState build() => DeviceTelemetryStoreState();

  void applyPatch({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceTelemetryPatch patch,
  }) {
    if (patch.isEmpty) return;
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    final next = Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts>.of(
      state.factsBySession,
    );
    next[key] = (next[key] ?? const DeviceTelemetryFacts()).merge(patch);
    state = DeviceTelemetryStoreState(factsBySession: next);
  }

  void removeExactSession({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    if (!state.factsBySession.containsKey(key)) return;
    final next = Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts>.of(
      state.factsBySession,
    )..remove(key);
    state = DeviceTelemetryStoreState(factsBySession: next);
  }

  /// Removes stale facts after a newer session atomically replaces a logical
  /// device in the runtime catalog. The current/newer session is preserved.
  void removeOlderSessions({
    required String logicalDeviceId,
    required int beforeConnectionSessionId,
  }) {
    final next = Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts>.of(
      state.factsBySession,
    );
    next.removeWhere(
      (key, _) =>
          key.logicalDeviceId == logicalDeviceId &&
          key.connectionSessionId < beforeConnectionSessionId,
    );
    if (next.length == state.factsBySession.length) return;
    state = DeviceTelemetryStoreState(factsBySession: next);
  }
}

final deviceTelemetryStoreProvider =
    NotifierProvider<DeviceTelemetryStore, DeviceTelemetryStoreState>(
      DeviceTelemetryStore.new,
    );
