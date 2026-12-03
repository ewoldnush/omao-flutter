import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/bluetooth/ble_connection_registry.dart';
import 'package:omao_app/core/bluetooth/ble_device_discovery_service.dart';
import 'package:omao_app/core/bluetooth/ble_device_output_router.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart';
import 'package:omao_app/core/bluetooth/ble_scanner.dart';
import 'package:omao_app/core/bluetooth/models/ble_device.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/device/application/connection/device_connection_orchestrator.dart';
import 'package:omao_app/features/device/application/connection/device_connection_policy.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_catalog.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_reducer.dart';
import 'package:omao_app/features/device/application/connection/device_runtime_store.dart';
import 'package:omao_app/features/device/application/control/device_control_manager.dart';
import 'package:omao_app/features/device/application/control/device_logical_output_adapter.dart';
import 'package:omao_app/features/device/application/control/device_control_target.dart';
import 'package:omao_app/features/device/application/facts/device_profile_fact_catalog.dart';
import 'package:omao_app/features/device/application/facts/device_telemetry_fact_mapper.dart';
import 'package:omao_app/features/device/application/providers/device_binding_providers.dart';
import 'package:omao_app/features/device/application/status/device_telemetry_store.dart';
import 'package:omao_app/features/device/application/providers/device_history_providers.dart';
import 'package:omao_app/features/device/application/providers/device_product_history_providers.dart';
import 'package:omao_app/features/device/domain/models/device_binding.dart';
import 'package:omao_app/features/device/domain/models/device_connection_state.dart';
import 'package:omao_app/features/device/domain/models/device_history_record.dart';
import 'package:omao_app/features/device/domain/models/device_product_history.dart';
import 'package:omao_app/features/device/domain/repositories/device_binding_repository.dart';
import 'package:omao_app/features/device/domain/repositories/device_history_repository.dart';
import 'package:omao_app/features/device/domain/repositories/device_product_history_repository.dart';

