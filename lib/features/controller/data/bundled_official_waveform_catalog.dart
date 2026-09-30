import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/models/waveform.dart';
import 'controller_debug_waveform_presets.dart';

/// Offline fallback for the official catalog. It intentionally assigns stable
/// keys independently of display names, so future remote updates can locate a
/// row without changing its local database id.
class BundledOfficialWaveformCatalog {
  const BundledOfficialWaveformCatalog._();

  /// Increment whenever bundled official waveform content changes. Existing
  /// installations compare this value with their persisted catalog rows.
  static const bundledContentRevision = 2;

  /// The bundled catalog is a cache source, not a runtime authority for an
  /// existing catalog. Persist this fingerprint with the initial cache so a
  /// later remote catalog implementation can compare sources without reading
  /// and rebuilding every official row on controller entry.
  static String get catalogHash {
    final canonical = buildAll()
        .map(
          (waveform) => {
            'key': waveform.officialKey,
            'channel': waveform.channel.name,
            'name': waveform.name,
            'durationMs': waveform.durationMs,
            'signalIntervalMs': waveform.signalIntervalMs,
            'signalDelayMs': waveform.signalDelayMs,
            'contentRevision': waveform.contentRevision,
            'keyframes': waveform.keyframes
                .map((keyframe) => [keyframe.timeMs, keyframe.value])
                .toList(growable: false),
          },
        )
        .toList(growable: false);
    return sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
  }

  static List<Waveform> buildForChannel(WaveformChannel channel) =>
      ControllerDebugWaveformPresets.buildForChannel(channel)
          .asMap()
          .entries
          .map(
            (entry) => entry.value.copyWith(
              kind: WaveformKind.official,
              officialKey: 'official.${channel.name}.${entry.key + 1}',
              contentRevision: bundledContentRevision,
              isBuiltIn: true,
            ),
          )
          .toList(growable: false);

  static List<Waveform> buildAll() => [
    ...buildForChannel(WaveformChannel.swing),
    ...buildForChannel(WaveformChannel.vibration),
  ];
}
