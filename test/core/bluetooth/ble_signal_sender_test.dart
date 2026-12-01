import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_output_dispatch.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/gatt_command_queue.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  test('a slow write never overlaps the next 200ms tick', () async {
    final transport = _FakeTransport();
    final writeGate = Completer<bool>();
    transport.onWrite = (_, {required isSafetyStop}) => writeGate.future;
    final sender = _legacyProfileSender(transport);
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
      final sender = _legacyProfileSender(transport);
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
    final sender = _legacyProfileSender(transport);
    sender.activateSessionOutput();
    addTearDown(sender.stop);

    sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(sender.isRunning, isTrue);
    expect(transport.safetyFlags, [true]);
  });

  test('core.bluetooth.sender.disconnected-sends-latest-after-ready', () async {
    final transport =
        _FakeTransport()
          ..isConnected = false
          ..hasActiveLink = false;
    final sender = _legacyProfileSender(transport);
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
  });

  test('core.bluetooth.sender.idle-without-link.stops-without-write', () async {
    final transport =
        _FakeTransport()
          ..isConnected = false
          ..hasActiveLink = false;
    final sender = _legacyProfileSender(transport);
    sender.activateSessionOutput();
    addTearDown(sender.stop);

    sender.updateSignal(
      const BleSignal(swing: 0, vibration: 0, source: SignalSource.preset),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(transport.writeCount, 0);
    expect(sender.isRunning, isFalse);
  });

  test('core.bluetooth.sender.slow-write.sends-latest-next-tick', () async {
    final transport = _FakeTransport();
    final firstWrite = Completer<bool>();
    transport.onWrite = (payload, {required isSafetyStop}) {
      if (transport.writeCount == 1) return firstWrite.future;
      return Future<bool>.value(true);
    };
    final sender = _legacyProfileSender(transport);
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
  });

  test(
    'session-termination-sends-one-safety-packet-and-rejects-late-output',
    () async {
      final transport = _FakeTransport();
      final sender = _legacyProfileSender(transport);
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
      final sender = _legacyProfileSender(transport);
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

      expect(sender.currentDeviceSignal?.levelOf(DeviceSignalOutput.swing), 60);
      expect(sender.isRunning, isTrue);
    },
  );

  test(
    'forwards-the-captured-session-generation-to-the-final-transport',
    () async {
      final transport = _SessionAwareFakeTransport();
      final sender = _legacyProfileSender(transport);
      sender.activateSessionOutput(sessionGeneration: 42);
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(swing: 60, vibration: 40, source: SignalSource.preset),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.sessionGenerations, [42]);
    },
  );

  test(
    'core.bluetooth.sender.profile-output-encodes-and-routes-latest-signal',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 24,
            DeviceSignalOutput.vibration: 67,
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.outputs, hasLength(1));
      expect(transport.outputs.single.profileId, 'omao.dual-motor.legacy-v1');
      expect(transport.outputs.single.payload.sublist(0, 2), [24, 67]);
    },
  );

  test(
    'core.bluetooth.sender.dispatch-writes-before-the-periodic-refresh',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 21,
            DeviceSignalOutput.vibration: 34,
          },
        ),
        dispatch: BleOutputDispatch(
          generation: 1,
          isStillCurrent: () => true,
          onWriteFailed: () {},
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(transport.outputs, hasLength(1));
      expect(transport.outputs.single.payload.sublist(0, 2), [21, 34]);
      expect(transport.outputSafetyFlags, [false]);
    },
  );

  test(
    'core.bluetooth.sender.profile-output.waits-for-ready-and-keeps-latest-signal',
    () async {
      final transport =
          _ProfileTransport()
            ..isConnected = false
            ..hasActiveLink = false;
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 20,
            DeviceSignalOutput.vibration: 30,
          },
        ),
      );
      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 80,
            DeviceSignalOutput.vibration: 90,
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.outputs, isEmpty);

      transport
        ..isConnected = true
        ..hasActiveLink = true;
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.outputs, hasLength(1));
      expect(transport.outputs.single.payload.sublist(0, 2), [80, 90]);
    },
  );

  test(
    'core.bluetooth.sender.profile-output.termination-sends-zero-safety-output',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      final sent = await sender.terminateSessionOutput();

      expect(sent, isTrue);
      expect(sender.isSessionOutputEnabled, isFalse);
      expect(transport.outputSafetyFlags, [true]);
      expect(transport.outputs.single.payload.sublist(0, 2), [0, 0]);
    },
  );

  test(
    'core.bluetooth.sender.profile-output.slow-write-keeps-latest-signal',
    () async {
      final firstWrite = Completer<bool>();
      final transport = _ProfileTransport();
      transport.onOutputWrite = (_, {required isSafetyStop}) {
        if (transport.outputs.length == 1) return firstWrite.future;
        return Future<bool>.value(true);
      };
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 20,
            DeviceSignalOutput.vibration: 30,
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      sender.updateDeviceSignal(
        DeviceSignal(
          levels: const {
            DeviceSignalOutput.swing: 80,
            DeviceSignalOutput.vibration: 90,
          },
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 220));
      expect(transport.outputs, hasLength(1));

      firstWrite.complete(true);
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.outputs, hasLength(2));
      expect(transport.outputs.last.payload.sublist(0, 2), [80, 90]);
    },
  );

  test(
    'core.bluetooth.sender.dispatch-write-failure-revokes-once-and-stops-refreshes',
    () async {
      final transport =
          _ProfileTransport()
            ..onOutputWrite =
                (_, {required isSafetyStop}) => Future<bool>.value(false);
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);
      var failures = 0;

      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.swing: 60}),
        dispatch: BleOutputDispatch(
          generation: 1,
          isStillCurrent: () => true,
          onWriteFailed: () => failures += 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(failures, 1);
      expect(sender.isRunning, isFalse);
      expect(transport.outputs, hasLength(1));
    },
  );

  test(
    'core.bluetooth.sender.stale-dispatch-never-reaches-transport',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);
      var current = true;

      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 60}),
        dispatch: BleOutputDispatch(
          generation: 2,
          isStillCurrent: () => current,
          onWriteFailed: () => fail('stale dispatch must not report failure'),
        ),
      );
      current = false;
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(sender.isRunning, isFalse);
      expect(transport.outputs, isEmpty);
    },
  );

  test('core.bluetooth.sender.dispatch-write-error-revokes-once', () async {
    final transport =
        _ProfileTransport()
          ..onOutputWrite =
              (_, {required isSafetyStop}) =>
                  Future<bool>.error(StateError('write failed'));
    final sender = BleSignalSender.forProfile(
      transport,
      LegacyDualMotorBleDeviceProfile(),
    );
    sender.activateSessionOutput();
    addTearDown(sender.stop);
    var failures = 0;

    sender.updateDeviceSignal(
      DeviceSignal(levels: const {DeviceSignalOutput.swing: 60}),
      dispatch: BleOutputDispatch(
        generation: 3,
        isStillCurrent: () => true,
        onWriteFailed: () => failures += 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(failures, 1);
    expect(sender.isRunning, isFalse);
    expect(transport.outputs, hasLength(1));
  });

  test(
    'core.bluetooth.sender.started-superseded-write-still-reports-its-failure',
    () async {
      final firstWrite = Completer<bool>();
      final transport = _ProfileTransport();
      transport.onOutputWrite = (output, {required isSafetyStop}) {
        if (transport.outputs.length == 1) return firstWrite.future;
        return Future<bool>.value(true);
      };
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);
      var oldFailures = 0;
      var oldDispatchCurrent = true;

      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.swing: 30}),
        dispatch: BleOutputDispatch(
          generation: 4,
          isStillCurrent: () => oldDispatchCurrent,
          onWriteFailed: () => oldFailures += 1,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      // Replace the dispatch while its write is in flight, then fail it.
      oldDispatchCurrent = false;
      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 80}),
        dispatch: BleOutputDispatch(
          generation: 5,
          isStillCurrent: () => true,
          onWriteFailed: () => fail('new dispatch must not fail'),
        ),
      );
      firstWrite.complete(false);
      await Future<void>.delayed(Duration.zero);

      expect(oldFailures, 1);
    },
  );

  test('core.bluetooth.sender.dispatch-write-timeout-revokes-once', () async {
    final write = Completer<bool>();
    final transport =
        _ProfileTransport()
          ..onOutputWrite = (_, {required isSafetyStop}) => write.future;
    final sender = BleSignalSender.forProfile(
      transport,
      LegacyDualMotorBleDeviceProfile(),
      writeTimeout: const Duration(milliseconds: 20),
    );
    sender.activateSessionOutput();
    addTearDown(sender.stop);
    var failures = 0;

    sender.updateDeviceSignal(
      DeviceSignal(levels: const {DeviceSignalOutput.swing: 60}),
      dispatch: BleOutputDispatch(
        generation: 4,
        isStillCurrent: () => true,
        onWriteFailed: () => failures += 1,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    write.complete(true);

    expect(failures, 1);
    expect(sender.isRunning, isFalse);
    expect(transport.outputs, hasLength(1));
  });

  test(
    'core.bluetooth.sender.profile-output.requires-active-session',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 60}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(sender.currentDeviceSignal, isNull);
      expect(sender.isRunning, isFalse);
      expect(transport.outputs, isEmpty);
    },
  );

  test(
    'core.bluetooth.sender.profile-output.adapts-existing-ble-signal-producers',
    () async {
      final transport = _ProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput();
      addTearDown(sender.stop);

      sender.updateSignal(
        const BleSignal(
          swing: 31,
          vibration: 72,
          durationMs: 0x1234,
          delayMs: 42,
          source: SignalSource.resonance,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.outputs.single.payload, [31, 72, 0x12, 0x34, 42]);
    },
  );

  test(
    'core.bluetooth.sender.profile-output.forwards-session-generation',
    () async {
      final transport = _SessionAwareProfileTransport();
      final sender = BleSignalSender.forProfile(
        transport,
        LegacyDualMotorBleDeviceProfile(),
      );
      sender.activateSessionOutput(sessionGeneration: 23);
      addTearDown(sender.stop);

      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 65}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.sessionGenerations, [23]);
    },
  );
}

