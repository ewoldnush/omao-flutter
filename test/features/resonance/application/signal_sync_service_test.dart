import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/resonance/application/services/signal_sync_service.dart';
import 'package:omao_app/features/resonance/domain/models/signal_timeline.dart';

import '../../../support/test_resources.dart';

void main() {
  testWidgets('resonance.signal.sync-writes-payload', (tester) async {
    var position = const Duration(milliseconds: 500);
    final resources = TestResources();
    final manager = resources.own(
      _RecordingBleConnectionManager(),
      (manager) => manager.dispose(),
    );
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    final port = DeviceSessionSignalOutputPort(
      target: _controlTarget,
      arbitrator: arbitrator,
    );
    final output = _PortResonanceOutput(port);
    final service = resources.own(
      SignalSyncService(output: output, getPosition: () => position),
      (service) => service.dispose(),
    );
    addTearDown(resources.dispose);

    arbitrator.activateSessionOutput();
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('resonance'),
      exclusive: false,
      target: _testTarget,
    );
    final lease = (acquired as BleOutputLeaseGranted).lease;
    port.bindLease(DeviceSessionSignalOutputPort.resonanceProducer, lease);
    manager.payloads.clear();

    service.setIntensity(swingPercent: 50, vibrationPercent: 50);
    service.start(
      const SignalTimeline(
        keyframes: [
          SignalKeyframe(timestampMs: 0, swing: 20, vibration: 40),
          SignalKeyframe(timestampMs: 1000, swing: 80, vibration: 100),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    // At 500 ms the timeline interpolates to 50/70, then 50% strength
    // scales those values to 25/35. The remaining bytes are the 200 ms
    // protocol duration and zero delay.
    expect(manager.payloads, contains('192300C800'));
    service.pause();
    await tester.pump(const Duration(milliseconds: 200));

    expect(manager.payloads.last, '000000C800');

    position = const Duration(milliseconds: 750);
    service.resume();
    await tester.pump(const Duration(milliseconds: 400));
    expect(manager.payloads.last, '212B00C800');

    service.stop();
    await tester.pump(const Duration(milliseconds: 200));
    expect(manager.payloads.last, '000000C800');
    await arbitrator.release(lease);
  });

  testWidgets('resonance.signal.paused-start-keeps-output-idle-until-resume', (
    tester,
  ) async {
    final resources = TestResources();
    final manager = resources.own(
      _RecordingBleConnectionManager(),
      (manager) => manager.dispose(),
    );
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    final port = DeviceSessionSignalOutputPort(
      target: _controlTarget,
      arbitrator: arbitrator,
    );
    final output = _PortResonanceOutput(port);
    final service = resources.own(
      SignalSyncService(
        output: output,
        getPosition: () => const Duration(milliseconds: 500),
      ),
      (service) => service.dispose(),
    );
    addTearDown(resources.dispose);

    arbitrator.activateSessionOutput();
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('resonance'),
      exclusive: false,
      target: _testTarget,
    );
    final lease = (acquired as BleOutputLeaseGranted).lease;
    port.bindLease(DeviceSessionSignalOutputPort.resonanceProducer, lease);
    service.setIntensity(swingPercent: 100, vibrationPercent: 100);
    service.start(
      const SignalTimeline(
        keyframes: [SignalKeyframe(timestampMs: 0, swing: 60, vibration: 40)],
      ),
      isPlaybackActive: false,
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(manager.payloads, contains('000000C800'));
    expect(
      manager.payloads.where((payload) => payload != '000000C800'),
      isEmpty,
    );

    service.resume();
    await tester.pump(const Duration(milliseconds: 400));
    expect(manager.payloads.last, '3C2800C800');
    service.stop();
    await arbitrator.release(lease);
  });

  testWidgets(
    'resonance.signal.pause-with-output-lease-writes-idle-and-resumes',
    (tester) async {
      var position = const Duration(milliseconds: 500);
      final resources = TestResources();
      final manager = resources.own(
        _RecordingBleConnectionManager(),
        (manager) => manager.dispose(),
      );
      final arbitrator = resources.own(
        BleSignalArbitrator.forTestTarget(
          transport: manager,
          profile: LegacyDualMotorBleDeviceProfile(),
        ),
        (arbitrator) => arbitrator.dispose(),
      );
      final port = DeviceSessionSignalOutputPort(
        target: _controlTarget,
        arbitrator: arbitrator,
      );
      final output = _PortResonanceOutput(port);
      final service = resources.own(
        SignalSyncService(output: output, getPosition: () => position),
        (service) => service.dispose(),
      );
      addTearDown(resources.dispose);

      arbitrator.activateSessionOutput();
      final acquired = await arbitrator.acquire(
        const BleOutputOwner('resonance'),
        exclusive: false,
        target: _testTarget,
      );
      final lease = (acquired as BleOutputLeaseGranted).lease;
      port.bindLease(DeviceSessionSignalOutputPort.resonanceProducer, lease);
      service.setIntensity(swingPercent: 50, vibrationPercent: 50);
      service.start(
        const SignalTimeline(
          keyframes: [
            SignalKeyframe(timestampMs: 0, swing: 20, vibration: 40),
            SignalKeyframe(timestampMs: 1000, swing: 80, vibration: 100),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(manager.payloads, contains('192300C800'));

      manager.payloads.clear();
      service.pause();
      await tester.pump(const Duration(milliseconds: 200));
      expect(manager.payloads.last, '000000C800');

      position = const Duration(milliseconds: 750);
      service.resume();
      await tester.pump(const Duration(milliseconds: 400));
      expect(manager.payloads.last, '212B00C800');

      service.stop();
      await arbitrator.release(lease);
    },
  );
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

const _controlTarget = DeviceSignalControlTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

class _PortResonanceOutput implements DeviceResonanceSignalOutput {
  _PortResonanceOutput(this._port);

  final DeviceSignalOutputPort _port;

  @override
  DeviceOutputProducerId get producer =>
      DeviceSessionSignalOutputPort.resonanceProducer;

  @override
  DeviceSignalControlTarget get target => const DeviceSignalControlTarget(
    logicalDeviceId: 'test-logical-device',
    connectionSessionId: 1,
  );

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async {
    final handle = _port.handleFor(producer);
    if (handle == null) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    return _port.submit(handle: handle, frame: frame);
  }

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async {
    final handle = _port.handleFor(producer);
    if (handle == null) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    return _port.stop(handle: handle);
  }
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();
  final payloads = <String>[];

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    payloads.add(
      output.payload
          .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(),
    );
    return true;
  }

  @override
  Future<void> dispose() => _states.close();
}
