import 'dart:async';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';

/// Lifecycle of the Bluetooth control lease for one Unity Story visit.
enum StoryControlPhase { entering, active }

/// Immutable capability representing the Story visit that owns BLE control.
class StoryControlLease {
  const StoryControlLease({
    required this.token,
    required this.sessionGeneration,
    required this.phase,
  });

  final int token;
  final int sessionGeneration;
  final StoryControlPhase phase;

  StoryControlLease copyWith({StoryControlPhase? phase}) {
    return StoryControlLease(
      token: token,
      sessionGeneration: sessionGeneration,
      phase: phase ?? this.phase,
    );
  }
}

/// App/session-lifetime owner of the Story BLE exclusive-control lease.
///
/// The coordinator must not depend on user storage, repositories, or Unity
/// page visibility. Those objects can be recreated during an active Story
/// visit. The callbacks supplied here delegate the actual BLE hand-off to the
/// existing signal-mode implementation.
class StoryControlLeaseCoordinator {
  StoryControlLeaseCoordinator({
    required SessionLifecycle sessionLifecycle,
    required FutureOr<void> Function() enterStoryControl,
    required FutureOr<void> Function() exitStoryControl,
  }) : _sessionLifecycle = sessionLifecycle,
       _enterStoryControl = enterStoryControl,
       _exitStoryControl = exitStoryControl {
    _sessionSubscription = _sessionLifecycle.changes.listen((snapshot) {
      if (snapshot.status != SessionStatus.terminating) return;
      // beginTermination advances generation before publishing terminating.
      unawaited(
        forceReleaseForSessionTermination(
          invalidatedSessionGeneration: snapshot.generation - 1,
        ),
      );
    });
  }

  final SessionLifecycle _sessionLifecycle;
  final FutureOr<void> Function() _enterStoryControl;
  final FutureOr<void> Function() _exitStoryControl;

  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  Future<void> _operations = Future<void>.value();
  StoryControlLease? _lease;
  var _nextToken = 0;
  var _disposed = false;

  StoryControlLease? get currentLease => _lease;

  /// Acquires the exclusive BLE lease for a new Story visit.
  ///
  /// A second acquire for the same active account returns the current lease;
  /// callers must release it before starting a distinct visit.
  Future<StoryControlLease?> acquire() {
    return _serialize(() async {
      if (_disposed) return null;
      final sessionLease = _sessionLifecycle.activeLease;
      if (sessionLease == null) {
        AppLogger().warning(
          '[StoryControl] acquire rejected: no active account session',
        );
        return null;
      }

      final existing = _lease;
      if (existing != null &&
          existing.sessionGeneration == sessionLease.generation) {
        return existing;
      }
      if (existing != null) {
        await _releaseHeldLease(reason: 'superseded-acquire');
      }

      final lease = StoryControlLease(
        token: ++_nextToken,
        sessionGeneration: sessionLease.generation,
        phase: StoryControlPhase.entering,
      );
      _lease = lease;
      AppLogger().info(
        '[StoryControl] acquire token=${lease.token} '
        'generation=${lease.sessionGeneration}',
      );

      try {
        await _enterStoryControl();
      } catch (_) {
        if (_lease?.token == lease.token) _lease = null;
        rethrow;
      }

      if (!sessionLease.isCurrent || _lease?.token != lease.token) {
        if (_lease?.token == lease.token) _lease = null;
        await _exitStoryControl();
        return null;
      }
      return lease;
    });
  }

  /// Marks the matching lease as visible in Unity. This is observability-only:
  /// an entering lease remains releasable even if Unity fails before ready.
  Future<bool> markUnityShown(int token) {
    return _serialize(() async {
      final lease = _lease;
      if (_disposed || lease == null || lease.token != token) return false;
      if (lease.phase == StoryControlPhase.active) return true;
      _lease = lease.copyWith(phase: StoryControlPhase.active);
      AppLogger().info(
        '[StoryControl] active token=$token '
        'generation=${lease.sessionGeneration}',
      );
      return true;
    });
  }

  /// Releases [token] only if it still owns the current Story visit.
  Future<bool> release(int token, {required String reason}) {
    return _serialize(() async {
      final lease = _lease;
      if (_disposed || lease == null || lease.token != token) return false;
      return _releaseHeldLease(reason: reason);
    });
  }

  /// Releases whichever Story visit currently owns BLE control.
  ///
  /// This is the native `requestExit` path: it intentionally does not inspect
  /// a user-storage scoped service instance.
  Future<bool> releaseCurrent({required String reason}) {
    return _serialize(() async {
      if (_disposed || _lease == null) return false;
      return _releaseHeldLease(reason: reason);
    });
  }

  /// Closes the lease belonging to an account generation being terminated.
  /// A later account's lease is never released by an old termination event.
  Future<bool> forceReleaseForSessionTermination({
    required int invalidatedSessionGeneration,
  }) {
    return _serialize(() async {
      final lease = _lease;
      if (_disposed ||
          lease == null ||
          lease.sessionGeneration != invalidatedSessionGeneration) {
        return false;
      }
      return _releaseHeldLease(reason: 'session-terminating');
    });
  }

  Future<bool> _releaseHeldLease({required String reason}) async {
    final lease = _lease;
    if (lease == null) return false;
    // Clear first: duplicate requestExit and re-entrant callbacks are harmless.
    _lease = null;
    AppLogger().info(
      '[StoryControl] release token=${lease.token} '
      'generation=${lease.sessionGeneration} reason=$reason',
    );
    await _exitStoryControl();
    return true;
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final next = _operations.then((_) => operation());
    _operations = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        AppLogger().error(
          '[StoryControl] serialized operation failed',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
    return next;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _sessionSubscription.cancel();
  }
}
