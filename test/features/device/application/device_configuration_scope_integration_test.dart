import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/status/device_status_provider.dart';
import 'package:omao_app/features/device/application/status/device_telemetry_store.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/features/device/domain/models/device_status.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';

import '../../../support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('device.context.configuration.isolates-products', () async {
    final database = TestDatabase();
    final container = ProviderContainer();
    final oneRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(ConfigurationScope.omaoOne),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoOne,
    );
    final mioRepository = ControllerRepositoryImpl(
      database.controllerDaoFor(ConfigurationScope.omaoMio),
      database.db.userDao,
      configurationScope: ConfigurationScope.omaoMio,
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });

    container
        .read(deviceRuntimeStoreProvider.notifier)
        .replace(
          DeviceRuntimeState.entries(
            entriesByLogicalDeviceId: {
              'one': DeviceRuntimeEntry(
                snapshot: const DeviceRuntimeSnapshot(
                  logicalDeviceId: 'one',
                  connectionSessionId: 3,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'ONE',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoOne,
                ),
                telemetrySupport:
                    const DeviceProfileFactCatalog()
                        .resolveConfirmed(
                          OmaoOneBleProfileConfiguration.profileId,
                        )
                        ?.telemetrySupport,
                admissionProductIntent: null,
                profileFacts: const DeviceProfileFactCatalog().resolveConfirmed(
                  OmaoOneBleProfileConfiguration.profileId,
                ),
              ),
              'mio': DeviceRuntimeEntry(
                snapshot: const DeviceRuntimeSnapshot(
                  logicalDeviceId: 'mio',
                  connectionSessionId: 7,
                  connectionState: DeviceConnectionState.ready,
                  displayName: 'MIO',
                  isOutputAvailable: true,
                  product: OmaoProductId.omaoMio,
                ),
                telemetrySupport:
                    const DeviceProfileFactCatalog()
                        .resolveConfirmed(
                          OmaoMioBleProfileConfiguration.profileId,
                        )
                        ?.telemetrySupport,
                admissionProductIntent: null,
                profileFacts: const DeviceProfileFactCatalog().resolveConfirmed(
                  OmaoMioBleProfileConfiguration.profileId,
                ),
              ),
            },
          ),
        );

    final catalog = container.read(deviceConnectionRuntimeCatalogProvider);
    expect(catalog.devices.map((device) => device.logicalDeviceId), [
      'mio',
      'one',
    ]);
    expect(catalog.deviceOf('one')!.connectionSessionId, 3);
    expect(catalog.deviceOf('mio')!.connectionSessionId, 7);

    final telemetry = container.read(deviceTelemetryStoreProvider.notifier);
    final scope = Object();
    telemetry.bindRuntimeScope(scope);
    telemetry.applyPatch(
      logicalDeviceId: 'one',
      connectionSessionId: 3,
      scope: scope,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(11),
      ),
    );
    telemetry.applyPatch(
      logicalDeviceId: 'mio',
      connectionSessionId: 7,
      scope: scope,
      patch: const DeviceTelemetryPatch(
        sourceRevision: 1,
        batteryLevel: DeviceTelemetryAvailable(77),
      ),
    );
    expect(
      (container.read(deviceStatusProvider('one')).batteryLevel
              as DeviceStatusAvailable<int>)
          .value,
      11,
    );
    expect(
      (container.read(deviceStatusProvider('mio')).batteryLevel
              as DeviceStatusAvailable<int>)
          .value,
      77,
    );

    final oneContext = await container.read(
      deviceContextProvider('one').future,
    );
    final mioContext = await container.read(
      deviceContextProvider('mio').future,
    );
    expect(
      (oneContext as DeviceContextAvailable).configurationScope,
      ConfigurationScope.omaoOne,
    );
    expect(
      (mioContext as DeviceContextAvailable).configurationScope,
      ConfigurationScope.omaoMio,
    );
    expect(oneContext.capability.supportedChannels, <WaveformChannel>[
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(mioContext.capability.supportedChannels, <WaveformChannel>[
      WaveformChannel.vibration,
    ]);

    final oneWaveformId = await oneRepository.saveWaveform(
      const Waveform(
        id: 0,
        name: '共享名称 vibration',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    final mioWaveformId = await mioRepository.saveWaveform(
      const Waveform(
        id: 0,
        name: '共享名称 vibration',
        channel: WaveformChannel.vibration,
        kind: WaveformKind.custom,
        isBuiltIn: false,
      ),
    );
    await oneRepository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: oneWaveformId,
      ),
    );
    await mioRepository.setFavoriteSlot(
      FavoriteSlot(
        channel: WaveformChannel.vibration,
        page: 0,
        index: 0,
        waveformId: mioWaveformId,
      ),
    );

    expect((await oneRepository.getAllWaveforms()).single.id, oneWaveformId);
    expect((await mioRepository.getAllWaveforms()).single.id, mioWaveformId);
    expect(
      (await oneRepository.getAllFavoriteSlots()).single.waveformId,
      oneWaveformId,
    );
    expect(
      (await mioRepository.getAllFavoriteSlots()).single.waveformId,
      mioWaveformId,
    );

    await mioRepository.resetWaveformConfigurationToOfficialDefaults();

    expect(await oneRepository.getWaveformById(oneWaveformId), isNotNull);
    expect(
      (await oneRepository.getAllFavoriteSlots()).single.waveformId,
      oneWaveformId,
    );
    expect(await mioRepository.getWaveformById(mioWaveformId), isNull);
    expect(
      (await mioRepository.getAllWaveforms()).every(
        (waveform) => waveform.channel == WaveformChannel.vibration,
      ),
      isTrue,
    );
  });

  test('device.runtime.preserves-other-product-on-reconnect', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const facts = DeviceProfileFactCatalog();
    final oneFacts =
        facts.resolveConfirmed(OmaoOneBleProfileConfiguration.profileId)!;
    final mioFacts =
        facts.resolveConfirmed(OmaoMioBleProfileConfiguration.profileId)!;
    DeviceRuntimeEntry entry({
      required String id,
      required int sessionId,
      required DeviceProfileFacts profileFacts,
    }) => DeviceRuntimeEntry(
      snapshot: DeviceRuntimeSnapshot(
        logicalDeviceId: id,
        connectionSessionId: sessionId,
        connectionState: DeviceConnectionState.ready,
        displayName: id,
        isOutputAvailable: true,
        product: profileFacts.product,
      ),
      profileFacts: profileFacts,
      telemetrySupport: profileFacts.telemetrySupport,
      admissionProductIntent: null,
    );

    final store = container.read(deviceRuntimeStoreProvider.notifier);
    store.replace(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: {
          'one': entry(id: 'one', sessionId: 3, profileFacts: oneFacts),
          'mio': entry(id: 'mio', sessionId: 7, profileFacts: mioFacts),
        },
      ),
    );
    final mioBefore = container.read(deviceRuntimeProvider('mio'));

    store.replace(
      DeviceRuntimeState.entries(
        entriesByLogicalDeviceId: {
          'one': entry(id: 'one', sessionId: 4, profileFacts: oneFacts),
          'mio': entry(id: 'mio', sessionId: 7, profileFacts: mioFacts),
        },
      ),
    );

    expect(
      container.read(deviceRuntimeProvider('one'))?.connectionSessionId,
      4,
    );
    final mioAfter = container.read(deviceRuntimeProvider('mio'));
    expect(mioAfter, isNotNull);
    expect(mioAfter!.connectionSessionId, mioBefore!.connectionSessionId);
    expect(mioAfter.product, OmaoProductId.omaoMio);
    final mioContext = await container.read(
      deviceContextProvider('mio').future,
    );
    expect(
      (mioContext as DeviceContextAvailable).configurationScope,
      ConfigurationScope.omaoMio,
    );
  });
}
