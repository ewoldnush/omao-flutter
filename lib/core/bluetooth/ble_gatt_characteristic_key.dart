/// Immutable identity of one GATT characteristic within one service.
///
/// Characteristic UUIDs are not globally unique across services. Any fact
/// used to read, validate, cache or decode a characteristic must retain this
/// complete pair rather than using the characteristic UUID alone.
class BleGattCharacteristicKey {
  const BleGattCharacteristicKey({
    required this.serviceUuid,
    required this.characteristicUuid,
  });

  final String serviceUuid;
  final String characteristicUuid;

  String get normalizedServiceUuid => _normalize(serviceUuid);
  String get normalizedCharacteristicUuid => _normalize(characteristicUuid);

  @override
  bool operator ==(Object other) =>
      other is BleGattCharacteristicKey &&
      normalizedServiceUuid == other.normalizedServiceUuid &&
      normalizedCharacteristicUuid == other.normalizedCharacteristicUuid;

  @override
  int get hashCode =>
      Object.hash(normalizedServiceUuid, normalizedCharacteristicUuid);

  @override
  String toString() => '$normalizedServiceUuid/$normalizedCharacteristicUuid';
}

String _normalize(String value) => value.trim().toUpperCase();
