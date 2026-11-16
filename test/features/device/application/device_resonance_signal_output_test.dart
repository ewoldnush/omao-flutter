import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/device/application/control/device_resonance_signal_output.dart';

import '../../../support/test_resources.dart';

void main() {
  test('device.resonance-output.unbound.rejects-submission', () {
    final resources = TestResources();
    final arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: _RecordingBleConnectionManager(),
        profile: LegacyDualMotorBleDeviceProfile(),
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    addTearDown(resources.dispose);
    final output = DeviceResonanceSignalOutputAdapter(arbitrator);

    expect(
      output.submit(const DeviceResonanceSignal(swing: 60, vibration: 40)),
      isFalse,
    );
    expect(output.submitIdle(), isFalse);
  });

  testWidgets('device.resonance-output.revoked-lease.rejects-submission', (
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
    addTearDown(resources.dispose);
    final output = DeviceResonanceSignalOutputAdapter(arbitrator);

    arbitrator.activateSessionOutput();
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('resonance'),
      exclusive: false,
      target: _testTarget,
    );
    final lease = (acquired as BleOutputLeaseGranted).lease;
    output.bindLease(lease);
    expect(
      output.submit(const DeviceResonanceSignal(swing: 60, vibration: 40)),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(manager.payloads, isNotEmpty);

    await arbitrator.stopAllOutput();
    await tester.pump(const Duration(milliseconds: 200));
    output.bindLease(null);
    final sentAfterSafetyStop = manager.payloads.length;
    expect(
      output.submit(const DeviceResonanceSignal(swing: 60, vibration: 40)),
      isFalse,
    );
    expect(output.submitIdle(), isFalse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(manager.payloads, hasLength(sentAfterSafetyStop));
    expect(manager.payloads.last, '0,0,0,200,0');

    await arbitrator.release(lease);
  });
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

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
    payloads.add(output.payload.join(','));
    return true;
  }

  @override
  Future<void> dispose() => _states.close();
}
