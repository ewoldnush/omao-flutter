import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/data/seeds/controller_seed.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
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

  patrolTest(
    'controller.waveformeditor.basic.05: playing waveforms stay selected after common presets are changed',
    ($) async {
      final controller = PatrolOverrides.controllerOffline(
        connected: true,
        apiClient: _successfulApiClient(),
      );
      final container = await PatrolTestContext.startHomeContainer(
        $,
        caseId: 'controller.waveformeditor.basic.05',
        overrides: controller.overrides,
      );
      final fixture = await _seedLongChainFixture(container);
      await ControllerSeed.seedBinding(container);

      await $.tapById(SemanticsIds.homeMenuController);
      await $.waitForSemanticsId(SemanticsIds.controllerSwingStrength);
      await _selectControllerWaveform(
        $,
        channel: 'swing',
        page: fixture.swing.page,
        index: 1,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerSwingStrength,
        index: 2,
        expectedValue: '中',
      );

      await _scrollControllerToVibration($);
      await _selectControllerWaveform(
        $,
        channel: 'vibration',
        page: fixture.vibration.page,
        index: 1,
      );
      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerVibrationStrength,
      );
      await _selectStrength(
        $,
        SemanticsIds.controllerVibrationStrength,
        index: 3,
        expectedValue: '强',
      );

      await _changeCurrentChannelPresets(
        $,
        settingsIdentifier: SemanticsIds.controllerSwingWaveformSettings,
        channelIdentifier: 'controller.waveform.channel.swing',
        fixture: fixture.swing,
      );

      await _scrollControllerToVibration($);
      await _changeCurrentChannelPresets(
        $,
        settingsIdentifier: SemanticsIds.controllerVibrationWaveformSettings,
        channelIdentifier: 'controller.waveform.channel.vibration',
        fixture: fixture.vibration,
      );

      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerWaveformItemFor('swing', fixture.swing.page, 0),
      );
      _expectControllerWaveform(
        $,
        channel: 'swing',
        page: fixture.swing.page,
        expectedName: fixture.swing.playingName,
      );

      await _scrollControllerToVibration($);
      await _scrollControllerUntilVisible(
        $,
        SemanticsIds.controllerWaveformItemFor(
          'vibration',
          fixture.vibration.page,
          0,
        ),
      );
      _expectControllerWaveform(
        $,
        channel: 'vibration',
        page: fixture.vibration.page,
        expectedName: fixture.vibration.playingName,
      );
    },
    skip: skipUnlessHome,
  );
}

const _playingWaveformError = '当前波形正在播放，请先停止后再操作';

class _ChannelFixture {
  const _ChannelFixture({
    required this.playingId,
    required this.playingName,
    required this.previousId,
    required this.addedId,
    required this.page,
  });

  final int playingId;
  final String playingName;
  final int previousId;
  final int addedId;
  final int page;
}

class _LongChainFixture {
  const _LongChainFixture({required this.swing, required this.vibration});

  final _ChannelFixture swing;
  final _ChannelFixture vibration;
}

Future<_LongChainFixture> _seedLongChainFixture(
  ProviderContainer container,
) async {
  final repository = container.read(controllerRepositoryProvider);
  await repository.initializeOfficialCatalog();
  final waveforms = await repository.getAllWaveforms();

  Future<_ChannelFixture> seedChannel(
    WaveformChannel channel, {
    required int page,
  }) async {
    final configuredCount = (page + 1) * 4;
    final official = waveforms
        .where(
          (waveform) =>
              waveform.channel == channel &&
              waveform.effectiveKind == WaveformKind.official,
        )
        .take(configuredCount)
        .toList(growable: false);
    expect(official, hasLength(configuredCount));

    final addedId = await repository.saveWaveform(
      Waveform(
        id: 0,
        name: 'Patrol新增${channel == WaveformChannel.swing ? '摇摆' : '震动'}波形',
        channel: channel,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 50)],
      ),
    );
    await repository.replaceFavoriteSlotsForChannel(channel, [
      for (var slot = 0; slot < configuredCount; slot++)
        FavoriteSlot(
          channel: channel,
          page: slot ~/ 4,
          index: slot % 4,
          waveformId: official[slot].id,
        ),
    ]);
    final playingOffset = page * 4 + 1;
    return _ChannelFixture(
      playingId: official[playingOffset].id,
      playingName: official[playingOffset].name,
      previousId: official[page * 4].id,
      addedId: addedId,
      page: page,
    );
  }

  final swing = await seedChannel(WaveformChannel.swing, page: 1);
  final vibration = await seedChannel(WaveformChannel.vibration, page: 2);
  container.invalidate(waveformsProvider);
  container.invalidate(favoriteSlotsProvider);
  return _LongChainFixture(swing: swing, vibration: vibration);
}

