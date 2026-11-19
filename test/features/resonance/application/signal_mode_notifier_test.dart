import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/ble_signal_arbitrator.dart';
import 'package:omao_app/core/bluetooth/ble_signal_sender.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/core/storage/media_path_resolver.dart';
import 'package:omao_app/core/storage/user_storage_service.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/models/controller_catalog_initialization_result.dart';
import 'package:omao_app/features/controller/application/services/waveform_player_service.dart';
import 'package:omao_app/features/controller/application/services/waveform_usage_log_service.dart';
import 'package:omao_app/features/controller/data/controller_repository_impl.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/domain/services/official_catalog_authority_resolver.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';
import 'package:omao_app/features/resonance/application/providers/signal_providers.dart';
import 'package:omao_app/features/device/application/control/device_control_providers.dart';
import 'package:omao_app/features/device/application/control/device_control_domain.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/resonance/application/control/resonance_device_control.dart';
import 'package:omao_app/features/device/application/control/device_feature_signal_output.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/control/device_target_provider.dart';
import 'package:omao_app/features/resonance/application/services/signal_sync_service.dart';
import 'package:omao_app/features/resonance/application/control/resonance_device_target.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/resonance/data/resonance_repository_impl.dart';
import 'package:omao_app/features/resonance/domain/models/audio_entry.dart';
import 'package:omao_app/features/resonance/domain/repositories/resonance_repository.dart';
import 'package:omao_app/features/resonance/domain/models/player_state.dart';
import 'package:omao_app/features/story/application/services/story_control_lease_coordinator.dart';
import 'package:riverpod/riverpod.dart';

import '../../../support/test_database.dart';
import '../../../support/test_resources.dart';

