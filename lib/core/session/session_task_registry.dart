import 'dart:async';

import 'package:riverpod/riverpod.dart';

import '../logging/app_logger.dart';
import 'session_lifecycle.dart';

typedef SessionTaskCancel = FutureOr<void> Function();
typedef SessionTaskStart<T> = FutureOr<T> Function();

/// A registration for an account-scoped task that may need cancellation.
///
/// Calling [complete] is idempotent. It should be called when the underlying
/// task finishes, irrespective of success or failure.
class SessionTaskRegistration {
  SessionTaskRegistration._(this._registry, this._id);

  final SessionTaskRegistry _registry;
  final int _id;
  var _isCompleted = false;

  void complete() {
    if (_isCompleted) return;
    _isCompleted = true;
    _registry._complete(_id);
  }
}

/// Tracks only long-running or cancellable account-scoped tasks.
///
/// It does not try to forcibly interrupt every Dart Future. Cancellation is a
/// resource-saving best effort; [SessionLease.isCurrent] remains the required
/// guard before a task commits any side effect after it is invalidated.
class SessionTaskRegistry {
  SessionTaskRegistry({
    void Function(String label, Object error, StackTrace stackTrace)?
    onCancelError,
  }) : _onCancelError = onCancelError;

  final Map<int, _RegisteredTask> _tasks = {};
  int _invalidatedThroughGeneration = -1;
  final void Function(String label, Object error, StackTrace stackTrace)?
  _onCancelError;
  var _nextId = 0;

  /// Registers a task before it starts asynchronous work.
  ///
  /// If the lease has already been invalidated, [onCancel] is invoked
  /// immediately and the returned registration is inert.
  SessionTaskRegistration register(
    SessionLease lease, {
    required String label,
    SessionTaskCancel? onCancel,
  }) {
    final id = _nextId++;
    final registration = SessionTaskRegistration._(this, id);
    if (!lease.isCurrent || lease.generation <= _invalidatedThroughGeneration) {
      registration._isCompleted = true;
      if (onCancel != null) {
        unawaited(_cancel(label, onCancel));
      }
      return registration;
    }
    _tasks[id] = _RegisteredTask(
      generation: lease.generation,
      label: label,
      onCancel: onCancel,
    );
    return registration;
  }

  /// Registers work before starting it, closing the invalidate/start race.
  ///
  /// Account-scoped work that needs cancellation or diagnostics should use
  /// this method instead of constructing a Future before it is registered.
  /// A lease invalidated before this call never reaches [start]. The
  /// registration is released when the returned future settles.
  Future<T> run<T>(
    SessionLease lease, {
    required String label,
    required SessionTaskStart<T> start,
    SessionTaskCancel? onCancel,
  }) {
    final registration = register(lease, label: label, onCancel: onCancel);
    if (registration._isCompleted) {
      return Future<T>.error(
        StateError('Cannot start $label for an inactive account session'),
      );
    }

    return Future<T>.sync(start).whenComplete(registration.complete);
  }

  /// Invalidates the tasks belonging to [generation]. This method is
  /// idempotent and removes tasks before awaiting cancellation, so a repeated
  /// logout cannot cancel the same task twice.
  Future<void> invalidateGeneration(int generation) async {
    if (generation <= _invalidatedThroughGeneration) return;
    _invalidatedThroughGeneration = generation;

    final tasks = <_RegisteredTask>[];
    final ids = _tasks.entries
        .where((entry) => entry.value.generation == generation)
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final id in ids) {
      final task = _tasks.remove(id);
      if (task != null) tasks.add(task);
    }
    for (final task in tasks) {
      final cancel = task.onCancel;
      if (cancel != null) {
        await _cancel(task.label, cancel);
      }
    }
  }

  void _complete(int id) {
    _tasks.remove(id);
  }

  Future<void> _cancel(String label, SessionTaskCancel cancel) async {
    try {
      await cancel();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[SessionTaskRegistry] task cancellation failed',
        error: error,
        stackTrace: stackTrace,
      );
      _onCancelError?.call(label, error, stackTrace);
    }
  }
}

class _RegisteredTask {
  const _RegisteredTask({
    required this.generation,
    required this.label,
    required this.onCancel,
  });

  final int generation;
  final String label;
  final SessionTaskCancel? onCancel;
}

/// Process-wide registry used by session-bound feature services.
final sessionTaskRegistryProvider = Provider<SessionTaskRegistry>((ref) {
  return SessionTaskRegistry();
});
