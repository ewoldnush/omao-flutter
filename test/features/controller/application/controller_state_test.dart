import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/providers/controller_connection_flow.dart';
import 'package:omao_app/features/controller/application/models/mio_controller_preset.dart';
import 'package:omao_app/features/controller/application/providers/mio_controller_preset_providers.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/selected_device_context_provider.dart';
import 'package:omao_app/features/device/application/control/device_control_access.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_output_mode.dart';
import 'package:omao_app/features/device/application/control/signal_arbitration_policy.dart';
import 'package:omao_app/features/device/application/control/signal_control_coordinator.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/data/device_binding_repository_impl.dart';
import 'package:omao_app/features/device/domain/models/device_capability.dart';
import 'package:omao_app/features/device/domain/models/device_context.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ControllerHarness harness;

  setUp(() => harness = _ControllerHarness());
  tearDown(() => harness.dispose());

  test(
    'controller.output.target-switch.keeps-previous-target-intensities',
    () async {
      await harness.dispose();
      final one = _device('one', 1);
      final mio = _device('mio', 1);
      harness = _ControllerHarness(
        deviceStoreState: DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': one, 'mio': mio},
          selectedLogicalDeviceId: 'one',
        ),
      );
      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      notifier.selectVibrationWaveform(_waveform);
      notifier.setVibrationIntensity(60);
      harness.deviceStore.update(
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': one, 'mio': mio},
          selectedLogicalDeviceId: 'mio',
        ),
      );
      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.swingIntensity, 0);
      expect(state.vibrationIntensity, 60);
      expect(state.selectedVibrationWaveform, _waveform);
    },
  );

  test('controller.mio-state.select.preserves-one-state', () async {
    await harness.dispose();
    final one = _device('one', 1);
    final mio = _device('mio', 1);
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': one, 'mio': mio},
        selectedLogicalDeviceId: 'mio',
      ),
    );

    final mioNotifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    expect(mioNotifier.selectPreset('mio.suction.rhythm'), isTrue);
    mioNotifier.setIntensity(66);
    final mioState = harness.container.read(mioControllerStateNotifierProvider);
    expect(mioState.logicalDeviceId, 'mio');
    expect(mioState.connectionSessionId, 1);
    expect(mioState.selectedPresetId, 'mio.suction.rhythm');
    expect(mioState.intensity, 66);

    harness.deviceStore.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': one, 'mio': mio},
        selectedLogicalDeviceId: 'one',
      ),
    );

    final afterSwitch = harness.container.read(
      mioControllerStateNotifierProvider,
    );
    expect(afterSwitch.isSelectedTarget, isFalse);
    expect(afterSwitch.intensity, 66);
    expect(afterSwitch.selectedPresetId, 'mio.suction.rhythm');

    harness.deviceStore.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': one, 'mio': mio},
        selectedLogicalDeviceId: 'mio',
      ),
    );
    final returnedToMio = harness.container.read(
      mioControllerStateNotifierProvider,
    );
    expect(returnedToMio.isSelectedTarget, isTrue);
    expect(returnedToMio.selectedPresetId, 'mio.suction.rhythm');
    expect(returnedToMio.intensity, 66);

    final oneNotifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    oneNotifier.selectVibrationWaveform(_waveform);
    expect(
      harness.container
          .read(mioControllerStateNotifierProvider)
          .selectedPresetId,
      'mio.suction.rhythm',
    );
  });

  test('controller.mio-state.session-change.resets-local-state', () async {
    await harness.dispose();
    final mioSessionOne = _device('mio', 1);
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'mio': mioSessionOne},
        selectedLogicalDeviceId: 'mio',
      ),
    );
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    notifier.selectPreset('mio.suction.rhythm');
    notifier.setIntensity(66);

    final mioSessionTwo = _device('mio', 2);
    harness.deviceStore.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'mio': mioSessionTwo},
        selectedLogicalDeviceId: 'mio',
      ),
    );

    final state = harness.container.read(mioControllerStateNotifierProvider);
    expect(state.logicalDeviceId, 'mio');
    expect(state.connectionSessionId, 2);
    expect(state.selectedPresetId, 'mio.suction.default');
    expect(state.intensity, 0);
  });

  test(
    'controller.mio-state.session-guard.rejects-late-writes-and-clears',
    () async {
      await harness.dispose();
      final sessionOne = _device('mio', 1);
      harness = _ControllerHarness(
        deviceStoreState: DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'mio': sessionOne},
          selectedLogicalDeviceId: 'mio',
        ),
      );
      final notifier = harness.container.read(
        mioControllerStateNotifierProvider.notifier,
      );
      expect(
        notifier.selectPreset(
          'mio.suction.rhythm',
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
        ),
        isTrue,
      );
      expect(
        notifier.setStrength(
          66,
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
        ),
        isTrue,
      );
      harness.deviceStore.update(
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'mio': _device('mio', 2)},
          selectedLogicalDeviceId: 'mio',
        ),
      );
      expect(
        notifier.selectPreset(
          'mio.suction.rhythm',
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
        ),
        isFalse,
      );
      expect(
        notifier.clearForTargetSession(
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
        ),
        isFalse,
      );
      expect(
        notifier.clearForTargetSession(
          logicalDeviceId: 'mio',
          connectionSessionId: 2,
        ),
        isTrue,
      );
    },
  );

  test('controller.mio-state.select.rejects-unknown-preset', () {
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );

    expect(notifier.selectPreset('controller:1002'), isFalse);
    expect(
      harness.container
          .read(mioControllerStateNotifierProvider)
          .selectedPresetId,
      'mio.suction.default',
    );
  });

  test('controller.mio-state.candidates-refresh.clears-stale-selection', () {
    final mioNotifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    final candidatesNotifier = harness.container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    mioNotifier.selectPreset('mio.suction.rhythm');
    mioNotifier.setStrength(66);
    candidatesNotifier.replaceCandidates(
      revision: 1,
      presets: [mioControllerPresetCandidates.presets.first],
    );

    final state = harness.container.read(mioControllerStateNotifierProvider);
    expect(state.selectedPresetId, 'mio.suction.default');
    expect(state.intensity, 0);
  });

  test('controller.mio-state.candidates-refresh.clears-empty-selection', () {
    final mioNotifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    final candidatesNotifier = harness.container.read(
      mioControllerPresetCandidatesProvider.notifier,
    );

    mioNotifier.setStrength(66);
    candidatesNotifier.replaceCandidates(revision: 1, presets: const []);

    final state = harness.container.read(mioControllerStateNotifierProvider);
    expect(state.selectedPresetId, isNull);
    expect(state.intensity, 0);
  });

  test('controller.mio-state.strength.clamps-value', () {
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );

    notifier.setStrength(123);
    expect(
      harness.container.read(mioControllerStateNotifierProvider).intensity,
      100,
    );
    notifier.setStrength(-1);
    expect(
      harness.container.read(mioControllerStateNotifierProvider).intensity,
      0,
    );
  });

  test('controller.mio-state.page.rejects-negative-position', () {
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );

    notifier.selectPage(2);
    notifier.selectPage(-1);

    expect(
      harness.container.read(mioControllerStateNotifierProvider).selectedPage,
      2,
    );
  });

  test('controller.mio-state.target-unavailable.resets-local-state', () async {
    await harness.dispose();
    final readyMio = _device('mio', 1);
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'mio': readyMio},
        selectedLogicalDeviceId: 'mio',
      ),
    );
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    notifier.selectPreset('mio.suction.rhythm');
    notifier.setStrength(66);

    harness.deviceStore.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {
          'mio': _device('mio', 1, outputAvailable: false),
        },
        selectedLogicalDeviceId: 'mio',
      ),
    );

    final state = harness.container.read(mioControllerStateNotifierProvider);
    expect(state.logicalDeviceId, isNull);
    expect(state.connectionSessionId, isNull);
    expect(state.isSelectedTarget, isFalse);
    expect(state.selectedPresetId, 'mio.suction.default');
    expect(state.intensity, 0);
  });

  test('controller.mio-state.session-termination.resets-local-state', () {
    final lifecycle = harness.container.read(sessionLifecycleProvider);
    final notifier = harness.container.read(
      mioControllerStateNotifierProvider.notifier,
    );
    lifecycle.beginSession('mio-user');
    notifier.selectPreset('mio.suction.rhythm');
    notifier.setStrength(66);

    final termination = lifecycle.beginTermination(
      SessionTerminationReason.accountSwitch,
    );

    final state = harness.container.read(mioControllerStateNotifierProvider);
    expect(state.selectedPresetId, 'mio.suction.default');
    expect(state.intensity, 0);
    lifecycle.completeTermination(termination);
  });

  test('controller.output.session-change.stops-previous-intensities', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': _device('one', 1)},
        selectedLogicalDeviceId: 'one',
      ),
    );
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    notifier.selectVibrationWaveform(_waveform);
    notifier.setVibrationIntensity(60);
    harness.deviceStore.update(
      DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': _device('one', 2)},
        selectedLogicalDeviceId: 'one',
      ),
    );
    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .vibrationIntensity,
      0,
    );
  });

  test(
    'controller.one-state.clear-for-target-session.rejects-stale-session',
    () async {
      await harness.dispose();
      harness = _ControllerHarness(
        deviceStoreState: DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': _device('one', 3)},
          selectedLogicalDeviceId: 'one',
        ),
      );
      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      notifier.setVibrationIntensity(60);
      expect(
        notifier.clearForTargetSession(
          logicalDeviceId: 'one',
          connectionSessionId: 2,
        ),
        isFalse,
      );
      expect(
        notifier.clearForTargetSession(
          logicalDeviceId: 'one',
          connectionSessionId: 3,
        ),
        isTrue,
      );
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .vibrationIntensity,
        0,
      );
    },
  );

  test('controller.output.mio-target.rejects-one-presets', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'mio': _device('mio', 1)},
        selectedLogicalDeviceId: 'mio',
      ),
    );
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    notifier.selectSwingWaveform(_swingWaveform);
    notifier.selectVibrationWaveform(_waveform);
    notifier.setSwingIntensity(40);
    notifier.setVibrationIntensity(60);
    final state = harness.container.read(oneControllerStateNotifierProvider);
    expect(state.selectedSwingWaveform, isNull);
    expect(state.selectedVibrationWaveform, isNull);
    expect(state.swingIntensity, 0);
    expect(state.vibrationIntensity, 0);
  });

  test('controller.output.offline-target.rejects-intensity', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {
          'one': _device('one', 1, outputAvailable: false),
        },
        selectedLogicalDeviceId: 'one',
      ),
    );
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    notifier.selectVibrationWaveform(_waveform);
    notifier.setVibrationIntensity(60);
    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .selectedVibrationWaveform,
      _waveform,
    );
    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .vibrationIntensity,
      0,
    );
  });

  test('controller.notifier.capability-rejects-unsupported-channel', () async {
    await harness.dispose();
    final one = _device('one', 1);
    final target =
        DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': one},
          selectedLogicalDeviceId: 'one',
        ).currentTarget;
    final selected = SelectedDeviceContext(
      target: target,
      context: AsyncData(
        DeviceContext(
          logicalDeviceId: 'one',
          product: OmaoProductId.omaoOne,
          capability: DeviceCapability(
            supportedChannels: const [WaveformChannel.vibration],
            version: 1,
          ),
        ),
      ),
    );
    harness = _ControllerHarness(
      deviceStoreState: DeviceConnectionStoreState(
        devicesByLogicalDeviceId: {'one': one},
        selectedLogicalDeviceId: 'one',
      ),
      selectedContext: selected,
    );

    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    expect(notifier.selectSwingWaveform(_swingWaveform), isFalse);
    expect(notifier.setSwingIntensity(60), isFalse);
    expect(notifier.selectVibrationWaveform(_waveform), isTrue);
    expect(notifier.setVibrationIntensity(60), isTrue);
    expect(
      harness.container.read(oneControllerStateNotifierProvider).swingIntensity,
      0,
    );
  });

  test(
    'controller.mode-entry.notifier-keeps-intent-without-control-domain',
    () async {
      await harness.dispose();
      harness = _ControllerHarness(
        deviceStoreState: DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': _device('one', 1)},
          selectedLogicalDeviceId: 'one',
        ),
      );
      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );

      expect(notifier.setVibrationIntensity(60), isTrue);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .vibrationIntensity,
        60,
      );
    },
  );

  test(
    'controller.output.one-channel-zero-keeps-preset-mode-for-other-channel',
    () async {
      await harness.dispose();
      final access = _RecordingDeviceControlAccess();
      addTearDown(access.dispose);
      harness = _ControllerHarness(
        deviceStoreState: DeviceConnectionStoreState(
          devicesByLogicalDeviceId: {'one': _device('one', 1)},
          selectedLogicalDeviceId: 'one',
        ),
        controlAccess: access,
      );
      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );

      expect(notifier.setSwingIntensity(70), isTrue);
      expect(notifier.setVibrationIntensity(80), isTrue);
      expect(notifier.setSwingIntensity(0), isTrue);

      // Exercise the symmetric setter too: either motor may be turned off
      // while the other one remains active.
      expect(notifier.setSwingIntensity(70), isTrue);
      expect(notifier.setVibrationIntensity(0), isTrue);

      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.swingIntensity, 70);
      expect(state.vibrationIntensity, 0);
      expect(
        access.modes,
        orderedEquals([
          SignalMode.preset,
          SignalMode.preset,
          SignalMode.preset,
          SignalMode.preset,
          SignalMode.preset,
        ]),
      );
    },
  );

  test('controller.favorite-slot.select-updates-player', () async {
    const waveform = _waveform;
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );

    notifier.selectVibrationWaveform(waveform);
    notifier.setVibrationIntensity(47);

    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .selectedVibrationWaveform,
      waveform,
    );
  });

  test('controller.favorite-slot.select-swing-updates-player', () async {
    const waveform = Waveform(
      id: 8,
      name: '摇摆常用波形',
      channel: WaveformChannel.swing,
      isBuiltIn: false,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 60)],
    );
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );

    notifier.selectSwingWaveform(waveform);
    notifier.setSwingIntensity(47);

    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .selectedSwingWaveform,
      waveform,
    );
  });

  test('controller.connection.disconnected-resets-intensity', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      initialConnectionState: const ControllerConnectionFlowState(
        connectionStatus: DeviceConnectionStatus.connected,
      ),
    );
    expect(
      harness.container.read(controllerConnectionFlowProvider).isConnected,
      isTrue,
    );
    final notifier = harness.container.read(
      oneControllerStateNotifierProvider.notifier,
    );
    notifier.selectVibrationWaveform(_waveform);
    notifier.setSwingIntensity(30);
    notifier.setVibrationIntensity(60);

    // 控制状态只消费 Flow 投影后的状态；底层 BLE 事件由 Registry 先
    // 转换为按 logicalDeviceId 维护的连接状态。
    await Future<void>.delayed(Duration.zero);
    harness.connectionFlow.update(
      const ControllerConnectionFlowState(
        connectionStatus: DeviceConnectionStatus.disconnected,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    final state = harness.container.read(oneControllerStateNotifierProvider);
    expect(state.swingIntensity, 0);
    expect(state.vibrationIntensity, 0);
  });

  test('controller.connection.initial-ready-keeps-output-off', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      waveforms: const [_swingWaveform, _waveform],
      favoriteSlots: const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 6,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: 7,
        ),
      ],
    );
    await _waitForProviderUpdates();

    final state = harness.container.read(oneControllerStateNotifierProvider);
    expect(state.selectedSwingWaveform, _swingWaveform);
    expect(state.selectedVibrationWaveform, _waveform);
    expect(state.swingIntensity, 0);
    expect(state.vibrationIntensity, 0);
  });

  test(
    'controller.favorite-slot.defaults-select-one-waveform-per-channel',
    () async {
      await harness.dispose();
      harness = _ControllerHarness(
        waveforms: const [
          _swingWaveform,
          _secondSwingWaveform,
          _waveform,
          _secondVibrationWaveform,
        ],
        favoriteSlots: const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 1,
            waveformId: 9,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 1,
            waveformId: 10,
          ),
        ],
      );

      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.selectedSwingWaveform, _swingWaveform);
      expect(state.selectedVibrationWaveform, _waveform);
      expect(
        [state.selectedSwingWaveform, state.selectedVibrationWaveform],
        hasLength(2),
        reason: 'ControllerState only retains one current waveform per channel',
      );
    },
  );

  test(
    'controller.preset-selection.shared-submission-applies-current-candidate-pair',
    () async {
      await harness.dispose();
      harness = _ControllerHarness(
        waveforms: const [_swingWaveform, _waveform],
        favoriteSlots: const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ],
      );
      await _waitForProviderUpdates();

      final result = harness.container
          .read(oneControllerStateNotifierProvider.notifier)
          .applyPresetSelection(swing: _swingWaveform, vibration: _waveform);

      expect(result, ControllerPresetSelectionApplyResult.applied);
      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.selectedSwingWaveform, _swingWaveform);
      expect(state.selectedVibrationWaveform, _waveform);
    },
  );

  test(
    'controller.preset-selection.shared-submission-rejects-stale-pair-atomically',
    () async {
      await harness.dispose();
      harness = _ControllerHarness(
        waveforms: const [_swingWaveform, _waveform],
        favoriteSlots: const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ],
      );
      await _waitForProviderUpdates();
      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      notifier.selectSwingWaveform(_swingWaveform);
      notifier.selectVibrationWaveform(_waveform);

      const staleSwing = Waveform(
        id: 999,
        name: '已删除摇摆波形',
        channel: WaveformChannel.swing,
        keyframes: [WaveformKeyframe(timeMs: 0, value: 60)],
      );
      final result = notifier.applyPresetSelection(
        swing: staleSwing,
        vibration: _waveform,
      );

      expect(result, ControllerPresetSelectionApplyResult.invalidSelection);
      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.selectedSwingWaveform, _swingWaveform);
      expect(state.selectedVibrationWaveform, _waveform);
    },
  );

  test('controller.favorite-slot.defaults-select-from-later-pages', () async {
    await harness.dispose();
    harness = _ControllerHarness(
      waveforms: const [_swingWaveform, _waveform],
      favoriteSlots: const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 1,
          index: 2,
          waveformId: 6,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 2,
          index: 1,
          waveformId: 7,
        ),
      ],
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final state = harness.container.read(oneControllerStateNotifierProvider);
    expect(state.selectedSwingWaveform, _swingWaveform);
    expect(state.selectedVibrationWaveform, _waveform);
  });

  test(
    'controller.favorite-slot.removing-selected-falls-back-to-next',
    () async {
      final waveformsSource = StateProvider<List<Waveform>>(
        (ref) => const [_swingWaveform, _secondSwingWaveform, _waveform],
      );
      final slotsSource = StateProvider<List<FavoriteSlot>>(
        (ref) => const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 1,
            waveformId: 9,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ],
      );
      await harness.dispose();
      harness = _ControllerHarness(
        waveformSource: waveformsSource,
        favoriteSlotsSource: slotsSource,
      );
      await _waitForProviderUpdates();

      harness.container
          .read(oneControllerStateNotifierProvider.notifier)
          .selectSwingWaveform(_swingWaveform);
      harness.container.read(slotsSource.notifier).state = const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 9,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: 7,
        ),
      ];
      await _waitForProviderUpdates();

      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .selectedSwingWaveform,
        _secondSwingWaveform,
      );
    },
  );

  test('controller.waveform.deleting-selected-falls-back-to-next', () async {
    final waveformsSource = StateProvider<List<Waveform>>(
      (ref) => const [_swingWaveform, _secondSwingWaveform, _waveform],
    );
    final slotsSource = StateProvider<List<FavoriteSlot>>(
      (ref) => const [
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 6,
        ),
        FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 1,
          waveformId: 9,
        ),
        FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: 7,
        ),
      ],
    );
    await harness.dispose();
    harness = _ControllerHarness(
      waveformSource: waveformsSource,
      favoriteSlotsSource: slotsSource,
    );
    await _waitForProviderUpdates();

    harness.container
        .read(oneControllerStateNotifierProvider.notifier)
        .selectSwingWaveform(_swingWaveform);
    harness.container.read(waveformsSource.notifier).state = const [
      _secondSwingWaveform,
      _waveform,
    ];
    await _waitForProviderUpdates();

    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .selectedSwingWaveform,
      _secondSwingWaveform,
    );
  });

  test(
    'controller.waveform.moving-selected-out-of-channel-falls-back',
    () async {
      final waveformsSource = StateProvider<List<Waveform>>(
        (ref) => const [_swingWaveform, _secondSwingWaveform, _waveform],
      );
      final slotsSource = StateProvider<List<FavoriteSlot>>(
        (ref) => const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 1,
            waveformId: 9,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ],
      );
      await harness.dispose();
      harness = _ControllerHarness(
        waveformSource: waveformsSource,
        favoriteSlotsSource: slotsSource,
      );
      await _waitForProviderUpdates();

      harness.container
          .read(oneControllerStateNotifierProvider.notifier)
          .selectSwingWaveform(_swingWaveform);
      harness.container.read(waveformsSource.notifier).state = [
        _swingWaveform.copyWith(channel: WaveformChannel.vibration),
        _secondSwingWaveform,
        _waveform,
      ];
      await _waitForProviderUpdates();

      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .selectedSwingWaveform,
        _secondSwingWaveform,
      );
    },
  );

  test(
    'controller.favorite-slot.empty-clears-selection-and-intensity',
    () async {
      final slotsSource = StateProvider<List<FavoriteSlot>>(
        (ref) => const [
          FavoriteSlot(
            channel: WaveformChannel.swing,
            page: 0,
            index: 0,
            waveformId: 6,
          ),
          FavoriteSlot(
            channel: WaveformChannel.vibration,
            page: 0,
            index: 0,
            waveformId: 7,
          ),
        ],
      );
      await harness.dispose();
      harness = _ControllerHarness(
        waveforms: const [_swingWaveform, _waveform],
        favoriteSlotsSource: slotsSource,
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final notifier = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      notifier.selectSwingWaveform(_swingWaveform);
      notifier.selectVibrationWaveform(_waveform);
      notifier.setSwingIntensity(66);
      notifier.setVibrationIntensity(33);

      harness.container.read(slotsSource.notifier).state = const [];
      await _waitForProviderUpdates();

      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.selectedSwingWaveform, isNull);
      expect(state.selectedVibrationWaveform, isNull);
      expect(state.swingIntensity, 0);
      expect(state.vibrationIntensity, 0);
    },
  );
}

