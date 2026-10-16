import 'dart:async';

import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_scanner.dart';
import 'models/ble_device.dart';

class BleDiscoveredDevice {
  const BleDiscoveredDevice({
    required this.device,
    required this.advertisement,
    required this.candidateProfiles,
  });

  final BleDevice device;
  final BleScanAdvertisement advertisement;
  final List<BleDeviceProfile> candidateProfiles;
}

/// Converts raw scan observations into product-independent profile candidates.
class BleDeviceDiscoveryService {
  BleDeviceDiscoveryService({
    required BleScanSource scanner,
    required BleDeviceProfileResolver resolver,
  }) : _scanner = scanner,
       _resolver = resolver;

  final BleScanSource _scanner;
  final BleDeviceProfileResolver _resolver;

  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) async* {
    final devices = <String, BleDiscoveredDevice>{};
    try {
      await for (final advertisement in _scanner.scan(request)) {
        final candidates = _resolver.matchAdvertisement(
          BleDeviceProfileResolutionInput(
            name: advertisement.name,
            manufacturerData: advertisement.manufacturerData,
            serviceUuids: advertisement.serviceUuids,
          ),
        );
        if (candidates.isEmpty) continue;
        devices[advertisement.deviceId] = BleDiscoveredDevice(
          device: BleDevice(
            id: advertisement.deviceId,
            name: advertisement.name,
            rssi: advertisement.rssi,
          ),
          advertisement: advertisement,
          candidateProfiles: List.unmodifiable(candidates),
        );
        yield List.unmodifiable(devices.values.toList());
      }
    } finally {
      await _scanner.stop();
    }
  }

  Future<void> stop() => _scanner.stop();
}
