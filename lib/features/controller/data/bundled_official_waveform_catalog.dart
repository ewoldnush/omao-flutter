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
