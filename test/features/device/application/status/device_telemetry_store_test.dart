import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/status/device_telemetry_store.dart';

void main() {
  test('device.telemetry.session.merges-and-removes-exact-session', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(deviceTelemetryStoreProvider.notifier);

    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        batteryLevel: DeviceTelemetryAvailable(20),
      ),
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        remainingTimeMinutes: DeviceTelemetryAvailable(9),
      ),
    );
    store.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 2,
      patch: const DeviceTelemetryPatch(
        batteryLevel: DeviceTelemetryAvailable(80),
      ),
    );

    final sessionOne =
        container.read(deviceTelemetryStoreProvider).factsOf('one', 1)!;
    expect(
      (sessionOne.batteryLevel! as DeviceTelemetryAvailable<int>).value,
      20,
    );
    expect(
      (sessionOne.remainingTimeMinutes! as DeviceTelemetryAvailable<int>).value,
      9,
    );

    store.removeExactSession(logicalDeviceId: 'one', connectionSessionId: 1);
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

    for (final sessionId in <int>[1, 2, 3]) {
      store.applyPatch(
        logicalDeviceId: 'one',
        connectionSessionId: sessionId,
        patch: const DeviceTelemetryPatch(
          batteryLevel: DeviceTelemetryAvailable(20),
        ),
      );
    }
    store.applyPatch(
      logicalDeviceId: 'other',
      connectionSessionId: 1,
      patch: const DeviceTelemetryPatch(
        batteryLevel: DeviceTelemetryAvailable(20),
      ),
    );

    store.removeOlderSessions(
      logicalDeviceId: 'one',
      beforeConnectionSessionId: 3,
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
    );
    expect(container.read(deviceTelemetryStoreProvider), same(unchanged));
  });
}