void main() {
  late _SignalModeHarness harness;

  setUp(() async {
    harness = _SignalModeHarness();
    await harness.ready;
  });
  tearDown(() => harness.dispose());

  test(
    'signal.mode.sync-to-preset.stops-sync-and-clears-sync-strength',
    () async {
      final mode = harness.mode;

      await mode.setMode(SignalMode.resonance);
      expect(mode.setResonanceSwingIntensity(66), isTrue);
      harness.selectFixtureWaveforms();
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.resonance,
      );
      expect(harness.arbitrator.authorizedSource, SignalSource.resonance);
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 66,
        vibration: 0,
      ));

      expect(mode.setPresetVibrationIntensity(33), isTrue);
      await _flush();

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(harness.arbitrator.authorizedSource, SignalSource.preset);
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .vibrationIntensity,
        33,
      );
      await _waitFor(() => harness.player.isPlaying);
      expect(harness.player.isPlaying, isTrue);
      expect(harness.sync.stopCalls, greaterThanOrEqualTo(1));
    },
  );

  test(
    'signal.mode.preset-to-sync.stops-preset-and-clears-preset-strength',
    () async {
      final mode = harness.mode;
      harness.selectFixtureWaveforms();
      expect(mode.setPresetSwingIntensity(66), isTrue);
      await _waitFor(() => harness.player.isPlaying);
      expect(harness.player.isPlaying, isTrue);

      expect(mode.setResonanceVibrationIntensity(33), isTrue);

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.resonance,
      );
      expect(harness.arbitrator.authorizedSource, SignalSource.resonance);
      final controller = harness.container.read(
        oneControllerStateNotifierProvider,
      );
      expect(controller.swingIntensity, 0);
      expect(controller.vibrationIntensity, 0);
      expect(harness.player.isPlaying, isFalse);
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 33,
      ));
    },
  );

  test(
    'signal.mode.preset-last-strength-off-releases-output-through-safety-stop',
    () async {
      final controller = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      controller.selectSwingWaveform(
        const Waveform(
          id: 920,
          name: '关闭归零摇摆',
          channel: WaveformChannel.swing,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
        ),
      );

      expect(harness.mode.setPresetSwingIntensity(66), isTrue);
      await _waitForNonZeroPayload(harness.manager);
      harness.manager.payloads.clear();

      expect(harness.mode.setPresetSwingIntensity(0), isTrue);
      await _waitForZeroPayload(harness.manager);

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(harness.manager.payloads.last, hasLength(5));
      expect(harness.manager.payloads.last[0], 0);
      expect(harness.manager.payloads.last[1], 0);
    },
  );

  test(
    'signal.mode.resonance-last-strength-off-releases-output-through-safety-stop',
    () async {
      await harness.mode.setMode(SignalMode.resonance);
      expect(harness.mode.setResonanceVibrationIntensity(66), isTrue);
      await _flush();
      harness.manager.payloads.clear();

      expect(harness.mode.setResonanceVibrationIntensity(0), isTrue);
      await _waitForZeroPayload(harness.manager);

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(harness.manager.payloads.last, hasLength(5));
      expect(harness.manager.payloads.last[0], 0);
      expect(harness.manager.payloads.last[1], 0);
    },
  );

  test(
    'signal.mode.ready-connection-registers-real-device-session-target',
    () async {
      harness.manager.setConnectionTarget(
        const BleDevice(
          id: 'ios-peripheral-identifier',
          name: 'OMAO-ONE',
          rssi: -42,
          isConnected: true,
        ),
        connectionSessionId: 41,
      );
      harness.updateConnection(DeviceConnectionStatus.connected);
      await _flush();

      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      );
      final registry = harness.container.read(
        deviceSignalControlRegistryProvider,
      );
      expect(registry.stateOf(target), isNotNull);

      await harness.mode.setMode(SignalMode.preset);
      expect(registry.stateOf(target)!.effectiveMode, SignalMode.preset);
      expect(registry.stateOf(target)!.status, DeviceControlStatus.granted);
    },
  );

  test('controller.output.domain-replacement.replays-granted-intent', () async {
    const target = DeviceSignalControlTarget(
      logicalDeviceId: 'ios-peripheral-identifier',
      connectionSessionId: 41,
    );
    final registry = harness.container.read(
      deviceSignalControlRegistryProvider,
    );
    final router = harness.container.read(bleDeviceOutputRouterProvider);
    await router.registerReadySession(
      target: const BleDeviceOutputTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      ),
      profile: LegacyDualMotorBleDeviceProfile(),
      transport: harness.manager,
      sessionGeneration: 1,
    );
    final domain = DeviceControlDomain(
      target: target,
      router: router,
      getPlaybackPosition: () => Duration.zero,
    )..activateSessionOutput(sessionGeneration: 1);
    registry.registerDomain(
      domain: domain,
      isSessionOutputEnabled: () => true,
      isDeviceReady: () => true,
    );
    await harness.attachParticipantToDomain(domain.outputPort);
    await _flush();

    const waveform = Waveform(
      id: 932,
      name: 'Domain picker waveform',
      channel: WaveformChannel.swing,
      keyframes: [WaveformKeyframe(timeMs: 0, value: 80)],
    );
    harness.container
        .read(oneControllerStateNotifierProvider.notifier)
        .selectSwingWaveform(waveform);
    harness.container
        .read(oneControllerStateNotifierProvider.notifier)
        .setSwingIntensity(66);
    await _flush();

    // The target can have its own scheduler when another ready Device already
    // owns the legacy compatibility player. Assert the observable BLE output,
    // not a process-global player instance.
    await _waitFor(
      () => harness.manager.payloads.any(
        (payload) => payload.length >= 2 && payload[0] > 0,
      ),
    );
  });

  test(
    'signal.mode.initial-target-idle-does-not-overwrite-preset-intent',
    () async {
      expect(harness.mode.setPresetSwingIntensity(66), isTrue);

      // The Registry watch stream first publishes its current `idle` state.
      // It may be delivered after user input, while the target lease is being
      // granted; that stale snapshot must not reset the requested preset mode.
      await _flush();

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(harness.arbitrator.authorizedSource, SignalSource.preset);
    },
  );

  test(
    'signal.mode.story-exclusive.clears-output-and-blocks-user-input',
    () async {
      final mode = harness.mode;
      mode.setPresetSwingIntensity(66);

      await mode.enterStoryControl();

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.story,
      );
      expect(mode.requestedMode, SignalMode.preset);
      expect(
        harness.container.read(requestedSignalModeProvider),
        SignalMode.preset,
      );
      expect(harness.arbitrator.exclusiveSource, SignalSource.story);
      expect(harness.arbitrator.authorizedSource, SignalSource.story);
      expect(harness.player.isPlaying, isFalse);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(mode.setPresetSwingIntensity(33), isFalse);
      expect(mode.setResonanceVibrationIntensity(33), isFalse);

      mode.exitStoryControl();
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(
        harness.container.read(requestedSignalModeProvider),
        SignalMode.preset,
      );
      expect(harness.arbitrator.exclusiveSource, isNull);
      expect(harness.arbitrator.authorizedSource, SignalSource.preset);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
    },
  );

  test('story.control.return.restores-controller-output', () async {
    final mode = harness.mode;
    final coordinator = StoryControlLeaseCoordinator(
      sessionLifecycle: harness.lifecycle,
      enterStoryControl: mode.enterStoryControl,
      exitStoryControl: mode.exitStoryControl,
    );
    addTearDown(coordinator.dispose);
    late final DeviceControlDomain domain;

    try {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      );
      final router = harness.container.read(bleDeviceOutputRouterProvider);
      await router.registerReadySession(
        target: const BleDeviceOutputTarget(
          logicalDeviceId: 'ios-peripheral-identifier',
          connectionSessionId: 41,
        ),
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: harness.manager,
        sessionGeneration: 1,
      );
      domain = DeviceControlDomain(
        target: target,
        router: router,
        getPlaybackPosition: () => Duration.zero,
      )..activateSessionOutput(sessionGeneration: 1);
      harness.container
          .read(deviceSignalControlRegistryProvider)
          .registerDomain(
            domain: domain,
            isSessionOutputEnabled: () => true,
            isDeviceReady: () => true,
          );
      await harness.attachParticipantToDomain(domain.outputPort);
      await _flush();

      final lease = await coordinator.acquire();
      expect(lease, isNotNull);
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.story,
      );
      expect(domain.arbitrator.exclusiveSource, SignalSource.story);

      // This is the same durable release invoked by Unity requestExit. The
      // controller must be able to acquire normal preset ownership afterwards,
      // rather than merely showing a changed strength in Flutter state.
      expect(
        await coordinator.releaseCurrent(reason: 'unity-request-exit'),
        isTrue,
      );
      expect(domain.arbitrator.exclusiveSource, isNull);
      expect(domain.arbitrator.authorizedSource, isNull);

      final controller = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      controller.selectSwingWaveform(
        const Waveform(
          id: 901,
          name: '剧情返回后的摇摆',
          channel: WaveformChannel.swing,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 100)],
        ),
      );
      expect(mode.setPresetSwingIntensity(66), isTrue);
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(domain.arbitrator.authorizedSource, SignalSource.preset);

      // The player and sender use production timers. Keep this test outside
      // WidgetTester/FakeAsync, which is shared with unrelated widget suites.
      // Lease hand-off and catalog reads are asynchronous, so wait for the
      // actual non-zero frame rather than assuming a fixed first-tick time.
      await _waitForNonZeroPayload(harness.manager);

      expect(
        harness.manager.payloads,
        contains(
          predicate<Uint8List>(
            (payload) =>
                payload.length >= 2 && (payload[0] > 0 || payload[1] > 0),
          ),
        ),
      );
    } finally {
      // Do not leak periodic producers if an assertion fails.
      harness.player.stop();
      await domain.arbitrator.stopAllOutput();
    }
  });

  test('signal.mode.audio-playback-only-controls-sync-mode', () async {
    final mode = harness.mode;
    final playerState = harness.playerState;

    await mode.setMode(SignalMode.resonance);
    playerState.setPlaying(true);
    await _flush();
    playerState.setPlaying(false);
    await _flush();
    expect(harness.sync.resumeCalls, 1);
    expect(harness.sync.pauseCalls, 1);

    await mode.setMode(SignalMode.preset);
    playerState.setPlaying(true);
    await _flush();
    playerState.setPlaying(false);
    await _flush();
    expect(harness.sync.resumeCalls, 1);
    expect(harness.sync.pauseCalls, 1);
  });

  test(
    'signal.mode.paused-strength-keeps-resonance-output-idle-until-playback-resumes',
    () async {
      final directory = await harness.resources.temporaryDirectory(
        'paused_resonance_signal_',
      );
      final signalFile = File('${directory.path}/signal.json');
      await signalFile.writeAsString(
        '{"keyframes":[{"timestampMs":0,"swing":80,"vibration":40}]}',
      );
      final entryId = await harness.resonanceRepository.insertEntry(
        AudioEntry(
          id: 0,
          title: '暂停时调强度',
          filePath: '${directory.path}/audio.mp3',
        ),
      );
      await harness.resonanceRepository.insertSignalFile(
        entryId,
        signalFile.path,
      );
      harness.playerState.setCurrentEntry(
        AudioEntry(
          id: entryId,
          title: '暂停时调强度',
          filePath: '${directory.path}/audio.mp3',
        ),
      );

      await harness.mode.setMode(SignalMode.resonance);
      await _flush();
      harness.manager.payloads.clear();

      expect(harness.mode.setResonanceSwingIntensity(66), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(
        harness.manager.payloads.where(
          (payload) =>
              payload.length >= 2 && (payload[0] > 0 || payload[1] > 0),
        ),
        isEmpty,
      );

      harness.playerState.setPlaying(true);
      await _waitForNonZeroPayload(harness.manager);
      harness.sync.stop();
    },
  );

  test('signal.mode.automatic-playback-events-keep-strengths-off', () async {
    // Playing state is changed by the audio engine, not by a device-control
    // gesture. Starting or pausing audio from the initial off state must never
    // implicitly enable either Bluetooth control mode.
    harness.playerState
      ..setPlaying(true)
      ..setPlaying(false)
      ..setPlaying(true);
    await _flush();

    expect(harness.container.read(signalModeNotifierProvider), SignalMode.off);
    final controller = harness.container.read(
      oneControllerStateNotifierProvider,
    );
    expect(controller.swingIntensity, 0);
    expect(controller.vibrationIntensity, 0);
    expect(harness.container.read(resonanceIntensityNotifierProvider), (
      swing: 0,
      vibration: 0,
    ));
    expect(harness.player.isPlaying, isFalse);
    expect(harness.sync.resumeCalls, 0);
  });

  test(
    'signal.mode.bluetooth-stop.never-restores-preset-strength-automatically',
    () async {
      final mode = harness.mode;
      harness.selectFixtureWaveforms();
      expect(mode.setPresetSwingIntensity(66), isTrue);
      await _flush();
      expect(harness.player.isPlaying, isTrue);
      await _flush();

      harness.updateConnection(DeviceConnectionStatus.disconnected);
      await _flush();

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
      expect(harness.player.isPlaying, isFalse);

      // Audio/player-state changes are automatic events; after Bluetooth has
      // stopped, they must not recreate preset output or restore its strength.
      harness.playerState.setPlaying(true);
      await _flush();
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
      expect(harness.player.isPlaying, isFalse);
      expect(harness.arbitrator.authorizedSource, isNull);
    },
  );

  test(
    'signal.mode.link-loss-revokes-selected-target-lease-and-publishes-unavailable',
    () async {
      const target = DeviceSignalControlTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      );
      final registry = harness.container.read(
        deviceSignalControlRegistryProvider,
      );
      final mode = harness.mode;

      expect(mode.setPresetSwingIntensity(66), isTrue);
      await _flush();
      expect(registry.stateOf(target)!.status, DeviceControlStatus.granted);
      expect(harness.arbitrator.activeLease, isNotNull);

      harness.updateConnection(DeviceConnectionStatus.disconnected);
      await _flush();

      expect(registry.stateOf(target)!.effectiveMode, SignalMode.off);
      expect(registry.stateOf(target)!.status, DeviceControlStatus.unavailable);
      expect(
        registry.stateOf(target)!.revocationReason,
        ControlRevocationReason.disconnected,
      );
      expect(harness.arbitrator.activeLease, isNull);
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(harness.player.isPlaying, isFalse);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
    },
  );

  test(
    'signal.mode.reconnect-registers-new-target-without-restoring-old-output',
    () async {
      const disconnectedTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      );
      const reconnectedTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 42,
      );
      final registry = harness.container.read(
        deviceSignalControlRegistryProvider,
      );

      expect(harness.mode.setPresetSwingIntensity(66), isTrue);
      await _flush();
      expect(
        registry.stateOf(disconnectedTarget)!.status,
        DeviceControlStatus.granted,
      );

      harness.updateConnection(DeviceConnectionStatus.disconnected);
      await _flush();
      harness.manager.setConnectionTarget(
        const BleDevice(
          id: 'ios-peripheral-identifier',
          name: 'OMAO-ONE',
          rssi: -42,
          isConnected: true,
        ),
        connectionSessionId: 42,
      );
      harness.updateConnection(DeviceConnectionStatus.connected);
      await _flush();

      expect(registry.stateOf(disconnectedTarget), isNull);
      expect(
        registry.stateOf(reconnectedTarget)!.effectiveMode,
        SignalMode.off,
      );
      expect(
        registry.stateOf(reconnectedTarget)!.status,
        DeviceControlStatus.idle,
      );
      expect(harness.arbitrator.activeLease, isNull);
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.player.isPlaying, isFalse);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        0,
      );
    },
  );

  test('device.current-target.output-loss.revokes-control', () async {
    const unavailableTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'ios-peripheral-identifier',
      connectionSessionId: 41,
    );
    final registry = harness.container.read(
      deviceSignalControlRegistryProvider,
    );

    expect(
      harness.container.read(resonanceDeviceTargetProvider),
      isA<DeviceTargetAvailable>(),
    );
    expect(harness.mode.setPresetSwingIntensity(66), isTrue);
    await _flush();
    expect(
      registry.stateOf(unavailableTarget)!.status,
      DeviceControlStatus.granted,
    );

    // The device stays selected, but its output gate closes. Consumers must
    // use the typed availability result rather than the selected ID alone.
    harness.connectionStore.update(
      _connectionStoreStateFor(
        harness.manager,
        connectionState: BleConnectionState.ready,
        isOutputAvailable: false,
      ),
    );
    await _flush();

    expect(
      harness.container.read(resonanceDeviceTargetProvider),
      isA<DeviceTargetUnavailable>().having(
        (availability) => availability.reason,
        'reason',
        DeviceTargetUnavailableReason.outputUnavailable,
      ),
    );
    expect(registry.stateOf(unavailableTarget)!.effectiveMode, SignalMode.off);
    expect(
      registry.stateOf(unavailableTarget)!.status,
      DeviceControlStatus.unavailable,
    );
    expect(harness.container.read(signalModeNotifierProvider), SignalMode.off);
    expect(harness.arbitrator.activeLease, isNull);

    harness.manager.setConnectionTarget(
      const BleDevice(
        id: 'ios-peripheral-identifier',
        name: 'OMAO-ONE',
        rssi: -42,
        isConnected: true,
      ),
      connectionSessionId: 42,
    );
    harness.updateConnection(DeviceConnectionStatus.connected);
    await _flush();

    final restored = harness.container.read(resonanceDeviceTargetProvider);
    expect(restored, isA<DeviceTargetAvailable>());
    expect((restored as DeviceTargetAvailable).target.connectionSessionId, 42);
    // A new physical session replaces the old target completely. Revocation
    // is observable while the link is unavailable, but no stale slot may
    // survive once the replacement session is ready.
    expect(registry.stateOf(unavailableTarget), isNull);
    expect(harness.arbitrator.activeLease, isNull);
  });

  test(
    'device.resonance-control.unavailable-target.rejects-commands',
    () async {
      final control = harness.container.read(deviceResonanceControlProvider);
      harness.connectionStore.update(
        _connectionStoreStateFor(
          harness.manager,
          connectionState: BleConnectionState.ready,
          isOutputAvailable: false,
        ),
      );
      await _flush();

      expect(await control.selectSynchronousResonance(), isFalse);
      expect(control.setSwingIntensity(66), isFalse);
      expect(control.setVibrationIntensity(33), isFalse);
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(harness.arbitrator.activeLease, isNull);
    },
  );

  test(
    'signal.mode.bluetooth-stop.never-restores-sync-strength-automatically',
    () async {
      final mode = harness.mode;
      await mode.setMode(SignalMode.resonance);
      expect(mode.setResonanceVibrationIntensity(66), isTrue);
      harness.playerState.setPlaying(true);
      await _flush();
      final resumeCallsBeforeStop = harness.sync.resumeCalls;

      harness.updateConnection(DeviceConnectionStatus.disconnected);
      await _flush();

      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.off,
      );
      expect(harness.arbitrator.authorizedSource, isNull);
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(harness.sync.stopCalls, greaterThanOrEqualTo(1));

      // A playback transition after Bluetooth stop is not a user action and
      // must not resume synchronization or recreate its strength.
      harness.playerState
        ..setPlaying(false)
        ..setPlaying(true);
      await _flush();
      expect(harness.sync.resumeCalls, resumeCallsBeforeStop);
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(harness.arbitrator.authorizedSource, isNull);
    },
  );

  test('signal.mode.anonymous-session-rejects-user-output', () async {
    // This case needs a differently configured harness. Dispose the default
    // setUp harness first so two AppDatabase instances are never alive in the
    // same test isolate at once.
    await harness.dispose();
    final anonymousHarness = _SignalModeHarness(activateSessionOutput: false);
    addTearDown(anonymousHarness.dispose);
    final mode = anonymousHarness.mode;

    expect(mode.isSessionOutputEnabled, isFalse);
    expect(mode.setPresetSwingIntensity(66), isFalse);
    expect(mode.setResonanceVibrationIntensity(66), isFalse);
    await mode.setMode(SignalMode.resonance);

    expect(
      anonymousHarness.container.read(signalModeNotifierProvider),
      SignalMode.off,
    );
    expect(anonymousHarness.arbitrator.isSessionOutputEnabled, isFalse);
    expect(anonymousHarness.playerState.isSessionPlaybackEnabled, isFalse);
  });

  test(
    'controller.waveform.selection-is-shared-between-controller-and-resonance',
    () {
      const swing = Waveform(
        id: 801,
        name: '共享摇摆',
        channel: WaveformChannel.swing,
        isBuiltIn: false,
      );
      const vibration = Waveform(
        id: 802,
        name: '共享震动',
        channel: WaveformChannel.vibration,
        isBuiltIn: false,
      );
      final controller = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );

      controller
        ..selectSwingWaveform(swing)
        ..selectVibrationWaveform(vibration);

      // ControllerScreen and PlayerBottomDevicePanel both consume this one
      // global state; reading it from either surface must yield the same pair.
      final controllerSurface = harness.container.read(
        oneControllerStateNotifierProvider,
      );
      final resonanceSurface = harness.container.read(
        oneControllerStateNotifierProvider,
      );
      expect(controllerSurface.selectedSwingWaveform, swing);
      expect(controllerSurface.selectedVibrationWaveform, vibration);
      expect(resonanceSurface, same(controllerSurface));
    },
  );

  test(
    'controller.mode.resonance-leaves-controller-defaults-and-intensities-off',
    () async {
      final controller = harness.container.read(
        oneControllerStateNotifierProvider.notifier,
      );
      const swing = Waveform(
        id: 811,
        name: '默认摇摆',
        channel: WaveformChannel.swing,
        isBuiltIn: false,
      );
      const vibration = Waveform(
        id: 812,
        name: '默认震动',
        channel: WaveformChannel.vibration,
        isBuiltIn: false,
      );
      controller
        ..selectSwingWaveform(swing)
        ..selectVibrationWaveform(vibration)
        ..setSwingIntensity(66)
        ..setVibrationIntensity(33);

      await harness.mode.setMode(SignalMode.resonance);
      final state = harness.container.read(oneControllerStateNotifierProvider);
      expect(state.selectedSwingWaveform, swing);
      expect(state.selectedVibrationWaveform, vibration);
      expect(state.swingIntensity, 0);
      expect(state.vibrationIntensity, 0);
      expect(harness.player.isPlaying, isFalse);
    },
  );

  test('controller.screen.strength-change-activates-preset-mode', () async {
    final mode = harness.mode;
    await mode.setMode(SignalMode.resonance);
    mode.setResonanceSwingIntensity(66);

    expect(mode.setPresetVibrationIntensity(33), isTrue);
    expect(
      harness.container.read(signalModeNotifierProvider),
      SignalMode.preset,
    );
    expect(harness.container.read(resonanceIntensityNotifierProvider), (
      swing: 0,
      vibration: 0,
    ));
    expect(
      harness.container
          .read(oneControllerStateNotifierProvider)
          .vibrationIntensity,
      33,
    );
  });

  test(
    'resonance.player.preset-strength-change-activates-preset-mode',
    () async {
      final mode = harness.mode;
      await mode.setMode(SignalMode.resonance);
      mode.setResonanceVibrationIntensity(66);

      // This is the same coordinator entry point used by the PlayerBottom panel
      // after the user selects “使用预设”.
      expect(mode.setPresetSwingIntensity(33), isTrue);
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(harness.container.read(resonanceIntensityNotifierProvider), (
        swing: 0,
        vibration: 0,
      ));
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        33,
      );
    },
  );

  test('signal.mode.background-keeps-active-output', () async {
    final mode = harness.mode;
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    try {
      expect(mode.setPresetSwingIntensity(66), isTrue);

      // Lifecycle observer delivery is synchronous. Do not enter WidgetTester
      // FakeAsync merely to exercise this platform event.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

      // The Flutter surface may be paused, but no lifecycle callback is allowed
      // to change the coordinator state or its authorized source.
      expect(
        harness.container.read(signalModeNotifierProvider),
        SignalMode.preset,
      );
      expect(harness.arbitrator.authorizedSource, SignalSource.preset);
      expect(
        harness.container
            .read(oneControllerStateNotifierProvider)
            .swingIntensity,
        66,
      );
    } finally {
      harness.player.stop();
      await harness.arbitrator.stopAllOutput();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  });
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _waitForNonZeroPayload(_TestBleConnectionManager manager) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (manager.payloads.any(
      (payload) => payload.length >= 2 && (payload[0] > 0 || payload[1] > 0),
    )) {
      return;
    }
    await Future<void>.delayed(BleSignalSender.sendInterval);
  }
}

