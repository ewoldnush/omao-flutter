import 'ble_gatt_characteristic_key.dart';
import 'ble_signal_frame_encoder.dart';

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

  /// The protocol-specific encoder for motor control frames.
  BleSignalFrameEncoder get signalFrameEncoder;

  /// GATT endpoints required to write signal packets for this protocol.
  BleSignalEndpoints get signalEndpoints;
}

/// Combines immutable model metadata with its motor-control frame encoder.
///
/// Different hardware models may reuse an encoder when their control frames
/// match, while supplying distinct GATT and identity configuration.
class ConfiguredBleDeviceProfile implements BleDeviceProfile {
  const ConfiguredBleDeviceProfile({
    required this.configuration,
    required this.signalFrameEncoder,
  });

  @override
  final BleDeviceProfileConfig configuration;

  @override
  final BleSignalFrameEncoder signalFrameEncoder;

  @override
  String get id => configuration.id;

  @override
  BleSignalEndpoints get signalEndpoints => configuration.signalEndpoints;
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
  /// 电机控制 / 指令写入
  /// UUID: F320
  signalWrite,

  /// 信号通知 / 状态上报
  signalNotify,

  /// 当前档位
  /// UUID: F220
  currentGear,

  /// 电池电量 (Battery Level)
  /// UUID: 2A19
  batteryLevel,

  /// 设备名称 (Device Name)
  /// UUID: 2A00
  deviceName,

  /// 震动模式 / 类型
  /// UUID: F221 或者 F222
  vibrationType,

  /// 待机剩余时间
  /// UUID: F241
  remainingTime,

  /// 控制源控制 (Control Source)
  /// UUID: F260
  controlSource,

  /// 序列号 (Serial Number String)
  /// UUID: 2A25
  serialNumber,

  /// 型号标识 (Model Number String)
  /// UUID: 2A24
  modelIdentity,

  /// 固件版本号 (Firmware Revision String)
  /// UUID: 2A26
  firmwareRevision,

  /// 硬件版本号 (Hardware Revision String)
  /// UUID: 2A27
  hardwareRevision,

  /// 制造商名称 (Manufacturer Name String)
  /// UUID: 2A29
  manufacturerName,

  /// 出厂日期
  /// UUID: F201
  factoryDate,

  /// 工厂代码 / 出厂识别码
  /// UUID: F202
  factoryCode,

  /// 自动关机/待机超时设置
  /// UUID: F240
  standbyTimeout,

  /// 重置待机定时器
  /// UUID: F242
  resetStandbyTimer,
}

enum BleGattAccess { read, notify, write }

/// The fact used to decide whether a newly connected peripheral is the same
/// physical device as a previously confirmed session.
///
/// This is intentionally profile metadata. A platform device id is useful for
/// locating a scan candidate in one app runtime, while devices that expose a
/// stable serial number can require the stronger GATT proof after connecting.
enum BleRecoveryIdentityStrategy {
  /// The platform address/peer identifier is the product-approved identity.
  ///
  /// OMAO-ONE currently uses this strategy for in-memory recovery. Its
  /// persistent device-record policy may additionally use an advertised MAC.
  platformDeviceId,

  /// The non-empty Device Information serial-number characteristic (`2A25`)
  /// is the physical-device identity.
  serialNumber,
}

