import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resonance.signal-output.avoids-ble-dependencies', () {
    const sourceFiles = [
      'lib/features/resonance/application/services/signal_sync_service.dart',
      'lib/features/resonance/application/providers/signal_providers.dart',
    ];
    final forbiddenImport = RegExp(
      r'''import\s+['"][^'"]*(?:ble_connection_registry|ble_connection_manager|ble_signal_arbitrator|ble_output_lease|models/ble_signal)''',
    );

    for (final sourceFile in sourceFiles) {
      final source = File(sourceFile).readAsStringSync();
      expect(
        forbiddenImport.hasMatch(source),
        isFalse,
        reason:
            '$sourceFile must submit through DeviceResonanceSignalOutput, not import BLE ownership types.',
      );
    }
  });
}
