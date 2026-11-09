import 'package:freezed_annotation/freezed_annotation.dart';
import '../../../../core/devices/models/device_channel.dart';

export '../../../../core/devices/models/device_channel.dart';

part 'waveform.freezed.dart';
part 'waveform.g.dart';

/// Ownership of a waveform. Official content is catalog-managed; custom
/// content belongs to the user.
enum WaveformKind { official, custom }

@freezed
class Waveform with _$Waveform {
  const factory Waveform({
    required int id,
    @Default('') String waveformKey,
    required String name,
    required WaveformChannel channel,
    @Default(8000) int durationMs,
    @Default(200) int signalIntervalMs,
    @Default(0) int signalDelayMs,
    @Default(WaveformKind.official) WaveformKind kind,
    String? officialKey,
    int? contentRevision,
    @Deprecated('Use kind instead.') @Default(true) bool isBuiltIn,
    DateTime? createdAt,
    DateTime? updatedAt,
    @Default([]) List<WaveformKeyframe> keyframes,
  }) = _Waveform;

  factory Waveform.fromJson(Map<String, dynamic> json) =>
      _$WaveformFromJson(json);
}

/// Ownership is explicit after the v15 migration. The legacy [isBuiltIn]
/// flag is retained only for database compatibility and must not drive
/// runtime identity decisions.
extension WaveformOwnership on Waveform {
  WaveformKind get effectiveKind => kind;
}

@freezed
class WaveformKeyframe with _$WaveformKeyframe {
  const factory WaveformKeyframe({required int timeMs, required int value}) =
      _WaveformKeyframe;

  factory WaveformKeyframe.fromJson(Map<String, dynamic> json) =>
      _$WaveformKeyframeFromJson(json);
}
