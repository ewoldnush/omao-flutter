import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/signal_arbitration_policy.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';

void main() {
  const policy = SignalArbitrationPolicy();
  const capability = DeviceOutputCapability();

  SignalControlState state({
    SignalMode mode = SignalMode.off,
    SignalMode requestedMode = SignalMode.off,
    bool enabled = true,
  }) => SignalControlState(
    mode: mode,
    requestedMode: requestedMode,
    sessionOutputEnabled: enabled,
    deviceReady: true,
  );

  test('signal.policy.preset-stops-and-clears-resonance', () {
    final result = policy.decide(
      state(mode: SignalMode.resonance),
      const SelectSignalMode(SignalMode.preset),
      capability,
    );

    expect(result.accepted, isTrue);
    expect(result.nextMode, SignalMode.preset);
    expect(result.stopResonance, isTrue);
    expect(result.clearResonance, isTrue);
    expect(result.clearPreset, isFalse);
  });

  test('signal.policy.story-is-exclusive-and-clears-normal-controls', () {
    final result = policy.decide(
      state(mode: SignalMode.preset, requestedMode: SignalMode.preset),
      const EnterStorySignalControl(),
      capability,
    );

    expect(result.accepted, isTrue);
    expect(result.nextMode, SignalMode.story);
    expect(result.exclusive, isTrue);
    expect(result.stopPreset, isTrue);
    expect(result.stopResonance, isTrue);
  });

  test('signal.policy-rejects-normal-switch-during-story', () {
    final result = policy.decide(
      state(mode: SignalMode.story),
      const SelectSignalMode(SignalMode.resonance),
      capability,
    );

    expect(result.accepted, isFalse);
    expect(result.rejectionReason, 'storyControlExclusive');
  });
}