void main() {
  test(
    'device.connection-admission.reservation.releases-only-exact-session',
    () {
      final ledger =
          DeviceAdmissionReservationLedger()
            ..reserve(
              logicalDeviceId: 'one',
              connectionSessionId: 4,
              product: OmaoProductId.omaoOne,
            )
            ..reserve(
              logicalDeviceId: 'one',
              connectionSessionId: 5,
              product: OmaoProductId.omaoOne,
            )
            ..reserve(
              logicalDeviceId: 'mio',
              connectionSessionId: 2,
              product: OmaoProductId.omaoMio,
            );

      ledger.release(logicalDeviceId: 'one', connectionSessionId: 4);

      expect(
        ledger.pendingLogicalDeviceIdsByProduct,
        <OmaoProductId, Set<String>>{
          OmaoProductId.omaoOne: <String>{'one'},
          OmaoProductId.omaoMio: <String>{'mio'},
        },
      );
      ledger.release(logicalDeviceId: 'one', connectionSessionId: 5);
      expect(
        ledger.pendingLogicalDeviceIdsByProduct,
        <OmaoProductId, Set<String>>{
          OmaoProductId.omaoMio: <String>{'mio'},
        },
      );
    },
  );

  test(
    'device.connection-orchestration.anonymous-session.ignores-discovery',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container
          .read(deviceConnectionCoordinatorProvider.notifier)
          .startDiscovery();

      final state = container.read(deviceConnectionCoordinatorProvider);
      expect(state.isDiscovering, isFalse);
      expect(state.candidates, isEmpty);
      expect(state.failure, isNull);
    },
  );

  test(
    'device.connection-actions.anonymous-session-keeps-public-operation-idle',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(deviceConnectionActionsProvider).startDiscovery();

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(operation, isA<DeviceConnectionIdle>());
    },
  );

  test(
    'device.connection-coordinator.discovery-restart.stops-previous-and-invalidates-candidates',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'first', name: 'OMAO First', rssi: -40),
      ]);
      await _flush();
      final staleRef =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;
      final stopsBeforeRestart = discovery.stopCalls;

      await actions.startDiscovery();
      await discovery.secondSubscription;

      final restarted = container.read(deviceConnectionOperationStateProvider);
      expect(discovery.stopCalls, greaterThan(stopsBeforeRestart));
      expect(restarted, isA<DeviceDiscovering>());
      expect((restarted as DeviceDiscovering).candidates, isEmpty);
      await actions.connectCandidate(staleRef);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceDiscovering>(),
      );
    },
  );

  test(
    'device.connection-coordinator.discovery-publishes-safe-candidate-snapshot',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      final starting = container.read(deviceConnectionOperationStateProvider);
      expect(starting, isA<DeviceDiscovering>());
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'platform-only-id', name: 'Nearby MIO', rssi: -53),
      ]);
      await _flush();

      final candidate =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single;
      expect(candidate.displayName, 'Nearby MIO');
      expect(candidate.rssi, -53);
      expect(candidate.ref.discoverySessionId, greaterThan(0));
      expect(candidate.ref.candidateId, isNotEmpty);
    },
  );

  test('device.discovery.candidate-lists.are-immutable-snapshots', () async {
    final discovery = _RecordingDiscovery();
    final container = _container(discovery);
    addTearDown(() async {
      container.dispose();
      await discovery.dispose();
    });
    container.read(sessionLifecycleProvider).beginSession('device-user');
    await container.read(deviceConnectionActionsProvider).startDiscovery();
    await discovery.firstSubscription;
    discovery.emit(<BleDiscoveredDevice>[
      _candidate(id: 'one', name: 'One', rssi: -40),
    ]);
    await _flush();
    final candidate =
        (container.read(deviceConnectionOperationStateProvider)
                as DeviceDiscovering)
            .candidates
            .single;
    final input = <DeviceDiscoveryCandidate>[candidate];
    final scanning = DeviceDiscovering(input);
    final selection = DeviceCandidateSelectionRequired(input);

    input.clear();
    expect(scanning.candidates, [candidate]);
    expect(selection.candidates, [candidate]);
    expect(() => scanning.candidates.clear(), throwsUnsupportedError);
    expect(() => selection.candidates.add(candidate), throwsUnsupportedError);
  });

  test(
    'device.connection-coordinator.discovery-completed-without-candidates-publishes-completion',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      await _flush();
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceDiscovering>(),
      );
      await discovery.close();
      await _flush();

      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceDiscoveryCompleted>().having(
          (state) => state.reason,
          'reason',
          DeviceDiscoveryCompletionReason.noCandidates,
        ),
      );
    },
  );

  test(
    'device.connection-operation-state.forwards-ble-completion-to-business',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      final observed = <DeviceConnectionOperationState>[];
      final subscription = container.listen(
        deviceConnectionOperationStateProvider,
        (_, next) => observed.add(next),
        fireImmediately: true,
      );
      addTearDown(subscription.close);
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      await _flush();
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceDiscovering>(),
      );
      await discovery.close();
      await _flush();
      await _flush();

      expect(observed.first, isA<DeviceConnectionIdle>());
      expect(observed, contains(isA<DeviceDiscovering>()));
      expect(
        observed.last,
        isA<DeviceDiscoveryCompleted>().having(
          (state) => state.reason,
          'reason',
          DeviceDiscoveryCompletionReason.noCandidates,
        ),
      );
    },
  );

  test(
    'device.connection-coordinator.discovery-completed-one-candidate-connects-immediately',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _PendingConnectRegistry(discovery);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'Nearby OMAO', rssi: -40),
      ]);
      await _flush();
      await discovery.close();
      await registry.connectInvoked.future;

      expect(registry.connectCalls, 1);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnecting>().having(
          (state) => state.attempt.displayName,
          'display name',
          'Nearby OMAO',
        ),
      );
    },
  );

  test(
    'device.connection-coordinator.discovery-completed-many-candidates-requires-selection',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'first', name: 'OMAO First', rssi: -50),
        _candidate(id: 'second', name: 'OMAO Second', rssi: -40),
      ]);
      await _flush();
      await discovery.close();
      await _flush();

      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceCandidateSelectionRequired>().having(
          (state) => state.candidates.map((candidate) => candidate.displayName),
          'candidates',
          <String>['OMAO Second', 'OMAO First'],
        ),
      );
    },
  );

  test(
    'device.connection-coordinator.stop-discovery-returns-to-idle',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.firstSubscription;
      await actions.stopDiscovery();

      expect(discovery.stopCalls, greaterThanOrEqualTo(1));
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionIdle>(),
      );
    },
  );

  test(
    'device.connection-coordinator.multiple-candidates.require-selection',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'lower', name: 'OMAO A', rssi: -60),
        _candidate(id: 'higher', name: 'OMAO B', rssi: -40),
      ]);
      await _flush();

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(operation, isA<DeviceCandidateSelectionRequired>());
      final selection = operation as DeviceCandidateSelectionRequired;
      expect(
        selection.candidates.map((candidate) => candidate.displayName),
        <String>['OMAO B', 'OMAO A'],
      );
    },
  );

  test(
    'device.connection-coordinator.product-intent-filters-before-discovery-policy',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container
          .read(deviceConnectionActionsProvider)
          .startDiscovery(productIntent: OmaoProductId.omaoOne);
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(
          id: 'one',
          name: 'OMAO-ONE',
          rssi: -40,
          product: OmaoProductId.omaoOne,
        ),
        _candidate(
          id: 'mio',
          name: 'OMAO-MIO',
          rssi: -30,
          product: OmaoProductId.omaoMio,
        ),
      ]);
      await _flush();

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(operation, isA<DeviceDiscovering>());
      expect(
        (operation as DeviceDiscovering).candidates.map(
          (candidate) => candidate.displayName,
        ),
        <String>['OMAO-ONE'],
      );
    },
  );

  test(
    'device.connection-coordinator.product-intent-selects-only-matching-devices',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container
          .read(deviceConnectionActionsProvider)
          .startDiscovery(productIntent: OmaoProductId.omaoOne);
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(
          id: 'one-a',
          name: 'OMAO-ONE A',
          rssi: -40,
          product: OmaoProductId.omaoOne,
        ),
        _candidate(
          id: 'one-b',
          name: 'OMAO-ONE B',
          rssi: -50,
          product: OmaoProductId.omaoOne,
        ),
        _candidate(
          id: 'mio',
          name: 'OMAO-MIO',
          rssi: -20,
          product: OmaoProductId.omaoMio,
        ),
      ]);
      await _flush();

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(operation, isA<DeviceCandidateSelectionRequired>());
      expect(
        (operation as DeviceCandidateSelectionRequired).candidates.map(
          (candidate) => candidate.displayName,
        ),
        <String>['OMAO-ONE A', 'OMAO-ONE B'],
      );
    },
  );

  test(
    'device.connection-coordinator.product-intent-completes-without-mismatched-device',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _PendingConnectRegistry(discovery);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container
          .read(deviceConnectionActionsProvider)
          .startDiscovery(productIntent: OmaoProductId.omaoOne);
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(
          id: 'mio',
          name: 'OMAO-MIO',
          rssi: -30,
          product: OmaoProductId.omaoMio,
        ),
      ]);
      await _flush();
      await discovery.close();
      await _flush();

      expect(registry.connectCalls, 0);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceDiscoveryCompleted>().having(
          (state) => state.reason,
          'reason',
          DeviceDiscoveryCompletionReason.noCandidates,
        ),
      );
    },
  );

  test(
    'device.connection-policy.single-candidate.schedules-auto-connect',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'OMAO Candidate', rssi: -40),
      ]);
      await _flush();
      final candidate =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single;

      final decision = _policy.evaluateDiscovery(
        DeviceDiscoveryPolicyInput(
          discoverySessionId: candidate.ref.discoverySessionId,
          candidates: <DeviceDiscoveryCandidate>[candidate],
          scanEnded: false,
        ),
      );

      expect(
        decision,
        isA<ScheduleAutoConnect>()
            .having(
              (value) => value.candidate.ref,
              'candidate ref',
              candidate.ref,
            )
            .having(
              (value) => value.delay,
              'delay',
              const Duration(seconds: 2),
            ),
      );
    },
  );

  test(
    'device.connection-policy.multiple-candidates.requires-selection',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'first', name: 'OMAO First', rssi: -50),
        _candidate(id: 'second', name: 'OMAO Second', rssi: -40),
      ]);
      await _flush();
      final candidates =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceCandidateSelectionRequired)
              .candidates;

      expect(
        _policy.evaluateDiscovery(
          DeviceDiscoveryPolicyInput(
            discoverySessionId: candidates.first.ref.discoverySessionId,
            candidates: candidates,
            scanEnded: false,
          ),
        ),
        isA<RequireCandidateSelection>(),
      );
    },
  );

  test(
    'device.connection-coordinator.discovery-error.clears-candidates-and-fails',
    () async {
      final discovery = _RecordingDiscovery();
      final container = _container(discovery);
      addTearDown(() async {
        container.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'OMAO Candidate', rssi: -40),
      ]);
      await _flush();
      final stopsBeforeFailure = discovery.stopCalls;
      discovery.fail(const BleScannerException('scan unavailable'));
      await _flush();

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(
        operation,
        isA<DeviceConnectionFailed>().having(
          (state) => state.reason,
          'reason',
          DeviceConnectionOperationFailure.scanFailed,
        ),
      );
      expect(discovery.stopCalls, greaterThan(stopsBeforeFailure));
      container.read(deviceConnectionActionsProvider).resetOperation();
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionIdle>(),
      );
    },
  );

  test(
    'device.connection-coordinator.connect.consumes-ref-and-hides-it',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _PendingConnectRegistry(discovery);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'Nearby OMAO', rssi: -40),
      ]);
      await _flush();
      final ref =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;

      final connecting = actions.connectCandidate(ref);
      await registry.connectInvoked.future;

      final operation = container.read(deviceConnectionOperationStateProvider);
      expect(
        operation,
        isA<DeviceConnecting>().having(
          (state) => state.attempt.displayName,
          'attempt display name',
          'Nearby OMAO',
        ),
      );
      await actions.connectCandidate(ref);
      expect(registry.connectCalls, 1);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnecting>(),
      );

      registry.completeWithFailure();
      await connecting;
    },
  );

  test(
    'device.connection-coordinator.connect.rejects-unsupported-profile-before-admission',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _ConfirmedConnectionRegistry(
        discovery,
        connection: _connection(profileId: 'unsupported.profile'),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'Unknown OMAO', rssi: -40),
      ]);
      await _flush();
      final ref =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;

      await actions.connectCandidate(ref);

      expect(registry.disconnectRequests, <String>['device']);
      expect(registry.expectedConnectionSessionIds, <int?>[1]);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionFailed>().having(
          (state) => state.reason,
          'reason',
          DeviceConnectionOperationFailure.unsupportedProfile,
        ),
      );
    },
  );

  test(
    'device.connection-coordinator.confirmed-runtime.survives-persistence-failure',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _ConfirmedConnectionRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceBindingRepositoryProvider.overrideWithValue(
            _FailingBindingRepository(),
          ),
          deviceProductHistoryRepositoryProvider.overrideWithValue(
            _FailingProductHistoryRepository(),
          ),
          deviceHistoryRepositoryProvider.overrideWithValue(
            _FailingDeviceHistoryRepository(),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });
      container.read(sessionLifecycleProvider).beginSession('device-user');

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.firstSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'Confirmed OMAO', rssi: -40),
      ]);
      await _flush();
      final candidate =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single;

      await actions.connectCandidate(candidate.ref);
      await _flush();

      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionCompleted>().having(
          (state) => state.logicalDeviceId,
          'logical device id',
          'device',
        ),
      );
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .devicesByLogicalDeviceId['device']
            ?.connectionSessionId,
        1,
      );
    },
  );

  test(
    'device.connection-coordinator.disconnect.confirmed-termination-records-user-disconnected',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final events = <String>[];
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(
            _DisconnectRecordingManager(events),
          ),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final disconnect = container
          .read(deviceConnectionActionsProvider)
          .disconnect('device');
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .devicesByLogicalDeviceId['device']
            ?.connectionState,
        DeviceConnectionState.disconnecting,
      );
      await disconnect;

      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
        1,
      );

      registry.emitConnections(const <BleManagedConnection>[]);
      await _flush();

      final runtime = container.read(deviceRuntimeStoreProvider);
      expect(container.read(deviceRuntimeProvider('device')), isNull);
      expect(
        runtime.lastUnavailableByLogicalDeviceId['device']?.connectionSessionId,
        1,
      );
      expect(
        runtime.lastUnavailableByLogicalDeviceId['device']?.reason,
        DeviceConnectionUnavailableReason.userDisconnected,
      );
    },
  );

  test(
    'device.connection-coordinator.reconnects-after-user-disconnect-with-new-registry-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitTermination(
        const BleConnectionTerminated(
          logicalDeviceId: 'device',
          connectionSessionId: 1,
          reason: BleConnectionTerminationReason.userDisconnected,
        ),
      );
      await _flush();
      expect(container.read(deviceRuntimeProvider('device')), isNull);

      // A new BLE Manager may restart its private transport counter at one,
      // but the Registry must expose a new, strictly greater public session.
      registry.connection = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 2,
      );

      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.secondSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate', name: 'Confirmed OMAO', rssi: -40),
      ]);
      await _flush();
      final candidate =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single;

      await actions.connectCandidate(candidate.ref);
      await _flush();

      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionCompleted>(),
      );
      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
        2,
      );
    },
  );

  test(
    'device.connection-coordinator.recovery-exhausted.terminates-reconnecting-session-once',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();

      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionState,
        DeviceConnectionState.reconnecting,
      );
      registry.emitConnections(const <BleManagedConnection>[]);
      await _flush();

      final runtime = container.read(deviceRuntimeStoreProvider);
      expect(container.read(deviceRuntimeProvider('device')), isNull);
      expect(
        runtime.lastUnavailableByLogicalDeviceId['device']?.reason,
        DeviceConnectionUnavailableReason.recoveryExhausted,
      );
    },
  );

  test(
    'device.connection-coordinator.maps-registry-terminal-reason-exactly',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitTermination(
        const BleConnectionTerminated(
          logicalDeviceId: 'device',
          connectionSessionId: 1,
          reason: BleConnectionTerminationReason.transportFailed,
        ),
      );
      await _flush();

      expect(container.read(deviceRuntimeProvider('device')), isNull);
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .lastUnavailableByLogicalDeviceId['device']
            ?.reason,
        DeviceConnectionUnavailableReason.transportFailed,
      );
    },
  );

  test('device.runtime.projects-ble-lifecycle', () async {
    final discovery = _RecordingDiscovery();
    final registry = _StreamingConfirmedRegistry(
      discovery,
      connection: _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
      ),
    );
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
        ..._persistenceOverrides(),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
      await discovery.dispose();
    });

    await _connectConfirmed(container, discovery);
    registry.emitConnections(<BleManagedConnection>[
      registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      ),
    ]);
    await _flush();

    final reconnecting = container.read(deviceRuntimeProvider('device'));
    expect(reconnecting?.connectionState, DeviceConnectionState.reconnecting);
    expect(reconnecting?.isOutputAvailable, isFalse);

    registry.emitTermination(
      const BleConnectionTerminated(
        logicalDeviceId: 'device',
        connectionSessionId: 1,
        reason: BleConnectionTerminationReason.linkLost,
      ),
    );
    await _flush();

    expect(container.read(deviceRuntimeProvider('device')), isNull);
    expect(
      container
          .read(deviceRuntimeStoreProvider)
          .lastUnavailableByLogicalDeviceId['device']
          ?.reason,
      DeviceConnectionUnavailableReason.linkLost,
    );
  });

  test('device.telemetry.session.replacement-purges-older-sessions', () async {
    final discovery = _RecordingDiscovery();
    final registry = _StreamingConfirmedRegistry(
      discovery,
      connection: _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 4,
      ),
    );
    final container = ProviderContainer(
      overrides: <Override>[
        bleConnectionRegistryProvider.overrideWithValue(registry),
        ..._persistenceOverrides(),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await registry.dispose();
      await discovery.dispose();
    });

    await _connectConfirmed(container, discovery);
    registry.emitTelemetry(
      connectionSessionId: 4,
      sourceRevision: 1,
      deviceInfoDelta: const {'batteryLevel': 41},
    );
    await _flush();
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('device', 4),
      isNotNull,
    );

    final reconnecting = registry.connection.copyWith(
      state: BleConnectionState.reconnecting,
      isOutputAvailable: false,
    );
    registry.emitConnections(<BleManagedConnection>[reconnecting]);
    await _flush();
    final replacement = _connection(
      profileId: OmaoOneBleProfileConfiguration.profileId,
      sessionId: 5,
    );
    registry.connection = replacement;
    registry.emitConnections(<BleManagedConnection>[reconnecting, replacement]);
    await _flush();

    expect(
      container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
      5,
    );
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('device', 4),
      isNull,
    );
    expect(registry.acknowledgedRevisions, <int>[1]);

    registry.emitTelemetry(
      connectionSessionId: 4,
      sourceRevision: 2,
      deviceInfoDelta: const {'batteryLevel': 99},
    );
    await _flush();
    expect(registry.acknowledgedRevisions, <int>[1]);
    expect(
      container.read(deviceTelemetryStoreProvider).factsOf('device', 4),
      isNull,
    );
  });

  test(
    'device.telemetry.delivery-lease-preserves-scope-and-source-revision',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 7,
        deviceInfoDelta: const {'batteryLevel': 50, 'remainingTime': 12},
      );
      await _flush();

      final facts =
          container.read(deviceTelemetryStoreProvider).factsOf('device', 1)!;
      expect((facts.batteryLevel as DeviceTelemetryAvailable<int>).value, 50);
      expect(
        (facts.remainingTimeMinutes as DeviceTelemetryAvailable<int>).value,
        12,
      );
      expect(registry.acknowledgedRevisions, <int>[7]);

      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 9,
        deviceInfoDelta: const {'batteryLevel': 90},
      );
      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 8,
        deviceInfoDelta: const {'batteryLevel': 20},
      );
      await _flush();
      expect(registry.acknowledgedRevisions, <int>[7, 9, 8]);
      expect(
        (container
                    .read(deviceTelemetryStoreProvider)
                    .factsOf('device', 1)!
                    .batteryLevel
                as DeviceTelemetryAvailable<int>)
            .value,
        90,
      );

      registry.emitTelemetry(
        connectionSessionId: 1,
        deltaConnectionSessionId: 99,
        sourceRevision: 10,
        deviceInfoDelta: const {'batteryLevel': 10},
      );
      await _flush();
      expect(registry.acknowledgedRevisions, <int>[7, 9, 8]);
      expect(
        container.read(deviceTelemetryStoreProvider).factsOf('device', 99),
        isNull,
      );

      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 8,
        scope: Object(),
        deviceInfoDelta: const {'batteryLevel': 80},
      );
      await _flush();
      expect(registry.acknowledgedRevisions, <int>[7, 9, 8]);
      expect(
        (container
                    .read(deviceTelemetryStoreProvider)
                    .factsOf('device', 1)!
                    .batteryLevel
                as DeviceTelemetryAvailable<int>)
            .value,
        90,
      );
    },
  );

  test(
    'device.telemetry.runtime-scope-disposal-revokes-delivery-and-rejects-late-deltas',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 1,
        deviceInfoDelta: const {'batteryLevel': 40},
      );
      await _flush();
      final oldScope = registry.currentTelemetryScope!;
      expect(registry.acknowledgedRevisions, <int>[1]);

      container.dispose();
      await _flush();

      expect(registry.revokedTelemetryLeases, hasLength(1));
      expect(registry.terminatedTelemetryScopes, <Object>[oldScope]);
      expect(registry.expectedConnectionSessionIds, contains(1));

      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 2,
        scope: oldScope,
        deviceInfoDelta: const {'batteryLevel': 80},
      );
      await _flush();
      expect(registry.acknowledgedRevisions, <int>[1]);
    },
  );

  test(
    'device.telemetry.registry-handoff-preserves-scope-and-revision',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 7,
        deviceInfoDelta: const {'batteryLevel': 50},
      );
      await _flush();
      final coordinator = container.read(
        deviceConnectionCoordinatorProvider.notifier,
      );
      final oldLease = registry._telemetryLeases['device#1']!;

      final handoff = await coordinator.prepareTelemetryHandoff();
      expect(registry.transferredTelemetryLeases, <BleTelemetryDeliveryLease>[
        oldLease,
      ]);
      expect(
        registry.isCurrentTelemetryDeliveryLease(
          scope: registry.currentTelemetryScope!,
          lease: oldLease,
        ),
        isFalse,
      );

      container.invalidate(deviceConnectionCoordinatorProvider);
      final replacementCoordinator = container.read(
        deviceConnectionCoordinatorProvider.notifier,
      );
      replacementCoordinator.adoptTelemetryHandoff(handoff);
      registry.emitTelemetry(
        connectionSessionId: 1,
        sourceRevision: 8,
        deviceInfoDelta: const {'remainingTime': 12},
      );
      await _flush();

      final facts =
          container.read(deviceTelemetryStoreProvider).factsOf('device', 1)!;
      expect((facts.batteryLevel as DeviceTelemetryAvailable<int>).value, 50);
      expect(
        (facts.remainingTimeMinutes as DeviceTelemetryAvailable<int>).value,
        12,
      );
      expect(registry.acknowledgedRevisions, <int>[7, 8]);
    },
  );

  test(
    'device.connection-coordinator.connection-stream-error-safely-terminates-accepted-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.emitConnectionsError(StateError('contract violation'));
      await _flush();

      expect(container.read(deviceRuntimeProvider('device')), isNull);
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .lastUnavailableByLogicalDeviceId['device']
            ?.reason,
        DeviceConnectionUnavailableReason.unknown,
      );
      expect(registry.expectedConnectionSessionIds, contains(1));
    },
  );

  test(
    'device.connection-coordinator.product-conflict-fences-output-before-catalog-publish',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final events = <String>[];
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(
            _ConflictFenceRecordingManager(events),
          ),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      container.listen<DeviceRuntimeState>(deviceRuntimeStoreProvider, (
        _,
        next,
      ) {
        final device = next.entriesByLogicalDeviceId['device']?.snapshot;
        if (next.entriesByLogicalDeviceId.length == 2 &&
            device?.connectionState == DeviceConnectionState.reconnecting) {
          events.add('catalog:conflict');
        }
        if (next.entriesByLogicalDeviceId.length == 1 &&
            next.entriesByLogicalDeviceId.containsKey('other')) {
          events.add('catalog:clear');
        }
      });
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState.entries(
              entriesByLogicalDeviceId: <String, DeviceRuntimeEntry>{
                'device': const DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'device',
                    connectionSessionId: 1,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'Device',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
                'other': const DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'other',
                    connectionSessionId: 2,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'Other device',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
              },
            ),
          );

      registry.emitConnections(<BleManagedConnection>[
        registry.connection.copyWith(
          state: BleConnectionState.reconnecting,
          isOutputAvailable: false,
        ),
      ]);
      await _flush();

      final fenceIndex = events.indexWhere(
        (event) => event.startsWith('fence:true:'),
      );
      expect(fenceIndex, isNonNegative);
      expect(events.indexOf('catalog:conflict'), greaterThan(fenceIndex));
      expect(events[fenceIndex], contains('device#1'));
      expect(events[fenceIndex], contains('other#2'));

      registry.emitConnections(const <BleManagedConnection>[]);
      await _flush();

      final releaseIndex = events.indexWhere(
        (event) => event.startsWith('fence:false:'),
      );
      expect(releaseIndex, greaterThan(events.indexOf('catalog:clear')));
      expect(events[releaseIndex], contains('device#1'));
      expect(events[releaseIndex], contains('other#2'));
    },
  );

  test(
    'device.connection-coordinator.confirmed-conflict-fences-output-and-disconnects-exact-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 5,
        ),
      );
      final events = <String>[];
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(
            _DisconnectRecordingManager(events),
          ),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.connection = _connection(
        profileId: OmaoMioBleProfileConfiguration.profileId,
        sessionId: 5,
      );

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.secondSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate-2', name: 'Conflicting OMAO', rssi: -40),
      ]);
      await _flush();
      final ref =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;
      await container
          .read(deviceConnectionActionsProvider)
          .connectCandidate(ref);
      await _flush();

      final runtime = container.read(deviceRuntimeStoreProvider);
      expect(
        runtime.devicesByLogicalDeviceId['device']?.product,
        OmaoProductId.omaoOne,
      );
      expect(events, contains('terminate:device#5'));
      expect(registry.expectedConnectionSessionIds, contains(5));
    },
  );

  test(
    'device.connection-coordinator.confirmed-telemetry-conflict-fences-output-and-disconnects-exact-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 5,
        ),
      );
      final events = <String>[];
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(
            _DisconnectRecordingManager(events),
          ),
          deviceProfileFactCatalogProvider.overrideWithValue(
            const _TelemetryConflictFactCatalog(),
          ),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.connection = _connection(
        profileId: _TelemetryConflictFactCatalog.conflictingProfileId,
        sessionId: 5,
      );

      await container.read(deviceConnectionActionsProvider).startDiscovery();
      await discovery.secondSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate-2', name: 'Changed telemetry', rssi: -40),
      ]);
      await _flush();
      final ref =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;
      await container
          .read(deviceConnectionActionsProvider)
          .connectCandidate(ref);
      await _flush();

      final support = container
          .read(deviceRuntimeStoreProvider)
          .telemetrySupportOf('device');
      expect(support?.batteryLevel, isTrue);
      expect(support?.remainingTime, isTrue);
      expect(events, contains('terminate:device#5'));
      expect(registry.expectedConnectionSessionIds, contains(5));
    },
  );

  test(
    'device.connection-coordinator.recovery-replacement-keeps-new-session-after-late-old-disconnect',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();
      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();
      registry.emitConnections(<BleManagedConnection>[replacement]);
      await _flush();

      final runtime = container.read(deviceRuntimeProvider('device'));
      expect(runtime?.connectionSessionId, 5);
      expect(runtime?.connectionState, DeviceConnectionState.ready);
    },
  );

  test(
    'device.connection-coordinator.recovery-admission-rechecks-current-registry-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      late final _MutatingFactCatalog catalog;
      catalog = _MutatingFactCatalog(() {
        registry.connection = registry.connection.copyWith(
          connectionSessionId: 4,
          state: BleConnectionState.reconnecting,
          isOutputAvailable: false,
        );
      });
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceProfileFactCatalogProvider.overrideWithValue(catalog),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();

      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      catalog.mutateOnNextResolve = true;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();

      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
        4,
      );
      expect(registry.expectedConnectionSessionIds, contains(5));
      expect(
        container.read(deviceTelemetryStoreProvider).factsOf('device', 5),
        isNull,
      );
    },
  );

  test(
    'device.connection-coordinator.recovery-admission-rechecks-old-session-state',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      late final ProviderContainer container;
      late final _MutatingFactCatalog catalog;
      catalog = _MutatingFactCatalog(() {
        const reducer = DeviceRuntimeReducer();
        final store = container.read(deviceRuntimeStoreProvider.notifier);
        store.replace(
          reducer.reduce(
            current: store.state,
            event: const RuntimeConnectionStateUpdated(
              logicalDeviceId: 'device',
              connectionSessionId: 4,
              connectionState: DeviceConnectionState.disconnecting,
              displayName: 'Unknown OMAO',
              isOutputAvailable: false,
            ),
            now: Duration.zero,
          ),
        );
      });
      container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceProfileFactCatalogProvider.overrideWithValue(catalog),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();

      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      catalog.mutateOnNextResolve = true;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();

      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
        4,
      );
      expect(registry.expectedConnectionSessionIds, contains(5));
    },
  );

  test(
    'device.connection-coordinator.recovery-admission-rechecks-removed-accepted-session',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      late final _MutatingFactCatalog catalog;
      catalog = _MutatingFactCatalog(() {
        registry.emitTermination(
          const BleConnectionTerminated(
            logicalDeviceId: 'device',
            connectionSessionId: 4,
            reason: BleConnectionTerminationReason.linkLost,
          ),
        );
      });
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceProfileFactCatalogProvider.overrideWithValue(catalog),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();

      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      catalog.mutateOnNextResolve = true;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();

      expect(container.read(deviceRuntimeProvider('device')), isNull);
      expect(registry.expectedConnectionSessionIds, contains(5));
      expect(
        container.read(deviceTelemetryStoreProvider).factsOf('device', 5),
        isNull,
      );
    },
  );

  test(
    'device.connection-coordinator.admission-rejects-second-product-device',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          logicalDeviceId: 'one',
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      registry.connection = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        logicalDeviceId: 'another-one',
        sessionId: 2,
      );
      final actions = container.read(deviceConnectionActionsProvider);
      await actions.startDiscovery();
      await discovery.secondSubscription;
      discovery.emit(<BleDiscoveredDevice>[
        _candidate(id: 'candidate-2', name: 'Second OMAO', rssi: -40),
      ]);
      await _flush();
      final ref =
          (container.read(deviceConnectionOperationStateProvider)
                  as DeviceDiscovering)
              .candidates
              .single
              .ref;
      await actions.connectCandidate(ref);
      await _flush();

      expect(
        container.read(deviceRuntimeProvider('one'))?.connectionSessionId,
        1,
      );
      expect(container.read(deviceRuntimeProvider('another-one')), isNull);
      expect(registry.expectedConnectionSessionIds, contains(2));
    },
  );

  test(
    'device.connection-coordinator.recovery-admission-preserves-initial-product-intent',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(
        container,
        discovery,
        productIntent: OmaoProductId.omaoOne,
      );
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .admissionProductIntentOf('device'),
        OmaoProductId.omaoOne,
      );
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();
      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();

      final entry =
          container
              .read(deviceRuntimeStoreProvider)
              .entriesByLogicalDeviceId['device']!;
      expect(entry.snapshot.connectionSessionId, 5);
      expect(entry.admissionProductIntent, OmaoProductId.omaoOne);
    },
  );

  test(
    'device.connection-coordinator.recovery-replacement-requires-current-reconnecting',
    () async {
      for (final state in <BleConnectionState>[
        BleConnectionState.ready,
        BleConnectionState.disconnecting,
      ]) {
        final discovery = _RecordingDiscovery();
        final registry = _StreamingConfirmedRegistry(
          discovery,
          connection: _connection(
            profileId: OmaoOneBleProfileConfiguration.profileId,
            sessionId: 4,
          ),
        );
        final container = ProviderContainer(
          overrides: <Override>[
            bleConnectionRegistryProvider.overrideWithValue(registry),
            ..._persistenceOverrides(),
          ],
        );
        try {
          await _connectConfirmed(container, discovery);
          if (state != BleConnectionState.ready) {
            registry.emitConnections(<BleManagedConnection>[
              registry.connection.copyWith(
                state: state,
                isOutputAvailable: false,
              ),
            ]);
            await _flush();
          }
          final replacement = _connection(
            profileId: OmaoOneBleProfileConfiguration.profileId,
            sessionId: 5,
          );
          registry.connection = replacement;
          registry.emitConnections(<BleManagedConnection>[
            registry.connection.copyWith(
              connectionSessionId: 4,
              state: state,
              isOutputAvailable: state == BleConnectionState.ready,
            ),
            replacement,
          ]);
          await _flush();

          expect(
            container
                .read(deviceRuntimeProvider('device'))
                ?.connectionSessionId,
            4,
          );
          expect(registry.expectedConnectionSessionIds, contains(5));
        } finally {
          container.dispose();
          await registry.dispose();
          await discovery.dispose();
        }
      }
    },
  );

  test(
    'device.connection-coordinator.confirmed-emitted-only-by-admission-commit',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final admitted = container.read(deviceRuntimeProvider('device'));
      expect(registry.telemetryActivationCalls, 1);

      registry.emitConnections(<BleManagedConnection>[registry.connection]);
      registry.emitConnections(<BleManagedConnection>[registry.connection]);
      await _flush();

      expect(container.read(deviceRuntimeProvider('device')), admitted);
      expect(registry.telemetryActivationCalls, 1);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionCompleted>(),
      );
    },
  );

  test(
    'device.connection-coordinator.recovery-admission-is-independent-from-discovery-operation',
    () async {
      final discovery = _RecordingDiscovery();
      final registry = _StreamingConfirmedRegistry(
        discovery,
        connection: _connection(
          profileId: OmaoOneBleProfileConfiguration.profileId,
          sessionId: 4,
        ),
      );
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          ..._persistenceOverrides(),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
        await discovery.dispose();
      });

      await _connectConfirmed(container, discovery);
      final discoveryCalls = discovery.subscribeCalls;
      final reconnecting = registry.connection.copyWith(
        state: BleConnectionState.reconnecting,
        isOutputAvailable: false,
      );
      registry.emitConnections(<BleManagedConnection>[reconnecting]);
      await _flush();
      final replacement = _connection(
        profileId: OmaoOneBleProfileConfiguration.profileId,
        sessionId: 5,
      );
      registry.connection = replacement;
      registry.emitConnections(<BleManagedConnection>[
        reconnecting,
        replacement,
      ]);
      await _flush();

      expect(
        container.read(deviceRuntimeProvider('device'))?.connectionSessionId,
        5,
      );
      expect(discovery.subscribeCalls, discoveryCalls);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionCompleted>(),
      );
    },
  );

  test(
    'device.connection-coordinator.disconnect.terminates-exact-session-first',
    () async {
      final events = <String>[];
      final registry = _DisconnectRecordingRegistry(events);
      final manager = _DisconnectRecordingManager(events);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(manager),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      container
          .read(deviceRuntimeStoreProvider.notifier)
          .replace(
            DeviceRuntimeState.entries(
              entriesByLogicalDeviceId: <String, DeviceRuntimeEntry>{
                'device': const DeviceRuntimeEntry(
                  snapshot: DeviceRuntimeSnapshot(
                    logicalDeviceId: 'device',
                    connectionSessionId: 7,
                    connectionState: DeviceConnectionState.ready,
                    displayName: 'Device',
                    isOutputAvailable: true,
                    product: OmaoProductId.omaoOne,
                  ),
                  telemetrySupport: null,
                  admissionProductIntent: null,
                ),
              },
            ),
          );

      final disconnect = container
          .read(deviceConnectionActionsProvider)
          .disconnect('device');

      final disconnecting =
          container
              .read(deviceRuntimeStoreProvider)
              .devicesByLogicalDeviceId['device'];
      expect(
        disconnecting?.connectionState,
        DeviceConnectionState.disconnecting,
      );
      expect(disconnecting?.isOutputAvailable, isFalse);
      await disconnect;

      expect(events, <String>['terminate:device#7', 'disconnect:device']);
      expect(registry.expectedConnectionSessionIds, <int?>[7]);
      expect(registry.disconnectReasons, <BleDisconnectReason>[
        BleDisconnectReason.userDisconnect,
      ]);
      expect(
        container.read(deviceConnectionOperationStateProvider),
        isA<DeviceConnectionIdle>(),
      );
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .devicesByLogicalDeviceId
            .containsKey('device'),
        isTrue,
      );
    },
  );

  test(
    'device.connection-coordinator.disconnect.nonblocking-termination-continues-registry',
    () async {
      for (final result in <DeviceOutputStopOutcome>[
        const DeviceOutputStopped(),
        const DeviceOutputAlreadyInactive(),
      ]) {
        final events = <String>[];
        final registry = _DisconnectRecordingRegistry(events);
        final manager = _DisconnectRecordingManager(events, result: result);
        final container = ProviderContainer(
          overrides: <Override>[
            bleConnectionRegistryProvider.overrideWithValue(registry),
            deviceControlManagerProvider.overrideWithValue(manager),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await registry.dispose();
        });
        _setRuntimeDevice(container);

        await container
            .read(deviceConnectionActionsProvider)
            .disconnect('device');

        expect(events, <String>['terminate:device#7', 'disconnect:device']);
      }
    },
  );

  test(
    'device.connection-coordinator.disconnect.registry-failure-keeps-runtime',
    () async {
      final events = <String>[];
      final registry = _DisconnectRecordingRegistry(
        events,
        disconnectError: StateError('disconnect rejected'),
      );
      final manager = _DisconnectRecordingManager(events);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(manager),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });
      _setRuntimeDevice(container);

      await expectLater(
        container.read(deviceConnectionActionsProvider).disconnect('device'),
        throwsA(isA<StateError>()),
      );

      expect(events, <String>['terminate:device#7', 'disconnect:device']);
      expect(
        container
            .read(deviceRuntimeStoreProvider)
            .devicesByLogicalDeviceId
            .containsKey('device'),
        isTrue,
      );
      final restored =
          container
              .read(deviceRuntimeStoreProvider)
              .devicesByLogicalDeviceId['device'];
      expect(restored?.connectionState, DeviceConnectionState.ready);
      expect(restored?.isOutputAvailable, isTrue);
    },
  );

  test(
    'device.connection-coordinator.disconnect.missing-runtime-completes-without-side-effects',
    () async {
      final events = <String>[];
      final registry = _DisconnectRecordingRegistry(events);
      final manager = _DisconnectRecordingManager(events);
      final container = ProviderContainer(
        overrides: <Override>[
          bleConnectionRegistryProvider.overrideWithValue(registry),
          deviceControlManagerProvider.overrideWithValue(manager),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await registry.dispose();
      });

      await container.read(deviceConnectionActionsProvider).disconnect('gone');

      expect(events, isEmpty);
    },
  );
}

