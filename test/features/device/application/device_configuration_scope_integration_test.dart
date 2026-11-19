import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/devices/models/configuration_scope.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';

import '../../../support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('device.context.configuration.isolates-products', () async {
    final database = TestDatabase();
    final connections = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: [bleConnectionRegistryProvider.overrideWithValue(connections)],
    );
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
      await connections.dispose();
      await database.close();
    });

    container.read(deviceConnectionStoreProvider);
    connections.emit(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'one',
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 3,
      ),
      _connection(
        logicalDeviceId: 'mio',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        sessionId: 7,
      ),
    ]);
    await _flush();

    final oneContext = await container.read(
      deviceContextProvider('one').future,
    );
    final mioContext = await container.read(
      deviceContextProvider('mio').future,
    );
    expect(
      oneContext.configurationScope,
      ConfigurationScope.omaoOne.storageCode,
    );
    expect(
      mioContext.configurationScope,
      ConfigurationScope.omaoMio.storageCode,
    );
    expect(oneContext.capability?.supportedChannels, <WaveformChannel>[
      WaveformChannel.swing,
      WaveformChannel.vibration,
    ]);
    expect(mioContext.capability?.supportedChannels, <WaveformChannel>[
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
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

BleManagedConnection _connection({
  required String logicalDeviceId,
  required String profileId,
  required int sessionId,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-$logicalDeviceId',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: sessionId,
  state: BleConnectionState.ready,
  displayName: logicalDeviceId,
  isOutputAvailable: true,
  deviceInfo: const {},
  serialNumber: 'serial-$logicalDeviceId',
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: sessionId,
    connectedAt: DateTime.utc(2026, 1, 1),
  ),
);

class _SnapshotRegistry extends BleConnectionRegistry {
  _SnapshotRegistry()
    : super(
        discoveryService: _UnusedDiscovery(),
        managerFactory: _unusedManagerFactory,
        identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
      );

  final _changes = StreamController<List<BleManagedConnection>>.broadcast();
  List<BleManagedConnection> _snapshot = const <BleManagedConnection>[];

  @override
  Stream<List<BleManagedConnection>> watchConnections() async* {
    yield List<BleManagedConnection>.unmodifiable(_snapshot);
    yield* _changes.stream;
  }

  void emit(List<BleManagedConnection> connections) {
    _snapshot = List<BleManagedConnection>.unmodifiable(connections);
    _changes.add(_snapshot);
  }

  @override
  Future<void> dispose() async {
    await _changes.close();
    await super.dispose();
  }
}

Never _unusedManagerFactory() => throw UnimplementedError();

class _UnusedDiscovery implements BleDeviceDiscovery {
  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) =>
      const Stream<List<BleDiscoveredDevice>>.empty();

  @override
  Future<void> stop() async {}
}
