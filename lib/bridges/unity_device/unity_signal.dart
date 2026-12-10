/// Parsed, device-independent Unity signal with its original Dart window.
final class UnitySignal {
  const UnitySignal._({
    required this.swing,
    required this.vibration,
    required this.receivedAtMs,
    required this.startAtMs,
    required this.endAtMs,
  });

  final int swing;
  final int vibration;
  final int receivedAtMs;
  final int startAtMs;
  final int? endAtMs;
  bool get isIdle => swing == 0 && vibration == 0;

  static UnitySignal? parse(Map<String, dynamic> data, int receivedAtMs) {
    if (receivedAtMs < 0) return null;
    final swing = _integer(data['swing']);
    final vibration = _integer(data['vibration']);
    final durationValue = data['durationMs'] ?? data['signalDurationMs'];
    final delayValue = data['delayMs'] ?? data['signalDelayMs'];
    final duration = _integer(durationValue);
    final delay = _integer(delayValue);
    if ((data['swing'] != null && swing == null) ||
        (data['vibration'] != null && vibration == null) ||
        (durationValue != null && (duration == null || duration <= 0)) ||
        (delayValue != null && (delay == null || delay < 0))) {
      return null;
    }
    final start = receivedAtMs + (delay ?? 0);
    if (start < receivedAtMs) return null;
    final end = duration == null ? null : start + duration;
    if (end != null && end < start) return null;
    return UnitySignal._(
      swing: (swing ?? 0).clamp(0, 100),
      vibration: (vibration ?? 0).clamp(0, 100),
      receivedAtMs: receivedAtMs,
      startAtMs: start,
      endAtMs: end,
    );
  }

  static int? _integer(Object? value) {
    if (value is int) return value;
    if (value is double && value.isFinite) return value.round();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
