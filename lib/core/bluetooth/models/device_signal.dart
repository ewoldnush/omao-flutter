/// Logical output channels understood by the BLE output boundary.
///
/// They are not GATT characteristics or byte offsets. A device profile maps
/// these outputs to its own wire protocol.
enum DeviceSignalOutput { swing, vibration }

/// A device-independent signal to encode for one output tick.
///
/// This model deliberately contains no controller, resonance, Story, GATT, or
/// byte-protocol details. Missing outputs are idle (`0`); present values are
/// normalized to the common `0..100` strength range when read.
class DeviceSignal {
  DeviceSignal({
    required Map<DeviceSignalOutput, int> levels,
    this.durationMs,
    this.delayMs,
  }) : _levels = Map<DeviceSignalOutput, int>.unmodifiable(levels);

  final Map<DeviceSignalOutput, int> _levels;
  final int? durationMs;
  final int? delayMs;

  Map<DeviceSignalOutput, int> get levels => _levels;

  int levelOf(DeviceSignalOutput output) =>
      (_levels[output] ?? 0).clamp(0, 100);
}
