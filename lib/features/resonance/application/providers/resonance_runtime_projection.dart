import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../device/application/connection/device_runtime_catalog.dart';

/// Ready output runtimes grouped by product for Resonance.
///
/// This is deliberately a runtime-only projection: it never uses product
/// history, the current Controller page, or a UI-selected device. Product
/// order follows [OmaoProductId.values], while every ready runtime remains in
/// its group so the output coordinator can fan out to all of them.
class ResonanceProductRuntime {
  ResonanceProductRuntime({
    required this.product,
    required Iterable<DeviceRuntimeSnapshot> runtimes,
  }) : runtimes = List<DeviceRuntimeSnapshot>.unmodifiable(runtimes);

  final OmaoProductId product;
  final List<DeviceRuntimeSnapshot> runtimes;
}

final resonanceReadyProductRuntimesProvider =
    Provider<List<ResonanceProductRuntime>>((ref) {
      final ready =
          ref.watch(deviceConnectionRuntimeCatalogProvider).readyOutputDevices;
      return List<ResonanceProductRuntime>.unmodifiable(
        [
          for (final product in OmaoProductId.values)
            ResonanceProductRuntime(
              product: product,
              runtimes: ready.where((runtime) => runtime.product == product),
            ),
        ].where((group) => group.runtimes.isNotEmpty),
      );
    });