Future<void> _waitForZeroPayload(_TestBleConnectionManager manager) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    if (manager.payloads.any(
      (payload) => payload.length >= 2 && payload[0] == 0 && payload[1] == 0,
    )) {
      return;
    }
    await Future<void>.delayed(BleSignalSender.sendInterval);
  }
  fail('Expected a zero-strength safety payload.');
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail('Timed out waiting for the expected Device participant state.');
}

class _SignalModeHarness {
  _SignalModeHarness({this.activateSessionOutput = true})
    : resources = TestResources() {
    database = resources.own(TestDatabase(), (database) => database.close());
    manager = resources.own(_TestBleConnectionManager(), (manager) {
      manager.dispose();
    });
    repository = ControllerRepositoryImpl(
      database.controllerDaoFor(),
      database.db.userDao,
    );
    resonanceRepository = ResonanceRepositoryImpl(
      database.db.resonanceDao,
      MediaPathResolver(
        importDirectory: Directory.systemTemp.path,
        userRoot: Directory.systemTemp.path,
      ),
    );
    arbitrator = resources.own(
      BleSignalArbitrator.forTestTarget(
        transport: manager,
        profile: LegacyDualMotorBleDeviceProfile(),
        logicalDeviceId: 'ios-peripheral-identifier',
        connectionSessionId: 41,
      ),
      (arbitrator) => arbitrator.dispose(),
    );
    player = resources.own(
      WaveformPlayerService(),
      (player) => player.dispose(),
    );
    sync = _RecordingSignalSyncService(arbitrator);
    late _MutableDeviceConnectionStore connectionStore;
    container = resources.providerContainer(
      overrides: [
        deviceConnectionStoreProvider.overrideWith(
          () =>
              connectionStore = _MutableDeviceConnectionStore(
                DeviceConnectionStoreState(),
              ),
        ),
        controllerRepositoryProvider.overrideWithValue(repository),
        resonanceRepositoryProvider.overrideWithValue(resonanceRepository),
        // Signal-mode tests do not exercise catalog initialization or user
        // storage restoration. Keep those transitive providers isolated from
        // TokenStorage/SharedPreferences platform channels.
        userStorageNotifierProvider.overrideWith(_TestUserStorageNotifier.new),
        controllerCatalogInitializationProvider.overrideWith((ref) async {
          await repository.initializeOfficialCatalog();
          return const ControllerCatalogInitializationSucceeded(
            authoritySource: OfficialCatalogAuthoritySource.bundled,
            authorityRevision: 1,
            authorityHash: 'test-authority',
            readRefreshRevision: 0,
          );
        }),
        bleSignalArbitratorProvider.overrideWithValue(arbitrator),
        waveformPlayerServiceProvider.overrideWithValue(player),
        deviceOutputParticipantRegistryProvider.overrideWithValue(participants),
        waveformUsageLogServiceProvider.overrideWithValue(
          _NoopWaveformUsageLogService(
            repository: repository,
            apiClient: ApiClient(Dio()),
          ),
        ),
        signalSyncServiceProvider.overrideWithValue(sync),
        playerStateNotifierProvider.overrideWith(_TestPlayerStateNotifier.new),
      ],
    );
    container.read(resonanceOutputLifecycleProvider);
    // Force construction before SignalModeNotifier is listened to. The
    // production notifier now consumes DeviceConnectionStore rather than the
    // old Controller Flow, so the Store is the harness connection trigger.
    container.read(deviceConnectionStoreProvider);
    this.connectionStore = connectionStore;
    subscription = resources.own(
      container.listen(signalModeNotifierProvider, (_, __) {}),
      (subscription) => subscription.close(),
    );
    // Produce Device's ready fact only after the signal projection exists;
    // production follows this same connection-publication ordering.
    updateConnection(DeviceConnectionStatus.connected);
    container.invalidate(resonanceDeviceTargetProvider);
    container.read(resonanceDeviceTargetProvider);
    // Use the actual Controller participant factory. The fixture only adapts
    // the focused legacy transport to Device's target/session-bound port.
    container.read(oneControllerStateNotifierProvider);
    participants.attachTarget(target, outputPort: outputPort);
    controlSubscription = _watchParticipantGrants();
    if (activateSessionOutput) {
      // Application tests exercise an authenticated session explicitly; normal
      // output is closed by default in production until AuthNotifier activates it.
      container.read(sessionLifecycleProvider).beginSession('test-user');
      container
          .read(signalModeNotifierProvider.notifier)
          .activateSessionOutput();
      // The focused harness supplies the legacy transport directly instead of
      // a production Router lifecycle; open its session gate with the same
      // authenticated generation the production lifecycle would publish.
      arbitrator.activateSessionOutput(sessionGeneration: 1);
    }
  }

