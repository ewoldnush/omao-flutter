import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/data/controller_debug_waveform_presets.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';

const _baselinePath =
    'test/features/controller/fixtures/controller_waveform_output_baseline.json';

void main() {
  Logger.level = Level.off;

  late Map<String, dynamic> baseline;
  late List<Map<String, dynamic>> presetBaselines;
  late List<Waveform> currentPresets;

  setUpAll(() {
    baseline =
        jsonDecode(File(_baselinePath).readAsStringSync())
            as Map<String, dynamic>;
    presetBaselines =
        (baseline['presets'] as List).cast<Map<String, dynamic>>();
    currentPresets = [
      ...ControllerDebugWaveformPresets.buildSwingWaveforms(),
      ...ControllerDebugWaveformPresets.buildVibrationWaveforms(),
    ];
  });

  test('controller.waves.consistency.01', () {
    expect(baseline['schemaVersion'], 1);
    expect(
      baseline['sendIntervalMs'],
      BleSignalSender.sendInterval.inMilliseconds,
    );
    expect(presetBaselines, hasLength(24));
    expect(currentPresets, hasLength(presetBaselines.length));

    for (var index = 0; index < presetBaselines.length; index++) {
      final expected = presetBaselines[index];
      final actual = currentPresets[index];
      final identity = '${actual.channel.name}/${actual.name}';

      expect(actual.name, expected['name'], reason: '$identity name');
      expect(
        actual.channel.name,
        expected['channel'],
        reason: '$identity channel',
      );
      expect(
        actual.durationMs,
        expected['durationMs'],
        reason: '$identity durationMs',
      );
      expect(
        actual.signalIntervalMs,
        expected['signalIntervalMs'],
        reason: '$identity signalIntervalMs',
      );
      expect(
        actual.signalDelayMs,
        expected['signalDelayMs'],
        reason: '$identity signalDelayMs',
      );
      expect(
        actual.isBuiltIn,
        expected['isBuiltIn'],
        reason: '$identity isBuiltIn',
      );
      expect(
        [
          for (final keyframe in actual.keyframes)
            [keyframe.timeMs, keyframe.value],
        ],
        expected['keyframes'],
        reason: '$identity keyframes',
      );
    }
  });

  testWidgets('controller.waves.consistency.02', (tester) async {
    final strengths = (baseline['uiStrengths'] as List).cast<int>();

    for (var index = 0; index < presetBaselines.length; index++) {
      final expectedPreset = presetBaselines[index];
      final waveform = currentPresets[index];
      final traces = expectedPreset['traces'] as Map<String, dynamic>;

      for (final strength in strengths) {
        final harness = await _OutputHarness.create();
        harness.start(
          swingWaveform:
              waveform.channel == WaveformChannel.swing ? waveform : null,
          vibrationWaveform:
              waveform.channel == WaveformChannel.vibration ? waveform : null,
          swingIntensity:
              waveform.channel == WaveformChannel.swing ? strength : 0,
          vibrationIntensity:
              waveform.channel == WaveformChannel.vibration ? strength : 0,
        );

        final actualWrites = await _recordTimedWrites(
          tester: tester,
          harness: harness,
          durationMs: waveform.durationMs,
        );

        final expectedWrites = (traces['$strength'] as List).cast<String>();
        expect(
          actualWrites,
          expectedWrites,
          reason:
              '${waveform.channel.name}/${waveform.name} '
              'strength=$strength',
        );

        harness.stop();
        await tester.pump(BleSignalSender.sendInterval);
        expect(
          harness.payloads.last,
          baseline['stopPayload'],
          reason: '${waveform.name} must finish with the approved idle packet',
        );
        expect(
          harness.payloads,
          hasLength(expectedWrites.length + 1),
          reason: '${waveform.name} must send the idle packet only once',
        );
        harness.dispose();
      }
    }
  });

  testWidgets('controller.waves.consistency.03', (tester) async {
    final waveformsByIdentity = {
      for (final waveform in currentPresets)
        '${waveform.channel.name}/${waveform.name}': waveform,
    };
    final combinedCases =
        (baseline['combinedCases'] as List).cast<Map<String, dynamic>>();

    for (final expected in combinedCases) {
      final swingName = expected['swingWaveform'] as String;
      final vibrationName = expected['vibrationWaveform'] as String;
      final harness = await _OutputHarness.create();
      harness.start(
        swingWaveform: waveformsByIdentity['swing/$swingName'],
        vibrationWaveform: waveformsByIdentity['vibration/$vibrationName'],
        swingIntensity: expected['swingIntensity'] as int,
        vibrationIntensity: expected['vibrationIntensity'] as int,
      );

      final actualWrites = await _recordTimedWrites(
        tester: tester,
        harness: harness,
        durationMs: expected['durationMs'] as int,
      );

      expect(
        actualWrites,
        (expected['payloads'] as List).cast<String>(),
        reason:
            '$swingName@${expected['swingIntensity']} + '
            '$vibrationName@${expected['vibrationIntensity']}',
      );
      harness.dispose();
    }
  });

  testWidgets('controller.waves.consistency.04', (tester) async {
    final waveform = currentPresets.first;
    final harness = await _OutputHarness.create();
    harness.start(
      swingWaveform: waveform,
      vibrationWaveform: null,
      swingIntensity: 100,
      vibrationIntensity: 0,
    );

    final firstWriteDelayMs = baseline['firstWriteDelayMs'] as int;
    await tester.pump(Duration(milliseconds: firstWriteDelayMs - 1));
    expect(harness.payloads, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    final expectedFirstWrite =
        ((presetBaselines.first['traces'] as Map)['100'][0] as String)
            .split(':')
            .last;
    expect(harness.payloads, [expectedFirstWrite]);
    harness.dispose();
  });
}

Future<List<String>> _recordTimedWrites({
  required WidgetTester tester,
  required _OutputHarness harness,
  required int durationMs,
}) async {
  final writes = <String>[];
  final intervalMs = BleSignalSender.sendInterval.inMilliseconds;
  for (
    var elapsedMs = intervalMs;
    elapsedMs <= durationMs + intervalMs;
    elapsedMs += intervalMs
  ) {
    final previousCount = harness.payloads.length;
    await tester.pump(BleSignalSender.sendInterval);
    for (var index = previousCount; index < harness.payloads.length; index++) {
      writes.add('$elapsedMs:${harness.payloads[index]}');
    }
  }
  return writes;
}

class _OutputHarness {
  _OutputHarness._()
    : manager = _RecordingBleConnectionManager(),
      protocol = BleDeviceProtocol() {
    arbitrator = BleSignalArbitrator.forTestTarget(
      transport: manager,
      profile: LegacyDualMotorBleDeviceProfile(),
    );
    // Payload baselines describe normal output from an authenticated session.
    arbitrator.activateSessionOutput();
    outputPort = DeviceSessionSignalOutputPort(
      target: const DeviceSignalControlTarget(
        logicalDeviceId: 'test-logical-device',
        connectionSessionId: 1,
      ),
      arbitrator: arbitrator,
    );
    player = WaveformPlayerService(outputPort: outputPort);
  }

  static Future<_OutputHarness> create() async {
    final harness = _OutputHarness._();
    final acquired = await harness.arbitrator.acquire(
      const BleOutputOwner('preset'),
      exclusive: false,
      target: _testTarget,
    );
    harness.outputPort.bindLease(
      DeviceSessionSignalOutputPort.presetProducer,
      (acquired as BleOutputLeaseGranted).lease,
    );
    return harness;
  }

  final _RecordingBleConnectionManager manager;
  final BleDeviceProtocol protocol;
  late final BleSignalArbitrator arbitrator;
  late final DeviceSessionSignalOutputPort outputPort;
  late final WaveformPlayerService player;

  List<String> get payloads => manager.payloads;

  void start({
    required Waveform? swingWaveform,
    required Waveform? vibrationWaveform,
    required int swingIntensity,
    required int vibrationIntensity,
  }) {
    player.update(
      swingWaveform: swingWaveform,
      vibrationWaveform: vibrationWaveform,
      swingIntensity: swingIntensity,
      vibrationIntensity: vibrationIntensity,
    );
  }

  void stop() => player.stop();

  void dispose() {
    player.dispose();
    outputPort.dispose();
    arbitrator.dispose();
    manager.dispose();
  }
}

const _testTarget = BleDeviceOutputTarget(
  logicalDeviceId: 'test-logical-device',
  connectionSessionId: 1,
);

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
