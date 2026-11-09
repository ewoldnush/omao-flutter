import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_device_profile.dart';

const target = BleDeviceOutputTarget(
  logicalDeviceId: 'mio',
  connectionSessionId: 1,
);

void main() {
  testWidgets('core.bluetooth.mio-control.slow-write-sends-latest-next-tick', (
    tester,
  ) async {
    final gate = Completer<bool>();
    final transport = _Transport()..firstWrite = gate;
    final sender = BleSignalSender.forProfile(
      transport,
      OmaoMioBleDeviceProfile(),
    )..activateSessionOutput();
    addTearDown(sender.stop);
    expect(
      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 10}),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(transport.outputs.single.payload, [10, 0, 0, 200, 0]);
    expect(
      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 20}),
      ),
      isTrue,
    );
    expect(
      sender.updateDeviceSignal(
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 30}),
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(transport.outputs, hasLength(1));
    gate.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(transport.outputs.last.payload, [30, 0, 0, 200, 0]);
    expect(transport.outputs, hasLength(2));
      sender.stop();
  });

  testWidgets('core.bluetooth.mio-control.lease-rejects-unsupported-channel', (
    tester,
  ) async {
    final router = BleDeviceOutputRouter();
    final transport = _Transport();
    final arbitrator = BleSignalArbitrator.forRouter(router)
      ..activateSessionOutput();
    addTearDown(() async {
      arbitrator.dispose();
      await router.dispose();
    });
    await router.registerReadySession(
      target: target,
      profile: OmaoMioBleDeviceProfile(),
      transport: transport,
    );
    final granted =
        await arbitrator.acquire(
              const BleOutputOwner('preset'),
              exclusive: false,
              target: target,
            )
            as BleOutputLeaseGranted;
    final rejected = arbitrator.submit(
      granted.lease,
      DeviceSignal(
        levels: const {
          DeviceSignalOutput.swing: 0,
          DeviceSignalOutput.vibration: 70,
        },
      ),
      logicalDeviceId: 'mio',
    );
    expect(
      rejected,
      isA<BleOutputSubmitRejected>().having(
        (value) => value.reason,
        'reason',
        BleOutputSubmitRejection.signalRejected,
      ),
    );
    expect(arbitrator.lastDispatchedDeviceSignal, isNull);
    await tester.pump(const Duration(milliseconds: 250));
    expect(transport.outputs, isEmpty);
    final accepted = arbitrator.submit(
      granted.lease,
      DeviceSignal(
        levels: const {DeviceSignalOutput.vibration: 70},
        durationMs: 500,
        delayMs: 5,
      ),
      logicalDeviceId: 'mio',
    );
    expect(accepted, isA<BleOutputSubmitAccepted>());
    await tester.pump(const Duration(milliseconds: 200));
    expect(transport.outputs.single.payload, [70, 0, 1, 244, 5]);
    expect(
      await arbitrator.release(granted.lease),
      BleOutputReleaseResult.released,
    );
    expect(transport.outputs.last.payload, [0, 0, 0, 200, 0]);
    expect(transport.safetyFlags.last, isTrue);
  });

  testWidgets('core.bluetooth.mio-control.legacy-signal-rejects-swing', (
    tester,
  ) async {
    final router = BleDeviceOutputRouter();
    final transport = _Transport();
    final arbitrator = BleSignalArbitrator.forRouter(router)
      ..activateSessionOutput();
    addTearDown(() async {
      arbitrator.dispose();
      await router.dispose();
    });
    await router.registerReadySession(
      target: target,
      profile: OmaoMioBleDeviceProfile(),
      transport: transport,
    );
    arbitrator.replaceOutputTargets([target]);
    arbitrator.authorizeSource(SignalSource.preset);
    expect(
      arbitrator.submitSignal(
        const BleSignal(swing: 0, vibration: 50, source: SignalSource.preset),
      ),
      isFalse,
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(transport.outputs, hasLength(1));
    expect(transport.outputs.single.payload, [0, 0, 0, 200, 0]);
    expect(transport.safetyFlags.single, isTrue);
  });

  testWidgets('core.bluetooth.mio-control.target-replacement-does-not-replay', (
    tester,
  ) async {
    final router = BleDeviceOutputRouter();
    final first = _Transport();
    final second = _Transport();
    const replacement = BleDeviceOutputTarget(
      logicalDeviceId: 'mio',
      connectionSessionId: 2,
    );
    final arbitrator = BleSignalArbitrator.forRouter(router)
      ..activateSessionOutput();
    addTearDown(() async {
      arbitrator.dispose();
      await router.dispose();
    });
    await router.registerReadySession(
      target: target,
      profile: OmaoMioBleDeviceProfile(),
      transport: first,
    );
    arbitrator.replaceOutputTargets([target]);
    final lease =
        (await arbitrator.acquire(
                  const BleOutputOwner('preset'),
                  exclusive: false,
                  target: target,
                )
                as BleOutputLeaseGranted)
            .lease;
    expect(
      arbitrator.submit(
        lease,
        DeviceSignal(levels: const {DeviceSignalOutput.vibration: 50}),
        logicalDeviceId: 'mio',
      ),
      isA<BleOutputSubmitAccepted>(),
    );
    await router.registerReadySession(
      target: replacement,
      profile: OmaoMioBleDeviceProfile(),
      transport: second,
    );
    arbitrator.replaceOutputTargets([replacement]);
    await tester.pump(const Duration(milliseconds: 400));
    expect(second.outputs, isEmpty);
    expect(arbitrator.lastDispatchedDeviceSignal, isNull);
  });
}

class _Transport implements BleDeviceOutputTransport {
  final outputs = <BleDeviceOutput>[];
  final safetyFlags = <bool>[];
  Completer<bool>? firstWrite;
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
    safetyFlags.add(isSafetyStop);
    if (outputs.length == 1 && firstWrite != null) return firstWrite!.future;
    return true;
  }
}
