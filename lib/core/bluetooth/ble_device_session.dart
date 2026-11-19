import 'dart:async';

import 'ble_device_discovery_service.dart';
import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_gatt_characteristic_key.dart';
import 'ble_gatt_facts.dart';
import 'ble_gatt_session.dart';
import 'ble_platform_adapter.dart';
import '../logging/app_logger.dart';

enum BleDeviceSessionState { idle, connecting, ready, failed, closed }

enum BleDeviceSessionFailureReason {
  linkFailed,
  gattDiscoveryFailed,
  missingRequiredService,
  missingRequiredCharacteristic,
  missingRequiredAccess,
  identityReadFailed,
  identityMismatch,
  ambiguousProfile,
  cancelled,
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
  const BleDeviceSessionException(
    this.message, {
    this.reason = BleDeviceSessionFailureReason.operationFailed,
  });

  final String message;
  final BleDeviceSessionFailureReason reason;
  @override
  String toString() => message;
}

/// Builds one connection from a discovered device into a confirmed profile.
class BleDeviceSession {
  BleDeviceSession({
    required BleDiscoveredDevice discoveredDevice,
    required BlePlatformDevice device,
    required BleDeviceProfileResolver resolver,
    Duration gattOperationTimeout = defaultGattOperationTimeout,
  }) : _discoveredDevice = discoveredDevice,
       _device = device,
       _resolver = resolver,
       _gattOperationTimeout = gattOperationTimeout;

  /// A platform GATT Future is not guaranteed to complete after a peripheral
  /// becomes unresponsive. Without this bound, the feature orchestrator keeps
  /// its connecting operation forever and the UI cannot leave "连接中" until a
  /// later physical disconnect event happens.
  static const defaultGattOperationTimeout = Duration(seconds: 10);

