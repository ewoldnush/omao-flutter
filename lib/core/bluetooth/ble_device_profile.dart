import 'dart:typed_data';

import 'models/device_signal.dart';

/// Describes the GATT endpoint and frame encoder for one BLE device protocol.
///
/// This is deliberately a core-BLE abstraction. It does not expose controller
/// pages, waveform configuration, or product-level device capabilities.
abstract interface class BleDeviceProfile {
  /// Immutable model/protocol metadata used by this profile.
  BleDeviceProfileConfig get configuration;

  /// Stable identifier persisted only when a caller needs to remember which
  /// protocol was selected for a device.
  String get id;

  /// GATT endpoints required to write signal packets for this protocol.
  BleSignalEndpoints get signalEndpoints;

  /// Encodes a device-independent signal into this profile's wire format.
  Uint8List encode(DeviceSignal signal);
}

/// The GATT endpoints used by a [BleDeviceProfile] for signal output.
class BleSignalEndpoints {
  const BleSignalEndpoints({
    required this.serviceUuid,
    required this.writeCharacteristicUuid,
    this.notifyCharacteristicUuid,
  });

  final String serviceUuid;
  final String writeCharacteristicUuid;
  final String? notifyCharacteristicUuid;
}

/// Stable meanings for GATT characteristics across device models.
///
/// Roles belong to core BLE only. They do not represent controller screens,
/// signal sources, or waveform channels.
enum BleCharacteristicRole {
  signalWrite,
  signalNotify,
  currentGear,
  batteryLevel,
  deviceName,
  vibrationType,
  remainingTime,
  controlSource,
  serialNumber,
  modelIdentity,
  firmwareRevision,
  hardwareRevision,
  manufacturerName,
  factoryDate,
  factoryCode,
  standbyTimeout,
  resetStandbyTimer,
}

enum BleGattAccess { read, notify, write }

/// GATT location and available operations for one semantic [role].
///
/// A missing [serviceUuid] deliberately means the characteristic is matched by
/// UUID alone. This supports legacy metadata whose private characteristic
/// service has not yet been verified; new protocol definitions should provide
/// the service UUID.
class BleCharacteristicDefinition {
  factory BleCharacteristicDefinition({
    String? serviceUuid,
    required String characteristicUuid,
    Set<BleGattAccess> access = const {},
    bool required = false,
  }) => BleCharacteristicDefinition._(
    serviceUuid: serviceUuid,
    characteristicUuid: characteristicUuid,
    access: Set.unmodifiable(access),
    required: required,
  );

  const BleCharacteristicDefinition._({
    required this.serviceUuid,
    required this.characteristicUuid,
    required this.access,
    required this.required,
  });

  final String? serviceUuid;
  final String characteristicUuid;
  final Set<BleGattAccess> access;
  final bool required;

  bool supports(BleGattAccess operation) => access.contains(operation);

  bool matches({String? serviceUuid, required String characteristicUuid}) =>
      _matchesUuid(this.characteristicUuid, characteristicUuid) &&
      (this.serviceUuid == null ||
          serviceUuid != null && _matchesUuid(this.serviceUuid!, serviceUuid));
}

/// Static configuration shared by profiles using the same BLE protocol shape.
///
/// The pure [BleDeviceProfileResolver] consumes matching and read-validation
/// metadata. Production scan and connection flows do not invoke it yet.
class BleDeviceProfileConfig {
  factory BleDeviceProfileConfig({
    required String id,
    required String modelName,
    BleSignalEndpoints? signalEndpoints,
    Map<BleCharacteristicRole, BleCharacteristicDefinition> characteristics =
        const {},
    BleDeviceMatchRule? matchRule,
  }) {
    final resolvedCharacteristics =
        <BleCharacteristicRole, BleCharacteristicDefinition>{
          ...characteristics,
        };
    final writeDefinition =
        resolvedCharacteristics[BleCharacteristicRole.signalWrite];

    if (signalEndpoints != null) {
      final legacyWrite = BleCharacteristicDefinition(
        serviceUuid: signalEndpoints.serviceUuid,
        characteristicUuid: signalEndpoints.writeCharacteristicUuid,
        access: const {BleGattAccess.write},
        required: true,
      );
      if (writeDefinition != null &&
          !writeDefinition.matches(
            serviceUuid: signalEndpoints.serviceUuid,
            characteristicUuid: signalEndpoints.writeCharacteristicUuid,
          )) {
        throw ArgumentError.value(
          signalEndpoints,
          'signalEndpoints',
          'must match the signalWrite characteristic definition',
        );
      }
      resolvedCharacteristics.putIfAbsent(
        BleCharacteristicRole.signalWrite,
        () => legacyWrite,
      );
      if (signalEndpoints.notifyCharacteristicUuid case final notifyUuid?) {
        resolvedCharacteristics.putIfAbsent(
          BleCharacteristicRole.signalNotify,
          () => BleCharacteristicDefinition(
            serviceUuid: signalEndpoints.serviceUuid,
            characteristicUuid: notifyUuid,
            access: const {BleGattAccess.read, BleGattAccess.notify},
          ),
        );
      }
    }

    final resolvedWrite =
        resolvedCharacteristics[BleCharacteristicRole.signalWrite];
    if (resolvedWrite == null) {
      throw ArgumentError.value(
        characteristics,
        'characteristics',
        'must define a signalWrite characteristic',
      );
    }
    if (resolvedWrite.serviceUuid == null ||
        !resolvedWrite.supports(BleGattAccess.write)) {
      throw ArgumentError.value(
        resolvedWrite,
        'characteristics',
        'signalWrite must declare its service UUID and write access',
      );
    }

    return BleDeviceProfileConfig._(
      id: id,
      modelName: modelName,
      characteristics: Map.unmodifiable(resolvedCharacteristics),
      matchRule: matchRule ?? BleDeviceMatchRule(),
    );
  }

