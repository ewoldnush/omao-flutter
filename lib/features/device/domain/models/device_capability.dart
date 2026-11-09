import '../../../../core/devices/models/device_channel.dart';

/// Stable business capabilities, independent of connection state and protocol.
class DeviceCapability {
  DeviceCapability({
    required Iterable<WaveformChannel> supportedChannels,
    required this.version,
  }) : supportedChannels = List.unmodifiable(supportedChannels) {
    if (this.supportedChannels.isEmpty ||
        this.supportedChannels.toSet().length != this.supportedChannels.length ||
        version < 1) {
      throw ArgumentError('Capabilities require unique channels and a positive version');
    }
  }

  final List<WaveformChannel> supportedChannels;
  final int version;

  bool supportsChannel(WaveformChannel channel) =>
      supportedChannels.contains(channel);
}
