import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../domain/models/device_status.dart';
import '../connection/device_connection_store.dart';

/// The independent Device status-read entry point for one logical device.
final deviceStatusProvider = Provider.family<DeviceStatusSnapshot, String>((
  ref,
  logicalDeviceId,
) {
  final device = ref.watch(
    deviceConnectionStoreProvider.select(
      (state) => state.deviceOf(logicalDeviceId),
    ),
  );
  return resolveDeviceStatus(device);
});

DeviceStatusSnapshot resolveDeviceStatus(DeviceConnectionViewState? device) {
  DeviceStatusValue<Object> unavailable(
    DeviceStatusAvailability availability, {
    String? failureReason,
  }) => DeviceStatusValue<Object>.unavailable(
    availability,
    failureReason: failureReason,
  );

  if (device == null) {
    return DeviceStatusSnapshot(<DeviceStatusKey, DeviceStatusValue<Object>>{
      DeviceStatusKey.remainingTime: unavailable(
        DeviceStatusAvailability.deviceMissing,
      ),
    });
  }
  if (device.connectionState != BleConnectionState.ready) {
    return DeviceStatusSnapshot(<DeviceStatusKey, DeviceStatusValue<Object>>{
      DeviceStatusKey.remainingTime: unavailable(
        DeviceStatusAvailability.connectionNotReady,
      ),
    });
  }
  if (!device.supportsRemainingTime) {
    return DeviceStatusSnapshot(<DeviceStatusKey, DeviceStatusValue<Object>>{
      DeviceStatusKey.remainingTime: unavailable(
        DeviceStatusAvailability.unsupported,
      ),
    });
  }
  final failure = device.remainingTimeFailure;
  final int? minutes = device.remainingTimeMinutes;
  final DeviceStatusValue<Object> remainingTime;
  if (failure != null) {
    remainingTime = unavailable(
      DeviceStatusAvailability.readFailed,
      failureReason: failure,
    );
  } else if (minutes != null) {
    remainingTime = DeviceStatusValue<Object>.available(minutes);
  } else {
    remainingTime = unavailable(DeviceStatusAvailability.pending);
  }
  return DeviceStatusSnapshot(<DeviceStatusKey, DeviceStatusValue<Object>>{
    DeviceStatusKey.remainingTime: remainingTime,
  });
}