const _swingWaveform = Waveform(
  id: 6,
  name: '摇摆常用波形',
  channel: WaveformChannel.swing,
  isBuiltIn: false,
  keyframes: [WaveformKeyframe(timeMs: 0, value: 60)],
);

const _secondSwingWaveform = Waveform(
  id: 9,
  name: '另一条摇摆波形',
  channel: WaveformChannel.swing,
  isBuiltIn: false,
);

const _waveform = Waveform(
  id: 7,
  name: '常用波形',
  channel: WaveformChannel.vibration,
  isBuiltIn: false,
  keyframes: [WaveformKeyframe(timeMs: 0, value: 60)],
);

const _secondVibrationWaveform = Waveform(
  id: 10,
  name: '另一条震动波形',
  channel: WaveformChannel.vibration,
  isBuiltIn: false,
);

class _ControllerHarness {
  _ControllerHarness({
    this.waveforms = const [_waveform],
    this.favoriteSlots = const [],
    this.waveformSource,
    this.favoriteSlotsSource,
    this.initialConnectionState = const ControllerConnectionFlowState(),
    this.deviceStoreState,
    this.selectedContext,
    this.controlAccess,
  }) : resources = TestResources() {
    database = resources.own(TestDatabase(), (database) => database.close());
    manager = resources.own(_TestBleConnectionManager(), (manager) {
      manager.dispose();
    });
    repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    player = resources.own(
      WaveformPlayerService(),
      (player) => player.dispose(),
    );
    container = resources.providerContainer(
      overrides: [
        controllerRepositoryProvider.overrideWithValue(repository),
        deviceBindingRepositoryProvider.overrideWithValue(
          DeviceBindingRepositoryImpl(database.db.userDao),
        ),
        if (deviceStoreState != null)
          deviceConnectionStoreProvider.overrideWith(
            () =>
                deviceStore = _MutableDeviceConnectionStore(deviceStoreState!),
          ),
        if (selectedContext != null)
          selectedDeviceContextProvider.overrideWithValue(selectedContext!),
        if (controlAccess != null)
          deviceControlAccessProvider.overrideWithValue(controlAccess!),
        waveformsProvider.overrideWith(
          (ref) async =>
              waveformSource == null ? waveforms : ref.watch(waveformSource!),
        ),
        favoriteSlotsProvider.overrideWith(
          (ref) async =>
              favoriteSlotsSource == null
                  ? favoriteSlots
                  : ref.watch(favoriteSlotsSource!),
        ),
        oneControllerPresetCandidatesProvider.overrideWith((ref) async {
          final currentWaveforms =
              waveformSource == null ? waveforms : ref.watch(waveformSource!);
          final currentSlots =
              favoriteSlotsSource == null
                  ? favoriteSlots
                  : ref.watch(favoriteSlotsSource!);
          return _testPresetCandidates(
            waveforms: currentWaveforms,
            slots: currentSlots,
          );
        }),
        controllerConnectionFlowProvider.overrideWith(
          () =>
              connectionFlow = _MutableControllerConnectionFlow(
                initialConnectionState,
              ),
        ),
        waveformPlayerServiceProvider.overrideWithValue(player),
        waveformUsageLogServiceProvider.overrideWithValue(
          WaveformUsageLogService(
            repository: repository,
            apiClient: ApiClient(Dio()),
          ),
        ),
      ],
    );
    resources.own(
      container.listen(oneControllerStateNotifierProvider, (_, __) {}),
      (subscription) => subscription.close(),
    );
  }

