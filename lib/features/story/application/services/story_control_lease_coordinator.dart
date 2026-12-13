import 'dart:async';

import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/unity_host_protocol.dart';
import '../../../../core/session/session_lifecycle.dart';

enum StoryControlPhase { entering, active }

class StoryControlLease {
  const StoryControlLease({
    required this.token,
    required this.sessionGeneration,
    required this.phase,
  });
  final int token;
  final int sessionGeneration;
  final StoryControlPhase phase;
  StoryControlLease copyWith({StoryControlPhase? phase}) => StoryControlLease(
    token: token,
    sessionGeneration: sessionGeneration,
    phase: phase ?? this.phase,
  );
}

/// App-lifetime lease owner. Identity transitions are synchronous; device work
/// is started independently and never holds up a later release or account.
class StoryControlLeaseCoordinator {
  StoryControlLeaseCoordinator({
    required SessionLifecycle sessionLifecycle,
    required FutureOr<void> Function() enterStoryControl,
    required FutureOr<void> Function() exitStoryControl,
    void Function(StoryControlLease lease)? onLeaseRegistered,
    void Function(StoryControlLease lease, UnityHostAdmissionEvidence? admission)? onLeaseRegisteredWithAdmission,
    Future<UnityHostAdmissionEvidence> Function()? queryHostAdmission,
    void Function(StoryControlLease lease)? onLeaseReleased,
    void Function(StoryControlLease lease, String reason)?
    onLeaseReleasedWithReason,
    bool Function()? reserveTerminal,
    bool Function()? terminalBusy,
    bool Function()? sceneRegistrationBusy,
    void Function()? releaseUnusedTerminal,
  }) : _sessionLifecycle = sessionLifecycle,
       _enterStoryControl = enterStoryControl,
       _exitStoryControl = exitStoryControl,
       _onLeaseRegistered = onLeaseRegistered,
       _onLeaseRegisteredWithAdmission = onLeaseRegisteredWithAdmission,
       _queryHostAdmission = queryHostAdmission,
       _onLeaseReleased = onLeaseReleased,
       _onLeaseReleasedWithReason = onLeaseReleasedWithReason,
       _reserveTerminal = reserveTerminal,
       _terminalBusy = terminalBusy,
       _sceneRegistrationBusy = sceneRegistrationBusy,
       _releaseUnusedTerminal = releaseUnusedTerminal {
    _sessionSubscription = _sessionLifecycle.changes.listen((snapshot) {
      if (snapshot.status == SessionStatus.terminating) {
        unawaited(
          forceReleaseForSessionTermination(
            invalidatedSessionGeneration: snapshot.generation - 1,
          ),
        );
      }
    });
  }

  final SessionLifecycle _sessionLifecycle;
  final FutureOr<void> Function() _enterStoryControl;
  final FutureOr<void> Function() _exitStoryControl;
  final void Function(StoryControlLease lease)? _onLeaseRegistered;
  final void Function(StoryControlLease lease, UnityHostAdmissionEvidence? admission)? _onLeaseRegisteredWithAdmission;
  final Future<UnityHostAdmissionEvidence> Function()? _queryHostAdmission;
  final void Function(StoryControlLease lease)? _onLeaseReleased;
  final void Function(StoryControlLease lease, String reason)?
  _onLeaseReleasedWithReason;
  final bool Function()? _reserveTerminal;
  final bool Function()? _terminalBusy;
  final bool Function()? _sceneRegistrationBusy;
  final void Function()? _releaseUnusedTerminal;
  late final StreamSubscription<SessionSnapshot> _sessionSubscription;
  StoryControlLease? _lease;
  var _nextToken = 0;
  var _disposed = false;
  final _visitObservers = <void Function(StoryControlLease?)>{};
  StoryControlLease? get currentLease => _lease;
  void Function() observeVisit(void Function(StoryControlLease?) observer) {
    _visitObservers.add(observer);
    return () => _visitObservers.remove(observer);
  }
  void _notifyVisit() {
    for (final observer in List.of(_visitObservers)) {
      try {
        observer(_lease);
      } catch (error, stack) {
        AppLogger().error('[StoryControl] visit observer failed', error: error, stackTrace: stack);
      }
    }
  }
  bool get exitChannelBusy =>
      (_terminalBusy?.call() ?? false) || (_sceneRegistrationBusy?.call() ?? false);

  /// Pure observation. It neither reserves a terminal nor allocates a lease.
  Future<UnityHostAdmissionEvidence?> queryAdmission() async {
    if (_disposed || exitChannelBusy || _lease != null) {
      throw StateError('Story host admission is busy');
    }
    return _queryHostAdmission == null ? null : await _queryHostAdmission();
  }

