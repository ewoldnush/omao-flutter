import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/features/device/application/connection/device_connection_orchestrator.dart';

void main() {
  test(
    'device.connection-orchestration.anonymous-session.ignores-discovery',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container
          .read(deviceConnectionOrchestratorProvider.notifier)
          .startDiscovery();

      final state = container.read(deviceConnectionOrchestratorProvider);
      expect(state.isDiscovering, isFalse);
      expect(state.candidates, isEmpty);
      expect(state.failure, isNull);
    },
  );
}
