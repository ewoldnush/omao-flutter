import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_product_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/providers/device_product_history_providers.dart';
import 'package:omao_app/features/device/data/device_product_history_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_product_history.dart';
import 'package:omao_app/features/device/domain/repositories/device_product_history_repository.dart';

import '../../../support/fake_user_storage.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestResources resources;
  late FakeUserStorage storageFixture;
  late UserStorageService storage;

  setUp(() async {
    resources = TestResources();
    storageFixture = resources.own(
      await FakeUserStorage.create(),
      (value) => value.dispose(),
    );
    storage = await storageFixture.open('controller-products-user');
  });

  tearDown(() => resources.dispose());

  test(
    'controller.product-page.reads-connected-products-in-display-order',
    () async {
      final repository = _FakeDeviceProductHistoryRepository(
        histories: [
          _history(OmaoProductId.omaoMio),
          _history(OmaoProductId.omaoOne),
          _history(OmaoProductId.omaoMio),
        ],
      );
      final container = _containerFor(resources, storage, repository);

      expect(await container.read(connectedControllerProductsProvider.future), [
        ControllerProduct.omaoOne,
        ControllerProduct.omaoMio,
      ]);
    },
  );

  test(
    'controller.product-page.presentation-order.uses-catalog-order',
    () async {
      final container = _containerFor(
        resources,
        storage,
        _FakeDeviceProductHistoryRepository(
          histories: [
            _history(OmaoProductId.omaoMio),
            _history(OmaoProductId.omaoOne),
            _history(OmaoProductId.omaoMio),
          ],
        ),
      );

      await container.read(connectedControllerProductsProvider.future);

      expect(container.read(controllerProductPresentationOrderProvider), [
        ControllerProduct.omaoOne,
        ControllerProduct.omaoMio,
      ]);
    },
  );

  test('controller.product-entry-facts.ready-preset-output-is-active', () {
    final container = _factsContainer(
      resources,
      runtimes: [_runtime(OmaoProductId.omaoOne)],
      outputState: _grantedOutputState(DeviceOutputOwner.preset),
      usePositiveStrength: true,
    );

    final facts = container.read(
      controllerProductEntryFactsProvider(ControllerProduct.omaoOne),
    );

    expect(facts.isConnected, isTrue);
    expect(facts.hasActiveStrengthOutput, isTrue);
  });

  test('controller.product-entry-facts.non-preset-owner-is-not-active', () {
    final container = _factsContainer(
      resources,
      runtimes: [_runtime(OmaoProductId.omaoOne)],
      outputState: _grantedOutputState(DeviceOutputOwner.story),
      usePositiveStrength: true,
    );

    final facts = container.read(
      controllerProductEntryFactsProvider(ControllerProduct.omaoOne),
    );

    expect(facts.isConnected, isTrue);
    expect(facts.hasActiveStrengthOutput, isFalse);
  });

  test('controller.product-entry-facts.zero-strength-is-not-active', () {
    final container = _factsContainer(
      resources,
      runtimes: [_runtime(OmaoProductId.omaoOne)],
      outputState: _grantedOutputState(DeviceOutputOwner.preset),
      usePositiveStrength: false,
    );

    expect(
      container
          .read(controllerProductEntryFactsProvider(ControllerProduct.omaoOne))
          .hasActiveStrengthOutput,
      isFalse,
    );
  });

  test('controller.product-entry-facts.mio-preset-output-is-active', () {
    final container = resources.providerContainer(
      overrides: [
        deviceConnectionRuntimeCatalogProvider.overrideWithValue(
          _FakeRuntimeCatalog([
            _runtime(OmaoProductId.omaoMio, logicalDeviceId: 'mio'),
          ]),
        ),
        controllerProductOutputControlStateProvider.overrideWith(
          (ref, product) => _grantedOutputState(
            DeviceOutputOwner.preset,
            logicalDeviceId: 'mio',
          ),
        ),
        mioControllerStateNotifierProvider.overrideWith(
          _PositiveMioControllerStateNotifier.new,
        ),
      ],
    );

    final facts = container.read(
      controllerProductEntryFactsProvider(ControllerProduct.omaoMio),
    );

    expect(facts.isConnected, isTrue);
    expect(facts.hasActiveStrengthOutput, isTrue);
  });

  test('controller.product-entry-facts.requires-one-ready-runtime', () {
    final connecting = _factsContainer(
      resources,
      runtimes: [
        _runtime(
          OmaoProductId.omaoOne,
          state: DeviceConnectionState.connecting,
        ),
      ],
      outputState: _grantedOutputState(DeviceOutputOwner.preset),
      usePositiveStrength: true,
    );
    final conflicted = _factsContainer(
      resources,
      runtimes: [
        _runtime(OmaoProductId.omaoOne, logicalDeviceId: 'one-a'),
        _runtime(OmaoProductId.omaoOne, logicalDeviceId: 'one-b'),
      ],
      outputState: _grantedOutputState(DeviceOutputOwner.preset),
      usePositiveStrength: true,
    );

    expect(
      connecting
          .read(controllerProductEntryFactsProvider(ControllerProduct.omaoOne))
          .isConnected,
      isFalse,
    );
    expect(
      conflicted
          .read(controllerProductEntryFactsProvider(ControllerProduct.omaoOne))
          .isConnected,
      isFalse,
    );
  });

  test('controller.product-page.reads-storage-failure-is-exposed', () async {
    final failure = StateError('product history unavailable');
    final container = _containerFor(
      resources,
      storage,
      _FakeDeviceProductHistoryRepository(error: failure),
    );

    await expectLater(
      container.read(connectedControllerProductsProvider.future),
      throwsA(same(failure)),
    );
    expect(
      container.read(connectedControllerProductsProvider).hasError,
      isTrue,
    );
  });

  test('controller.product-page.reads-waits-for-user-storage', () async {
    final deferredStorage = _DeferredUserStorageNotifier();
    final container = resources.providerContainer(
      overrides: [
        userStorageNotifierProvider.overrideWith(() => deferredStorage),
        deviceProductHistoryRepositoryProvider.overrideWithValue(
          _FakeDeviceProductHistoryRepository(),
        ),
      ],
    );

    final result = container.read(connectedControllerProductsProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(connectedControllerProductsProvider).isLoading,
      isTrue,
    );

    deferredStorage.succeed(storage);
    expect(await result, isEmpty);
  });

  test(
    'controller.product-page.reads-refreshes-after-confirmed-connection',
    () async {
      final repository = _FakeDeviceProductHistoryRepository(
        histories: [_history(OmaoProductId.omaoOne)],
      );
      final container = _containerFor(resources, storage, repository);

      expect(await container.read(connectedControllerProductsProvider.future), [
        ControllerProduct.omaoOne,
      ]);

      repository.histories = [
        _history(OmaoProductId.omaoOne),
        _history(OmaoProductId.omaoMio),
      ];
      container
          .read(controllerProductHistoryReadRefreshProvider.notifier)
          .state++;

      expect(await container.read(connectedControllerProductsProvider.future), [
        ControllerProduct.omaoOne,
        ControllerProduct.omaoMio,
      ]);
    },
  );

  test('controller.product-page.reads-exposes-user-storage-failure', () async {
    final failure = StateError('user storage unavailable');
    final repository = _FakeDeviceProductHistoryRepository();
    final container = resources.providerContainer(
      overrides: [
        userStorageNotifierProvider.overrideWith(
          () => _FailingUserStorageNotifier(failure),
        ),
        deviceProductHistoryRepositoryProvider.overrideWithValue(repository),
      ],
    );

    await expectLater(
      container.read(connectedControllerProductsProvider.future),
      throwsA(same(failure)),
    );
    expect(
      container.read(connectedControllerProductsProvider).hasError,
      isTrue,
    );
    expect(repository.getConnectedProductHistoriesCalls, 0);
  });

  test(
    'controller.product-page.reads-persisted-current-user-history',
    () async {
      final repository = DeviceProductHistoryRepositoryImpl(storage.db.userDao);
      await repository.recordProductConnected(
        product: OmaoProductId.omaoMio,
        connectedAt: DateTime.utc(2026, 1, 2),
        deviceId: 'mio-device',
      );
      final container = resources.providerContainer(
        overrides: [
          userStorageNotifierProvider.overrideWith(
            () => _ReadyUserStorageNotifier(storage),
          ),
        ],
      );

      expect(await container.read(connectedControllerProductsProvider.future), [
        ControllerProduct.omaoMio,
      ]);
    },
  );
}