  final bool activateSessionOutput;
  final TestResources resources;
  late final TestDatabase database;
  late final _TestBleConnectionManager manager;
  late final ControllerRepositoryImpl repository;
  late final ResonanceRepository resonanceRepository;
  late final BleSignalArbitrator arbitrator;
  late final WaveformPlayerService player;
  late final _RecordingSignalSyncService sync;
  late final DeviceOutputParticipantRegistry participants =
      DeviceOutputParticipantRegistry();
  late final DeviceSignalControlTarget target = const DeviceSignalControlTarget(
    logicalDeviceId: 'ios-peripheral-identifier',
    connectionSessionId: 41,
  );
  late final _ArbitratorBackedOutputPort outputPort =
      _ArbitratorBackedOutputPort(target: target, arbitrator: arbitrator);
  late StreamSubscription<DeviceControlState> controlSubscription;
  late final _MutableDeviceConnectionStore connectionStore;
  late final ProviderContainer container;
  late final ProviderSubscription<SignalMode> subscription;

  SignalModeNotifier get mode =>
      container.read(signalModeNotifierProvider.notifier);

  SessionLifecycle get lifecycle => container.read(sessionLifecycleProvider);

  _TestPlayerStateNotifier get playerState =>
      container.read(playerStateNotifierProvider.notifier)
          as _TestPlayerStateNotifier;

