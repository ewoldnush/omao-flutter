import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/resonance/application/services/device_signal_control_registry.dart';
import 'package:omao_app/features/resonance/application/services/signal_arbitration_policy.dart';
import 'package:omao_app/features/resonance/application/services/signal_control_coordinator.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';

void main() {
  group('resonance.device-signal-control-registry', () {
    test(
      'handoff.publishes-granted-target-state-after-replacing-old-owner',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);
        final states = <DeviceControlState>[];
        final subscription = harness.registry
            .watch(harness.target)
            .listen(states.add);
        addTearDown(subscription.cancel);

        await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final result = await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.resonance),
        );

        expect(result, isA<SignalControlApplied>());
        expect(harness.state.effectiveMode, SignalMode.resonance);
        expect(harness.state.status, DeviceControlStatus.granted);
        expect(harness.state.revocationReason, isNull);
        expect(
          harness.calls,
          containsAll(<String>['stopResonance', 'clearResonance']),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          states.map((value) => value.status),
          containsAll(<DeviceControlStatus>[
            DeviceControlStatus.transitioning,
            DeviceControlStatus.granted,
          ]),
        );
      },
    );

    test(
      'lease-revocation.stops-old-producer-and-publishes-unavailable',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);

        await harness.registry.handle(
          harness.target,
          const SelectSignalMode(SignalMode.preset),
        );
        await harness.arbitrator.invalidateSession(
          BleSessionInvalidation.disconnected,
        );
        await Future<void>.delayed(Duration.zero);

        expect(harness.state.effectiveMode, SignalMode.off);
        expect(harness.state.status, DeviceControlStatus.unavailable);
        expect(
          harness.state.revocationReason,
          ControlRevocationReason.disconnected,
        );
        expect(
          harness.calls,
          containsAll(<String>[
            'stopPreset',
            'stopResonance',
            'clearPreset',
            'clearResonance',
          ]),
        );
        expect(harness.presetBindings.last, isNull);
        expect(harness.resonanceBindings.last, isNull);
      },
    );

    test(
      'target.rejects-session-mismatch-instead-of-routing-to-old-context',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);

        expect(
          () => harness.registry.handle(
            const DeviceSignalControlTarget(
              platformDeviceId: 'device-1',
              connectionSessionId: 2,
            ),
            const SelectSignalMode(SignalMode.preset),
          ),
          throwsStateError,
        );
      },
    );

    test(
      'target.keeps-different-platform-devices-in-independent-slots',
      () async {
        final registry = DeviceSignalControlRegistry();
        final first = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            platformDeviceId: 'device-1',
            connectionSessionId: 1,
          ),
        );
        final second = _Harness(
          registry: registry,
          target: const DeviceSignalControlTarget(
            platformDeviceId: 'device-2',
            connectionSessionId: 1,
          ),
        );
        addTearDown(() {
          first.dispose();
          second.dispose();
          registry.dispose();
        });

        await registry.handle(
          first.target,
          const SelectSignalMode(SignalMode.preset),
        );
        final firstCallsBeforeSecondControl = List<String>.from(first.calls);
        await registry.handle(
          second.target,
          const SelectSignalMode(SignalMode.resonance),
        );

        expect(
          registry.stateOf(first.target)!.effectiveMode,
          SignalMode.preset,
        );
        expect(
          registry.stateOf(second.target)!.effectiveMode,
          SignalMode.resonance,
        );
        expect(first.calls, firstCallsBeforeSecondControl);
        expect(
          second.calls,
          containsAll(<String>['stopPreset', 'clearPreset']),
        );
      },
    );
  });
}

class _Harness {
  _Harness({
    DeviceSignalControlRegistry? registry,
    DeviceSignalControlTarget? target,
  }) : _ownsRegistry = registry == null,
       registry = registry ?? DeviceSignalControlRegistry(),
       target =
           target ??
           const DeviceSignalControlTarget(
             platformDeviceId: 'device-1',
             connectionSessionId: 1,
           ) {
    sender = BleSignalSender.forProfile(
      manager,
      LegacyDualMotorBleDeviceProfile(),
    );
    arbitrator = BleSignalArbitrator(sender, manager)..activateSessionOutput();
    coordinator = SignalControlCoordinator(
      arbitrator: arbitrator,
      policy: const SignalArbitrationPolicy(),
      capability: const DeviceOutputCapability(),
      stopPreset: () => calls.add('stopPreset'),
      stopResonance: () => calls.add('stopResonance'),
      clearPreset: () => calls.add('clearPreset'),
      clearResonance: () => calls.add('clearResonance'),
      bindPresetLease: presetBindings.add,
      bindResonanceLease: resonanceBindings.add,
      bindStoryLease: storyBindings.add,
    );
    this.registry.register(
      target: this.target,
      coordinator: coordinator,
      arbitrator: arbitrator,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => manager.connected,
    );
  }

  final manager = _FakeManager();
  final DeviceSignalControlRegistry registry;
  final DeviceSignalControlTarget target;
  final bool _ownsRegistry;
  late final BleSignalSender sender;
  late final BleSignalArbitrator arbitrator;
  late final SignalControlCoordinator coordinator;
  final calls = <String>[];
  final presetBindings = <BleOutputLease?>[];
  final resonanceBindings = <BleOutputLease?>[];
  final storyBindings = <BleOutputLease?>[];

  DeviceControlState get state => registry.stateOf(target)!;

  void dispose() {
    if (_ownsRegistry) registry.dispose();
    arbitrator.dispose();
    manager.dispose();
  }
}

class _FakeManager extends BleConnectionManager {
  final StreamController<BleConnectionState> _states =
      StreamController<BleConnectionState>.broadcast();

  var connected = true;
  var activeLink = true;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  @override
  bool get isConnected => connected;

  @override
  bool get hasActiveLink => activeLink;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async => true;

  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  Future<void> dispose() async {
    await _states.close();
    await super.dispose();
  }
}