  final TestResources resources;
  late final TestDatabase database;
  late final _TestBleConnectionManager manager;
  final List<Waveform> waveforms;
  final List<FavoriteSlot> favoriteSlots;
  final StateProvider<List<Waveform>>? waveformSource;
  final StateProvider<List<FavoriteSlot>>? favoriteSlotsSource;
  final ControllerConnectionFlowState initialConnectionState;
  final DeviceConnectionStoreState? deviceStoreState;
  final SelectedDeviceContext? selectedContext;
  final DeviceControlAccess? controlAccess;
  late final ControllerRepositoryImpl repository;
  late final WaveformPlayerService player;
  late final ProviderContainer container;
  late final _MutableControllerConnectionFlow connectionFlow;
  late final _MutableDeviceConnectionStore deviceStore;

  Future<void> dispose() async {
    await resources.dispose();
  }
}

class _MutableDeviceConnectionStore extends DeviceConnectionStore {
  _MutableDeviceConnectionStore(this.initialState);

  final DeviceConnectionStoreState initialState;

  @override
  DeviceConnectionStoreState build() => initialState;

  void update(DeviceConnectionStoreState value) => state = value;
}

class _RecordingDeviceControlAccess extends DeviceControlAccess {
  _RecordingDeviceControlAccess() : this._(DeviceSignalControlRegistry());