BleSignalSender _legacyProfileSender(BleDeviceOutputTransport transport) =>
    BleSignalSender.forProfile(transport, LegacyDualMotorBleDeviceProfile());

class _FakeTransport implements BleDeviceOutputTransport {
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
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    writeCount++;
    safetyFlags.add(isSafetyStop);
    final payload = output.payload;
    payloads.add(Uint8List.fromList(payload));
    final handler = onWrite;
    if (handler != null) {
      return handler(payload, isSafetyStop: isSafetyStop);
    }
    return results.isEmpty ? true : results.removeAt(0);
  }
}

class _SessionAwareFakeTransport extends _FakeTransport
    implements SessionAwareBleDeviceOutputTransport {
  final List<int> sessionGenerations = <int>[];

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) async {
    sessionGenerations.add(sessionGeneration);
    return writeOutput(output, isSafetyStop: isSafetyStop);
  }
}

class _ProfileTransport implements BleDeviceOutputTransport {
  @override
  bool hasActiveLink = true;

  @override
  bool isConnected = true;
  final List<BleDeviceOutput> outputs = <BleDeviceOutput>[];
  final List<bool> outputSafetyFlags = <bool>[];
  Future<bool> Function(BleDeviceOutput output, {required bool isSafetyStop})?
  onOutputWrite;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    outputSafetyFlags.add(isSafetyStop);
    final handler = onOutputWrite;
    if (handler != null) return handler(output, isSafetyStop: isSafetyStop);
    return true;
  }
}

class _SessionAwareProfileTransport extends _ProfileTransport
    implements SessionAwareBleDeviceOutputTransport {
  final List<int> sessionGenerations = <int>[];

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) async {
    sessionGenerations.add(sessionGeneration);
    return writeOutput(output, isSafetyStop: isSafetyStop);
  }
}
