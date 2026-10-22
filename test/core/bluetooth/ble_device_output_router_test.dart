import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';

void main() {
  const targetA = BleDeviceOutputTarget(
    logicalDeviceId: 'device-a',
    connectionSessionId: 1,
  );
  const targetB = BleDeviceOutputTarget(
    logicalDeviceId: 'device-b',
    connectionSessionId: 1,
  );

  test(
    'core.bluetooth.output-router.routes-each-target-to-its-own-sender',
    () async {
      final router = BleDeviceOutputRouter();
      final transportA = _Transport();
      final transportB = _Transport();
      addTearDown(router.dispose);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transportA,
      );
      await router.registerReadySession(
        target: targetB,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transportB,
      );

      expect(
        router.submit(
          targetA,
          source: SignalSource.preset,
          signal: DeviceSignal(levels: const {DeviceSignalOutput.swing: 24}),
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transportA.outputs.single.payload.sublist(0, 2), <int>[24, 0]);
      expect(transportB.outputs, isEmpty);
    },
  );

  test(
    'core.bluetooth.output-router.rejects-stale-or-unregistered-target',
    () async {
      final router = BleDeviceOutputRouter();
      final transport = _Transport();
      addTearDown(router.dispose);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
      );

      expect(
        router.submit(
          const BleDeviceOutputTarget(
            logicalDeviceId: 'device-a',
            connectionSessionId: 0,
          ),
          source: SignalSource.resonance,
          signal: DeviceSignal(
            levels: const {DeviceSignalOutput.vibration: 50},
          ),
        ),
        isFalse,
      );
      expect(
        router.submit(
          targetB,
          source: SignalSource.story,
          signal: DeviceSignal(
            levels: const {DeviceSignalOutput.vibration: 50},
          ),
        ),
        isFalse,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(transport.outputs, isEmpty);
    },
  );

  test(
    'core.bluetooth.output-router.replacement-invalidates-old-generation',
    () async {
      final router = BleDeviceOutputRouter();
      final oldTransport = _Transport();
      final newTransport = _Transport();
      const replacement = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      addTearDown(router.dispose);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: oldTransport,
      );
      await router.registerReadySession(
        target: replacement,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: newTransport,
      );

      expect(
        router.submit(
          targetA,
          source: SignalSource.preset,
          signal: DeviceSignal(levels: const {DeviceSignalOutput.swing: 20}),
        ),
        isFalse,
      );
      expect(
        router.submit(
          replacement,
          source: SignalSource.preset,
          signal: DeviceSignal(
            levels: const {DeviceSignalOutput.vibration: 70},
          ),
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(newTransport.outputs.single.payload.sublist(0, 2), <int>[0, 70]);
      expect(oldTransport.outputs, isNotEmpty); // replacement safety stop
    },
  );

  test(
    'core.bluetooth.output-router.stop-invalidate-and-publish-availability',
    () async {
      final router = BleDeviceOutputRouter();
      final transport = _Transport();
      final events = <DeviceOutputAvailability>[];
      final subscription = router.watchAvailability(targetA).listen(events.add);
      addTearDown(subscription.cancel);
      addTearDown(router.dispose);
      await Future<void>.delayed(Duration.zero);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
      );
      expect(await router.stop(targetA), isTrue);
      await router.invalidate(targetA);
      await Future<void>.delayed(Duration.zero);

      expect(
        router.availabilityOf(targetA),
        DeviceOutputAvailability.unavailable,
      );
      expect(events, <DeviceOutputAvailability>[
        DeviceOutputAvailability.unavailable,
        DeviceOutputAvailability.ready,
        DeviceOutputAvailability.unavailable,
      ]);
      expect(transport.outputSafetyFlags, contains(true));
    },
  );

  test(
    'core.bluetooth.output-router.forwards-session-generation-to-transport',
    () async {
      final router = BleDeviceOutputRouter();
      final transport = _SessionAwareTransport();
      addTearDown(router.dispose);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
        sessionGeneration: 42,
      );

      router.submit(
        targetA,
        source: SignalSource.preset,
        signal: DeviceSignal(levels: const {DeviceSignalOutput.swing: 20}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(transport.sessionGenerations, <int>[42]);
    },
  );

  test(
    'core.bluetooth.output-router.stale-invalidate-does-not-remove-replacement',
    () async {
      final router = BleDeviceOutputRouter();
      final transport = _Transport();
      const replacement = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      addTearDown(router.dispose);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: _Transport(),
      );
      await router.registerReadySession(
        target: replacement,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: transport,
      );

      await router.invalidate(targetA);

      expect(
        router.availabilityOf(replacement),
        DeviceOutputAvailability.ready,
      );
      expect(
        router.submit(
          replacement,
          source: SignalSource.preset,
          signal: DeviceSignal(
            levels: const {DeviceSignalOutput.vibration: 35},
          ),
        ),
        isTrue,
      );
    },
  );

  test(
    'core.bluetooth.output-router.replacement-publishes-old-target-unavailable',
    () async {
      final router = BleDeviceOutputRouter();
      const replacement = BleDeviceOutputTarget(
        logicalDeviceId: 'device-a',
        connectionSessionId: 2,
      );
      final oldEvents = <DeviceOutputAvailability>[];
      final subscription = router
          .watchAvailability(targetA)
          .listen(oldEvents.add);
      addTearDown(subscription.cancel);
      addTearDown(router.dispose);
      await Future<void>.delayed(Duration.zero);
      await router.registerReadySession(
        target: targetA,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: _Transport(),
      );
      await router.registerReadySession(
        target: replacement,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: _Transport(),
      );
      await Future<void>.delayed(Duration.zero);

      expect(oldEvents, <DeviceOutputAvailability>[
        DeviceOutputAvailability.unavailable,
        DeviceOutputAvailability.ready,
        DeviceOutputAvailability.unavailable,
      ]);
    },
  );
}

class _Transport implements BleDeviceOutputTransport {
  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  final outputs = <BleDeviceOutput>[];
  final outputSafetyFlags = <bool>[];

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    outputSafetyFlags.add(isSafetyStop);
    return true;
  }
}

class _SessionAwareTransport extends _Transport
    implements SessionAwareBleDeviceOutputTransport {
  final sessionGenerations = <int>[];

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) {
    sessionGenerations.add(sessionGeneration);
    return writeOutput(output, isSafetyStop: isSafetyStop);
  }
}
