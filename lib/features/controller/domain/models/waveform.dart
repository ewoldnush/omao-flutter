import 'package:freezed_annotation/freezed_annotation.dart';

part 'waveform.freezed.dart';
part 'waveform.g.dart';

enum WaveformChannel { swing, vibration }

/// Ownership of a waveform. Official content is catalog-managed; custom
/// content belongs to the user.
enum WaveformKind { official, custom }

@freezed
class Waveform with _$Waveform {
  const factory Waveform({
    required int id,
    required String name,
    required WaveformChannel channel,
    @Default(8000) int durationMs,
    @Default(200) int signalIntervalMs,
    @Default(0) int signalDelayMs,
    @Default(WaveformKind.official) WaveformKind kind,
    String? officialKey,
    int? contentRevision,
    @Deprecated('Use kind instead.') @Default(true) bool isBuiltIn,
    @Default([]) List<WaveformKeyframe> keyframes,
  }) = _Waveform;

  factory Waveform.fromJson(Map<String, dynamic> json) =>
      _$WaveformFromJson(json);
}

/// Compatibility bridge for rows and callers that still carry the legacy
/// boolean. Persisted v9 rows always have an explicit [kind].
extension WaveformOwnership on Waveform {
  WaveformKind get effectiveKind =>
      kind == WaveformKind.custom || !isBuiltIn
          ? WaveformKind.custom
          : WaveformKind.official;
}

@freezed
class WaveformKeyframe with _$WaveformKeyframe {
  const factory WaveformKeyframe({required int timeMs, required int value}) =
      _WaveformKeyframe;

  factory WaveformKeyframe.fromJson(Map<String, dynamic> json) =>
      _$WaveformKeyframeFromJson(json);
}
