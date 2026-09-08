import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_setting_card.dart';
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
        tester.getSemantics(slider).hasFlag(SemanticsFlag.isEnabled),
        isFalse,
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
      tester.getSemantics(slider).hasFlag(SemanticsFlag.isEnabled),
      isFalse,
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
    expect(slider.hasFlag(SemanticsFlag.isEnabled), isFalse);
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
  String? strengthSemanticHint,
  ValueChanged<int>? onStrengthChanged,
  void Function(int pageIndex, int itemIndex)? onWaveformSelected,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ControllerSettingCard(
            title: title,
            headerIconAsset: ControllerAssets.swingTag,
            waveformIconAsset: ControllerAssets.swingItemTag,
            waveformPages: waveformPages,
            selectedPageIndex: selectedPageIndex,
            selectedItemIndex: selectedItemIndex,
            strengthIndex: 0,
            isStrengthEnabled: isStrengthEnabled,
            strengthSemanticHint: strengthSemanticHint,
            onWaveformSelected: onWaveformSelected ?? (pageIndex, itemIndex) {},
            onStrengthChanged: onStrengthChanged ?? (_) {},
            onSettingsTap: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
