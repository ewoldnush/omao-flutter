import 'dart:ui' show Tristate;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/presentation/screens/edit_waveforms_main_screen.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:omao_app/features/controller/presentation/controllers/favorite_slot_configuration_editor.dart';
import 'package:omao_app/features/controller/presentation/models/controller_editor_route_context.dart';
import 'package:omao_app/core/router/route_names.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_app_harness.dart';
import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

var _configurationFallbackSequence = 0;

void main() {
  testWidgets(
    'controller.mio-editor.open.shows-selected-suction-tab',
    (tester) async {
      const waveform = Waveform(
        id: 801,
        waveformKey: 'mio:custom:801',
        name: 'MIO 吮吸波形',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      const slot = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: 801,
      );
      final harness = TestAppHarness(
        overrides: [
          waveformsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => const [waveform]),
          favoriteSlotsForScopeProvider(
            ConfigurationScope.omaoMio,
          ).overrideWith((ref) async => const [slot]),
        ],
      );
      addTearDown(() => harness.dispose(tester));
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          harness.material(
            home: const EditWaveformsMainScreen(
              initialChannel: WaveformChannel.vibration,
              routeContext: ControllerEditorRouteContext(
                logicalDeviceId: 'mio',
                scope: ConfigurationScope.omaoMio,
                channel: WaveformChannel.vibration,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('吮吸'), findsOneWidget);
        final tab = find.bySemanticsIdentifier(
          'controller.waveform.editor.channel',
        );
        expect(tab, findsOneWidget);
        expect(
          tester.getSemantics(tab).flagsCollection.isSelected,
          Tristate.isTrue,
        );
        expect(find.text('摇摆波形'), findsNothing);
        expect(find.text('震动波形'), findsNothing);
        expect(
          find.descendant(
            of: tab,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Image &&
                  widget.image ==
                      const AssetImage(ControllerAssets.vibratingTag),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tab,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material && widget.color == ControllerAssets.accent,
            ),
          ),
          findsOneWidget,
        );
        expect(tester.widget<Text>(find.text('吮吸')).style?.fontSize, 16);
        expect(find.text('MIO 吮吸波形'), findsNWidgets(2));
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final channel in WaveformChannel.values) {
    testWidgets(
      'controller.favorite-slot.save-persists-config-changes.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final first = await harness.saveCustom('原常用', channel);
        final second = await harness.saveCustom('新增常用', channel);
        const originalSlot = FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 1,
        );
        final initialSlot = originalSlot.copyWith(waveformId: first.id);
        final channelInitialSlot = initialSlot.copyWith(channel: channel);
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          channelInitialSlot,
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, second],
          slots: [channelInitialSlot],
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        await tester.tap(find.bySemanticsLabel('常用波形第2页'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('添加预设${second.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          channelInitialSlot,
          FavoriteSlot(
            channel: channel,
            page: 1,
            index: 0,
            waveformId: second.id,
          ),
        ]);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.favorite-slot.cancel-keeps-original-config.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final first = await harness.saveCustom('原常用', channel);
        final second = await harness.saveCustom('取消新增', channel);
        final initialSlot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: first.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          initialSlot,
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, second],
          slots: [initialSlot],
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        await tester.tap(find.bySemanticsLabel('常用波形第2页'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('添加预设${second.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('取消'));
        await tester.pump();

        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          initialSlot,
        ]);
      },
    );

    testWidgets(
      'controller.favorite-slot.save-keeps-local-config-when-upload-fails.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final first = await harness.saveCustom('原常用', channel);
        final second = await harness.saveCustom('离线新增', channel);
        final initialSlot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: first.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          initialSlot,
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, second],
          slots: [initialSlot],
          apiClient: _FailingApiClient(),
          initialChannel: channel,
        );
        await tester.tap(find.bySemanticsLabel('常用波形第2页'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('添加预设${second.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          initialSlot,
          FavoriteSlot(
            channel: channel,
            page: 1,
            index: 0,
            waveformId: second.id,
          ),
        ]);
        final queued = await harness.repository.getPendingLocalUpload(channel);
        expect(queued, isNotNull);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.favorite-slot.remove-save-reopen-compacts-page.${channel.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final harness = await _createHarness();
        final first = await harness.saveCustom('常用甲', channel);
        final removed = await harness.saveCustom('常用乙', channel);
        final third = await harness.saveCustom('常用丙', channel);
        final initialSlots = [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: first.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 1,
            waveformId: removed.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 2,
            waveformId: third.id,
          ),
        ];
        await harness.repository.replaceFavoriteSlotsForChannel(
          channel,
          initialSlots,
        );
        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, removed, third],
          slots: initialSlots,
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        final remove = find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.identifier ==
                  'controller.waveform.common.remove.${removed.id}',
        );
        expect(remove, findsOneWidget);
        await tester.tap(remove);
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));

        final savedSlots = await harness.repository.getFavoriteSlotsByChannel(
          channel,
        );
        expect(savedSlots, [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: first.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 1,
            waveformId: third.id,
          ),
        ]);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [first, removed, third],
          slots: savedSlots,
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
        );
        expect(find.text(first.name), findsWidgets);
        expect(find.text(third.name), findsWidgets);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.waveform.playing.cannot-remove-from-favorites.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final playing = await harness.saveCustom('播放中', channel);
        final other = await harness.saveCustom('保留项', channel);
        final initialSlots = [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: playing.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 1,
            waveformId: other.id,
          ),
        ];
        await harness.repository.replaceFavoriteSlotsForChannel(
          channel,
          initialSlots,
        );
        final playbackRegistry = _registerPlayingWaveform(channel, playing);
        addTearDown(playbackRegistry.dispose);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [playing, other],
          slots: initialSlots,
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
          playbackRegistry: playbackRegistry,
        );

        final remove = find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.identifier ==
                  'controller.waveform.common.remove.${playing.id}',
        );
        expect(remove, findsOneWidget);
        await tester.tap(remove);
        await tester.pump();

        expect(find.text('当前播放的波形不能从常用配置中移除，请先停止后再操作'), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          await harness.repository.getFavoriteSlotsByChannel(channel),
          initialSlots,
        );
        expect(await harness.repository.getPendingLocalUpload(channel), isNull);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.waveform.playing.save-blocks-removal-registered-after-draft.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final playing = await harness.saveCustom('保存前播放中', channel);
        final other = await harness.saveCustom('保留项', channel);
        final initialSlots = [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: playing.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 1,
            waveformId: other.id,
          ),
        ];
        final playbackRegistry = WaveformPlaybackRegistry();
        addTearDown(playbackRegistry.dispose);
        await harness.repository.replaceFavoriteSlotsForChannel(
          channel,
          initialSlots,
        );
        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [playing, other],
          slots: initialSlots,
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
          playbackRegistry: playbackRegistry,
        );

        await tester.tap(
          find.bySemanticsIdentifier(
            'controller.waveform.common.remove.${playing.id}',
          ),
        );
        await tester.pump();

        expect(
          playbackRegistry.tryRegister(
            WaveformPlaybackActivity(
              source: WaveformPlaybackSource.controllerPreset,
              channel: channel,
              identity: WaveformPlaybackIdentity(
                waveformId: playing.id,
                waveformKey: playing.waveformKey,
              ),
              outputActive: true,
              intensity: 66,
            ),
          ),
          isTrue,
        );
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('当前播放的波形不能从常用配置中移除，请先停止后再操作'), findsOneWidget);
        expect(
          await harness.repository.getFavoriteSlotsByChannel(channel),
          initialSlots,
        );
        expect(await harness.repository.getPendingLocalUpload(channel), isNull);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.waveform.playing.other-waveform-does-not-lock-removal.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final playing = await harness.saveCustom('播放中', channel);
        final removable = await harness.saveCustom('可移除项', channel);
        final initialSlots = [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: playing.id,
          ),
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 1,
            waveformId: removable.id,
          ),
        ];
        await harness.repository.replaceFavoriteSlotsForChannel(
          channel,
          initialSlots,
        );
        final playbackRegistry = _registerPlayingWaveform(channel, playing);
        addTearDown(playbackRegistry.dispose);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [playing, removable],
          slots: initialSlots,
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
          playbackRegistry: playbackRegistry,
        );

        final remove = find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.identifier ==
                  'controller.waveform.common.remove.${removable.id}',
        );
        expect(remove, findsOneWidget);
        await tester.tap(remove);
        await tester.pump();

        expect(find.text('当前波形正在播放，请先停止后再操作'), findsNothing);
        await tester.tap(find.bySemanticsLabel('保存'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          FavoriteSlot(
            channel: channel,
            page: 0,
            index: 0,
            waveformId: playing.id,
          ),
        ]);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.waveform.playing.cannot-open-editor.${channel.name}',
      (tester) async {
        final harness = await _createHarness();
        final playing = await harness.saveCustom('播放中', channel);
        final slot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: playing.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          slot,
        ]);
        final playbackRegistry = _registerPlayingWaveform(channel, playing);
        addTearDown(playbackRegistry.dispose);

        await _pumpConfiguration(
          tester,
          repository: harness.repository,
          waveforms: [playing],
          slots: [slot],
          apiClient: _SuccessfulApiClient(),
          initialChannel: channel,
          playbackRegistry: playbackRegistry,
        );

        await tester.tap(find.bySemanticsLabel('编辑预设${playing.name}'));
        await tester.pump();

        expect(find.text('当前波形正在播放，请先停止后再操作'), findsOneWidget);
        expect(find.byType(NewWaveformScreen), findsNothing);
        await tester.pump(const Duration(seconds: 2));
      },
    );

    testWidgets(
      'controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.${channel.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final harness = await _createHarness();
        final configured = await harness.saveCustom('原常用', channel);
        final editable = await harness.saveCustom('待编辑', channel);
        final initialSlot = FavoriteSlot(
          channel: channel,
          page: 0,
          index: 0,
          waveformId: configured.id,
        );
        await harness.repository.replaceFavoriteSlotsForChannel(channel, [
          initialSlot,
        ]);
        final router = _configurationRouter(channel);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              controllerRepositoryProvider.overrideWithValue(
                harness.repository,
              ),
              waveformsProvider.overrideWith(
                (ref) async => [configured, editable],
              ),
              favoriteSlotsProvider.overrideWith((ref) async => [initialSlot]),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('添加预设${editable.name}'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('编辑预设${editable.name}'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('清除名称'));
        await tester.enterText(find.byType(TextField), '已编辑');
        await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('新建波形'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '新建项');
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('确定'));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
        await tester.pumpAndSettle();

        await tester.tap(find.bySemanticsLabel('取消'));
        await tester.pump();

        final stored = await harness.repository.getWaveformsByChannel(channel);
        expect(
          stored.map((waveform) => waveform.name),
          containsAll(['已编辑', '新建项']),
        );
        expect(await harness.repository.getFavoriteSlotsByChannel(channel), [
          initialSlot,
        ]);
      },
    );
  }

  testWidgets('controller.waveform.custom.displays-as-custom', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const custom = Waveform(
      id: 91,
      waveformKey: 'custom:91',
      name: '雨夜脉冲',
      channel: WaveformChannel.vibration,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
    );
    const official = Waveform(
      id: 92,
      waveformKey: 'official:vibration:92',
      name: '官方波形',
      channel: WaveformChannel.vibration,
      kind: WaveformKind.official,
      officialKey: 'official.vibration.92',
      isBuiltIn: true,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          waveformsProvider.overrideWith((ref) async => [custom, official]),
          favoriteSlotsProvider.overrideWith(
            (ref) async => const [
              FavoriteSlot(
                channel: WaveformChannel.vibration,
                page: 0,
                index: 0,
                waveformId: 91,
              ),
            ],
          ),
        ],
        child: const MaterialApp(
          home: EditWaveformsMainScreen(
            initialChannel: WaveformChannel.vibration,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('自定义预设'), findsOneWidget);
    // 一处在已配置的常用槽位，另一处在“自定义预设”列表。
    expect(find.text('雨夜脉冲'), findsNWidgets(2));
    expect(find.text('官方波形'), findsOneWidget);
  });

  testWidgets(
    'controller.favorite-slot-editor.page-removal-rejection-keeps-draft-and-storage',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final harness = await _createHarness();
      final waveform = await harness.saveCustom(
        '唯一常用波形',
        WaveformChannel.vibration,
      );
      final slot = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: waveform.id,
      );
      await harness.repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.vibration,
        [slot],
      );

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [waveform],
        slots: [slot],
        apiClient: _SuccessfulApiClient(),
        initialChannel: WaveformChannel.vibration,
      );
      await tester.tap(
        find.bySemanticsIdentifier(
          'controller.waveform.common.remove.${waveform.id}',
        ),
      );
      await tester.pump();

      expect(find.text('至少添加1个波形预设'), findsOneWidget);
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        [slot],
      );

      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        [slot],
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot-editor.page-entry.excludes-content-invalid-candidate',
    (tester) async {
      const valid = Waveform(
        id: 101,
        waveformKey: 'custom:101',
        name: '可用波形',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      const invalid = Waveform(
        id: 102,
        waveformKey: 'custom:102',
        name: '异常波形',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            waveformsProvider.overrideWith((ref) async => [valid, invalid]),
            favoriteSlotsProvider.overrideWith(
              (ref) async => const [
                FavoriteSlot(
                  channel: WaveformChannel.vibration,
                  page: 0,
                  index: 0,
                  waveformId: 101,
                ),
              ],
            ),
          ],
          child: const MaterialApp(
            home: EditWaveformsMainScreen(
              initialChannel: WaveformChannel.vibration,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('可用波形'), findsNWidgets(2));
      expect(find.text('异常波形'), findsNothing);
    },
  );

  testWidgets(
    'controller.favorite-slot-editor.empty-channel-add-repairs-draft-and-saves-complete-request',
    (tester) async {
      final harness = await _createHarness();
      final swing = await harness.saveCustom('摇摆常用', WaveformChannel.swing);
      final vibration = await harness.saveCustom(
        '震动待添加',
        WaveformChannel.vibration,
      );
      final swingSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: swing.id,
      );
      await harness.repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.swing,
        [swingSlot],
      );

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [swing, vibration],
        slots: [swingSlot],
        apiClient: _SuccessfulApiClient(),
        initialChannel: WaveformChannel.swing,
        ensureEveryChannelConfigured: false,
      );

      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform.channel.vibration'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('常用波形第3页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加预设${vibration.name}'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        [swingSlot],
      );
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        [
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 2,
            index: 0,
            waveformId: vibration.id,
          ),
        ],
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot-editor.unresolved-channel-save-keeps-draft-and-does-not-commit',
    (tester) async {
      final harness = await _createHarness();
      final swing = await harness.saveCustom('仅摇摆常用', WaveformChannel.swing);
      final swingDraft = await harness.saveCustom(
        '摇摆未保存修改',
        WaveformChannel.swing,
      );
      final swingSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: swing.id,
      );
      await harness.repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.swing,
        [swingSlot],
      );

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [swing, swingDraft],
        slots: [swingSlot],
        apiClient: _SuccessfulApiClient(),
        initialChannel: WaveformChannel.swing,
        ensureEveryChannelConfigured: false,
      );

      await tester.tap(find.bySemanticsLabel('常用波形第2页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加预设${swingDraft.name}'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump();

      expect(find.text('请至少添加一个可用波形后再保存'), findsOneWidget);
      expect(find.byType(EditWaveformsMainScreen), findsOneWidget);
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        [swingSlot],
      );
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        isEmpty,
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot.save-both-channels.enqueues-and-uploads-each-latest-snapshot',
    (tester) async {
      final harness = await _createHarness();
      final apiClient = _RecordingPartialFailureApiClient();
      final swingOriginal = await harness.saveCustom(
        '摇摆原常用',
        WaveformChannel.swing,
      );
      final swingAdded = await harness.saveCustom(
        '摇摆新增常用',
        WaveformChannel.swing,
      );
      final vibrationOriginal = await harness.saveCustom(
        '震动原常用',
        WaveformChannel.vibration,
      );
      final vibrationAdded = await harness.saveCustom(
        '震动新增常用',
        WaveformChannel.vibration,
      );
      final swingInitial = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: swingOriginal.id,
      );
      final vibrationInitial = FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: vibrationOriginal.id,
      );
      await harness.repository.replaceFavoriteSlotsForChannels({
        WaveformChannel.swing: [swingInitial],
        WaveformChannel.vibration: [vibrationInitial],
      });

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [
          swingOriginal,
          swingAdded,
          vibrationOriginal,
          vibrationAdded,
        ],
        slots: [swingInitial, vibrationInitial],
        apiClient: apiClient,
        initialChannel: WaveformChannel.swing,
      );
      await tester.tap(find.bySemanticsLabel('常用波形第2页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加预设${swingAdded.name}'));
      await tester.pump();

      await tester.tap(
        find.bySemanticsIdentifier('controller.waveform.channel.vibration'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('常用波形第2页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加预设${vibrationAdded.name}'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        [
          swingInitial,
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 1,
            index: 0,
            waveformId: swingAdded.id,
          ),
        ],
      );
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        [
          vibrationInitial,
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 1,
            index: 0,
            waveformId: vibrationAdded.id,
          ),
        ],
      );
      expect(
        apiClient.postPaths,
        containsAll([ApiEndpoints.saveSwing, ApiEndpoints.saveVibration]),
      );
      expect(
        apiClient.payloadFor(ApiEndpoints.saveSwing).toString(),
        contains(swingAdded.name),
      );
      expect(
        apiClient.payloadFor(ApiEndpoints.saveVibration).toString(),
        contains(vibrationAdded.name),
      );
      expect(
        await harness.repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
      );
      expect(
        await harness.repository.getPendingLocalUpload(
          WaveformChannel.vibration,
        ),
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot.save-unchanged.does-not-upload-or-requeue',
    (tester) async {
      final harness = await _createHarness();
      final apiClient = _RecordingPartialFailureApiClient();
      final waveform = await harness.saveCustom('未修改常用', WaveformChannel.swing);
      final initialSlot = FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveform.id,
      );
      await harness.repository.replaceFavoriteSlotsForChannel(
        WaveformChannel.swing,
        [initialSlot],
      );

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [waveform],
        slots: [initialSlot],
        apiClient: apiClient,
        initialChannel: WaveformChannel.swing,
      );
      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        [initialSlot],
      );
      expect(apiClient.postPaths, isEmpty);
      expect(
        await harness.repository.getPendingLocalUpload(WaveformChannel.swing),
        isNull,
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot.save-unchanged-bundled-official-layout-succeeds',
    (tester) async {
      final harness = await _createHarness();
      await harness.repository.initializeOfficialCatalog();
      final swingWaveforms = await harness.repository.getWaveformsByChannel(
        WaveformChannel.swing,
      );
      final vibrationWaveforms = await harness.repository.getWaveformsByChannel(
        WaveformChannel.vibration,
      );
      final swingSlots = await harness.repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      );
      final vibrationSlots = await harness.repository.getFavoriteSlotsByChannel(
        WaveformChannel.vibration,
      );

      await _pumpConfiguration(
        tester,
        repository: harness.repository,
        waveforms: [...swingWaveforms, ...vibrationWaveforms],
        slots: [...swingSlots, ...vibrationSlots],
        apiClient: _SuccessfulApiClient(),
        initialChannel: WaveformChannel.swing,
      );
      await tester.tap(find.bySemanticsLabel('保存'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('没有需要保存的修改'), findsOneWidget);
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.swing,
        ),
        swingSlots,
      );
      expect(
        await harness.repository.getFavoriteSlotsByChannel(
          WaveformChannel.vibration,
        ),
        vibrationSlots,
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.favorite-slot-editor.read-refresh.reseeds-clean-page-from-committed-data',
    (tester) async {
      final harness = await _createHarness();
      final original = await harness.saveCustom('原常用', WaveformChannel.swing);
      final replacement = await harness.saveCustom(
        '最新常用',
        WaveformChannel.swing,
      );
      await harness.repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: original.id,
            ),
          ]);
      final container = _liveReadContainer(harness.repository);
      addTearDown(container.dispose);

      await _pumpLiveReadConfiguration(tester, container);
      expect(find.text('原常用'), findsWidgets);

      await harness.repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: replacement.id,
            ),
          ]);
      container
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
      await tester.pumpAndSettle();

      final plan = container
          .read(favoriteSlotConfigurationEditorProvider)
          .planFor(WaveformChannel.swing);
      expect(plan?.slots.single.waveformId, replacement.id);
      expect(find.text('最新常用'), findsWidgets);
    },
  );

  testWidgets(
    'controller.favorite-slot-editor.read-refresh.preserves-dirty-draft-and-marks-lost-reference',
    (tester) async {
      final harness = await _createHarness();
      final original = await harness.saveCustom('原常用', WaveformChannel.swing);
      final draftOnly = await harness.saveCustom('草稿引用', WaveformChannel.swing);
      await harness.repository
          .replaceFavoriteSlotsForChannel(WaveformChannel.swing, [
            FavoriteSlot(
              channel: WaveformChannel.swing,
              page: 0,
              index: 0,
              waveformId: original.id,
            ),
          ]);
      final container = _liveReadContainer(harness.repository);
      addTearDown(container.dispose);

      await _pumpLiveReadConfiguration(tester, container);
      await tester.tap(find.bySemanticsLabel('常用波形第2页'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('添加预设草稿引用'));
      await tester.pumpAndSettle();

      expect(
        container
            .read(favoriteSlotConfigurationEditorProvider)
            .planFor(WaveformChannel.swing)
            ?.slots
            .map((slot) => slot.waveformId),
        contains(draftOnly.id),
      );

      await harness.repository.deleteWaveform(draftOnly.id);
      container
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
      await tester.pumpAndSettle();

      final state = container.read(favoriteSlotConfigurationEditorProvider);
      expect(state.isDirty, isTrue);
      expect(
        state
            .planFor(WaveformChannel.swing)
            ?.slots
            .map((slot) => slot.waveformId),
        contains(draftOnly.id),
      );
      expect(
        state.unavailableDraftWaveformIds[WaveformChannel.swing],
        contains(draftOnly.id),
      );
      expect(
        () =>
            container
                .read(favoriteSlotConfigurationEditorProvider.notifier)
                .buildCommitRequest(),
        throwsStateError,
      );
      expect(find.byType(EditWaveformsMainScreen), findsOneWidget);
    },
  );
}

