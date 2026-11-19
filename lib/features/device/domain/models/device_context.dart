import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../services/configuration_scope_for_product.dart';
import 'device_capability.dart';

enum DeviceCapabilitySource { confirmedConnection, bindingCache }

enum DeviceContextUnavailableReason {
  bindingNotFound,
  identityUnconfirmed,
  unknownProfile,
  unsupportedCapabilityVersion,
  conflictingDevices,
}

/// Trusted context for one logical device identity.
sealed class DeviceContext {
  const DeviceContext({required this.logicalDeviceId});
  final String logicalDeviceId;
}

final class DeviceContextAvailable extends DeviceContext {
  const DeviceContextAvailable({
    required super.logicalDeviceId,
    required this.product,
    required this.capability,
    required this.capabilitySource,
  });

  final OmaoProductId product;
  final DeviceCapability capability;
  final DeviceCapabilitySource capabilitySource;

  ConfigurationScope get configurationScope =>
      ConfigurationScopeForProduct.resolve(product);
}

final class DeviceContextUnavailable extends DeviceContext {
  const DeviceContextUnavailable({
    required super.logicalDeviceId,
    required this.reason,
  });

  final DeviceContextUnavailableReason reason;
}
