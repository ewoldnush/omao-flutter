import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/devices/models/device_channel.dart';
import '../../../features/device/application/connection/device_context_provider.dart';

/// Capability facts copied from the same runtime entry as the session id.
final class UnityDeviceCapabilitySnapshot {
  UnityDeviceCapabilitySnapshot({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.capabilityVersion,
    required Iterable<WaveformChannel> supportedChannels,
  }) : supportedChannels = Set.unmodifiable(supportedChannels);

  final String logicalDeviceId;
  final int connectionSessionId;
  final int capabilityVersion;
  final Set<WaveformChannel> supportedChannels;
}

/// The only Bridge adapter that reads Device's internal runtime projection.
final deviceSessionCapabilityProvider = Provider.family<
  UnityDeviceCapabilitySnapshot?,
  String
>((ref, logicalDeviceId) {
  final source = ref.watch(deviceContextRuntimeSourceProvider(logicalDeviceId));
  final session = source.connectionSessionId;
  final capability = source.profileFacts?.capability;
  if (session == null || capability == null) return null;
  return UnityDeviceCapabilitySnapshot(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: session,
    capabilityVersion: capability.version,
    supportedChannels: capability.supportedChannels,
  );
});
