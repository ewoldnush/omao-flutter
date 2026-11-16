import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/theme/app_colors.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/api_endpoints.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/controller/presentation/controllers/custom_waveform_editor.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  testWidgets('controller.waveform.editor.boundary-pages.disable-navigation', (
    tester,
  ) async {
    await _pumpEditor(tester);

    final previous = find.bySemanticsLabel('上一段波形');
    expect(_isSemanticsEnabled(tester, previous), isFalse);
    expect(
      _iconColor(tester, previous, Icons.chevron_left_rounded),
      const Color(0xFFD1CFE3),
    );
    await tester.tap(previous);
    await tester.pump();
    expect(find.text('1s~8s'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    await _enableCurrentPage(tester);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    await _enableCurrentPage(tester);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();

    final next = find.bySemanticsLabel('下一段波形');
    expect(find.text('25s~32s'), findsOneWidget);
    expect(_isSemanticsEnabled(tester, next), isFalse);
    expect(
      _iconColor(tester, next, Icons.chevron_right_rounded),
      const Color(0xFFD1CFE3),
    );
    await tester.tap(next);
    await tester.pump();
    expect(find.text('25s~32s'), findsOneWidget);
  });

  testWidgets('controller.waveform.editor.next-requires-current-page-enabled', (
    tester,
  ) async {
    await _pumpEditor(tester);

    final next = find.bySemanticsLabel('下一段波形');
    expect(_isSemanticsEnabled(tester, next), isTrue);
    expect(
      _iconColor(tester, next, Icons.chevron_right_rounded),
      const Color(0xFF8B77C8),
    );
    await tester.tap(next);
    await tester.pump();
    expect(find.text('9s~16s'), findsOneWidget);

    expect(_isSemanticsEnabled(tester, next), isFalse);
    expect(
      _iconColor(tester, next, Icons.chevron_right_rounded),
      const Color(0xFFD1CFE3),
    );
    await tester.tap(next);
    await tester.pump();
    expect(find.text('9s~16s'), findsOneWidget);
  });

  testWidgets('controller.waveform.editor.disable-follows-page-enabled-state', (
    tester,
  ) async {
    await _pumpEditor(tester);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();

    final disable = find.bySemanticsLabel('停用本段波形');
    expect(_isSemanticsEnabled(tester, disable), isFalse);
    expect(
      _iconColor(tester, disable, Icons.remove_circle_outline_rounded),
      const Color(0xFFBFBFC7),
    );
    expect(_textColor(tester, '停用'), AppColors.textHint);

    await _enableCurrentPage(tester);
    expect(_isSemanticsEnabled(tester, disable), isTrue);
    expect(
      _iconColor(tester, disable, Icons.remove_circle_outline_rounded),
      const Color(0xFF8B77C8),
    );
    expect(_textColor(tester, '停用'), const Color(0xFF8B77C8));

    await tester.tap(disable);
    await tester.pump();
    expect(_isSemanticsEnabled(tester, disable), isFalse);
    expect(
      _iconColor(tester, disable, Icons.remove_circle_outline_rounded),
      const Color(0xFFBFBFC7),
    );
  });

  testWidgets('controller.waveform.editor.disabled-page-values-are-not-saved', (
    tester,
  ) async {
    final repository = await _pumpEditor(tester);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    await _enableCurrentPage(tester);
    await _setPointToMaximum(tester, second: 9);
    expect(_semanticsValue(tester, '第9秒强度'), '100');

    await tester.tap(find.bySemanticsLabel('停用本段波形'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
    await tester.pumpAndSettle();

    final saved =
        (await repository.getWaveformsByChannel(WaveformChannel.swing)).single;
    expect(saved.durationMs, 8000);
    expect(saved.keyframes, hasLength(8));
    expect(saved.keyframes.every((keyframe) => keyframe.timeMs < 8000), isTrue);
    expect(saved.keyframes.every((keyframe) => keyframe.value == 0), isTrue);
  });

  testWidgets('controller.waveform.editor.disabled-page-disables-reset', (
    tester,
  ) async {
    await _pumpEditor(tester);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    await _enableCurrentPage(tester);
    await _setPointToMaximum(tester, second: 9);
    await tester.tap(find.bySemanticsLabel('停用本段波形'));
    await tester.pump();

    final reset = find.bySemanticsLabel('重置本段波形');
    expect(_isSemanticsEnabled(tester, reset), isFalse);
    expect(
      _iconColor(tester, reset, Icons.restart_alt_rounded),
      const Color(0xFFBFBFC7),
    );
    expect(_textColor(tester, '重置'), AppColors.textHint);
    await tester.tap(reset);
    await tester.pump();
    expect(_semanticsValue(tester, '第9秒强度'), '100');
  });

  testWidgets('controller.waveform.editor.reset-clears-current-page-values', (
    tester,
  ) async {
    await _pumpEditor(tester);
    await _setPointToMaximum(tester, second: 1);
    await _setPointToMaximum(tester, second: 4);

    await tester.tap(find.bySemanticsLabel('重置本段波形'));
    await tester.pump();

    for (var second = 1; second <= 8; second++) {
      expect(_semanticsValue(tester, '第$second秒强度'), '0');
    }
  });

  testWidgets('controller.waveform.editor.reset-does-not-change-other-pages', (
    tester,
  ) async {
    await _pumpEditor(tester);
    await _setPointToMaximum(tester, second: 1);
    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    await _enableCurrentPage(tester);
    await _setPointToMaximum(tester, second: 9);

    await tester.tap(find.bySemanticsLabel('上一段波形'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('重置本段波形'));
    await tester.pump();
    expect(_semanticsValue(tester, '第1秒强度'), '0');

    await tester.tap(find.bySemanticsLabel('下一段波形'));
    await tester.pump();
    expect(_semanticsValue(tester, '第9秒强度'), '100');
  });

  testWidgets(
    'controller.waveform.custom.edit-restores-four-pages-and-preserves-timeline',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final expectedKeyframes = List.generate(
        32,
        (index) => WaveformKeyframe(timeMs: index * 1000, value: 20 + index),
      );
      final waveformId = await repository.saveWaveform(
        Waveform(
          id: 0,
          name: '完整四页',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          durationMs: 32000,
          keyframes: expectedKeyframes,
        ),
      );
      final existing = (await repository.getWaveformById(waveformId))!;

      await _pumpExistingEditor(
        tester,
        repository: repository,
        existing: existing,
      );
      expect(_semanticsValue(tester, '第1秒强度'), '20');
      await tester.tap(find.bySemanticsLabel('下一段波形'));
      await tester.pump();
      expect(_semanticsValue(tester, '第9秒强度'), '28');
      await tester.tap(find.bySemanticsLabel('下一段波形'));
      await tester.pump();
      expect(_semanticsValue(tester, '第17秒强度'), '36');
      await tester.tap(find.bySemanticsLabel('下一段波形'));
      await tester.pump();
      expect(_semanticsValue(tester, '第25秒强度'), '44');

      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pumpAndSettle();

      final saved = (await repository.getWaveformById(waveformId))!;
      expect(saved.durationMs, 32000);
      expect(saved.keyframes, expectedKeyframes);
    },
  );

  testWidgets(
    'controller.waveform.custom.duplicate-name-save-shows-feedback-and-does-not-save',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '重复名称',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final existingWaveforms = await repository.getWaveformsByChannel(
        WaveformChannel.swing,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => existingWaveforms),
          ],
          child: const MaterialApp(
            home: NewWaveformScreen(
              initialName: '待保存波形',
              channel: WaveformChannel.swing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('清除名称'));
      await tester.enterText(find.byType(TextField), '重复名称');
      await tester.pump();

      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pump();
      expect(find.text('名称已存在，请换一个名字'), findsOneWidget);
      expect(find.byType(NewWaveformScreen), findsOneWidget);
      expect(
        await repository.getWaveformsByChannel(WaveformChannel.swing),
        hasLength(1),
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.waveform.custom.vibration-create-ignores-swing-peers',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      const swingWaveform = Waveform(
        id: 0,
        name: '摇摆已有波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      );
      await repository.saveWaveform(swingWaveform);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => [swingWaveform]),
          ],
          child: const MaterialApp(
            home: NewWaveformScreen(
              initialName: '震动新波形',
              channel: WaveformChannel.vibration,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pumpAndSettle();

      expect(find.text('名称已存在，请换一个名字'), findsNothing);
      expect(
        await repository.getWaveformsByChannel(WaveformChannel.vibration),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'controller.waveform.custom.collection-error-is-not-reported-as-duplicate-name',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final vibrationCustoms = List.generate(
        18,
        (index) => Waveform(
          id: index + 1,
          waveformKey: 'custom:vibration-$index',
          name: '震动波形$index',
          channel: WaveformChannel.vibration,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => vibrationCustoms),
          ],
          child: const MaterialApp(
            home: NewWaveformScreen(
              initialName: '达到上限的新波形',
              channel: WaveformChannel.vibration,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pump();

      expect(find.text('波形配置无效，请检查后重试'), findsOneWidget);
      expect(find.text('名称已存在，请换一个名字'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('controller.waveform.custom.delete-cancel-keeps-persisted-data', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    addTearDown(resources.dispose);
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: '取消删除',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [
          WaveformKeyframe(timeMs: 0, value: 20),
          WaveformKeyframe(timeMs: 1000, value: 80),
        ],
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 1,
        index: 2,
        waveformId: waveformId,
      ),
    );
    final existing = (await repository.getWaveformById(waveformId))!;

    await _pumpExistingEditor(
      tester,
      repository: repository,
      existing: existing,
    );
    await tester.tap(find.bySemanticsLabel('删除波形', skipOffstage: false));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('取消'));
    await tester.pumpAndSettle();

    expect(find.byType(NewWaveformScreen), findsOneWidget);
    expect(await repository.getWaveformById(waveformId), existing);
    expect(
      await repository.getFavoriteSlotsByChannel(WaveformChannel.vibration),
      [
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 1,
          index: 2,
          waveformId: waveformId,
        ),
      ],
    );
  });

  testWidgets('controller.waveform.editor.all-pages-save-32-seconds', (
    tester,
  ) async {
    final repository = await _pumpEditor(tester);

    for (var page = 1; page < 4; page++) {
      await tester.tap(find.bySemanticsLabel('下一段波形'));
      await tester.pump();
      await _enableCurrentPage(tester);
    }
    expect(find.text('25s~32s'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
    await tester.pumpAndSettle();

    final saved =
        (await repository.getWaveformsByChannel(WaveformChannel.swing)).single;
    expect(saved.durationMs, 32000);
    expect(saved.keyframes, hasLength(32));
    expect(
      saved.keyframes.map((keyframe) => keyframe.timeMs),
      List.generate(32, (index) => index * 1000),
    );
  });

  testWidgets('controller.waveform.custom.delete-cleans-all-persisted-data', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    addTearDown(resources.dispose);
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    final waveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: '待完整删除',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [
          WaveformKeyframe(timeMs: 0, value: 20),
          WaveformKeyframe(timeMs: 1000, value: 80),
        ],
      ),
    );
    final replacementWaveformId = await repository.saveWaveform(
      const Waveform(
        id: 0,
        name: '删除后的保留波形',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [
          WaveformKeyframe(timeMs: 0, value: 30),
          WaveformKeyframe(timeMs: 1000, value: 70),
        ],
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 0,
        waveformId: waveformId,
      ),
    );
    await repository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.swing,
        page: 0,
        index: 1,
        waveformId: replacementWaveformId,
      ),
    );
    final existing = (await repository.getWaveformById(waveformId))!;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          waveformsProvider.overrideWith((ref) async => [existing]),
        ],
        child: MaterialApp(
          home: NewWaveformScreen(
            initialName: existing.name,
            channel: existing.channel,
            existingWaveform: existing,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('删除波形', skipOffstage: false));
    await tester.pumpAndSettle();
    expect(find.text('确定要删除自定义波形吗？'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('删除'));
    await tester.pumpAndSettle();

    expect(await repository.getWaveformById(waveformId), isNull);
    final keyframes =
        await (database.db.select(database.db.waveformKeyframes)
          ..where((table) => table.waveformId.equals(waveformId))).get();
    expect(keyframes, isEmpty);
    expect(
      (await repository.getFavoriteSlotsByChannel(
        WaveformChannel.swing,
      )).where((slot) => slot.waveformId == waveformId),
      isEmpty,
    );
  });

  testWidgets(
    'controller.waveform.custom.delete-last-favorite-keeps-editor-open',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final waveformId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '唯一常用波形',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [
            WaveformKeyframe(timeMs: 0, value: 20),
            WaveformKeyframe(timeMs: 1000, value: 80),
          ],
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: waveformId,
        ),
      );
      final existing = (await repository.getWaveformById(waveformId))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => [existing]),
          ],
          child: MaterialApp(
            home: NewWaveformScreen(
              initialName: existing.name,
              channel: existing.channel,
              existingWaveform: existing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('删除波形', skipOffstage: false));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('删除'));
      await tester.pumpAndSettle();

      expect(await repository.getWaveformById(waveformId), isNotNull);
      expect(find.byType(NewWaveformScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.waveform.custom.persistence-failure-keeps-editor-actionable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final waveformId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '写入失败前',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final existing = (await repository.getWaveformById(waveformId))!;
      await database.db.customStatement('''
        CREATE TRIGGER reject_editor_waveform_update
        BEFORE UPDATE ON waveforms
        WHEN OLD.id = $waveformId
        BEGIN
          SELECT RAISE(ABORT, 'injected editor save failure');
        END
      ''');

      await _pumpExistingEditor(
        tester,
        repository: repository,
        existing: existing,
      );
      await tester.tap(find.bySemanticsLabel('清除名称'));
      await tester.enterText(find.byType(TextField), '不应提交的新名称');
      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pumpAndSettle();

      expect(find.byType(NewWaveformScreen), findsOneWidget);
      expect(find.text('保存失败，请稍后重试'), findsOneWidget);
      expect((await repository.getWaveformById(waveformId))!.name, '写入失败前');
      expect(
        _isSemanticsEnabled(
          tester,
          find.bySemanticsLabel('保存波形', skipOffstage: false),
        ),
        isTrue,
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'controller.waveform.custom.referenced-save-flushes-only-after-commit',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final waveformId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '被引用的波形',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      await repository.setFavoriteSlot(
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: waveformId,
        ),
      );
      final existing = (await repository.getWaveformById(waveformId))!;
      final lifecycle = SessionLifecycle()..beginSession('editor-user');
      addTearDown(lifecycle.dispose);
      final apiClient = _RecordingConfigApiClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => [existing]),
            sessionLifecycleProvider.overrideWithValue(lifecycle),
            apiClientProvider.overrideWithValue(apiClient),
          ],
          child: MaterialApp(
            home: NewWaveformScreen(
              initialName: existing.name,
              channel: existing.channel,
              existingWaveform: existing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('清除名称'));
      await tester.enterText(find.byType(TextField), '已提交的新名称');
      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pumpAndSettle();

      expect(find.byType(NewWaveformScreen), findsNothing);
      expect(apiClient.postedPaths, [ApiEndpoints.saveSwing]);
    },
  );

  testWidgets(
    'controller.waveform.custom.unreferenced-save-does-not-flush-configuration',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = ControllerRepositoryImpl(
        database.controllerDaoFor(),
        database.db.userDao,
      );
      final lifecycle = SessionLifecycle()..beginSession('editor-user');
      addTearDown(lifecycle.dispose);
      final apiClient = _RecordingConfigApiClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            controllerRepositoryProvider.overrideWithValue(repository),
            waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
            sessionLifecycleProvider.overrideWithValue(lifecycle),
            apiClientProvider.overrideWithValue(apiClient),
          ],
          child: const MaterialApp(
            home: NewWaveformScreen(
              initialName: '未引用的新波形',
              channel: WaveformChannel.swing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
      await tester.pumpAndSettle();

      expect(find.byType(NewWaveformScreen), findsNothing);
      expect(apiClient.postedPaths, isEmpty);
    },
  );

  testWidgets('controller.waveform.custom.empty-name-does-not-save', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    addTearDown(resources.dispose);
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
        ],
        child: const MaterialApp(
          home: NewWaveformScreen(
            initialName: '   ',
            channel: WaveformChannel.swing,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
    await tester.pump();

    expect(find.byType(NewWaveformScreen), findsOneWidget);
    expect(
      await repository.getWaveformsByChannel(WaveformChannel.swing),
      isEmpty,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  for (final channel in WaveformChannel.values) {
    testWidgets(
      'controller.waveform.playing.edit-save-is-blocked.${channel.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({});
        final resources = TestResources();
        final database = resources.own(
          TestDatabase(),
          (database) => database.close(),
        );
        addTearDown(resources.dispose);
        final repository = ControllerRepositoryImpl(
          database.controllerDaoFor(),
          database.db.userDao,
        );
        final waveformId = await repository.saveWaveform(
          Waveform(
            id: 0,
            name: '播放中的原名称',
            channel: channel,
            kind: WaveformKind.custom,
            isBuiltIn: false,
          ),
        );
        final existing = (await repository.getWaveformById(waveformId))!;
        final playbackRegistry = WaveformPlaybackRegistry();
        addTearDown(playbackRegistry.dispose);
        expect(
          playbackRegistry.tryRegister(
            WaveformPlaybackActivity(
              source: WaveformPlaybackSource.controllerPreset,
              channel: channel,
              identity: WaveformPlaybackIdentity(
                waveformId: existing.id,
                waveformKey: existing.waveformKey,
              ),
              outputActive: true,
              intensity: 66,
            ),
          ),
          isTrue,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              controllerRepositoryProvider.overrideWithValue(repository),
              waveformsProvider.overrideWith((ref) async => [existing]),
              waveformPlaybackRegistryProvider.overrideWithValue(
                playbackRegistry,
              ),
            ],
            child: MaterialApp(
              home: NewWaveformScreen(
                initialName: existing.name,
                channel: channel,
                existingWaveform: existing,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final nameInput = find.byType(TextField);
        final initialFirstPoint = _semanticsValue(tester, '第1秒强度');
        await tester.tap(find.bySemanticsLabel('清除名称'));
        await tester.pump();
        await tester.enterText(find.byType(TextField), '不应写入的新名称');
        await tester.pump();
        expect(
          tester.widget<TextField>(nameInput).controller!.text,
          existing.name,
        );

        final point = tester.getRect(find.bySemanticsLabel('第1秒强度'));
        await tester.tapAt(Offset(point.center.dx, point.top + 1));
        await tester.pump();
        expect(_semanticsValue(tester, '第1秒强度'), initialFirstPoint);

        await tester.tap(find.bySemanticsLabel('重置本段波形'));
        await tester.pump();
        expect(_semanticsValue(tester, '第1秒强度'), initialFirstPoint);

        await tester.tap(find.bySemanticsLabel('下一段波形'));
        await tester.pump();
        final enablePage = find.bySemanticsLabel('启用本段波形');
        expect(enablePage, findsOneWidget);
        await tester.tap(enablePage);
        await tester.pump();
        expect(enablePage, findsOneWidget);

        await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
        await tester.pump();

        expect(find.text('当前波形正在播放，请先停止后再操作'), findsOneWidget);
        expect(find.byType(NewWaveformScreen), findsOneWidget);
        expect((await repository.getWaveformById(waveformId))!.name, '播放中的原名称');
        await tester.pump(const Duration(seconds: 2));
      },
    );
  }

  testWidgets(
    'controller.waveform.playing.delete-is-blocked-after-confirmation',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = await _createLiveReadRepository();
      final waveformId = await repository.saveWaveform(
        const Waveform(
          id: 0,
          name: '播放中不可删除',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
        ),
      );
      final existing = (await repository.getWaveformById(waveformId))!;
      final playbackRegistry = WaveformPlaybackRegistry();
      addTearDown(playbackRegistry.dispose);
      expect(
        playbackRegistry.tryRegister(
          WaveformPlaybackActivity(
            source: WaveformPlaybackSource.controllerPreset,
            channel: WaveformChannel.swing,
            identity: WaveformPlaybackIdentity(
              waveformId: existing.id,
              waveformKey: existing.waveformKey,
            ),
            outputActive: true,
            intensity: 66,
          ),
        ),
        isTrue,
      );

      await _pumpExistingEditor(
        tester,
        repository: repository,
        existing: existing,
        playbackRegistry: playbackRegistry,
      );
      await tester.tap(find.bySemanticsLabel('删除波形', skipOffstage: false));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('删除'));
      await tester.pump();

      expect(find.byType(NewWaveformScreen), findsOneWidget);
      expect(find.text('当前波形正在播放，请先停止后再操作'), findsOneWidget);
      expect(await repository.getWaveformById(waveformId), existing);
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('controller.waveform.custom.mapping-preserves-input', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final resources = TestResources();
    final database = resources.own(
      TestDatabase(),
      (database) => database.close(),
    );
    addTearDown(resources.dispose);
    final repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          controllerRepositoryProvider.overrideWithValue(repository),
          waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
        ],
        child: const MaterialApp(
          home: NewWaveformScreen(
            initialName: '我的编辑波形',
            channel: WaveformChannel.swing,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final point = tester.getRect(find.bySemanticsLabel('第1秒强度'));
    await tester.tapAt(Offset(point.center.dx, point.top + 1));
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('保存波形', skipOffstage: false));
    await tester.pumpAndSettle();

    final waveforms = await repository.getWaveformsByChannel(
      WaveformChannel.swing,
    );
    final saved = waveforms.singleWhere(
      (waveform) => waveform.name == '我的编辑波形',
    );
    expect(saved.channel, WaveformChannel.swing);
    expect(saved.isBuiltIn, isFalse);
    expect(saved.durationMs, 8000);
    expect(saved.keyframes, hasLength(8));
    expect(
      saved.keyframes.first,
      const WaveformKeyframe(timeMs: 0, value: 100),
    );
    expect(
      saved.keyframes.skip(1).every((keyframe) => keyframe.value == 0),
      isTrue,
    );

    final manager = _RecordingBleConnectionManager();
    final arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    // This fixture represents an authenticated user controlling a waveform.
    arbitrator.activateSessionOutput();
    final outputPort = DeviceSessionSignalOutputPort(
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'test-logical-device',
        connectionSessionId: 1,
      ),
      arbitrator: arbitrator,
    );
    final player = WaveformPlayerService(outputPort: outputPort);
    final acquired = await arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: _testTarget,
    );
    outputPort.bindLease(
      DeviceSessionSignalOutputPort.presetProducer,
      (acquired as BleOutputLeaseGranted).lease,
    );
    player.update(
      swingWaveform: saved,
      vibrationWaveform: null,
      swingIntensity: 100,
      vibrationIntensity: 0,
    );
    await tester.pump(const Duration(milliseconds: 400));
    // BLE 首包在播放器第二个 200ms tick 发出，对应编辑器第 1 秒
    // 从 100 向 0 的线性插值结果 80。
    expect(manager.payloads, ['500000C800']);
    player.dispose();
    outputPort.dispose();
    arbitrator.dispose();
  });

  testWidgets(
    'controller.custom-waveform-editor.read-refresh.revalidates-open-page-against-latest-collection',
    (tester) async {
      final repository = await _createLiveReadRepository();
      final container = _liveReadContainer(repository);
      addTearDown(container.dispose);

      await _pumpLiveReadEditor(
        tester,
        container: container,
        initialName: '待校验波形',
      );
      expect(find.text('名称已存在'), findsNothing);
      expect(container.read(customWaveformEditorProvider).canSave, isTrue);

      await repository.saveWaveform(
        const Waveform(
          id: 0,
          waveformKey: 'custom:external-name-conflict',
          name: '待校验波形',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );
      container
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
      await tester.pumpAndSettle();

      expect(find.text('名称已存在'), findsOneWidget);
      expect(container.read(customWaveformEditorProvider).canSave, isFalse);
    },
  );

  testWidgets(
    'controller.waveform.custom.read-refresh.ignores-other-channel-peers',
    (tester) async {
      final repository = await _createLiveReadRepository();
      final container = _liveReadContainer(repository);
      addTearDown(container.dispose);

      await _pumpLiveReadEditor(
        tester,
        container: container,
        initialName: '摇摆待保存波形',
      );
      expect(container.read(customWaveformEditorProvider).canSave, isTrue);

      await repository.saveWaveform(
        const Waveform(
          id: 0,
          waveformKey: 'custom:vibration-peer',
          name: '震动外部波形',
          channel: WaveformChannel.vibration,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );
      container
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
      await tester.pumpAndSettle();

      expect(find.text('名称已存在'), findsNothing);
      expect(container.read(customWaveformEditorProvider).canSave, isTrue);
    },
  );

  testWidgets(
    'controller.custom-waveform-editor.read-refresh.keeps-unsaved-draft-values',
    (tester) async {
      final repository = await _createLiveReadRepository();
      final container = _liveReadContainer(repository);
      addTearDown(container.dispose);

      await _pumpLiveReadEditor(
        tester,
        container: container,
        initialName: '初始名称',
      );
      await tester.tap(find.bySemanticsLabel('清除名称'));
      await tester.enterText(find.byType(TextField), '未保存名称');
      await _setPointToMaximum(tester, second: 1);
      await tester.tap(find.bySemanticsLabel('下一段波形'));
      await tester.pump();
      final beforeRefresh = container.read(customWaveformEditorProvider);
      expect(beforeRefresh.currentPage, 1);
      expect(beforeRefresh.isDirty, isTrue);

      await repository.saveWaveform(
        const Waveform(
          id: 0,
          waveformKey: 'custom:external-collection-update',
          name: '外部更新波形',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );
      container
          .read(controllerConfigurationReadRefreshProvider.notifier)
          .publishCommittedChange();
      await tester.pumpAndSettle();

      final afterRefresh = container.read(customWaveformEditorProvider);
      expect(afterRefresh.candidate?.name, '未保存名称');
      expect(afterRefresh.currentPage, 1);
      expect(afterRefresh.isDirty, isTrue);
      expect(afterRefresh.canSave, isTrue);
      expect(find.text('9s~16s'), findsOneWidget);
    },
  );
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

Future<ControllerRepositoryImpl> _createLiveReadRepository() async {
  SharedPreferences.setMockInitialValues({});
  final resources = TestResources();
  final database = resources.own(
    TestDatabase(),
    (database) => database.close(),
  );
  addTearDown(resources.dispose);
  return ControllerRepositoryImpl(
    database.controllerDaoFor(),
    database.db.userDao,
  );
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

Future<void> _pumpLiveReadEditor(
  WidgetTester tester, {
  required ProviderContainer container,
  required String initialName,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: NewWaveformScreen(
          initialName: initialName,
          channel: WaveformChannel.swing,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<ControllerRepositoryImpl> _pumpEditor(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  SharedPreferences.setMockInitialValues({});
  final resources = TestResources();
  final database = resources.own(
    TestDatabase(),
    (database) => database.close(),
  );
  addTearDown(resources.dispose);
  final repository = ControllerRepositoryImpl(
    database.controllerDaoFor(),
    database.db.userDao,
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        waveformsProvider.overrideWith((ref) async => const <Waveform>[]),
      ],
      child: const MaterialApp(
        home: NewWaveformScreen(
          initialName: '测试波形',
          channel: WaveformChannel.swing,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _pumpExistingEditor(
  WidgetTester tester, {
  required ControllerRepositoryImpl repository,
  required Waveform existing,
  WaveformPlaybackRegistry? playbackRegistry,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        waveformsProvider.overrideWith((ref) async => [existing]),
        if (playbackRegistry != null)
          waveformPlaybackRegistryProvider.overrideWithValue(playbackRegistry),
      ],
      child: MaterialApp(
        home: NewWaveformScreen(
          initialName: existing.name,
          channel: existing.channel,
          existingWaveform: existing,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _enableCurrentPage(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('启用本段波形'));
  await tester.pump();
}

Future<void> _setPointToMaximum(
  WidgetTester tester, {
  required int second,
}) async {
  final point = tester.getRect(find.bySemanticsLabel('第$second秒强度'));
  await tester.tapAt(Offset(point.center.dx, point.top + 1));
  await tester.pump();
}

bool _isSemanticsEnabled(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).flagsCollection.isEnabled == Tristate.isTrue;

String? _semanticsValue(WidgetTester tester, String label) =>
    tester.widget<Semantics>(find.bySemanticsLabel(label)).properties.value;

Color? _iconColor(WidgetTester tester, Finder button, IconData icon) =>
    tester
        .widget<Icon>(find.descendant(of: button, matching: find.byIcon(icon)))
        .color;

Color? _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

class _RecordingBleConnectionManager extends BleConnectionManager {
  final List<String> payloads = [];

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    payloads.add(
      output.payload
          .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(),
    );
    return true;
  }
}

class _RecordingConfigApiClient extends ApiClient {
  _RecordingConfigApiClient() : super(Dio());

  final List<String> postedPaths = [];

  @override
  Future<Map<String, dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    postedPaths.add(path);
    return const {'code': 200};
  }
}
