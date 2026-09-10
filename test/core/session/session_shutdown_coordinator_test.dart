import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/session/session_shutdown_coordinator.dart';
import 'package:omao_app/core/session/session_task_registry.dart';

void main() {
  group('core.session.session-shutdown-coordinator', () {
    test('closes-gate-before-the-first-participant-runs', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final observedStatuses = <SessionStatus>[];
      final coordinator = SessionShutdownCoordinator(
        lifecycle: lifecycle,
        participants: [
          _RecordingParticipant(
            'first',
            onTerminate: (termination) {
              observedStatuses.add(lifecycle.snapshot.status);
              expect(
                lifecycle.isActiveGeneration(termination.generation),
                isFalse,
              );
            },
          ),
        ],
      );

      await coordinator.terminate(SessionTerminationReason.userLogout);

      expect(observedStatuses, [SessionStatus.terminating]);
      expect(lifecycle.snapshot.status, SessionStatus.anonymous);
    });

    test('runs-participants-in-registration-order', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final calls = <String>[];
      final coordinator = SessionShutdownCoordinator(
        lifecycle: lifecycle,
        participants: [
          _RecordingParticipant('ble', onTerminate: (_) => calls.add('ble')),
          _RecordingParticipant(
            'audio',
            onTerminate: (_) => calls.add('audio'),
          ),
          _RecordingParticipant(
            'storage',
            onTerminate: (_) => calls.add('storage'),
          ),
        ],
      );

      await coordinator.terminate(SessionTerminationReason.userLogout);

      expect(calls, ['ble', 'audio', 'storage']);
    });

    test(
      'participant-failure-is-isolated-and-later-participants-run',
      () async {
        final lifecycle = SessionLifecycle();
        addTearDown(lifecycle.dispose);
        lifecycle.beginSession('user-1');
        final calls = <String>[];
        final errors = <String>[];
        final coordinator = SessionShutdownCoordinator(
          lifecycle: lifecycle,
          participants: [
            _RecordingParticipant(
              'failing',
              onTerminate: (_) => throw StateError('BLE unavailable'),
            ),
            _RecordingParticipant(
              'storage',
              onTerminate: (_) => calls.add('storage'),
            ),
          ],
          onParticipantError: (participant, _, __) {
            errors.add(participant.sessionParticipantName);
          },
        );

        await coordinator.terminate(SessionTerminationReason.forceLogout);

        expect(errors, ['failing']);
        expect(calls, ['storage']);
        expect(lifecycle.snapshot.status, SessionStatus.anonymous);
      },
    );

    test(
      'times-out-a-stalled-participant-and-completes-anonymization',
      () async {
        final lifecycle = SessionLifecycle();
        addTearDown(lifecycle.dispose);
        lifecycle.beginSession('user-1');
        final calls = <String>[];
        final errors = <String>[];
        final coordinator = SessionShutdownCoordinator(
          lifecycle: lifecycle,
          participantTimeout: const Duration(milliseconds: 10),
          participants: [
            _RecordingParticipant(
              'stalled-plugin',
              onTerminate: (_) => Completer<void>().future,
            ),
            _RecordingParticipant(
              'storage',
              onTerminate: (_) => calls.add('storage'),
            ),
          ],
          onParticipantError: (participant, _, __) {
            errors.add(participant.sessionParticipantName);
          },
        );

        await coordinator.terminate(SessionTerminationReason.userLogout);

        expect(errors, ['stalled-plugin']);
        expect(calls, ['storage']);
        expect(lifecycle.snapshot.status, SessionStatus.anonymous);
      },
    );

    test('concurrent-callers-share-one-cleanup-operation', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final releaseParticipant = Completer<void>();
      var calls = 0;
      final coordinator = SessionShutdownCoordinator(
        lifecycle: lifecycle,
        participants: [
          _RecordingParticipant(
            'slow',
            onTerminate: (_) async {
              calls++;
              await releaseParticipant.future;
            },
          ),
        ],
      );

      final first = coordinator.terminate(SessionTerminationReason.forceLogout);
      final second = coordinator.terminate(SessionTerminationReason.userLogout);

      expect(identical(first, second), isTrue);
      expect(calls, 1);
      releaseParticipant.complete();
      await first;

      expect(lifecycle.snapshot.status, SessionStatus.anonymous);
    });

    test('anonymous-lifecycle-does-not-run-participants', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      var calls = 0;
      final coordinator = SessionShutdownCoordinator(
        lifecycle: lifecycle,
        participants: [
          _RecordingParticipant('unused', onTerminate: (_) => calls++),
        ],
      );

      await coordinator.terminate(SessionTerminationReason.userLogout);

      expect(calls, 0);
      expect(lifecycle.snapshot.status, SessionStatus.anonymous);
    });

    test('invalidates-registered-tasks-before-participant-cleanup', () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final lease = lifecycle.requireActiveLease();
      final calls = <String>[];
      final registry = SessionTaskRegistry();
      registry.register(
        lease,
        label: 'pending-analysis',
        onCancel: () => calls.add('cancel-task'),
      );
      final coordinator = SessionShutdownCoordinator(
        lifecycle: lifecycle,
        taskRegistry: registry,
        participants: [
          _RecordingParticipant(
            'ble',
            onTerminate: (_) => calls.add('stop-ble'),
          ),
        ],
      );

      await coordinator.terminate(SessionTerminationReason.userLogout);

      expect(calls, ['cancel-task', 'stop-ble']);
    });
  });
}

class _RecordingParticipant implements SessionParticipant {
  _RecordingParticipant(
    this.sessionParticipantName, {
    required this.onTerminate,
  });

  @override
  final String sessionParticipantName;
  final FutureOr<void> Function(SessionTermination termination) onTerminate;

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    await onTerminate(termination);
  }
}
