import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/widgets/mio_motor_preset_card.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_strength_slider.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_motor_waveform_card.dart';

void main() {
  testWidgets('controller.mio-card.selects-mio-preset', (tester) async {
    String? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: MioControllerPresetCandidates(
                presets: [
                  _preset('mio.first', '第一个', 0),
                  _preset('mio.second', '第二个', 1),
                ],
              ),
              onPresetSelected: (id) => selected = id,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('第二个'));
    expect(selected, 'mio.second');
  });

  testWidgets(
    'controller.mio-card.paginates-twelve-slots-and-selects-later-page',
    (tester) async {
      String? selected;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: MioMotorPresetCard(
                candidates: MioControllerPresetCandidates(
                  presets: List.generate(
                    12,
                    (index) => _preset(
                      'mio.${index + 1}',
                      '第${index + 1}个',
                      index % 4,
                      page: index ~/ 4,
                    ),
                  ),
                ),
                onPresetSelected: (id) => selected = id,
              ),
            ),
          ),
        ),
      );

      final card = tester.widget<ControllerMotorWaveformCard>(
        find.byType(ControllerMotorWaveformCard),
      );
      expect(card.waveformPages, hasLength(3));
      expect(card.waveformPages.every((page) => page.length == 4), isTrue);
      expect(card.waveformPages[2][3].name, '第12个');

      card.onWaveformSelected!(2, 3);
      expect(selected, 'mio.12');
    },
  );

  testWidgets('controller.mio-card.forwards-strength', (tester) async {
    int? strength;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: const MioControllerPresetCandidates(),
              strengthIndex: 1,
              onStrengthChanged: (value) => strength = value,
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byType(ControllerStrengthSlider),
      const Offset(100, 0),
    );
    expect(strength, isNotNull);
  });

  testWidgets('controller.mio-card.exposes-suction-settings', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: const MioControllerPresetCandidates(),
              onSettingsTap: () => opened = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('吮吸设置'), findsOneWidget);
    await tester.tap(
      find.bySemanticsIdentifier(
        'controller.motor-card.mio-vibration.settings',
      ),
    );
    expect(opened, isTrue);
  });

  testWidgets('controller.mio-card.preset-selection-disabled-does-not-select', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: MioControllerPresetCandidates(
                presets: [_preset('mio.only', '唯一候选', 0)],
              ),
              isPresetSelectionEnabled: false,
              onPresetSelected: (id) => selected = id,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('唯一候选'));
    expect(selected, isNull);
  });

  testWidgets(
    'controller.mio-card.strength-disabled-keeps-preset-and-settings',
    (tester) async {
      String? selected;
      var openedSettings = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: MioMotorPresetCard(
                candidates: MioControllerPresetCandidates(
                  presets: [_preset('mio.only', '离线预设', 0)],
                ),
                isStrengthEnabled: false,
                onPresetSelected: (id) => selected = id,
                onSettingsTap: () => openedSettings = true,
                onStrengthChanged: (_) {},
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('离线预设'));
      await tester.tap(
        find.bySemanticsIdentifier(
          'controller.motor-card.mio-vibration.settings',
        ),
      );

      expect(selected, 'mio.only');
      expect(openedSettings, isTrue);
      expect(find.byType(ControllerStrengthSlider), findsNothing);
    },
  );

  testWidgets('controller.mio-card.strength-disabled-notifies-interaction', (
    tester,
  ) async {
    var disabledInteractions = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: const MioControllerPresetCandidates(),
              strengthIndex: 0,
              isStrengthEnabled: false,
              onStrengthChanged: (_) {},
              onStrengthDisabledInteraction: () => disabledInteractions++,
              strengthSemanticHint: '请先连接设备',
            ),
          ),
        ),
      ),
    );

    final slider = tester.widget<ControllerStrengthSlider>(
      find.byType(ControllerStrengthSlider),
    );
    expect(slider.enabled, isFalse);
    expect(slider.semanticHint, '请先连接设备');
    await tester.tap(find.byType(ControllerStrengthSlider));
    expect(disabledInteractions, 1);
  });

  testWidgets('controller.mio-card.unavailable.shows-message', (tester) async {
    var selected = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MioMotorPresetCard(
              candidates: const MioControllerPresetCandidates(),
              visualState: ControllerMotorWaveformCardVisualState.unavailable,
              unavailableMessage: 'MIO 暂不可用',
              onPresetSelected: (_) => selected = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('MIO 暂不可用'), findsOneWidget);
    expect(find.text('默认吮吸'), findsNothing);
    expect(selected, isFalse);
  });
}

ResolvedFavoriteSlotPreset _preset(
  String id,
  String name,
  int index, {
  int page = 0,
}) {
  final waveform = Waveform(
    id: id.hashCode,
    waveformKey: id,
    officialKey: id,
    name: name,
    channel: WaveformChannel.vibration,
  );
  return ResolvedFavoriteSlotPreset(
    slot: FavoriteSlot(
      channel: WaveformChannel.vibration,
      page: page,
      index: index,
      waveformId: waveform.id,
    ),
    waveform: waveform,
  );
}
