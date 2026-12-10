import 'dart:async';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';

enum StoryControlPhase { entering, active }

class StoryControlLease {
  const StoryControlLease({required this.token, required this.sessionGeneration, required this.phase});
  final int token;
  final int sessionGeneration;
  final StoryControlPhase phase;
  StoryControlLease copyWith({StoryControlPhase? phase}) => StoryControlLease(
    token: token, sessionGeneration: sessionGeneration, phase: phase ?? this.phase);
}

/// App-lifetime lease owner. Identity transitions are synchronous; device work
/// is started independently and never holds up a later release or account.
class StoryControlLeaseCoordinator {
  StoryControlLeaseCoordinator({required SessionLifecycle sessionLifecycle,
      required FutureOr<void> Function() enterStoryControl,
      required FutureOr<void> Function() exitStoryControl,
      void Function(StoryControlLease lease)? onLeaseRegistered,
      void Function(StoryControlLease lease)? onLeaseReleased})
      : _sessionLifecycle = sessionLifecycle, _enterStoryControl = enterStoryControl,
        _exitStoryControl = exitStoryControl, _onLeaseRegistered = onLeaseRegistered,
        _onLeaseReleased = onLeaseReleased {
    _sessionSubscription = _sessionLifecycle.changes.listen((snapshot) {
      if (snapshot.status == SessionStatus.terminating) {
        unawaited(forceReleaseForSessionTermination(
          invalidatedSessionGeneration: snapshot.generation - 1));
      }
    });
  }

  final SessionLifecycle _sessionLifecycle;
  final FutureOr<void> Function() _enterStoryControl;
  final FutureOr<void> Function() _exitStoryControl;
  final void Function(StoryControlLease lease)? _onLeaseRegistered;
  final void Function(StoryControlLease lease)? _onLeaseReleased;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  StoryControlLease? _lease;
  var _nextToken = 0;
  var _disposed = false;
  StoryControlLease? get currentLease => _lease;

  Future<StoryControlLease?> acquire({void Function(StoryControlLease lease)? onRegistered}) =>
      Future<StoryControlLease?>.sync(() {
    if (_disposed) return null;
    final session = _sessionLifecycle.activeLease;
    if (session == null) return null;
    final existing = _lease;
    if (existing != null && existing.sessionGeneration == session.generation) {
      onRegistered?.call(existing);
      return existing;
    }
    if (existing != null) _releaseHeldLease(reason: 'superseded-acquire');
    final lease = StoryControlLease(token: ++_nextToken, sessionGeneration: session.generation,
      phase: StoryControlPhase.entering);
    _lease = lease;
    try {
      _onLeaseRegistered?.call(lease);
      onRegistered?.call(lease);
      if (!session.isCurrent || _lease?.token != lease.token) {
        if (_lease?.token == lease.token) _releaseHeldLease(reason: 'entry-invalidated');
        return null;
      }
      _start(_enterStoryControl, 'enter');
      return lease;
    } catch (_) {
      if (_lease?.token == lease.token) {
        _lease = null;
        _onLeaseReleased?.call(lease);
      }
      rethrow;
    }
  });

  Future<bool> markUnityShown(int token) => Future<bool>.sync(() {
    final lease = _lease;
    if (_disposed || lease == null || lease.token != token) return false;
    if (lease.phase != StoryControlPhase.active) _lease = lease.copyWith(phase: StoryControlPhase.active);
    return true;
  });

  Future<bool> release(int token, {required String reason}) => Future<bool>.sync(() {
    if (_disposed || _lease?.token != token) return false;
    return _releaseHeldLease(reason: reason);
  });

  Future<bool> releaseCurrent({required String reason}) => Future<bool>.sync(() {
    if (_disposed || _lease == null) return false;
    return _releaseHeldLease(reason: reason);
  });

  Future<bool> forceReleaseForSessionTermination({required int invalidatedSessionGeneration}) =>
      Future<bool>.sync(() {
    if (_disposed || _lease?.sessionGeneration != invalidatedSessionGeneration) return false;
    return _releaseHeldLease(reason: 'session-terminating');
  });

  bool _releaseHeldLease({required String reason}) {
    final lease = _lease;
    if (lease == null) return false;
    _lease = null;
    AppLogger().info('[StoryControl] release token=${lease.token} '
      'generation=${lease.sessionGeneration} reason=$reason');
    try {
      _onLeaseReleased?.call(lease);
    } finally {
      _start(_exitStoryControl, 'exit');
    }
    return true;
  }

  void _start(FutureOr<void> Function() action, String label) {
    final result = action();
    if (result is Future<void>) {
      unawaited(result.then<void>((_) {}, onError: (Object error, StackTrace stack) {
        AppLogger().error('[StoryControl] $label device work failed', error: error, stackTrace: stack);
      }));
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _sessionSubscription.cancel();
  }
}
