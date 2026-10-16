import 'ble_device_profile.dart';

class BleGattCharacteristicFact {
  BleGattCharacteristicFact({
    required this.serviceUuid,
    required this.characteristicUuid,
    Set<BleGattAccess> access = const {},
  }) : access = Set.unmodifiable(access);

  final String serviceUuid;
  final String characteristicUuid;
  final Set<BleGattAccess> access;
}

class BleGattFacts {
  BleGattFacts({
    Iterable<String> serviceUuids = const [],
    Iterable<BleGattCharacteristicFact> characteristics = const [],
  }) : serviceUuids = Set.unmodifiable(serviceUuids.map(_uuid)),
       characteristics = List.unmodifiable(characteristics);

  final Set<String> serviceUuids;
  final List<BleGattCharacteristicFact> characteristics;
}

String _uuid(String value) => value.trim().toUpperCase();
