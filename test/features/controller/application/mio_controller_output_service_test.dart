import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/mio_controller_output_service.dart';

void main() {
  test('controller.mio-output.submit.rejects-without-target', () {
    final service = MioOutputService();

    final result = service.submitIntent(
      const MioControllerOutputIntent(
        logicalDeviceId: 'mio-1',
        connectionSessionId: 1,
        presetId: 'mio.suction.default',
        strength: 33,
      ),
    );

    expect(result, MioOutputSubmissionResult.noActiveTarget);
    expect(service.coordinator.activeIntent, isNull);
  });

  test('controller.mio-output.submit.accepts-current-target-session', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);

    final intent = const MioControllerOutputIntent(
      logicalDeviceId: 'mio-1',
      connectionSessionId: 1,
      presetId: 'mio.suction.default',
      strength: 66,
    );
    expect(service.submitIntent(intent), MioOutputSubmissionResult.accepted);
    expect(service.coordinator.activeIntent, same(intent));
  });

  test('controller.mio-output.submit.rejects-stale-target-session', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 2);

    final result = service.submitIntent(
      const MioControllerOutputIntent(
        logicalDeviceId: 'mio-1',
        connectionSessionId: 1,
        presetId: 'mio.suction.default',
        strength: 33,
      ),
    );

    expect(result, MioOutputSubmissionResult.staleTargetSession);
    expect(service.coordinator.activeIntent, isNull);
  });

  test('controller.mio-output.submit.rejects-invalid-input', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);

    expect(
      service.submitIntent(
        const MioControllerOutputIntent(
          logicalDeviceId: 'mio-1',
          connectionSessionId: 1,
          presetId: '',
          strength: 33,
        ),
      ),
      MioOutputSubmissionResult.invalidPreset,
    );
    expect(
      service.submitIntent(
        const MioControllerOutputIntent(
          logicalDeviceId: 'mio-1',
          connectionSessionId: 1,
          presetId: 'mio.suction.default',
          strength: 101,
        ),
      ),
      MioOutputSubmissionResult.invalidStrength,
    );
  });

  test('controller.mio-output.submit.accepts-strength-boundaries', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);

    expect(
      service.submitIntent(
        const MioControllerOutputIntent(
          logicalDeviceId: 'mio-1',
          connectionSessionId: 1,
          presetId: 'mio.suction.default',
          strength: 0,
        ),
      ),
      MioOutputSubmissionResult.accepted,
    );
    expect(
      service.submitIntent(
        const MioControllerOutputIntent(
          logicalDeviceId: 'mio-1',
          connectionSessionId: 1,
          presetId: 'mio.suction.default',
          strength: 100,
        ),
      ),
      MioOutputSubmissionResult.accepted,
    );
  });

  test('controller.mio-output.bind.replaces-target-and-clears-intent', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);
    service.submitIntent(
      const MioControllerOutputIntent(
        logicalDeviceId: 'mio-1',
        connectionSessionId: 1,
        presetId: 'mio.suction.default',
        strength: 33,
      ),
    );

    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 2);

    expect(service.coordinator.logicalDeviceId, 'mio-1');
    expect(service.coordinator.connectionSessionId, 2);
    expect(service.coordinator.activeIntent, isNull);
  });

  test('controller.mio-output.stop.clears-only-current-target', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);
    service.submitIntent(
      const MioControllerOutputIntent(
        logicalDeviceId: 'mio-1',
        connectionSessionId: 1,
        presetId: 'mio.suction.default',
        strength: 33,
      ),
    );

    expect(
      service.stopForTarget(
        logicalDeviceId: 'mio-other',
        connectionSessionId: 1,
      ),
      isFalse,
    );
    expect(service.coordinator.activeIntent, isNotNull);
    expect(
      service.stopForTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1),
      isTrue,
    );
    expect(service.coordinator.activeIntent, isNull);
  });

  test('controller.mio-output.clear.removes-target-and-intent', () {
    final service = MioOutputService();
    service.bindTarget(logicalDeviceId: 'mio-1', connectionSessionId: 1);
    service.submitIntent(
      const MioControllerOutputIntent(
        logicalDeviceId: 'mio-1',
        connectionSessionId: 1,
        presetId: 'mio.suction.default',
        strength: 33,
      ),
    );

    service.clearTarget();

    expect(service.coordinator.logicalDeviceId, isNull);
    expect(service.coordinator.connectionSessionId, isNull);
    expect(service.coordinator.activeIntent, isNull);
  });
}
