import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/features/resonance/application/services/signal_arbitration_policy.dart';
import 'package:omao_app/features/resonance/application/services/signal_control_coordinator.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';

void main() {
  group('resonance.signal-control-coordinator', () {
    test('handoff.applies-business-stop-before-lease-is-issued', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      final future = harness.coordinator.handle(
        state: _state(mode: SignalMode.resonance),
        intent: const SelectSignalMode(SignalMode.preset),
      );

      expect(
        harness.calls,
        containsAll(<String>['stopResonance', 'clearResonance']),
      );
      expect(harness.presetBindings, <BleOutputLease?>[null]);
      expect(harness.resonanceBindings, <BleOutputLease?>[null]);

      final result = await future;
      expect(result, isA<SignalControlApplied>());
      expect((result as SignalControlApplied).mode, SignalMode.preset);
      expect(harness.presetBindings.last, isA<BleOutputLease>());
    });

    test(
      'handoff.replaces-old-lease-and-only-binds-the-new-producer',
      () async {
        final harness = _Harness();
        addTearDown(harness.dispose);

        await harness.coordinator.handle(
          state: _state(),
          intent: const SelectSignalMode(SignalMode.preset),
        );
        final result = await harness.coordinator.handle(
          state: _state(
            mode: SignalMode.preset,
            requestedMode: SignalMode.preset,
          ),
          intent: const SelectSignalMode(SignalMode.resonance),
        );

        expect(result, isA<SignalControlApplied>());
        expect(harness.manager.safetyWrites, 1);
        expect(harness.presetBindings.last, isNull);
        expect(harness.resonanceBindings.last, isA<BleOutputLease>());
      },
    );

    test('off.revokes-current-output-through-safety-stop', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      await harness.coordinator.handle(
        state: _state(),
        intent: const SelectSignalMode(SignalMode.preset),
      );
      final result = await harness.coordinator.handle(
        state: _state(
          mode: SignalMode.preset,
          requestedMode: SignalMode.preset,
        ),
        intent: const SelectSignalMode(SignalMode.off),
      );

      expect(result, isA<SignalControlApplied>());
      expect((result as SignalControlApplied).mode, SignalMode.off);
      expect(harness.manager.safetyWrites, 1);
      expect(harness.presetBindings.last, isNull);
      expect(harness.resonanceBindings.last, isNull);
    });

    test('rejects-inactive-session-without-business-side-effects', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      final result = await harness.coordinator.handle(
        state: const SignalControlState(
          mode: SignalMode.off,
          requestedMode: SignalMode.off,
          sessionOutputEnabled: false,
          deviceReady: true,
        ),
        intent: const SelectSignalMode(SignalMode.preset),
      );

      expect(
        result,
        isA<SignalControlRejected>().having(
          (value) => value.reason,
          'reason',
          'sessionOutputInactive',
        ),
      );
      expect(harness.calls, isEmpty);
      expect(harness.presetBindings, isEmpty);
    });

    test('maps-unavailable-link-to-connection-failure', () async {
      final harness = _Harness()..manager.connected = false;
      addTearDown(harness.dispose);

      final result = await harness.coordinator.handle(
        state: _state(mode: SignalMode.resonance),
        intent: const SelectSignalMode(SignalMode.preset),
      );

      expect(
        result,
        isA<SignalControlRejected>().having(
          (value) => value.failure,
          'failure',
          SignalControlFailure.connectionUnavailable,
        ),
      );
      expect(
        harness.calls,
        containsAll(<String>['stopResonance', 'clearResonance']),
      );
      expect(harness.presetBindings.last, isNull);
    });

    test('maps-safety-stop-failure-without-binding-new-owner', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      await harness.coordinator.handle(
        state: _state(),
        intent: const SelectSignalMode(SignalMode.preset),
      );
      harness.manager.writeSucceeds = false;
      final result = await harness.coordinator.handle(
        state: _state(
          mode: SignalMode.preset,
          requestedMode: SignalMode.preset,
        ),
        intent: const SelectSignalMode(SignalMode.resonance),
      );

      expect(
        result,
        isA<SignalControlRejected>().having(
          (value) => value.failure,
          'failure',
          SignalControlFailure.safetyStopFailed,
        ),
      );
      expect(harness.resonanceBindings.last, isNull);
    });

    test('story-binds-exclusive-lease-only-to-story-producer', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      final result = await harness.coordinator.handle(
        state: _state(
          mode: SignalMode.preset,
          requestedMode: SignalMode.preset,
        ),
        intent: const EnterStorySignalControl(),
      );

      expect(result, isA<SignalControlApplied>());
      final lease = (result as SignalControlApplied).lease!;
      expect(lease.exclusive, isTrue);
      expect(harness.storyBindings.last, same(lease));
      expect(harness.presetBindings.last, isNull);
      expect(harness.resonanceBindings.last, isNull);
      expect(
        harness.calls,
        containsAll(<String>[
          'stopPreset',
          'stopResonance',
          'clearPreset',
          'clearResonance',
        ]),
      );
    });

    test('newer-off-intent-supersedes-pending-mode-handoff', () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      await harness.coordinator.handle(
        state: _state(),
        intent: const SelectSignalMode(SignalMode.preset),
      );
      final safetyStop = Completer<bool>();
      harness.manager.safetyWriteGate = safetyStop;
      final switching = harness.coordinator.handle(
        state: _state(
          mode: SignalMode.preset,
          requestedMode: SignalMode.preset,
        ),
        intent: const SelectSignalMode(SignalMode.resonance),
      );
      final closing = harness.coordinator.handle(
        state: _state(mode: SignalMode.resonance),
        intent: const SelectSignalMode(SignalMode.off),
      );
      safetyStop.complete(true);

      expect(
        await switching,
        isA<SignalControlRejected>().having(
          (value) => value.reason,
          'reason',
          'superseded',
        ),
      );
      expect(await closing, isA<SignalControlApplied>());
      expect(harness.resonanceBindings.last, isNull);
      expect(harness.presetBindings.last, isNull);
    });
  });
}

SignalControlState _state({
  SignalMode mode = SignalMode.off,
  SignalMode requestedMode = SignalMode.off,
}) => SignalControlState(
  mode: mode,
  requestedMode: requestedMode,
  sessionOutputEnabled: true,
  deviceReady: true,
);

class _Harness {
  _Harness() {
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
  }

  final manager = _FakeManager();
  late final BleSignalSender sender;
  late final BleSignalArbitrator arbitrator;
  late final SignalControlCoordinator coordinator;
  final calls = <String>[];
  final presetBindings = <BleOutputLease?>[];
  final resonanceBindings = <BleOutputLease?>[];
  final storyBindings = <BleOutputLease?>[];

  void dispose() {
    arbitrator.dispose();
    manager.dispose();
  }
}

class _FakeManager extends BleConnectionManager {
  var connected = true;
  var activeLink = true;
  var writeSucceeds = true;
  Completer<bool>? safetyWriteGate;

  @override
  bool get isConnected => connected;

  @override
  bool get hasActiveLink => activeLink;

  var safetyWrites = 0;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    if (isSafetyStop) safetyWrites += 1;
    final gate = safetyWriteGate;
    if (isSafetyStop && gate != null) return gate.future;
    return writeSucceeds;
  }

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    if (isSafetyStop) safetyWrites += 1;
    final gate = safetyWriteGate;
    if (isSafetyStop && gate != null) return gate.future;
    return writeSucceeds;
  }
}
