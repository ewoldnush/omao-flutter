import 'dart:async';

import 'package:riverpod/riverpod.dart';

/// The externally visible state of the app's authenticated session.
enum SessionStatus {
  /// No authenticated user is allowed to produce user-scoped output.
  anonymous,

  /// A user-scoped session is active.
  active,

  /// Output is closed while the application clears the old session.
  terminating,
}

/// Why an authenticated session is being terminated.
enum SessionTerminationReason {
  userLogout,
  forceLogout,
  accountDeactivation,
  accountSwitch,
  appSecurityEvent,
}

/// Immutable observation of the current session.
class SessionSnapshot {
  const SessionSnapshot({
    required this.status,
    required this.generation,
    this.userId,
  });

  const SessionSnapshot.anonymous()
    : status = SessionStatus.anonymous,
      generation = 0,
      userId = null;

  final SessionStatus status;
  final int generation;
  final String? userId;

  bool get isActive => status == SessionStatus.active;

  @override
  bool operator ==(Object other) {
    return other is SessionSnapshot &&
        other.status == status &&
        other.generation == generation &&
        other.userId == userId;
  }

  @override
  int get hashCode => Object.hash(status, generation, userId);

  @override
  String toString() {
    return 'SessionSnapshot('
        'status: $status, generation: $generation, userId: $userId)';
  }
}

/// A single, idempotent termination operation.
///
/// The coordinator introduced in the next implementation step owns calling
/// [SessionLifecycle.completeTermination] once all participants are stopped.
class SessionTermination {
  const SessionTermination._({
    required this.reason,
    required this.generation,
    required this.invalidatedGeneration,
    required this.resourceContext,
    required this.completion,
  });

  final SessionTerminationReason reason;
  final int generation;

  /// The active generation revoked by this termination, if there was one.
  ///
  /// This is intentionally distinct from [generation]: termination itself
  /// advances the lifecycle generation before cleanup begins.
  final int? invalidatedGeneration;

  /// Immutable identity and storage scope of the revoked session.
  final SessionResourceContext? resourceContext;

  /// Backwards-compatible access to the revoked account identity.
  String? get userId => resourceContext?.userId;
  final Future<void> completion;
}

/// Immutable resource scope captured at session activation.
///
/// Termination code must use this object rather than re-reading current auth
/// or user storage after an asynchronous boundary.
class SessionResourceContext {
  const SessionResourceContext({
    required this.userId,
    required this.generation,
    required this.storageEpoch,
  });

  final String userId;
  final int generation;
  final int storageEpoch;
}

/// Immutable capability captured by account-scoped asynchronous work.
///
/// A lease never becomes valid again. In particular, logging in again with
/// the same user id creates a new generation and leaves any previous lease
/// invalid. Consumers must check [isCurrent] after asynchronous boundaries
/// before producing user-visible output or mutating shared user state.
class SessionLease {
  const SessionLease._(this._lifecycle, this.generation, this.userId);

  final SessionLifecycle _lifecycle;
  final int generation;
  final String userId;

  bool get isCurrent {
    final snapshot = _lifecycle.snapshot;
    return _lifecycle.isActiveGeneration(generation) &&
        snapshot.userId == userId;
  }

  void throwIfInvalid() {
    if (!isCurrent) {
      throw StateError('The account session lease is no longer active');
    }
  }
}

/// App-wide account-session gate.
///
/// A producer must capture [generation] before starting asynchronous work and
/// call [isActiveGeneration] immediately before changing user-visible output.
/// Incrementing the generation before cleanup starts invalidates callbacks from
/// the old account even if they complete after another account logs in.
class SessionLifecycle {
  final StreamController<SessionSnapshot> _changes =
      StreamController<SessionSnapshot>.broadcast(sync: true);

  SessionSnapshot _snapshot = const SessionSnapshot.anonymous();
  SessionResourceContext? _activeResourceContext;
  _InFlightTermination? _inFlightTermination;
  var _isDisposed = false;

  SessionSnapshot get snapshot => _snapshot;

  Stream<SessionSnapshot> get changes => _changes.stream;

  int get generation => _snapshot.generation;

  bool get isActive => _snapshot.isActive;

  SessionResourceContext? get activeResourceContext =>
      _snapshot.isActive ? _activeResourceContext : null;