  void attachParticipantTo(DeviceSignalOutputPort port) {
    participants.detachTarget(target);
    participants.attachTarget(target, outputPort: port);
  }

  /// Mirrors the production lifecycle's target-local grant bridge when a
  /// focused test replaces the harness compatibility slot with a real Device
  /// domain. Keeping this replacement explicit prevents the fixture from
  /// observing a disposed slot while production is controlling a new one.
  Future<void> attachParticipantToDomain(DeviceSignalOutputPort port) async {
    attachParticipantTo(port);
    await controlSubscription.cancel();
    controlSubscription = _watchParticipantGrants();
  }

  StreamSubscription<DeviceControlState> _watchParticipantGrants() {
    final registry = container.read(deviceSignalControlRegistryProvider);
    void apply(DeviceControlState state) {
      final source = switch (state.effectiveMode) {
        SignalMode.preset => DeviceOutputParticipantSource.preset,
        SignalMode.resonance => DeviceOutputParticipantSource.resonance,
        SignalMode.story => DeviceOutputParticipantSource.story,
        SignalMode.off => null,
      };
      if (state.status == DeviceControlStatus.granted && source != null) {
        participants.grantTarget(target, source);
      } else if (state.status != DeviceControlStatus.granted) {
        participants.revokeTarget(target);
      }
    }

    final initial = registry.stateOf(target);
    if (initial != null) apply(initial);
    return registry.watch(target).listen(apply);
  }

