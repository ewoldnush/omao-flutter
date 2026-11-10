import '../../../../core/devices/models/omao_product_id.dart';
import 'device_capability.dart';

enum DeviceCapabilitySource { confirmedConnection, bindingCache }

enum DeviceContextConnectionState { offline, connecting, ready, reconnecting, disconnecting }

enum DeviceContextUnavailableReason {
  bindingNotFound,
  identityUnconfirmed,
  unknownProfile,
  unsupportedCapabilityVersion,
  conflictingDevices,
}

/// Device facts for one logical identity. Scope is not a hardware capability.
class DeviceContext {
  const DeviceContext({
    required this.logicalDeviceId,
    this.product,
    this.configurationScope,
    this.capability,
    this.capabilitySource,
    this.connectionSessionId,
    this.connectionState = DeviceContextConnectionState.offline,
    this.isOutputAvailable = false,
    this.unavailableReason,
  });

  final String logicalDeviceId;
  final OmaoProductId? product;
  final String? configurationScope;
  final DeviceCapability? capability;
  final DeviceCapabilitySource? capabilitySource;
  final int? connectionSessionId;
  final DeviceContextConnectionState connectionState;
  final bool isOutputAvailable;
  final DeviceContextUnavailableReason? unavailableReason;
}
