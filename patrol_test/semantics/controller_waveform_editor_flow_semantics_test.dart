import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/controller_assets.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:omao_app/features/controller/presentation/widgets/edit_waveforms_preset_panel.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_setting_card.dart';
import 'package:omao_app/features/controller/presentation/widgets/new_waveform_dialog.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/controller_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段四 4.3：自定义波形的新建、编辑、分页与删除。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'controller.waveformeditor.editor.01: new waveform requires a name and persists in custom presets',
    ($) async {
      final container = await _openWaveformConfig($);
      const draftName = 'Patrol新建草稿';
      const savedName = 'Patrol新建完成';

      await _scrollEditorCandidatesToEnd($);
      await $.tapById(SemanticsIds.controllerWaveformEditorPresetCreate);
      final dialogNameInput = await _editableTextIn(
        $,
        find.byType(NewWaveformDialog),
      );

      // 名称为空时，即使触发确认也必须留在命名弹窗，不能进入编辑页。
      await $.tester.tap(
        $.semanticsId(SemanticsIds.controllerWaveformEditorNewConfirm),
        warnIfMissed: false,
      );
      await $.tester.pump();
      expect(dialogNameInput, findsOneWidget);
      $.expectSemanticsIdAbsent(SemanticsIds.controllerWaveformEditorSave);

      await _enterText($, dialogNameInput, draftName);
      await $.tapById(SemanticsIds.controllerWaveformEditorNewConfirm);
      await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave);
      await _dragPointUp($);

      // 编辑页保存也不接受空白名称，且不得提前创建自定义波形。
      await $.tapById('controller.waveform.editor.clear-name');
      await $.tapById(SemanticsIds.controllerWaveformEditorSave);
      await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave);
      expect(await _findWaveformByName(container, draftName), isNull);

      await _enterText(
        $,
        await _editableTextIn($, find.byType(NewWaveformScreen)),
        savedName,
      );
      await $.tapById(SemanticsIds.controllerWaveformEditorSave);
      await _waitForWaveformByName($, container, savedName);
      await _waitForConfigPage($);
      await _scrollEditorCandidatesToEnd($);
      expect(find.text(savedName), findsOneWidget);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.editor.02: editing waveform replaces its custom preset name',
    ($) async {
      const oldName = 'Patrol旧波形';
      const newName = 'Patrol编辑完成';
      final session = await _openExistingWaveformEditor($, name: oldName);

      await _dragPointUp($);
      await $.tapById('controller.waveform.editor.clear-name');
      await $.tapById(SemanticsIds.controllerWaveformEditorSave);
      await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave);
      expect(
        (await _findWaveform(session.container, session.waveformId))?.name,
        oldName,
      );

      await _enterText(
        $,
        await _editableTextIn($, find.byType(NewWaveformScreen)),
        newName,
      );
      await $.tapById(SemanticsIds.controllerWaveformEditorSave);
      await _waitForWaveformByName($, session.container, newName);
      await _waitForConfigPage($);
      await _scrollEditorCandidatesToEnd($);

      expect(find.text(newName), findsOneWidget);
      expect(find.text(oldName), findsNothing);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.editor.03: waveform pages require enabling and respect all boundaries',
    ($) async {
      await _openExistingWaveformEditor($, name: 'Patrol分页波形');
      final point = $.semanticsId('controller.waveform.editor.point.0');

      // 第 1 页不能向前，也没有停用操作。
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorPrevious,
        enabled: false,
      );
      $.expectSemanticsIdAbsent(SemanticsIds.controllerWaveformEditorDisable);

      // 第 2 页默认未启用：停用、重置、下一页和滑动条全部不可操作。
      await $.tapById(SemanticsIds.controllerWaveformEditorNext);
      await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorEnable);
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorDisable,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorReset,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorNext,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        'controller.waveform.editor.point.0',
        enabled: false,
      );
      await $.tester.drag(point, const Offset(0, -100));
      await $.tester.pump();
      expect($.tester.getSemantics(point).value, '0');

      // 依次启用第 2、3、4 页；第 4 页之后不允许继续前进。
      await $.tapById(SemanticsIds.controllerWaveformEditorEnable);
      await $.tapById(SemanticsIds.controllerWaveformEditorNext);
      await $.tapById(SemanticsIds.controllerWaveformEditorEnable);
      await $.tapById(SemanticsIds.controllerWaveformEditorNext);
      await $.tapById(SemanticsIds.controllerWaveformEditorEnable);
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorNext,
        enabled: false,
      );

      // 已启用的非初始页可以停用；停用后同样不能重置或继续下一页。
      await $.tapById(SemanticsIds.controllerWaveformEditorDisable);
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorDisable,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorReset,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerWaveformEditorNext,
        enabled: false,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.editor.04: deleting waveform removes it from custom presets',
    ($) async {
      const waveformName = 'Patrol待删除波形';
      final session = await _openExistingWaveformEditor($, name: waveformName);

      await $.tapById(SemanticsIds.controllerWaveformEditorDelete);
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformEditorDialogConfirm,
      );
      await $.tapById(SemanticsIds.controllerWaveformEditorDialogConfirm);
      await _waitForConfigPage($);
      await _scrollEditorCandidatesToEnd($);

      expect(
        await _findWaveform(session.container, session.waveformId),
        isNull,
      );
      expect(find.text(waveformName), findsNothing);
      expect(
        $.semanticsId('controller.waveform.preset.edit.${session.waveformId}'),
        findsNothing,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.editor.05: playing custom waveforms cannot be edited and new waveforms persist after canceling config',
    ($) async {
      final manager = _FakeConnectedBleManager();
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
        overrides: [bleConnectionManagerProvider.overrideWithValue(manager)],
      );
      final fixture = await _seedPlayingCustomWaveforms(container);
      await ControllerSeed.seedBinding(container);

      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
      await _selectControllerWaveform($, channel: 'swing', index: 1);
      await _selectStrength($, SemanticsIds.controllerSwingStrength, index: 2);

      await _scrollControllerToVibration($);
      await _selectControllerWaveform($, channel: 'vibration', index: 1);
      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerVibrationStrength,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerVibrationStrength,
        index: 3,
      );

      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerSwingWaveformSettings,
      );
      await $.tapById(SemanticsIds.controllerSwingWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.channel.swing');

      await _expectPlayingWaveformEditBlocked($, fixture.swingId);
      await $.tapById('controller.waveform.channel.vibration');
      await $.waitForSemanticsId('controller.waveform.channel.vibration');
      await _expectPlayingWaveformEditBlocked($, fixture.vibrationId);

      // 新建弹窗限制名称最多 10 个字符。
      const createdName = 'Patrol长链波形';
      await $.tapById('controller.waveform.channel.swing');
      await $.waitForSemanticsId('controller.waveform.channel.swing');
      await _scrollEditorCandidatesToEnd($);
      await $.tapById(SemanticsIds.controllerWaveformEditorPresetCreate);
      await _enterText(
        $,
        await _editableTextIn($, find.byType(NewWaveformDialog)),
        createdName,
      );
      await $.tapById(SemanticsIds.controllerWaveformEditorNewConfirm);
      await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave);
      await _dragPointUp($);
      await $.tapById(SemanticsIds.controllerWaveformEditorSave);
      await _waitForWaveformByName($, container, createdName);
      await _waitForConfigPage($);

      await $.tapById('controller.waveform.edit.cancel');
      await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerSwingWaveformSettings,
      );
      await $.tapById(SemanticsIds.controllerSwingWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.channel.swing');
      await _scrollEditorCandidatesToEnd($);
      expect(find.text(createdName), findsOneWidget);
    },
    skip: skipUnlessHome,
  );
}

