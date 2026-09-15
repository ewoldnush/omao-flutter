import 'dart:convert';
import 'dart:io';

import 'package:omao_app/core/bluetooth/ble_device_protocol.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/features/controller/data/controller_debug_waveform_presets.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/waveform_strength_policy.dart';

const _confirmation = '--replace-approved-baseline';
const _outputPath =
    'test/features/controller/fixtures/controller_waveform_output_baseline.json';
const _sendIntervalMs = 200;
const _firstWriteDelayMs = 400;
const _uiStrengths = [33, 66, 100];

void main(List<String> arguments) {
  if (!arguments.contains(_confirmation)) {
    stderr.writeln(
      'Refusing to replace the approved controller waveform baseline.\n'
      'Run with $_confirmation only when the expected user experience is '
      'intentionally being re-baselined.',
    );
    exitCode = 64;
    return;
  }

  final swingWaveforms = ControllerDebugWaveformPresets.buildSwingWaveforms();
  final vibrationWaveforms =
      ControllerDebugWaveformPresets.buildVibrationWaveforms();
  final allWaveforms = [...swingWaveforms, ...vibrationWaveforms];

  final baseline = <String, Object>{
    'schemaVersion': 1,
    'contract':
        'Approved pre-architecture-change BLE payload output. Do not '
        'regenerate for refactors.',
    'sendIntervalMs': _sendIntervalMs,
    'firstWriteDelayMs': _firstWriteDelayMs,
    'uiStrengths': _uiStrengths,
    'stopPayload': '000000C800',
    'presets': allWaveforms.map(_buildPresetBaseline).toList(growable: false),
    'combinedCases': [
      _buildCombinedBaseline(
        swingWaveform: swingWaveforms.first,
        vibrationWaveform: vibrationWaveforms.first,
        swingIntensity: 33,
        vibrationIntensity: 66,
      ),
      _buildCombinedBaseline(
        swingWaveform: swingWaveforms.first,
        vibrationWaveform: vibrationWaveforms.first,
        swingIntensity: 66,
        vibrationIntensity: 33,
      ),
      _buildCombinedBaseline(
        swingWaveform: swingWaveforms.first,
        vibrationWaveform: vibrationWaveforms.first,
        swingIntensity: 100,
        vibrationIntensity: 100,
      ),
    ],
  };

  final output = File(_outputPath);
  output.parent.createSync(recursive: true);
  output.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(baseline)}\n',
  );
  stdout.writeln('Wrote approved baseline to $_outputPath');
}

Map<String, Object> _buildPresetBaseline(Waveform waveform) {
  return {
    ..._waveformDefinition(waveform),
    'traces': <String, Object>{
      for (final intensity in _uiStrengths)
        '$intensity': _buildPayloadTrace(
          swingWaveform:
              waveform.channel == WaveformChannel.swing ? waveform : null,
          vibrationWaveform:
              waveform.channel == WaveformChannel.vibration ? waveform : null,
          swingIntensity:
              waveform.channel == WaveformChannel.swing ? intensity : 0,
          vibrationIntensity:
              waveform.channel == WaveformChannel.vibration ? intensity : 0,
          durationMs: waveform.durationMs,
        ),
    },
  };
}

Map<String, Object> _buildCombinedBaseline({
  required Waveform swingWaveform,
  required Waveform vibrationWaveform,
  required int swingIntensity,
  required int vibrationIntensity,
}) {
  final durationMs = _leastCommonMultiple(
    swingWaveform.durationMs,
    vibrationWaveform.durationMs,
  );
  return {
    'swingWaveform': swingWaveform.name,
    'vibrationWaveform': vibrationWaveform.name,
    'swingIntensity': swingIntensity,
    'vibrationIntensity': vibrationIntensity,
    'durationMs': durationMs,
    'payloads': _buildPayloadTrace(
      swingWaveform: swingWaveform,
      vibrationWaveform: vibrationWaveform,
      swingIntensity: swingIntensity,
      vibrationIntensity: vibrationIntensity,
      durationMs: durationMs,
    ),
  };
}