  final BleDiscoveredDevice _discoveredDevice;
  final BlePlatformDevice _device;
  final BleDeviceProfileResolver _resolver;
  final Duration _gattOperationTimeout;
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
      try {
        await _device.connect(
          autoConnect: false,
          timeout: const Duration(seconds: 15),
        );
      } catch (_) {
        throw const BleDeviceSessionException(
          'Could not establish a BLE link',
          reason: BleDeviceSessionFailureReason.linkFailed,
        );
      }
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
      late final BleGattFacts facts;
      try {
        facts = await gatt.discover().timeout(_gattOperationTimeout);
      } catch (_) {
        throw const BleDeviceSessionException(
          'Could not discover the GATT table',
          reason: BleDeviceSessionFailureReason.gattDiscoveryFailed,
        );
      }
      AppLogger().debug(
        '[BleDeviceSession:${_discoveredDevice.device.id}] discovered GATT: '
        'services=${facts.serviceUuids.join(', ')}, '
        'characteristics=${facts.characteristics.map(_describeCharacteristic).join('; ')}',
      );
      final validations = _discoveredDevice.candidateProfiles
          .map((profile) => _resolver.validateGattStructure(profile, facts))
          .toList(growable: false);
      final structural = validations
          .where((validation) => validation.isCompatible)
          .map((validation) => validation.profile)
          .toList(growable: false);
      if (structural.isEmpty) {
        AppLogger().warning(
          '[BleDeviceSession:${_discoveredDevice.device.id}] rejected all '
          'candidate profiles by GATT structure: '
          '${validations.map(_describeValidation).join(' | ')}',
        );
        throw BleDeviceSessionException(
          'No candidate profile has compatible GATT structure',
          reason: _structuralFailureReason(validations),
        );
      }
      final values = await _readIdentityValues(gatt, facts, structural);
      final identityMatches = structural
          .where((profile) => _resolver.validateIdentity(profile, values))
          .toList(growable: false);
      if (identityMatches.isEmpty) {
        AppLogger().warning(
          '[BleDeviceSession:${_discoveredDevice.device.id}] rejected '
          'candidate profiles by identity value: '
          '${structural.map((profile) => profile.id).join(', ')}, '
          'read=${values.entries.map(_describeIdentityValue).join('; ')}',
        );
        throw const BleDeviceSessionException(
          'No candidate profile passed identity verification',
          reason: BleDeviceSessionFailureReason.identityMismatch,
        );
      }
      if (identityMatches.length > 1) {
        AppLogger().warning(
          '[BleDeviceSession:${_discoveredDevice.device.id}] ambiguous '
          'confirmed profiles: ${identityMatches.map((profile) => profile.id).join(', ')}',
        );
        throw const BleDeviceSessionException(
          'Multiple candidate profiles passed identity verification',
          reason: BleDeviceSessionFailureReason.ambiguousProfile,
        );
      }
      final profile = _resolver.confirmUnique(
        candidates: structural,
        facts: facts,
        characteristicValues: values,
      );
      if (profile == null) {
        throw const BleDeviceSessionException(
          'No unique device profile was confirmed',
          reason: BleDeviceSessionFailureReason.operationFailed,
        );
      }
      _confirmedProfile = profile;
      AppLogger().info(
        '[BleDeviceSession:${_discoveredDevice.device.id}] confirmed profile '
        '${profile.id}',
      );
      _transition(BleDeviceSessionState.ready);
      return profile;
    } catch (error) {
      await _cleanup(
        failed: true,
        reason:
            error is BleDeviceSessionException
                ? error.reason
                : BleDeviceSessionFailureReason.operationFailed,
      );
      rethrow;
    }
  }

  Future<Map<BleGattCharacteristicKey, List<int>>> _readIdentityValues(
    BleGattSession gatt,
    BleGattFacts facts,
    Iterable<BleDeviceProfile> candidates,
  ) async {
    final values = <BleGattCharacteristicKey, List<int>>{};
    final expected = candidates.expand(
      (profile) => profile.configuration.matchRule.readExpectations.map(
        (expectation) => (profile, expectation),
      ),
    );
    for (final entry in expected) {
      final key = entry.$2.resolveCharacteristicKey(entry.$1.configuration);
      if (values.containsKey(key)) continue;
      final matches =
          facts.characteristics
              .where(
                (fact) =>
                    BleGattCharacteristicKey(
                      serviceUuid: fact.serviceUuid,
                      characteristicUuid: fact.characteristicUuid,
                    ) ==
                    key,
              )
              .toList();
      if (matches.length != 1) continue;
      final fact = matches.single;
      try {
        values[key] = await gatt
            .read(
              BleGattCharacteristicRef(
                serviceUuid: fact.serviceUuid,
                characteristicUuid: fact.characteristicUuid,
              ),
            )
            .timeout(_gattOperationTimeout);
      } catch (_) {
        AppLogger().warning(
          '[BleDeviceSession:${_discoveredDevice.device.id}] could not read '
          'identity characteristic ${fact.serviceUuid}/${fact.characteristicUuid}',
        );
        throw const BleDeviceSessionException(
          'Could not read an identity characteristic',
          reason: BleDeviceSessionFailureReason.identityReadFailed,
        );
      }
    }
    return values;
  }

  Future<void> close() => _cleanup(failed: false);

  static String _describeCharacteristic(BleGattCharacteristicFact fact) =>
      '${fact.serviceUuid}/${fact.characteristicUuid}'
      '[${fact.access.map((access) => access.name).join(',')}]';

  static String _describeValidation(BleGattValidationResult validation) =>
      '${validation.profile.id}: '
      '${validation.failureReasons.isEmpty ? 'compatible' : validation.failureReasons.join(', ')}';

  static String _describeIdentityValue(
    MapEntry<BleGattCharacteristicKey, List<int>> entry,
  ) =>
      '${entry.key}=${entry.value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}';

  BleDeviceSessionFailureReason _structuralFailureReason(
    Iterable<BleGattValidationResult> validations,
  ) {
    final kinds = validations.expand((validation) => validation.failureKinds);
    if (kinds.contains(BleGattValidationFailureKind.missingRequiredService)) {
      return BleDeviceSessionFailureReason.missingRequiredService;
    }
    if (kinds.contains(
      BleGattValidationFailureKind.missingRequiredCharacteristic,
    )) {
      return BleDeviceSessionFailureReason.missingRequiredCharacteristic;
    }
    if (kinds.contains(BleGattValidationFailureKind.missingRequiredAccess)) {
      return BleDeviceSessionFailureReason.missingRequiredAccess;
    }
    return BleDeviceSessionFailureReason.incompatibleProfile;
  }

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
