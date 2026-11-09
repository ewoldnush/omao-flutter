import 'ble_device_profile.dart';
import 'ble_gatt_characteristic_key.dart';
import 'ble_gatt_facts.dart';

/// Advertisement and optional GATT-read facts used for profile resolution.
///
/// This is intentionally independent from a BLE plugin. Connection code can
/// adapt plugin scan and read results into this value when profile selection is
/// wired into the production flow.
class BleDeviceProfileResolutionInput {
  BleDeviceProfileResolutionInput({
    required this.name,
    Map<int, List<int>> manufacturerData = const {},
    Iterable<String> serviceUuids = const [],
    Map<BleGattCharacteristicKey, List<int>> characteristicValues = const {},
  }) : manufacturerData = Map<int, List<int>>.unmodifiable({
         for (final entry in manufacturerData.entries)
           entry.key: List<int>.unmodifiable(entry.value),
       }),
       serviceUuids = Set<String>.unmodifiable(
         serviceUuids.map(_normalizeUuid),
       ),
       characteristicValues =
           Map<BleGattCharacteristicKey, List<int>>.unmodifiable({
             for (final entry in characteristicValues.entries)
               entry.key: List<int>.unmodifiable(entry.value),
           });

  final String name;
  final Map<int, List<int>> manufacturerData;
  final Set<String> serviceUuids;
  final Map<BleGattCharacteristicKey, List<int>> characteristicValues;
}

/// A resolved profile and the optional services observed for this device.
///
/// A missing optional service does not make the profile incompatible. The two
/// sets let the connection layer explicitly choose whether to configure an
/// optional GATT branch instead of treating its absence as an identification
/// failure.
class BleDeviceProfileResolution {
  BleDeviceProfileResolution({
    required this.profile,
    required Iterable<String> availableOptionalServiceUuids,
    required Iterable<String> missingOptionalServiceUuids,
  }) : availableOptionalServiceUuids = Set<String>.unmodifiable(
         availableOptionalServiceUuids.map(_normalizeUuid),
       ),
       missingOptionalServiceUuids = Set<String>.unmodifiable(
         missingOptionalServiceUuids.map(_normalizeUuid),
       );

  final BleDeviceProfile profile;
  final Set<String> availableOptionalServiceUuids;
  final Set<String> missingOptionalServiceUuids;
}

enum BleGattValidationFailureKind {
  missingRequiredService,
  missingRequiredCharacteristic,
  missingRequiredAccess,
}

class BleGattValidationResult {
  const BleGattValidationResult({
    required this.profile,
    required this.isCompatible,
    this.failureReasons = const [],
    this.failureKinds = const [],
    this.availableOptionalServiceUuids = const {},
    this.missingOptionalServiceUuids = const {},
  });

  final BleDeviceProfile profile;
  final bool isCompatible;
  final List<String> failureReasons;
  final List<BleGattValidationFailureKind> failureKinds;
  final Set<String> availableOptionalServiceUuids;
  final Set<String> missingOptionalServiceUuids;
}

/// Selects the first profile whose declared model constraints all match.
///
/// It has no scan, connection, GATT-read, or write side effects. A caller must
/// supply any characteristics required by the candidate profiles before a
/// profile with read expectations can resolve.
class BleDeviceProfileResolver {
  const BleDeviceProfileResolver(this._profiles);

  final List<BleDeviceProfile> _profiles;

  /// Returns profiles whose advertisement-level constraints match [input].
  ///
  /// Characteristic read expectations are intentionally deferred until after a
  /// connection has discovered the device GATT table and collected the
  /// required values.
  List<BleDeviceProfile> candidatesForAdvertisement(
    BleDeviceProfileResolutionInput input,
  ) {
    return List<BleDeviceProfile>.unmodifiable(
      _profiles.where(
        (profile) => _matches(profile, input, includeReadExpectations: false),
      ),
    );
  }

  /// Advertisement matching deliberately ignores GATT requirements: a device
  /// is not required to publish its complete service table in advertisements.
  List<BleDeviceProfile> matchAdvertisement(
    BleDeviceProfileResolutionInput input,
  ) => List<BleDeviceProfile>.unmodifiable(
    _profiles.where((profile) {
      final rule = profile.configuration.matchRule;
      if (rule.deviceNames.isNotEmpty &&
          !(rule.allowEmptyAdvertisementName && input.name.trim().isEmpty) &&
          !rule.deviceNames.any((name) => input.name.trim() == name.trim())) {
        return false;
      }
      return _matches(
        profile,
        input,
        includeServices: false,
        includeReadExpectations: false,
      );
    }),
  );