const _policy = DeviceConnectionPolicy(
  maxActiveConnectionsByProduct: <OmaoProductId, int>{
    OmaoProductId.omaoOne: 1,
    OmaoProductId.omaoMio: 1,
  },
);

ProviderContainer _container(_RecordingDiscovery discovery) =>
    ProviderContainer(
      overrides: <Override>[
        bleDeviceDiscoveryProvider.overrideWithValue(discovery),
        bleRegistryManagerFactoryProvider.overrideWithValue(_unusedManager),
      ],
    );

List<Override> _persistenceOverrides() => <Override>[
  deviceBindingRepositoryProvider.overrideWithValue(
    _FailingBindingRepository(),
  ),
  deviceProductHistoryRepositoryProvider.overrideWithValue(
    _FailingProductHistoryRepository(),
  ),
  deviceHistoryRepositoryProvider.overrideWithValue(
    _FailingDeviceHistoryRepository(),
  ),
];

BleDiscoveredDevice _candidate({
  required String id,
  required String name,
  required int rssi,
  OmaoProductId? product,
}) => BleDiscoveredDevice(
  device: BleDevice(id: id, name: name, rssi: rssi),
  advertisement: BleScanAdvertisement(deviceId: id, name: name, rssi: rssi),
  candidateProfiles: const [],
  candidateProducts:
      product == null ? const <OmaoProductId>{} : <OmaoProductId>{product},
);

