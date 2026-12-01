import '../../presentation/models/controller_product.dart';

/// Runtime facts for one product when choosing Controller's external-entry
/// page. These facts deliberately contain no UI or BLE implementation detail.
class ControllerProductEntryFacts {
  const ControllerProductEntryFacts({
    required this.hasActiveStrengthOutput,
    required this.isConnected,
  });

  final bool hasActiveStrengthOutput;
  final bool isConnected;
}

/// The initial page selected when entering Controller from outside the module.
sealed class ControllerEntryFocus {
  const ControllerEntryFocus();

  const factory ControllerEntryFocus.product(ControllerProduct product) =
      ControllerProductEntryFocus;
  const factory ControllerEntryFocus.connectDevice() =
      ControllerConnectDeviceEntryFocus;
}

final class ControllerProductEntryFocus extends ControllerEntryFocus {
  const ControllerProductEntryFocus(this.product);

  final ControllerProduct product;
}

final class ControllerConnectDeviceEntryFocus extends ControllerEntryFocus {
  const ControllerConnectDeviceEntryFocus();
}

/// Pure business rule for Controller's external-entry default page.
///
/// The supplied order is authoritative. This policy never knows product names
/// or enum order, so adding or reordering products cannot change its rules.
class ControllerEntryFocusPolicy {
  const ControllerEntryFocusPolicy();

  ControllerEntryFocus resolve({
    required List<ControllerProduct> orderedProducts,
    required Map<ControllerProduct, ControllerProductEntryFacts> factsByProduct,
  }) {
    for (final product in orderedProducts) {
      if (factsByProduct[product]?.hasActiveStrengthOutput ?? false) {
        return ControllerEntryFocus.product(product);
      }
    }
    for (final product in orderedProducts) {
      if (factsByProduct[product]?.isConnected ?? false) {
        return ControllerEntryFocus.product(product);
      }
    }
    return const ControllerEntryFocus.connectDevice();
  }
}
