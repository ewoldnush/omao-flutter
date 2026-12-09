import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_output_stop_registry.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_window_session_provider.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/control/device_control_actions.dart';
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_output_contract.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';

class _Usage implements WaveformUsageLogService {
  @override
  Future<void> syncState({
    required Waveform? swingWaveform,
    required int swingIntensity,
    required Waveform? vibrationWaveform,
    required int vibrationIntensity,
  }) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Timer implements Timer {
  _Timer(this.callback);
  final void Function(Timer) callback;
  bool active = true;
  int count = 0;
  void fire() {
    if (active) {
      count++;
      callback(this);
    }
  }

  @override
  void cancel() => active = false;
  @override
  bool get isActive => active;
  @override
  int get tick => count;
}

class _AdapterFactory implements DeviceLogicalOutputAdapterFactory {
  final frames = <String, List<DeviceSignalFrame>>{};
  final sessions = <String, List<int>>{};
  @override
  DeviceLogicalOutputAdapter create(BleDeviceOutputTarget target) => _Adapter(
    target.logicalDeviceId,
    target.connectionSessionId,
    frames,
    sessions,
  );
}

class _Adapter implements DeviceLogicalOutputAdapter {
  _Adapter(this.id, this.session, this.frames, this.sessions);
  final String id;
  final int session;
  final Map<String, List<DeviceSignalFrame>> frames;
  final Map<String, List<int>> sessions;
  @override
  Set<WaveformChannel> get supportedChannels =>
      id == 'one'
          ? WaveformChannel.values.toSet()
          : {WaveformChannel.vibration};
  @override
  Future<DeviceOutputAdapterSubmissionResult> submit({
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  }) async {
    if (dispatch.isStillCurrent()) {
      (frames[id] ??= []).add(dispatch.frame);
      (sessions[id] ??= []).add(session);
    }
    return const DeviceOutputAdapterSubmitted();
  }

