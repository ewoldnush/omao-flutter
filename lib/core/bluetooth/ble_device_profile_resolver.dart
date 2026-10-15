import 'ble_device_profile.dart';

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
    Map<String, List<int>> characteristicValues = const {},
  }) : manufacturerData = Map<int, List<int>>.unmodifiable({
         for (final entry in manufacturerData.entries)
           entry.key: List<int>.unmodifiable(entry.value),
       }),
       serviceUuids = Set<String>.unmodifiable(
         serviceUuids.map(_normalizeUuid),
       ),
       characteristicValues = Map<String, List<int>>.unmodifiable({
         for (final entry in characteristicValues.entries)
           _normalizeUuid(entry.key): List<int>.unmodifiable(entry.value),
       });

  final String name;
  final Map<int, List<int>> manufacturerData;
  final Set<String> serviceUuids;
  final Map<String, List<int>> characteristicValues;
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
        (profile) => _matches(
          profile.configuration.matchRule,
          input,
          includeReadExpectations: false,
        ),
      ),
    );
  }

  BleDeviceProfile? resolve(BleDeviceProfileResolutionInput input) {
    for (final profile in _profiles) {
      if (_matches(profile.configuration.matchRule, input)) return profile;
    }
    return null;
  }

  bool _matches(
    BleDeviceMatchRule rule,
    BleDeviceProfileResolutionInput input, {
    bool includeReadExpectations = true,
  }) {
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

    if (!rule.requiredServiceUuids.every(
      (uuid) => input.serviceUuids.contains(_normalizeUuid(uuid)),
    )) {
      return false;
    }

    return !includeReadExpectations ||
        rule.readExpectations.every((expectation) {
          final value =
              input.characteristicValues[_normalizeUuid(
                expectation.characteristicUuid,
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