ProviderContainer _containerFor(
  TestResources resources,
  UserStorageService storage,
  DeviceProductHistoryRepository repository,
) => resources.providerContainer(
  overrides: [
    userStorageNotifierProvider.overrideWith(
      () => _ReadyUserStorageNotifier(storage),
    ),
    deviceProductHistoryRepositoryProvider.overrideWithValue(repository),
  ],
);

DeviceProductHistory _history(OmaoProductId product) => DeviceProductHistory(
  product: product,
  firstConnectedAt: DateTime(2026, 1, 1),
  lastConnectedAt: DateTime(2026, 1, 1),
);

ProviderContainer _factsContainer(
  TestResources resources, {
  required List<DeviceRuntimeSnapshot> runtimes,
  required DeviceOutputControlState outputState,
  required bool usePositiveStrength,
}) => resources.providerContainer(
  overrides: [
    deviceConnectionRuntimeCatalogProvider.overrideWithValue(
      _FakeRuntimeCatalog(runtimes),
    ),
    controllerProductOutputControlStateProvider.overrideWith(
      (ref, product) => outputState,
    ),
    oneControllerStateNotifierProvider.overrideWith(
      usePositiveStrength
          ? _PositiveOneControllerStateNotifier.new
          : _ZeroOneControllerStateNotifier.new,
    ),
  ],
);