Never _unusedManager() => throw UnimplementedError();

Future<void> _flush() => Future<void>.delayed(Duration.zero);

Future<void> _connectConfirmed(
  ProviderContainer container,
  _RecordingDiscovery discovery, {
  OmaoProductId? productIntent,
}) async {
  container.read(sessionLifecycleProvider).beginSession('device-user');
  final actions = container.read(deviceConnectionActionsProvider);
  await actions.startDiscovery(productIntent: productIntent);
  await discovery.firstSubscription;
  discovery.emit(<BleDiscoveredDevice>[
    _candidate(
      id: 'candidate',
      name: 'Confirmed OMAO',
      rssi: -40,
      product: productIntent,
    ),
  ]);
  await _flush();
  final ref =
      (container.read(deviceConnectionOperationStateProvider)
              as DeviceDiscovering)
          .candidates
          .single
          .ref;
  await actions.connectCandidate(ref);
  await _flush();
}

void _setRuntimeDevice(ProviderContainer container) {
  container
      .read(deviceRuntimeStoreProvider.notifier)
      .replace(
        DeviceRuntimeState.entries(
          entriesByLogicalDeviceId: <String, DeviceRuntimeEntry>{
            'device': const DeviceRuntimeEntry(
              snapshot: DeviceRuntimeSnapshot(
                logicalDeviceId: 'device',
                connectionSessionId: 7,
                connectionState: DeviceConnectionState.ready,
                displayName: 'Device',
                isOutputAvailable: true,
                product: OmaoProductId.omaoOne,
              ),
              telemetrySupport: null,
              admissionProductIntent: null,
            ),
          },
        ),
      );
}

