import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/theme/app_colors.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/appearance_scope.dart';
import 'package:omao_app/core/theme/appearance/controller_appearance_tokens.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:omao_app/features/controller/presentation/widgets/edit_waveforms_preset_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const official = Waveform(
    id: 1,
    waveformKey: 'official:vibration:remote',
    name: '远程官方波形',
    channel: WaveformChannel.vibration,
    kind: WaveformKind.official,
    officialKey: 'remote.vibration',
    isBuiltIn: true,
    keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
  );
  const custom = Waveform(
    id: 2,
    waveformKey: 'custom:vibration:mine',
    name: '我的自定义波形',
    channel: WaveformChannel.vibration,
    kind: WaveformKind.custom,
    isBuiltIn: false,
    keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('controller.waveform.catalog.separates-official-and-custom', (
    tester,
  ) async {
    await _pumpConfigurationScreen(
      tester,
      waveforms: const [official, custom],
      slots: const [],
    );

    expect(find.text('官方预设'), findsOneWidget);
    expect(find.text('远程官方波形'), findsOneWidget);
    expect(find.text('自定义预设'), findsOneWidget);
    expect(find.text('我的自定义波形'), findsOneWidget);
  });

  testWidgets('controller.waveform.official.edit-is-unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        officialPresets: const [official],
        customPresets: const [],
        configuredIds: const {},
      ),
    );

    expect(find.bySemanticsLabel('编辑预设远程官方波形'), findsNothing);
  });

  testWidgets('controller.waveform.official.delete-is-unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        officialPresets: const [official],
        customPresets: const [],
        configuredIds: const {},
      ),
    );

    expect(find.bySemanticsLabel('删除波形'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            (widget.properties.label ?? '').startsWith('删除'),
      ),
      findsNothing,
    );
  });

  testWidgets('controller.waveform.custom.edit-is-available', (tester) async {
    var editCount = 0;
    await tester.pumpWidget(
      _panel(
        officialPresets: const [],
        customPresets: const [custom],
        configuredIds: const {},
        onEdit: (_) => editCount++,
      ),
    );

    final edit = find.bySemanticsLabel('编辑预设我的自定义波形');
    expect(_isSemanticsEnabled(tester, edit), isTrue);
    await tester.tap(edit);
    expect(editCount, 1);
  });

  testWidgets('controller.waveform.catalog.respects-channel', (tester) async {
    const swingCustom = Waveform(
      id: 3,
      waveformKey: 'custom:swing:mine',
      name: '摇摆自定义波形',
      channel: WaveformChannel.swing,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
    );
    await _pumpConfigurationScreen(
      tester,
      waveforms: const [custom, swingCustom],
      slots: const [],
    );

    expect(find.text('我的自定义波形'), findsOneWidget);
    expect(find.text('摇摆自定义波形'), findsNothing);

    await tester.tap(find.bySemanticsLabel('摇摆波形'));
    await tester.pumpAndSettle();
    expect(find.text('我的自定义波形'), findsNothing);
    expect(find.text('摇摆自定义波形'), findsOneWidget);
  });

  testWidgets('controller.waveform.custom.configured.edit-remains-active', (
    tester,
  ) async {
    var editCount = 0;
    await tester.pumpWidget(
      _panel(
        officialPresets: const [],
        customPresets: const [custom],
        configuredIds: {custom.id},
        onEdit: (_) => editCount++,
      ),
    );

    final edit = find.bySemanticsLabel('编辑预设我的自定义波形');
    expect(edit, findsOneWidget);
    expect(_isSemanticsEnabled(tester, edit), isTrue);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName ==
                ControllerAssets.waveformEdit,
      ),
      findsOneWidget,
      reason: '已入选只应禁用添加，不应把自定义波形的编辑入口显示为灰色',
    );

    await tester.tap(edit);
    expect(editCount, 1);
  });

  testWidgets('controller.waveform.configured.cannot-add-again', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        officialPresets: const [official],
        customPresets: const [custom],
        configuredIds: {official.id, custom.id},
      ),
    );

    expect(find.bySemanticsLabel('添加预设远程官方波形'), findsNothing);
    expect(find.bySemanticsLabel('添加预设我的自定义波形'), findsNothing);
  });

  testWidgets('controller.waveform.cannot-add.styles-all-presets-gray', (
    tester,
  ) async {
    await tester.pumpWidget(
      _panel(
        officialPresets: const [official],
        customPresets: const [custom],
        configuredIds: {official.id, custom.id},
      ),
    );

    final disabledTextColor = AppColors.textHint.withValues(alpha: 0.55);
    for (final name in ['远程官方波形', '我的自定义波形']) {
      final text = find.text(name);
      expect(text, findsOneWidget);
      expect(tester.widget<Text>(text).style?.color, disabledTextColor);

      final chip =
          find.ancestor(of: text, matching: find.byType(Container)).first;
      final decoration =
          tester.widget<Container>(chip).decoration! as BoxDecoration;
      final border = decoration.border! as Border;
      expect(border.top.color, const Color(0xFFD1D1D6));
    }
  });

  testWidgets('controller.waveform.config-page-full.disables-candidates', (
    tester,
  ) async {
    final waveforms = [
      _waveform(10),
      _waveform(11),
      _waveform(12),
      _waveform(13),
      custom,
    ];
    await _pumpConfigurationScreen(
      tester,
      waveforms: waveforms,
      slots: [
        for (var index = 0; index < 4; index++)
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: index,
            waveformId: 10 + index,
          ),
      ],
    );

    final add = find.bySemanticsLabel('添加预设我的自定义波形');
    expect(add, findsOneWidget);
    expect(_isSemanticsEnabled(tester, add), isFalse);
  });

  testWidgets(
    'controller.waveform.official.config-page-full.disables-candidate-gray',
    (tester) async {
      final waveforms = [
        _waveform(10),
        _waveform(11),
        _waveform(12),
        _waveform(13),
        official,
      ];
      await _pumpConfigurationScreen(
        tester,
        waveforms: waveforms,
        slots: [
          for (var index = 0; index < 4; index++)
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: index,
              waveformId: 10 + index,
            ),
        ],
      );

      final add = find.bySemanticsLabel('添加预设远程官方波形');
      expect(add, findsOneWidget);
      expect(_isSemanticsEnabled(tester, add), isFalse);
      _expectDisabledPresetStyle(tester, '远程官方波形');
    },
  );

  testWidgets('controller.waveform.config-channel-full.disables-candidates', (
    tester,
  ) async {
    final waveforms = [for (var id = 10; id < 22; id++) _waveform(id), custom];
    await _pumpConfigurationScreen(
      tester,
      waveforms: waveforms,
      slots: [
        for (var page = 0; page < 3; page++)
          for (var index = 0; index < 4; index++)
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: page,
              index: index,
              waveformId: 10 + page * 4 + index,
            ),
      ],
    );

    final add = find.bySemanticsLabel('添加预设我的自定义波形');
    expect(add, findsOneWidget);
    expect(_isSemanticsEnabled(tester, add), isFalse);
  });

  testWidgets(
    'controller.waveform.official.config-channel-full.disables-candidate-gray',
    (tester) async {
      final waveforms = [
        for (var id = 10; id < 22; id++) _waveform(id),
        official,
      ];
      await _pumpConfigurationScreen(
        tester,
        waveforms: waveforms,
        slots: [
          for (var page = 0; page < 3; page++)
            for (var index = 0; index < 4; index++)
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: page,
                index: index,
                waveformId: 10 + page * 4 + index,
              ),
        ],
      );

      final add = find.bySemanticsLabel('添加预设远程官方波形');
      expect(add, findsOneWidget);
      expect(_isSemanticsEnabled(tester, add), isFalse);
      _expectDisabledPresetStyle(tester, '远程官方波形');
    },
  );

  testWidgets('controller.waveform.config-page-switch.refreshes-candidates', (
    tester,
  ) async {
    final waveforms = [
      _waveform(10),
      _waveform(11),
      _waveform(12),
      _waveform(13),
      _waveform(14),
      _waveform(15),
      _waveform(16),
      custom,
    ];
    await _pumpConfigurationScreen(
      tester,
      waveforms: waveforms,
      slots: [
        for (var index = 0; index < 4; index++)
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: index,
            waveformId: 10 + index,
          ),
        for (var index = 0; index < 3; index++)
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: index,
            waveformId: 14 + index,
          ),
      ],
    );

    final add = find.bySemanticsLabel('添加预设我的自定义波形');
    expect(_isSemanticsEnabled(tester, add), isFalse);

    await tester.tap(find.bySemanticsLabel('常用波形第2页'));
    await tester.pumpAndSettle();
    expect(_isSemanticsEnabled(tester, add), isTrue);
  });

  testWidgets(
    'controller.waveform.official.config-page-switch.refreshes-candidate',
    (tester) async {
      final waveforms = [
        _waveform(10),
        _waveform(11),
        _waveform(12),
        _waveform(13),
        _waveform(14),
        _waveform(15),
        _waveform(16),
        official,
      ];
      await _pumpConfigurationScreen(
        tester,
        waveforms: waveforms,
        slots: [
          for (var index = 0; index < 4; index++)
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 0,
              index: index,
              waveformId: 10 + index,
            ),
          for (var index = 0; index < 3; index++)
            FavoriteSlot(
              channel: WaveformChannel.vibration,
              page: 1,
              index: index,
              waveformId: 14 + index,
            ),
        ],
      );

      final add = find.bySemanticsLabel('添加预设远程官方波形');
      expect(_isSemanticsEnabled(tester, add), isFalse);
      _expectDisabledPresetStyle(tester, '远程官方波形');

      await tester.tap(find.bySemanticsLabel('常用波形第2页'));
      await tester.pumpAndSettle();
      expect(_isSemanticsEnabled(tester, add), isTrue);
    },
  );
}