  void selectFixtureWaveforms() {
    container.read(oneControllerStateNotifierProvider.notifier)
      ..selectSwingWaveform(
        const Waveform(
          id: 1,
          name: 'fixture swing',
          channel: WaveformChannel.swing,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      )
      ..selectVibrationWaveform(
        const Waveform(
          id: 2,
          name: 'fixture vibration',
          channel: WaveformChannel.vibration,
          keyframes: [WaveformKeyframe(timeMs: 0, value: 50)],
        ),
      );
  }

  /// [BleSignalArbitrator.forTestTarget] composes its ready router session
  /// asynchronously, just like the production registry. Tests must begin
  /// only after that target is actually dispatchable.
  Future<void> get ready => Future<void>.delayed(Duration.zero);

  void updateConnection(DeviceConnectionStatus status) {
    switch (status) {
      case DeviceConnectionStatus.connected:
        connectionStore.update(
          _connectionStoreStateFor(
            manager,
            connectionState: BleConnectionState.ready,
          ),
        );
      case DeviceConnectionStatus.connecting:
        connectionStore.update(
          _connectionStoreStateFor(
            manager,
            connectionState: BleConnectionState.connecting,
            isOutputAvailable: false,
          ),
        );
      case DeviceConnectionStatus.disconnecting:
        connectionStore.update(
          _connectionStoreStateFor(
            manager,
            connectionState: BleConnectionState.disconnecting,
            isOutputAvailable: false,
          ),
        );
      case DeviceConnectionStatus.disconnected:
        connectionStore.update(DeviceConnectionStoreState());
    }
  }

  Future<void> dispose() async {
    await controlSubscription.cancel();
    participants.detachTarget(target);
    participants.dispose();
    await resources.dispose();
  }
}

/// A Device-port adapter for this focused legacy-arbitrator harness.
///
/// It preserves the production boundary: Controller talks only to a
/// target/session-bound [DeviceSignalOutputPort], while authorization remains
/// the Device registry's responsibility and each submission checks the active
/// lease again.
class _ArbitratorBackedOutputPort implements DeviceSignalOutputPort {
  const _ArbitratorBackedOutputPort({
    required this.target,
    required this.arbitrator,
  });

