import 'ble_device_discovery_service.dart';
import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_gatt_facts.dart';
import 'ble_gatt_session.dart';
import 'ble_platform_adapter.dart';

enum BleDeviceSessionState { idle, connecting, ready, failed, closed }

class BleDeviceSessionException implements Exception {
  const BleDeviceSessionException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Builds one connection from a discovered device into a confirmed profile.
class BleDeviceSession {
  BleDeviceSession({
    required BleDiscoveredDevice discoveredDevice,
    required BlePlatformDevice device,
    required BleDeviceProfileResolver resolver,
  }) : _discoveredDevice = discoveredDevice,
       _device = device,
       _resolver = resolver;

  final BleDiscoveredDevice _discoveredDevice;
  final BlePlatformDevice _device;
  final BleDeviceProfileResolver _resolver;
  BleGattSession? _gattSession;
  BleDeviceProfile? _confirmedProfile;
  var _state = BleDeviceSessionState.idle;

  BleDeviceSessionState get state => _state;
  BleDeviceProfile? get confirmedProfile => _confirmedProfile;
  BleGattSession? get gattSession => _gattSession;

  Future<BleDeviceProfile> connect() async {
    if (_state == BleDeviceSessionState.ready) return _confirmedProfile!;
    if (_state == BleDeviceSessionState.closed) {
      throw const BleDeviceSessionException('Session is closed');
    }
    _state = BleDeviceSessionState.connecting;
    try {
      await _device.connect(
        autoConnect: false,
        timeout: const Duration(seconds: 15),
      );
      final gatt = BleGattSession(
        deviceId: _discoveredDevice.device.id,
        device: _device,
      );
      _gattSession = gatt;
      final facts = await gatt.discover();
      final structural =
          _discoveredDevice.candidateProfiles
              .where(
                (profile) =>
                    _resolver
                        .validateGattStructure(profile, facts)
                        .isCompatible,
              )
              .toList();
      final values = await _readIdentityValues(gatt, facts, structural);
      final profile = _resolver.confirmUnique(
        candidates: structural,
        facts: facts,
        characteristicValues: values,
      );
      if (profile == null) {
        throw const BleDeviceSessionException(
          'Device profile is incompatible or ambiguous',
        );
      }
      _confirmedProfile = profile;
      _state = BleDeviceSessionState.ready;
      return profile;
    } catch (_) {
      await _cleanup(failed: true);
      rethrow;
    }
  }

  Future<Map<String, List<int>>> _readIdentityValues(
    BleGattSession gatt,
    BleGattFacts facts,
    Iterable<BleDeviceProfile> candidates,
  ) async {
    final values = <String, List<int>>{};
    final expected = candidates.expand(
      (profile) => profile.configuration.matchRule.readExpectations,
    );
    for (final expectation in expected) {
      if (values.containsKey(expectation.characteristicUuid)) continue;
      final matches =
          facts.characteristics
              .where(
                (fact) =>
                    fact.characteristicUuid.toUpperCase() ==
                    expectation.characteristicUuid.toUpperCase(),
              )
              .toList();
      if (matches.length != 1) continue;
      final fact = matches.single;
      values[expectation.characteristicUuid] = await gatt.read(
        BleGattCharacteristicRef(
          serviceUuid: fact.serviceUuid,
          characteristicUuid: fact.characteristicUuid,
        ),
      );
    }
    return values;
  }

  Future<void> close() => _cleanup(failed: false);

  Future<void> _cleanup({required bool failed}) async {
    _confirmedProfile = null;
    await _gattSession?.close();
    _gattSession = null;
    if (_device.isConnected) await _device.disconnect();
    _state =
        failed ? BleDeviceSessionState.failed : BleDeviceSessionState.closed;
  }
}
