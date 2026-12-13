import 'dart:async';

import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/logging/app_logger.dart';
import 'story_bridge_service.dart';
import 'story_data_bridge_service.dart';

/// Immutable target captured before any gate or data work begins.
final class StoryEntryTarget {
  const StoryEntryTarget({
    required this.characterId,
    required this.sceneId,
    required this.storyId,
    this.unityStoryId,
    this.permission,
  });

  final String characterId;
  final String sceneId;
  final String storyId;
  final int? unityStoryId;
  final String? permission;
}

/// One account-scoped route attempt. A cancelled handle never becomes valid again.
enum StoryEntryCompletion { pending, completed, failed, cancelled }

final class StoryEntryHandle {
  StoryEntryHandle._(this.id, this.session, this.target);

  final int id;
  final SessionLease session;
  final StoryEntryTarget target;
  final Completer<void> _cancelled = Completer<void>();
  final Completer<void> _failed = Completer<void>();
  int? _deadlineMs;
  Future<StoryEntryResult>? _startup;
  StoryEntryCompletion _completion = StoryEntryCompletion.pending;
  bool _launchAccepted = false;
  bool _bootstrapAttempted = false;
  bool _bootstrapRelayed = false;

  int? get deadlineMs => _deadlineMs;
  Future<void> get cancelled => _cancelled.future;
  Future<void> get failed => _failed.future;
  bool get isCancelled => _cancelled.isCompleted;
  StoryEntryCompletion get completion => _completion;
  bool get launchAccepted => _launchAccepted;
  bool get bootstrapAttempted => _bootstrapAttempted;
  bool get bootstrapRelayed => _bootstrapRelayed;

  void _cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
    if (_completion == StoryEntryCompletion.pending) _completion = StoryEntryCompletion.cancelled;
  }
}

/// App-owned identity and deadline for a Story route attempt.
///
/// It does not hold a BuildContext, WidgetRef, repository, or native host.
final class StoryEntryCoordinator {
  StoryEntryCoordinator({
    required SessionLifecycle sessions,
    required int Function() nowMs,
    this.entryTimeout = const Duration(seconds: 120),
  }) : _sessions = sessions,
       _nowMs = nowMs {
    _subscription = sessions.changes.listen((_) {
      final entry = _current;
      if (entry != null && !entry.session.isCurrent) cancel(entry);
    });
  }

  final SessionLifecycle _sessions;
  final int Function() _nowMs;
  final Duration entryTimeout;
  late final StreamSubscription<SessionSnapshot> _subscription;
  int _nextId = 0;
  StoryEntryHandle? _current;
  StoryEntryHandle? get current => _current;
  bool _disposed = false;

  int? deadlineForGeneration(int generation) {
    final entry = _current;
    if (entry == null ||
        entry.session.generation != generation ||
        !owns(entry)) {
      return null;
    }
    return entry.deadlineMs;
  }

  StoryEntryHandle? begin(StoryEntryTarget target) {
    if (_disposed) return null;
    final session = _sessions.activeLease;
    if (session == null) return null;
    final previous = _current;
    if (previous != null) cancel(previous);
    return _current = StoryEntryHandle._(++_nextId, session, target);
  }

  bool isCurrent(StoryEntryHandle handle) =>
      !_disposed &&
      identical(_current, handle) &&
      !handle.isCancelled &&
      handle.session.isCurrent &&
      handle.completion != StoryEntryCompletion.failed &&
      (handle.completion == StoryEntryCompletion.completed ||
          handle.deadlineMs == null || _nowMs() < handle.deadlineMs!);

  bool owns(StoryEntryHandle handle) =>
      !_disposed &&
      identical(_current, handle) &&
      !handle.isCancelled &&
      handle.session.isCurrent;

  void recordLaunchAccepted(StoryEntryHandle handle) {
    if (isCurrent(handle) && handle._completion == StoryEntryCompletion.pending) handle._launchAccepted = true;
  }
  void recordBootstrap(StoryEntryHandle handle, {required bool attempted, required bool relayed}) {
    if (!owns(handle) || handle._completion == StoryEntryCompletion.cancelled ||
        handle._completion == StoryEntryCompletion.completed) return;
    handle._bootstrapAttempted = handle._bootstrapAttempted || attempted;
    if (handle._completion == StoryEntryCompletion.pending && isCurrent(handle) && relayed) handle._bootstrapRelayed = true;
  }
  bool markCompleted(StoryEntryHandle handle, {required bool requiresBootstrap}) {
    if (!isCurrent(handle) || handle._completion != StoryEntryCompletion.pending ||
        !handle._launchAccepted || (requiresBootstrap && !handle._bootstrapRelayed)) return false;
    handle._completion = StoryEntryCompletion.completed;
    return true;
  }
  void markFailed(StoryEntryHandle handle) {
    if (owns(handle) && handle._completion == StoryEntryCompletion.pending) {
      handle._completion = StoryEntryCompletion.failed;
      if (!handle._failed.isCompleted) handle._failed.complete();
    }
  }