class _RecordingDiscovery implements BleDeviceDiscovery {
  final StreamController<List<BleDiscoveredDevice>> _events =
      StreamController<List<BleDiscoveredDevice>>.broadcast();
  final Completer<void> _firstSubscription = Completer<void>();
  final Completer<void> _secondSubscription = Completer<void>();
  var _subscriptions = 0;
  var stopCalls = 0;

  int get subscribeCalls => _subscriptions;
  Future<void> get firstSubscription => _firstSubscription.future;
  Future<void> get secondSubscription => _secondSubscription.future;

  @override
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request) async* {
    _subscriptions++;
    if (!_firstSubscription.isCompleted) _firstSubscription.complete();
    if (_subscriptions >= 2 && !_secondSubscription.isCompleted) {
      _secondSubscription.complete();
    }
    yield* _events.stream;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  void emit(List<BleDiscoveredDevice> candidates) => _events.add(candidates);

  void fail(Object error) => _events.addError(error);

  Future<void> close() => _events.close();

  Future<void> dispose() => _events.close();
}

class _PendingConnectRegistry extends BleConnectionRegistry {
  _PendingConnectRegistry(BleDeviceDiscovery discovery)
    : super(
        discoveryService: discovery,
        managerFactory: _unusedManager,
        identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
      );