class _ConfigurationHarness {
  _ConfigurationHarness(this.database, this.repository);

  final TestDatabase database;
  final ControllerRepositoryImpl repository;

  Future<Waveform> saveCustom(String name, WaveformChannel channel) async {
    final id = await repository.saveWaveform(
      Waveform(
        id: 0,
        name: name,
        channel: channel,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
      ),
    );
    return (await repository.getWaveformById(id))!;
  }
}

Future<_ConfigurationHarness> _createHarness() async {
  SharedPreferences.setMockInitialValues({});
  final resources = TestResources();
  final database = resources.own(
    TestDatabase(),
    (database) => database.close(),
  );
  addTearDown(resources.dispose);
  return _ConfigurationHarness(
    database,
    ControllerRepositoryImpl(database.controllerDaoFor(), database.db.userDao),
  );
}

Future<void> _pumpConfiguration(
  WidgetTester tester, {
  required ControllerRepositoryImpl repository,
  required List<Waveform> waveforms,
  required List<FavoriteSlot> slots,
  required ApiClient apiClient,
  required WaveformChannel initialChannel,
  WaveformPlaybackRegistry? playbackRegistry,
  bool ensureEveryChannelConfigured = true,
}) async {
  // Saving common waveforms schedules an authenticated configuration upload.
  // Keep the widget harness aligned with the production session precondition;
  // an anonymous lifecycle deliberately cancels the upload before it reaches
  // the API client.
  final lifecycle = SessionLifecycle()..beginSession('edit-waveforms-user');
  addTearDown(lifecycle.dispose);

  final seededWaveforms = List<Waveform>.of(waveforms);
  final seededSlots = List<FavoriteSlot>.of(slots);
  if (ensureEveryChannelConfigured) {
    for (final channel in WaveformChannel.values) {
      final hasHealthySlot = seededSlots.any(
        (slot) =>
            slot.channel == channel &&
            seededWaveforms.any(
              (waveform) =>
                  waveform.id == slot.waveformId && waveform.channel == channel,
            ),
      );
      if (hasHealthySlot) continue;

      final fallbackId = await repository.saveWaveform(
        Waveform(
          id: 0,
          name: '测试补齐-${channel.name}-${++_configurationFallbackSequence}',
          channel: channel,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );
      final fallbackSlot = FavoriteSlot(
        channel: channel,
        page: 0,
        index: 0,
        waveformId: fallbackId,
      );
      seededWaveforms.add((await repository.getWaveformById(fallbackId))!);
      seededSlots.add(fallbackSlot);
      await repository.replaceFavoriteSlotsForChannel(channel, [fallbackSlot]);
    }
  }

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        waveformsProvider.overrideWith((ref) async => seededWaveforms),
        favoriteSlotsProvider.overrideWith((ref) async => seededSlots),
        apiClientProvider.overrideWithValue(apiClient),
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        if (playbackRegistry != null)
          waveformPlaybackRegistryProvider.overrideWithValue(playbackRegistry),
      ],
      child: MaterialApp(
        home: EditWaveformsMainScreen(initialChannel: initialChannel),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer _liveReadContainer(ControllerRepositoryImpl repository) =>
    ProviderContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        controllerCatalogInitializationProvider.overrideWith(
          (ref) async => const ControllerCatalogInitializationSucceeded(
            authoritySource: OfficialCatalogAuthoritySource.bundled,
            authorityRevision: 1,
            authorityHash: 'test-authority',
            readRefreshRevision: 0,
          ),
        ),
      ],
    );