  Future<StoryControlLease?> acquire({
    void Function(StoryControlLease lease)? onRegistered,
    bool reuseExisting = true,
    UnityHostAdmissionEvidence? admission,
  }) {
    final existing = _lease;
    if (reuseExisting && existing != null &&
        existing.sessionGeneration == _sessionLifecycle.activeLease?.generation) {
      return _acquire(onRegistered: onRegistered, reuseExisting: true, admission: admission);
    }
    if (_queryHostAdmission != null && admission == null) {
      final original = _sessionLifecycle.activeLease;
      if (_disposed || original == null) return Future.value(null);
      return queryAdmission().then((evidence) {
        if (_disposed || !original.isCurrent || evidence == null) return null;
        return _acquire(onRegistered: onRegistered, reuseExisting: reuseExisting, admission: evidence);
      });
    }
    return _acquire(onRegistered: onRegistered, reuseExisting: reuseExisting, admission: admission);
  }

  Future<StoryControlLease?> _acquire({
    void Function(StoryControlLease lease)? onRegistered,
    required bool reuseExisting,
    UnityHostAdmissionEvidence? admission,
  }) => Future<StoryControlLease?>.sync(() {
    if (_disposed) return null;
    final session = _sessionLifecycle.activeLease;
    if (session == null) return null;
    final existing = _lease;
    if (existing != null && existing.sessionGeneration == session.generation) {
      if (!reuseExisting) return null;
      onRegistered?.call(existing);
      return existing;
    }
    if (existing != null) _releaseHeldLease(reason: 'superseded-acquire');
    if (_sceneRegistrationBusy?.call() ?? false) return null;
    if (_reserveTerminal != null && !_reserveTerminal()) return null;
    final lease = StoryControlLease(
      token: ++_nextToken,
      sessionGeneration: session.generation,
      phase: StoryControlPhase.entering,
    );
    _lease = lease;
    _notifyVisit();
    try {
      _onLeaseRegistered?.call(lease);
      _onLeaseRegisteredWithAdmission?.call(lease, admission);
      onRegistered?.call(lease);
      if (!session.isCurrent || _lease?.token != lease.token) {
        if (_lease?.token == lease.token)
          _releaseHeldLease(reason: 'entry-invalidated');
        return null;
      }
      _start(_enterStoryControl, 'enter');
      return lease;
    } catch (_) {
      if (_lease?.token == lease.token) {
        _lease = null;
        _notifyVisit();
        _onLeaseReleased?.call(lease);
        _onLeaseReleasedWithReason?.call(lease, 'entry-invalidated');
        _releaseUnusedTerminal?.call();
      }
      rethrow;
    }
  });

  Future<bool> markUnityShown(int token) => Future<bool>.sync(() {
    final lease = _lease;
    if (_disposed || lease == null || lease.token != token) return false;
    if (lease.phase != StoryControlPhase.active)
      _lease = lease.copyWith(phase: StoryControlPhase.active);
    return true;
  });

  Future<bool> release(int token, {required String reason, int? sessionGeneration}) =>
      Future<bool>.sync(() {
        if (_disposed || _lease?.token != token ||
            (sessionGeneration != null && _lease?.sessionGeneration != sessionGeneration)) return false;
        return _releaseHeldLease(reason: reason);
      });

  Future<bool> releaseCurrent({required String reason}) =>
      Future<bool>.sync(() {
        if (_disposed || _lease == null) return false;
        return _releaseHeldLease(reason: reason);
      });

  Future<bool> forceReleaseForSessionTermination({
    required int invalidatedSessionGeneration,
  }) => Future<bool>.sync(() {
    if (_disposed || _lease?.sessionGeneration != invalidatedSessionGeneration)
      return false;
    return _releaseHeldLease(reason: 'session-terminating');
  });

  bool _releaseHeldLease({required String reason}) {
    final lease = _lease;
    if (lease == null) return false;
    _lease = null;
    _notifyVisit();
    AppLogger().info(
      '[StoryControl] release token=${lease.token} '
      'generation=${lease.sessionGeneration} reason=$reason',
    );
    try {
      _onLeaseReleased?.call(lease);
      _onLeaseReleasedWithReason?.call(lease, reason);
    } finally {
      _start(_exitStoryControl, 'exit');
    }
    return true;
  }

  void _start(FutureOr<void> Function() action, String label) {
    final result = action();
    if (result is Future<void>) {
      unawaited(
        result.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            AppLogger().error(
              '[StoryControl] $label device work failed',
              error: error,
              stackTrace: stack,
            );
          },
        ),
      );
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _visitObservers.clear();
    await _sessionSubscription.cancel();
  }
}
