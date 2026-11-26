import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_connection_registry.dart';
import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/bluetooth/ble_scanner.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../providers/device_binding_providers.dart';
import '../providers/device_history_providers.dart';
import '../providers/device_product_history_providers.dart';
import '../../domain/models/device_binding.dart';
import '../../domain/models/device_connection_state.dart';
import '../facts/device_profile_fact_catalog.dart';
import '../facts/device_telemetry_fact_mapper.dart';
import '../status/device_telemetry_store.dart';
import 'device_connection_policy.dart';
import 'device_connection_store.dart';
import 'device_connection_state_mapper.dart';
import 'device_runtime_reducer.dart';
import 'device_runtime_store.dart';
import '../control/device_control_manager.dart';
import '../control/device_signal_control_registry.dart';

/// Feature-neutral result of a connection operation.
///
/// Presentation maps these values to product-specific copy; it never needs to
/// interpret BLE exceptions or Profile/GATT details.
enum DeviceConnectionOperationFailure {
  scanFailed,
  candidateUnavailable,
  identityUnconfirmed,
  unsupportedProfile,
  productMismatch,
  productConnectionLimitReached,
  connectionFailed,
}

/// Opaque reference to one candidate from the current discovery session.
class DeviceDiscoveryCandidateRef {
  const DeviceDiscoveryCandidateRef._({
    required Object sessionIdentity,
    required this.discoverySessionId,
    required this.candidateId,
  }) : _sessionIdentity = sessionIdentity;

  final Object _sessionIdentity;
  final int discoverySessionId;
  final String candidateId;
}

/// Minimal, Feature-safe presentation of a BLE discovery candidate.
class DeviceDiscoveryCandidate {
  const DeviceDiscoveryCandidate({
    required this.ref,
    required this.displayName,
    this.rssi,
  });

  final DeviceDiscoveryCandidateRef ref;
  final String displayName;
  final int? rssi;
}

/// Minimal presentation data for an in-flight connection.
///
/// This deliberately does not retain a discovery reference or any BLE identity.
class DeviceConnectionAttempt {
  const DeviceConnectionAttempt({required this.displayName});

  final String displayName;
}

/// Read-only public state for Device's short-lived discovery/connection flow.
sealed class DeviceConnectionOperationState {
  const DeviceConnectionOperationState();
}

class DeviceConnectionIdle extends DeviceConnectionOperationState {
  const DeviceConnectionIdle();
}

class DeviceDiscovering extends DeviceConnectionOperationState {
  DeviceDiscovering(List<DeviceDiscoveryCandidate> candidates)
    : candidates = List.unmodifiable(candidates);

  final List<DeviceDiscoveryCandidate> candidates;
}

class DeviceCandidateSelectionRequired extends DeviceConnectionOperationState {
  DeviceCandidateSelectionRequired(List<DeviceDiscoveryCandidate> candidates)
    : candidates = List.unmodifiable(candidates);

  final List<DeviceDiscoveryCandidate> candidates;
}

class DeviceConnecting extends DeviceConnectionOperationState {
  const DeviceConnecting(this.attempt);

  final DeviceConnectionAttempt attempt;
}

class DeviceConnectionCompleted extends DeviceConnectionOperationState {
  const DeviceConnectionCompleted(this.logicalDeviceId);

  final String logicalDeviceId;
}

enum DeviceDiscoveryCompletionReason { noCandidates }

class DeviceDiscoveryCompleted extends DeviceConnectionOperationState {
  const DeviceDiscoveryCompleted(this.reason);

  final DeviceDiscoveryCompletionReason reason;
}

class DeviceConnectionFailed extends DeviceConnectionOperationState {
  const DeviceConnectionFailed(this.reason);

  final DeviceConnectionOperationFailure reason;
}

/// The only Feature-facing entry point for discovery and connection actions.
abstract interface class DeviceConnectionActions {
  Future<void> startDiscovery({OmaoProductId? productIntent});
  Future<void> stopDiscovery();
  Future<void> connectCandidate(DeviceDiscoveryCandidateRef candidate);
  Future<void> cancelCandidateSelection();
  Future<void> disconnect(String logicalDeviceId);
  void selectCurrent(String logicalDeviceId);
  void resetOperation();
}

/// Device-owned scan and connection operation state.
///
/// Confirmed connection facts remain in [DeviceConnectionStore]. This state
/// deliberately contains only the transient work needed to discover, choose
/// and connect a device.
class DeviceConnectionOrchestratorState {
  const DeviceConnectionOrchestratorState({
    this.candidates = const [],
    this.productIntent,
    this.isDiscovering = false,
    this.didTimeout = false,
    this.awaitingCandidateSelection = false,
    this.pendingSingleCandidate,
    this.connectingPlatformDeviceId,
    this.connectingDisplayName,
    this.completedLogicalDeviceId,
    this.discoveryCompletion,
    this.failure,
  });

  final List<BleDeviceCandidate> candidates;
  final OmaoProductId? productIntent;
  final bool isDiscovering;
  @Deprecated('Only retained for transitional Controller scan UI.')
  final bool didTimeout;
  final bool awaitingCandidateSelection;
  final BleDeviceCandidate? pendingSingleCandidate;
  final String? connectingPlatformDeviceId;
  final String? connectingDisplayName;
  final String? completedLogicalDeviceId;
  final DeviceDiscoveryCompletionReason? discoveryCompletion;
  final DeviceConnectionOperationFailure? failure;

  bool get isConnecting => connectingPlatformDeviceId != null;
  bool get hasMultipleCandidates => candidates.length > 1;

