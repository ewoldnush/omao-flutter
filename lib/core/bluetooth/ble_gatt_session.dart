import 'dart:async';

import 'ble_device_profile.dart';
import 'ble_gatt_facts.dart';
import 'ble_platform_adapter.dart';

class BleGattCharacteristicRef {
  const BleGattCharacteristicRef({
    required this.serviceUuid,
    required this.characteristicUuid,
  });

  final String serviceUuid;
  final String characteristicUuid;
}

/// Runtime GATT I/O boundary for one already-connected platform device.
class BleGattSession {
  BleGattSession({required String deviceId, required BlePlatformDevice device})
    : _deviceId = deviceId,
      _device = device;

  final String _deviceId;
  final BlePlatformDevice _device;
  final Map<String, BlePlatformCharacteristic> _characteristics = {};
  var _closed = false;

  String get deviceId => _deviceId;

  Future<BleGattFacts> discover() async {
    _ensureActive();
    final services = await _device.discoverServices();
    _ensureActive();
    _characteristics.clear();
    final facts = <BleGattCharacteristicFact>[];
    for (final service in services) {
      for (final characteristic in service.characteristics) {
        final access = <BleGattAccess>{
          if (characteristic.properties.read) BleGattAccess.read,
          if (characteristic.properties.write ||
              characteristic.properties.writeWithoutResponse)
            BleGattAccess.write,
          if (characteristic.properties.notify) BleGattAccess.notify,
        };
        _characteristics[_key(service.uuid, characteristic.uuid)] =
            characteristic;
        facts.add(
          BleGattCharacteristicFact(
            serviceUuid: service.uuid,
            characteristicUuid: characteristic.uuid,
            access: access,
          ),
        );
      }
    }
    return BleGattFacts(
      serviceUuids: services.map((service) => service.uuid),
      characteristics: facts,
    );
  }

  Future<List<int>> read(BleGattCharacteristicRef ref) async {
    _ensureActive();
    return _resolve(ref).read();
  }

  Future<void> write(BleGattCharacteristicRef ref, List<int> value) async {
    _ensureActive();
    final characteristic = _resolve(ref);
    await characteristic.write(
      List<int>.unmodifiable(value),
      withoutResponse: characteristic.properties.writeWithoutResponse,
    );
  }

  /// Enables notifications before returning a stream whose listener attaches
  /// directly to the platform characteristic. This makes a completed
  /// subscription setup observable to callers: a link loss immediately after
  /// `await subscribe(...)` can still cancel the platform stream.
  Future<Stream<List<int>>> subscribe(BleGattCharacteristicRef ref) async {
    _ensureActive();
    final characteristic = _resolve(ref);
    if (!characteristic.properties.notify) {
      throw StateError('Characteristic does not support notifications');
    }
    await characteristic.setNotifyValue(true);
    _ensureActive();

    late final StreamController<List<int>> controller;
    StreamSubscription<List<int>>? platformSubscription;
    controller = StreamController<List<int>>(
      onListen: () {
        platformSubscription = characteristic.lastValueStream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
      },
      onCancel: () async {
        await platformSubscription?.cancel();
        platformSubscription = null;
        // A physical disconnect can race with cancellation of a telemetry
        // subscription. Never send a plugin GATT operation after this session
        // has been closed or its device has already disconnected.
        if (!_closed && _device.isConnected) {
          try {
            await characteristic.setNotifyValue(false);
          } catch (_) {
            // The link may disappear between the check above and the plugin
            // call. That teardown race is not a notification-stream failure
            // and must not abort Manager disconnect cleanup.
            if (!_closed && _device.isConnected) rethrow;
          }
        }
      },
    );
    return controller.stream;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _characteristics.clear();
  }

  BlePlatformCharacteristic _resolve(BleGattCharacteristicRef ref) {
    final result =
        _characteristics[_key(ref.serviceUuid, ref.characteristicUuid)];
    if (result == null) {
      throw StateError('Unknown GATT characteristic');
    }
    return result;
  }

  void _ensureActive() {
    if (_closed || !_device.isConnected) {
      throw StateError('GATT session is closed');
    }
  }

  String _key(String serviceUuid, String characteristicUuid) =>
      '${serviceUuid.trim().toUpperCase()}/${characteristicUuid.trim().toUpperCase()}';
}
