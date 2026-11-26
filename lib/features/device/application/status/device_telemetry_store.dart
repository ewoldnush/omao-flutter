import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/device_runtime_store.dart';
import '../facts/device_telemetry_fact_mapper.dart';

typedef DeviceTelemetrySessionKey =
    ({String logicalDeviceId, int connectionSessionId});

class DeviceTelemetryStoreState {
  DeviceTelemetryStoreState({
    Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts> factsBySession =
        const {},
    Map<DeviceTelemetrySessionKey, _FieldRevisions> revisionsBySession =
        const {},
  }) : factsBySession = Map.unmodifiable(factsBySession),
       revisionsBySession = Map.unmodifiable(revisionsBySession);

  final Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts> factsBySession;
  final Map<DeviceTelemetrySessionKey, _FieldRevisions> revisionsBySession;

  DeviceTelemetryFacts? factsOf(
    String logicalDeviceId,
    int connectionSessionId,
  ) =>
      factsBySession[(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connectionSessionId,
      )];
}

class _FieldRevisions {
  const _FieldRevisions({this.batteryLevel = 0, this.remainingTime = 0});

  final int batteryLevel;
  final int remainingTime;
}

class DeviceTelemetryStore extends Notifier<DeviceTelemetryStoreState> {
  @override
  DeviceTelemetryStoreState build() => DeviceTelemetryStoreState();

  void applyPatch({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceTelemetryPatch patch,
  }) {
    if (patch.isEmpty || patch.sourceRevision <= 0) return;
    final current = ref
        .read(deviceRuntimeStoreProvider)
        .entriesByLogicalDeviceId[logicalDeviceId];
    if (current?.snapshot.connectionSessionId != connectionSessionId) return;
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    final previousFacts = state.factsBySession[key] ??
        const DeviceTelemetryFacts();
    final previousRevisions = state.revisionsBySession[key] ??
        const _FieldRevisions();
    final acceptsBattery =
        patch.batteryLevel != null &&
        patch.sourceRevision > previousRevisions.batteryLevel;
    final acceptsRemaining =
        patch.remainingTimeMinutes != null &&
        patch.sourceRevision > previousRevisions.remainingTime;
    if (!acceptsBattery && !acceptsRemaining) return;
    final next = Map<DeviceTelemetrySessionKey, DeviceTelemetryFacts>.of(
      state.factsBySession,
    );
    next[key] = DeviceTelemetryFacts(
      batteryLevel:
          acceptsBattery ? patch.batteryLevel : previousFacts.batteryLevel,
      remainingTimeMinutes: acceptsRemaining
          ? patch.remainingTimeMinutes
          : previousFacts.remainingTimeMinutes,
    );
    final revisions = Map<DeviceTelemetrySessionKey, _FieldRevisions>.of(
      state.revisionsBySession,
    )..[key] = _FieldRevisions(
        batteryLevel: acceptsBattery
            ? patch.sourceRevision
            : previousRevisions.batteryLevel,
        remainingTime: acceptsRemaining
            ? patch.sourceRevision
            : previousRevisions.remainingTime,
      );
    state = DeviceTelemetryStoreState(
      factsBySession: next,
      revisionsBySession: revisions,
    );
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
    final revisions = Map<DeviceTelemetrySessionKey, _FieldRevisions>.of(
      state.revisionsBySession,
    )..remove(key);
    state = DeviceTelemetryStoreState(
      factsBySession: next,
      revisionsBySession: revisions,
    );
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
    final revisions = Map<DeviceTelemetrySessionKey, _FieldRevisions>.of(
      state.revisionsBySession,
    )..removeWhere(
        (key, _) =>
            key.logicalDeviceId == logicalDeviceId &&
            key.connectionSessionId < beforeConnectionSessionId,
      );
    state = DeviceTelemetryStoreState(
      factsBySession: next,
      revisionsBySession: revisions,
    );
  }
}

final deviceTelemetryStoreProvider =
    NotifierProvider<DeviceTelemetryStore, DeviceTelemetryStoreState>(
      DeviceTelemetryStore.new,
    );
