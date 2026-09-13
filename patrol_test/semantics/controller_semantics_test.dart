import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/controller_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段四 4.1：控制器页基础页面与简单操作。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'controller.basic.01: first connection page renders without a binding',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      await ControllerSeed.clearBinding(container);

      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerFirstConnectionStart);
      $.expectSemanticsIdVisible(SemanticsIds.controllerFirstConnectionBack);
      $.expectSemanticsIdVisible(SemanticsIds.controllerFirstConnectionStart);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.02: connected controller page renders and scrolls',
    ($) async {
      final manager = _FakeConnectedBleManager();
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
        overrides: [bleConnectionManagerProvider.overrideWithValue(manager)],
      );
      await ControllerSeed.seedBinding(container);

      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
      expect(
        $.semanticsIdLabel(SemanticsIds.controllerConnectionStatus),
        '设备已连接',
      );
      expect(
        $.semanticsIdLabel(SemanticsIds.controllerConnectionToggle),
        '断开连接',
      );
      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
      await $.waitForSemanticsIdEnabled(SemanticsIds.controllerSwingStrength);
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerSwingStrength,
        enabled: true,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerVibrationStrength,
        enabled: true,
      );
      await _scrollControllerToEnd($);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.03: bound but disconnected controller page renders and scrolls',
    ($) async {
      final container = await PatrolAppLauncher.launchHome(
        $,
        activateTestUser: true,
      );
      await ControllerSeed.seedBinding(container);

      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
      expect(
        $.semanticsIdLabel(SemanticsIds.controllerConnectionStatus),
        '设备未连接',
      );
      expect($.semanticsIdLabel(SemanticsIds.controllerConnectionToggle), '连接');
      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerSwingStrength,
        enabled: false,
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.controllerVibrationStrength,
        enabled: false,
      );
      await _scrollControllerToEnd($);
    },
    skip: skipUnlessHome,
  );

  patrolTest('controller.basic.04: back button returns to home', ($) async {
    final container = await PatrolAppLauncher.launchHome(
      $,
      activateTestUser: true,
    );
    await ControllerSeed.seedBinding(container);
    await $.tapById(SemanticsIds.homeMenuController);
    await $.waitForSemanticsId(SemanticsIds.controllerScreenBack);

    await $.tapById(SemanticsIds.controllerScreenBack);
    await $.waitForSemanticsId(SemanticsIds.homeMenuController);
  }, skip: skipUnlessHome);

  patrolTest(
    'controller.basic.05: waveform selection is exclusive and animated',
    ($) async {
      await _launchConnectedController($);
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformItemFor('swing', 0, 0),
      );
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformItemFor('vibration', 0, 0),
      );

      await _selectWaveform($, 'swing', 0, 1);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor('swing', 0, 1),
        selected: true,
      );
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor('swing', 0, 0),
        selected: false,
      );

      await _selectWaveform($, 'vibration', 0, 1);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor('vibration', 0, 1),
        selected: true,
      );
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor('vibration', 0, 0),
        selected: false,
      );

      // 选中项使用动画资源；两栏各有一个选中动画。
      expect(
        find.byKey(const ValueKey('waveform-item-animation')),
        findsNWidgets(2),
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.06: swing and vibration waveform sections swipe horizontally',
    ($) async {
      await _launchConnectedController($);
      final swingPageOne = SemanticsIds.controllerWaveformPageFor('swing', 1);
      final vibrationPageOne = SemanticsIds.controllerWaveformPageFor(
        'vibration',
        1,
      );
      await $.waitForSemanticsId(swingPageOne);

      await _swipePageView($, pageViewIndex: 0);
      $.expectSemanticsIdSelected(swingPageOne, selected: true);

      await _ensureControllerTargetVisible($, vibrationPageOne);
      await $.waitForSemanticsId(vibrationPageOne);
      await _swipePageView($, pageViewIndex: 1);
      $.expectSemanticsIdSelected(vibrationPageOne, selected: true);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.07: waveform settings buttons open common waveform configuration',
    ($) async {
      await _launchConnectedController($);
      await $.waitForSemanticsId(SemanticsIds.controllerSwingWaveformSettings);
      await $.tapById(SemanticsIds.controllerSwingWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.edit.save');
      $.expectSemanticsIdSelected(
        'controller.waveform.channel.swing',
        selected: true,
      );
      await $.tapById('controller.waveform.edit.cancel');

      await $.waitForSemanticsId(
        SemanticsIds.controllerVibrationWaveformSettings,
      );
      await $.tapById(SemanticsIds.controllerVibrationWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.edit.save');
      $.expectSemanticsIdSelected(
        'controller.waveform.channel.vibration',
        selected: true,
      );
      await $.tapById('controller.waveform.edit.cancel');
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.08: selected waveform pages, items and strengths persist after re-entering controller',
    ($) async {
      await _launchConnectedController($);

      await _selectSecondPageWaveform(
        $,
        channel: 'swing',
        itemIndex: 1,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerSwingStrength,
        index: 2,
        expectedValue: '中',
      );
      await _selectSecondPageWaveform(
        $,
        channel: 'vibration',
        itemIndex: 1,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerVibrationStrength,
        index: 3,
        expectedValue: '强',
      );

      await _leaveAndReenterController($);
      _expectPersistedControllerSelection($);
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.09: strengths persist after canceling common waveform configuration and re-entering controller',
    ($) async {
      await _launchConnectedController($);

      await _selectSecondPageWaveform(
        $,
        channel: 'swing',
        itemIndex: 1,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerSwingStrength,
        index: 2,
        expectedValue: '中',
      );
      await _selectSecondPageWaveform(
        $,
        channel: 'vibration',
        itemIndex: 1,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerVibrationStrength,
        index: 3,
        expectedValue: '强',
      );

      // 上一步选择震动强度会停在第二张卡片；摇摆的配置入口位于页面顶部。
      // 通用的 scrollUntil 辅助只向下滚动，因此这里明确回到顶部。
      await _scrollControllerToStart($);
      await $.waitForSemanticsId(SemanticsIds.controllerSwingWaveformSettings);
      await $.tapById(SemanticsIds.controllerSwingWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.edit.cancel');
      await $.tapById('controller.waveform.edit.cancel');

      await _leaveAndReenterController($);
      _expectPersistedControllerSelection($);
    },
    skip: skipUnlessHome,
  );
}

Future<void> _launchConnectedController(PatrolIntegrationTester $) async {
  final manager = _FakeConnectedBleManager();
  final container = await PatrolAppLauncher.launchHome(
    $,
    activateTestUser: true,
    overrides: [bleConnectionManagerProvider.overrideWithValue(manager)],
  );
  await ControllerSeed.seedBinding(container);
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    if ($.semanticsIdLabel(SemanticsIds.controllerConnectionStatus) ==
        '设备已连接') {
      break;
    }
    await $.tester.pump(const Duration(milliseconds: 100));
  }
  expect(
    $.semanticsIdLabel(SemanticsIds.controllerConnectionStatus),
    '设备已连接',
  );
  await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
  await $.waitForSemanticsIdEnabled(SemanticsIds.controllerSwingStrength);
}

Future<void> _selectWaveform(
  PatrolIntegrationTester $,
  String channel,
  int page,
  int index,
) async {
  final identifier = SemanticsIds.controllerWaveformItemFor(
    channel,
    page,
    index,
  );
  // PageView 会保留相邻页的语义节点，因此「finder 找到」不表示该项已经
  // 位于当前命中区域。先让外层纵向滚动容器把目标露出，再交给 Patrol 点击。
  await $.scrollUntilSemanticsIdVisible(identifier, _controllerScrollable($));
  await $.tapById(identifier);
  await $.tester.pump(const Duration(milliseconds: 300));
}

Future<void> _selectSecondPageWaveform(
  PatrolIntegrationTester $, {
  required String channel,
  required int itemIndex,
}) async {
  final pageIdentifier = SemanticsIds.controllerWaveformPageFor(channel, 1);
  await $.scrollUntilSemanticsIdVisible(
    pageIdentifier,
    _controllerScrollable($),
  );
  await $.tapById(pageIdentifier);
  // 生产组件使用 200ms 的 PageController 动画；动画完成后再寻找第二页内容。
  await $.tester.pump(const Duration(milliseconds: 300));
  $.expectSemanticsIdSelected(pageIdentifier, selected: true);

  await _selectWaveform($, channel, 1, itemIndex);
  $.expectSemanticsIdSelected(
    SemanticsIds.controllerWaveformItemFor(channel, 1, itemIndex),
    selected: true,
  );
}

Future<void> _leaveAndReenterController(PatrolIntegrationTester $) async {
  await $.scrollUntilSemanticsIdVisible(
    SemanticsIds.controllerScreenBack,
    _controllerScrollable($),
  );
  await $.tapById(SemanticsIds.controllerScreenBack);
  await $.waitForSemanticsId(SemanticsIds.homeMenuController);
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
  await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
}

void _expectPersistedControllerSelection(PatrolIntegrationTester $) {
  for (final channel in ['swing', 'vibration']) {
    $.expectSemanticsIdSelected(
      SemanticsIds.controllerWaveformPageFor(channel, 1),
      selected: true,
    );
    $.expectSemanticsIdSelected(
      SemanticsIds.controllerWaveformItemFor(channel, 1, 1),
      selected: true,
    );
  }
  _expectStrengthValue($, SemanticsIds.controllerSwingStrength, '中');
  _expectStrengthValue($, SemanticsIds.controllerVibrationStrength, '强');
}

Future<void> _swipePageView(
  PatrolIntegrationTester $, {
  required int pageViewIndex,
}) async {
  final pageView = find.byType(PageView).at(pageViewIndex);
  await $.tester.ensureVisible(pageView);
  await $.tester.drag(pageView, const Offset(-280, 0));
  await $.tester.pump(const Duration(milliseconds: 300));
}

Future<void> _ensureControllerTargetVisible(
  PatrolIntegrationTester $,
  String identifier,
) async {
  final target = $.semanticsId(identifier);
  expect(target, findsOneWidget);
  await $.tester.ensureVisible(target);
  await $.tester.pump();
  await $.waitForSemanticsId(identifier);
}

Future<void> _selectStrength(
  PatrolIntegrationTester $,
  String identifier, {
  required int index,
  required String expectedValue,
}) async {
  await $.scrollUntilSemanticsIdVisible(identifier, _controllerScrollable($));
  await $.waitForSemanticsIdEnabled(identifier);
  final rect = $.tester.getRect($.semanticsId(identifier));
  final dx = index == 3 ? rect.right - 4 : rect.left + rect.width * (index / 3);
  await $.tester.tapAt(Offset(dx, rect.top + 20));
  await $.tester.pump(const Duration(milliseconds: 300));
  _expectStrengthValue($, identifier, expectedValue);
}

void _expectStrengthValue(
  PatrolIntegrationTester $,
  String identifier,
  String expectedValue,
) {
  expect(
    $.tester.getSemantics($.semanticsId(identifier)),
    isSemantics(value: expectedValue),
    reason: '$identifier 的强度应为 $expectedValue',
  );
}

Future<void> _scrollControllerToEnd(PatrolIntegrationTester $) async {
  await $.scrollToEnd(_controllerScrollable($));
}

Future<void> _scrollControllerToStart(PatrolIntegrationTester $) async {
  final scrollable = _controllerScrollable($);
  expect(scrollable, findsOneWidget);
  final state = $.tester.state<ScrollableState>(scrollable);
  state.position.jumpTo(state.position.minScrollExtent);
  await $.tester.pump();
}

Finder _controllerScrollable(PatrolIntegrationTester $) {
  return find.descendant(
    of: $.semanticsId(SemanticsIds.controllerContentScroll),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
}

class _FakeConnectedBleManager extends BleConnectionManager {
  _FakeConnectedBleManager()
    : _device = const BleDevice(
        id: 'patrol-connected-device',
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