  /// Bounds a read-only admission query by this attempt's existing deadline.
  /// Cancellation only ends observation; the native request retains its slot
  /// until it actually completes, and no late result can allocate a visit.
  Future<T?> waitForAdmission<T>(StoryEntryHandle handle, Future<T> Function() query) async {
    final deadline = handle.deadlineMs;
    if (!isCurrent(handle) || deadline == null) return null;
    final remaining = deadline - _nowMs();
    if (remaining <= 0) return null;
    final result = await Future.any<T?>([
      Future<T>.sync(query),
      handle.cancelled.then<T?>((_) => null),
    ]).timeout(Duration(milliseconds: remaining), onTimeout: () => null);
    return isCurrent(handle) ? result : null;
  }

  /// Start native work once per attempt. The callbacks survive replacement of
  /// the data binding, while every continuation retains the original handle.
  Future<StoryEntryResult> startHost(
    StoryEntryHandle handle,
    StoryStartupOperations operations, {
    bool Function()? isVisitCurrent,
  }) {
    if (handle._startup != null) return handle._startup!;
    if (!isCurrent(handle) || handle.deadlineMs == null) {
      return Future.value(const StoryEntryResult.cancelled());
    }
    final remaining = handle.deadlineMs! - _nowMs();
    if (remaining <= 0) {
      return Future.value(
        StoryEntryResult.failed(StateError('剧情启动超时'), StackTrace.current),
      );
    }
    final result = Completer<StoryEntryResult>();
    handle._startup = result.future;
    final work = _startHost(handle, operations, isVisitCurrent);
    final bounded = Future.any<StoryEntryResult>([
      work,
      handle.cancelled.then((_) => const StoryEntryResult.cancelled()),
      handle.failed.then((_) => const StoryEntryResult.cancelled()),
    ]).timeout(
      Duration(milliseconds: remaining),
      onTimeout:
          () =>
              StoryEntryResult.failed(StateError('剧情启动超时'), StackTrace.current),
    );
    bounded.then(result.complete, onError: result.completeError);
    return result.future;
  }

  Future<StoryEntryResult> _startHost(
    StoryEntryHandle handle,
    StoryStartupOperations operations,
    bool Function()? isVisitCurrent,
  ) async {
    bool valid() => isCurrent(handle) && (isVisitCurrent?.call() ?? true);
    try {
      await operations.initialize();
      if (!valid()) return const StoryEntryResult.cancelled();
      try {
        await operations.pause?.call();
      } catch (error, stack) {
        AppLogger().warning(
          '[Story] pause playback failed before Unity: $error',
        );
        AppLogger().debug('[Story] pause playback stack: $stack');
      }
      if (!valid()) return const StoryEntryResult.cancelled();
      await operations.show();
      if (!valid()) return const StoryEntryResult.cancelled();
      return const StoryEntryResult.accepted();
    } catch (error, stack) {
      if (!valid()) return const StoryEntryResult.cancelled();
      return StoryEntryResult.failed(error, stack);
    }
  }

