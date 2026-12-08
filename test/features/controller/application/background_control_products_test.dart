import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_device_control_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';

final _devices = StateProvider<List<DeviceRuntimeSnapshot>>((ref) => []);
final _one = StateProvider<OneControllerUiState>(
  (ref) => const OneControllerUiState(),
);
final _mio = StateProvider<MioControllerUiState>(
  (ref) => const MioControllerUiState(),
);
final _loading = StateProvider<bool>((ref) => false);
final _selectedOne = StateProvider<ControllerSelectedDeviceContext>(
  (ref) => const ControllerSelectedDeviceContext(
    logicalDeviceId: null,
    runtime: null,
    target: DeviceTargetUnavailable(
      DeviceTargetUnavailableReason.deviceMissing,
    ),
    context: null,
  ),
);
final _contextOverride = StateProvider<AsyncValue<DeviceContext>?>(
  (ref) => null,
);
final _targetOverride = StateProvider<DeviceTargetAvailability?>((ref) => null);
final _flow = StateProvider<ControllerConnectionFlowState>(
  (ref) => const ControllerConnectionFlowState(),
);

class _Flow extends ControllerConnectionFlowController {
  @override
  ControllerConnectionFlowState build() => ref.watch(_flow);
}

class _One extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => ref.watch(_one);
}

class _Mio extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => ref.watch(_mio);
}

class _Catalog implements DeviceConnectionRuntimeCatalog {
  _Catalog(this.devices);
  @override
  final List<DeviceRuntimeSnapshot> devices;
  @override
  List<DeviceRuntimeSnapshot> get readyOutputDevices =>
      devices
          .where(
            (d) =>
                d.connectionState == DeviceConnectionState.ready &&
                d.isOutputAvailable,
          )
          .toList();
  @override
  DeviceRuntimeSnapshot? deviceOf(String id) =>
      devices.where((d) => d.logicalDeviceId == id).firstOrNull;
  @override
  DeviceConnectionAvailability availabilityOf(String id) =>
      throw UnimplementedError();
}

DeviceRuntimeSnapshot _device(
  OmaoProductId product,
  int session, {
  DeviceConnectionState state = DeviceConnectionState.ready,
  bool output = true,
}) => DeviceRuntimeSnapshot(
  logicalDeviceId: product.name,
  connectionSessionId: session,
  connectionState: state,
  displayName: product.name,
  isOutputAvailable: output,
  product: product,
);
ProviderContainer _container({bool rejectSideEffects = false}) =>
    ProviderContainer(
      overrides: [
        if (rejectSideEffects)
          backgroundDeviceControlBridgeProvider.overrideWith(
            (ref) => throw StateError('Unexpected window access'),
          ),
        if (rejectSideEffects)
          for (final product in OmaoProductId.values)
            controllerPresetOutputControlForProductProvider(
              product,
            ).overrideWith(
              (ref) => throw StateError('Unexpected output access'),
            ),
        deviceConnectionRuntimeCatalogProvider.overrideWith(
          (ref) => _Catalog(ref.watch(_devices)),
        ),
        controllerConnectionFlowProvider.overrideWith(_Flow.new),
        oneControllerStateNotifierProvider.overrideWith(_One.new),
        mioControllerStateNotifierProvider.overrideWith(_Mio.new),
        for (final product in OmaoProductId.values)
          controllerProductDeviceContextProvider(product).overrideWith((ref) {
            final devices =
                ref.watch(_devices).where((d) => d.product == product).toList();
            final device = devices.length == 1 ? devices.single : null;
            if (device == null) {
              return const ControllerSelectedDeviceContext(
                logicalDeviceId: null,
                runtime: null,
                target: DeviceTargetUnavailable(
                  DeviceTargetUnavailableReason.deviceMissing,
                ),
                context: null,
              );
            }
            final loading = ref.watch(_loading);
            return ControllerSelectedDeviceContext(
              logicalDeviceId: device.logicalDeviceId,
              runtime: device,
              target:
                  ref.watch(_targetOverride) ??
                  (device.isOutputAvailable
                      ? DeviceTargetAvailable(
                        product: product,
                        target: DeviceSignalControlTarget(
                          logicalDeviceId: device.logicalDeviceId,
                          connectionSessionId: device.connectionSessionId,
                        ),
                      )
                      : const DeviceTargetUnavailable(
                        DeviceTargetUnavailableReason.outputUnavailable,
                      )),
              context:
                  ref.watch(_contextOverride) ??
                  (loading
                      ? const AsyncLoading()
                      : AsyncData(
                        DeviceContextAvailable(
                          logicalDeviceId: device.logicalDeviceId,
                          product: product,
                          capability: DeviceCapability.create(
                            supportedChannels:
                                product == OmaoProductId.omaoOne
                                    ? WaveformChannel.values
                                    : [WaveformChannel.vibration],
                            version: 1,
                          ),
                          capabilitySource:
                              DeviceCapabilitySource.confirmedConnection,
                        ),
                      )),
            );
          }),
      ],
    );
