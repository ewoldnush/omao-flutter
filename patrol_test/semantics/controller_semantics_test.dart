import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/db_seed.dart';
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

      final pageViews = find.byType(PageView);
      await $.tester.drag(pageViews.at(0), const Offset(-280, 0));
      await $.tester.pump(const Duration(milliseconds: 300));
      $.expectSemanticsIdSelected(swingPageOne, selected: true);

      await _ensureControllerTargetVisible($, vibrationPageOne);
      await $.waitForSemanticsId(vibrationPageOne);
      await $.tester.drag(pageViews.at(1), const Offset(-280, 0));
      await $.tester.pump(const Duration(milliseconds: 300));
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
    'controller.basic.08: selected waveform pages and items persist after returning',
    ($) async {
      const selectedPage = 1;
      const selectedItem = 1;
      await _launchConnectedController($);

      await _switchToWaveformPage($, pageViewIndex: 0, page: selectedPage);
      await _selectWaveform($, 'swing', selectedPage, selectedItem);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor(
          'swing',
          selectedPage,
          selectedItem,
        ),
        selected: true,
      );

      await _scrollControllerToEnd($);
      await _switchToWaveformPage($, pageViewIndex: 1, page: selectedPage);
      await _selectWaveform($, 'vibration', selectedPage, selectedItem);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor(
          'vibration',
          selectedPage,
          selectedItem,
        ),
        selected: true,
      );

      await $.tapById(SemanticsIds.controllerScreenBack);
      await $.waitForSemanticsId(SemanticsIds.homeMenuController);
      await $.tapById(SemanticsIds.homeMenuController);

      final swingPage = SemanticsIds.controllerWaveformPageFor(
        'swing',
        selectedPage,
      );
      await $.waitForSemanticsId(swingPage);
      $.expectSemanticsIdSelected(swingPage, selected: true);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor(
          'swing',
          selectedPage,
          selectedItem,
        ),
        selected: true,
      );

      await _scrollControllerToEnd($);
      final vibrationPage = SemanticsIds.controllerWaveformPageFor(
        'vibration',
        selectedPage,
      );
      await $.waitForSemanticsId(vibrationPage);
      $.expectSemanticsIdSelected(vibrationPage, selected: true);
      $.expectSemanticsIdSelected(
        SemanticsIds.controllerWaveformItemFor(
          'vibration',
          selectedPage,
          selectedItem,
        ),
        selected: true,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.basic.09: selected strengths persist after configuration and returning',
    ($) async {
      await _launchConnectedController($);
      await _selectStrength(
        $,
        SemanticsIds.controllerSwingStrength,
        index: 2,
        expectedValue: '中',
      );

      await _scrollControllerToEnd($);
      await _selectStrength(
        $,
        SemanticsIds.controllerVibrationStrength,
        index: 3,
        expectedValue: '强',
      );

      await $.tapById(SemanticsIds.controllerVibrationWaveformSettings);
      await $.waitForSemanticsId('controller.waveform.edit.cancel');
      await $.tapById('controller.waveform.edit.cancel');
      await $.waitForSemanticsId(SemanticsIds.controllerVibrationStrength);

      await $.tester.ensureVisible(
        $.semanticsId(SemanticsIds.controllerScreenBack),
      );
      await $.tapById(SemanticsIds.controllerScreenBack);
      await $.waitForSemanticsId(SemanticsIds.homeMenuController);
      await $.tapById(SemanticsIds.homeMenuController);

      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
      _expectStrengthValue($, SemanticsIds.controllerSwingStrength, '中');
      await _scrollControllerToEnd($);
      _expectStrengthValue($, SemanticsIds.controllerVibrationStrength, '强');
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
  await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
}

Future<void> _selectWaveform(
  PatrolIntegrationTester $,
  String channel,
  int page,
  int index,
) async {
  await $.tapById(SemanticsIds.controllerWaveformItemFor(channel, page, index));
  await $.tester.pump(const Duration(milliseconds: 300));
}

Future<void> _switchToWaveformPage(
  PatrolIntegrationTester $, {
  required int pageViewIndex,
  required int page,
}) async {
  final pageView = find.byType(PageView).at(pageViewIndex);
  await $.tester.ensureVisible(pageView);
  await $.tester.pump();
  await $.tester.drag(pageView, const Offset(-280, 0));
  await $.tester.pump(const Duration(milliseconds: 300));
  await $.waitForSemanticsId(
    SemanticsIds.controllerWaveformPageFor(
      pageViewIndex == 0 ? 'swing' : 'vibration',
      page,
    ),
  );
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
  await $.waitForSemanticsId(identifier);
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
  await $.waitForSemanticsId(SemanticsIds.controllerContentScroll);
  final scrollable = find.descendant(
    of: $.semanticsId(SemanticsIds.controllerContentScroll),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  expect(scrollable, findsOneWidget);
  await $.scrollToEnd(scrollable);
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
