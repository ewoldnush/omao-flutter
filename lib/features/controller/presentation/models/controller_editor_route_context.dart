import '../../../../core/devices/models/configuration_scope.dart';
import '../../domain/models/waveform.dart';

/// Stable device and configuration identity carried between editor pages.
class ControllerEditorRouteContext {
  const ControllerEditorRouteContext({
    this.logicalDeviceId,
    required this.scope,
    required this.channel,
  });

  /// Present only when the originating product currently has a known Device
  /// runtime entry. Configuration scope is still meaningful without it:
  /// users can edit committed local configuration while the device is offline.
  final String? logicalDeviceId;
  final ConfigurationScope scope;
  final WaveformChannel channel;

  bool get hasDeviceContext => logicalDeviceId != null;

  ControllerEditorRouteContext forChannel(WaveformChannel channel) =>
      ControllerEditorRouteContext(
        logicalDeviceId: logicalDeviceId,
        scope: scope,
        channel: channel,
      );
}
