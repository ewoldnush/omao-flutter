import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_playback_registry.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

const _fixturePath =
    'test/features/controller/fixtures/custom_waveform_output_baseline.json';

void main() {
  test(
    'controller.waveform-player.registers-and-clears-actual-preset-output',
    () async {
      final registry = WaveformPlaybackRegistry();
      final harness = await _OutputHarness.create(playbackRegistry: registry);
      const swing = Waveform(
        id: 71,
        waveformKey: 'custom:swing-active',
        name: '摇摆播放中',
        channel: WaveformChannel.swing,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      const vibration = Waveform(
        id: 72,
        waveformKey: 'custom:vibration-active',
        name: '震动播放中',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
      );
      addTearDown(() {
        harness.dispose();
        registry.dispose();
      });

      harness.player.update(
        swingWaveform: swing,
        vibrationWaveform: vibration,
        swingIntensity: 20,
        vibrationIntensity: 60,
      );

      expect(
        registry.activities.map((activity) => activity.identity?.waveformId),
        [71, 72],
      );
      expect(
        registry.activities.every((activity) => activity.isActuallyOutputting),
        isTrue,
      );

      harness.player.update(
        swingWaveform: swing,
        vibrationWaveform: vibration,
        swingIntensity: 0,
        vibrationIntensity: 60,
      );
      expect(registry.activities, hasLength(1));
      expect(registry.activities.single.channel, WaveformChannel.vibration);

      harness.player.stop();
      expect(registry.activities, isEmpty);
    },
  );

  testWidgets(
    'controller.waveform-player.requires-output-lease-for-device-output',
    (tester) async {
      final manager = _RecordingBleConnectionManager();
      final arbitrator = BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
      );
      final outputPort = DeviceSessionSignalOutputPort(
        target: const DeviceSignalControlTarget(
          logicalDeviceId: 'test-logical-device',
          connectionSessionId: 1,
        ),
        arbitrator: arbitrator,
      );
      final player = WaveformPlayerService(outputPort: outputPort);

      arbitrator.activateSessionOutput();
      player.update(
        swingWaveform: const Waveform(
          id: 73,
          waveformKey: 'custom:unleased',
          name: '未授权输出',
          channel: WaveformChannel.swing,
          kind: WaveformKind.custom,
          isBuiltIn: false,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
        ),
        vibrationWaveform: null,
        swingIntensity: 100,
        vibrationIntensity: 0,
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(manager.payloads, isEmpty);
      player.dispose();
      outputPort.dispose();
      arbitrator.dispose();
    },
  );

  testWidgets('controller.waveform.custom.output-matches-baseline', (
    tester,
  ) async {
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
    final fixture =
        jsonDecode(File(_fixturePath).readAsStringSync())
            as Map<String, dynamic>;
    final definition = fixture['waveform'] as Map<String, dynamic>;
    final id = await repository.saveWaveform(
      Waveform(
        id: 0,
        waveformKey: 'custom:output-baseline-fixture',
        name: definition['name'] as String,
        channel: WaveformChannel.values.byName(definition['channel'] as String),
        durationMs: definition['durationMs'] as int,
        kind: WaveformKind.custom,
        isBuiltIn: false,
        keyframes: [
          for (final raw in (definition['keyframes'] as List))
            WaveformKeyframe(
              timeMs: (raw as List)[0] as int,
              value: raw[1] as int,
            ),
        ],
      ),
    );
    final waveform = await repository.getWaveformById(id);
    expect(waveform, isNotNull);

    final harness = await _OutputHarness.create();
    harness.player.update(
      swingWaveform: null,
      vibrationWaveform: waveform,
      swingIntensity: 0,
      vibrationIntensity: fixture['strength'] as int,
    );

    final writes = <String>[];
    for (var elapsedMs = 200; elapsedMs <= 1200; elapsedMs += 200) {
      final count = harness.payloads.length;
      await tester.pump(const Duration(milliseconds: 200));
      writes.addAll(
        harness.payloads.skip(count).map((payload) => '$elapsedMs:$payload'),
      );
    }

    expect(writes, (fixture['traces'] as List).cast<String>());
    harness.dispose();
  });

  testWidgets('controller.waveform-player.rebinds-to-exact-session-port', (
    tester,
  ) async {
    final first = await _OutputHarness.create(target: _testTarget);
    final second = await _OutputHarness.create(target: _replacementTarget);
    final player = first.player;
    const waveform = Waveform(
      id: 74,
      waveformKey: 'custom:rebind-session',
      name: '会话重绑',
      channel: WaveformChannel.vibration,
      kind: WaveformKind.custom,
      isBuiltIn: false,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
    );

    try {
      player.update(
        swingWaveform: null,
        vibrationWaveform: waveform,
        swingIntensity: 0,
        vibrationIntensity: 66,
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(first.payloads, isNotEmpty);

      player.bindOutputPort(second.outputPort);
      await tester.pump(const Duration(milliseconds: 450));
      final firstWritesAfterRebind = first.payloads.length;
      expect(second.payloads, isNotEmpty);

      await tester.pump(const Duration(milliseconds: 500));
      expect(first.payloads, hasLength(firstWritesAfterRebind));
      expect(second.payloads.last, '005000C800');
    } finally {
      first.dispose();
      second.dispose();
    }
  });
}

class _OutputHarness {
  _OutputHarness._({
    required this.target,
    WaveformPlaybackRegistry? playbackRegistry,
  }) {
    manager = _RecordingBleConnectionManager();
    arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
    arbitrator.activateSessionOutput();
    outputPort = DeviceSessionSignalOutputPort(
      target: DeviceSignalControlTarget(
        logicalDeviceId: target.logicalDeviceId,
        connectionSessionId: target.connectionSessionId,
      ),
      arbitrator: arbitrator,
    );
    player = WaveformPlayerService(
      outputPort: outputPort,
      playbackRegistry: playbackRegistry,
    );
  }

  static Future<_OutputHarness> create({
    BleDeviceOutputTarget target = _testTarget,
    WaveformPlaybackRegistry? playbackRegistry,
  }) async {
    final harness = _OutputHarness._(
      target: target,
      playbackRegistry: playbackRegistry,
    );
    final acquired = await harness.arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: target,
    );
    harness.outputPort.bindLease(
      DeviceSessionSignalOutputPort.presetProducer,
      (acquired as BleOutputLeaseGranted).lease,
    );
    return harness;
  }

  late final _RecordingBleConnectionManager manager;
  late final BleSignalArbitrator arbitrator;
  late final DeviceSessionSignalOutputPort outputPort;
  late final WaveformPlayerService player;
  final BleDeviceOutputTarget target;

  List<String> get payloads => manager.payloads;

  void dispose() {
    player.dispose();
    outputPort.dispose();
    arbitrator.dispose();
  }
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

const _replacementTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'replacement-logical-device',
  connectionSessionId: 2,
);

class _RecordingBleConnectionManager extends BleConnectionManager {
  _RecordingBleConnectionManager();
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
