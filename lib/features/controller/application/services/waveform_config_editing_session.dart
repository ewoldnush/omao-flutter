import 'package:flutter/foundation.dart';

import '../../domain/models/waveform.dart';

/// Process-local guard for waveform editing routes.
///
/// Tokens make nested editors safe: closing one route cannot accidentally
/// unlock a still-visible parent editor. A token that saved a channel marks
/// that channel as locally authoritative until the editing route closes.
class WaveformConfigEditingSession extends ChangeNotifier {
  final Map<int, _EditingEntry> _entries = {};
  var _nextToken = 0;
  var _disposed = false;

  bool get isEditing => _entries.isNotEmpty;

  int begin() {
    if (_disposed) return -1;
    final token = ++_nextToken;
    _entries[token] = _EditingEntry();
    notifyListeners();
    return token;
  }

  void markLocalSave(int token, WaveformChannel channel) {
    final entry = _entries[token];
    if (_disposed || entry == null) return;
    entry.localPriorityChannels.add(channel);
    notifyListeners();
  }

  bool hasLocalPriority(WaveformChannel channel) => _entries.values.any(
    (entry) => entry.localPriorityChannels.contains(channel),
  );

  void end(int token) {
    if (_disposed || token < 0 || _entries.remove(token) == null) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _entries.clear();
    super.dispose();
  }
}

class _EditingEntry {
  final Set<WaveformChannel> localPriorityChannels = {};
}
