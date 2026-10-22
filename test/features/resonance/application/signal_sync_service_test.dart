import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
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
      BleSignalArbitrator(
        BleSignalSender.forProfile(manager, LegacyDualMotorBleDeviceProfile()),
        manager,
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    final service = resources.own(
      SignalSyncService(arbitrator: arbitrator, getPosition: () => position),
      (service) => service.dispose(),
    );
    addTearDown(resources.dispose);

    arbitrator.activateSessionOutput();
    arbitrator.authorizeSource(SignalSource.resonance);
    await tester.pump(const Duration(milliseconds: 200));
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
    expect(arbitrator.activeSource, SignalSource.resonance);

    service.pause();
    await tester.pump(const Duration(milliseconds: 200));

    expect(arbitrator.activeSource, isNull);
    expect(manager.payloads.last, '000000C800');

    position = const Duration(milliseconds: 750);
    service.resume();
    await tester.pump(const Duration(milliseconds: 400));
    expect(manager.payloads.last, '212B00C800');

    service.stop();
    await tester.pump(const Duration(milliseconds: 200));
    expect(arbitrator.activeSource, isNull);
    expect(manager.payloads.last, '000000C800');
  });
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
  void dispose() {
    _states.close();
  }
}
