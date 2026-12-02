import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('resonance.control-mode.selects-synchronous', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.resonance,
    );
    expect(container.read(resonanceOutputActiveProvider), isTrue);
  });

  test('resonance.control-mode.selects-preset', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.preset;

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.preset,
    );
    expect(container.read(resonanceOutputActiveProvider), isFalse);
  });

  test('resonance.control-mode.controller-preset-takeover', () async {
    final container = ProviderContainer(
      overrides: [
        oneControllerStateNotifierProvider.overrideWith(
          _MutableOneControllerStateNotifier.new,
        ),
        mioControllerStateNotifierProvider.overrideWith(
          _MutableMioControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);

    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;
    container.read(resonanceControllerPresetReconciliationProvider);

    (container.read(oneControllerStateNotifierProvider.notifier)
            as _MutableOneControllerStateNotifier)
        .setStrengths(swing: 66, vibration: 0);

    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.preset,
    );
  });

  test('resonance.control-mode.reentry-reconciles-controller-preset', () async {
    final container = ProviderContainer(
      overrides: [
        oneControllerStateNotifierProvider.overrideWith(
          _MutableOneControllerStateNotifier.new,
        ),
        mioControllerStateNotifierProvider.overrideWith(
          _MutableMioControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);

    (container.read(oneControllerStateNotifierProvider.notifier)
            as _MutableOneControllerStateNotifier)
        .setStrengths(swing: 66, vibration: 0);
    container.read(resonanceControlModeProvider.notifier).state =
        ResonanceControlMode.resonance;
    container.read(resonanceControllerPresetReconciliationProvider);

    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.preset,
    );
  });

  test('resonance.control-mode.entry-projects-controller-preset', () async {
    final container = ProviderContainer(
      overrides: [
        oneControllerStateNotifierProvider.overrideWith(
          _MutableOneControllerStateNotifier.new,
        ),
        mioControllerStateNotifierProvider.overrideWith(
          _MutableMioControllerStateNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);

    (container.read(oneControllerStateNotifierProvider.notifier)
            as _MutableOneControllerStateNotifier)
        .setStrengths(swing: 66, vibration: 0);

    container.read(resonanceControllerPresetReconciliationProvider);
    await Future<void>.delayed(Duration.zero);

    expect(
      container.read(resonanceControlModeProvider),
      ResonanceControlMode.preset,
    );
  });

  test('resonance.sync-intensity.keeps-three-motors-independent', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(
      resonanceIntensityNotifierProvider.notifier,
    );

    notifier.setSwingIntensity(33);
    notifier.setVibrationIntensity(66);
    notifier.setMioSuctionIntensity(100);

    expect(container.read(resonanceIntensityNotifierProvider), (
      swing: 33,
      vibration: 66,
      mioSuction: 100,
    ));
  });
}

class _MutableOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => const OneControllerUiState();

  void setStrengths({required int swing, required int vibration}) {
    state = state.copyWith(
      swingIntensity: swing,
      vibrationIntensity: vibration,
    );
  }
}

class _MutableMioControllerStateNotifier extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState();
}