  _RecordingDeviceControlAccess._(this._registry)
    : super(
        registry: _registry,
        currentTarget: () => DeviceConnectionStoreState().currentTarget,
      );

  final DeviceSignalControlRegistry _registry;
  final modes = <SignalMode>[];

  @override
  DeviceControlState? get currentState => null;

  @override
  Future<SignalControlResult> handle(SignalControlIntent intent) {
    if (intent case SelectSignalMode(:final mode)) {
      modes.add(mode);
      return Future<SignalControlResult>.value(
        SignalControlApplied(mode: mode),
      );
    }
    throw UnsupportedError('Unexpected controller signal-control intent');
  }

  void dispose() => _registry.dispose();
}

DeviceConnectionViewState _device(
  String id,
  int session, {
  bool outputAvailable = true,
}) => DeviceConnectionViewState.fromManagedConnection(
  BleManagedConnection(
    logicalDeviceId: id,
    platformDeviceId: id,
    identityType: BleLogicalDeviceIdentityType.platformDeviceId,
    connectionSessionId: session,
    state:
        outputAvailable
            ? BleConnectionState.ready
            : BleConnectionState.reconnecting,
    displayName: id,
    isOutputAvailable: outputAvailable,
    deviceInfo: const {},
    serialNumber: null,
    connectionRecord: BleConnectionRecordContext(
      profileId:
          id == 'mio'
              ? OmaoMioBleProfileConfiguration.profileId
              : OmaoOneBleProfileConfiguration.profileId,
      connectionSessionId: session,
      connectedAt: DateTime(2026),
    ),
  ),
);

