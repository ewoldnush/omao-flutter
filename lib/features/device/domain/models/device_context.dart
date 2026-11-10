import '../../../../core/devices/models/omao_product_id.dart';
import 'device_capability.dart';

enum DeviceCapabilitySource { confirmedConnection, bindingCache }

enum DeviceContextConnectionState {
  offline,
  connecting,
  ready,
  reconnecting,
  disconnecting,
}

enum DeviceContextUnavailableReason {
  bindingNotFound,
  identityUnconfirmed,
  unknownProfile,
  unsupportedCapabilityVersion,
  conflictingDevices,
}

/// Device facts for one logical identity. Scope is not a hardware capability.
class DeviceContext {
  DeviceContext({
    required this.logicalDeviceId,
    this.product,
    this.configurationScope,
    this.capability,
    this.capabilitySource,
    this.connectionSessionId,
    this.connectionState = DeviceContextConnectionState.offline,
    this.isOutputAvailable = false,
    this.unavailableReason,
  }) {
    if (logicalDeviceId.trim().isEmpty) {
      throw ArgumentError.value(
        logicalDeviceId,
        'logicalDeviceId',
        'must not be blank',
      );
    }
    if ((capability == null) != (capabilitySource == null)) {
      throw ArgumentError(
        'Capability and capability source must either both be present or absent',
      );
    }
    if (capability != null && (product == null || configurationScope == null)) {
      throw ArgumentError(
        'A capability requires a trusted product and configuration scope',
      );
    }
    if (configurationScope != null && (product == null || capability == null)) {
      throw ArgumentError(
        'A configuration scope requires a trusted product and capability',
      );
    }
    if (isOutputAvailable &&
        (capability == null ||
            connectionState != DeviceContextConnectionState.ready ||
            connectionSessionId == null ||
            connectionSessionId! < 1)) {
      throw ArgumentError(
        'Output requires a ready session with a trusted capability',
      );
    }
    if (capability != null && unavailableReason != null) {
      throw ArgumentError(
        'A trusted capability cannot have an unavailable reason',
      );
    }
  }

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