  final connectInvoked = Completer<void>();
  final _result = Completer<BleConnectionResult>();
  var connectCalls = 0;

  @override
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) {
    connectCalls++;
    if (!connectInvoked.isCompleted) connectInvoked.complete();
    return _result.future;
  }

  void completeWithFailure() {
    _result.complete(
      const BleConnectionFailed(
        candidate: BleDeviceCandidate(
          device: BleDevice(id: 'candidate', name: 'Nearby OMAO', rssi: -40),
        ),
        reason: BleConnectionFailureReason.linkFailed,
      ),
    );
  }
}

class _ConfirmedConnectionRegistry extends BleConnectionRegistry {
  _ConfirmedConnectionRegistry(
    BleDeviceDiscovery discovery, {
    required this.connection,
  }) : super(
         discoveryService: discovery,
         managerFactory: _unusedManager,
         identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
       );

  final BleManagedConnection connection;
  final List<String> disconnectRequests = <String>[];
  final List<int?> expectedConnectionSessionIds = <int?>[];
  final Map<String, BleTelemetryDeliveryLease> _telemetryLeases = {};

  @override
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) => Future<BleConnectionResult>.value(
    BleConnectionSucceeded(
      candidate: candidate,
      device: candidate.device,
      sessionId: connection.connectionSessionId,
      logicalDeviceId: connection.logicalDeviceId,
    ),
  );

  @override
  BleManagedConnection? connectionOf(String logicalDeviceId) =>
      logicalDeviceId == connection.logicalDeviceId ? connection : null;

  @override
  BleTelemetryActivation activateTelemetryDelivery({
    required Object scope,
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    if (!identical(scope, currentTelemetryScope) ||
        logicalDeviceId != connection.logicalDeviceId ||
        connectionSessionId != connection.connectionSessionId) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.sessionUnavailable,
      );
    }
    return BleTelemetryActivated(
      _telemetryLeases.putIfAbsent(
        '$logicalDeviceId#$connectionSessionId',
        () => BleTelemetryDeliveryLease.testing(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: connectionSessionId,
        ),
      ),
    );
  }

  @override
  Stream<BleScopedTelemetryDelta> openTelemetrySubscription({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) => const Stream<BleScopedTelemetryDelta>.empty();

  @override
  bool isCurrentTelemetryDeliveryLease({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) =>
      identical(scope, currentTelemetryScope) &&
      identical(
        _telemetryLeases['${lease.logicalDeviceId}#${lease.connectionSessionId}'],
        lease,
      );

  @override
  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
    int? expectedConnectionSessionId,
  }) async {
    disconnectRequests.add(logicalDeviceId);
    expectedConnectionSessionIds.add(expectedConnectionSessionId);
  }
}

