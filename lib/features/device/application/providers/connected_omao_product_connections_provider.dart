import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/services/ble_profile_product_resolver.dart';

/// A currently ready, output-capable connection for one supported product.
///
/// This is runtime-only connection state. It is intentionally separate from
/// [DeviceProductHistory]: product history answers which models an account has
/// connected before, whereas this value answers which model is usable now.
class ConnectedOmaoProductConnection {
  const ConnectedOmaoProductConnection({
    required this.product,
    required this.connection,
  });

  final OmaoProductId product;
  final BleManagedConnection connection;

  String get logicalDeviceId => connection.logicalDeviceId;
  int get connectionSessionId => connection.connectionSessionId;
  String get displayName => connection.displayName;
}

/// Raw Registry snapshots used by feature-level runtime connection read models.
///
/// Keeping this source separate makes consumers reactive to every Registry
/// lifecycle publication while letting tests replace the stream without a BLE
/// platform implementation.
final managedBleConnectionsProvider =
    StreamProvider<List<BleManagedConnection>>((ref) {
      return ref.watch(bleConnectionRegistryProvider).watchConnections();
    });

/// The supported OMAO products that are ready for runtime output right now.
///
/// Results are ordered by [OmaoProductId.values] and contain at most one
/// connection per product. An unexpected duplicate connection for the same
/// product blocks that product completely, matching [DeviceConnectionStore]'s
/// conflict policy. Product history, recent connection time and display name
/// never select a winner from a malformed snapshot.
final connectedOmaoProductConnectionsProvider =
    Provider<AsyncValue<List<ConnectedOmaoProductConnection>>>((ref) {
      return ref
          .watch(managedBleConnectionsProvider)
          .whenData(resolveConnectedOmaoProductConnections);
    });

/// Projects Registry snapshots into the runtime product collection.
///
/// Exposed as a pure function so filtering, Profile mapping, conflict policy
/// and ordering can be verified without a BLE transport.
List<ConnectedOmaoProductConnection> resolveConnectedOmaoProductConnections(
  Iterable<BleManagedConnection> connections,
) {
  final allByProduct = <OmaoProductId, List<BleManagedConnection>>{};

  for (final connection in connections) {
    final product = BleProfileProductResolver.tryResolveProfileId(
      connection.connectionRecord.profileId,
    );
    if (product == null) continue;
    (allByProduct[product] ??= <BleManagedConnection>[]).add(connection);
  }

  return List<ConnectedOmaoProductConnection>.unmodifiable([
    for (final product in OmaoProductId.values)
      if (allByProduct[product] case final matches? when matches.length == 1)
        if (matches.single.state == BleConnectionState.ready &&
            matches.single.isOutputAvailable)
          ConnectedOmaoProductConnection(
            product: product,
            connection: matches.single,
          ),
  ]);
}