  @override
  final DeviceSignalControlTarget target;
  final BleSignalArbitrator arbitrator;

  @override
  DeviceOutputHandle? handleFor(DeviceOutputProducerId producer) {
    final lease = arbitrator.activeLease;
    if (lease == null ||
        lease.logicalDeviceId != target.logicalDeviceId ||
        lease.connectionSessionId != target.connectionSessionId) {
      return null;
    }
    return DeviceOutputHandle(
      producer: producer,
      logicalDeviceId: target.logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
  }

  @override
  Future<DeviceOutputSubmissionResult> submit({
    required DeviceOutputHandle handle,
    required DeviceSignalFrame frame,
  }) async {
    final lease = arbitrator.activeLease;
    if (lease == null ||
        handle.logicalDeviceId != target.logicalDeviceId ||
        handle.connectionSessionId != target.connectionSessionId) {
      return DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      );
    }
    final result = arbitrator.submit(
      lease,
      DeviceSignal(
        levels: {
          DeviceSignalOutput.swing: frame.levelOf(WaveformChannel.swing),
          DeviceSignalOutput.vibration: frame.levelOf(
            WaveformChannel.vibration,
          ),
        },
        durationMs: frame.durationMs,
        delayMs: frame.delayMs,
      ),
      logicalDeviceId: target.logicalDeviceId,
    );
    return switch (result) {
      BleOutputSubmitAccepted() || BleOutputSubmitBuffered() =>
        const DeviceOutputSubmissionResult.accepted(),
      BleOutputSubmitRejected() => DeviceOutputSubmissionResult.rejected(
        DeviceOutputSubmissionStatus.notAuthorized,
      ),
    };
  }

