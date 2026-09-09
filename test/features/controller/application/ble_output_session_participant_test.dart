import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';

void main() {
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
        stopSignalModes: () async {
          calls.add('signal');
          throw StateError('signal cleanup failed');
        },
        stopBackgroundControl: () async {
          calls.add('background');
          throw StateError('background cleanup failed');
        },
        stopCoreBle: (_) async => calls.add('coreBle'),
        onStepError: (step, _, __) => failedSteps.add(step),
      );

      await participant.terminateSession(termination);

      expect(calls, ['signal', 'background', 'coreBle']);
      expect(failedSteps, ['stopSignalModes', 'stopBackgroundControl']);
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
      stopSignalModes: () async => calls.add('signal'),
      stopBackgroundControl: () async => calls.add('background'),
      stopCoreBle: (_) async {
        calls.add('coreBle');
        throw StateError('safety stop failed');
      },
      onStepError: (step, _, __) => failedSteps.add(step),
    );

    await participant.terminateSession(termination);

    expect(calls, ['signal', 'background', 'coreBle']);
    expect(failedSteps, ['stopCoreBle']);
  });
}
