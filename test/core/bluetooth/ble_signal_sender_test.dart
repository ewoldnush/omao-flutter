import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/gatt_command_queue.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';

void main() {
  test('a slow write never overlaps the next 200ms tick', () async {
    final transport = _FakeTransport();
    final writeGate = Completer<bool>();
    transport.onWrite = (_, {required isSafetyStop}) => writeGate.future;
    final sender = BleSignalSender(transport, BleDeviceProtocol());

    sender.updateSignal(
      const BleSignal(swing: 33, vibration: 66, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 450));

    expect(transport.writeCount, 1);
    writeGate.complete(true);
    await Future<void>.delayed(Duration.zero);
    sender.stop();
  });

  test(
    'idle sender stops only after the safety payload really succeeds',
    () async {
      final transport = _FakeTransport()..results.addAll([false, true]);
      final sender = BleSignalSender(transport, BleDeviceProtocol());

      sender.updateSignal(
        const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(sender.isRunning, isTrue);
      expect(transport.safetyFlags, [true]);

      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(sender.isRunning, isFalse);
      expect(transport.safetyFlags, [true, true]);
    },
  );

  test('a cancelled safety write is ignored while disconnecting', () async {
    final transport = _FakeTransport()
      ..onWrite = (_, {required isSafetyStop}) =>
          Future<bool>.error(const GattCommandCancelled());
    final sender = BleSignalSender(transport, BleDeviceProtocol());
    addTearDown(sender.stop);

    sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(sender.isRunning, isTrue);
    expect(transport.safetyFlags, [true]);
  });
}

class _FakeTransport implements BleSignalTransport {
  @override
  bool hasActiveLink = true;

  @override
  bool isConnected = true;

  final List<bool> results = <bool>[];
  final List<bool> safetyFlags = <bool>[];
  int writeCount = 0;
  Future<bool> Function(Uint8List payload, {required bool isSafetyStop})?
  onWrite;

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    writeCount++;
    safetyFlags.add(isSafetyStop);
    final handler = onWrite;
    if (handler != null) {
      return handler(payload, isSafetyStop: isSafetyStop);
    }
    return results.removeAt(0);
  }
}
