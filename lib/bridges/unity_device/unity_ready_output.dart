import '../../features/device/application/control/device_control_actions.dart';
import 'device_output_executor.dart';
import 'device_preparation_coordinator.dart';

/// A confirmed resource, independent of any playback generation.
final class UnityReadyOutput {
  const UnityReadyOutput({required this.identity, required this.grant,
      required this.executor, required this.state});

  final DevicePreparationIdentity identity;
  final DeviceOutputGrant grant;
  final DeviceOutputExecutor executor;
  final DeviceOutputControlState state;
  int get revision => state.revision;
}
