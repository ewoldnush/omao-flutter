import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';

void main() {
  test('device.output.frame.preserves-logical-levels', () {
    final levels = <WaveformChannel, int>{
      WaveformChannel.swing: 34,
      WaveformChannel.vibration: 89,
    };

    final frame = DeviceSignalFrame(levels: levels);
    levels[WaveformChannel.swing] = 1;

    expect(frame.levelOf(WaveformChannel.swing), 34);
    expect(frame.levelOf(WaveformChannel.vibration), 89);
    expect(frame.isIdle, isFalse);
    expect(
      () => frame.levels[WaveformChannel.swing] = 1,
      throwsUnsupportedError,
    );
  });

  test('device.output.frame.defers-invalid-input-to-submit', () {
    expect(
      () => DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.swing: -1},
        durationMs: 0,
        delayMs: -1,
      ),
      returnsNormally,
    );
    expect(
      () => DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 101},
      ),
      returnsNormally,
    );
  });

  test('device.output.frame.empty-levels.is-idle', () {
    final frame = DeviceSignalFrame(levels: const {});

    expect(frame.isIdle, isTrue);
    expect(frame.levelOf(WaveformChannel.swing), 0);
    expect(frame.levelOf(WaveformChannel.vibration), 0);
  });

  test('device.output.producer-id.trims-and-rejects-blank', () {
    final producer = DeviceOutputProducerId(' controller-preset ');

    expect(producer.value, 'controller-preset');
    expect(() => DeviceOutputProducerId('  '), throwsArgumentError);
  });

  test('device.output.handle.exposes-exact-session', () {
    final handle = DeviceOutputHandle(
      producer: DeviceOutputProducerId('controller-preset'),
      logicalDeviceId: 'mio-1',
      connectionSessionId: 7,
    );

    expect(handle.isValid, isTrue);
    expect(handle.producer, DeviceOutputProducerId('controller-preset'));
    expect(handle.logicalDeviceId, 'mio-1');
    expect(handle.connectionSessionId, 7);
  });

  test('device.output.handle.rejects-invalid-target', () {
    final producer = DeviceOutputProducerId('controller-preset');

    expect(
      () => DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: ' ',
        connectionSessionId: 7,
      ),
      throwsArgumentError,
    );
    expect(
      () => DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: 'mio-1',
        connectionSessionId: 0,
      ),
      throwsArgumentError,
    );
  });

  test('device.output.submission.preserves-typed-rejection', () {
    final result = DeviceOutputSubmissionResult.rejected(
      DeviceOutputSubmissionStatus.unsupportedChannel,
      reason: 'swingUnsupported',
    );

    expect(result.isAccepted, isFalse);
    expect(result.status, DeviceOutputSubmissionStatus.unsupportedChannel);
    expect(result.reason, 'swingUnsupported');
  });

  test('device.output.submission.rejects-accepted-as-failure', () {
    expect(
      () => DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.accepted,
      ),
      throwsArgumentError,
    );
    expect(const DeviceOutputSubmissionResult.accepted().isAccepted, isTrue);
  });

  test('device.session-output.rejects-unbound-and-stale-handle', () async {
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: _RecordingTransport(),
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: _controlTarget.logicalDeviceId,
      connectionSessionId: _controlTarget.connectionSessionId,
    );
    addTearDown(arbitrator.dispose);
    final port = DeviceSessionSignalOutputPort(
      target: _controlTarget,
      arbitrator: arbitrator,
    );
    addTearDown(port.dispose);
    final producer = DeviceOutputProducerId('controller-preset');

    final unbound = await port.submit(
      handle: DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: _controlTarget.logicalDeviceId,
        connectionSessionId: _controlTarget.connectionSessionId,
      ),
      frame: DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 60},
      ),
    );
    final stale = await port.submit(
      handle: DeviceOutputHandle(
        producer: producer,
        logicalDeviceId: _controlTarget.logicalDeviceId,
        connectionSessionId: 8,
      ),
      frame: DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 60},
      ),
    );

    expect(unbound.status, DeviceOutputSubmissionStatus.notAuthorized);
    expect(stale.status, DeviceOutputSubmissionStatus.staleHandle);
  });

  testWidgets('device.session-output.submits-only-bound-exact-session', (
    tester,
  ) async {
    final transport = _RecordingTransport();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: transport,
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: _outputTarget.logicalDeviceId,
      connectionSessionId: _outputTarget.connectionSessionId,
    )..activateSessionOutput();
    final port = DeviceSessionSignalOutputPort(
      target: _controlTarget,
      arbitrator: arbitrator,
    );
    addTearDown(() {
      port.dispose();
      arbitrator.dispose();
    });
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: _outputTarget,
    );
    final lease = (acquired as BleOutputLeaseGranted).lease;
    port.bindLease(DeviceSessionSignalOutputPort.presetProducer, lease);
    final handle =
        port.handleFor(DeviceSessionSignalOutputPort.presetProducer)!;

    final accepted = await port.submit(
      handle: handle,
      frame: DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 66},
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(accepted.isAccepted, isTrue);
    expect(transport.outputs, isNotEmpty);
    expect(transport.outputs.last.payload.sublist(0, 2), <int>[0, 66]);

    await arbitrator.release(lease);
    port.bindLease(DeviceSessionSignalOutputPort.presetProducer, null);
    final revoked = await port.submit(
      handle: handle,
      frame: DeviceSignalFrame(
        levels: const <WaveformChannel, int>{WaveformChannel.vibration: 66},
      ),
    );

    expect(revoked.status, DeviceOutputSubmissionStatus.notAuthorized);
  });

  testWidgets('device.session-output.invalid-frame-is-rejected', (
    tester,
  ) async {
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: _RecordingTransport(),
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: _outputTarget.logicalDeviceId,
      connectionSessionId: _outputTarget.connectionSessionId,
    )..activateSessionOutput();
    final port = DeviceSessionSignalOutputPort(
      target: _controlTarget,
      arbitrator: arbitrator,
    );
    addTearDown(() {
      port.dispose();
      arbitrator.dispose();
    });
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: _outputTarget,
    );
    port.bindLease(
      DeviceSessionSignalOutputPort.presetProducer,
      (acquired as BleOutputLeaseGranted).lease,
    );

    final rejected = await port.submit(
      handle: port.handleFor(DeviceSessionSignalOutputPort.presetProducer)!,
      frame: DeviceSignalFrame(
        levels: const {WaveformChannel.vibration: 101},
        durationMs: 0,
        delayMs: -1,
      ),
    );

    expect(rejected.status, DeviceOutputSubmissionStatus.invalidFrame);
  });
}

const _controlTarget = DeviceSignalControlTarget(
  logicalDeviceId: 'mio-1',
  connectionSessionId: 7,
);

const _outputTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'mio-1',
  connectionSessionId: 7,
);

class _RecordingTransport implements BleDeviceOutputTransport {
  final outputs = <BleDeviceOutput>[];

  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    return true;
  }
}
