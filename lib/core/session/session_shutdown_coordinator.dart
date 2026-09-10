import 'dart:async';

import '../logging/app_logger.dart';
import 'session_lifecycle.dart';
import 'session_task_registry.dart';

/// A service that owns user-scoped work needing explicit session cleanup.
///
/// Implementations must be idempotent. They should stop their producers and
/// cancel subscriptions, but must not reactivate output during termination.
abstract interface class SessionParticipant {
  String get sessionParticipantName;

  Future<void> terminateSession(SessionTermination termination);
}

typedef SessionParticipantErrorReporter =
    void Function(
      SessionParticipant participant,
      Object error,
      StackTrace stackTrace,
    );

/// Runs every session participant after the lifecycle has closed its gate.
///
/// Participants run in registration order. Failure in one participant is
/// isolated so local cleanup still reaches every other participant and the
/// lifecycle always completes as anonymous.
class SessionShutdownCoordinator {
  SessionShutdownCoordinator({
    required SessionLifecycle lifecycle,
    required List<SessionParticipant> participants,
    SessionTaskRegistry? taskRegistry,
    SessionParticipantErrorReporter? onParticipantError,
    this.participantTimeout = const Duration(seconds: 5),
  }) : _lifecycle = lifecycle,
       _participants = List<SessionParticipant>.unmodifiable(participants),
       _taskRegistry = taskRegistry,
       _onParticipantError = onParticipantError {
    if (participantTimeout <= Duration.zero) {
      throw ArgumentError.value(
        participantTimeout,
        'participantTimeout',
        'must be greater than zero',
      );
    }
  }

  final SessionLifecycle _lifecycle;
  final List<SessionParticipant> _participants;
  final SessionTaskRegistry? _taskRegistry;
  final SessionParticipantErrorReporter? _onParticipantError;

  /// Bounds each cleanup step so a stalled plugin cannot trap the lifecycle
  /// in terminating state or prevent later safety cleanup from running.
  final Duration participantTimeout;

  SessionTermination? _runningTermination;

  /// Terminates the active session and returns the shared operation future.
  ///
  /// [SessionLifecycle.beginTermination] closes the output gate before any
  /// participant receives control. Concurrent callers receive the same future
  /// and do not execute the participant list a second time.
  Future<void> terminate(SessionTerminationReason reason) {
    final termination = _lifecycle.beginTermination(reason);
    if (!_lifecycle.isCurrentTermination(termination)) {
      return termination.completion;
    }
    if (identical(_runningTermination, termination)) {
      return termination.completion;
    }

    _runningTermination = termination;
    final invalidatedGeneration = termination.invalidatedGeneration;
    if (invalidatedGeneration != null) {
      // Never wait for a plugin/network cancellation before stopping physical
      // output. The registry removes tasks synchronously, and any async
      // cancellation failure is isolated within the registry.
      unawaited(_taskRegistry?.invalidateGeneration(invalidatedGeneration));
    }
    unawaited(_runTermination(termination));
    return termination.completion;
  }

  Future<void> _runTermination(SessionTermination termination) async {
    try {
      for (final participant in _participants) {
        try {
          await participant
              .terminateSession(termination)
              .timeout(participantTimeout);
        } catch (error, stackTrace) {
          _reportParticipantError(participant, error, stackTrace);
        }
      }
    } finally {
      _lifecycle.completeTermination(termination);
      if (identical(_runningTermination, termination)) {
        _runningTermination = null;
      }
    }
  }

  void _reportParticipantError(
    SessionParticipant participant,
    Object error,
    StackTrace stackTrace,
  ) {
    AppLogger().error(
      '[SessionShutdown] participant ${participant.sessionParticipantName} failed',
      error: error,
      stackTrace: stackTrace,
    );
    _onParticipantError?.call(participant, error, stackTrace);
  }
}
