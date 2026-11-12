import 'ble_device_profile.dart';
import 'profiles/legacy_dual_motor_ble_device_profile.dart';
import 'profiles/omao_mio_single_motor_ble_device_profile.dart';

/// The complete Profile set supported by this app build.
///
/// Discovery and every device-specific connection manager must receive the
/// same set. Keeping it here prevents advertisement filtering and post-connect
/// Profile confirmation from drifting apart as more device models are added.
List<BleDeviceProfile> createSupportedBleDeviceProfiles() =>
    List<BleDeviceProfile>.unmodifiable(<BleDeviceProfile>[
      LegacyDualMotorBleDeviceProfile(),
      OmaoMioSingleMotorBleDeviceProfile(),
    ]);