  /// Returns a capability for the current account session, or null while the
  /// app is anonymous/terminating. Callers should capture this once per
  /// async operation rather than re-reading login state after an await.
  SessionLease? get activeLease {
    final userId = _snapshot.userId;
    if (!_snapshot.isActive || userId == null) return null;
    return SessionLease._(this, _snapshot.generation, userId);
  }

  /// Returns the active account capability or throws outside an active
  /// session. This is appropriate for operations that must never start
  /// anonymously.
  SessionLease requireActiveLease() {
    return activeLease ??
        (throw StateError('No active account session is available'));
  }

  /// True only for work created during the currently active session.
  bool isActiveGeneration(int generation) {
    return _snapshot.isActive && _snapshot.generation == generation;
  }

  /// Activates a freshly initialized user session.
  ///
  /// Callers must finish switching user-scoped storage before this method.
  void beginSession(String userId, {int storageEpoch = 0}) {
    _ensureNotDisposed();
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'must not be empty');
    }
    if (_inFlightTermination != null) {
      throw StateError(
        'Cannot start a session while termination is in progress',
      );
    }

    final generation = _snapshot.generation + 1;
    _activeResourceContext = SessionResourceContext(
      userId: normalizedUserId,
      generation: generation,
      storageEpoch: storageEpoch,
    );
    _setSnapshot(
      SessionSnapshot(
        status: SessionStatus.active,
        generation: generation,
        userId: normalizedUserId,
      ),
    );
  }

  /// Closes the output gate synchronously and returns the shared termination.
  ///
  /// Repeated calls while a termination is underway return the exact same
  /// operation, so concurrent 401 responses cannot start duplicate cleanup.
  SessionTermination beginTermination(SessionTerminationReason reason) {
    _ensureNotDisposed();
    final existing = _inFlightTermination;
    if (existing != null) return existing.operation;

    if (_snapshot.status == SessionStatus.anonymous) {
      return SessionTermination._(
        reason: reason,
        generation: _snapshot.generation,
        invalidatedGeneration: null,
        resourceContext: null,
        completion: Future<void>.value(),
      );
    }

    final completer = Completer<void>();
    final operation = SessionTermination._(
      reason: reason,
      generation: _snapshot.generation + 1,
      invalidatedGeneration: _snapshot.generation,
      resourceContext: _activeResourceContext,
      completion: completer.future,
    );
    _inFlightTermination = _InFlightTermination(operation, completer);
    _setSnapshot(
      SessionSnapshot(
        status: SessionStatus.terminating,
        generation: operation.generation,
      ),
    );
    return operation;
  }

  /// Whether [operation] is the termination currently owning this lifecycle.
  ///
  /// This lets the shutdown coordinator distinguish a newly created operation
  /// from an already anonymous lifecycle without exposing mutable internals.
  bool isCurrentTermination(SessionTermination operation) {
    return identical(_inFlightTermination?.operation, operation);
  }

  /// Marks [operation] complete and enters the anonymous state.
  ///
  /// A stale completion is ignored, preserving a newer lifecycle transition.
  void completeTermination(SessionTermination operation) {
    _ensureNotDisposed();
    final inFlight = _inFlightTermination;
    if (inFlight == null || !identical(inFlight.operation, operation)) return;

    _inFlightTermination = null;
    _activeResourceContext = null;
    _setSnapshot(
      SessionSnapshot(
        status: SessionStatus.anonymous,
        generation: operation.generation,
      ),
    );
    inFlight.completer.complete();
  }

  void _setSnapshot(SessionSnapshot next) {
    _snapshot = next;
    if (!_changes.isClosed) _changes.add(next);
  }

  void _ensureNotDisposed() {
    if (_isDisposed) throw StateError('SessionLifecycle has been disposed');
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _changes.close();
  }
}

class _InFlightTermination {
  const _InFlightTermination(this.operation, this.completer);

  final SessionTermination operation;
  final Completer<void> completer;
}

/// The process-wide lifecycle; feature services can depend on this provider
/// without depending on authentication UI state.
final sessionLifecycleProvider = Provider<SessionLifecycle>((ref) {
  final lifecycle = SessionLifecycle();
  ref.onDispose(lifecycle.dispose);
  return lifecycle;
});
