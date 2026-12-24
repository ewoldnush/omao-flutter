import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/mobile_import_volume_probe.dart';
import 'package:omao_app/features/resonance/domain/models/import_space_budget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/import_space');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('resonance.import.budget.mobile-probe-rejects-unknown-pool', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      final path = (call.arguments as Map)['path'];
      return {'volumeKey': path == '/a' ? 'a' : 'b', 'availableBytes': 1000};
    });
    final probe = MobileImportVolumeProbe(
      channel: channel,
      isMobile: () => true,
    );
    final a = await probe.observeDirectory('/a');
    expect(a.volumeKey, 'a');
    await expectLater(
      probe.observeDirectory('/b'),
      throwsA(isA<ImportBudgetObservationUnavailable>()),
    );
  });

  test(
    'resonance.import.budget.mobile-probe-rejects-unavailable-capacity',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'volumeKey': 'a', 'availableBytes': -1},
      );
      final probe = MobileImportVolumeProbe(
        channel: channel,
        isMobile: () => true,
      );
      await expectLater(
        probe.observeDirectory('/a'),
        throwsA(isA<ImportBudgetObservationUnavailable>()),
      );
    },
  );
}
