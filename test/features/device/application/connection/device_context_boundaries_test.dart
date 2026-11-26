import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

void main() {
  test(
    'device.context.binding.rejects-untrusted-identity-and-capability',
    () async {
      final cases = <(DeviceBinding?, DeviceContextUnavailableReason)>[
        (null, DeviceContextUnavailableReason.bindingNotFound),
        (
          _binding(isActive: false),
          DeviceContextUnavailableReason.bindingNotFound,
        ),
        (
          _binding(identity: DeviceBindingIdentityStatus.legacy),
          DeviceContextUnavailableReason.identityUnconfirmed,
        ),
        (
          _binding(profileId: null),
          DeviceContextUnavailableReason.identityUnconfirmed,
        ),
        (
          _binding(profileId: 'unknown'),
          DeviceContextUnavailableReason.unknownProfile,
        ),
        (
          _binding(version: null),
          DeviceContextUnavailableReason.unsupportedCapabilityVersion,
        ),
        (
          _binding(version: 2),
          DeviceContextUnavailableReason.unsupportedCapabilityVersion,
        ),
      ];
      for (final (binding, reason) in cases) {
        final container = _container(binding: binding);
        addTearDown(container.dispose);
        final context = await container.read(
          deviceContextProvider('one').future,
        );
        expect(
          context,
          isA<DeviceContextUnavailable>().having(
            (value) => value.reason,
            'reason',
            reason,
          ),
        );
        expect(context.logicalDeviceId, 'one');
      }
    },
  );

  test('device.context.binding.restores-confirmed-product-scope', () async {
    final container = _container(
      binding: _binding(profileId: OmaoMioBleProfileConfiguration.profileId),
    );
    addTearDown(container.dispose);
    final context = await container.read(deviceContextProvider('one').future);
    expect(context, isA<DeviceContextAvailable>());
    final available = context as DeviceContextAvailable;
    expect(available.product, OmaoProductId.omaoMio);
    expect(available.configurationScope, ConfigurationScope.omaoMio);
    expect(available.capabilitySource, DeviceCapabilitySource.bindingCache);
    expect(
      available.capability.supportsChannel(WaveformChannel.vibration),
      isTrue,
    );
    expect(
      available.capability.supportsChannel(WaveformChannel.swing),
      isFalse,
    );
  });

  test('device.context.confirmed-connection.overrides-stale-binding', () async {
    final container = _container(
      binding: _binding(profileId: 'unknown'),
      devices: {
        'one': _connection(
          'one',
          OmaoProductId.omaoOne,
          OmaoOneBleProfileConfiguration.profileId,
        ),
      },
    );
    addTearDown(container.dispose);
    final context = await container.read(deviceContextProvider('one').future);
    expect(context, isA<DeviceContextAvailable>());
    final available = context as DeviceContextAvailable;
    expect(available.product, OmaoProductId.omaoOne);
    expect(
      available.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
    expect(available.configurationScope, ConfigurationScope.omaoOne);
  });

  test(
    'device.context.conflicting-connections.rejects-product-facts',
    () async {
      final container = _container(
        devices: {
          'one': _connection(
            'one',
            OmaoProductId.omaoOne,
            OmaoOneBleProfileConfiguration.profileId,
          ),
          'other': _connection(
            'other',
            OmaoProductId.omaoOne,
            OmaoOneBleProfileConfiguration.profileId,
          ),
        },
      );
      addTearDown(container.dispose);
      final context = await container.read(deviceContextProvider('one').future);
      expect(
        context,
        isA<DeviceContextUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceContextUnavailableReason.conflictingDevices,
        ),
      );
    },
  );

  test(
    'device.context.legacy-entry-without-facts-does-not-grant-context',
    () async {
      final container = _container(
        devices: {'one': _connection('one', null, 'unknown')},
      );
      addTearDown(container.dispose);
      final context = await container.read(deviceContextProvider('one').future);
      expect(
        context,
        isA<DeviceContextUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceContextUnavailableReason.bindingNotFound,
        ),
      );
    },
  );
}

ProviderContainer _container({
  DeviceBinding? binding,
  Map<String, DeviceConnectionViewState> devices = const {},
}) => ProviderContainer(
  overrides: [
    deviceRuntimeStoreProvider.overrideWith(() => _RuntimeStore(devices)),
    deviceBindingByLogicalDeviceProvider(
      'one',
    ).overrideWith((ref) async => binding),
  ],
);

class _RuntimeStore extends DeviceRuntimeStore {
  _RuntimeStore(this.devices);

  final Map<String, DeviceConnectionViewState> devices;

  @override
  DeviceRuntimeState build() {
    const catalog = DeviceProfileFactCatalog();
    return DeviceRuntimeState.entries(
      entriesByLogicalDeviceId: {
        for (final device in devices.values)
          device.logicalDeviceId: DeviceRuntimeEntry(
            snapshot: DeviceRuntimeSnapshot(
              logicalDeviceId: device.logicalDeviceId,
              connectionSessionId: device.connectionSessionId,
              connectionState: DeviceConnectionState.ready,
              displayName: device.displayName,
              isOutputAvailable: device.isOutputAvailable,
              product: device.product,
            ),
            profileFacts: catalog.resolveConfirmed(device.profileId),
            telemetrySupport:
                catalog.resolveConfirmed(device.profileId)?.telemetrySupport,
            admissionProductIntent: null,
          ),
      },
    );
  }
}

DeviceBinding _binding({
  String? profileId = OmaoOneBleProfileConfiguration.profileId,
  int? version = 1,
  bool isActive = true,
  DeviceBindingIdentityStatus identity = DeviceBindingIdentityStatus.resolved,
}) => DeviceBinding(
  deviceId: 'one',
  logicalDeviceId: 'one',
  deviceName: 'One',
  boundAt: DateTime(2026),
  profileId: profileId,
  capabilityVersion: version,
  isActive: isActive,
  identityStatus: identity,
);

DeviceConnectionViewState _connection(
  String id,
  OmaoProductId? product,
  String profileId,
) => DeviceConnectionViewState(
  logicalDeviceId: id,
  platformDeviceId: id,
  connectionSessionId: 1,
  connectionState: BleConnectionState.ready,
  displayName: id,
  batteryLevel: 0,
  isOutputAvailable: true,
  profileId: profileId,
  product: product,
);
