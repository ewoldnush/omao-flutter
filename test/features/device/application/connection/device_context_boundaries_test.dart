import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_output_stop_registry.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';

import '../../../../support/test_database.dart';
import '../../../../support/test_resources.dart';

void main() {
  test(
    'device.target.output-domain.projects-stopping-separately-from-failure',
    () {
      const runtime = DeviceRuntimeSnapshot(
        logicalDeviceId: 'mio',
        connectionSessionId: 1,
        connectionState: DeviceConnectionState.ready,
        displayName: 'MIO',
        isOutputAvailable: true,
        product: OmaoProductId.omaoMio,
      );

      expect(
        resolveDeviceTargetAvailability(
          runtime,
          outputDomain: const DeviceOutputDomainUnavailable(
            DeviceOutputDomainUnavailableReason.stopPending,
          ),
        ),
        isA<DeviceTargetUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceTargetUnavailableReason.outputStopping,
        ),
      );
      expect(
        resolveDeviceTargetAvailability(
          runtime,
          outputDomain: const DeviceOutputDomainUnavailable(
            DeviceOutputDomainUnavailableReason.safetyStopFailed,
          ),
        ),
        isA<DeviceTargetUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceTargetUnavailableReason.outputUnavailable,
        ),
      );
    },
  );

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

  test('device.runtime.blocks-conflicting-product-devices', () async {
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
    expect(
      container.read(deviceTargetProvider('one')),
      isA<DeviceTargetUnavailable>().having(
        (value) => value.reason,
        'reason',
        DeviceTargetUnavailableReason.productConflict,
      ),
    );
  });

  test('device.context.runtime-source.ignores-unrelated-device-updates', () {
    const catalog = DeviceProfileFactCatalog();
    final oneFacts =
        catalog.resolveConfirmed(OmaoOneBleProfileConfiguration.profileId)!;
    final mioFacts =
        catalog.resolveConfirmed(OmaoMioBleProfileConfiguration.profileId)!;
    final one = _runtimeEntry(
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      displayName: 'ONE',
      facts: oneFacts,
    );
    final before = DeviceContextRuntimeSource.fromRuntime(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: {
          'one': one,
          'mio': _runtimeEntry(
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            displayName: 'MIO',
            facts: mioFacts,
          ),
        },
      ),
      'one',
    );
    final afterUnrelatedUpdate = DeviceContextRuntimeSource.fromRuntime(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: {
          'one': one,
          'mio': _runtimeEntry(
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            displayName: 'MIO refreshed',
            facts: mioFacts,
          ),
        },
      ),
      'one',
    );
    final afterTargetSessionChanged = DeviceContextRuntimeSource.fromRuntime(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: {
          'one': _runtimeEntry(
            logicalDeviceId: 'one',
            connectionSessionId: 2,
            displayName: 'ONE replacement',
            facts: oneFacts,
          ),
          'mio': _runtimeEntry(
            logicalDeviceId: 'mio',
            connectionSessionId: 1,
            displayName: 'MIO',
            facts: mioFacts,
          ),
        },
      ),
      'one',
    );

    expect(afterUnrelatedUpdate, equals(before));
    expect(afterTargetSessionChanged, isNot(equals(before)));
  });

  test(
    'device.target.uses-current-domain-snapshot-during-stream-attach',
    () async {
      final manager = DeviceControlManager(
        adapterFactory: _ReadyAdapterFactory(),
      );
      addTearDown(manager.dispose);
      await manager.handleTargetLifecycle(
        const BleOutputTargetReady(
          BleDeviceOutputTarget(logicalDeviceId: 'mio', connectionSessionId: 1),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          deviceControlManagerProvider.overrideWithValue(manager),
          deviceRuntimeStoreProvider.overrideWith(
            () => _RuntimeStore({
              'mio': _connection(
                'mio',
                OmaoProductId.omaoMio,
                OmaoMioBleProfileConfiguration.profileId,
              ),
            }),
          ),
        ],
      );
      addTearDown(container.dispose);

      // The StreamProvider is loading on this first read. The current manager
      // snapshot must still make this ready MIO session targetable so the first
      // strength interaction is not dropped.
      expect(
        container.read(deviceTargetProvider('mio')),
        isA<DeviceTargetAvailable>(),
      );

      // The fallback is only for attachment. A later lifecycle update still
      // has to flow through StreamProvider and revoke the exact target.
      final subscription = container.listen<DeviceTargetAvailability>(
        deviceTargetProvider('mio'),
        (_, _) {},
      );
      addTearDown(subscription.close);
      await manager.handleTargetLifecycle(
        const BleOutputTargetInvalidated(
          BleDeviceOutputTarget(logicalDeviceId: 'mio', connectionSessionId: 1),
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(deviceTargetProvider('mio')),
        isA<DeviceTargetUnavailable>().having(
          (value) => value.reason,
          'reason',
          DeviceTargetUnavailableReason.outputUnavailable,
        ),
      );
    },
  );

  test(
    'device.context.legacy-entry-without-facts-does-not-grant-context',
    () async {
      final container = _container(
        binding: _binding(),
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

  test('device.context.stale-binding.keeps-confirmed-session', () async {
    final binding = Completer<DeviceBinding?>();
    final container = ProviderContainer(
      overrides: [
        deviceBindingByLogicalDeviceProvider(
          'one',
        ).overrideWith((ref) => binding.future),
      ],
    );
    addTearDown(container.dispose);

    final subscription = container.listen(
      deviceContextProvider('one'),
      (_, _) {},
    );
    addTearDown(subscription.close);
    final context = container.read(deviceContextProvider('one').future);
    const catalog = DeviceProfileFactCatalog();
    final facts =
        catalog.resolveConfirmed(OmaoOneBleProfileConfiguration.profileId)!;
    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState.entries(
            entriesByLogicalDeviceId: {
              'one': DeviceRuntimeEntry(
                snapshot: const DeviceRuntimeSnapshot(
                  logicalDeviceId: 'one',
                  connectionSessionId: 4,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'Connected ONE',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoOne,
                ),
                profileFacts: facts,
                telemetrySupport: facts.telemetrySupport,
                admissionProductIntent: null,
              ),
            },
          ),
        );
    binding.complete(_binding(profileId: 'unknown'));

    final resolved = await context;
    expect(resolved, isA<DeviceContextAvailable>());
    final available = resolved as DeviceContextAvailable;
    expect(available.product, OmaoProductId.omaoOne);
    expect(
      available.capabilitySource,
      DeviceCapabilitySource.confirmedConnection,
    );
  });

  test(
    'device.context.persisted-binding.restores-offline-capability',
    () async {
      final resources = TestResources();
      final database = resources.own(
        TestDatabase(),
        (database) => database.close(),
      );
      addTearDown(resources.dispose);
      final repository = DeviceBindingRepositoryImpl(database.db.userDao);
      await repository.saveResolved(_binding());
      final container = ProviderContainer(
        overrides: [
          deviceBindingRepositoryProvider.overrideWithValue(repository),
        ],
      );
      addTearDown(container.dispose);

      final context = await container.read(deviceContextProvider('one').future);
      expect(context, isA<DeviceContextAvailable>());
      final available = context as DeviceContextAvailable;
      expect(available.product, OmaoProductId.omaoOne);
      expect(available.configurationScope, ConfigurationScope.omaoOne);
      expect(available.capabilitySource, DeviceCapabilitySource.bindingCache);
    },
  );

  test(
    'device.context.connection.transitions-between-cache-and-session',
    () async {
      final binding = _binding();
      final container = _container(binding: binding);
      addTearDown(container.dispose);

      final offline = await container.read(deviceContextProvider('one').future);
      expect(
        (offline as DeviceContextAvailable).capabilitySource,
        DeviceCapabilitySource.bindingCache,
      );

      final facts =
          const DeviceProfileFactCatalog().resolveConfirmed(
            OmaoOneBleProfileConfiguration.profileId,
          )!;
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState.entries(
              entriesByLogicalDeviceId: {
                'one': DeviceRuntimeEntry(
                  snapshot: const DeviceRuntimeSnapshot(
                    logicalDeviceId: 'one',
                    connectionSessionId: 4,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'Connected ONE',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  profileFacts: facts,
                  telemetrySupport: facts.telemetrySupport,
                  admissionProductIntent: null,
                ),
              },
            ),
          );
      container.invalidate(deviceContextProvider('one'));
      final online = await container.read(deviceContextProvider('one').future);
      expect(
        (online as DeviceContextAvailable).capabilitySource,
        DeviceCapabilitySource.confirmedConnection,
      );

      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(DeviceRuntimeState.empty());
      container.invalidate(deviceContextProvider('one'));
      final reconnected = await container.read(
        deviceContextProvider('one').future,
      );
      expect(
        (reconnected as DeviceContextAvailable).capabilitySource,
        DeviceCapabilitySource.bindingCache,
      );
    },
  );
}

ProviderContainer _container({
  DeviceBinding? binding,
  Map<String, _RuntimeFixture> devices = const {},
}) => ProviderContainer(
  overrides: [
    deviceRuntimeStoreProvider.overrideWith(() => _RuntimeStore(devices)),
    deviceBindingByLogicalDeviceProvider(
      'one',
    ).overrideWith((ref) async => binding),
  ],
);

DeviceRuntimeEntry _runtimeEntry({
  required String logicalDeviceId,
  required int connectionSessionId,
  required String displayName,
  required DeviceProfileFacts facts,
}) => DeviceRuntimeEntry(
  snapshot: DeviceRuntimeSnapshot(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
    connectionState: DeviceConnectionState.ready,
    displayName: displayName,
    isOutputAvailable: true,
    product: facts.product,
  ),
  profileFacts: facts,
  telemetrySupport: facts.telemetrySupport,
  admissionProductIntent: null,
);

class _RuntimeStore extends DeviceRuntimeStore {
  _RuntimeStore(this.devices);

  final Map<String, _RuntimeFixture> devices;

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

class _RuntimeFixture {
  const _RuntimeFixture({
    required this.logicalDeviceId,
    required this.product,
    required this.profileId,
  });

  final String logicalDeviceId;
  final OmaoProductId? product;
  final String profileId;
  int get connectionSessionId => 1;
  String get displayName => logicalDeviceId;
  bool get isOutputAvailable => true;
}

_RuntimeFixture _connection(
  String id,
  OmaoProductId? product,
  String profileId,
) => _RuntimeFixture(
  logicalDeviceId: id,
  profileId: profileId,
  product: product,
);

class _ReadyAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  @override
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target) =>
      const _ReadyAdapter();
}

class _ReadyAdapter implements DeviceLogicalOutputAdapter {
  const _ReadyAdapter();

  @override
  Set<WaveformChannel> get supportedChannels => {WaveformChannel.vibration};

  @override
  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  }) async => const DeviceOutputAdapterSubmitted();

  @override
  Future<DeviceOutputAdapterSubmissionResult> submitIdle() async =>
      const DeviceOutputAdapterSubmitted();

  @override
  void stop(DeviceOutputStopRequest request) {
    request.reportCompletion(BleOutputStopExecutionResult.stopped);
  }
}
