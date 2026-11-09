import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/devices/models/configuration_scope.dart';
import '../../../controller/application/providers/controller_providers.dart';
import '../../../controller/domain/models/device_binding.dart';
import '../../domain/models/device_context.dart';
import '../../domain/services/ble_profile_product_resolver.dart';
import 'device_capability_catalog.dart';
import 'device_connection_store.dart';

/// Transitional binding adapter. Storage ownership will move to Device.
final deviceContextProvider = FutureProvider.autoDispose
    .family<DeviceContext, String>((ref, logicalDeviceId) async {
      final store = ref.watch(deviceConnectionStoreProvider);
      final online = store.deviceOf(logicalDeviceId);
      if (online != null && online.connectionState == BleConnectionState.ready) {
        final product = online.product;
        if (product != null && store.hasConflictingDevicesForProduct(product)) {
          return DeviceContext(
            logicalDeviceId: logicalDeviceId,
            unavailableReason: DeviceContextUnavailableReason.conflictingDevices,
          );
        }
        final capability = DeviceCapabilityCatalog.resolve(online.profileId);
        return DeviceContext(
          logicalDeviceId: logicalDeviceId,
          product: product,
          configurationScope: capability == null || product == null
              ? null
              : ConfigurationScope.forProduct(product).storageCode,
          capability: capability,
          capabilitySource: capability == null
              ? null
              : DeviceCapabilitySource.confirmedConnection,
          connectionSessionId: online.connectionSessionId,
          connectionState: switch (online.connectionState) {
            BleConnectionState.ready => DeviceContextConnectionState.ready,
            BleConnectionState.connecting || BleConnectionState.discovering => DeviceContextConnectionState.connecting,
            BleConnectionState.reconnecting => DeviceContextConnectionState.reconnecting,
            BleConnectionState.disconnecting => DeviceContextConnectionState.disconnecting,
            _ => DeviceContextConnectionState.offline,
          },
          isOutputAvailable: capability != null &&
              online.connectionState == BleConnectionState.ready &&
              online.isOutputAvailable,
          unavailableReason: capability == null
              ? DeviceContextUnavailableReason.unknownProfile
              : null,
        );
      }

      final binding = await ref.watch(
        deviceBindingByLogicalDeviceProvider(logicalDeviceId).future,
      );
      if (binding == null || !binding.isActive) {
        return DeviceContext(
          logicalDeviceId: logicalDeviceId,
          unavailableReason: DeviceContextUnavailableReason.bindingNotFound,
        );
      }
      if (binding.identityStatus != DeviceBindingIdentityStatus.resolved ||
          binding.profileId == null) {
        return DeviceContext(
          logicalDeviceId: logicalDeviceId,
          unavailableReason: DeviceContextUnavailableReason.identityUnconfirmed,
        );
      }
      final profileId = binding.profileId!;
      final product = BleProfileProductResolver.tryResolveProfileId(profileId);
      final knownCapability = DeviceCapabilityCatalog.resolve(profileId);
      if (knownCapability == null || product == null) {
        return DeviceContext(
          logicalDeviceId: logicalDeviceId,
          unavailableReason: DeviceContextUnavailableReason.unknownProfile,
        );
      }
      final version = binding.capabilityVersion;
      final capability = version == null
          ? null
          : DeviceCapabilityCatalog.resolve(profileId, version: version);
      return DeviceContext(
        logicalDeviceId: logicalDeviceId,
        product: product,
        connectionSessionId: online?.connectionSessionId,
        connectionState: online?.connectionState == BleConnectionState.reconnecting
            ? DeviceContextConnectionState.reconnecting
            : online?.connectionState == BleConnectionState.connecting
                ? DeviceContextConnectionState.connecting
                : online?.connectionState == BleConnectionState.disconnecting
                    ? DeviceContextConnectionState.disconnecting
                    : DeviceContextConnectionState.offline,
        configurationScope: capability == null
            ? null
            : ConfigurationScope.forProduct(product).storageCode,
        capability: capability,
        capabilitySource: capability == null ? null : DeviceCapabilitySource.bindingCache,
        unavailableReason: capability == null
            ? DeviceContextUnavailableReason.unsupportedCapabilityVersion
            : null,
      );
    });
