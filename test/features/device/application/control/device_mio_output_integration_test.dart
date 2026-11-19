import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_encoder.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/ble_signal_transport.dart';
import 'package:omao_app/core/bluetooth/models/ble_signal.dart';
import 'package:omao_app/core/bluetooth/models/device_signal.dart';
import 'package:omao_app/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_single_motor_ble_device_profile.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/features/device/application/connection/device_connection_store.dart';
import 'package:omao_app/features/device/application/connection/device_context_provider.dart';
import 'package:omao_app/features/device/application/connection/selected_device_context_provider.dart';
import 'package:omao_app/features/device/application/control/device_control_domain.dart';
import 'package:omao_app/features/device/application/control/device_control_domain_lifecycle.dart';
import 'package:omao_app/features/device/application/control/device_output_mode.dart';
import 'package:omao_app/features/device/application/control/device_output_participant_registry.dart';
import 'package:omao_app/features/device/application/control/device_session_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/device_signal_control_registry.dart';
import 'package:omao_app/features/device/application/control/device_signal_output_port.dart';
import 'package:omao_app/features/device/application/control/signal_arbitration_policy.dart';
import 'package:omao_app/features/device/application/control/signal_control_coordinator.dart';
import 'package:omao_app/features/story/application/services/story_device_signal_output.dart';

