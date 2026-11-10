import '../../../../core/devices/models/configuration_scope.dart';
import '../../domain/models/waveform.dart';

/// Stable device and configuration identity carried between editor pages.
class ControllerEditorRouteContext {
  const ControllerEditorRouteContext({
    required this.logicalDeviceId,
    required this.scope,
    required this.channel,
  });

  final String logicalDeviceId;
  final ConfigurationScope scope;
  final WaveformChannel channel;

  ControllerEditorRouteContext forChannel(WaveformChannel channel) =>
      ControllerEditorRouteContext(
        logicalDeviceId: logicalDeviceId,
        scope: scope,
        channel: channel,
      );
}
