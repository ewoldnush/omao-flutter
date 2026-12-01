import 'dart:async';

import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_scanner.dart';
import 'models/ble_device.dart';
import '../devices/models/omao_product_id.dart';
import '../devices/profile_product_mapping.dart';

class BleDiscoveredDevice {
  const BleDiscoveredDevice({
    required this.device,
    required this.advertisement,
    required this.candidateProfiles,
    this.candidateProducts = const <OmaoProductId>{},
  });

  final BleDevice device;
  final BleScanAdvertisement advertisement;
  final List<BleDeviceProfile> candidateProfiles;
  final Set<OmaoProductId> candidateProducts;

  /// Presentation-safe projection for a feature-facing connection gateway.
  ///
  /// The complete advertisement and profile candidates stay in Core BLE for
  /// post-connect validation; they must not be used by a feature to choose a
  /// device protocol.
  BleDeviceCandidate get candidate =>
      BleDeviceCandidate(device: device, candidateProducts: candidateProducts);
}

/// A scan candidate that a feature may display and select.
///
/// It deliberately excludes advertisement facts and profile candidates. A
/// connection manager retains the matching [BleDiscoveredDevice] and uses it
/// when establishing the selected device session.
class BleDeviceCandidate {
  const BleDeviceCandidate({
    required this.device,
    this.candidateProducts = const <OmaoProductId>{},
  });

  final BleDevice device;

  /// Product families inferred from advertisement-matched Profiles.
  ///
  /// This is safe for Device discovery policy: it exposes product identity,
  /// not profile IDs, protocol metadata, or a way for callers to select an
  /// encoder.
  final Set<OmaoProductId> candidateProducts;
}

/// Discovery boundary consumed by connection orchestration.
///
/// The concrete service owns scanner/profile matching; higher-level
/// registries only need its internal discovered-device stream and stop hook.
abstract interface class BleDeviceDiscovery {
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request);
  Future<void> stop();
}

/// Converts raw scan observations into Core BLE discovery records.
///
/// This service is a dependency of the connection manager, not a
/// feature-facing scanner. The manager projects [BleDiscoveredDevice] into
/// [BleDeviceCandidate] before returning candidates to a feature.
class BleDeviceDiscoveryService implements BleDeviceDiscovery {
  BleDeviceDiscoveryService({
    required BleScanSource scanner,
    required BleDeviceProfileResolver resolver,
  }) : _scanner = scanner,
       _resolver = resolver;

  final BleScanSource _scanner;
  final BleDeviceProfileResolver _resolver;

  @override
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
          candidateProducts: Set<OmaoProductId>.unmodifiable(
            candidates
                .map((profile) => productForBleProfile(profile.id))
                .whereType<OmaoProductId>(),
          ),
        );
        yield List.unmodifiable(devices.values.toList());
      }
    } finally {
      await _scanner.stop();
    }
  }

  @override
  Future<void> stop() => _scanner.stop();
}
