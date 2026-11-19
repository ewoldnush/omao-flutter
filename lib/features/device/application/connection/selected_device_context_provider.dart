import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/configuration_scope.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/device_capability.dart';
import '../../domain/models/device_context.dart';
import 'device_connection_store.dart';
import 'device_context_provider.dart';

/// Feature-facing context for the explicitly selected logical device.
///
/// The target is always available synchronously, including while an offline
/// binding is being read. Features must use [isOutputAvailable] for output
/// decisions and may use a completed [context] for capability/scoped
/// configuration decisions. This prevents features from reinterpreting the
/// connection store or falling back to another ready device.
class SelectedDeviceContext {
  const SelectedDeviceContext({required this.target, this.context});

  final DeviceCurrentTarget target;
  final AsyncValue<DeviceContext>? context;

  String? get logicalDeviceId => target.logicalDeviceId;

  int? get connectionSessionId => target.connectionSessionId;

  bool get hasSelection => logicalDeviceId != null;

  DeviceContext? get device => context?.valueOrNull;

  DeviceContextAvailable? get availableContext => switch (device) {
    DeviceContextAvailable() => device as DeviceContextAvailable,
    _ => null,
  };

  OmaoProductId? get product => availableContext?.product ?? target.product;

  DeviceCapability? get capability => availableContext?.capability;

  ConfigurationScope? get configurationScope =>
      availableContext?.configurationScope;

  /// Runtime output eligibility belongs to the current target. Context only
  /// carries stable identity/capability facts and may be restored offline.
  bool get isOutputAvailable => target.isAvailable;

  bool supportsChannel(WaveformChannel channel) =>
      capability?.supportsChannel(channel) ?? false;

  bool isProduct(OmaoProductId expected) => product == expected;
}

/// The single Device projection business features consume for selected-device
/// identity, capability, scope and exact output availability.
///
/// It deliberately exposes neither [DeviceConnectionStoreState] nor a managed
/// BLE connection. The context value may be loading while Device restores an
/// offline binding, but the target still changes synchronously with selection
/// and connection-session changes.
final selectedDeviceContextProvider = Provider<SelectedDeviceContext>((ref) {
  final target = ref.watch(deviceCurrentTargetProvider);
  final logicalDeviceId = target.logicalDeviceId;
  return SelectedDeviceContext(
    target: target,
    context:
        logicalDeviceId == null
            ? null
            : ref.watch(deviceContextProvider(logicalDeviceId)),
  );
});
