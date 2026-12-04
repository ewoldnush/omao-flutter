import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/controller/presentation/screens/controller_product_page.dart';
import 'package:omao_app/features/controller/presentation/widgets/mio_motor_preset_card.dart';

void main() {
  test('controller.product-page.preset-does-not-precheck-story-owner', () async {
    final source =
        await File(
          'lib/features/controller/presentation/screens/controller_product_page.dart',
        ).readAsString();

    expect(source, isNot(contains('DeviceOutputOwner.story')));
    expect(
      source,
      isNot(contains('controllerProductOutputControlStateProvider(')),
    );
  });

  test('controller.product-page.fixture.uses-product-runtime-target', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState.entries(
            entriesByLogicalDeviceId: const {
              'one': DeviceRuntimeEntry(
                snapshot: DeviceRuntimeSnapshot(
                  logicalDeviceId: 'one',
                  connectionSessionId: 4,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'ONE',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoOne,
                ),
                telemetrySupport: null,
                admissionProductIntent: null,
              ),
            },
          ),
        );
    final runtime =
        container
            .read(controllerProductDeviceContextProvider(OmaoProductId.omaoOne))
            .runtime;
    expect(runtime?.logicalDeviceId, 'one');
    expect(runtime?.connectionSessionId, 4);
  });

  testWidgets('controller.mio-page.catalog-loading-hides-preset-card', (
    tester,
  ) async {
    final candidates = Completer<MioControllerPresetCandidates>();

    await tester.pumpWidget(
      _mioPage(
        mioControllerPresetCandidatesProvider.overrideWith(
          (ref) => candidates.future,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('吮吸设置'), findsNothing);
    expect(find.text('临时默认吮吸'), findsNothing);
    expect(tester.takeException(), isNull);

    candidates.complete(_mioCandidates());
    await tester.pump();
  });

  testWidgets('controller.mio-page.catalog-error-shows-retryable-message', (
    tester,
  ) async {
    await tester.pumpWidget(
      _mioPage(
        mioControllerPresetCandidatesProvider.overrideWith(
          (ref) => Future<MioControllerPresetCandidates>.error(
            StateError('catalog blocked'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('MIO 官方目录暂不可用'), findsOneWidget);
    expect(find.text('重新加载'), findsOneWidget);
    expect(find.text('吮吸设置'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'controller.mio-page.offline-keeps-committed-presets-and-disables-strength',
    (tester) async {
      await tester.pumpWidget(
        _mioPage(
          mioControllerPresetCandidatesProvider.overrideWith(
            (ref) async => _mioCandidates(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('吮吸设置'), findsOneWidget);
      expect(find.text('官方吮吸'), findsOneWidget);
      final card = tester.widget<MioMotorPresetCard>(
        find.byType(MioMotorPresetCard),
      );
      expect(card.candidates.presets.single.waveform.name, '官方吮吸');
      expect(card.isPresetSelectionEnabled, isTrue);
      expect(card.isSettingsEnabled, isTrue);
      expect(card.isStrengthEnabled, isFalse);
      expect(find.text('临时默认吮吸'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _mioPage(Override mioCandidates) => ProviderScope(
  overrides: [
    mioCandidates,
    controllerConnectionFlowProvider.overrideWith(_IdleConnectionFlow.new),
    backgroundDeviceControlProvider.overrideWith(_IdleBackgroundControl.new),
  ],
  child: const MaterialApp(
    home: ControllerProductPage(product: ControllerProduct.omaoMio),
  ),
);

class _IdleConnectionFlow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() =>
      const ControllerConnectionFlowState();
}

class _IdleBackgroundControl extends BackgroundDeviceControlNotifier {
  @override
  BackgroundDeviceControlUiState build() =>
      const BackgroundDeviceControlUiState();
}

MioControllerPresetCandidates _mioCandidates() {
  const waveform = Waveform(
    id: 1,
    waveformKey: 'official.vibration.1',
    officialKey: 'official.vibration.1',
    name: '官方吮吸',
    channel: WaveformChannel.vibration,
  );
  return MioControllerPresetCandidates(
    presets: [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: waveform.id,
        ),
        waveform: waveform,
      ),
    ],
  );
}
