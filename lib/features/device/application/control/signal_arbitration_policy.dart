import '../../../resonance/domain/models/player_state.dart';

/// Business intent submitted by signal-control surfaces.
sealed class SignalControlIntent {
  const SignalControlIntent();
}

class SelectSignalMode extends SignalControlIntent {
  const SelectSignalMode(this.mode);

  final SignalMode mode;
}

class EnterStorySignalControl extends SignalControlIntent {
  const EnterStorySignalControl();
}

class ExitStorySignalControl extends SignalControlIntent {
  const ExitStorySignalControl();
}

/// Device-facing constraints consumed by product rules, not by BLE Core.
class DeviceOutputCapability {
  const DeviceOutputCapability({
    this.supportsStoryControl = true,
    this.supportsTimedControl = true,
  });

  final bool supportsStoryControl;
  final bool supportsTimedControl;
}

class SignalControlState {
  const SignalControlState({
    required this.mode,
    required this.requestedMode,
    required this.sessionOutputEnabled,
    required this.deviceReady,
  });

  final SignalMode mode;
  final SignalMode requestedMode;
  final bool sessionOutputEnabled;
  final bool deviceReady;
}

class ArbitrationDecision {
  const ArbitrationDecision.accept({
    required this.nextMode,
    required this.exclusive,
    required this.stopPreset,
    required this.stopResonance,
    required this.clearPreset,
    required this.clearResonance,
  }) : accepted = true,
       rejectionReason = null;

  const ArbitrationDecision.reject(this.rejectionReason)
    : accepted = false,
      nextMode = SignalMode.off,
      exclusive = false,
      stopPreset = false,
      stopResonance = false,
      clearPreset = false,
      clearResonance = false;

  final bool accepted;
  final SignalMode nextMode;
  final bool exclusive;
  final bool stopPreset;
  final bool stopResonance;
  final bool clearPreset;
  final bool clearResonance;
  final String? rejectionReason;
}

/// Pure product rules for selecting an output controller.
class SignalArbitrationPolicy {
  const SignalArbitrationPolicy();

  ArbitrationDecision decide(
    SignalControlState current,
    SignalControlIntent intent,
    DeviceOutputCapability capability,
  ) {
    if (intent is EnterStorySignalControl && !capability.supportsStoryControl) {
      return const ArbitrationDecision.reject('storyControlUnsupported');
    }
    if (!current.sessionOutputEnabled && intent is! ExitStorySignalControl) {
      return const ArbitrationDecision.reject('sessionOutputInactive');
    }
    if (current.mode == SignalMode.story && intent is SelectSignalMode) {
      return const ArbitrationDecision.reject('storyControlExclusive');
    }
    if (intent is EnterStorySignalControl) {
      return const ArbitrationDecision.accept(
        nextMode: SignalMode.story,
        exclusive: true,
        stopPreset: true,
        stopResonance: true,
        clearPreset: true,
        clearResonance: true,
      );
    }
    if (intent is ExitStorySignalControl) {
      return ArbitrationDecision.accept(
        nextMode: current.requestedMode,
        exclusive: false,
        stopPreset: false,
        stopResonance: false,
        clearPreset: false,
        clearResonance: false,
      );
    }
    final mode = (intent as SelectSignalMode).mode;
    if (mode == SignalMode.story) {
      return const ArbitrationDecision.reject('storyRequiresExclusiveEntry');
    }
    return switch (mode) {
      SignalMode.off => const ArbitrationDecision.accept(
        nextMode: SignalMode.off,
        exclusive: false,
        stopPreset: true,
        stopResonance: true,
        clearPreset: true,
        clearResonance: true,
      ),
      SignalMode.preset => const ArbitrationDecision.accept(
        nextMode: SignalMode.preset,
        exclusive: false,
        stopPreset: false,
        stopResonance: true,
        clearPreset: false,
        clearResonance: true,
      ),
      SignalMode.resonance => const ArbitrationDecision.accept(
        nextMode: SignalMode.resonance,
        exclusive: false,
        stopPreset: true,
        stopResonance: false,
        clearPreset: true,
        clearResonance: false,
      ),
      SignalMode.story => throw StateError('handled above'),
    };
  }
}