  BleGattValidationResult validateGattStructure(
    BleDeviceProfile profile,
    BleGattFacts facts,
  ) {
    final rule = profile.configuration.matchRule;
    final failures = <String>[];
    final failureKinds = <BleGattValidationFailureKind>[];
    for (final uuid in rule.requiredServiceUuids) {
      if (!facts.serviceUuids.contains(_normalizeUuid(uuid))) {
        failures.add('missing required service $uuid');
        failureKinds.add(BleGattValidationFailureKind.missingRequiredService);
      }
    }
    for (final definition in profile.configuration.characteristics.values) {
      if (!definition.required) {
        continue;
      }
      final matchingCharacteristics = facts.characteristics.where(
        (fact) =>
            _normalizeUuid(fact.serviceUuid) ==
                _normalizeUuid(definition.serviceUuid!) &&
            _normalizeUuid(fact.characteristicUuid) ==
                _normalizeUuid(definition.characteristicUuid),
      );
      if (matchingCharacteristics.isEmpty) {
        failures.add(
          'missing required characteristic ${definition.characteristicUuid}',
        );
        failureKinds.add(
          BleGattValidationFailureKind.missingRequiredCharacteristic,
        );
      } else if (!matchingCharacteristics.any(
        (fact) => definition.access.every(fact.access.contains),
      )) {
        failures.add(
          'missing required access ${definition.characteristicUuid}',
        );
        failureKinds.add(BleGattValidationFailureKind.missingRequiredAccess);
      }
    }
    final available =
        rule.optionalServiceUuids
            .where((uuid) => facts.serviceUuids.contains(_normalizeUuid(uuid)))
            .map(_normalizeUuid)
            .toSet();
    final missing =
        rule.optionalServiceUuids
            .where((uuid) => !facts.serviceUuids.contains(_normalizeUuid(uuid)))
            .map(_normalizeUuid)
            .toSet();
    return BleGattValidationResult(
      profile: profile,
      isCompatible: failures.isEmpty,
      failureReasons: List.unmodifiable(failures),
      failureKinds: List.unmodifiable(failureKinds),
      availableOptionalServiceUuids: Set.unmodifiable(available),
      missingOptionalServiceUuids: Set.unmodifiable(missing),
    );
  }

  bool validateIdentity(
    BleDeviceProfile profile,
    Map<BleGattCharacteristicKey, List<int>> characteristicValues,
  ) {
    return profile.configuration.matchRule.readExpectations.every((
      expectation,
    ) {
      final value =
          characteristicValues[expectation.resolveCharacteristicKey(
            profile.configuration,
          )];
      return value != null && _isEqual(value, expectation.expectedValue);
    });
  }

  /// Returns a profile only when GATT and identity evidence selects one.
  /// `null` deliberately represents both no match and an ambiguous match.
  BleDeviceProfile? confirmUnique({
    required Iterable<BleDeviceProfile> candidates,
    required BleGattFacts facts,
    Map<BleGattCharacteristicKey, List<int>> characteristicValues = const {},
  }) {
    final matches = candidates.where(
      (profile) =>
          validateGattStructure(profile, facts).isCompatible &&
          validateIdentity(profile, characteristicValues),
    );
    return matches.length == 1 ? matches.single : null;
  }

  BleDeviceProfile? resolve(BleDeviceProfileResolutionInput input) {
    return resolveWithServiceAvailability(input)?.profile;
  }

  /// Resolves a profile and reports which declared optional services exist.
  ///
  /// Required services still participate in matching. Optional services never
  /// reject a candidate: their presence only selects the corresponding
  /// post-resolution processing branch for the caller.
  BleDeviceProfileResolution? resolveWithServiceAvailability(
    BleDeviceProfileResolutionInput input,
  ) {
    for (final profile in _profiles) {
      final rule = profile.configuration.matchRule;
      if (!_matches(profile, input)) continue;
      final available = rule.optionalServiceUuids.where(
        (uuid) => input.serviceUuids.contains(_normalizeUuid(uuid)),
      );
      final missing = rule.optionalServiceUuids.where(
        (uuid) => !input.serviceUuids.contains(_normalizeUuid(uuid)),
      );
      return BleDeviceProfileResolution(
        profile: profile,
        availableOptionalServiceUuids: available,
        missingOptionalServiceUuids: missing,
      );
    }
    return null;
  }

  bool _matches(
    BleDeviceProfile profile,
    BleDeviceProfileResolutionInput input, {
    bool includeReadExpectations = true,
    bool includeServices = true,
  }) {
    final rule = profile.configuration.matchRule;
    final name = input.name.trim();
    if (rule.namePrefixes.isNotEmpty &&
        !rule.namePrefixes.any(name.startsWith)) {
      return false;
    }

    final manufacturerData =
        rule.manufacturerId == null
            ? input.manufacturerData.values
            : input.manufacturerData.containsKey(rule.manufacturerId)
            ? [input.manufacturerData[rule.manufacturerId]!]
            : const <List<int>>[];
    if (rule.manufacturerId != null && manufacturerData.isEmpty) return false;
    if (rule.manufacturerDataPrefix.isNotEmpty &&
        !manufacturerData.any(
          (data) => _startsWith(data, rule.manufacturerDataPrefix),
        )) {
      return false;
    }

    if (includeServices &&
        !rule.requiredServiceUuids.every(
          (uuid) => input.serviceUuids.contains(_normalizeUuid(uuid)),
        )) {
      return false;
    }

    return !includeReadExpectations ||
        rule.readExpectations.every((expectation) {
          final value =
              input.characteristicValues[expectation.resolveCharacteristicKey(
                profile.configuration,
              )];
          return value != null && _isEqual(value, expectation.expectedValue);
        });
  }
}

bool _startsWith(List<int> value, List<int> prefix) =>
    value.length >= prefix.length &&
    Iterable<int>.generate(
      prefix.length,
    ).every((index) => value[index] == prefix[index]);

bool _isEqual(List<int> left, List<int> right) =>
    left.length == right.length &&
    Iterable<int>.generate(
      left.length,
    ).every((index) => left[index] == right[index]);

String _normalizeUuid(String value) => value.trim().toUpperCase();