const _playingWaveformError = '当前波形正在播放，请先停止后再操作';

class _PlayingCustomFixture {
  const _PlayingCustomFixture({
    required this.swingId,
    required this.vibrationId,
  });

  final int swingId;
  final int vibrationId;
}

Future<_PlayingCustomFixture> _seedPlayingCustomWaveforms(
  ProviderContainer container,
) async {
  final repository = container.read(controllerRepositoryProvider);
  await repository.initializeOfficialCatalog();
  final waveforms = await repository.getAllWaveforms();

  Future<int> seedChannel(WaveformChannel channel) async {
    final official = waveforms
        .where(
          (waveform) =>
              waveform.channel == channel &&
              waveform.effectiveKind == WaveformKind.official,
        )
        .take(2)
        .toList(growable: false);
    expect(official, hasLength(2));

    final customId = await repository.saveWaveform(
      Waveform(
        id: 0,
        name: 'Patrol播放中${channel == WaveformChannel.swing ? '摇摆' : '震动'}波形',
        channel: channel,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 60)],
      ),
    );
    await repository.replaceFavoriteSlotsForChannel(channel, [
      FavoriteSlot(
        channel: channel,
        page: 0,
        index: 0,
        waveformId: official[0].id,
      ),
      FavoriteSlot(channel: channel, page: 0, index: 1, waveformId: customId),
      FavoriteSlot(
        channel: channel,
        page: 0,
        index: 2,
        waveformId: official[1].id,
      ),
    ]);
    return customId;
  }

  final swingId = await seedChannel(WaveformChannel.swing);
  final vibrationId = await seedChannel(WaveformChannel.vibration);
  container.invalidate(waveformsProvider);
  container.invalidate(favoriteSlotsProvider);
  return _PlayingCustomFixture(swingId: swingId, vibrationId: vibrationId);
}