class _StreamingConfirmedRegistry extends BleConnectionRegistry {
  _StreamingConfirmedRegistry(
    BleDeviceDiscovery discovery, {
    required this.connection,
  }) : super(
         discoveryService: discovery,
         managerFactory: _unusedManager,
         identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
       );

  final StreamController<List<BleManagedConnection>> _connections =
      StreamController<List<BleManagedConnection>>.broadcast();
  final StreamController<BleConnectionTerminated> _terminations =
      StreamController<BleConnectionTerminated>.broadcast(sync: true);
  final List<int?> expectedConnectionSessionIds = <int?>[];
  final Map<String, BleTelemetryDeliveryLease> _telemetryLeases = {};
  final Map<String, StreamController<BleScopedTelemetryDelta>>
  _telemetryStreams = {};
  final List<int> acknowledgedRevisions = <int>[];
  final List<BleTelemetryDeliveryLease> revokedTelemetryLeases =
      <BleTelemetryDeliveryLease>[];
  final List<BleTelemetryDeliveryLease> transferredTelemetryLeases =
      <BleTelemetryDeliveryLease>[];
  final List<Object> terminatedTelemetryScopes = <Object>[];
  var telemetryActivationCalls = 0;
  BleManagedConnection connection;

  @override
  Stream<List<BleManagedConnection>> watchConnections() async* {
    yield <BleManagedConnection>[connection];
    yield* _connections.stream;
  }

  @override
  Stream<BleConnectionTerminated> get connectionTerminations =>
      _terminations.stream;

  @override
  List<BleManagedConnection> get connectionsSnapshot => <BleManagedConnection>[
    connection,
  ];

