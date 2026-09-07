import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/db_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段四 4.2：配置常用波形页面的渲染与简单操作。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'controller.waveformeditor.basic.01: swing and vibration tabs render',
    ($) async {
      await _openWaveformEditor($);

      await $.waitForSemanticsId('controller.waveform.channel.swing');
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformCommonItemFor(0, 0),
      );
      $.expectSemanticsIdSelected(
        'controller.waveform.channel.swing',
        selected: true,
      );

      await $.tapById('controller.waveform.channel.vibration');
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformCommonItemFor(0, 0),
      );
      $.expectSemanticsIdSelected(
        'controller.waveform.channel.vibration',
        selected: true,
      );
      $.expectSemanticsIdSelected(
        'controller.waveform.channel.swing',
        selected: false,
      );
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.basic.02: common waveforms have three pages and twelve slots',
    ($) async {
      await _openWaveformEditor($);

      final pageView = find.byType(PageView).first;
      for (var page = 0; page < 3; page++) {
        await $.waitForSemanticsId(
          SemanticsIds.controllerWaveformCommonPageFor(page),
        );
        for (var index = 0; index < 4; index++) {
          await $.waitForSemanticsId(
            SemanticsIds.controllerWaveformCommonItemFor(page, index),
          );
        }
        $.expectSemanticsIdSelected(
          SemanticsIds.controllerWaveformCommonPageFor(page),
          selected: true,
        );

        if (page < 2) {
          await $.tester.drag(pageView, const Offset(-320, 0));
          await $.tester.pump(const Duration(milliseconds: 350));
        }
      }
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.basic.03: waveform candidates scroll to the bottom',
    ($) async {
      await _openWaveformEditor($);

      final scrollable = find.descendant(
        of: $.semanticsId(
          SemanticsIds.controllerWaveformEditorCandidatesScroll,
        ),
        matching: find.byType(Scrollable),
      );
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformEditorCandidatesScroll,
      );
      expect(scrollable, findsOneWidget);
      final state = $.tester.state<ScrollableState>(scrollable);
      expect(state.position.maxScrollExtent, greaterThan(0));
      await $.scrollToEnd(scrollable);
      expect(state.position.pixels, closeTo(state.position.maxScrollExtent, 1));
    },
    skip: skipUnlessHome,
  );

  patrolTest(
    'controller.waveformeditor.basic.04: canceling new waveform does not add one',
    ($) async {
      final container = await _openWaveformEditor($);
      final before =
          await container.read(controllerRepositoryProvider).getAllWaveforms();

      await _scrollEditorCandidatesToEnd($);
      await $.tapById(SemanticsIds.controllerWaveformEditorPresetCreate);
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformEditorNewCancel,
      );
      await $.tapById(SemanticsIds.controllerWaveformEditorNewCancel);
      await $.waitForSemanticsId(
        SemanticsIds.controllerWaveformEditorPresetCreate,
      );

      final after =
          await container.read(controllerRepositoryProvider).getAllWaveforms();
      expect(
        after.map((waveform) => waveform.id),
        orderedEquals(before.map((waveform) => waveform.id)),
      );
    },
    skip: skipUnlessHome,
  );
}

Future<ProviderContainer> _openWaveformEditor(
  PatrolIntegrationTester $, {
  WaveformChannel channel = WaveformChannel.swing,
}) async {
  final manager = _FakeConnectedBleManager();
  final container = await PatrolAppLauncher.launchHome(
    $,
    activateTestUser: true,
    overrides: [bleConnectionManagerProvider.overrideWithValue(manager)],
  );
  await ControllerSeed.seedBinding(container);
  await $.tapById(SemanticsIds.homeMenuController);
  await $.waitForSemanticsId(SemanticsIds.controllerSwingWaveformSettings);
  await $.tapById(
    channel == WaveformChannel.swing
        ? SemanticsIds.controllerSwingWaveformSettings
        : SemanticsIds.controllerVibrationWaveformSettings,
  );
  await $.waitForSemanticsId(
    channel == WaveformChannel.swing
        ? 'controller.waveform.channel.swing'
        : 'controller.waveform.channel.vibration',
  );
  return container;
}

Future<void> _scrollEditorCandidatesToEnd(PatrolIntegrationTester $) async {
  await $.waitForSemanticsId(
    SemanticsIds.controllerWaveformEditorCandidatesScroll,
  );
  final scrollable = find.descendant(
    of: $.semanticsId(SemanticsIds.controllerWaveformEditorCandidatesScroll),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  expect(scrollable, findsOneWidget);
  await $.scrollToEnd(scrollable);
  await $.waitForSemanticsId(SemanticsIds.controllerWaveformEditorPresetCreate);
}

class _FakeConnectedBleManager extends BleConnectionManager {
  _FakeConnectedBleManager()
    : _device = const BleDevice(
        id: 'patrol-waveform-editor-device',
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
