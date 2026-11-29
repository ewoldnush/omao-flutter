import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/status/device_telemetry_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';

void main() {
  test('device.telemetry.session.merges-and-removes-exact-session', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    store.bindRuntimeScope(scope);

    _setCurrentSession(container, logicalDeviceId: 'one', sessionId: 1);

    _setCurrentSession(container, logicalDeviceId: 'one', sessionId: 2);
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(20),
      ),
      scope: scope,
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 2,
        remainingTimeMinutes: DeviceTelemetryAvailable(9),
      ),
      scope: scope,
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 2,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(80),
      ),
      scope: scope,
    );

    // Once session 2 is the Catalog entry, late writes for session 1 are
    // rejected before a telemetry record is created.
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('one', 1),
      isNull,
    );

    store.removeExactSession(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      scope: scope,
    );
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('one', 1),
      isNull,
    );
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('one', 2),
      isNotNull,
    );
  });

  test('device.telemetry.session.purges-older-sessions', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    store.bindRuntimeScope(scope);

    for (final sessionId in <int>[1, 2, 3]) {
      _setCurrentSession(
        container,
        logicalDeviceId: 'one',
        sessionId: sessionId,
      );
      store.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: sessionId,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 1,
          batteryLevel: DeviceTelemetryAvailable(20),
        ),
        scope: scope,
      );
    }
    _setCurrentSession(container, logicalDeviceId: 'other', sessionId: 1);
    store.applyPatch(
      logicalDeviceId: 'other',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(20),
      ),
      scope: scope,
    );

    store.removeOlderSessions(
      logicalDeviceId: 'one',
      beforeConnectionSessionId: 3,
      scope: scope,
    );

    final state = container.read(deviceTelemetryStoreProvider);
    expect(state.factsOf('one', 1), isNull);
    expect(state.factsOf('one', 2), isNull);
    expect(state.factsOf('one', 3), isNotNull);
    expect(state.factsOf('other', 1), isNotNull);

    final unchanged = container.read(deviceTelemetryStoreProvider);
    store.removeOlderSessions(
      logicalDeviceId: 'one',
      beforeConnectionSessionId: 3,
      scope: scope,
    );
    expect(container.read(deviceTelemetryStoreProvider), same(unchanged));
  });

  test('device.telemetry.session.accepts-revisions-per-field', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    store.bindRuntimeScope(scope);
    _setCurrentSession(container, logicalDeviceId: 'one', sessionId: 1);

    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 11,
        remainingTimeMinutes: DeviceTelemetryReadFailed(
          DeviceTelemetryFailure(
            DeviceStatusReadFailureReason.transportReadFailed,
          ),
        ),
      ),
      scope: scope,
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 10,
        batteryLevel: DeviceTelemetryAvailable(20),
        remainingTimeMinutes: DeviceTelemetryAvailable(10),
      ),
      scope: scope,
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 13,
        remainingTimeMinutes: DeviceTelemetryAvailable(13),
      ),
      scope: scope,
    );
    final accepted = container.read(deviceTelemetryStoreProvider);
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 12,
        remainingTimeMinutes: DeviceTelemetryReadFailed(
          DeviceTelemetryFailure(DeviceStatusReadFailureReason.outOfRange),
        ),
      ),
      scope: scope,
    );

    final facts =
        container.read(deviceTelemetryStoreProvider).factsOf('one', 1)!;
    expect((facts.batteryLevel! as DeviceTelemetryAvailable<int>).value, 20);
    expect(
      (facts.remainingTimeMinutes! as DeviceTelemetryAvailable<int>).value,
      13,
    );
    expect(container.read(deviceTelemetryStoreProvider), same(accepted));
  });

  test('device.telemetry.scope-mismatch-cannot-write-or-remove-facts', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    store.bindRuntimeScope(scope);
    _setCurrentSession(container, logicalDeviceId: 'one', sessionId: 1);

    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      scope: scope,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(50),
      ),
    );
    final accepted = container.read(deviceTelemetryStoreProvider);

    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      scope: Object(),
      patch: const DeviceTelemetryPatch(
        sourceRevision: 2,
        batteryLevel: DeviceTelemetryAvailable(80),
      ),
    );
    store.removeExactSession(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      scope: Object(),
    );

    expect(container.read(deviceTelemetryStoreProvider), same(accepted));
    expect(
      (accepted.factsOf('one', 1)!.batteryLevel
              as DeviceTelemetryAvailable<int>)
          .value,
      50,
    );
  });

  test(
    'device.telemetry.scope-switch-clears-records-and-fences-old-writes',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final store = container.read(deviceTelemetryStoreProvider.notifier);
      final oldScope = Object();
      final nextScope = Object();
      store.bindRuntimeScope(oldScope);
      _setCurrentSession(container, logicalDeviceId: 'one', sessionId: 1);
      store.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        scope: oldScope,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 1,
          batteryLevel: DeviceTelemetryAvailable(40),
        ),
      );

      store.clearRuntimeScope(oldScope);
      expect(
        container.read(deviceTelemetryStoreProvider).factsOf('one', 1),
        isNull,
      );

      store.bindRuntimeScope(nextScope);
      store.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        scope: nextScope,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 1,
          batteryLevel: DeviceTelemetryAvailable(60),
        ),
      );
      final nextState = container.read(deviceTelemetryStoreProvider);

      store.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        scope: oldScope,
        patch: const DeviceTelemetryPatch(
          sourceRevision: 2,
          batteryLevel: DeviceTelemetryAvailable(80),
        ),
      );
      store.removeExactSession(
        logicalDeviceId: 'one',
        connectionSessionId: 1,
        scope: oldScope,
      );

      expect(container.read(deviceTelemetryStoreProvider), same(nextState));
      expect(
        (nextState.factsOf('one', 1)!.batteryLevel
                as DeviceTelemetryAvailable<int>)
            .value,
        60,
      );
    },
  );
}

void _setCurrentSession(
  ProviderContainer container, {
  required String logicalDeviceId,
  required int sessionId,
}) {
  container
      .read(deviceRuntimeStoreProvider.notifier)
      .replace(
        DeviceRuntimeState.entries(
          entriesByLogicalDeviceId: <String, DeviceRuntimeEntry>{
            logicalDeviceId: DeviceRuntimeEntry(
              snapshot: DeviceRuntimeSnapshot(
                logicalDeviceId: logicalDeviceId,
                connectionSessionId: sessionId,
                connectionState: DeviceConnectionState.ready,
                displayName: logicalDeviceId,
                isOutputAvailable: true,
                product: OmaoProductId.omaoOne,
              ),
              telemetrySupport: null,
              admissionProductIntent: null,
            ),
          },
        ),
      );
}
