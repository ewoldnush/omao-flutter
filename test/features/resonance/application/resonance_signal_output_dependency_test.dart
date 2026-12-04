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
            '$sourceFile must submit through Device grant/output, not import BLE ownership types.',
      );
    }
  });

  test('resonance.signal-output.router-target-comes-from-grant', () {
    const sourceFile =
        'lib/features/resonance/application/providers/signal_providers.dart';
    final source = File(sourceFile).readAsStringSync();
    final routerStart = source.indexOf('class ResonanceSignalOutputRouter');
    final routerEnd = source.indexOf('/// 共鸣模式专用的强度状态', routerStart);
    final routerSource = source.substring(routerStart, routerEnd);

    expect(routerSource, contains('DeviceOutputGrant'));
    expect(routerSource, isNot(contains('currentTarget')));
    expect(routerSource, contains('grant.output'));
  });

  test(
    'resonance.signal-output.router-does-not-expose-authorization-state',
    () {
      const sourceFile =
          'lib/features/resonance/application/providers/signal_providers.dart';
      final source = File(sourceFile).readAsStringSync();
      final routerStart = source.indexOf('class ResonanceSignalOutputRouter');
      final routerEnd = source.indexOf('/// 共鸣模式专用的强度状态', routerStart);
      final routerSource = source.substring(routerStart, routerEnd);

      expect(routerSource, isNot(contains('hasGrantForProduct')));
      expect(routerSource, isNot(contains('addGrantListener')));
      expect(routerSource, isNot(contains('removeGrantListener')));
    },
  );

  test('resonance.output-coordinator.owns-a-fixed-device-owner', () {
    final source =
        File(
          'lib/features/resonance/application/services/'
          'resonance_output_coordinator.dart',
        ).readAsStringSync();

    expect(source, contains('required bool outputRequested'));
    expect(source, contains('owner: DeviceOutputOwner.resonance'));
    expect(source, isNot(contains('required DeviceOutputOwner? owner')));
  });

  test('resonance.source-state.hides-device-arbitration-facts', () {
    const sourceFile =
        'lib/features/resonance/application/services/'
        'resonance_output_coordinator.dart';
    final source = File(sourceFile).readAsStringSync();
    final stateStart = source.indexOf('class ResonanceSyncState');
    final stateEnd = source.indexOf('@Deprecated', stateStart);
    final stateSource = source.substring(stateStart, stateEnd);

    expect(stateSource, contains('DeviceOutputGrantId? grantId'));
    for (final internalFact in const <String>[
      'DeviceOutputControlState',
      'activeOwner',
      'activeGrantId',
      'requestGeneration',
    ]) {
      expect(
        stateSource,
        isNot(contains(internalFact)),
        reason:
            'Resonance source state must not expose Device arbitration facts.',
      );
    }
  });
}
