import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../connection/device_runtime_store.dart';
import '../facts/device_telemetry_fact_mapper.dart';

typedef DeviceTelemetrySessionKey =
    ({String logicalDeviceId, int connectionSessionId});

class DeviceTelemetryStoreState {
  DeviceTelemetryStoreState() : _records = const {};

  DeviceTelemetryStoreState._({
    Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord> records =
        const {},
  }) : _records = Map.unmodifiable(records);

  /// Facts and their accepted source revisions deliberately share one record.
  /// No observer can ever see a fact written without its matching watermark.
  final Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord> _records;

  DeviceTelemetryFacts? factsOf(
    String logicalDeviceId,
    int connectionSessionId,
  ) =>
      _records[(
            logicalDeviceId: logicalDeviceId,
            connectionSessionId: connectionSessionId,
          )]
          ?.facts;
}

class _DeviceTelemetrySessionRecord {
  const _DeviceTelemetrySessionRecord({
    required this.facts,
    this.batteryLevelRevision = 0,
    this.remainingTimeRevision = 0,
  });

  final DeviceTelemetryFacts facts;
  final int batteryLevelRevision;
  final int remainingTimeRevision;
}

class DeviceTelemetryStore extends Notifier<DeviceTelemetryStoreState> {
  Object? _boundRuntimeScope;

  @override
  DeviceTelemetryStoreState build() => DeviceTelemetryStoreState();

  /// Binds this Store to the current Device composition by object identity.
  void bindRuntimeScope(Object scope) {
    if (_boundRuntimeScope != null && !identical(_boundRuntimeScope, scope)) {
      throw StateError('Telemetry Store scope is already bound');
    }
    if (_boundRuntimeScope == null && state._records.isNotEmpty) {
      throw StateError('Telemetry Store must be empty before binding a scope');
    }
    _boundRuntimeScope = scope;
  }

  void clearRuntimeScope(Object scope) {
    if (!identical(_boundRuntimeScope, scope)) return;
    _boundRuntimeScope = null;
    if (state._records.isNotEmpty) state = DeviceTelemetryStoreState();
  }

  bool _acceptsScope(Object scope) => identical(_boundRuntimeScope, scope);

  void applyPatch({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceTelemetryPatch patch,
    required Object scope,
  }) {
    if (!_acceptsScope(scope)) return;
    if (patch.isEmpty || patch.sourceRevision <= 0) return;
    final current =
        ref
            .read(deviceRuntimeStoreProvider)
            .entriesByLogicalDeviceId[logicalDeviceId];
    if (current?.snapshot.connectionSessionId != connectionSessionId) return;
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    final previous =
        state._records[key] ??
        const _DeviceTelemetrySessionRecord(facts: DeviceTelemetryFacts());
    final acceptsBattery =
        patch.batteryLevel != null &&
        patch.sourceRevision > previous.batteryLevelRevision;
    final acceptsRemaining =
        patch.remainingTimeMinutes != null &&
        patch.sourceRevision > previous.remainingTimeRevision;
    if (!acceptsBattery && !acceptsRemaining) return;
    final records = Map<
        DeviceTelemetrySessionKey,
        _DeviceTelemetrySessionRecord
      >.of(state._records)
      ..[key] = _DeviceTelemetrySessionRecord(
        facts: DeviceTelemetryFacts(
          batteryLevel:
              acceptsBattery ? patch.batteryLevel : previous.facts.batteryLevel,
          remainingTimeMinutes:
              acceptsRemaining
                  ? patch.remainingTimeMinutes
                  : previous.facts.remainingTimeMinutes,
        ),
        batteryLevelRevision:
            acceptsBattery
                ? patch.sourceRevision
                : previous.batteryLevelRevision,
        remainingTimeRevision:
            acceptsRemaining
                ? patch.sourceRevision
                : previous.remainingTimeRevision,
      );
    state = DeviceTelemetryStoreState._(records: records);
  }

  void removeExactSession({
    required String logicalDeviceId,
    required int connectionSessionId,
    required Object scope,
  }) {
    if (!_acceptsScope(scope)) return;
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    if (!state._records.containsKey(key)) return;
    final records =
        Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord>.of(
          state._records,
        )..remove(key);
    state = DeviceTelemetryStoreState._(records: records);
  }

  /// Removes stale facts after a newer session atomically replaces a logical
  /// device in the runtime catalog. The current/newer session is preserved.
  void removeOlderSessions({
    required String logicalDeviceId,
    required int beforeConnectionSessionId,
    required Object scope,
  }) {
    if (!_acceptsScope(scope)) return;
    final records =
        Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord>.of(
          state._records,
        );
    records.removeWhere(
      (key, _) =>
          key.logicalDeviceId == logicalDeviceId &&
          key.connectionSessionId < beforeConnectionSessionId,
    );
    if (records.length == state._records.length) return;
    state = DeviceTelemetryStoreState._(records: records);
  }
}

final deviceTelemetryStoreProvider =
    NotifierProvider<DeviceTelemetryStore, DeviceTelemetryStoreState>(
      DeviceTelemetryStore.new,
    );
