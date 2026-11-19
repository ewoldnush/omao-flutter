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
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.displayName,
  });

  final OmaoProductId product;
  final String logicalDeviceId;
  final int connectionSessionId;
  final String displayName;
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
/// connection per product. If an unexpected duplicate connection for the same
/// product exists, the newest session wins; the logical ID is a deterministic
/// tie breaker. Product history, recent connection time and display name never
/// participate in this decision.
final connectedOmaoProductConnectionsProvider =
    Provider<AsyncValue<List<ConnectedOmaoProductConnection>>>((ref) {
      return ref
          .watch(managedBleConnectionsProvider)
          .whenData(resolveConnectedOmaoProductConnections);
    });

/// Projects Registry snapshots into the runtime product collection.
///
/// Exposed as a pure function so filtering, Profile mapping, duplicate policy
/// and ordering can be verified without a BLE transport.
List<ConnectedOmaoProductConnection> resolveConnectedOmaoProductConnections(
  Iterable<BleManagedConnection> connections,
) {
  final byProduct = <OmaoProductId, List<BleManagedConnection>>{};

  for (final connection in connections) {
    if (connection.state != BleConnectionState.ready ||
        !connection.isOutputAvailable) {
      continue;
    }
    final product = BleProfileProductResolver.tryResolveProfileId(
      connection.connectionRecord.profileId,
    );
    if (product == null) continue;
    (byProduct[product] ??= <BleManagedConnection>[]).add(connection);
  }

  return List<ConnectedOmaoProductConnection>.unmodifiable([
    for (final product in OmaoProductId.values)
      if (byProduct[product] case final matches?)
        ConnectedOmaoProductConnection(
          product: product,
          logicalDeviceId: _selectConnection(matches).logicalDeviceId,
          connectionSessionId: _selectConnection(matches).connectionSessionId,
          displayName: _selectConnection(matches).displayName,
        ),
  ]);
}

BleManagedConnection _selectConnection(List<BleManagedConnection> matches) {
  matches.sort((left, right) {
    final sessionOrder = right.connectionSessionId.compareTo(
      left.connectionSessionId,
    );
    if (sessionOrder != 0) return sessionOrder;
    return left.logicalDeviceId.compareTo(right.logicalDeviceId);
  });
  return matches.first;
}