Waveform _waveform(int id) => Waveform(
  id: id,
  waveformKey: 'custom:vibration:$id',
  name: '常用$id',
  channel: WaveformChannel.vibration,
  kind: WaveformKind.custom,
  isBuiltIn: false,
  keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
);

Widget _panel({
  required List<Waveform> officialPresets,
  required List<Waveform> customPresets,
  required Set<int> configuredIds,
  ValueChanged<Waveform>? onEdit,
}) {
  return MaterialApp(
    home: AppearanceScope.controller(
      mode: AppAppearanceMode.light,
      tokens: ControllerAppearanceTokens.light,
      child: Scaffold(
        body: EditWaveformsPresetPanel(
          officialPresets: officialPresets,
          customPresets: customPresets,
          configuredWaveformIds: configuredIds,
          onOfficialPresetTap: (_) {},
          onCustomPresetAddTap: (_) {},
          onCustomPresetTap: onEdit ?? (_) {},
          onCreateTap: () {},
        ),
      ),
    ),
  );
}

Future<void> _pumpConfigurationScreen(
  WidgetTester tester, {
  required List<Waveform> waveforms,
  required List<FavoriteSlot> slots,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        waveformsProvider.overrideWith((ref) async => waveforms),
        favoriteSlotsProvider.overrideWith((ref) async => slots),
      ],
      child: const MaterialApp(
        home: EditWaveformsMainScreen(
          initialChannel: WaveformChannel.vibration,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool _isSemanticsEnabled(WidgetTester tester, Finder finder) {
  return tester.widget<Semantics>(finder).properties.enabled ?? false;
}

void _expectDisabledPresetStyle(WidgetTester tester, String name) {
  final text = find.text(name);
  expect(text, findsOneWidget);
  expect(
    tester.widget<Text>(text).style?.color,
    AppColors.textHint.withValues(alpha: 0.55),
  );
  final chip = find.ancestor(of: text, matching: find.byType(Container)).first;
  final decoration =
      tester.widget<Container>(chip).decoration! as BoxDecoration;
  final border = decoration.border! as Border;
  expect(border.top.color, const Color(0xFFD1D1D6));
}
