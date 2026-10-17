import 'dart:async';

import 'ble_device_discovery_service.dart';
import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_gatt_facts.dart';
import 'ble_gatt_session.dart';
import 'ble_platform_adapter.dart';

enum BleDeviceSessionState { idle, connecting, ready, failed, closed }

enum BleDeviceSessionFailureReason {
  incompatibleProfile,
  linkLost,
  operationFailed,
}

class BleDeviceSessionSnapshot {
  const BleDeviceSessionSnapshot({
    required this.deviceId,
    required this.state,
    this.confirmedProfile,
    this.failureReason,
  });

  final String deviceId;
  final BleDeviceSessionState state;
  final BleDeviceProfile? confirmedProfile;
  final BleDeviceSessionFailureReason? failureReason;
}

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
  BleDeviceSessionFailureReason? _failureReason;
  final _states = StreamController<BleDeviceSessionSnapshot>.broadcast();
  StreamSubscription<bool>? _connectionSubscription;
  var _cleaningUp = false;

  BleDeviceSessionState get state => _state;
  BleDeviceProfile? get confirmedProfile => _confirmedProfile;
  BleGattSession? get gattSession => _gattSession;
  BleDeviceSessionFailureReason? get failureReason => _failureReason;
  BleDeviceSessionSnapshot get snapshot => BleDeviceSessionSnapshot(
    deviceId: _discoveredDevice.device.id,
    state: _state,
    confirmedProfile: _confirmedProfile,
    failureReason: _failureReason,
  );
  Stream<BleDeviceSessionSnapshot> get states => _states.stream;

  Future<BleDeviceProfile> connect() async {
    if (_state == BleDeviceSessionState.ready) return _confirmedProfile!;
    if (_state == BleDeviceSessionState.closed) {
      throw const BleDeviceSessionException('Session is closed');
    }
    _transition(BleDeviceSessionState.connecting);
    try {
      await _device.connect(
        autoConnect: false,
        timeout: const Duration(seconds: 15),
      );
      _connectionSubscription ??= _device.connectionState.listen((connected) {
        if (!connected &&
            !_cleaningUp &&
            _state != BleDeviceSessionState.closed) {
          unawaited(
            _cleanup(
              failed: true,
              reason: BleDeviceSessionFailureReason.linkLost,
            ),
          );
        }
      });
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
      _transition(BleDeviceSessionState.ready);
      return profile;
    } catch (error) {
      await _cleanup(
        failed: true,
        reason:
            error is BleDeviceSessionException
                ? BleDeviceSessionFailureReason.incompatibleProfile
                : BleDeviceSessionFailureReason.operationFailed,
      );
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
      (profile) => profile.configuration.matchRule.readExpectations.map(
        (expectation) => (profile, expectation),
      ),
    );
    for (final entry in expected) {
      final uuid = entry.$2.resolveCharacteristicUuid(entry.$1.configuration);
      if (values.containsKey(uuid)) continue;
      final matches =
          facts.characteristics
              .where(
                (fact) =>
                    fact.characteristicUuid.toUpperCase() == uuid.toUpperCase(),
              )
              .toList();
      if (matches.length != 1) continue;
      final fact = matches.single;
      values[uuid] = await gatt.read(
        BleGattCharacteristicRef(
          serviceUuid: fact.serviceUuid,
          characteristicUuid: fact.characteristicUuid,
        ),
      );
    }
    return values;
  }

  Future<void> close() => _cleanup(failed: false);

  Future<void> _cleanup({
    required bool failed,
    BleDeviceSessionFailureReason? reason,
  }) async {
    _cleaningUp = true;
    _confirmedProfile = null;
    await _gattSession?.close();
    _gattSession = null;
    if (_device.isConnected) await _device.disconnect();
    _failureReason = failed ? reason : null;
    _transition(
      failed ? BleDeviceSessionState.failed : BleDeviceSessionState.closed,
    );
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _cleaningUp = false;
  }

  void _transition(BleDeviceSessionState state) {
    _state = state;
    if (!_states.isClosed) _states.add(snapshot);
  }
}
