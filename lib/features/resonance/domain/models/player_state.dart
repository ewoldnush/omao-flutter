import 'package:freezed_annotation/freezed_annotation.dart';

import 'audio_entry.dart';

part 'player_state.freezed.dart';

/// The effective Bluetooth control owner.
///
/// `story` is an exclusive overlay while Unity's story surface is active; it
/// is intentionally not a user-selectable option in [SignalModeToggle].
enum SignalMode { off, resonance, preset, story }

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