Future<void> _expectPlayingWaveformEditBlocked(
  PatrolIntegrationTester $,
  int waveformId,
) async {
  await _scrollEditorCandidatesToEnd($);
  await $.tapById('controller.waveform.preset.edit.$waveformId');
  await $.waitUntilVisible(find.text(_playingWaveformError));
  await $.tester.pump(const Duration(seconds: 2));
}

Future<Finder> _editableTextIn(PatrolIntegrationTester $, Finder scope) async {
  final editableText = find.descendant(
    of: scope,
    matching: find.byType(EditableText),
  );
  await $.waitUntilVisible(editableText);
  expect(editableText, findsOneWidget);
  return editableText;
}

Future<void> _enterText(
  PatrolIntegrationTester $,
  Finder editableText,
  String text,
) async {
  await $.tester.enterText(editableText, text);
  await $.tester.pump();
}

Future<void> _dragPointUp(PatrolIntegrationTester $) async {
  final point = $.semanticsId('controller.waveform.editor.point.0');
  expect(point, findsOneWidget);
  await $.tester.drag(point, const Offset(0, -100));
  await $.tester.pump(const Duration(milliseconds: 200));
  expect($.tester.getSemantics(point).value, isNot('0'));
}

Future<void> _selectControllerWaveform(
  PatrolIntegrationTester $, {
  required String channel,
  required int index,
}) async {
  final identifier = SemanticsIds.controllerWaveformItemFor(channel, 0, index);
  await $.tapById(identifier);
  await $.tester.pump(const Duration(milliseconds: 300));
  $.expectSemanticsIdSelected(identifier, selected: true);
}

Future<void> _selectStrength(
  PatrolIntegrationTester $,
  String identifier, {
  required int index,
  String? expectedValue,
}) async {
  await $.waitForSemanticsId(identifier);
  await $.waitForSemanticsIdEnabled(identifier);
  final rect = $.tester.getRect($.semanticsId(identifier));
  final dx = index == 3 ? rect.right - 4 : rect.left + rect.width * (index / 3);
  await $.tester.tapAt(Offset(dx, rect.top + 20));
  await $.tester.pump(const Duration(milliseconds: 300));
  if (expectedValue != null) {
    expect(
      $.tester.getSemantics($.semanticsId(identifier)),
      isSemantics(value: expectedValue),
      reason: '$identifier 的强度应为 $expectedValue',
    );
  }
}

Future<void> _scrollControllerToVibration(PatrolIntegrationTester $) {
  return _scrollControllerUntilVisible(
    $,
    SemanticsIds.controllerVibrationWaveformSettings,
  );
}

Future<void> _scrollControllerUntilVisible(
  PatrolIntegrationTester $,
  String identifier,
) async {
  await $.waitForSemanticsId(SemanticsIds.controllerContentScroll);
  final scrollable = find.descendant(
    of: $.semanticsId(SemanticsIds.controllerContentScroll),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  expect(scrollable, findsOneWidget);
  final target = $.semanticsId(identifier);
  if (target.evaluate().isNotEmpty) {
    // 控制页的两个设置卡片都已构建；目标在树中但被裁剪时，直接按
    // Flutter 的 Scrollable 链路对齐，比从当前偏移量按固定距离拖动稳定。
    await $.tester.ensureVisible(target);
    await $.tester.pump();
    if (target.hitTestable().evaluate().isNotEmpty) {
      return;
    }
  }
  await $.scrollUntilSemanticsIdVisible(identifier, scrollable);
}

Future<ProviderContainer> _openWaveformConfig(PatrolIntegrationTester $) async {
  final manager = _FakeConnectedBleManager();
  final container = await PatrolAppLauncher.launchHome(
    $,
    activateTestUser: true,
    overrides: [bleConnectionManagerProvider.overrideWithValue(manager)],
  );
  await ControllerSeed.seedBinding(container);
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerScreenBack);

  // 控制器主页尚未为「连接状态 / 内容滚动区 / 设置按钮」提供语义 ID；
  // 这里通过真实可见标题定位摇摆卡片，再点击其唯一的设置图标。
  final swingTitle = find.text('摇摆设置');
  await $.waitUntilVisible(swingTitle);
  final swingCard = find.ancestor(
    of: swingTitle,
    matching: find.byType(ControllerSettingCard),
  );
  expect(swingCard, findsOneWidget);
  final settingsIcon = find.descendant(
    of: swingCard,
    matching: find.byWidgetPredicate((widget) {
      return widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName ==
              ControllerAssets.cardSetting;
    }),
  );
  expect(settingsIcon, findsOneWidget);
  await $.tester.ensureVisible(settingsIcon);
  await $.tester.tap(settingsIcon);
  await $.tester.pump(const Duration(milliseconds: 200));
  await $.waitForSemanticsId('controller.waveform.channel.swing');
  return container;
}