DeviceRuntimeSnapshot _runtime(
  OmaoProductId product, {
  String logicalDeviceId = 'one',
  DeviceConnectionState state = DeviceConnectionState.ready,
}) => DeviceRuntimeSnapshot(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: 1,
  connectionState: state,
  displayName: logicalDeviceId,
  isOutputAvailable: state == DeviceConnectionState.ready,
  product: product,
);

DeviceOutputControlState _grantedOutputState(
  DeviceOutputOwner owner, {
  String logicalDeviceId = 'one',
}) {
  final target = DeviceSignalControlTarget(
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: 1,
  );
  return DeviceOutputControlState.granted(
    DeviceOutputGrant.internal(
      id: DeviceOutputGrantId(),
      target: target,
      owner: owner,
      output: _NoopDeviceOutput(),
    ),
  );
}

class _PositiveOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() =>
      const OneControllerUiState(swingIntensity: 66);
}

class _ZeroOneControllerStateNotifier extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => const OneControllerUiState();
}

class _PositiveMioControllerStateNotifier extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState(intensity: 66);
}

class _NoopDeviceOutput implements DeviceSignalOutput {
  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _FakeRuntimeCatalog implements DeviceConnectionRuntimeCatalog {
  const _FakeRuntimeCatalog(this.devices);

  @override
  final List<DeviceRuntimeSnapshot> devices;

  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices => devices
      .where(
        (device) =>
            device.connectionState == DeviceConnectionState.ready &&
            device.isOutputAvailable,
      )
      .toList(growable: false);

  @override
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId) {
    final runtime = deviceOf(logicalDeviceId);
    return runtime == null
        ? const DeviceConnectionUnavailable(
          reason: DeviceConnectionUnavailableReason.unknown,
          connectionSessionId: null,
        )
        : DeviceConnectionAvailable(runtime);
  }

  @override
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId) {
    for (final runtime in devices) {
      if (runtime.logicalDeviceId == logicalDeviceId) return runtime;
    }
    return null;
  }
}

class _ReadyUserStorageNotifier extends UserStorageNotifier {
  _ReadyUserStorageNotifier(this._storage);

  final UserStorageService _storage;

  @override
  AsyncValue<UserStorageService> build() => AsyncData(_storage);
}

class _DeferredUserStorageNotifier extends UserStorageNotifier {
  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();

  void succeed(UserStorageService storage) => state = AsyncData(storage);
}

class _FailingUserStorageNotifier extends UserStorageNotifier {
  _FailingUserStorageNotifier(this._error);

  final Object _error;

  @override
  AsyncValue<UserStorageService> build() =>
      AsyncError(_error, StackTrace.empty);
}

class _FakeDeviceProductHistoryRepository
    implements DeviceProductHistoryRepository {
  _FakeDeviceProductHistoryRepository({this.histories = const [], this.error});

  List<DeviceProductHistory> histories;
  final Object? error;
  var getConnectedProductHistoriesCalls = 0;

  @override
  Future<List<DeviceProductHistory>> getConnectedProductHistories() async {
    getConnectedProductHistoriesCalls++;
    if (error != null) throw error!;
    return histories;
  }

  @override
  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  }) async {}
}