Future<void> _pumpLiveReadConfiguration(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: EditWaveformsMainScreen(initialChannel: WaveformChannel.swing),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

WaveformPlaybackRegistry _registerPlayingWaveform(
  WaveformChannel channel,
  Waveform waveform,
) {
  final registry = WaveformPlaybackRegistry();
  expect(
    registry.tryRegister(
      WaveformPlaybackActivity(
        source: WaveformPlaybackSource.controllerPreset,
        channel: channel,
        identity: WaveformPlaybackIdentity(
          waveformId: waveform.id,
          waveformKey: waveform.waveformKey,
        ),
        outputActive: true,
        intensity: 66,
      ),
    ),
    isTrue,
  );
  return registry;
}

GoRouter _configurationRouter(WaveformChannel initialChannel) => GoRouter(
  initialLocation: '/edit-waveforms',
  routes: [
    GoRoute(
      path: '/edit-waveforms',
      builder:
          (_, _) => EditWaveformsMainScreen(initialChannel: initialChannel),
    ),
    GoRoute(
      path: '/new-waveform',
      name: RouteNames.newWaveform,
      builder: (_, state) {
        final extra = state.extra! as Map<String, dynamic>;
        final existing = extra['existingWaveform'] as Waveform?;
        return NewWaveformScreen(
          initialName: extra['initialName'] as String,
          channel: WaveformChannel.values.byName(extra['channel'] as String),
          existingWaveform: existing,
        );
      },
    ),
  ],
);

class _SuccessfulApiClient extends ApiClient {
  _SuccessfulApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async => const {'code': 200};
}

class _RecordingPartialFailureApiClient extends ApiClient {
  _RecordingPartialFailureApiClient() : super(Dio());

  final Map<String, dynamic> _payloads = {};
  final List<String> postPaths = [];

  dynamic payloadFor(String path) => _payloads[path];

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    postPaths.add(path);
    _payloads[path] = data;
    return path == ApiEndpoints.saveVibration
        ? const {'code': 500}
        : const {'code': 200};
  }
}

class _FailingApiClient extends ApiClient {
  _FailingApiClient() : super(Dio());

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) => Future<Map<String, dynamic>>.error(StateError('network unavailable'));
}
