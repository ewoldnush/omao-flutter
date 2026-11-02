import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_motor_waveform_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final channel in _channels) {
    testWidgets('controller.$channel.disconnected-cannot-change-strength', (
      tester,
    ) async {
      final changedValues = <int>[];
      await _pumpCard(
        tester,
        title: channel == 'swing' ? '摇摆设置' : '震动设置',
        isStrengthEnabled: false,
        onStrengthChanged: changedValues.add,
      );

      final slider = find.bySemanticsLabel(
        channel == 'swing' ? '摇摆强度' : '震动强度',
      );
      expect(
        tester.getSemantics(slider).flagsCollection.isEnabled,
        Tristate.isFalse,
      );

      await tester.tap(slider);
      await tester.pump();
      expect(changedValues, isEmpty);
    });
  }

  testWidgets('controller.waveform.empty-slot-cannot-select', (tester) async {
    final selections = <(int, int)>[];
    await _pumpCard(
      tester,
      waveformPages: const [
        [
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
        ],
      ],
      onWaveformSelected: (page, item) => selections.add((page, item)),
    );

    await tester.tap(find.byType(PageView));
    await tester.pump();

    expect(selections, isEmpty);
  });

  testWidgets('controller.waveform.no-config-disables-strength', (
    tester,
  ) async {
    final changedValues = <int>[];
    await _pumpCard(
      tester,
      waveformPages: const [
        [
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
          ControllerWaveformItemData(name: '', isEmpty: true),
        ],
      ],
      isStrengthEnabled: false,
      onStrengthChanged: changedValues.add,
    );

    final slider = find.bySemanticsLabel('摇摆强度');
    expect(
      tester.getSemantics(slider).flagsCollection.isEnabled,
      Tristate.isFalse,
    );
    await tester.tap(slider);
    await tester.pump();
    expect(changedValues, isEmpty);
  });

  testWidgets('controller.waveform.story-lock-exposes-disabled-hint', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpCard(
      tester,
      isStrengthEnabled: false,
      strengthSemanticHint: '剧情进行中，暂不可调整设备控制',
    );

    final slider = tester.getSemantics(find.bySemanticsLabel('摇摆强度'));
    expect(slider.flagsCollection.isEnabled, Tristate.isFalse);
    expect(slider.hint, '剧情进行中，暂不可调整设备控制');
    semantics.dispose();
  });

  testWidgets('controller.waveform.selected-item-opens-its-page', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      waveformPages: const [
        [ControllerWaveformItemData(name: '第1页波形')],
        [ControllerWaveformItemData(name: '第2页波形')],
        [ControllerWaveformItemData(name: '第3页已选波形')],
      ],
      selectedPageIndex: 2,
      selectedItemIndex: 0,
    );

    expect(find.text('第3页已选波形'), findsOneWidget);
    expect(find.text('第1页波形'), findsNothing);
    expect(find.text('第2页波形'), findsNothing);
  });

  testWidgets(
    'controller.motor-waveform-card.unavailable-hides-unimplemented-controls',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerMotorWaveformCard(
                cardId: 'mio-vibration',
                title: 'MIO 震动',
                semanticLabel: 'OMAO-MIO 单电机控制器',
                headerIconAsset: ControllerAssets.vibratingTag,
                waveformIconAsset: ControllerAssets.vibratingItemTag,
                visualState: ControllerMotorWaveformCardVisualState.unavailable,
                unavailableMessage: 'MIO 控制功能即将开放',
                showSettings: false,
                showStrength: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MIO 控制功能即将开放'), findsOneWidget);
      expect(find.byType(PageView), findsNothing);
      expect(
        find.bySemanticsIdentifier('controller.motor-card.mio-vibration'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'controller.motor-waveform-card.ready-forwards-waveform-selection',
    (tester) async {
      final selections = <(int, int)>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerMotorWaveformCard(
                cardId: 'mio-vibration',
                title: 'MIO 震动',
                headerIconAsset: ControllerAssets.vibratingTag,
                waveformIconAsset: ControllerAssets.vibratingItemTag,
                waveformPages: const [
                  [ControllerWaveformItemData(name: 'MIO 波形')],
                ],
                selectedPageIndex: 0,
                selectedItemIndex: 0,
                showStrength: false,
                showSettings: false,
                onWaveformSelected:
                    (page, item) => selections.add((page, item)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('MIO 波形'));
      expect(selections, [(0, 0)]);
      expect(
        find.bySemanticsIdentifier(
          'controller.waveform.mio-vibration.item.0.0',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'controller.motor-waveform-card.disabled-prevents-strength-change',
    (tester) async {
      final changedValues = <int>[];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ControllerMotorWaveformCard(
                cardId: 'mio-vibration',
                title: 'MIO 震动',
                headerIconAsset: ControllerAssets.vibratingTag,
                waveformIconAsset: ControllerAssets.vibratingItemTag,
                visualState: ControllerMotorWaveformCardVisualState.disabled,
                unavailableMessage: '设备未连接',
                strengthIndex: 1,
                onStrengthChanged: changedValues.add,
                showSettings: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final slider = find.bySemanticsLabel('强度');
      expect(
        tester.getSemantics(slider).flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      await tester.tap(slider);
      await tester.pump();
      expect(changedValues, isEmpty);
    },
  );

  testWidgets(
    'controller.motor-waveform-card.disabled-prevents-settings-navigation',
    (tester) async {
      var settingsTapCount = 0;
      await _pumpCard(
        tester,
        isSettingsEnabled: false,
        onSettingsTap: () => settingsTapCount++,
      );

      final settings = find.bySemanticsIdentifier(
        'controller.motor-card.one-swing.settings',
      );
      expect(settings, findsOneWidget);
      expect(
        tester.getSemantics(settings).flagsCollection.isEnabled,
        Tristate.isFalse,
      );

      await tester.tap(settings);
      await tester.pump();
      expect(settingsTapCount, 0);
    },
  );

  testWidgets(
    'controller.motor-waveform-card.parent-selection-updates-visible-page',
    (tester) async {
      const pages = [
        [ControllerWaveformItemData(name: '第 1 页波形')],
        [ControllerWaveformItemData(name: '第 2 页波形')],
      ];
      await _pumpCard(tester, waveformPages: pages);
      expect(find.text('第 1 页波形'), findsOneWidget);
      expect(find.text('第 2 页波形'), findsNothing);

      await _pumpCard(tester, waveformPages: pages, selectedPageIndex: 1);
      await tester.pumpAndSettle();

      expect(find.text('第 1 页波形'), findsNothing);
      expect(find.text('第 2 页波形'), findsOneWidget);
      expect(
        _isSelected(tester, 'controller.waveform.one-swing.page.1'),
        isTrue,
      );
    },
  );
}

const _channels = ['swing', 'vibration'];

Future<void> _pumpCard(
  WidgetTester tester, {
  String title = '摇摆设置',
  List<List<ControllerWaveformItemData>> waveformPages = const [
    [ControllerWaveformItemData(name: '当前波形')],
  ],
  int selectedPageIndex = 0,
  int selectedItemIndex = 0,
  bool isStrengthEnabled = true,
  bool isSettingsEnabled = true,
  String? strengthSemanticHint,
  ValueChanged<int>? onStrengthChanged,
  void Function(int pageIndex, int itemIndex)? onWaveformSelected,
  VoidCallback? onSettingsTap,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ControllerMotorWaveformCard(
            cardId: title.contains('震动') ? 'one-vibration' : 'one-swing',
            title: title,
            headerIconAsset: ControllerAssets.swingTag,
            waveformIconAsset: ControllerAssets.swingItemTag,
            waveformPages: waveformPages,
            selectedPageIndex: selectedPageIndex,
            selectedItemIndex: selectedItemIndex,
            strengthIndex: 0,
            isSettingsEnabled: isSettingsEnabled,
            isStrengthEnabled: isStrengthEnabled,
            strengthSemanticHint: strengthSemanticHint,
            strengthSemanticLabel: title.contains('震动') ? '震动强度' : '摇摆强度',
            onWaveformSelected: onWaveformSelected ?? (pageIndex, itemIndex) {},
            onStrengthChanged: onStrengthChanged ?? (_) {},
            onSettingsTap: onSettingsTap ?? () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _isSelected(WidgetTester tester, String identifier) =>
    tester
        .getSemantics(find.bySemanticsIdentifier(identifier))
        .flagsCollection
        .isSelected ==
    Tristate.isTrue;
