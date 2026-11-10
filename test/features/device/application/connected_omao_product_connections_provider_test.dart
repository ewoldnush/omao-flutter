import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/providers/connected_omao_product_connections_provider.dart';
import 'package:riverpod/riverpod.dart';

void main() {
  group('device.runtime-product-connections', () {
    test('filters-ready-known-products', () {
      final result = resolveConnectedOmaoProductConnections([
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
        ),
        _connection(logicalDeviceId: 'unknown', profileId: 'unknown.profile'),
        _connection(
          logicalDeviceId: 'one-not-ready',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          state: BleConnectionState.connecting,
        ),
        _connection(
          logicalDeviceId: 'one-no-output',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          isOutputAvailable: false,
        ),
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      ]);

      expect(result.map((item) => item.product), [
        OmaoProductId.omaoOne,
        OmaoProductId.omaoMio,
      ]);
      expect(result.map((item) => item.logicalDeviceId), ['one', 'mio']);
      expect(result.last.displayName, 'mio');
    });

    test('returns-empty-without-ready-products', () {
      final result = resolveConnectedOmaoProductConnections([
        _connection(
          logicalDeviceId: 'one-degraded',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          state: BleConnectionState.degraded,
        ),
        _connection(
          logicalDeviceId: 'mio-reconnecting',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          state: BleConnectionState.reconnecting,
        ),
        _connection(
          logicalDeviceId: 'unknown-ready',
          profileId: 'unknown.profile',
        ),
      ]);

      expect(result, isEmpty);
    });

    test('deduplicates-stable-target', () {
      final result = resolveConnectedOmaoProductConnections([
        _connection(
          logicalDeviceId: 'z-old',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 1,
        ),
        _connection(
          logicalDeviceId: 'z-new',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 3,
        ),
        _connection(
          logicalDeviceId: 'a-new',
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 3,
        ),
      ]);

      expect(result, hasLength(1));
      expect(result.single.product, OmaoProductId.omaoOne);
      expect(result.single.logicalDeviceId, 'a-new');
      expect(result.single.connectionSessionId, 3);
    });

    test('removes-disconnected-product', () async {
      final snapshots = StreamController<List<BleManagedConnection>>();
      final container = ProviderContainer(
        overrides: [
          managedBleConnectionsProvider.overrideWith((ref) => snapshots.stream),
        ],
      );
      addTearDown(() async {
        await snapshots.close();
        container.dispose();
      });

      final subscription = container.listen(
        connectedOmaoProductConnectionsProvider,
        (_, __) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);

      snapshots.add([
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
        ),
      ]);
      await _settle();

      expect(
        container
            .read(connectedOmaoProductConnectionsProvider)
            .requireValue
            .map((item) => item.product),
        [OmaoProductId.omaoOne, OmaoProductId.omaoMio],
      );

      snapshots.add([
        _connection(
          logicalDeviceId: 'one',
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
        _connection(
          logicalDeviceId: 'mio',
          profileId: OmaoMioBleProfileConfiguration.profileId,
          state: BleConnectionState.disconnected,
        ),
      ]);
      await _settle();

      expect(
        container
            .read(connectedOmaoProductConnectionsProvider)
            .requireValue
            .map((item) => item.product),
        [OmaoProductId.omaoOne],
      );
    });

    test('propagates-registry-error', () async {
      final snapshots = StreamController<List<BleManagedConnection>>();
      final container = ProviderContainer(
        overrides: [
          managedBleConnectionsProvider.overrideWith((ref) => snapshots.stream),
        ],
      );
      addTearDown(() async {
        await snapshots.close();
        container.dispose();
      });

      final subscription = container.listen(
        connectedOmaoProductConnectionsProvider,
        (_, __) {},
        fireImmediately: true,
      );
      addTearDown(subscription.close);

      final failure = StateError('registry unavailable');
      snapshots.addError(failure);
      await _settle();

      final state = container.read(connectedOmaoProductConnectionsProvider);
      expect(state.hasError, isTrue);
      expect(state.error, same(failure));
    });
  });
}

BleManagedConnection _connection({
  required String logicalDeviceId,
  required String profileId,
  BleConnectionState state = BleConnectionState.ready,
  bool isOutputAvailable = true,
  int sessionId = 1,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-$logicalDeviceId',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: sessionId,
  state: state,
  displayName: logicalDeviceId,
  isOutputAvailable: isOutputAvailable,
  deviceInfo: const {},
  serialNumber: null,
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: sessionId,
    connectedAt: DateTime.utc(2026, 1, 1),
  ),
);

Future<void> _settle() => Future<void>.delayed(Duration.zero);
