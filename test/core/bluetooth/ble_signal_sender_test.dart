import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';

void main() {
  Logger.level = Level.off;

  group('core.bluetooth.sender', () {
    test('idle.stops-timer-after-one-final-write', () async {
      final manager = _RecordingBleConnectionManager(isConnected: true);
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
      await Future<void>.delayed(BleSignalSender.sendInterval * 2);

      expect(manager.payloads, [
        Uint8List.fromList([0, 0, 0, 200, 0]),
      ]);
      expect(sender.isRunning, isFalse);
      expect(sender.currentSignal, isNull);
    });

    test('disconnected.idle-stops-without-write', () async {
      final manager = _RecordingBleConnectionManager(isConnected: false);
      final sender = BleSignalSender(manager, BleDeviceProtocol());
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.story),
      );
      await Future<void>.delayed(BleSignalSender.sendInterval * 2);

      expect(manager.payloads, isEmpty);
      expect(sender.isRunning, isFalse);
    });
  });
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  _RecordingBleConnectionManager({required this.isConnected});

  @override
  final bool isConnected;

  final payloads = <Uint8List>[];

  @override
  Future<void> writePayload(Uint8List payload) async {
    payloads.add(payload);
  }
}
