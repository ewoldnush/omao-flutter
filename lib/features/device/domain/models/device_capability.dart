import '../../../../core/devices/models/device_channel.dart';

/// Stable business capabilities, independent of connection state and protocol.
final class DeviceCapability {
  DeviceCapability._({required this.supportedChannels, required this.version});

  factory DeviceCapability.create({
    required Iterable<WaveformChannel> supportedChannels,
    required int version,
  }) {
    final channels = supportedChannels.toList(growable: false);
    if (channels.isEmpty || channels.toSet().length != channels.length) {
      throw ArgumentError('supportedChannels must be non-empty and distinct');
    }
    if (version < 1) {
      throw ArgumentError.value(version, 'version', 'must be >= 1');
    }
    final sorted = [...channels]
      ..sort((left, right) => left.index.compareTo(right.index));
    return DeviceCapability._(
      supportedChannels: List<WaveformChannel>.unmodifiable(sorted),
      version: version,
    );
  }

  final List<WaveformChannel> supportedChannels;
  final int version;

  bool supportsChannel(WaveformChannel channel) =>
      supportedChannels.contains(channel);
}
