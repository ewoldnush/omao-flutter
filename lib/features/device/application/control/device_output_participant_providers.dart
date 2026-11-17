import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'device_output_participant_registry.dart';

/// Shared application composition point for Feature-owned output producers.
/// Device owns the registry lifetime; each Feature owns its registration.
final deviceOutputParticipantRegistryProvider =
    Provider<DeviceOutputParticipantRegistry>((ref) {
      final registry = DeviceOutputParticipantRegistry();
      ref.onDispose(registry.dispose);
      return registry;
    });
