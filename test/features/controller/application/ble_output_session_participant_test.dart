import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';

void main() {
  test(
    'controller.background-cleanup.multi-failure.preserves-ble-safety-stop',
    () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      final calls = <String>[];
      final participant = BleOutputSessionParticipant(
        stopBackgroundControl: () async {
          calls.add('multi');
          throw StateError('window cleanup failed');
        },
        stopCoreBle: (_) async {
          calls.add('safety');
        },
      );
      await participant.terminateSession(termination);
      expect(calls, ['multi', 'safety']);
    },
  );

  test(
    'BLE output cleanup continues to core safety stop after earlier errors',
    () async {
      final lifecycle = SessionLifecycle();
      addTearDown(lifecycle.dispose);
      lifecycle.beginSession('user-1');
      final termination = lifecycle.beginTermination(
        SessionTerminationReason.userLogout,
      );
      final calls = <String>[];
      final failedSteps = <String>[];
      final participant = BleOutputSessionParticipant(
        stopBackgroundControl: () async {
          calls.add('background');
          throw StateError('background cleanup failed');
        },
        stopCoreBle: (_) async => calls.add('coreBle'),
        onStepError: (step, _, __) => failedSteps.add(step),
      );

      await participant.terminateSession(termination);

      expect(calls, ['background', 'coreBle']);
      expect(failedSteps, ['stopBackgroundControl']);
    },
  );

  test('BLE output cleanup isolates a core BLE failure', () async {
    final lifecycle = SessionLifecycle();
    addTearDown(lifecycle.dispose);
    lifecycle.beginSession('user-1');
    final termination = lifecycle.beginTermination(
      SessionTerminationReason.forceLogout,
    );
    final calls = <String>[];
    final failedSteps = <String>[];
    final participant = BleOutputSessionParticipant(
      stopBackgroundControl: () async => calls.add('background'),
      stopCoreBle: (_) async {
        calls.add('coreBle');
        throw StateError('safety stop failed');
      },
      onStepError: (step, _, __) => failedSteps.add(step),
    );

    await participant.terminateSession(termination);

    expect(calls, ['background', 'coreBle']);
    expect(failedSteps, ['stopCoreBle']);
  });
}
