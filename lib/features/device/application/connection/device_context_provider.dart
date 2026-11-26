import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../facts/device_profile_fact_catalog.dart';
import '../providers/device_binding_providers.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/models/device_context.dart';
import 'device_connection_policy.dart';
import 'device_runtime_store.dart';

final deviceContextProvider = FutureProvider.autoDispose
    .family<DeviceContext, String>((ref, logicalDeviceId) async {
      final runtime = ref.watch(deviceRuntimeStoreProvider);
      final entry = runtime.entriesByLogicalDeviceId[logicalDeviceId];
      if (entry != null) {
        return DeviceContextResolver.resolve(
          logicalDeviceId: logicalDeviceId,
          onlineFacts: entry.profileFacts,
          runtimeSummary: runtime.summary(),
          maximumConnectionsByProduct:
              ref
                  .watch(deviceConnectionPolicyProvider)
                  .maxActiveConnectionsByProduct,
          profileFactCatalog: ref.read(deviceProfileFactCatalogProvider),
        );
      }

      final binding = await ref.watch(
        deviceBindingByLogicalDeviceProvider(logicalDeviceId).future,
      );
      // A binding lookup may have completed after a runtime entry appeared.
      // Online confirmed facts always win over the historical binding cache.
      final latestEntry =
          ref
              .read(deviceRuntimeStoreProvider)
              .entriesByLogicalDeviceId[logicalDeviceId];
      return DeviceContextResolver.resolve(
        logicalDeviceId: logicalDeviceId,
        onlineFacts: latestEntry?.profileFacts,
        runtimeSummary: ref.read(deviceRuntimeStoreProvider).summary(),
        maximumConnectionsByProduct:
            ref
                .read(deviceConnectionPolicyProvider)
                .maxActiveConnectionsByProduct,
        binding: binding,
        profileFactCatalog: ref.read(deviceProfileFactCatalogProvider),
      );
    });

/// Pure projection from admitted runtime facts or an offline binding.
///
/// Online facts are frozen by the Runtime reducer. A binding is deliberately
/// ignored while those facts exist, even when the binding is stale or invalid.
class DeviceContextResolver {
  const DeviceContextResolver._();

  static DeviceContext resolve({
    required String logicalDeviceId,
    required DeviceProfileFacts? onlineFacts,
    required DeviceRuntimeSummary runtimeSummary,
    required Map<OmaoProductId, int> maximumConnectionsByProduct,
    DeviceBinding? binding,
    required DeviceProfileFactCatalog profileFactCatalog,
  }) {
    if (onlineFacts case final facts?) {
      final activeIds =
          runtimeSummary.activeLogicalDeviceIdsByProduct[facts.product] ??
          const <String>{};
      final maximum = maximumConnectionsByProduct[facts.product];
      if (maximum is! int || activeIds.length > maximum) {
        return DeviceContextUnavailable(
          logicalDeviceId: logicalDeviceId,
          reason: DeviceContextUnavailableReason.conflictingDevices,
        );
      }
      return DeviceContextAvailable(
        logicalDeviceId: logicalDeviceId,
        product: facts.product,
        capability: facts.capability,
        capabilitySource: DeviceCapabilitySource.confirmedConnection,
      );
    }

    if (binding == null || !binding.isActive) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason: DeviceContextUnavailableReason.bindingNotFound,
      );
    }
    if (binding.identityStatus != DeviceBindingIdentityStatus.resolved ||
        binding.profileId == null) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason: DeviceContextUnavailableReason.identityUnconfirmed,
      );
    }
    final facts = profileFactCatalog.resolveBinding(
      binding.profileId!,
      binding.capabilityVersion,
    );
    if (facts == null) {
      return DeviceContextUnavailable(
        logicalDeviceId: logicalDeviceId,
        reason:
            profileFactCatalog.resolveConfirmed(binding.profileId!) == null
                ? DeviceContextUnavailableReason.unknownProfile
                : DeviceContextUnavailableReason.unsupportedCapabilityVersion,
      );
    }
    return DeviceContextAvailable(
      logicalDeviceId: logicalDeviceId,
      product: facts.product,
      capability: facts.capability,
      capabilitySource: DeviceCapabilitySource.bindingCache,
    );
  }
}
