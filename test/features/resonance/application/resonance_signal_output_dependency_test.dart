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

  test('resonance.signal-output.router-target-comes-from-participant', () {
    const sourceFile =
        'lib/features/resonance/application/providers/signal_providers.dart';
    final source = File(sourceFile).readAsStringSync();
    final routerStart = source.indexOf('class _ResonanceOutputRouter');
    final routerEnd = source.indexOf('/// 共鸣模式专用的强度状态', routerStart);
    final routerSource = source.substring(routerStart, routerEnd);

    expect(routerSource, contains('DeviceOutputParticipantContext'));
    expect(routerSource.contains('deviceCurrentTargetProvider'), isFalse);
    expect(routerSource.contains('resolveDeviceSignalControlTarget'), isFalse);
  });
}
