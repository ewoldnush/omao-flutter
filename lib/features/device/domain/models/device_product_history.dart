import '../../../../core/devices/models/omao_product_id.dart';

/// Product-scoped local connection history for the current account.
///
/// It represents that a product has connected successfully at least once; it
/// does not represent an active device binding or current BLE availability.
class DeviceProductHistory {
  const DeviceProductHistory({
    required this.product,
    required this.firstConnectedAt,
    required this.lastConnectedAt,
    this.lastDeviceId,
    this.lastDeviceName,
  });

  final OmaoProductId product;
  final DateTime firstConnectedAt;
  final DateTime lastConnectedAt;
  final String? lastDeviceId;
  final String? lastDeviceName;
}
