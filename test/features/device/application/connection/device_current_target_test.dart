import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_current_target_resolver.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test('targets use exact session value equality', () {
    const first = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
    );
    const sameSession = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
    );
    const reconnected = DeviceSignalControlTarget(
      logicalDeviceId: 'one',
      connectionSessionId: 2,
    );
    expect(first, sameSession);
    expect(first.hashCode, sameSession.hashCode);
    expect(first, isNot(reconnected));
  });
  test('device.current-target.reports-availability', () {
    DeviceConnectionViewState view({
      String id = 'one',
      String profileId = OmaoOneBleProfileConfiguration.profileId,
      BleConnectionState state = BleConnectionState.ready,
      bool isOutputAvailable = true,
      int sessionId = 1,
    }) => DeviceConnectionViewState.fromManagedConnection(
      BleManagedConnection(
        logicalDeviceId: id,
        platformDeviceId: 'platform-$id',
        identityType: BleLogicalDeviceIdentityType.platformDeviceId,
        connectionSessionId: sessionId,
        state: state,
        displayName: id,
        isOutputAvailable: isOutputAvailable,
        deviceInfo: const {},
        serialNumber: null,
        connectionRecord: BleConnectionRecordContext(
          profileId: profileId,
          connectionSessionId: sessionId,
          connectedAt: DateTime.utc(2026, 1, 1),
        ),
      ),
    );
    DeviceCurrentTarget target(DeviceConnectionViewState device) =>
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {device.logicalDeviceId: device},
          selectedLogicalDeviceId: device.logicalDeviceId,
        ).currentTarget;

    expect(
      DeviceConnectionStoreState().currentTarget.availability,
      DeviceCurrentTargetAvailability.noSelection,
    );
    expect(
      DeviceConnectionStoreState(
        selectedLogicalDeviceId: 'missing',
      ).currentTarget.availability,
      DeviceCurrentTargetAvailability.selectedDeviceMissing,
    );
    expect(
      target(view(profileId: 'unknown.profile')).availability,
      DeviceCurrentTargetAvailability.unknownProduct,
    );
    expect(
      target(view(state: BleConnectionState.connecting)).availability,
      DeviceCurrentTargetAvailability.connectionNotReady,
    );
    expect(
      target(view(isOutputAvailable: false)).availability,
      DeviceCurrentTargetAvailability.outputUnavailable,
    );
    expect(
      target(view(sessionId: 0)).availability,
      DeviceCurrentTargetAvailability.invalidConnectionSession,
    );
    final available = target(view(sessionId: 7));
    expect(available.availability, DeviceCurrentTargetAvailability.available);
    expect(available.isAvailable, isTrue);
    expect(available.logicalDeviceId, 'one');
    expect(available.connectionSessionId, 7);

    final first = view(id: 'one-a');
    final conflicting =
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {
            first.logicalDeviceId: first,
            'one-b': view(id: 'one-b'),
          },
          selectedLogicalDeviceId: first.logicalDeviceId,
        ).currentTarget;
    expect(
      conflicting.availability,
      DeviceCurrentTargetAvailability.productConflict,
    );
  });

  test('device.current-target.control-target.requires-availability', () {
    DeviceCurrentTarget selected(DeviceConnectionViewState device) =>
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {device.logicalDeviceId: device},
          selectedLogicalDeviceId: device.logicalDeviceId,
        ).currentTarget;
    final first = _view(id: 'one-a');
    final conflicting =
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {
            first.logicalDeviceId: first,
            'one-b': _view(id: 'one-b'),
          },
          selectedLogicalDeviceId: first.logicalDeviceId,
        ).currentTarget;

    final unavailableTargets = <DeviceCurrentTarget>[
      DeviceConnectionStoreState().currentTarget,
      DeviceConnectionStoreState(
        selectedLogicalDeviceId: 'missing',
      ).currentTarget,
      selected(_view(profileId: 'unknown.profile')),
      conflicting,
      selected(_view(state: BleConnectionState.connecting)),
      selected(_view(isOutputAvailable: false)),
      selected(_view(sessionId: 0)),
    ];
    for (final currentTarget in unavailableTargets) {
      expect(
        resolveDeviceSignalControlTarget(currentTarget),
        isNull,
        reason: currentTarget.availability.name,
      );
    }

    final available =
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': _view(sessionId: 7)},
          selectedLogicalDeviceId: 'one',
        ).currentTarget;
    final target = resolveDeviceSignalControlTarget(available);
    expect(target?.logicalDeviceId, 'one');
    expect(target?.connectionSessionId, 7);
  });

  test('device.target.resolves-explicit-session-or-typed-unavailability', () {
    expect(
      resolveDeviceTargetAvailability(null),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.deviceMissing,
      ),
    );
    expect(
      resolveDeviceTargetAvailability(
        _runtime(product: null),
      ),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.productUnknown,
      ),
    );
    expect(
      resolveDeviceTargetAvailability(
        _runtime(state: DeviceConnectionState.reconnecting),
      ),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.connectionNotReady,
      ),
    );
    expect(
      resolveDeviceTargetAvailability(
        _runtime(isOutputAvailable: false),
      ),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.outputUnavailable,
      ),
    );
    expect(
      () => resolveDeviceTargetAvailability(_runtime(sessionId: 0)),
      throwsStateError,
    );
    expect(
      resolveDeviceTargetAvailability(
        _runtime(id: 'one-a'),
        hasProductConflict: true,
      ),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.productConflict,
      ),
    );
    expect(
      resolveDeviceTargetAvailability(_runtime(sessionId: 7)),
      isA<DeviceTargetAvailable>()
          .having(
            (availability) => availability.target.logicalDeviceId,
            'id',
            'one',
          )
          .having(
            (availability) => availability.target.connectionSessionId,
            'session',
            7,
          ),
    );
  });
}

DeviceRuntimeSnapshot _runtime({
  String id = 'one',
  OmaoProductId? product = OmaoProductId.omaoOne,
  DeviceConnectionState state = DeviceConnectionState.ready,
  bool isOutputAvailable = true,
  int sessionId = 1,
}) => DeviceRuntimeSnapshot(
  logicalDeviceId: id,
  connectionSessionId: sessionId,
  connectionState: state,
  displayName: id,
  isOutputAvailable: isOutputAvailable,
  product: product,
);

DeviceConnectionViewState _view({
  String id = 'one',
  String profileId = OmaoOneBleProfileConfiguration.profileId,
  BleConnectionState state = BleConnectionState.ready,
  bool isOutputAvailable = true,
  int sessionId = 1,
}) => DeviceConnectionViewState.fromManagedConnection(
  BleManagedConnection(
    logicalDeviceId: id,
    platformDeviceId: 'platform-$id',
    identityType: BleLogicalDeviceIdentityType.platformDeviceId,
    connectionSessionId: sessionId,
    state: state,
    displayName: id,
    isOutputAvailable: isOutputAvailable,
    deviceInfo: const {},
    serialNumber: null,
    connectionRecord: BleConnectionRecordContext(
      profileId: profileId,
      connectionSessionId: sessionId,
      connectedAt: DateTime.utc(2026, 1, 1),
    ),
  ),
);