  const BleDeviceProfileConfig._({
    required this.id,
    required this.modelName,
    required this.characteristics,
    required this.matchRule,
  });

  /// Stable protocol/model identifier, not a user-visible device name.
  final String id;

  /// Product-facing model name for diagnostics and future device selection.
  final String modelName;

  /// All known GATT characteristics, keyed by their BLE semantic role.
  final Map<BleCharacteristicRole, BleCharacteristicDefinition> characteristics;
  final BleDeviceMatchRule matchRule;

  BleCharacteristicDefinition? characteristicFor(BleCharacteristicRole role) =>
      characteristics[role];

  BleCharacteristicRole? roleFor({
    String? serviceUuid,
    required String characteristicUuid,
  }) {
    for (final entry in characteristics.entries) {
      if (entry.value.matches(
        serviceUuid: serviceUuid,
        characteristicUuid: characteristicUuid,
      )) {
        return entry.key;
      }
    }
    return null;
  }

  /// Compatibility view for the existing output boundary.
  BleSignalEndpoints get signalEndpoints {
    final write = characteristics[BleCharacteristicRole.signalWrite]!;
    final signalNotify = characteristics[BleCharacteristicRole.signalNotify];
    return BleSignalEndpoints(
      serviceUuid: write.serviceUuid!,
      writeCharacteristicUuid: write.characteristicUuid,
      notifyCharacteristicUuid:
          signalNotify?.characteristicUuid ??
          (write.supports(BleGattAccess.notify)
              ? write.characteristicUuid
              : null),
    );
  }
}

/// Values used by a resolver to identify and validate a device.
class BleDeviceMatchRule {
  factory BleDeviceMatchRule({
    List<String> namePrefixes = const [],
    int? manufacturerId,
    List<int> manufacturerDataPrefix = const [],
    List<String> requiredServiceUuids = const [],
    List<BleCharacteristicReadExpectation> readExpectations = const [],
  }) => BleDeviceMatchRule._(
    namePrefixes: List.unmodifiable(namePrefixes),
    manufacturerId: manufacturerId,
    manufacturerDataPrefix: List.unmodifiable(manufacturerDataPrefix),
    requiredServiceUuids: List.unmodifiable(requiredServiceUuids),
    readExpectations: List.unmodifiable(readExpectations),
  );

  const BleDeviceMatchRule._({
    required this.namePrefixes,
    required this.manufacturerId,
    required this.manufacturerDataPrefix,
    required this.requiredServiceUuids,
    required this.readExpectations,
  });

  final List<String> namePrefixes;
  final int? manufacturerId;
  final List<int> manufacturerDataPrefix;
  final List<String> requiredServiceUuids;
  final List<BleCharacteristicReadExpectation> readExpectations;
}

/// Expected value for a characteristic read used to validate a device model.
class BleCharacteristicReadExpectation {
  factory BleCharacteristicReadExpectation({
    required String characteristicUuid,
    required List<int> expectedValue,
  }) => BleCharacteristicReadExpectation._(
    characteristicUuid: characteristicUuid,
    expectedValue: List.unmodifiable(expectedValue),
  );

  const BleCharacteristicReadExpectation._({
    required this.characteristicUuid,
    required this.expectedValue,
  });

  final String characteristicUuid;
  final List<int> expectedValue;
}

bool _matchesUuid(String left, String right) =>
    left.trim().toUpperCase() == right.trim().toUpperCase();