ApiClient _successfulApiClient() {
  final dio =
      Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              // 控制页进入时会 GET 拉取远端配置。空的 code=0 响应会被同步层
              // 视为合法空配置，覆盖本用例预置的本地槽位；让它走真实的
              // 失败回退分支即可保留本地数据。保存配置的 POST 则正常返回成功。
              if (options.method == 'GET') {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                  ),
                );
                return;
              }
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: const {'code': 0},
                ),
              );
            },
          ),
        );
  return ApiClient(dio);
}

Future<void> _changeCurrentChannelPresets(
  PatrolIntegrationTester $, {
  required String settingsIdentifier,
  required String channelIdentifier,
  required _ChannelFixture fixture,
}) async {
  await _scrollControllerUntilVisible($, settingsIdentifier);
  await $.tapById(settingsIdentifier);
  await $.waitForSemanticsId(channelIdentifier);
  await _switchToCommonWaveformPage($, fixture.page);
  $.expectSemanticsIdSelected(
    SemanticsIds.controllerWaveformCommonPageFor(fixture.page),
    selected: true,
  );
  await $.waitForSemanticsId(
    'controller.waveform.common.remove.${fixture.playingId}',
  );

  await $.tapById('controller.waveform.common.remove.${fixture.playingId}');
  await $.waitUntilVisible(find.text(_playingWaveformError));
  await $.tester.pump(const Duration(seconds: 2));

  await $.tapById('controller.waveform.common.remove.${fixture.previousId}');
  await $.waitForSemanticsId(
    SemanticsIds.controllerWaveformCommonItemFor(fixture.page, 0),
  );
  expect(
    $.semanticsIdLabel(
      SemanticsIds.controllerWaveformCommonItemFor(fixture.page, 0),
    ),
    '常用波形${fixture.playingName}',
  );

  await _scrollEditorCandidatesUntil(
    $,
    'controller.waveform.preset.add.${fixture.addedId}',
  );
  await $.tapById('controller.waveform.preset.add.${fixture.addedId}');
  await $.waitForSemanticsId(
    SemanticsIds.controllerWaveformCommonItemFor(fixture.page, 3),
  );

  await $.tapById('controller.waveform.edit.save');
  await $.waitForSemanticsId(SemanticsIds.controllerConnectionStatus);
  await $.tester.pump(const Duration(seconds: 2));
}

Future<void> _switchToCommonWaveformPage(
  PatrolIntegrationTester $,
  int targetPage,
) async {
  if (targetPage == 0) return;
  final pageIndicator = SemanticsIds.controllerWaveformCommonPageFor(
    targetPage,
  );
  await $.tapById(pageIndicator);
  await $.tester.pump(const Duration(milliseconds: 300));
  await $.waitForSemanticsId(
    SemanticsIds.controllerWaveformCommonItemFor(targetPage, 1),
  );
}

Future<void> _scrollEditorCandidatesUntil(
  PatrolIntegrationTester $,
  String identifier,
) async {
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
  await $.scrollUntilSemanticsIdVisible(identifier, scrollable);
}

Future<void> _selectControllerWaveform(
  PatrolIntegrationTester $, {
  required String channel,
  required int page,
  required int index,
}) async {
  final pageIdentifier = SemanticsIds.controllerWaveformPageFor(channel, page);
  // “设置”按钮在卡片顶端；页码圆点在卡片底部。先把圆点滚入视口，
  // 再点击，避免在长页面中命中已构建但被裁剪的语义节点。
  await _scrollControllerUntilVisible($, pageIdentifier);
  await $.tapById(pageIdentifier);
  $.expectSemanticsIdSelected(pageIdentifier, selected: true);
  final identifier = SemanticsIds.controllerWaveformItemFor(
    channel,
    page,
    index,
  );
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

Future<void> _scrollControllerToVibration(PatrolIntegrationTester $) async {
  await _scrollControllerUntilVisible(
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
  if (target.evaluate().isNotEmpty && $.tester.getTopLeft(target).dy < 0) {
    final state = $.tester.state<ScrollableState>(scrollable);
    state.position.jumpTo(0);
    await $.tester.pump();
  }
  await $.scrollUntilSemanticsIdVisible(identifier, scrollable);
}

void _expectControllerWaveform(
  PatrolIntegrationTester $, {
  required String channel,
  required int page,
  required String expectedName,
}) {
  final selected = SemanticsIds.controllerWaveformItemFor(channel, page, 0);
  $.expectSemanticsIdSelected(selected, selected: true);
  expect($.semanticsIdLabel(selected), expectedName);
}

Future<ProviderContainer> _openWaveformEditor(
  PatrolIntegrationTester $, {
  WaveformChannel channel = WaveformChannel.swing,
}) async {
  final controller = PatrolOverrides.controllerOffline(connected: true);
  final container = await PatrolTestContext.startHomeContainer(
    $,
    caseId: 'controller.waveformeditor.basic',
    overrides: controller.overrides,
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

// Legacy helper retained temporarily for historical fixture comparison; no flow uses it.
// ignore: unused_element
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
