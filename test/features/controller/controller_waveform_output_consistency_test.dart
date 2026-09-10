import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/data/controller_debug_waveform_presets.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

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

  group('controller.waves.consistency', () {
    test(
      'controller.waves.consistency.01: preset definitions remain unchanged',
      () {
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
      },
    );

    testWidgets(
      'controller.waves.consistency.02: all full-cycle BLE payloads match',
      (tester) async {
        final strengths = (baseline['uiStrengths'] as List).cast<int>();

        for (var index = 0; index < presetBaselines.length; index++) {
          final expectedPreset = presetBaselines[index];
          final waveform = currentPresets[index];
          final traces = expectedPreset['traces'] as Map<String, dynamic>;

          for (final strength in strengths) {
            final harness = _OutputHarness();
            harness.start(
              swingWaveform:
                  waveform.channel == WaveformChannel.swing ? waveform : null,
              vibrationWaveform:
                  waveform.channel == WaveformChannel.vibration
                      ? waveform
                      : null,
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
              reason:
                  '${waveform.name} must finish with the approved idle packet',
            );
            expect(
              harness.payloads,
              hasLength(expectedWrites.length + 1),
              reason: '${waveform.name} must send the idle packet only once',
            );
            harness.dispose();
          }
        }
      },
    );

    testWidgets(
      'controller.waves.consistency.03: combined channel payloads match',
      (tester) async {
        final waveformsByIdentity = {
          for (final waveform in currentPresets)
            '${waveform.channel.name}/${waveform.name}': waveform,
        };
        final combinedCases =
            (baseline['combinedCases'] as List).cast<Map<String, dynamic>>();

        for (final expected in combinedCases) {
          final swingName = expected['swingWaveform'] as String;
          final vibrationName = expected['vibrationWaveform'] as String;
          final harness = _OutputHarness();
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
      },
    );

    testWidgets(
      'controller.waves.consistency.04: first write timing remains unchanged',
      (tester) async {
        final waveform = currentPresets.first;
        final harness = _OutputHarness();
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
      },
    );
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
  _OutputHarness()
    : manager = _RecordingBleConnectionManager(),
      protocol = BleDeviceProtocol() {
    sender = BleSignalSender(manager, protocol);
    arbitrator = BleSignalArbitrator(sender, manager);
    // Payload baselines describe normal output from an authenticated session.
    arbitrator.activateSessionOutput();
    arbitrator.authorizeSource(SignalSource.preset);
    player = WaveformPlayerService(arbitrator);
  }

  final _RecordingBleConnectionManager manager;
  final BleDeviceProtocol protocol;
  late final BleSignalSender sender;
  late final BleSignalArbitrator arbitrator;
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
    arbitrator.dispose();
    manager.dispose();
  }
}

class _RecordingBleConnectionManager extends BleConnectionManager {
  final List<String> payloads = [];
  var _discardInitialAuthorizationStop = true;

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
    if (_discardInitialAuthorizationStop) {
      _discardInitialAuthorizationStop = false;
      return true;
    }
    payloads.add(
      payload
          .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join(),
    );
    return true;
  }
}
