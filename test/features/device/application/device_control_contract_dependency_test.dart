import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('device.control-contracts.avoid-resonance-domain-model', () {
    const sourceFiles = [
      'lib/features/device/application/control/device_output_mode.dart',
      'lib/features/device/application/control/signal_arbitration_policy.dart',
      'lib/features/device/application/control/signal_control_coordinator.dart',
      'lib/features/device/application/control/device_signal_control_registry.dart',
    ];

    for (final sourceFile in sourceFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(
        source.contains('features/resonance/domain'),
        isFalse,
        reason:
            '$sourceFile must use Device control contracts rather than a Resonance domain model.',
      );
    }
  });

  test('device.control-providers.avoid-resonance-feature-dependency', () {
    const sourceFile =
        'lib/features/device/application/control/device_control_providers.dart';
    final source = File(sourceFile).readAsStringSync();

    expect(
      source.contains('features/resonance/'),
      isFalse,
      reason:
          '$sourceFile must expose neutral Device intents and participant '
          'lifecycle only; Resonance owns playback and signal synchronization.',
    );
  });

  test('device.control-providers.avoid-controller-feature-dependency', () {
    const sourceFile =
        'lib/features/device/application/control/device_control_providers.dart';
    final source = File(sourceFile).readAsStringSync();

    expect(
      source.contains('features/controller/'),
      isFalse,
      reason:
          '$sourceFile must retain only neutral preset intent and Device '
          'lifecycle; Controller owns waveform scheduling and participant '
          'registration.',
    );
  });
}