  @override
  Future<DeviceOutputAdapterSubmissionResult> submitIdle() async =>
      const DeviceOutputAdapterSubmitted();
  @override
  void stop(DeviceOutputStopRequest request) =>
      request.reportCompletion(BleOutputStopExecutionResult.stopped);
}

ResolvedFavoriteSlotPreset _preset(int id, WaveformChannel channel) =>
    ResolvedFavoriteSlotPreset(
      slot: FavoriteSlot(channel: channel, page: 0, index: 0, waveformId: id),
      waveform: Waveform(
        id: id,
        waveformKey: 'wave-$id',
        name: 'wave-$id',
        channel: channel,
        keyframes: const [WaveformKeyframe(timeMs: 0, value: 100)],
      ),
    );

Future<void> _flush() async {
  for (var i = 0; i < 15; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> exercise({
    required bool disconnect,
    bool reconnect = false,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('com.omao/background_control');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final snapshots = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'syncFloatingUi') snapshots.add(call.arguments as Map);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final lifecycle = SessionLifecycle()..beginSession('test');
    addTearDown(lifecycle.dispose);
    final adapter = _AdapterFactory();
    final manager = DeviceControlManager(adapterFactory: adapter);
    addTearDown(manager.dispose);
    for (final id in ['one', 'mio']) {
      await manager.handleTargetLifecycle(
        BleOutputTargetReady(
          BleDeviceOutputTarget(logicalDeviceId: id, connectionSessionId: 1),
        ),
      );
    }
    final timers = <OmaoProductId, _Timer>{};
    final connected = StateProvider<Map<String, int>>(
      (ref) => {'one': 1, 'mio': 1},
    );
    final swing = _preset(1, WaveformChannel.swing);
    final oneVibration = _preset(2, WaveformChannel.vibration);
    final mioVibration = _preset(3, WaveformChannel.vibration);
    ControllerSelectedDeviceContext selected(OmaoProductId id, int session) {
      final name = id == OmaoProductId.omaoOne ? 'one' : 'mio';
      return ControllerSelectedDeviceContext(
        logicalDeviceId: name,
        runtime: DeviceRuntimeSnapshot(
          logicalDeviceId: name,
          connectionSessionId: session,
          connectionState: DeviceConnectionState.ready,
          displayName: name,
          isOutputAvailable: true,
          product: id,
        ),
        target: DeviceTargetAvailable(
          product: id,
          target: DeviceSignalControlTarget(
            logicalDeviceId: name,
            connectionSessionId: session,
          ),
        ),
        context: null,
      );
    }

    final container = ProviderContainer(
      overrides: [
        sessionLifecycleProvider.overrideWithValue(lifecycle),
        deviceControlManagerProvider.overrideWithValue(manager),
        waveformUsageLogServiceProvider.overrideWithValue(_Usage()),
        for (final id in OmaoProductId.values)
          controllerProductDeviceContextProvider(id).overrideWith((ref) {
            final name = id == OmaoProductId.omaoOne ? 'one' : 'mio';
            final session = ref.watch(connected)[name];
            if (session != null) return selected(id, session);
            return const ControllerSelectedDeviceContext(
              logicalDeviceId: null,
              runtime: null,
              target: DeviceTargetUnavailable(
                DeviceTargetUnavailableReason.deviceMissing,
              ),
              context: null,
            );
          }),
        for (final id in OmaoProductId.values)
          deviceTargetProvider(
            id == OmaoProductId.omaoOne ? 'one' : 'mio',
          ).overrideWith(
            (ref) =>
                ref.watch(controllerProductDeviceContextProvider(id)).target,
          ),
        oneControllerPresetCandidatesProvider.overrideWith(
          (ref) async => ControllerPresetCandidates(
            swingSlots: [swing],
            vibrationSlots: [oneVibration],
          ),
        ),
        mioControllerPresetCandidatesProvider.overrideWith(
          (ref) async => MioControllerPresetCandidates(presets: [mioVibration]),
        ),
        for (final id in OmaoProductId.values)
          waveformPlayerServiceForProductProvider(id).overrideWith((ref) {
            final service = WaveformPlayerService(
              periodicTimerFactory:
                  (_, callback) => timers[id] = _Timer(callback),
            );
            ref.onDispose(service.dispose);
            return service;
          }),
        backgroundControlProductsProvider.overrideWith((ref) {
          final one = ref.watch(oneControllerStateNotifierProvider);
          final mio = ref.watch(mioControllerStateNotifierProvider);
          final active = ref.watch(connected);
          BackgroundControlChannel ch(WaveformChannel channel, int intensity) =>
              BackgroundControlChannel(
                channel: channel,
                intensity: intensity,
                controlStatus: PresetControlStatus.idle,
              );
          return [
            if (active.containsKey('one'))
              BackgroundControlProduct(
                productId: OmaoProductId.omaoOne,
                displayName: 'ONE',
                connectionStatus: DeviceConnectionStatus.connected,
                canControl: true,
                logicalDeviceId: 'one',
                connectionSessionId: active['one'],
                channels: [
                  ch(WaveformChannel.swing, one.swingIntensity),
                  ch(WaveformChannel.vibration, one.vibrationIntensity),
                ],
              ),
            if (active.containsKey('mio'))
              BackgroundControlProduct(
                productId: OmaoProductId.omaoMio,
                displayName: 'MIO',
                connectionStatus: DeviceConnectionStatus.connected,
                canControl: true,
                logicalDeviceId: 'mio',
                connectionSessionId: active['mio'],
                channels: [ch(WaveformChannel.vibration, mio.intensity)],
              ),
          ];
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(oneControllerPresetCandidatesProvider.future);
    await container.read(mioControllerPresetCandidatesProvider.future);
    final lease = lifecycle.activeLease!;
    final session = container.read(backgroundWindowSessionFactoryProvider)(
      lease,
      1,
    );
    addTearDown(session.close);
    final bridge = container.read(multiProductBackgroundControlBridgeProvider);
    bridge.installHandler(
      (event) =>
          event is BackgroundControlChannelLevel
              ? session.handleChannelLevel(event)
              : Future.value(false),
    );
    await _flush();
    Future<bool> action(
      OmaoProductId id,
      WaveformChannel ch,
      int intensity, {
      int connectionSessionId = 1,
    }) async {
      final result = Completer<bool>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('onChannelLevelChanged', {
            'sessionGeneration': lease.generation,
            'activationGeneration': 1,
            'productId': id.storageCode,
            'logicalDeviceId': id == OmaoProductId.omaoOne ? 'one' : 'mio',
            'connectionSessionId': connectionSessionId,
            'channel': ch.name,
            'intensity': intensity,
          }),
        ),
        (reply) =>
            result.complete(channel.codec.decodeEnvelope(reply!) as bool),
      );
      return result.future;
    }

    expect(
      await action(OmaoProductId.omaoOne, WaveformChannel.swing, 33),
      isTrue,
    );
    expect(
      await action(OmaoProductId.omaoOne, WaveformChannel.vibration, 66),
      isTrue,
    );
    await _flush();
    timers[OmaoProductId.omaoOne]!.fire();
    await _flush();
    expect(adapter.frames['one'], isNotEmpty);
    expect(adapter.frames['mio'], isNull);
    expect(
      await action(OmaoProductId.omaoMio, WaveformChannel.vibration, 100),
      isTrue,
    );
    final syncedProducts = (snapshots.last['products'] as List).cast<Map>();
    expect((syncedProducts.last['channels'] as List).single['intensity'], 100);
    expect(
      container.read(oneControllerStateNotifierProvider).swingIntensity,
      33,
    );
    expect(
      container.read(oneControllerStateNotifierProvider).vibrationIntensity,
      66,
    );
    await _flush();
    expect(
      container
          .read(controllerPresetControlStateProvider(OmaoProductId.omaoOne))
          .isAuthorized,
      isTrue,
    );
    expect(
      container
          .read(controllerPresetControlStateProvider(OmaoProductId.omaoMio))
          .isAuthorized,
      isTrue,
    );
    timers[OmaoProductId.omaoOne]!.fire();
    timers[OmaoProductId.omaoMio]!.fire();
    await _flush();
    expect(adapter.frames['one'], isNotEmpty);
    expect(adapter.frames['mio'], isNotEmpty);
    expect(
      adapter.frames['one']!.last.levelOf(WaveformChannel.swing),
      greaterThan(0),
    );
    expect(
      adapter.frames['one']!.last.levelOf(WaveformChannel.vibration),
      greaterThan(0),
    );
    expect(adapter.frames['mio']!.last.levelOf(WaveformChannel.swing), 0);
    expect(
      adapter.frames['mio']!.last.levelOf(WaveformChannel.vibration),
      greaterThan(0),
    );
    if (disconnect) {
      expect(
        await action(OmaoProductId.omaoOne, WaveformChannel.swing, 0),
        isTrue,
      );
      expect(
        await action(OmaoProductId.omaoOne, WaveformChannel.vibration, 0),
        isTrue,
      );
      await _flush();
      for (final id in ['one', 'mio']) {
        await manager.handleTargetLifecycle(
          BleOutputTargetInvalidated(
            BleDeviceOutputTarget(logicalDeviceId: id, connectionSessionId: 1),
            BleOutputTargetInvalidationReason.disconnected,
          ),
        );
        container.read(connected.notifier).state = {
          ...container.read(connected),
        }..remove(id);
        await _flush();
        if (id == 'one') {
          expect(
            container.read(mioControllerStateNotifierProvider).intensity,
            100,
          );
        }
      }
      expect(container.read(mioControllerStateNotifierProvider).intensity, 0);
      expect(
        container
            .read(controllerPresetControlStateProvider(OmaoProductId.omaoMio))
            .isAuthorized,
        isFalse,
      );
      expect(
        session.snapshot().products.every(
          (product) => product.logicalDeviceId == null,
        ),
        isTrue,
      );
      final previousFrames = adapter.frames['mio']!.length;
      expect(
        await action(OmaoProductId.omaoMio, WaveformChannel.vibration, 66),
        isFalse,
      );
      if (timers[OmaoProductId.omaoMio]!.isActive) {
        timers[OmaoProductId.omaoMio]!.fire();
      }
      await _flush();
      expect(adapter.frames['mio']!.length, previousFrames);
      if (reconnect) {
        await manager.handleTargetLifecycle(
          const BleOutputTargetReady(
            BleDeviceOutputTarget(
              logicalDeviceId: 'mio',
              connectionSessionId: 2,
            ),
          ),
        );
        container.read(connected.notifier).state = {'mio': 2};
        await _flush();
        expect(
          await action(OmaoProductId.omaoMio, WaveformChannel.vibration, 66),
          isFalse,
        );
        expect(adapter.frames['mio']!.length, previousFrames);
        expect(
          await action(
            OmaoProductId.omaoMio,
            WaveformChannel.vibration,
            66,
            connectionSessionId: 2,
          ),
          isTrue,
        );
        await _flush();
        timers[OmaoProductId.omaoMio]!.fire();
        await _flush();
        expect(adapter.sessions['mio']!.last, 2);
        expect(
          adapter.frames['mio']!.last.levelOf(WaveformChannel.vibration),
          greaterThan(0),
        );
        expect(session.snapshot().products.last.connectionSessionId, 2);
      }
    }
  }

  test(
    'controller.background-output.action.reaches-exact-device',
    () => exercise(disconnect: false),
  );
  test(
    'controller.background-session.action.applies-each-product-channel',
    () => exercise(disconnect: false),
  );
  test(
    'controller.background-output.disconnects.clear-active-intensity',
    () => exercise(disconnect: true),
  );
  test(
    'controller.background-output.reconnect.rejects-old-session-actions',
    () => exercise(disconnect: true, reconnect: true),
  );
}
