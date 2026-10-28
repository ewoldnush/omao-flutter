import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_gatt_session.dart';
import 'package:omao_app/core/bluetooth/ble_platform_adapter.dart';

void main() {
  group('core.bluetooth.gatt-session', () {
    test('discover.exposes-immutable-structure', () async {
      final session = BleGattSession(deviceId: 'a', device: _device());
      final facts = await session.discover();
      expect(facts.serviceUuids, {'S'});
      expect(facts.characteristics.single.characteristicUuid, 'C');
    });
    test('io.routes-by-service-and-characteristic', () async {
      final device = _device();
      final session = BleGattSession(deviceId: 'a', device: device);
      await session.discover();
      await session.write(
        const BleGattCharacteristicRef(
          serviceUuid: 'S',
          characteristicUuid: 'C',
        ),
        [1],
      );
      expect(device.characteristic.writes, [
        [1],
      ]);
    });
    test('discover.treats-write-with-response-as-write-access', () async {
      final device = _device();
      device
          .characteristic
          .properties = const BlePlatformCharacteristicProperties(
        write: true,
        writeWithoutResponse: false,
        read: true,
        notify: true,
      );
      final facts =
          await BleGattSession(deviceId: 'a', device: device).discover();

      expect(
        facts.characteristics.single.access,
        contains(BleGattAccess.write),
      );
    });
    test('subscribe.cancel-disables-notifications', () async {
      final device = _device();
      final session = BleGattSession(deviceId: 'a', device: device);
      await session.discover();
      final sub = session
          .subscribe(
            const BleGattCharacteristicRef(
              serviceUuid: 'S',
              characteristicUuid: 'C',
            ),
          )
          .listen((_) {});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(device.characteristic.notify, [true, false]);
      await session.close();
    });
    test('subscribe.cancel-after-link-loss-skips-notify-disable', () async {
      final device = _device();
      final session = BleGattSession(deviceId: 'a', device: device);
      await session.discover();
      final sub = session
          .subscribe(
            const BleGattCharacteristicRef(
              serviceUuid: 'S',
              characteristicUuid: 'C',
            ),
          )
          .listen((_) {});
      await Future<void>.delayed(Duration.zero);

      device.connected = false;
      await sub.cancel();

      expect(device.characteristic.notify, [true]);
      await session.close();
    });
    test('disconnect.invalidates-operations', () async {
      final device = _device()..connected = false;
      expect(
        () => BleGattSession(deviceId: 'a', device: device).discover(),
        throwsStateError,
      );
    });
    test('failure.propagates-without-profile-decision', () async {
      final error = StateError('bad');
      final device = _device()..error = error;
      await expectLater(
        BleGattSession(deviceId: 'a', device: device).discover(),
        throwsA(same(error)),
      );
    });
  });
}

_Device _device() => _Device();

class _Device implements BlePlatformDevice {
  final characteristic = _Characteristic();
  bool connected = true;
  Object? error;
  @override
  bool get isConnected => connected;
  @override
  Stream<bool> get connectionState => const Stream.empty();
  @override
  Future<void> connect({
    required bool autoConnect,
    required Duration timeout,
  }) async {}
  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<List<BlePlatformService>> discoverServices() async {
    if (error case final Object value) throw value;
    return [_Service(characteristic)];
  }
}

class _Service implements BlePlatformService {
  _Service(this.characteristic);
  final _Characteristic characteristic;
  @override
  String get uuid => 'S';
  @override
  List<BlePlatformCharacteristic> get characteristics => [characteristic];
}

class _Characteristic implements BlePlatformCharacteristic {
  final writes = <List<int>>[];
  final notify = <bool>[];
  final _notifications = StreamController<List<int>>.broadcast();
  @override
  BlePlatformCharacteristicProperties properties =
      const BlePlatformCharacteristicProperties(
        writeWithoutResponse: true,
        read: true,
        notify: true,
      );
  @override
  String get uuid => 'C';
  @override
  Stream<List<int>> get lastValueStream => _notifications.stream;
  @override
  Future<List<int>> read() async => [1];
  @override
  Future<void> setNotifyValue(bool enabled) async {
    notify.add(enabled);
  }

  @override
  Future<void> write(List<int> value, {required bool withoutResponse}) async {
    writes.add(value);
  }
}