  @override
  Future<DeviceOutputSubmissionResult> stop({
    required DeviceOutputHandle handle,
  }) => submit(handle: handle, frame: DeviceSignalFrame(levels: const {}));
}

class _RecordingSignalSyncService extends SignalSyncService {
  _RecordingSignalSyncService(BleSignalArbitrator _)
    : super(
        output: const _NoopResonanceOutput(),
        getPosition: () => Duration.zero,
      );

  int pauseCalls = 0;
  int resumeCalls = 0;
  int stopCalls = 0;

  @override
  void pause() {
    pauseCalls++;
  }

  @override
  void resume() {
    resumeCalls++;
  }

  @override
  void stop() {
    stopCalls++;
  }
}

class _NoopResonanceOutput implements DeviceFeatureSignalOutput {
  const _NoopResonanceOutput();

  @override
  DeviceOutputProducerId get producer => DeviceOutputProducerId('test');

  @override
  DeviceSignalControlTarget get target => const DeviceSignalControlTarget(
    logicalDeviceId: 'test',
    connectionSessionId: 1,
  );

  @override
  Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame) async =>
      const DeviceOutputSubmissionResult.accepted();

  @override
  Future<DeviceOutputSubmissionResult> submitIdle() async =>
      const DeviceOutputSubmissionResult.accepted();
}

class _NoopWaveformUsageLogService extends WaveformUsageLogService {
  _NoopWaveformUsageLogService({
    required super.repository,
    required super.apiClient,
  });

  @override
  Future<void> syncState({
    required Waveform? swingWaveform,
    required int swingIntensity,
    required Waveform? vibrationWaveform,
    required int vibrationIntensity,
  }) => Future<void>.value();

  @override
  Future<void> flushPendingLogs() => Future<void>.value();
}

class _TestPlayerStateNotifier extends PlayerStateNotifier {
  @override
  PlayerState build() => const PlayerState();

  void setPlaying(bool value) {
    state = state.copyWith(isPlaying: value);
  }

  void setCurrentEntry(AudioEntry entry) {
    state = state.copyWith(currentEntry: entry);
  }
}

class _TestUserStorageNotifier extends UserStorageNotifier {
  @override
  AsyncValue<UserStorageService> build() => const AsyncLoading();
}

class _MutableDeviceConnectionStore extends DeviceConnectionStore {
  _MutableDeviceConnectionStore(this._initialState);

  final DeviceConnectionStoreState _initialState;

  @override
  DeviceConnectionStoreState build() => _initialState;

  void update(DeviceConnectionStoreState next) => state = next;
}

DeviceConnectionStoreState _connectionStoreStateFor(
  _TestBleConnectionManager manager, {
  required BleConnectionState connectionState,
  bool isOutputAvailable = true,
}) {
  final device = manager.connectedDevice;
  if (device == null || manager.connectionSessionId <= 0) {
    return DeviceConnectionStoreState();
  }
  final connection = BleManagedConnection(
    logicalDeviceId: device.id,
    platformDeviceId: device.id,
    identityType: BleLogicalDeviceIdentityType.platformDeviceId,
    connectionSessionId: manager.connectionSessionId,
    state: connectionState,
    displayName: device.name,
    isOutputAvailable: isOutputAvailable,
    deviceInfo: const <String, dynamic>{},
    serialNumber: null,
    connectionRecord: BleConnectionRecordContext(
      profileId: OmaoOneBleProfileConfiguration.profileId,
      connectionSessionId: manager.connectionSessionId,
      connectedAt: DateTime(2026),
    ),
  );
  return DeviceConnectionStoreState(
    devicesByLogicalDeviceId: <String, DeviceConnectionViewState>{
      connection.logicalDeviceId:
          DeviceConnectionViewState.fromManagedConnection(connection),
    },
    selectedLogicalDeviceId: connection.logicalDeviceId,
  );
}

class _TestBleConnectionManager extends BleConnectionManager {
  final _states = StreamController<BleConnectionState>.broadcast();
  final payloads = <Uint8List>[];
  BleDevice? _connectedDevice = const BleDevice(
    id: 'ios-peripheral-identifier',
    name: 'OMAO-ONE',
    rssi: -42,
    isConnected: true,
  );
  var _connectionSessionId = 41;

  @override
  bool get isConnected => true;

  @override
  bool get hasActiveLink => true;

  @override
  BleDevice? get connectedDevice => _connectedDevice;

  @override
  int get connectionSessionId => _connectionSessionId;

  @override
  Stream<BleConnectionState> get connectionStateStream => _states.stream;

  void emit(BleConnectionState state) => _states.add(state);

  void setConnectionTarget(
    BleDevice device, {
    required int connectionSessionId,
  }) {
    _connectedDevice = device;
    _connectionSessionId = connectionSessionId;
  }

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    payloads.add(Uint8List.fromList(output.payload));
    return true;
  }

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) => writeOutput(output, isSafetyStop: isSafetyStop);

  @override
  Future<void> dispose() => _states.close();
}
