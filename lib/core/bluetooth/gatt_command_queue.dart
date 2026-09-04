import 'dart:async';
import 'dart:collection';

enum GattCommandPriority { normal, safety }

/// A single-consumer queue for Android GATT operations.
///
/// Normal signal frames deliberately use [tryRun] so an occupied GATT lane
/// keeps the historic drop-on-busy behaviour. Safety commands (idle/stop) use
/// [run] with [GattCommandPriority.safety] and are placed before queued normal
/// work, without interrupting the operation already in flight.
class GattCommandQueue {
  final Queue<_GattCommand<dynamic>> _pending = Queue<_GattCommand<dynamic>>();

  bool _isRunning = false;
  int _nextCommandId = 0;

  bool get isBusy => _isRunning || _pending.isNotEmpty;

  Future<T> run<T>({
    required String type,
    required Future<T> Function() action,
    GattCommandPriority priority = GattCommandPriority.normal,
    void Function(String message)? onLog,
  }) {
    final command = _GattCommand<T>(
      id: ++_nextCommandId,
      type: type,
      action: action,
      queuedAt: DateTime.now(),
      onLog: onLog,
    );
    if (priority == GattCommandPriority.safety) {
      _pending.addFirst(command);
    } else {
      _pending.addLast(command);
    }
    command.log('queued');
    _drain();
    return command.future;
  }

  /// Runs only when no command is active or queued. Returns `null` when busy.
  Future<T>? tryRun<T>({
    required String type,
    required Future<T> Function() action,
    void Function(String message)? onLog,
  }) {
    if (isBusy) return null;
    return run(type: type, action: action, onLog: onLog);
  }

  void cancelPending([Object reason = const GattCommandCancelled()]) {
    while (_pending.isNotEmpty) {
      _pending.removeFirst().cancel(reason);
    }
  }

  void _drain() {
    if (_isRunning || _pending.isEmpty) return;
    _isRunning = true;
    final command = _pending.removeFirst();
    unawaited(_execute(command));
  }

  Future<void> _execute(_GattCommand<dynamic> command) async {
    command.log('started');
    try {
      command.complete(await command.action());
      command.log('completed');
    } catch (error, stackTrace) {
      command.completeError(error, stackTrace);
      command.log('failed error=$error');
    } finally {
      _isRunning = false;
      // Let the awaiting orchestrator publish results (for example the newly
      // discovered write characteristic) before the next queued command runs.
      scheduleMicrotask(_drain);
    }
  }
}

class GattCommandCancelled implements Exception {
  const GattCommandCancelled();

  @override
  String toString() => 'GATT command cancelled';
}

class _GattCommand<T> {
  _GattCommand({
    required this.id,
    required this.type,
    required this.action,
    required this.queuedAt,
    required this.onLog,
  });

  final int id;
  final String type;
  final Future<T> Function() action;
  final DateTime queuedAt;
  final void Function(String message)? onLog;
  final Completer<T> _completer = Completer<T>();

  Future<T> get future => _completer.future;

  void log(String event) {
    final elapsed = DateTime.now().difference(queuedAt).inMilliseconds;
    onLog?.call('command=$id type=$type event=$event elapsedMs=$elapsed');
  }

  void complete(T value) {
    if (!_completer.isCompleted) _completer.complete(value);
  }

  void completeError(Object error, StackTrace stackTrace) {
    if (!_completer.isCompleted) _completer.completeError(error, stackTrace);
  }

  void cancel(Object reason) {
    if (!_completer.isCompleted) _completer.completeError(reason);
    log('cancelled');
  }
}