/// Case normalization explicitly declared by a serial-number Profile.
///
/// Serial proofs stay case-sensitive unless the hardware contract guarantees
/// ASCII-only case insensitivity. This intentionally avoids Unicode folding.
enum BleSerialNumberCasePolicy { caseSensitive, asciiCaseInsensitive }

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
    BleRecoveryIdentityStrategy recoveryIdentityStrategy =
        BleRecoveryIdentityStrategy.platformDeviceId,
    BleSerialNumberCasePolicy serialNumberCasePolicy =
        BleSerialNumberCasePolicy.caseSensitive,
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
    if (recoveryIdentityStrategy == BleRecoveryIdentityStrategy.serialNumber) {
      final serial =
          resolvedCharacteristics[BleCharacteristicRole.serialNumber];
      if (serial == null ||
          serial.serviceUuid == null ||
          !serial.supports(BleGattAccess.read)) {
        throw ArgumentError.value(
          characteristics,
          'characteristics',
          'serialNumber identity requires a readable serialNumber characteristic',
        );
      }
    }

    return BleDeviceProfileConfig._(
      id: id,
      modelName: modelName,
      characteristics: Map.unmodifiable(resolvedCharacteristics),
      matchRule: matchRule ?? BleDeviceMatchRule(),
      recoveryIdentityStrategy: recoveryIdentityStrategy,
      serialNumberCasePolicy: serialNumberCasePolicy,
    );
  }

  const BleDeviceProfileConfig._({
    required this.id,
    required this.modelName,
    required this.characteristics,
    required this.matchRule,
    required this.recoveryIdentityStrategy,
    required this.serialNumberCasePolicy,
  });

  /// Stable protocol/model identifier, not a user-visible device name.
  final String id;

  /// Product-facing model name for diagnostics and future device selection.
  final String modelName;

  /// All known GATT characteristics, keyed by their BLE semantic role.
  final Map<BleCharacteristicRole, BleCharacteristicDefinition> characteristics;
  final BleDeviceMatchRule matchRule;

  /// Profile-approved proof used only by automatic recovery after link loss.
  ///
  /// This is not the future persistent `deviceIdentityStrategy` used by
  /// device records; that policy may additionally use advertisement facts.
  final BleRecoveryIdentityStrategy recoveryIdentityStrategy;
  final BleSerialNumberCasePolicy serialNumberCasePolicy;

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
    List<String> deviceNames = const [],
    List<String> namePrefixes = const [],
    int? manufacturerId,
    List<int> manufacturerDataPrefix = const [],
    List<String> requiredServiceUuids = const [],
    List<String> optionalServiceUuids = const [],
    List<BleCharacteristicReadExpectation> readExpectations = const [],
  }) {
    final required = List<String>.unmodifiable(requiredServiceUuids);
    final optional = List<String>.unmodifiable(optionalServiceUuids);
    final normalizedRequired =
        required.map((uuid) => uuid.trim().toUpperCase()).toSet();
    if (optional.any(
      (uuid) => normalizedRequired.contains(uuid.trim().toUpperCase()),
    )) {
      throw ArgumentError.value(
        optionalServiceUuids,
        'optionalServiceUuids',
        'must not also be declared as required',
      );
    }
    return BleDeviceMatchRule._(
      deviceNames: List.unmodifiable(deviceNames),
      namePrefixes: List.unmodifiable(namePrefixes),
      manufacturerId: manufacturerId,
      manufacturerDataPrefix: List.unmodifiable(manufacturerDataPrefix),
      requiredServiceUuids: required,
      optionalServiceUuids: optional,
      readExpectations: List.unmodifiable(readExpectations),
    );
  }

  const BleDeviceMatchRule._({
    required this.deviceNames,
    required this.namePrefixes,
    required this.manufacturerId,
    required this.manufacturerDataPrefix,
    required this.requiredServiceUuids,
    required this.optionalServiceUuids,
    required this.readExpectations,
  });

  final List<String> namePrefixes;

  /// Exact advertised names used by the new discovery flow.
  final List<String> deviceNames;
  final int? manufacturerId;
  final List<int> manufacturerDataPrefix;

  /// Services required to identify and establish the protocol session.
  final List<String> requiredServiceUuids;

  /// Services that enable optional metadata or controls when present.
  ///
  /// Their absence never rejects a profile. Callers can use resolver details
  /// to choose the corresponding available/missing processing path.
  final List<String> optionalServiceUuids;
  final List<BleCharacteristicReadExpectation> readExpectations;
}

/// Expected value for a characteristic read used to validate a device model.
class BleCharacteristicReadExpectation {
  factory BleCharacteristicReadExpectation({
    BleCharacteristicRole? role,
    String? serviceUuid,
    String? characteristicUuid,
    required List<int> expectedValue,
  }) {
    final hasRole = role != null;
    final hasExplicitLocation =
        serviceUuid != null || characteristicUuid != null;
    if (hasRole == hasExplicitLocation) {
      throw ArgumentError(
        'Provide either role or serviceUuid + characteristicUuid',
      );
    }
    if (!hasRole && (serviceUuid == null || characteristicUuid == null)) {
      throw ArgumentError(
        'An explicit read expectation requires serviceUuid and '
        'characteristicUuid',
      );
    }
    return BleCharacteristicReadExpectation._(
      role: role,
      serviceUuid: serviceUuid,
      characteristicUuid: characteristicUuid,
      expectedValue: List.unmodifiable(expectedValue),
    );
  }

  const BleCharacteristicReadExpectation._({
    required this.role,
    required this.serviceUuid,
    required this.characteristicUuid,
    required this.expectedValue,
  });

  final BleCharacteristicRole? role;
  final String? serviceUuid;
  final String? characteristicUuid;
  final List<int> expectedValue;

  BleGattCharacteristicKey resolveCharacteristicKey(
    BleDeviceProfileConfig profile,
  ) {
    final explicitServiceUuid = serviceUuid;
    final explicitCharacteristicUuid = characteristicUuid;
    if (explicitServiceUuid != null && explicitCharacteristicUuid != null) {
      return BleGattCharacteristicKey(
        serviceUuid: explicitServiceUuid,
        characteristicUuid: explicitCharacteristicUuid,
      );
    }
    final definition = profile.characteristicFor(role!);
    if (definition == null || definition.serviceUuid == null) {
      throw StateError('Read expectation role is not configured: $role');
    }
    return BleGattCharacteristicKey(
      serviceUuid: definition.serviceUuid!,
      characteristicUuid: definition.characteristicUuid,
    );
  }
}

bool _matchesUuid(String left, String right) =>
    left.trim().toUpperCase() == right.trim().toUpperCase();
