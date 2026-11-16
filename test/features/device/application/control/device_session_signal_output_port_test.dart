import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  testWidgets('device.output.port.submits-authorized-frame-and-stops', (
    tester,
  ) async {
    final harness = await _PortHarness.create();
    addTearDown(harness.dispose);
    final handle = harness.port.handleFor(
      DeviceSessionSignalOutputPort.presetProducer,
    );

    expect(handle, isNotNull);
    expect(
      await harness.port.submit(
        handle: handle!,
        frame: DeviceSignalFrame(levels: const {WaveformChannel.swing: 60}),
      ),
      const DeviceOutputSubmissionResult.accepted(),
    );
    await tester.pump(BleSignalSender.sendInterval);

    expect(
      harness.manager.payloads,
      contains(
        predicate<Uint8List>(
          (payload) => payload.length >= 2 && payload[0] > 0,
        ),
      ),
    );

    expect(
      await harness.port.stop(handle: handle),
      const DeviceOutputSubmissionResult.accepted(),
    );
    await tester.pump(BleSignalSender.sendInterval);
    expect(
      harness.manager.payloads,
      contains(
        predicate<Uint8List>(
          (payload) =>
              payload.length >= 2 && payload[0] == 0 && payload[1] == 0,
        ),
      ),
    );
  });

  test('device.output.port.rejects-missing-or-stale-handle', () async {
    final harness = _PortHarness.unleased();
    addTearDown(harness.dispose);
    final producer = DeviceSessionSignalOutputPort.presetProducer;
    final currentHandle = DeviceOutputHandle(
      producer: producer,
      logicalDeviceId: 'test-logical-device',
      connectionSessionId: 1,
    );
    final staleHandle = DeviceOutputHandle(
      producer: producer,
      logicalDeviceId: 'test-logical-device',
      connectionSessionId: 2,
    );

    expect(
      (await harness.port.submit(
        handle: currentHandle,
        frame: DeviceSignalFrame(levels: const {}),
      )).status,
      DeviceOutputSubmissionStatus.notAuthorized,
    );
    expect(
      (await harness.port.submit(
        handle: staleHandle,
        frame: DeviceSignalFrame(levels: const {}),
      )).status,
      DeviceOutputSubmissionStatus.staleHandle,
    );
    expect(harness.manager.payloads, isEmpty);
  });

  test('device.output.port.revoked-lease-removes-producer-handle', () async {
    final harness = await _PortHarness.create();
    addTearDown(harness.dispose);
    final producer = DeviceSessionSignalOutputPort.presetProducer;
    final issuedHandle = harness.port.handleFor(producer)!;

    harness.port.bindLease(producer, null);

    expect(harness.port.handleFor(producer), isNull);
    expect(
      (await harness.port.stop(handle: issuedHandle)).status,
      DeviceOutputSubmissionStatus.notAuthorized,
    );
  });

  test('device.output.port.rejects-foreign-lease', () async {
    final harness = _PortHarness.unleased();
    final foreignArbitrator = BleSignalArbitrator.forTestTarget(
      transport: harness.manager,
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: 'other-device',
      connectionSessionId: 2,
    )..activateSessionOutput();
    addTearDown(() {
      foreignArbitrator.dispose();
      harness.dispose();
    });
    final acquired = await foreignArbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'other-device',
        connectionSessionId: 2,
      ),
    );

    expect(
      () => harness.port.bindLease(
        DeviceSessionSignalOutputPort.presetProducer,
        (acquired as BleOutputLeaseGranted).lease,
      ),
      throwsArgumentError,
    );
    expect(
      harness.port.handleFor(DeviceSessionSignalOutputPort.presetProducer),
      isNull,
    );
  });
}

class _PortHarness {
  factory _PortHarness.unleased() {
    final manager = _RecordingBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    )..activateSessionOutput();
    return _PortHarness._resolved(manager, arbitrator);
  }

  _PortHarness._resolved(this.manager, this.arbitrator)
    : port = DeviceSessionSignalOutputPort(
        target: _target,
        arbitrator: arbitrator,
      );

  static Future<_PortHarness> create() async {
    final harness = _PortHarness.unleased();
    final acquired = await harness.arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'test-logical-device',
        connectionSessionId: 1,
      ),
    );
    harness.port.bindLease(
      DeviceSessionSignalOutputPort.presetProducer,
      (acquired as BleOutputLeaseGranted).lease,
    );
    return harness;
  }

  final _RecordingBleConnectionManager manager;
  final BleSignalArbitrator arbitrator;
  final DeviceSessionSignalOutputPort port;

  void dispose() {
    port.dispose();
    arbitrator.dispose();
    manager.dispose();
  }
}

const _target = DeviceSignalControlTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

class _RecordingBleConnectionManager extends BleConnectionManager {
  _RecordingBleConnectionManager();

  final List<Uint8List> payloads = [];

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    payloads.add(Uint8List.fromList(output.payload));
    return true;
  }
}