void main() {
  test('device.mio.confirmed-profile.exposes-single-channel', () async {
    final connections = _SnapshotRegistry();
    final container = ProviderContainer(
      overrides: [bleConnectionRegistryProvider.overrideWithValue(connections)],
    );
    final router = BleDeviceOutputRouter();
    final transport = _RecordingTransport();
    final lifecycleEvents =
        StreamController<BleOutputTargetLifecycleEvent>.broadcast();
    final controlRegistry = DeviceSignalControlRegistry();
    final participantRegistry = DeviceOutputParticipantRegistry();
    final lifecycle = DeviceControlDomainLifecycle(
      targetLifecycle: lifecycleEvents.stream,
      readyTargetsSnapshot: () => const [],
      controlRegistry: controlRegistry,
      participantRegistry: participantRegistry,
      createDomain:
          (target) => DeviceControlDomain(target: target, router: router),
    );
    addTearDown(() async {
      await lifecycle.dispose();
      participantRegistry.dispose();
      controlRegistry.dispose();
      await lifecycleEvents.close();
      await router.dispose();
      container.dispose();
      await connections.dispose();
    });

    // A ready Registry entry is the Device boundary's profile-confirmed
    // connection fact. It must become the MIO-only business capability.
    container.read(deviceConnectionStoreProvider);
    connections.emitConnections(<BleManagedConnection>[
      _connection(
        logicalDeviceId: 'mio-a',
        profileId: OmaoMioBleProfileConfiguration.profileId,
        connectionSessionId: 7,
      ),
    ]);
    await _flush();
    container
        .read(deviceConnectionStoreProvider.notifier)
        .selectCurrent('mio-a');

    final context = await container.read(deviceContextProvider('mio-a').future);
    final selected = container.read(selectedDeviceContextProvider);
    expect(context.capability?.supportedChannels, [WaveformChannel.vibration]);
    expect(selected.supportsChannel(WaveformChannel.vibration), isTrue);
    expect(selected.supportsChannel(WaveformChannel.swing), isFalse);
    expect(selected.target.isAvailable, isTrue);
    expect(selected.connectionSessionId, 7);

    const routerTarget = BleDeviceOutputTarget(
      logicalDeviceId: 'mio-a',
      connectionSessionId: 7,
    );
    const controlTarget = DeviceSignalControlTarget(
      logicalDeviceId: 'mio-a',
      connectionSessionId: 7,
    );
    await router.registerReadySession(
      target: routerTarget,
      profile: OmaoMioSingleMotorBleDeviceProfile(),
      transport: transport,
      sessionGeneration: 23,
    );
    lifecycle
      ..start()
      ..activateSessionOutput(sessionGeneration: 23);
    lifecycleEvents.add(const BleOutputTargetReady(routerTarget));
    await _flush();

    final grant = await controlRegistry.handle(
      controlTarget,
      const SelectSignalMode(SignalMode.preset),
    );
    expect(grant, isA<SignalControlApplied>());
    final port = lifecycle.domainOf(controlTarget)!.outputPort;
    final handle = port.handleFor(DeviceSessionSignalOutputPort.presetProducer);
    expect(handle, isNotNull);
    expect(
      await port.submit(
        handle: handle!,
        frame: DeviceSignalFrame(levels: const {WaveformChannel.vibration: 61}),
      ),
      const DeviceOutputSubmissionResult.accepted(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    final output = transport.outputs.single;
    expect(output.profileId, OmaoMioBleProfileConfiguration.profileId);
    expect(
      output.signalEndpoints.writeCharacteristicUuid,
      '0000F320-0000-1000-8000-00805F9B34FB',
    );
    expect(output.payload, Uint8List.fromList(<int>[0, 61, 0, 200, 0]));

    // A cross-feature exclusive hand-off must use the same MIO-bound port to
    // safety-stop the authorized preset before Story owns the target.
    expect(
      await controlRegistry.handle(
        controlTarget,
        const EnterStorySignalControl(),
      ),
      isA<SignalControlApplied>(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(
      transport.outputs,
      contains(
        predicate<BleDeviceOutput>(
          (output) =>
              output.payload.length == 5 &&
              output.payload[0] == 0 &&
              output.payload[1] == 0 &&
              output.payload[2] == 0 &&
              output.payload[3] == 200 &&
              output.payload[4] == 0,
        ),
      ),
    );
  });

  test('device.mio.output.isolates-one-and-rejects-stale-session', () async {
    final router = BleDeviceOutputRouter();
    final oneTransport = _RecordingTransport();
    final oldMioTransport = _RecordingTransport();
    final replacementMioTransport = _RecordingTransport();
    addTearDown(router.dispose);
    const one = BleDeviceOutputTarget(
      logicalDeviceId: 'one-a',
      connectionSessionId: 3,
    );
    const oldMio = BleDeviceOutputTarget(
      logicalDeviceId: 'mio-a',
      connectionSessionId: 7,
    );
    const replacementMio = BleDeviceOutputTarget(
      logicalDeviceId: 'mio-a',
      connectionSessionId: 8,
    );
    await router.registerReadySession(
      target: one,
      profile: LegacyDualMotorBleDeviceProfile(),
      transport: oneTransport,
    );
    await router.registerReadySession(
      target: oldMio,
      profile: OmaoMioSingleMotorBleDeviceProfile(),
      transport: oldMioTransport,
    );

    expect(
      router.submit(
        one,
        source: SignalSource.preset,
        signal: DeviceSignal(levels: const {DeviceSignalOutput.swing: 35}),
      ),
      isTrue,
    );
    expect(
      router.submit(
        oldMio,
        source: SignalSource.preset,
        signal: DeviceSignal(levels: const {DeviceSignalOutput.vibration: 55}),
      ),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(oneTransport.outputs.single.payload.sublist(0, 2), <int>[35, 0]);
    expect(oldMioTransport.outputs.single.payload, <int>[0, 55, 0, 200, 0]);

    await router.registerReadySession(
      target: replacementMio,
      profile: OmaoMioSingleMotorBleDeviceProfile(),
      transport: replacementMioTransport,
    );
    expect(
      router.submit(
        oldMio,
        source: SignalSource.resonance,
        signal: DeviceSignal(levels: const {DeviceSignalOutput.vibration: 99}),
      ),
      isFalse,
    );
    expect(
      router.submit(
        replacementMio,
        source: SignalSource.resonance,
        signal: DeviceSignal(levels: const {DeviceSignalOutput.vibration: 42}),
      ),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));

    expect(replacementMioTransport.outputs.single.payload, <int>[
      0,
      42,
      0,
      200,
      0,
    ]);
    expect(
      oneTransport.outputs,
      everyElement(
        predicate<BleDeviceOutput>(
          (output) =>
              output.profileId == LegacyDualMotorBleDeviceProfile.profileId,
        ),
      ),
    );
  });

  test(
    'device.output.story-handoff.isolates-targets-across-app-lifecycle',
    () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      final router = BleDeviceOutputRouter();
      final oneTransport = _RecordingTransport();
      final mioTransport = _RecordingTransport();
      final lifecycleEvents =
          StreamController<BleOutputTargetLifecycleEvent>.broadcast();
      final controls = DeviceSignalControlRegistry();
      final participants = DeviceOutputParticipantRegistry();
      final storyOutput = StoryDeviceSignalOutput();
      final lifecycle = DeviceControlDomainLifecycle(
        targetLifecycle: lifecycleEvents.stream,
        readyTargetsSnapshot: () => const [],
        controlRegistry: controls,
        participantRegistry: participants,
        createDomain:
            (target) => DeviceControlDomain(target: target, router: router),
      );
      participants.registerFactory(
        source: DeviceOutputParticipantSource.story,
        factory:
            (context) =>
                StoryOutputParticipant(output: storyOutput, context: context),
      );
      addTearDown(() async {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await lifecycle.dispose();
        participants.dispose();
        controls.dispose();
        await lifecycleEvents.close();
        await router.dispose();
      });

      const oneRouterTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 11,
      );
      const mioRouterTarget = BleDeviceOutputTarget(
        logicalDeviceId: 'mio-a',
        connectionSessionId: 21,
      );
      const oneTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'one-a',
        connectionSessionId: 11,
      );
      const mioTarget = DeviceSignalControlTarget(
        logicalDeviceId: 'mio-a',
        connectionSessionId: 21,
      );
      await router.registerReadySession(
        target: oneRouterTarget,
        profile: LegacyDualMotorBleDeviceProfile(),
        transport: oneTransport,
        sessionGeneration: 1,
      );
      await router.registerReadySession(
        target: mioRouterTarget,
        profile: OmaoMioSingleMotorBleDeviceProfile(),
        transport: mioTransport,
        sessionGeneration: 1,
      );
      lifecycle
        ..start()
        ..activateSessionOutput(sessionGeneration: 1);
      lifecycleEvents
        ..add(const BleOutputTargetReady(oneRouterTarget))
        ..add(const BleOutputTargetReady(mioRouterTarget));
      await _flush();

      expect(
        await controls.handle(
          oneTarget,
          const SelectSignalMode(SignalMode.preset),
        ),
        isA<SignalControlApplied>(),
      );
      expect(
        await controls.handle(
          mioTarget,
          const SelectSignalMode(SignalMode.preset),
        ),
        isA<SignalControlApplied>(),
      );
      final onePort = lifecycle.domainOf(oneTarget)!.outputPort;
      final onePreset =
          onePort.handleFor(DeviceSessionSignalOutputPort.presetProducer)!;
      expect(
        await onePort.submit(
          handle: onePreset,
          frame: DeviceSignalFrame(levels: const {WaveformChannel.swing: 44}),
        ),
        const DeviceOutputSubmissionResult.accepted(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));

      // Story owns only MIO after the hand-off. ONE's independently granted
      // preset target must remain writable throughout the hand-off.
      expect(
        await controls.handle(mioTarget, const EnterStorySignalControl()),
        isA<SignalControlApplied>(),
      );
      await _flush();
      expect(
        (await storyOutput.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 67}),
        )).isAccepted,
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(mioTransport.outputs.last.payload, <int>[0, 67, 0, 200, 0]);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(
        await onePort.submit(
          handle: onePreset,
          frame: DeviceSignalFrame(levels: const {WaveformChannel.swing: 52}),
        ),
        const DeviceOutputSubmissionResult.accepted(),
      );
      expect(
        (await storyOutput.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 71}),
        )).isAccepted,
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(oneTransport.outputs.last.payload.sublist(0, 2), <int>[52, 0]);
      expect(mioTransport.outputs.last.payload, <int>[0, 71, 0, 200, 0]);

      lifecycleEvents.add(
        const BleOutputTargetInvalidated(
          mioRouterTarget,
          BleOutputTargetInvalidationReason.disconnected,
        ),
      );
      await _flush();
      expect(
        (await storyOutput.submit(
          DeviceSignalFrame(levels: const {WaveformChannel.vibration: 80}),
        )).status,
        DeviceOutputSubmissionStatus.notAuthorized,
      );
      expect(
        await onePort.submit(
          handle: onePreset,
          frame: DeviceSignalFrame(levels: const {WaveformChannel.swing: 60}),
        ),
        const DeviceOutputSubmissionResult.accepted(),
      );
    },
  );
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

BleManagedConnection _connection({
  required String logicalDeviceId,
  required String profileId,
  required int connectionSessionId,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-$logicalDeviceId',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: connectionSessionId,
  state: BleConnectionState.ready,
  displayName: 'OMAO-MIO',
  isOutputAvailable: true,
  deviceInfo: const {},
  serialNumber: null,
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: connectionSessionId,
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

  final _connections = StreamController<List<BleManagedConnection>>.broadcast();
  List<BleManagedConnection> _snapshot = const <BleManagedConnection>[];

  @override
  Stream<List<BleManagedConnection>> watchConnections() async* {
    yield List<BleManagedConnection>.unmodifiable(_snapshot);
    yield* _connections.stream;
  }

  void emitConnections(List<BleManagedConnection> connections) {
    _snapshot = List<BleManagedConnection>.unmodifiable(connections);
    _connections.add(_snapshot);
  }

  @override
  Future<void> dispose() async {
    await _connections.close();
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

class _RecordingTransport implements BleDeviceOutputTransport {
  final outputs = <BleDeviceOutput>[];

  @override
  bool get hasActiveLink => true;

  @override
  bool get isConnected => true;

  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) async {
    outputs.add(output);
    return true;
  }
}
