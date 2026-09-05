import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/screens/new_waveform_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_database.dart';

void main() {
  testWidgets('controller.waveform.custom.empty-name-does-not-save', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final database = TestDatabase();
    addTearDown(database.close);
    final repository = ControllerRepositoryImpl(
      database.db.controllerDao,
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

  testWidgets('controller.waveform.custom.mapping-preserves-input', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final database = TestDatabase();
    addTearDown(database.close);
    final repository = ControllerRepositoryImpl(
      database.db.controllerDao,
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
    final arbitrator = BleSignalArbitrator(
      BleSignalSender(manager, BleDeviceProtocol()),
      manager,
    );
    final player = WaveformPlayerService(arbitrator);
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
    arbitrator.dispose();
  });
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final List<String> payloads = [];

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  Stream<BleConnectionState> get connectionStateStream => const Stream.empty();

  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    payloads.add(
      payload
          .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(),
    );
    return true;
  }
}
