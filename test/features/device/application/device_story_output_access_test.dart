import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/story_output_lease_binding.dart';
import 'package:omao_app/features/device/application/control/device_control_domain.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_story_output_access.dart';

void main() {
  test('device.story-output.binding-selects-exact-session', () {
    final router = BleDeviceOutputRouter();
    final registry = DeviceSignalControlRegistry();
    final fallbackTransport = _RecordingTransport();
    final fallbackArbitrator = BleSignalArbitrator.forTestTarget(
      transport: fallbackTransport,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    final fallbackBinding = StoryOutputLeaseBinding();
    final first = _domain(router, sessionId: 7);
    final replacement = _domain(router, sessionId: 8);
    registry
      ..registerDomain(
        domain: first,
        isSessionOutputEnabled: () => true,
        isDeviceReady: () => true,
      )
      ..registerDomain(
        domain: replacement,
        isSessionOutputEnabled: () => true,
        isDeviceReady: () => true,
      );
    addTearDown(() async {
      registry.dispose();
      fallbackArbitrator.dispose();
      await fallbackTransport.dispose();
      await router.dispose();
    });
    final access = DeviceStoryOutputAccess(
      controlRegistry: registry,
      fallbackArbitrator: fallbackArbitrator,
      fallbackLeaseBinding: fallbackBinding,
    );

    expect(access.leaseBindingFor(first.target), same(first.storyLeaseBinding));
    expect(
      access.leaseBindingFor(replacement.target),
      same(replacement.storyLeaseBinding),
    );
    expect(access.leaseBindingFor(null), same(fallbackBinding));
  });

  testWidgets('device.story-output.submits-to-exact-session', (tester) async {
    final router = BleDeviceOutputRouter();
    final registry = DeviceSignalControlRegistry();
    final fallbackTransport = _RecordingTransport();
    final fallbackArbitrator = BleSignalArbitrator.forTestTarget(
      transport: fallbackTransport,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    final transport = _RecordingTransport();
    final domain = _domain(router, sessionId: 7);
    registry.registerDomain(
      domain: domain,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => true,
    );
    addTearDown(() async {
      registry.dispose();
      fallbackArbitrator.dispose();
      await fallbackTransport.dispose();
      await transport.dispose();
      await router.dispose();
    });
    await router.registerReadySession(
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      ),
      profile: LegacyDualMotorBleDeviceProfile(),
      transport: transport,
      sessionGeneration: 1,
    );
    domain.activateSessionOutput(sessionGeneration: 1);
    final access = DeviceStoryOutputAccess(
      controlRegistry: registry,
      fallbackArbitrator: fallbackArbitrator,
      fallbackLeaseBinding: StoryOutputLeaseBinding(),
    );
    final acquired = await domain.arbitrator.acquire(
      const BleOutputOwner('story'),
      exclusive: true,
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      ),
    );
    final lease = (acquired as BleOutputLeaseGranted).lease;

    access.submit(
      lease,
      DeviceSignal(
        levels: const <DeviceSignalOutput, int>{
          DeviceSignalOutput.vibration: 66,
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(transport.outputs, isNotEmpty);
    expect(transport.outputs.last.payload.sublist(0, 2), <int>[0, 66]);
    expect(fallbackTransport.outputs, isEmpty);
    await domain.terminateSessionOutput();
  });

  testWidgets('device.story-output.stale-session-does-not-fallback', (
    tester,
  ) async {
    final router = BleDeviceOutputRouter();
    final registry = DeviceSignalControlRegistry();
    final fallbackTransport = _RecordingTransport();
    final fallbackArbitrator = BleSignalArbitrator.forTestTarget(
      transport: fallbackTransport,
      profile: LegacyDualMotorBleDeviceProfile(),
    )..activateSessionOutput();
    final transport = _RecordingTransport();
    final domain = _domain(router, sessionId: 7);
    registry.registerDomain(
      domain: domain,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => true,
    );
    addTearDown(() async {
      registry.dispose();
      fallbackArbitrator.dispose();
      await fallbackTransport.dispose();
      await transport.dispose();
      await router.dispose();
    });
    await router.registerReadySession(
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      ),
      profile: LegacyDualMotorBleDeviceProfile(),
      transport: transport,
      sessionGeneration: 1,
    );
    domain.activateSessionOutput(sessionGeneration: 1);
    final access = DeviceStoryOutputAccess(
      controlRegistry: registry,
      fallbackArbitrator: fallbackArbitrator,
      fallbackLeaseBinding: StoryOutputLeaseBinding(),
    );
    final acquired = await domain.arbitrator.acquire(
      const BleOutputOwner('story'),
      exclusive: true,
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 7,
      ),
    );
    final staleLease = (acquired as BleOutputLeaseGranted).lease;
    await registry.removeTarget(domain.target);
    await tester.pump(const Duration(milliseconds: 250));
    final staleSessionWrites = transport.outputs.length;

    access.submit(
      staleLease,
      DeviceSignal(
        levels: const <DeviceSignalOutput, int>{
          DeviceSignalOutput.vibration: 66,
        },
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(transport.outputs, hasLength(staleSessionWrites));
    expect(fallbackTransport.outputs, isEmpty);
  });
}

DeviceControlDomain _domain(
  BleDeviceOutputRouter router, {
  required int sessionId,
}) => DeviceControlDomain(
  target: DeviceSignalControlTarget(
    logicalDeviceId: 'one-a',
    connectionSessionId: sessionId,
  ),
  router: router,
  getPlaybackPosition: () => Duration.zero,
);

class _RecordingTransport extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();
  final outputs = <BleDeviceOutput>[];

  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    return true;
  }

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) => writeOutput(output, isSafetyStop: isSafetyStop);

  @override
  Future<void> dispose() async {
    await _states.close();
    await super.dispose();
  }
}
