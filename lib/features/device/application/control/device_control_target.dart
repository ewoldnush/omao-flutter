/// Exact ready Device session accepted by the output-grant contract.
class DeviceSignalControlTarget {
  const DeviceSignalControlTarget({
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  String get key => '$logicalDeviceId#$connectionSessionId';
  bool get isValid => logicalDeviceId.trim().isNotEmpty && connectionSessionId > 0;

  @override
  bool operator ==(Object other) => other is DeviceSignalControlTarget &&
      other.logicalDeviceId == logicalDeviceId &&
      other.connectionSessionId == connectionSessionId;
  @override
  int get hashCode => Object.hash(logicalDeviceId, connectionSessionId);
}
