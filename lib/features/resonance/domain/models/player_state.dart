import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../device/application/control/device_output_mode.dart';
import 'audio_entry.dart';

export '../../../device/application/control/device_output_mode.dart'
    show SignalMode;

part 'player_state.freezed.dart';

@freezed
class PlayerState with _$PlayerState {
  const factory PlayerState({
    @Default(false) bool isPlaying,
    @Default(Duration.zero) Duration position,
    @Default(Duration.zero) Duration duration,
    AudioEntry? currentEntry,
    @Default('全部音频') String playlistTitle,
    @Default(SignalMode.off) SignalMode signalMode,
  }) = _PlayerState;
}