Map<String, Object> _waveformDefinition(Waveform waveform) {
  return {
    'name': waveform.name,
    'channel': waveform.channel.name,
    'durationMs': waveform.durationMs,
    'signalIntervalMs': waveform.signalIntervalMs,
    'signalDelayMs': waveform.signalDelayMs,
    'isBuiltIn': waveform.isBuiltIn,
    'keyframes': [
      for (final keyframe in waveform.keyframes)
        [keyframe.timeMs, keyframe.value],
    ],
  };
}

List<String> _buildPayloadTrace({
  required Waveform? swingWaveform,
  required Waveform? vibrationWaveform,
  required int swingIntensity,
  required int vibrationIntensity,
  required int durationMs,
}) {
  final protocol = BleDeviceProtocol();
  final writes = <String>[];
  var playerElapsedMs = 0;
  var senderRunning = false;
  var nextSenderTickMs = 0;

  // This deliberately models the current two-timer behavior. The player timer
  // updates first at each shared 200ms boundary. BleSignalSender stops after an
  // idle [0, 0] packet and is restarted by a later player update, so idle
  // regions currently produce a different write cadence. That behavior is part
  // of this one-time pre-architecture-change compatibility baseline.
  for (
    var clockMs = _sendIntervalMs;
    clockMs <= durationMs + _sendIntervalMs;
    clockMs += _sendIntervalMs
  ) {
    final signal = BleSignal(
      swing: _sample(swingWaveform, playerElapsedMs, swingIntensity),
      vibration: _sample(
        vibrationWaveform,
        playerElapsedMs,
        vibrationIntensity,
      ),
      source: SignalSource.preset,
    );
    playerElapsedMs += _sendIntervalMs;

    if (!senderRunning) {
      senderRunning = true;
      nextSenderTickMs = clockMs + _sendIntervalMs;
    }
    if (nextSenderTickMs != clockMs) {
      continue;
    }

    writes.add('$clockMs:${_toHex(protocol.encodeSignal(signal))}');
    if (signal.swing == 0 && signal.vibration == 0) {
      senderRunning = false;
    } else {
      nextSenderTickMs += _sendIntervalMs;
    }
  }
  return writes;
}

String _toHex(Iterable<int> bytes) {
  return bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join();
}

int _sample(Waveform? waveform, int elapsedMs, int intensity) {
  if (waveform == null || intensity == 0) {
    return 0;
  }
  final positionMs =
      waveform.durationMs > 0 ? elapsedMs % waveform.durationMs : 0;
  final value = _interpolate(waveform.keyframes, positionMs);
  return WaveformStrengthPolicy.applyStrengthMode(
    waveformValue: value,
    intensity: intensity,
  );
}

int _interpolate(List<WaveformKeyframe> keyframes, int positionMs) {
  if (keyframes.isEmpty) {
    return 50;
  }
  if (keyframes.length == 1) {
    return keyframes.first.value;
  }
  if (positionMs <= keyframes.first.timeMs) {
    return keyframes.first.value;
  }
  if (positionMs >= keyframes.last.timeMs) {
    return keyframes.last.value;
  }

  for (var index = 0; index < keyframes.length - 1; index++) {
    final start = keyframes[index];
    final end = keyframes[index + 1];
    if (positionMs < start.timeMs || positionMs > end.timeMs) {
      continue;
    }
    final range = end.timeMs - start.timeMs;
    if (range == 0) {
      return start.value;
    }
    final progress = (positionMs - start.timeMs) / range;
    return (start.value + (end.value - start.value) * progress).round();
  }
  return keyframes.last.value;
}

int _leastCommonMultiple(int left, int right) {
  return left ~/ _greatestCommonDivisor(left, right) * right;
}

int _greatestCommonDivisor(int left, int right) {
  var a = left.abs();
  var b = right.abs();
  while (b != 0) {
    final remainder = a % b;
    a = b;
    b = remainder;
  }
  return a;
}