Future<({ProviderContainer container, int waveformId})>
_openExistingWaveformEditor(
  PatrolIntegrationTester $, {
  required String name,
}) async {
  final container = await _openWaveformConfig($);
  final repo = container.read(controllerRepositoryProvider);
  final waveformId = await repo.saveWaveform(
    Waveform(
      id: 0,
      name: name,
      channel: WaveformChannel.swing,
      kind: WaveformKind.custom,
    ),
  );
  container.invalidate(waveformsProvider);
  await $.tester.pump();
  await _scrollEditorCandidatesToEnd($);
  await $.tapById('controller.waveform.preset.edit.$waveformId');
  await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorSave);
  return (container: container, waveformId: waveformId);
}

Future<void> _waitForConfigPage(PatrolIntegrationTester $) {
  return $.waitForSemanticsId('controller.waveform.edit.save');
}

Future<void> _scrollEditorCandidatesToEnd(PatrolIntegrationTester $) async {
  // 预设面板的滚动容器当前没有语义 ID；从实际面板反向定位其唯一父容器。
  final presetPanel = find.byType(EditWaveformsPresetPanel);
  await $.waitUntilVisible(presetPanel);
  final scrollView = find.ancestor(
    of: presetPanel,
    matching: find.byType(SingleChildScrollView),
  );
  expect(scrollView, findsOneWidget);
  final scrollable = find.descendant(
    of: scrollView,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  expect(scrollable, findsOneWidget);
  await $.scrollUntilSemanticsIdVisible(
    SemanticsIds.controllerWaveformEditorPresetCreate,
    scrollable,
  );
}

Future<Waveform?> _findWaveform(ProviderContainer container, int id) async {
  final waveforms =
      await container.read(controllerRepositoryProvider).getAllWaveforms();
  for (final waveform in waveforms) {
    if (waveform.id == id) return waveform;
  }
  return null;
}

Future<Waveform?> _findWaveformByName(
  ProviderContainer container,
  String name,
) async {
  final waveforms =
      await container.read(controllerRepositoryProvider).getAllWaveforms();
  for (final waveform in waveforms) {
    if (waveform.name == name) return waveform;
  }
  return null;
}

Future<Waveform> _waitForWaveformByName(
  PatrolIntegrationTester $,
  ProviderContainer container,
  String expectedName,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final waveform = await _findWaveformByName(container, expectedName);
    if (waveform != null) return waveform;
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  throw TestFailure('未在 10 秒内保存波形：$expectedName');
}

class _FakeConnectedBleManager extends BleConnectionManager {
  _FakeConnectedBleManager()
    : _device = const BleDevice(
        id: 'patrol-waveform-editor-flow-device',
        name: 'OMAO Patrol 已连接设备',
        rssi: -42,
        isConnected: true,
      );

  final BleDevice _device;
  final _connectionStates = StreamController<BleConnectionState>.broadcast();
  final _deviceInfos = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStates.stream;

  @override
  BleConnectionState get connectionState => BleConnectionState.ready;

  @override
  Stream<Map<String, dynamic>> get deviceInfoStream => _deviceInfos.stream;

  @override
  BleDevice? get connectedDevice => _device;

  @override
  bool get isConnected => true;

  @override
  Map<String, dynamic> get lastDeviceInfo => const {
    'deviceName': 'OMAO Patrol 已连接设备',
    'batteryLevel': 86,
  };

  @override
  Future<void> stopScan() async {}

  @override
  Future<bool> ensureReadyForSignals() async => true;

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  Future<void> disconnect() async {
    _connectionStates.add(BleConnectionState.disconnected);
  }

  @override
  void dispose() {
    _connectionStates.close();
    _deviceInfos.close();
    super.dispose();
  }
}