  DeviceConnectionOrchestratorState copyWith({
    List<BleDeviceCandidate>? candidates,
    Object? productIntent = _unset,
    bool? isDiscovering,
    bool? didTimeout,
    bool? awaitingCandidateSelection,
    Object? pendingSingleCandidate = _unset,
    Object? connectingPlatformDeviceId = _unset,
    Object? connectingDisplayName = _unset,
    Object? completedLogicalDeviceId = _unset,
    Object? discoveryCompletion = _unset,
    Object? failure = _unset,
  }) => DeviceConnectionOrchestratorState(
    candidates: candidates ?? this.candidates,
    productIntent: identical(productIntent, _unset)
        ? this.productIntent
        : productIntent as OmaoProductId?,
    isDiscovering: isDiscovering ?? this.isDiscovering,
    didTimeout: didTimeout ?? this.didTimeout,
    awaitingCandidateSelection:
        awaitingCandidateSelection ?? this.awaitingCandidateSelection,
    pendingSingleCandidate: identical(pendingSingleCandidate, _unset)
        ? this.pendingSingleCandidate
        : pendingSingleCandidate as BleDeviceCandidate?,
    connectingPlatformDeviceId: identical(connectingPlatformDeviceId, _unset)
        ? this.connectingPlatformDeviceId
        : connectingPlatformDeviceId as String?,
    connectingDisplayName: identical(connectingDisplayName, _unset)
        ? this.connectingDisplayName
        : connectingDisplayName as String?,
    completedLogicalDeviceId: identical(completedLogicalDeviceId, _unset)
        ? this.completedLogicalDeviceId
        : completedLogicalDeviceId as String?,
    discoveryCompletion: identical(discoveryCompletion, _unset)
        ? this.discoveryCompletion
        : discoveryCompletion as DeviceDiscoveryCompletionReason?,
    failure: identical(failure, _unset)
        ? this.failure
        : failure as DeviceConnectionOperationFailure?,
  );
}

const _unset = Object();

final deviceConnectionCoordinatorProvider =
    NotifierProvider<
      DeviceConnectionCoordinator,
      DeviceConnectionOrchestratorState
    >(DeviceConnectionCoordinator.new);

/// Transitional name retained while callers move to the internal coordinator
/// terminology. Feature-facing code must use [deviceConnectionActionsProvider].
@Deprecated('Use deviceConnectionCoordinatorProvider internally.')
final deviceConnectionOrchestratorProvider =
    deviceConnectionCoordinatorProvider;

@Deprecated('Use DeviceConnectionCoordinator internally.')
typedef DeviceConnectionOrchestrator = DeviceConnectionCoordinator;

final deviceConnectionOperationStateProvider =
    Provider<DeviceConnectionOperationState>((ref) {
      final internal = ref.watch(deviceConnectionCoordinatorProvider);
      return ref
          .read(deviceConnectionCoordinatorProvider.notifier)
          .operationSnapshot(internal);
    });

final deviceConnectionActionsProvider = Provider<DeviceConnectionActions>(
  (ref) => _DeviceConnectionActions(ref),
);

class _DeviceConnectionActions implements DeviceConnectionActions {
  const _DeviceConnectionActions(this._ref);

  final Ref _ref;

  DeviceConnectionCoordinator get _coordinator =>
      _ref.read(deviceConnectionCoordinatorProvider.notifier);

  @override
  Future<void> startDiscovery({OmaoProductId? productIntent}) =>
      _coordinator.startDiscovery(productIntent: productIntent);

  @override
  Future<void> stopDiscovery() => _coordinator.stopDiscovery();

  @override
  Future<void> connectCandidate(DeviceDiscoveryCandidateRef candidate) =>
      _coordinator.connectCandidateRef(candidate);

  @override
  Future<void> cancelCandidateSelection() =>
      _coordinator.cancelCandidateSelection();

  @override
  Future<void> disconnect(String logicalDeviceId) =>
      _coordinator.disconnect(logicalDeviceId);

  @override
  void selectCurrent(String logicalDeviceId) =>
      _coordinator.selectCurrent(logicalDeviceId);

  @override
  void resetOperation() => _coordinator.resetOperation();
}

/// Pending admission capacity held by exact candidate sessions.
///
/// Policy counts logical devices, so [pendingLogicalDeviceIdsByProduct]
/// deliberately folds replacement sessions of one device into one occupied
/// product slot. Cleanup, however, always uses the exact key and therefore
/// cannot release a newer reservation by mistake.
class DeviceAdmissionReservationLedger {
  final Map<({String logicalDeviceId, int connectionSessionId}), OmaoProductId>
  _reservations = {};

  void reserve({
    required String logicalDeviceId,
    required int connectionSessionId,
    required OmaoProductId product,
  }) {
    _reservations[(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: connectionSessionId,
        )] =
        product;
  }

