import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_reducer.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  const reducer = DeviceRuntimeReducer();

  test('rejects invalid connection identities without changing state', () {
    final current = DeviceRuntimeState.empty();
    for (final event in [
      _confirmed(sessionId: 0),
      const RuntimeConnectionConfirmed(
        logicalDeviceId: '  ',
        connectionSessionId: 1,
        connectionState: DeviceConnectionState.ready,
        displayName: 'invalid',
        isOutputAvailable: true,
        product: OmaoProductId.omaoOne,
      ),
      const RuntimeConnectionStateUpdated(
        logicalDeviceId: ' ',
        connectionSessionId: 1,
        connectionState: DeviceConnectionState.ready,
        displayName: 'invalid',
        isOutputAvailable: true,
      ),
      const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: -1,
      ),
    ]) {
      expect(reducer.reduce(current: current, event: event), same(current));
    }
  });

  test('device.runtime.confirmed.replaces-newer-session', () {
    final confirmed = reducer.reduce(
      current: DeviceRuntimeState.empty(),
      event: _confirmed(sessionId: 4),
    );
    final stale = reducer.reduce(
      current: confirmed,
      event: _confirmed(sessionId: 3, displayName: 'stale'),
    );

    expect(stale.devicesByLogicalDeviceId['one']!.connectionSessionId, 4);
    expect(stale.devicesByLogicalDeviceId['one']!.displayName, 'One');
  });

  test('device.runtime.updated.requires-exact-session', () {
    final current = reducer.reduce(
      current: DeviceRuntimeState.empty(),
      event: _confirmed(sessionId: 4),
    );
    final stale = reducer.reduce(
      current: current,
      event: const RuntimeConnectionStateUpdated(
        logicalDeviceId: 'one',
        connectionSessionId: 3,
        connectionState: DeviceConnectionState.disconnecting,
        displayName: 'stale',
        isOutputAvailable: false,
      ),
    );

    expect(
      stale.devicesByLogicalDeviceId['one']!.connectionState,
      DeviceConnectionState.ready,
    );
  });

  test('device.runtime.disconnected.clears-matching-selection', () {
    final confirmed = reducer.reduce(
      current: DeviceRuntimeState.empty(),
      event: _confirmed(sessionId: 4),
    );
    final selected = reducer.reduce(
      current: confirmed,
      event: const RuntimeCurrentDeviceSelected('one'),
    );
    final disconnected = reducer.reduce(
      current: selected,
      event: const RuntimeConnectionDisconnected(
        logicalDeviceId: 'one',
        connectionSessionId: 4,
      ),
    );

    expect(disconnected.devicesByLogicalDeviceId, isEmpty);
    expect(disconnected.currentLogicalDeviceId, isNull);
  });
}

RuntimeConnectionConfirmed _confirmed({
  required int sessionId,
  String displayName = 'One',
}) => RuntimeConnectionConfirmed(
  logicalDeviceId: 'one',
  connectionSessionId: sessionId,
  connectionState: DeviceConnectionState.ready,
  displayName: displayName,
  isOutputAvailable: true,
  product: OmaoProductId.omaoOne,
);