  /// Wait for a binding within the already-running entry budget. No Ref or
  /// BuildContext crosses the asynchronous boundary.
  Future<StoryDataBinding?> waitForBinding(
    StoryEntryHandle handle,
    StoryDataBindingRegistry registry,
  ) async {
    StoryDataBinding? matching() {
      final binding = registry.current;
      if (!isCurrent(handle) ||
          binding == null ||
          binding.session.generation != handle.session.generation ||
          binding.session.userId != handle.session.userId) {
        return null;
      }
      return binding;
    }

    final ready = matching();
    if (ready != null) return ready;
    if (isCurrent(handle) && registry.failure != null) {
      Error.throwWithStackTrace(registry.failure!, registry.failureStack!);
    }
    final deadline = handle.deadlineMs;
    if (!isCurrent(handle) || deadline == null) return null;
    final remaining = deadline - _nowMs();
    if (remaining <= 0) return null;
    final completer = Completer<StoryDataBinding?>();
    late final StreamSubscription<void> subscription;
    void check() {
      if (completer.isCompleted) return;
      final candidate = matching();
      if (candidate != null) {
        completer.complete(candidate);
      } else if (!isCurrent(handle)) {
        completer.complete(null);
      } else if (registry.failure != null) {
        completer.completeError(registry.failure!, registry.failureStack);
      }
    }

    subscription = registry.changes.listen((_) => check());
    final timer = Timer(Duration(milliseconds: remaining), () {
      if (!completer.isCompleted) completer.complete(null);
    });
    handle.cancelled.then((_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    handle.failed.then((_) {
      if (!completer.isCompleted) completer.complete(null);
    });
    check();
    try {
      return await completer.future;
    } finally {
      timer.cancel();
      unawaited(subscription.cancel());
    }
  }

  /// Until host lifecycle evidence is integrated, an accepted request remains
  /// pending and is bounded by the original entry deadline.
  Future<bool> waitForEntryDeadline(StoryEntryHandle handle) async {
    final deadline = handle.deadlineMs;
    if (!owns(handle) || deadline == null) return false;
    final remaining = deadline - _nowMs();
    if (remaining <= 0) return true;
    final result = Completer<bool>();
    final timer = Timer(Duration(milliseconds: remaining), () {
      if (!result.isCompleted) result.complete(true);
    });
    handle.cancelled.then((_) {
      if (!result.isCompleted) result.complete(false);
    });
    try {
      return await result.future;
    } finally {
      timer.cancel();
    }
  }

  /// Called synchronously at Gate acceptance, before data preparation.
  bool acceptGate(StoryEntryHandle handle) {
    if (!isCurrent(handle)) return false;
    handle._deadlineMs ??= _nowMs() + entryTimeout.inMilliseconds;
    return isCurrent(handle);
  }

  void cancel(StoryEntryHandle handle) {
    handle._cancel();
    if (identical(_current, handle)) _current = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final entry = _current;
    if (entry != null) cancel(entry);
    await _subscription.cancel();
  }
}

/// One observed, user-scoped service identity. A revoked binding is never
/// made current again, even if the account or epoch is later reused.
final class StoryDataBinding {
  StoryDataBinding._(
    this.session,
    this.storageEpoch,
    this.revision,
    this.service,
    this.dataService,
  );
  final SessionLease session;
  final int storageEpoch;
  final int revision;
  final StoryBridgeService service;
  final StoryDataBridgeService? dataService;
  bool _revoked = false;
  void Function()? _detachObserver;
  bool get isCurrent => !_revoked && session.isCurrent && service.bindingUsable;
}

/// App-owned registry: only synchronous provider callbacks register/revoke.
final class StoryDataBindingRegistry {
  StoryDataBinding? _current;
  int _revision = 0;
  bool _disposed = false;
  Object? failure;
  StackTrace? failureStack;
  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  StoryDataBinding? get current {
    final binding = _current;
    return binding != null && binding.isCurrent ? binding : null;
  }

  Stream<void> get changes => _changes.stream;

  StoryDataBinding register({
    required SessionLease session,
    required int storageEpoch,
    required StoryBridgeService service,
    StoryDataBridgeService? dataService,
  }) {
    if (_disposed) throw StateError('Story data binding registry disposed');
    final previous = _current;
    if (previous != null) {
      previous._revoked = true;
      previous._detachObserver?.call();
      previous.service.setBindingAvailable(false);
    }
    failure = null;
    failureStack = null;
    final binding = StoryDataBinding._(
      session,
      storageEpoch,
      ++_revision,
      service,
      dataService,
    );
    _current = binding;
    service.setBindingAvailable(true);
    if (!service.bindingUsable) {
      fail(
        service.bindingFailure ??
            StateError('Story data service is unavailable'),
        service.bindingFailureStack ?? StackTrace.current,
      );
      return binding;
    }
    binding._detachObserver = service.observeBinding((error, stack) {
      if (!identical(_current, binding)) return;
      if (error == null) {
        revoke(binding);
      } else {
        fail(error, stack ?? StackTrace.current);
      }
    });
    if (!_disposed) _changes.add(null);
    return binding;
  }

  void clear() {
    final binding = _current;
    failure = null;
    failureStack = null;
    if (binding != null) revoke(binding);
  }

  void fail(Object error, StackTrace stack) {
    if (_disposed) return;
    final binding = _current;
    if (binding != null) {
      binding._revoked = true;
      binding._detachObserver?.call();
      binding.service.setBindingAvailable(false);
    }
    _current = null;
    failure = error;
    failureStack = stack;
    _changes.add(null);
  }

  void revoke(StoryDataBinding binding) {
    if (binding._revoked) return;
    binding._revoked = true;
    binding._detachObserver?.call();
    binding.service.setBindingAvailable(false);
    binding._detachObserver = null;
    if (identical(_current, binding)) {
      _current = null;
      if (!_disposed) _changes.add(null);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final binding = _current;
    if (binding != null) {
      binding._revoked = true;
      binding._detachObserver?.call();
      binding.service.setBindingAvailable(false);
    }
    _current = null;
    _changes.close();
  }
}