void main() {
  test(
    'controller.background-products.read.does-not-access-window-or-output',
    () async {
      final c = _container(rejectSideEffects: true);
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [
        _device(OmaoProductId.omaoOne, 1),
        _device(OmaoProductId.omaoMio, 2),
      ];
      final sub = c.listen(backgroundControlProductsProvider, (_, __) {});
      addTearDown(sub.close);
      expect(c.read(backgroundControlProductsProvider), hasLength(2));
      await Future<void>.delayed(Duration.zero);
      expect(
        c
            .read(backgroundControlProductsProvider)
            .every(
              (p) => p.connectionStatus == DeviceConnectionStatus.connected,
            ),
        isTrue,
      );
    },
  );
  test(
    'controller.background-products.one-session.tracks-real-notifier',
    () async {
      final candidates = Completer<ControllerPresetCandidates>();
      final c = ProviderContainer(
        overrides: [
          controllerProductDeviceContextProvider(
            OmaoProductId.omaoOne,
          ).overrideWith((ref) => ref.watch(_selectedOne)),
          oneControllerPresetCandidatesProvider.overrideWith(
            (ref) => candidates.future,
          ),
        ],
      );
      addTearDown(c.dispose);
      expect(
        c.read(oneControllerStateNotifierProvider).logicalDeviceId,
        isNull,
      );
      final device = _device(OmaoProductId.omaoOne, 3);
      c.read(_selectedOne.notifier).state = ControllerSelectedDeviceContext(
        logicalDeviceId: device.logicalDeviceId,
        runtime: device,
        target: DeviceTargetAvailable(
          product: OmaoProductId.omaoOne,
          target: DeviceSignalControlTarget(
            logicalDeviceId: device.logicalDeviceId,
            connectionSessionId: 3,
          ),
        ),
        context: AsyncData(
          DeviceContextAvailable(
            logicalDeviceId: device.logicalDeviceId,
            product: OmaoProductId.omaoOne,
            capability: DeviceCapability.create(
              supportedChannels: WaveformChannel.values,
              version: 1,
            ),
            capabilitySource: DeviceCapabilitySource.confirmedConnection,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final state = c.read(oneControllerStateNotifierProvider);
      expect(
        (state.logicalDeviceId, state.connectionSessionId),
        ('omaoOne', 3),
      );
      expect(state.swingIntensity, 0);
    },
  );
  test(
    'controller.background-products.conflict.disables-ambiguous-product',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [
        _device(OmaoProductId.omaoOne, 1),
        _device(OmaoProductId.omaoOne, 2),
      ];
      final product = c.read(backgroundControlProductsProvider).first;
      expect(product.canControl, isFalse);
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.productConflict,
      );
      expect(product.logicalDeviceId, isNull);
      expect(product.channels, isEmpty);
    },
  );

  test('controller.background-products.session.copy-preserves-identity', () {
    const state = OneControllerUiState(
      logicalDeviceId: 'one',
      connectionSessionId: 2,
      swingIntensity: 33,
    );
    final updated = state.copyWith(vibrationIntensity: 66);
    expect((updated.logicalDeviceId, updated.connectionSessionId), ('one', 2));
    final cleared = updated.copyWith(
      logicalDeviceId: null,
      connectionSessionId: null,
    );
    expect(cleared.logicalDeviceId, isNull);
    expect(cleared.connectionSessionId, isNull);
  });
  test(
    'controller.background-products.connections.projects-independent-products',
    () {
      final c = _container();
      addTearDown(c.dispose);
      expect(
        c
            .read(backgroundControlProductsProvider)
            .map((p) => p.connectionStatus),
        [
          DeviceConnectionStatus.disconnected,
          DeviceConnectionStatus.disconnected,
        ],
      );
      c.read(_devices.notifier).state = [
        _device(OmaoProductId.omaoOne, 1),
        _device(OmaoProductId.omaoMio, 2),
      ];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 1,
        swingIntensity: 33,
        vibrationIntensity: 66,
      );
      c.read(_mio.notifier).state = const MioControllerUiState(
        logicalDeviceId: 'omaoMio',
        connectionSessionId: 2,
        isSelectedTarget: true,
        intensity: 100,
      );
      final products = c.read(backgroundControlProductsProvider);
      expect(products.map((p) => p.productId), [
        OmaoProductId.omaoOne,
        OmaoProductId.omaoMio,
      ]);
      expect(products.first.channels.map((ch) => ch.intensity), [33, 66]);
      expect(products.last.channels.map((ch) => ch.intensity), [100]);
      expect(products.every((p) => p.canControl), isTrue);
      expect(() => products.clear(), throwsUnsupportedError);
    },
  );
  test('controller.background-products.reconnect.rejects-stale-intensity', () {
    final c = _container();
    addTearDown(c.dispose);
    c.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 2)];
    c.read(_one.notifier).state = const OneControllerUiState(
      logicalDeviceId: 'omaoOne',
      connectionSessionId: 1,
      swingIntensity: 100,
    );
    final product = c.read(backgroundControlProductsProvider).first;
    expect(product.connectionSessionId, 2);
    expect(product.canControl, isFalse);
    expect(
      product.disabledReason,
      BackgroundControlDisabledReason.controlStateNotAligned,
    );
    expect(product.channels.every((c) => c.intensity == 0), isTrue);
    c.read(_devices.notifier).state = [
      _device(
        OmaoProductId.omaoOne,
        2,
        state: DeviceConnectionState.reconnecting,
      ),
    ];
    final connecting = c.read(backgroundControlProductsProvider).first;
    expect(connecting.logicalDeviceId, isNull);
    expect(connecting.channels, isEmpty);
  });
  test(
    'controller.background-products.availability.preserves-connection-status',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoMio, 1)];
      c.read(_loading.notifier).state = true;
      var product = c.read(backgroundControlProductsProvider).last;
      expect(product.connectionStatus, DeviceConnectionStatus.connected);
      expect(product.channels, isEmpty);
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.contextLoading,
      );
      c.read(_loading.notifier).state = false;
      c.read(_devices.notifier).state = [
        _device(OmaoProductId.omaoMio, 1, output: false),
      ];
      product = c.read(backgroundControlProductsProvider).last;
      expect(product.connectionStatus, DeviceConnectionStatus.connected);
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.targetUnavailable,
      );
    },
  );
  test(
    'controller.background-products.equivalent-input.suppresses-notifications',
    () {
      final c = _container();
      addTearDown(c.dispose);
      var changes = 0;
      final sub = c.listen(
        backgroundControlProductsProvider,
        (_, __) => changes++,
      );
      addTearDown(sub.close);
      c.read(_devices.notifier).state = [];
      c.read(backgroundControlProductsProvider);
      expect(changes, 0);
    },
  );
  test(
    'controller.background-products.lifecycle.tracks-each-product-independently',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [
        _device(OmaoProductId.omaoOne, 1),
        _device(OmaoProductId.omaoMio, 2),
      ];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 1,
        swingIntensity: 33,
      );
      c.read(_mio.notifier).state = const MioControllerUiState(
        logicalDeviceId: 'omaoMio',
        connectionSessionId: 2,
        isSelectedTarget: true,
        intensity: 66,
      );
      final before = c.read(backgroundControlProductsProvider);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoMio, 2)];
      final after = c.read(backgroundControlProductsProvider);
      expect(after.first.connectionStatus, DeviceConnectionStatus.disconnected);
      expect(after.first.channels, isEmpty);
      expect(after.first.logicalDeviceId, isNull);
      expect(after.last, before.last);
      c.read(_devices.notifier).state = [];
      expect(
        c
            .read(backgroundControlProductsProvider)
            .every((p) => p.channels.isEmpty),
        isTrue,
      );
    },
  );

  test(
    'controller.background-products.operation.projects-product-connecting-state',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_flow.notifier).state = const ControllerConnectionFlowState(
        operationProduct: OmaoProductId.omaoMio,
        connectionStatus: DeviceConnectionStatus.connecting,
      );
      final products = c.read(backgroundControlProductsProvider);
      expect(
        products.first.connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(products.last.connectionStatus, DeviceConnectionStatus.connecting);
      expect(products.last.logicalDeviceId, isNull);
      expect(products.last.channels, isEmpty);
    },
  );

  test(
    'controller.background-products.context.rejects-failed-and-unconfirmed-capabilities',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 1)];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 1,
      );
      c.read(_contextOverride.notifier).state = AsyncError(
        StateError('unavailable'),
        StackTrace.empty,
      );
      var product = c.read(backgroundControlProductsProvider).first;
      expect(product.connectionStatus, DeviceConnectionStatus.connected);
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.contextFailed,
      );
      expect(product.channels, isEmpty);
      c.read(_contextOverride.notifier).state = AsyncData(
        DeviceContextAvailable(
          logicalDeviceId: 'omaoOne',
          product: OmaoProductId.omaoOne,
          capability: DeviceCapability.create(
            supportedChannels: [WaveformChannel.swing],
            version: 1,
          ),
          capabilitySource: DeviceCapabilitySource.bindingCache,
        ),
      );
      product = c.read(backgroundControlProductsProvider).first;
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.contextFailed,
      );
      expect(product.channels, isEmpty);
    },
  );

  test(
    'controller.background-products.capability.projects-only-confirmed-channels',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 1)];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 1,
        swingIntensity: 33,
        vibrationIntensity: 100,
      );
      c.read(_contextOverride.notifier).state = AsyncData(
        DeviceContextAvailable(
          logicalDeviceId: 'omaoOne',
          product: OmaoProductId.omaoOne,
          capability: DeviceCapability.create(
            supportedChannels: [WaveformChannel.swing],
            version: 1,
          ),
          capabilitySource: DeviceCapabilitySource.confirmedConnection,
        ),
      );
      final product = c.read(backgroundControlProductsProvider).first;
      expect(product.canControl, isTrue);
      expect(product.channels.map((c) => c.channel), [WaveformChannel.swing]);
      expect(product.channels.single.intensity, 33);
    },
  );

  test(
    'controller.background-products.target.rejects-stale-and-conflicting-session',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 2)];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 2,
      );
      c.read(_targetOverride.notifier).state = const DeviceTargetAvailable(
        product: OmaoProductId.omaoOne,
        target: DeviceSignalControlTarget(
          logicalDeviceId: 'omaoOne',
          connectionSessionId: 1,
        ),
      );
      expect(
        c.read(backgroundControlProductsProvider).first.disabledReason,
        BackgroundControlDisabledReason.targetUnavailable,
      );
      c.read(_targetOverride.notifier).state = const DeviceTargetUnavailable(
        DeviceTargetUnavailableReason.productConflict,
      );
      expect(
        c.read(backgroundControlProductsProvider).first.disabledReason,
        BackgroundControlDisabledReason.productConflict,
      );
    },
  );

  test(
    'controller.background-products.control.projects-current-result-only',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 1)];
      c.read(_one.notifier).state = const OneControllerUiState(
        logicalDeviceId: 'omaoOne',
        connectionSessionId: 1,
        swingIntensity: 33,
      );
      final control = c.read(
        controllerPresetControlStateProvider(OmaoProductId.omaoOne).notifier,
      );
      control.state = const PresetControlState(
        target: DeviceSignalControlTarget(
          logicalDeviceId: 'omaoOne',
          connectionSessionId: 1,
        ),
        status: PresetControlStatus.rejected,
        rejectionReason: DeviceOutputRejectionReason.policyRejected,
      );
      var product = c.read(backgroundControlProductsProvider).first;
      expect(product.connectionStatus, DeviceConnectionStatus.connected);
      expect(product.canControl, isTrue);
      expect(
        product.channels.first.controlReason,
        BackgroundControlReason.policyRejected,
      );
      control.state = const PresetControlState(
        target: DeviceSignalControlTarget(
          logicalDeviceId: 'omaoOne',
          connectionSessionId: 9,
        ),
        status: PresetControlStatus.rejected,
        rejectionReason: DeviceOutputRejectionReason.policyRejected,
      );
      product = c.read(backgroundControlProductsProvider).first;
      expect(product.canControl, isFalse);
      expect(
        product.disabledReason,
        BackgroundControlDisabledReason.controlStateNotAligned,
      );
      expect(
        product.channels.first.controlStatus,
        PresetControlStatus.unavailable,
      );
      expect(product.channels.first.controlReason, isNull);
    },
  );

  test(
    'controller.background-products.changes.notify-only-for-display-fields',
    () {
      final c = _container();
      addTearDown(c.dispose);
      c.read(_devices.notifier).state = [_device(OmaoProductId.omaoMio, 1)];
      c.read(_mio.notifier).state = const MioControllerUiState(
        logicalDeviceId: 'omaoMio',
        connectionSessionId: 1,
        intensity: 33,
        selectedPage: 0,
      );
      var changes = 0;
      final sub = c.listen(
        backgroundControlProductsProvider,
        (_, __) => changes++,
      );
      addTearDown(sub.close);
      c.read(_mio.notifier).state = const MioControllerUiState(
        logicalDeviceId: 'omaoMio',
        connectionSessionId: 1,
        intensity: 33,
        selectedPage: 1,
      );
      c.read(backgroundControlProductsProvider);
      expect(changes, 0);
      c.read(_mio.notifier).state = const MioControllerUiState(
        logicalDeviceId: 'omaoMio',
        connectionSessionId: 1,
        intensity: 66,
        selectedPage: 1,
      );
      expect(
        c
            .read(backgroundControlProductsProvider)
            .last
            .channels
            .single
            .intensity,
        66,
      );
      expect(changes, 1);
    },
  );

  test('controller.background-products.scope.isolates-provider-containers', () {
    final first = _container();
    final second = _container();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    first.read(_devices.notifier).state = [_device(OmaoProductId.omaoOne, 1)];
    expect(
      first.read(backgroundControlProductsProvider).first.connectionStatus,
      DeviceConnectionStatus.connected,
    );
    expect(
      second
          .read(backgroundControlProductsProvider)
          .every(
            (p) => p.connectionStatus == DeviceConnectionStatus.disconnected,
          ),
      isTrue,
    );
  });
}