  @override
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) => Future<BleConnectionResult>.value(
    BleConnectionSucceeded(
      candidate: candidate,
      device: candidate.device,
      sessionId: connection.connectionSessionId,
      logicalDeviceId: connection.logicalDeviceId,
    ),
  );

  @override
  BleManagedConnection? connectionOf(String logicalDeviceId) =>
      logicalDeviceId == connection.logicalDeviceId ? connection : null;

  @override
  BleTelemetryActivation activateTelemetryDelivery({
    required Object scope,
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    telemetryActivationCalls++;
    if (!identical(scope, currentTelemetryScope) ||
        logicalDeviceId != connection.logicalDeviceId ||
        connectionSessionId != connection.connectionSessionId) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.sessionUnavailable,
      );
    }
    return BleTelemetryActivated(
      _telemetryLeases.putIfAbsent(
        '$logicalDeviceId#$connectionSessionId',
        () => BleTelemetryDeliveryLease.testing(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: connectionSessionId,
        ),
      ),
    );
  }

  @override
  Stream<BleScopedTelemetryDelta> openTelemetrySubscription({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) {
    if (!isCurrentTelemetryDeliveryLease(scope: scope, lease: lease)) {
      return const Stream<BleScopedTelemetryDelta>.empty();
    }
    return _telemetryStreams
        .putIfAbsent(
          '${lease.logicalDeviceId}#${lease.connectionSessionId}',
          () => StreamController<BleScopedTelemetryDelta>.broadcast(),
        )
        .stream;
  }

  @override
  bool isCurrentTelemetryDeliveryLease({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) =>
      identical(scope, currentTelemetryScope) &&
      identical(
        _telemetryLeases['${lease.logicalDeviceId}#${lease.connectionSessionId}'],
        lease,
      );

  @override
  void acknowledgeTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
    required int sourceRevision,
  }) {
    if (isCurrentTelemetryDeliveryLease(scope: scope, lease: lease)) {
      acknowledgedRevisions.add(sourceRevision);
    }
  }

  @override
  BleTelemetryActivation transferTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease from,
  }) {
    if (!isCurrentTelemetryDeliveryLease(scope: scope, lease: from)) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.sessionUnavailable,
      );
    }
    final next = BleTelemetryDeliveryLease.testing(
      logicalDeviceId: from.logicalDeviceId,
      connectionSessionId: from.connectionSessionId,
    );
    _telemetryLeases['${from.logicalDeviceId}#${from.connectionSessionId}'] =
        next;
    transferredTelemetryLeases.add(from);
    return BleTelemetryActivated(next);
  }

  @override
  bool revokeTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) {
    if (!isCurrentTelemetryDeliveryLease(scope: scope, lease: lease)) {
      return false;
    }
    revokedTelemetryLeases.add(lease);
    _telemetryLeases.remove(
      '${lease.logicalDeviceId}#${lease.connectionSessionId}',
    );
    return true;
  }

  @override
  void terminateTelemetryDeliveryScope(Object scope) {
    if (!identical(scope, currentTelemetryScope)) return;
    terminatedTelemetryScopes.add(scope);
    super.terminateTelemetryDeliveryScope(scope);
  }

  void emitTelemetry({
    required int connectionSessionId,
    int? deltaConnectionSessionId,
    required int sourceRevision,
    required Map<String, Object?> deviceInfoDelta,
    Object? scope,
  }) {
    final key = '${connection.logicalDeviceId}#$connectionSessionId';
    _telemetryStreams[key]?.add(
      BleScopedTelemetryDelta(
        scope: scope ?? currentTelemetryScope!,
        delta: BleTelemetryDelta(
          logicalDeviceId: connection.logicalDeviceId,
          connectionSessionId: deltaConnectionSessionId ?? connectionSessionId,
          sourceRevision: sourceRevision,
          deviceInfoDelta: deviceInfoDelta,
        ),
      ),
    );
  }

  @override
  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
    int? expectedConnectionSessionId,
  }) async {
    expectedConnectionSessionIds.add(expectedConnectionSessionId);
  }

  void emitConnections(List<BleManagedConnection> connections) =>
      _connections.add(connections);

  void emitConnectionsError(Object error) => _connections.addError(error);

  void emitTermination(BleConnectionTerminated terminal) =>
      _terminations.add(terminal);

  @override
  Future<void> dispose() async {
    await _connections.close();
    await _terminations.close();
    for (final stream in _telemetryStreams.values) {
      await stream.close();
    }
    await super.dispose();
  }
}

class _TelemetryConflictFactCatalog extends DeviceProfileFactCatalog {
  const _TelemetryConflictFactCatalog();

  static const conflictingProfileId = 'test.omao-one.without-remaining-time';

  @override
  DeviceProfileFacts? resolveConfirmed(String profileId) {
    if (profileId != conflictingProfileId) {
      return super.resolveConfirmed(profileId);
    }
    final baseline =
        super.resolveConfirmed(OmaoOneBleProfileConfiguration.profileId)!;
    return DeviceProfileFacts(
      profileId: conflictingProfileId,
      product: baseline.product,
      capability: baseline.capability,
      telemetrySupport: const DeviceProfileTelemetrySupport(
        batteryLevel: true,
        remainingTime: false,
      ),
    );
  }
}

class _MutatingFactCatalog extends DeviceProfileFactCatalog {
  _MutatingFactCatalog(this._onMutate);

  final void Function() _onMutate;
  var mutateOnNextResolve = false;

  @override
  DeviceProfileFacts? resolveConfirmed(String profileId) {
    final facts = super.resolveConfirmed(profileId);
    if (mutateOnNextResolve) {
      mutateOnNextResolve = false;
      _onMutate();
    }
    return facts;
  }
}

BleManagedConnection _connection({
  required String profileId,
  String logicalDeviceId = 'device',
  int sessionId = 1,
}) => BleManagedConnection(
  logicalDeviceId: logicalDeviceId,
  platformDeviceId: 'platform-device',
  identityType: BleLogicalDeviceIdentityType.platformDeviceId,
  connectionSessionId: sessionId,
  state: BleConnectionState.ready,
  displayName: 'Unknown OMAO',
  isOutputAvailable: true,
  deviceInfo: const <String, dynamic>{},
  serialNumber: 'serial-device',
  connectionRecord: BleConnectionRecordContext(
    profileId: profileId,
    connectionSessionId: sessionId,
    connectedAt: DateTime.utc(2026),
  ),
);

class _DisconnectRecordingManager extends DeviceControlManager {
  _DisconnectRecordingManager(
    this.events, {
    this.result = const DeviceOutputSafetyStopFailed(),
  }) : super(adapterFactory: const _NoopAdapterFactory());

  final List<String> events;
  final DeviceOutputStopOutcome result;

  @override
  Future<DeviceOutputStopOutcome> terminateTarget(
    DeviceSignalControlTarget target,
  ) async {
    events.add('terminate:${target.key}');
    return result;
  }
}

class _ConflictFenceRecordingManager extends DeviceControlManager {
  _ConflictFenceRecordingManager(this.events)
    : super(adapterFactory: const _NoopAdapterFactory());

  final List<String> events;

  @override
  void setProductConflictFence({
    required Iterable<DeviceExactSessionKey> keys,
    required bool active,
  }) {
    events.add('fence:$active:${keys.map((key) => key.value).join(',')}');
  }
}

class _FailingBindingRepository implements DeviceBindingRepository {
  @override
  Future<bool> deleteIfWriteTokenMatches(
    String logicalDeviceId,
    String writeToken,
  ) async => false;

  @override
  Future<List<DeviceBinding>> getActiveBindings() async => const [];

  @override
  Future<DeviceBinding?> getByLogicalDeviceId(String logicalDeviceId) async =>
      null;

  @override
  Future<BindingWriteReceipt> saveResolved(DeviceBinding binding) =>
      Future<BindingWriteReceipt>.error(StateError('binding unavailable'));
}

class _FailingProductHistoryRepository
    implements DeviceProductHistoryRepository {
  @override
  Future<List<DeviceProductHistory>> getConnectedProductHistories() async =>
      const [];

  @override
  Future<void> recordProductConnected({
    required OmaoProductId product,
    required DateTime connectedAt,
    String? deviceId,
    String? deviceName,
  }) => Future<void>.error(StateError('product history unavailable'));
}

class _FailingDeviceHistoryRepository extends DeviceHistoryRepository {
  @override
  Future<List<DeviceHistoryRecord>> fetchMyDevices() async => const [];

  @override
  Future<bool> hasEverConnected() async => false;

  @override
  Future<void> recordConnection({
    required String deviceSn,
    String? logicalDeviceId,
    String? platformDeviceId,
    String? deviceModel,
    String? brand,
  }) => Future<void>.error(StateError('device history unavailable'));
}

class _NoopAdapterFactory implements DeviceLogicalOutputAdapterFactory {
  const _NoopAdapterFactory();

  @override
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target) => null;
}

class _DisconnectRecordingRegistry extends BleConnectionRegistry {
  _DisconnectRecordingRegistry(this.events, {this.disconnectError})
    : super(
        discoveryService: _RecordingDiscovery(),
        managerFactory: _unusedManager,
        identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
      );

  final List<String> events;
  final Object? disconnectError;
  final List<int?> expectedConnectionSessionIds = <int?>[];
  final List<BleDisconnectReason> disconnectReasons = <BleDisconnectReason>[];

  @override
  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
    int? expectedConnectionSessionId,
  }) async {
    events.add('disconnect:$logicalDeviceId');
    expectedConnectionSessionIds.add(expectedConnectionSessionId);
    disconnectReasons.add(reason);
    if (disconnectError case final error?) throw error;
  }
}
