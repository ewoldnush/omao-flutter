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
    sender.activateSessionOutput();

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
      sender.activateSessionOutput();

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
    final transport =
        _FakeTransport()
          ..onWrite =
              (_, {required isSafetyStop}) =>
                  Future<bool>.error(const GattCommandCancelled());
    final sender = BleSignalSender(transport, BleDeviceProtocol());
    sender.activateSessionOutput();
    addTearDown(sender.stop);

    sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(sender.isRunning, isTrue);
    expect(transport.safetyFlags, [true]);
  });

  test(
    'disconnected normal signals wait and then send only the latest value',
    () async {
      final transport =
          _FakeTransport()
            ..isConnected = false
            ..hasActiveLink = false;
      final sender = BleSignalSender(transport, BleDeviceProtocol());
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 20, vibration: 30, source: SignalSource.preset),
      );
      sender.updateSignal(
        const BleSignal(swing: 77, vibration: 55, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.writeCount, 0);

      transport
        ..isConnected = true
        ..hasActiveLink = true;
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.writeCount, 1);
      expect(transport.payloads.single.sublist(0, 2), [77, 55]);
    },
  );

  test('idle signal without an active link stops without writing', () async {
    final transport =
        _FakeTransport()
          ..isConnected = false
          ..hasActiveLink = false;
    final sender = BleSignalSender(transport, BleDeviceProtocol());
    sender.activateSessionOutput();
    addTearDown(sender.stop);

    sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(transport.writeCount, 0);
    expect(sender.isRunning, isFalse);
  });

  test(
    'a signal update during a slow write is sent on the next tick',
    () async {
      final transport = _FakeTransport();
      final firstWrite = Completer<bool>();
      transport.onWrite = (payload, {required isSafetyStop}) {
        if (transport.writeCount == 1) return firstWrite.future;
        return Future<bool>.value(true);
      };
      final sender = BleSignalSender(transport, BleDeviceProtocol());
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 20, vibration: 30, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.writeCount, 1);
      expect(transport.payloads.single.sublist(0, 2), [20, 30]);

      sender.updateSignal(
        const BleSignal(swing: 80, vibration: 90, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(transport.writeCount, 1);

      firstWrite.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.writeCount, 2);
      expect(transport.payloads.last.sublist(0, 2), [80, 90]);
    },
  );

  test(
    'session-termination-sends-one-safety-packet-and-rejects-late-output',
    () async {
      final transport = _FakeTransport();
      final sender = BleSignalSender(transport, BleDeviceProtocol());
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 60, vibration: 40, source: SignalSource.preset),
      );
      final safetySent = await sender.terminateSessionOutput();
      sender.updateSignal(
        const BleSignal(swing: 90, vibration: 90, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(safetySent, isTrue);
      expect(sender.isSessionOutputEnabled, isFalse);
      expect(sender.isRunning, isFalse);
      expect(transport.safetyFlags, [true]);
      expect(transport.payloads.single.sublist(0, 2), [0, 0]);
    },
  );

  test(
    'anonymous-session-rejects-normal-output-until-explicitly-activated',
    () {
      final transport = _FakeTransport();
      final sender = BleSignalSender(transport, BleDeviceProtocol());
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 60, vibration: 40, source: SignalSource.preset),
      );

      expect(sender.isSessionOutputEnabled, isFalse);
      expect(sender.currentSignal, isNull);
      expect(sender.isRunning, isFalse);

      sender.activateSessionOutput();
      sender.updateSignal(
        const BleSignal(swing: 60, vibration: 40, source: SignalSource.preset),
      );

      expect(sender.currentSignal?.swing, 60);
      expect(sender.isRunning, isTrue);
    },
  );

  test(
    'forwards-the-captured-session-generation-to-the-final-transport',
    () async {
      final transport = _SessionAwareFakeTransport();
      final sender = BleSignalSender(transport, BleDeviceProtocol());
      sender.activateSessionOutput(sessionGeneration: 42);
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 60, vibration: 40, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.sessionGenerations, [42]);
    },
  );
}

class _FakeTransport implements BleSignalTransport {
  @override
  bool hasActiveLink = true;

  @override
  bool isConnected = true;

  final List<bool> results = <bool>[];
  final List<bool> safetyFlags = <bool>[];
  final List<Uint8List> payloads = <Uint8List>[];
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
    payloads.add(Uint8List.fromList(payload));
    final handler = onWrite;
    if (handler != null) {
      return handler(payload, isSafetyStop: isSafetyStop);
    }
    return results.isEmpty ? true : results.removeAt(0);
  }
}

class _SessionAwareFakeTransport extends _FakeTransport
    implements SessionAwareBleSignalTransport {
  final List<int> sessionGenerations = <int>[];

  @override
  Future<bool> writePayloadForSession(
    Uint8List payload, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) async {
    sessionGenerations.add(sessionGeneration);
    return writePayload(payload, isSafetyStop: isSafetyStop);
  }
}