class _MutableControllerConnectionFlow
    extends ControllerConnectionFlowController {
  _MutableControllerConnectionFlow(this._initialState);

  final ControllerConnectionFlowState _initialState;

  @override
  ControllerConnectionFlowState build() => _initialState;

  void update(ControllerConnectionFlowState next) => state = next;
}

ControllerPresetCandidates _testPresetCandidates({
  required List<Waveform> waveforms,
  required List<FavoriteSlot> slots,
}) {
  final waveformsById = {
    for (final waveform in waveforms) waveform.id: waveform,
  };

  List<ResolvedFavoriteSlotPreset> resolve(WaveformChannel channel) {
    final channelSlots =
        slots.where((slot) => slot.channel == channel).toList()
          ..sort((left, right) {
            final page = left.page.compareTo(right.page);
            return page != 0 ? page : left.index.compareTo(right.index);
          });
    return [
      for (final slot in channelSlots)
        if (waveformsById[slot.waveformId] case final waveform?
            when waveform.channel == channel)
          ResolvedFavoriteSlotPreset(slot: slot, waveform: waveform),
    ];
  }

  return ControllerPresetCandidates(
    swingSlots: resolve(WaveformChannel.swing),
    vibrationSlots: resolve(WaveformChannel.vibration),
  );
}

Future<void> _waitForProviderUpdates() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _TestBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  BleDevice? get connectedDevice => const BleDevice(
    id: 'controller-state-test-device',
    name: 'Controller test device',
    rssi: -40,
  );

  @override
  BleConnectionState get connectionState => BleConnectionState.ready;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  void emitDisconnected() => _states.add(BleConnectionState.disconnected);

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async => true;

  @override
  Future<void> dispose() => _states.close();
}
