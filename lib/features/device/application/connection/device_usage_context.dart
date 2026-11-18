import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/bluetooth/ble_connection_manager.dart';
import 'device_connection_store.dart';

/// Availability of the Device snapshot attached to a business usage event.
enum DeviceUsageAvailability {
  noSelectedDevice,
  connectionNotReady,
  outputUnavailable,
  available,
}

/// Immutable Device facts that may be attached to a Feature usage event.
///
/// This is intentionally a value object. It contains no manager, GATT object,
/// lease, or mutable connection reference, so retrying an event cannot regain
/// output authority from an old session.
class DeviceUsageContext {
  const DeviceUsageContext({
    required this.availability,
    this.logicalDeviceId,
    this.product,
    this.displayName,
    this.connectionSessionId,
    this.platformDeviceId,
    this.serialNumber,
  });

  factory DeviceUsageContext.fromSelectedDevice(
    DeviceConnectionViewState? device,
  ) {
    if (device == null) {
      return const DeviceUsageContext(
        availability: DeviceUsageAvailability.noSelectedDevice,
      );
    }
    final availability =
        device.connectionState != BleConnectionState.ready
            ? DeviceUsageAvailability.connectionNotReady
            : !device.isOutputAvailable
            ? DeviceUsageAvailability.outputUnavailable
            : DeviceUsageAvailability.available;
    return DeviceUsageContext(
      availability: availability,
      logicalDeviceId: device.logicalDeviceId,
      product: device.product,
      displayName: device.displayName,
      connectionSessionId: device.connectionSessionId,
      platformDeviceId: device.platformDeviceId,
      serialNumber: device.serialNumber,
    );
  }

  final DeviceUsageAvailability availability;
  final String? logicalDeviceId;
  final OmaoProductId? product;
  final String? displayName;
  final int? connectionSessionId;
  final String? platformDeviceId;
  final String? serialNumber;

  bool get isAttributable =>
      logicalDeviceId != null && logicalDeviceId!.trim().isNotEmpty;
}

/// Current selected Device facts for Feature usage logging.
///
/// The provider returns an unavailable snapshot instead of null, so callers
/// can record an offline event without reaching into a BLE connection object.
final deviceUsageContextProvider = Provider<DeviceUsageContext>((ref) {
  final selected = ref.watch(deviceConnectionCatalogProvider).selectedDevice;
  return DeviceUsageContext.fromSelectedDevice(selected);
});