  void release({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    _reservations.remove((
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    ));
  }

  Map<OmaoProductId, Set<String>> get pendingLogicalDeviceIdsByProduct {
    final pending = <OmaoProductId, Set<String>>{};
    for (final entry in _reservations.entries) {
      (pending[entry.value] ??= <String>{}).add(entry.key.logicalDeviceId);
    }
    return Map<OmaoProductId, Set<String>>.unmodifiable(
      pending.map(
        (product, logicalDeviceIds) =>
            MapEntry(product, Set<String>.unmodifiable(logicalDeviceIds)),
      ),
    );
  }
}

/// Owns the Feature-neutral scan → confirmed connection → binding lifecycle.
class DeviceConnectionCoordinator
    extends Notifier<DeviceConnectionOrchestratorState> {
  StreamSubscription<BleDiscoveryEvent>? _scanSubscription;
  StreamSubscription<List<BleManagedConnection>>? _connectionsSubscription;
  StreamSubscription<BleConnectionTerminated>? _terminationSubscription;
  StreamSubscription<SessionSnapshot>? _sessionSubscription;
  Timer? _singleCandidateTimer;
  DeviceDiscoveryCandidateRef? _scheduledAutoConnectCandidate;
  Timer? _legacyTimeoutTimer;
  Timer? _terminalExpiryTimer;
  var _discoverySessionId = 0;
  var _connectionAttemptId = 0;
  var _nextCandidateToken = 0;
  Object _discoveryIdentity = Object();
  final Map<String, DeviceDiscoveryCandidateRef> _refsByPlatformId = {};
  final Set<({String logicalDeviceId, int connectionSessionId})>
  _acceptedSessionKeys = {};
  final DeviceAdmissionReservationLedger _pendingAdmissionReservations =
      DeviceAdmissionReservationLedger();
  final Map<
    ({String logicalDeviceId, int connectionSessionId}),
    DeviceConnectionUnavailableReason
  >
  _pendingDisconnectReasons = {};

  @override
  DeviceConnectionOrchestratorState build() {
    final registry = ref.read(bleConnectionRegistryProvider);
    _connectionsSubscription = registry.watchConnections().listen(
      _onRegistryConnections,
      onError: _onRegistryConnectionsError,
    );
    _terminationSubscription = registry.connectionTerminations.listen(
      _onRegistryTermination,
      onError: _onRegistryConnectionsError,
    );
    _sessionSubscription = ref.read(sessionLifecycleProvider).changes.listen((
      snapshot,
    ) {
      if (!snapshot.isActive) unawaited(_stopForSessionTermination());
    });
    ref.onDispose(() {
      _scanSubscription?.cancel();
      _connectionsSubscription?.cancel();
      _terminationSubscription?.cancel();
      _sessionSubscription?.cancel();
      _singleCandidateTimer?.cancel();
      _legacyTimeoutTimer?.cancel();
      _terminalExpiryTimer?.cancel();
    });
    return const DeviceConnectionOrchestratorState();
  }

  Future<void> startDiscovery({
    OmaoProductId? productIntent,
    @Deprecated('Feature code must use DeviceConnectionActions.startDiscovery.')
    Duration? timeout,
  }) async {
    final lease = _activeLease;
    if (lease == null) return;
    final registry = ref.read(bleConnectionRegistryProvider);
    await _stopDiscoveryInternal(clearCandidates: true);
    if (!lease.isCurrent) return;
    _beginDiscoverySession();
    final discoverySessionId = _discoverySessionId;
    state = DeviceConnectionOrchestratorState(
      productIntent: productIntent,
      isDiscovering: true,
    );
    try {
      _scanSubscription = registry
          .discoverDevices(
            BleScanRequest(timeout: timeout ?? const Duration(seconds: 10)),
          )
          .listen((event) {
            switch (event) {
              case BleDiscoveryCandidates(:final candidates):
                _onCandidates(candidates, lease, discoverySessionId);
              case BleDiscoveryCompleted():
                _onDiscoveryCompleted(lease, discoverySessionId);
              case BleDiscoveryFailed():
                _handleScanFailure(lease, discoverySessionId);
            }
          });
    } catch (_) {
      _handleScanFailure(lease, discoverySessionId);
    }
    if (timeout case final legacyTimeout?) {
      _legacyTimeoutTimer = Timer(legacyTimeout, () {
        if (!lease.isCurrent ||
            discoverySessionId != _discoverySessionId ||
            !state.isDiscovering ||
            state.candidates.isNotEmpty) {
          return;
        }
        state = state.copyWith(isDiscovering: false, didTimeout: true);
      });
    }
  }

  Future<void> stopDiscovery() {
    _connectionAttemptId += 1;
    return _stopDiscoveryInternal(clearCandidates: true);
  }

  Future<void> cancelCandidateSelection() async {
    _connectionAttemptId += 1;
    await _stopDiscoveryInternal(clearCandidates: true);
    state = state.copyWith(awaitingCandidateSelection: false);
  }

  Future<void> connectPendingSingleCandidate() async {
    final candidate = state.pendingSingleCandidate;
    if (candidate != null) await _connectCandidate(candidate);
  }

  /// Resolves only a ref emitted by the current operation snapshot.
  Future<void> connectCandidateRef(DeviceDiscoveryCandidateRef ref) async {
    if (!identical(ref._sessionIdentity, _discoveryIdentity)) {
      return;
    }
    BleDeviceCandidate? candidate;
    for (final item in state.candidates) {
      final current = _refsByPlatformId[item.device.id];
      if (identical(current, ref)) {
        candidate = item;
        break;
      }
    }
    if (candidate == null) {
      return;
    }
    await _connectCandidate(candidate);
  }

  Future<void> _connectCandidate(BleDeviceCandidate candidate) async {
    final lease = _activeLease;
    if (lease == null || state.isConnecting) return;
    final discoverySessionId = _discoverySessionId;
    final connectionAttemptId = ++_connectionAttemptId;
    final registry = ref.read(bleConnectionRegistryProvider);
    final productIntent = state.productIntent;
    _invalidateCandidateRefs();
    state = state.copyWith(
      candidates: const [],
      isDiscovering: false,
      connectingPlatformDeviceId: candidate.device.id,
      connectingDisplayName: candidate.device.name,
      awaitingCandidateSelection: false,
      pendingSingleCandidate: null,
      failure: null,
    );
    await _stopDiscoveryInternal(clearCandidates: true);
    if (!lease.isCurrent) return;
    final task = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'device-connect');
    try {
      final result = await registry.connectCandidate(
        candidate,
        const BleConnectionRequest(
          reconnectPolicy: BleReconnectPolicy.whileRequestIsActive,
        ),
      );
      if (!lease.isCurrent ||
          connectionAttemptId != _connectionAttemptId ||
          discoverySessionId != _discoverySessionId) {
        if (result case BleConnectionSucceeded(
          :final logicalDeviceId?,
          :final sessionId,
        )) {
          await registry.requestDisconnect(
            logicalDeviceId,
            expectedConnectionSessionId: sessionId,
          );
        }
        return;
      }
      if (result case BleConnectionFailed(:final reason)) {
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: _mapConnectionFailure(reason),
        );
        return;
      }
      final success = result as BleConnectionSucceeded;
      final logicalDeviceId = success.logicalDeviceId?.trim() ?? '';
      if (logicalDeviceId.isEmpty) {
        final decision = ref
            .read(deviceConnectionPolicyProvider)
            .evaluateAdmission(
              DeviceConnectionAdmissionInput(
                productIntent: productIntent,
                identity: const ConfirmedDeviceIdentity(isConfirmed: false),
                occupancy: _admissionOccupancy(),
              ),
            );
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: (decision as RejectConnection).failure,
        );
        return;
      }
      final connection = registry.connectionOf(logicalDeviceId);
      if (connection == null) {
        if (logicalDeviceId.isNotEmpty) {
          await registry.requestDisconnect(
            logicalDeviceId,
            expectedConnectionSessionId: success.sessionId,
          );
        }
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.connectionFailed,
        );
        return;
      }
      final device = DeviceConnectionViewState.fromManagedConnection(
        connection,
      );
      final facts = ref
          .read(deviceProfileFactCatalogProvider)
          .resolveConfirmed(device.profileId);
      if (facts == null) {
        await registry.requestDisconnect(
          logicalDeviceId,
          expectedConnectionSessionId: connection.connectionSessionId,
        );
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          connectingDisplayName: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.unsupportedProfile,
        );
        return;
      }
      final decision = ref
          .read(deviceConnectionPolicyProvider)
          .evaluateAdmission(
            DeviceConnectionAdmissionInput(
              productIntent: productIntent,
              identity: ConfirmedDeviceIdentity(
                isConfirmed: true,
                logicalDeviceId: logicalDeviceId,
                product: facts.product,
              ),
              occupancy: _admissionOccupancy(),
            ),
          );
      if (decision case RejectConnection(:final failure)) {
        await registry.requestDisconnect(
          logicalDeviceId,
          expectedConnectionSessionId: connection.connectionSessionId,
        );
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: failure,
        );
        return;
      }
      final reservation = (
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: connection.connectionSessionId,
      );
      _pendingAdmissionReservations.reserve(
        logicalDeviceId: reservation.logicalDeviceId,
        connectionSessionId: reservation.connectionSessionId,
        product: facts.product,
      );
      late final bool accepted;
      try {
        accepted = _acceptRuntimeConnection(
          connection,
          device,
          facts,
          admissionProductIntent: productIntent,
        );
      } finally {
        _pendingAdmissionReservations.release(
          logicalDeviceId: reservation.logicalDeviceId,
          connectionSessionId: reservation.connectionSessionId,
        );
      }
      if (!accepted) {
        await registry.requestDisconnect(
          logicalDeviceId,
          expectedConnectionSessionId: connection.connectionSessionId,
        );
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.connectionFailed,
        );
        return;
      }
      state = DeviceConnectionOrchestratorState(
        completedLogicalDeviceId: logicalDeviceId,
      );
      unawaited(_persistConfirmedBinding(device, facts.capability.version));
      unawaited(_recordConfirmedConnection(device, facts.product));
    } catch (_) {
      if (lease.isCurrent) {
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.connectionFailed,
        );
      }
    } finally {
      task.complete();
    }
  }

  /// Transitional Controller-only path. Feature code must use a candidate ref.
  @Deprecated('Feature code must use DeviceConnectionActions.connectCandidate.')
  Future<void> connect(BleDeviceCandidate candidate) =>
      _connectCandidate(candidate);

  Future<void> disconnect(String logicalDeviceId) async {
    final runtime = ref
        .read(deviceRuntimeStoreProvider)
        .devicesByLogicalDeviceId[logicalDeviceId];
    if (runtime == null) return;
    final target = DeviceSignalControlTarget(
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: runtime.connectionSessionId,
    );
    await ref.read(deviceControlManagerProvider).terminateTarget(target);
    final registry = ref.read(bleConnectionRegistryProvider);
    final key = (
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: target.connectionSessionId,
    );
    _pendingDisconnectReasons[key] =
        DeviceConnectionUnavailableReason.userDisconnected;
    try {
      await registry.requestDisconnect(
        logicalDeviceId,
        reason: BleDisconnectReason.userDisconnect,
        expectedConnectionSessionId: target.connectionSessionId,
      );
    } catch (_) {
      _pendingDisconnectReasons.remove(key);
      rethrow;
    }
  }

  void selectCurrent(String logicalDeviceId) =>
      _applyRuntimeEvent(RuntimeCurrentDeviceSelected(logicalDeviceId));

  void resetOperation() {
    _connectionAttemptId += 1;
    state = const DeviceConnectionOrchestratorState();
  }

  SessionLease? get _activeLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  bool _acceptRuntimeConnection(
    BleManagedConnection connection,
    DeviceConnectionViewState device,
    DeviceProfileFacts facts, {
    required OmaoProductId? admissionProductIntent,
  }) {
    final existing = ref
        .read(deviceRuntimeStoreProvider)
        .devicesByLogicalDeviceId[connection.logicalDeviceId];
    final sameSession =
        existing?.connectionSessionId == connection.connectionSessionId;
    if (sameSession) {
      final support = ref
          .read(deviceRuntimeStoreProvider)
          .telemetrySupportOf(connection.logicalDeviceId);
      final frozenIntent = ref
          .read(deviceRuntimeStoreProvider)
          .admissionProductIntentOf(connection.logicalDeviceId);
      if (existing!.product != facts.product ||
          frozenIntent != admissionProductIntent ||
          support == null ||
          !support.sameValueAs(facts.telemetrySupport)) {
        unawaited(
          ref
              .read(deviceControlManagerProvider)
              .terminateTarget(
                DeviceSignalControlTarget(
                  logicalDeviceId: connection.logicalDeviceId,
                  connectionSessionId: connection.connectionSessionId,
                ),
              ),
        );
        return false;
      }
    }
    final acceptedKey = (
      logicalDeviceId: connection.logicalDeviceId,
      connectionSessionId: connection.connectionSessionId,
    );
    _acceptedSessionKeys.add(acceptedKey);
    _applyRuntimeEvent(
      RuntimeConnectionConfirmed(
        logicalDeviceId: connection.logicalDeviceId,
        connectionSessionId: connection.connectionSessionId,
        displayName: device.displayName,
        isOutputAvailable: device.isOutputAvailable,
        product: facts.product,
        admissionProductIntent: admissionProductIntent,
        telemetrySupport: facts.telemetrySupport,
      ),
    );
    final committed = ref
        .read(deviceRuntimeStoreProvider)
        .devicesByLogicalDeviceId[connection.logicalDeviceId];
    if (committed?.connectionSessionId != connection.connectionSessionId) {
      _acceptedSessionKeys.remove(acceptedKey);
      return false;
    }
    if (sameSession) return true;

    _acceptedSessionKeys.removeWhere(
      (key) =>
          key.logicalDeviceId == connection.logicalDeviceId &&
          key.connectionSessionId != connection.connectionSessionId,
    );
    final telemetryStore = ref.read(deviceTelemetryStoreProvider.notifier);
    telemetryStore.removeOlderSessions(
      logicalDeviceId: connection.logicalDeviceId,
      beforeConnectionSessionId: connection.connectionSessionId,
    );
    _applyTelemetryPatch(connection, facts);
    return true;
  }

  void _onRegistryConnections(List<BleManagedConnection> connections) {
    final bySession =
        <
          ({String logicalDeviceId, int connectionSessionId}),
          BleManagedConnection
        >{
          for (final connection in connections)
            (
              logicalDeviceId: connection.logicalDeviceId,
              connectionSessionId: connection.connectionSessionId,
            ): connection,
        };
    _admitRecoveryReplacements(connections);
    for (final key in _acceptedSessionKeys.toList(growable: false)) {
      final connection = bySession[key];
      if (connection == null ||
          deviceConnectionStateFromBle(connection.state) ==
              DeviceConnectionState.offline) {
        final runtime = ref
            .read(deviceRuntimeStoreProvider)
            .devicesByLogicalDeviceId[key.logicalDeviceId];
        _terminateAcceptedSession(
          key,
          _pendingDisconnectReasons.remove(key) ??
              (runtime?.connectionSessionId == key.connectionSessionId &&
                      runtime?.connectionState ==
                          DeviceConnectionState.reconnecting
                  ? DeviceConnectionUnavailableReason.recoveryExhausted
                  : DeviceConnectionUnavailableReason.unknown),
        );
        continue;
      }
      final device = DeviceConnectionViewState.fromManagedConnection(
        connection,
      );
      _applyRuntimeEvent(
        RuntimeConnectionStateUpdated(
          logicalDeviceId: key.logicalDeviceId,
          connectionSessionId: key.connectionSessionId,
          connectionState: deviceConnectionStateFromBle(connection.state),
          displayName: device.displayName,
          isOutputAvailable: device.isOutputAvailable,
        ),
      );
      final facts = ref
          .read(deviceProfileFactCatalogProvider)
          .resolveConfirmed(connection.connectionRecord.profileId);
      if (facts != null) _applyTelemetryPatch(connection, facts);
    }
  }

  void _onRegistryTermination(BleConnectionTerminated terminal) {
    final key = (
      logicalDeviceId: terminal.logicalDeviceId,
      connectionSessionId: terminal.connectionSessionId,
    );
    _terminateAcceptedSession(
      key,
      _pendingDisconnectReasons.remove(key) ??
          _mapTerminationReason(terminal.reason),
    );
  }

  void _onRegistryConnectionsError(Object error, StackTrace stackTrace) {
    AppLogger().error(
      'DeviceConnectionCoordinator: Registry connection stream violated its '
      'typed-event contract',
      error: error,
      stackTrace: stackTrace,
    );
    for (final key in _acceptedSessionKeys.toList(growable: false)) {
      _terminateAcceptedSession(key, DeviceConnectionUnavailableReason.unknown);
      unawaited(
        ref
            .read(bleConnectionRegistryProvider)
            .requestDisconnect(
              key.logicalDeviceId,
              expectedConnectionSessionId: key.connectionSessionId,
            ),
      );
    }
  }

  void _terminateAcceptedSession(
    ({String logicalDeviceId, int connectionSessionId}) key,
    DeviceConnectionUnavailableReason reason,
  ) {
    if (!_acceptedSessionKeys.remove(key)) return;
    _applyRuntimeEvent(
      RuntimeConnectionDisconnected(
        logicalDeviceId: key.logicalDeviceId,
        connectionSessionId: key.connectionSessionId,
        reason: reason,
      ),
    );
    ref
        .read(deviceTelemetryStoreProvider.notifier)
        .removeExactSession(
          logicalDeviceId: key.logicalDeviceId,
          connectionSessionId: key.connectionSessionId,
        );
  }

  DeviceConnectionUnavailableReason _mapTerminationReason(
    BleConnectionTerminationReason reason,
  ) => switch (reason) {
    BleConnectionTerminationReason.userDisconnected =>
      DeviceConnectionUnavailableReason.userDisconnected,
    BleConnectionTerminationReason.recoveryExhausted =>
      DeviceConnectionUnavailableReason.recoveryExhausted,
    BleConnectionTerminationReason.adapterUnavailable =>
      DeviceConnectionUnavailableReason.adapterUnavailable,
    BleConnectionTerminationReason.transportFailed =>
      DeviceConnectionUnavailableReason.transportFailed,
    BleConnectionTerminationReason.linkLost =>
      DeviceConnectionUnavailableReason.linkLost,
    BleConnectionTerminationReason.unknown =>
      DeviceConnectionUnavailableReason.unknown,
  };

  void _admitRecoveryReplacements(List<BleManagedConnection> connections) {
    final runtimeState = ref.read(deviceRuntimeStoreProvider);
    final policy = ref.read(deviceConnectionPolicyProvider);
    final registry = ref.read(bleConnectionRegistryProvider);
    for (final current in runtimeState.devicesByLogicalDeviceId.values) {
      final replacements = connections.where(
        (connection) =>
            connection.logicalDeviceId == current.logicalDeviceId &&
            connection.connectionSessionId > current.connectionSessionId &&
            deviceConnectionStateFromBle(connection.state) ==
                DeviceConnectionState.ready,
      );
      if (replacements.isEmpty) continue;
      final replacement = replacements.reduce(
        (left, right) =>
            left.connectionSessionId > right.connectionSessionId ? left : right,
      );
      final oldKey = (
        logicalDeviceId: current.logicalDeviceId,
        connectionSessionId: current.connectionSessionId,
      );
      if (current.connectionState != DeviceConnectionState.reconnecting ||
          !_acceptedSessionKeys.contains(oldKey)) {
        unawaited(
          registry.requestDisconnect(
            replacement.logicalDeviceId,
            expectedConnectionSessionId: replacement.connectionSessionId,
          ),
        );
        continue;
      }
      final facts = ref
          .read(deviceProfileFactCatalogProvider)
          .resolveConfirmed(replacement.connectionRecord.profileId);
      if (facts == null) {
        unawaited(
          registry.requestDisconnect(
            replacement.logicalDeviceId,
            expectedConnectionSessionId: replacement.connectionSessionId,
          ),
        );
        continue;
      }
      // Recheck the replacement fence in the same synchronous admission turn.
      final latest = ref
          .read(deviceRuntimeStoreProvider)
          .devicesByLogicalDeviceId[current.logicalDeviceId];
      if (latest?.connectionSessionId != current.connectionSessionId ||
          latest?.connectionState != DeviceConnectionState.reconnecting ||
          !_acceptedSessionKeys.contains(oldKey)) {
        unawaited(
          registry.requestDisconnect(
            replacement.logicalDeviceId,
            expectedConnectionSessionId: replacement.connectionSessionId,
          ),
        );
        continue;
      }
      final intent = ref
          .read(deviceRuntimeStoreProvider)
          .admissionProductIntentOf(current.logicalDeviceId);
      final decision = policy.evaluateAdmission(
        DeviceConnectionAdmissionInput(
          productIntent: intent,
          identity: ConfirmedDeviceIdentity(
            isConfirmed: true,
            logicalDeviceId: replacement.logicalDeviceId,
            product: facts.product,
          ),
          occupancy: _admissionOccupancy(),
        ),
      );
      if (decision is RejectConnection) {
        unawaited(
          registry.requestDisconnect(
            replacement.logicalDeviceId,
            expectedConnectionSessionId: replacement.connectionSessionId,
          ),
        );
        continue;
      }
      unawaited(
        ref
            .read(deviceControlManagerProvider)
            .terminateTarget(
              DeviceSignalControlTarget(
                logicalDeviceId: current.logicalDeviceId,
                connectionSessionId: current.connectionSessionId,
              ),
            ),
      );
      final reservation = (
        logicalDeviceId: replacement.logicalDeviceId,
        connectionSessionId: replacement.connectionSessionId,
      );
      _pendingAdmissionReservations.reserve(
        logicalDeviceId: reservation.logicalDeviceId,
        connectionSessionId: reservation.connectionSessionId,
        product: facts.product,
      );
      try {
        if (!_acceptRuntimeConnection(
          replacement,
          DeviceConnectionViewState.fromManagedConnection(replacement),
          facts,
          admissionProductIntent: intent,
        )) {
          unawaited(
            registry.requestDisconnect(
              replacement.logicalDeviceId,
              expectedConnectionSessionId: replacement.connectionSessionId,
            ),
          );
        }
      } finally {
        _pendingAdmissionReservations.release(
          logicalDeviceId: reservation.logicalDeviceId,
          connectionSessionId: reservation.connectionSessionId,
        );
      }
    }
  }

  void _applyTelemetryPatch(
    BleManagedConnection connection,
    DeviceProfileFacts facts,
  ) {
    final patch = const DeviceTelemetryFactMapper().mapPatch(
      deviceInfo: connection.deviceInfo,
      profile: facts,
      sourceRevision: _nextTelemetryRevision(connection),
    );
    ref
        .read(deviceTelemetryStoreProvider.notifier)
        .applyPatch(
          logicalDeviceId: connection.logicalDeviceId,
          connectionSessionId: connection.connectionSessionId,
          patch: patch,
        );
  }

  final Map<({String logicalDeviceId, int connectionSessionId}), int>
  _telemetryRevisions = {};

  int _nextTelemetryRevision(BleManagedConnection connection) {
    final key = (
      logicalDeviceId: connection.logicalDeviceId,
      connectionSessionId: connection.connectionSessionId,
    );
    return _telemetryRevisions.update(
      key,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }

  DeviceConnectionAdmissionOccupancy _admissionOccupancy() {
    final committed = ref.read(deviceRuntimeStoreProvider.notifier).summary();
    return DeviceConnectionAdmissionOccupancy(
      committedLogicalDeviceIdsByProduct:
          committed.activeLogicalDeviceIdsByProduct,
      pendingLogicalDeviceIdsByProduct:
          _pendingAdmissionReservations.pendingLogicalDeviceIdsByProduct,
    );
  }

  void _applyRuntimeEvent(DeviceRuntimeEvent event) {
    const reducer = DeviceRuntimeReducer();
    final store = ref.read(deviceRuntimeStoreProvider.notifier);
    store.replace(
      reducer.reduce(
        current: store.state,
        event: event,
        now: ref.read(deviceRuntimeClockProvider).now,
      ),
    );
    _scheduleTerminalExpiry();
  }

  void _scheduleTerminalExpiry() {
    _terminalExpiryTimer?.cancel();
    final terminals = ref
        .read(deviceRuntimeStoreProvider)
        .lastUnavailableByLogicalDeviceId
        .values;
    if (terminals.isEmpty) return;
    final nextDeadline = terminals
        .map((entry) => entry.terminatedAt + DeviceRuntimeReducer.terminalTtl)
        .reduce((left, right) => left < right ? left : right);
    final remaining = nextDeadline - ref.read(deviceRuntimeClockProvider).now;
    _terminalExpiryTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      () => _applyRuntimeEvent(const RuntimeTerminalExpiryChecked()),
    );
  }

  void _onCandidates(
    List<BleDeviceCandidate> candidates,
    SessionLease lease,
    int discoverySessionId,
  ) {
    if (!lease.isCurrent || discoverySessionId != _discoverySessionId) return;
    final uniqueByPlatformId = <String, BleDeviceCandidate>{
      for (final candidate in candidates) candidate.device.id: candidate,
    };
    final activeIds = uniqueByPlatformId.keys.toSet();
    _refsByPlatformId.removeWhere((id, _) => !activeIds.contains(id));
    for (final candidate in uniqueByPlatformId.values) {
      _refsByPlatformId.putIfAbsent(
        candidate.device.id,
        () => DeviceDiscoveryCandidateRef._(
          sessionIdentity: _discoveryIdentity,
          discoverySessionId: _discoverySessionId,
          candidateId: 'candidate-${_nextCandidateToken++}',
        ),
      );
    }
    final sorted = uniqueByPlatformId.values.toList()
      ..sort((left, right) {
        final rssi = right.device.rssi.compareTo(left.device.rssi);
        if (rssi != 0) return rssi;
        return _refsByPlatformId[left.device.id]!.candidateId.compareTo(
          _refsByPlatformId[right.device.id]!.candidateId,
        );
      });
    state = state.copyWith(
      candidates: sorted,
      pendingSingleCandidate: sorted.length == 1 ? sorted.single : null,
    );
    _applyDiscoveryDecision(sorted, lease, discoverySessionId);
  }

  void _applyDiscoveryDecision(
    List<BleDeviceCandidate> candidates,
    SessionLease lease,
    int discoverySessionId,
  ) {
    final decision = ref
        .read(deviceConnectionPolicyProvider)
        .evaluateDiscovery(
          DeviceDiscoveryPolicyInput(
            discoverySessionId: discoverySessionId,
            candidates: _publicCandidates(candidates),
            scanEnded: false,
          ),
        );
    switch (decision) {
      case KeepDiscovering():
        _cancelAutoConnect();
      case ScheduleAutoConnect(:final candidate, :final delay):
        final scheduled = _scheduledAutoConnectCandidate;
        if (identical(scheduled, candidate.ref) &&
            _singleCandidateTimer != null) {
          return;
        }
        _cancelAutoConnect();
        _scheduledAutoConnectCandidate = candidate.ref;
        _singleCandidateTimer = Timer(
          delay,
          () => _runAutoConnect(lease, discoverySessionId, candidate.ref),
        );
      case RequireCandidateSelection():
        _presentCandidateSelection(candidates);
      case ConnectCandidateNow():
      case CompleteDiscovery():
    }
  }

  void _onDiscoveryCompleted(SessionLease lease, int discoverySessionId) {
    if (!lease.isCurrent || discoverySessionId != _discoverySessionId) return;
    final decision = ref
        .read(deviceConnectionPolicyProvider)
        .evaluateDiscovery(
          DeviceDiscoveryPolicyInput(
            discoverySessionId: discoverySessionId,
            candidates: _publicCandidates(state.candidates),
            scanEnded: true,
          ),
        );
    switch (decision) {
      case CompleteDiscovery(:final reason):
        _cancelAutoConnect();
        _invalidateCandidateRefs();
        state = DeviceConnectionOrchestratorState(discoveryCompletion: reason);
      case ConnectCandidateNow(:final candidate):
        final raw = state.candidates
            .where(
              (item) =>
                  identical(_refsByPlatformId[item.device.id], candidate.ref),
            )
            .firstOrNull;
        if (raw != null) unawaited(_connectCandidate(raw));
      case RequireCandidateSelection():
        _presentCandidateSelection(state.candidates);
      case KeepDiscovering() || ScheduleAutoConnect():
        _handleScanFailure(lease, discoverySessionId);
    }
  }

  void _runAutoConnect(
    SessionLease lease,
    int discoverySessionId,
    DeviceDiscoveryCandidateRef candidateRef,
  ) {
    _singleCandidateTimer = null;
    _scheduledAutoConnectCandidate = null;
    if (!lease.isCurrent ||
        discoverySessionId != _discoverySessionId ||
        !state.isDiscovering) {
      return;
    }
    final decision = ref
        .read(deviceConnectionPolicyProvider)
        .evaluateDiscovery(
          DeviceDiscoveryPolicyInput(
            discoverySessionId: discoverySessionId,
            candidates: _publicCandidates(state.candidates),
            scanEnded: false,
          ),
        );
    if (decision case ScheduleAutoConnect(
      candidate: final candidate,
    ) when identical(candidate.ref, candidateRef)) {
      final rawCandidate = state.candidates
          .where(
            (item) =>
                identical(_refsByPlatformId[item.device.id], candidateRef),
          )
          .firstOrNull;
      if (rawCandidate != null) unawaited(_connectCandidate(rawCandidate));
      return;
    }
    _applyDiscoveryDecision(state.candidates, lease, discoverySessionId);
  }

  void _handleScanFailure(SessionLease lease, int discoverySessionId) {
    if (!lease.isCurrent || discoverySessionId != _discoverySessionId) return;
    unawaited(_scanSubscription?.cancel());
    _scanSubscription = null;
    _cancelAutoConnect();
    _invalidateCandidateRefs();
    state = const DeviceConnectionOrchestratorState(
      failure: DeviceConnectionOperationFailure.scanFailed,
    );
  }

  void _presentCandidateSelection(List<BleDeviceCandidate> candidates) {
    _cancelAutoConnect();
    unawaited(_scanSubscription?.cancel());
    _scanSubscription = null;
    state = state.copyWith(
      candidates: candidates,
      isDiscovering: false,
      awaitingCandidateSelection: true,
    );
  }

  Future<void> _stopForSessionTermination() async {
    _connectionAttemptId += 1;
    state = const DeviceConnectionOrchestratorState();
    _invalidateCandidateRefs();
    await _stopDiscoveryInternal(clearCandidates: true);
  }

  Future<void> _stopDiscoveryInternal({required bool clearCandidates}) async {
    final subscription = _scanSubscription;
    _scanSubscription = null;
    await subscription?.cancel();
    _cancelAutoConnect();
    _legacyTimeoutTimer?.cancel();
    _legacyTimeoutTimer = null;
    state = state.copyWith(
      isDiscovering: false,
      candidates: clearCandidates ? const [] : state.candidates,
      pendingSingleCandidate: null,
    );
    if (clearCandidates) _invalidateCandidateRefs();
  }

  DeviceConnectionOperationState operationSnapshot(
    DeviceConnectionOrchestratorState internal,
  ) {
    if (internal.failure case final failure?) {
      return DeviceConnectionFailed(failure);
    }
    if (internal.completedLogicalDeviceId case final logicalDeviceId?) {
      return DeviceConnectionCompleted(logicalDeviceId);
    }
    if (internal.discoveryCompletion case final completion?) {
      return DeviceDiscoveryCompleted(completion);
    }
    final candidates = _publicCandidates(internal.candidates);
    if (internal.isConnecting) {
      final displayName = internal.connectingDisplayName;
      return displayName == null
          ? const DeviceConnectionFailed(
              DeviceConnectionOperationFailure.connectionFailed,
            )
          : DeviceConnecting(DeviceConnectionAttempt(displayName: displayName));
    }
    if (internal.awaitingCandidateSelection) {
      return DeviceCandidateSelectionRequired(candidates);
    }
    if (internal.isDiscovering) return DeviceDiscovering(candidates);
    return const DeviceConnectionIdle();
  }

  void _beginDiscoverySession() {
    _discoverySessionId += 1;
    _discoveryIdentity = Object();
    _nextCandidateToken = 0;
    _refsByPlatformId.clear();
  }

  void _invalidateCandidateRefs() => _refsByPlatformId.clear();

  List<DeviceDiscoveryCandidate> _publicCandidates(
    List<BleDeviceCandidate> candidates,
  ) => List<DeviceDiscoveryCandidate>.unmodifiable(
    candidates.map(
      (candidate) => DeviceDiscoveryCandidate(
        ref: _refsByPlatformId[candidate.device.id]!,
        displayName: candidate.device.name,
        rssi: candidate.device.rssi,
      ),
    ),
  );

  void _cancelAutoConnect() {
    _singleCandidateTimer?.cancel();
    _singleCandidateTimer = null;
    _scheduledAutoConnectCandidate = null;
  }

  Future<void> _persistConfirmedBinding(
    DeviceConnectionViewState device,
    int capabilityVersion,
  ) async {
    try {
      await ref
          .read(deviceBindingRepositoryProvider)
          .saveResolved(
            DeviceBinding(
              deviceId: device.platformDeviceId,
              logicalDeviceId: device.logicalDeviceId,
              platformDeviceId: device.platformDeviceId,
              serialNumber: device.serialNumber?.trim().isNotEmpty == true
                  ? device.serialNumber!.trim()
                  : null,
              profileId: device.profileId,
              capabilityVersion: capabilityVersion,
              deviceName: device.displayName,
              boundAt: DateTime.now(),
              identityStatus: DeviceBindingIdentityStatus.resolved,
            ),
          );
      ref.invalidate(activeDeviceBindingsProvider);
      ref.invalidate(
        deviceBindingByLogicalDeviceProvider(device.logicalDeviceId),
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        'DeviceConnectionCoordinator: failed to persist confirmed binding',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _recordConfirmedConnection(
    DeviceConnectionViewState device,
    OmaoProductId product,
  ) async {
    try {
      await ref
          .read(deviceProductHistoryRepositoryProvider)
          .recordProductConnected(
            product: product,
            connectedAt: DateTime.now(),
            deviceId: device.platformDeviceId,
            deviceName: device.displayName,
          );
    } catch (error, stackTrace) {
      AppLogger().error(
        'DeviceConnectionCoordinator: failed to record product history',
        error: error,
        stackTrace: stackTrace,
      );
    }

    final deviceSn = device.serialNumber?.trim().isNotEmpty == true
        ? device.serialNumber!.trim()
        : device.platformDeviceId.trim();
    if (deviceSn.isEmpty) return;
    try {
      await ref
          .read(deviceHistoryRepositoryProvider)
          .recordConnection(
            deviceSn: deviceSn,
            logicalDeviceId: device.logicalDeviceId,
            platformDeviceId: device.platformDeviceId,
            deviceModel: device.displayName.isNotEmpty
                ? device.displayName
                : null,
          );
      ref.invalidate(hasEverConnectedDeviceProvider);
    } catch (error, stackTrace) {
      AppLogger().error(
        'DeviceConnectionCoordinator: failed to record device history',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}

DeviceConnectionOperationFailure _mapConnectionFailure(
  BleConnectionFailureReason reason,
) => switch (reason) {
  BleConnectionFailureReason.candidateUnavailable =>
    DeviceConnectionOperationFailure.candidateUnavailable,
  BleConnectionFailureReason.incompatibleDevice ||
  BleConnectionFailureReason.identityVerificationFailed ||
  BleConnectionFailureReason.identityResolutionFailed ||
  BleConnectionFailureReason.ambiguousProfile =>
    DeviceConnectionOperationFailure.identityUnconfirmed,
  BleConnectionFailureReason.profileConnectionLimitReached =>
    DeviceConnectionOperationFailure.productConnectionLimitReached,
  _ => DeviceConnectionOperationFailure.connectionFailed,
};
