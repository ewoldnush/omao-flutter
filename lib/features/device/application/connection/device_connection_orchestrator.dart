import 'dart:async';

import 'package:flutter/foundation.dart';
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
import 'device_runtime_catalog.dart';
import 'device_runtime_reducer.dart';
import 'device_runtime_store.dart';
import '../control/device_control_manager.dart';
import '../control/device_control_target.dart';
import '../composition/device_runtime_composition_internal.dart';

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

  /// Builds an opaque candidate reference for Feature presentation tests.
  /// Production discovery references are created only by the coordinator.
  @visibleForTesting
  factory DeviceDiscoveryCandidateRef.forTesting({
    required String candidateId,
    int discoverySessionId = 1,
  }) => DeviceDiscoveryCandidateRef._(
    sessionIdentity: Object(),
    discoverySessionId: discoverySessionId,
    candidateId: candidateId,
  );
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

/// In-process-only delivery ownership produced by an explicit runtime handoff.
final class DeviceTelemetryDeliveryHandoff {
  const DeviceTelemetryDeliveryHandoff._({
    required this.scope,
    required this.leases,
  });

  final DeviceRuntimeScopeToken scope;
  final Map<
    ({String logicalDeviceId, int connectionSessionId}),
    BleTelemetryDeliveryLease
  >
  leases;
}

typedef _DeviceExactSessionKey =
    ({String logicalDeviceId, int connectionSessionId});

/// The confirmed Registry projection needed by Device admission.  Keeping this
/// deliberately small prevents the legacy connection view from becoming a
/// second telemetry/profile fact source.
final class _ConfirmedDeviceConnection {
  const _ConfirmedDeviceConnection(this.managed);

  final BleManagedConnection managed;

  String get logicalDeviceId => managed.logicalDeviceId;
  int get connectionSessionId => managed.connectionSessionId;
  String get displayName => managed.displayName;
  bool get isOutputAvailable => managed.isOutputAvailable;
  String get platformDeviceId => managed.platformDeviceId;
  String? get serialNumber => managed.serialNumber;
  String get profileId => managed.connectionRecord.profileId;
}

sealed class _DeviceAdmissionRequest {
  const _DeviceAdmissionRequest({
    required this.confirmedConnection,
    required this.productIntent,
  });

  final _ConfirmedDeviceConnection confirmedConnection;
  final OmaoProductId? productIntent;
}

final class _InitialConnectionAdmission extends _DeviceAdmissionRequest {
  const _InitialConnectionAdmission({
    required super.confirmedConnection,
    required super.productIntent,
  });
}

final class _RecoveryReplacementAdmission extends _DeviceAdmissionRequest {
  const _RecoveryReplacementAdmission({
    required super.confirmedConnection,
    required super.productIntent,
    required this.replacingSession,
  });

  final _DeviceExactSessionKey replacingSession;
}

sealed class _DeviceAdmissionResult {
  const _DeviceAdmissionResult();
}

final class _DeviceAdmissionCommitted extends _DeviceAdmissionResult {
  const _DeviceAdmissionCommitted({required this.replacedSession});

  final _DeviceExactSessionKey? replacedSession;
}

final class _DeviceAdmissionRejected extends _DeviceAdmissionResult {
  const _DeviceAdmissionRejected(this.reason);

  final _DeviceAdmissionFailure reason;
}

enum _DeviceAdmissionFailure {
  unsupportedProfile,
  productMismatch,
  productConnectionLimitReached,
  inconsistentFrozenFacts,
  replacementNoLongerAllowed,
  telemetryActivationFailed,
}

/// The only Feature-facing entry point for discovery and connection actions.
abstract interface class DeviceConnectionActions {
  Future<void> startDiscovery({OmaoProductId? productIntent});
  Future<void> stopDiscovery();
  Future<void> connectCandidate(DeviceDiscoveryCandidateRef candidate);
  Future<void> cancelCandidateSelection();
  Future<void> disconnect(String logicalDeviceId);
  void resetOperation();
}

/// Device-owned scan and connection operation state.
///
/// Confirmed connection facts remain in the runtime catalog. This state
/// deliberately contains only the transient work needed to discover, choose
/// and connect a device.
class DeviceConnectionOrchestratorState {
  const DeviceConnectionOrchestratorState({
    this.candidates = const [],
    this.productIntent,
    this.isDiscovering = false,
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
    bool? awaitingCandidateSelection,
    Object? pendingSingleCandidate = _unset,
    Object? connectingPlatformDeviceId = _unset,
    Object? connectingDisplayName = _unset,
    Object? completedLogicalDeviceId = _unset,
    Object? discoveryCompletion = _unset,
    Object? failure = _unset,
  }) => DeviceConnectionOrchestratorState(
    candidates: candidates ?? this.candidates,
    productIntent:
        identical(productIntent, _unset)
            ? this.productIntent
            : productIntent as OmaoProductId?,
    isDiscovering: isDiscovering ?? this.isDiscovering,
    awaitingCandidateSelection:
        awaitingCandidateSelection ?? this.awaitingCandidateSelection,
    pendingSingleCandidate:
        identical(pendingSingleCandidate, _unset)
            ? this.pendingSingleCandidate
            : pendingSingleCandidate as BleDeviceCandidate?,
    connectingPlatformDeviceId:
        identical(connectingPlatformDeviceId, _unset)
            ? this.connectingPlatformDeviceId
            : connectingPlatformDeviceId as String?,
    connectingDisplayName:
        identical(connectingDisplayName, _unset)
            ? this.connectingDisplayName
            : connectingDisplayName as String?,
    completedLogicalDeviceId:
        identical(completedLogicalDeviceId, _unset)
            ? this.completedLogicalDeviceId
            : completedLogicalDeviceId as String?,
    discoveryCompletion:
        identical(discoveryCompletion, _unset)
            ? this.discoveryCompletion
            : discoveryCompletion as DeviceDiscoveryCompletionReason?,
    failure:
        identical(failure, _unset)
            ? this.failure
            : failure as DeviceConnectionOperationFailure?,
  );
}

const _unset = Object();

final deviceConnectionCoordinatorProvider = NotifierProvider<
  DeviceConnectionCoordinator,
  DeviceConnectionOrchestratorState
>(DeviceConnectionCoordinator.new);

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
  late final DeviceRuntimeScopeToken _telemetryScope;
  final Map<
    ({String logicalDeviceId, int connectionSessionId}),
    BleTelemetryDeliveryLease
  >
  _telemetryLeases = {};
  final Map<
    ({String logicalDeviceId, int connectionSessionId}),
    StreamSubscription<BleScopedTelemetryDelta>
  >
  _telemetrySubscriptions = {};
  var _telemetryHandoffPrepared = false;
  Timer? _singleCandidateTimer;
  DeviceDiscoveryCandidateRef? _scheduledAutoConnectCandidate;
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
  final Map<OmaoProductId, Map<String, DeviceExactSessionKey>>
  _productConflictFences =
      <OmaoProductId, Map<String, DeviceExactSessionKey>>{};

  @override
  DeviceConnectionOrchestratorState build() {
    _telemetryScope = ref.read(deviceRuntimeScopeProvider);
    final registry = ref.read(bleConnectionRegistryProvider);
    final telemetryStore = ref.read(deviceTelemetryStoreProvider.notifier);
    registry.bindTelemetryScope(_telemetryScope);
    telemetryStore.bindRuntimeScope(_telemetryScope);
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
      _terminalExpiryTimer?.cancel();
      if (_telemetryHandoffPrepared) return;
      for (final subscription in _telemetrySubscriptions.values) {
        unawaited(subscription.cancel());
      }
      _telemetrySubscriptions.clear();
      for (final lease in _telemetryLeases.values) {
        registry.revokeTelemetryDelivery(scope: _telemetryScope, lease: lease);
      }
      _telemetryLeases.clear();
      registry.terminateTelemetryDeliveryScope(_telemetryScope);
      for (final connection in registry.connectionsSnapshot) {
        unawaited(
          registry.requestDisconnect(
            connection.logicalDeviceId,
            expectedConnectionSessionId: connection.connectionSessionId,
          ),
        );
      }
      telemetryStore.clearRuntimeScope(_telemetryScope);
    });
    return const DeviceConnectionOrchestratorState();
  }

  Future<void> startDiscovery({OmaoProductId? productIntent}) async {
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
          .discoverDevices(const BleScanRequest(timeout: Duration(seconds: 10)))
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
      final confirmedConnection = _ConfirmedDeviceConnection(connection);
      final facts = ref
          .read(deviceProfileFactCatalogProvider)
          .resolveConfirmed(confirmedConnection.profileId);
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
      final admission = _admit(
        _InitialConnectionAdmission(
          confirmedConnection: confirmedConnection,
          productIntent: productIntent,
        ),
        facts,
      );
      if (admission case _DeviceAdmissionRejected(:final reason)) {
        // A contradictory confirmed fact for an already admitted exact
        // session must fence its output before asking Registry to disconnect.
        // This keeps the participant/producer stop ordering identical to
        // other target invalidation paths.
        final existing =
            ref
                .read(deviceRuntimeStoreProvider)
                .entriesByLogicalDeviceId[logicalDeviceId]
                ?.snapshot;
        if (existing?.connectionSessionId == connection.connectionSessionId) {
          await ref
              .read(deviceControlManagerProvider)
              .terminateTarget(
                DeviceSignalControlTarget(
                  logicalDeviceId: logicalDeviceId,
                  connectionSessionId: connection.connectionSessionId,
                ),
              );
        }
        await registry.requestDisconnect(
          logicalDeviceId,
          expectedConnectionSessionId: connection.connectionSessionId,
        );
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: _mapAdmissionFailure(reason),
        );
        return;
      }
      // Product-page eligibility is persisted locally before publishing the
      // completed operation. Controller refreshes its history from that
      // completion and must not race an unawaited local write.
      await _recordConfirmedProductHistory(confirmedConnection, facts.product);
      state = DeviceConnectionOrchestratorState(
        completedLogicalDeviceId: logicalDeviceId,
      );
      unawaited(
        _persistConfirmedBinding(confirmedConnection, facts.capability.version),
      );
      unawaited(_recordDeviceConnectionHistory(confirmedConnection));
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

  Future<void> disconnect(String logicalDeviceId) async {
    final runtime =
        ref
            .read(deviceRuntimeStoreProvider)
            .entriesByLogicalDeviceId[logicalDeviceId]
            ?.snapshot;
    if (runtime == null) return;
    final target = DeviceSignalControlTarget(
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: runtime.connectionSessionId,
    );
    // Publish the user's disconnect intent before waiting for the mandatory
    // output safety stop. This keeps every Device consumer informed that the
    // target is no longer operable throughout a potentially slow stop write.
    _applyRuntimeEvent(
      RuntimeConnectionStateUpdated(
        logicalDeviceId: logicalDeviceId,
        connectionSessionId: runtime.connectionSessionId,
        connectionState: DeviceConnectionState.disconnecting,
        displayName: runtime.displayName,
        isOutputAvailable: false,
      ),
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
      // A synchronous Registry rejection means the physical session is still
      // usable. Restore its prior runtime projection instead of leaving the
      // UI in a permanent transition state.
      _applyRuntimeEvent(
        RuntimeConnectionStateUpdated(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: runtime.connectionSessionId,
          connectionState: runtime.connectionState,
          displayName: runtime.displayName,
          isOutputAvailable: runtime.isOutputAvailable,
        ),
      );
      rethrow;
    }
  }

  void resetOperation() {
    _connectionAttemptId += 1;
    state = const DeviceConnectionOrchestratorState();
  }

  SessionLease? get _activeLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  /// The synchronous admission gate.  Profile resolution happens in callers;
  /// no await is permitted from the first fence check through lease activation.
  _DeviceAdmissionResult _admit(
    _DeviceAdmissionRequest request,
    DeviceProfileFacts facts,
  ) {
    if (!_isCurrentTelemetryScope) {
      return const _DeviceAdmissionRejected(
        _DeviceAdmissionFailure.telemetryActivationFailed,
      );
    }
    final connection = request.confirmedConnection;
    final key = (
      logicalDeviceId: connection.logicalDeviceId,
      connectionSessionId: connection.connectionSessionId,
    );
    final registry = ref.read(bleConnectionRegistryProvider);
    final currentConnection = registry.connectionOf(connection.logicalDeviceId);
    if (currentConnection == null ||
        currentConnection.connectionSessionId !=
            connection.connectionSessionId) {
      return const _DeviceAdmissionRejected(
        _DeviceAdmissionFailure.replacementNoLongerAllowed,
      );
    }

    final runtime = ref.read(deviceRuntimeStoreProvider);
    final existingEntry =
        runtime.entriesByLogicalDeviceId[connection.logicalDeviceId];
    final existing = existingEntry?.snapshot;
    final sameSession =
        existing?.connectionSessionId == connection.connectionSessionId;
    _DeviceExactSessionKey? replacedSession;

    if (request case _RecoveryReplacementAdmission(:final replacingSession)) {
      if (existing == null ||
          existing.connectionSessionId !=
              replacingSession.connectionSessionId ||
          existing.connectionState != DeviceConnectionState.reconnecting ||
          !_acceptedSessionKeys.contains(replacingSession) ||
          existingEntry!.admissionProductIntent != request.productIntent) {
        return const _DeviceAdmissionRejected(
          _DeviceAdmissionFailure.replacementNoLongerAllowed,
        );
      }
      replacedSession = replacingSession;
    } else if (sameSession) {
      if (existingEntry!.profileFacts == null ||
          existingEntry.admissionProductIntent != request.productIntent ||
          !_sameProfileFacts(existingEntry.profileFacts!, facts)) {
        return const _DeviceAdmissionRejected(
          _DeviceAdmissionFailure.inconsistentFrozenFacts,
        );
      }
    } else if (existing != null) {
      replacedSession = (
        logicalDeviceId: connection.logicalDeviceId,
        connectionSessionId: existing.connectionSessionId,
      );
    }

    final decision = ref
        .read(deviceConnectionPolicyProvider)
        .evaluateAdmission(
          DeviceConnectionAdmissionInput(
            productIntent: request.productIntent,
            identity: ConfirmedDeviceIdentity(
              isConfirmed: true,
              logicalDeviceId: connection.logicalDeviceId,
              product: facts.product,
            ),
            occupancy: _admissionOccupancy(),
          ),
        );
    if (decision case RejectConnection(:final failure)) {
      return _DeviceAdmissionRejected(switch (failure) {
        DeviceConnectionOperationFailure.productMismatch =>
          _DeviceAdmissionFailure.productMismatch,
        DeviceConnectionOperationFailure.productConnectionLimitReached =>
          _DeviceAdmissionFailure.productConnectionLimitReached,
        _ => _DeviceAdmissionFailure.unsupportedProfile,
      });
    }

    _pendingAdmissionReservations.reserve(
      logicalDeviceId: key.logicalDeviceId,
      connectionSessionId: key.connectionSessionId,
      product: facts.product,
    );
    try {
      if (!_isCurrentTelemetryScope) {
        return const _DeviceAdmissionRejected(
          _DeviceAdmissionFailure.telemetryActivationFailed,
        );
      }
      _acceptedSessionKeys.add(key);
      _applyRuntimeEvent(
        RuntimeConnectionConfirmed(
          logicalDeviceId: connection.logicalDeviceId,
          connectionSessionId: connection.connectionSessionId,
          displayName: connection.displayName,
          isOutputAvailable: connection.isOutputAvailable,
          product: facts.product,
          admissionProductIntent: request.productIntent,
          telemetrySupport: facts.telemetrySupport,
          profileFacts: facts,
        ),
      );
      final committed =
          ref
              .read(deviceRuntimeStoreProvider)
              .entriesByLogicalDeviceId[connection.logicalDeviceId]
              ?.snapshot;
      if (committed?.connectionSessionId != connection.connectionSessionId ||
          !_isCurrentTelemetryScope ||
          !_activateTelemetryDelivery(key)) {
        _acceptedSessionKeys.remove(key);
        _applyRuntimeEvent(
          RuntimeConnectionDisconnected(
            logicalDeviceId: key.logicalDeviceId,
            connectionSessionId: key.connectionSessionId,
            reason: DeviceConnectionUnavailableReason.unknown,
          ),
        );
        ref
            .read(deviceTelemetryStoreProvider.notifier)
            .removeExactSession(
              logicalDeviceId: key.logicalDeviceId,
              connectionSessionId: key.connectionSessionId,
              scope: _telemetryScope,
            );
        return const _DeviceAdmissionRejected(
          _DeviceAdmissionFailure.telemetryActivationFailed,
        );
      }
      if (replacedSession != null && replacedSession != key) {
        _terminateTelemetryForSession(replacedSession);
        _acceptedSessionKeys.remove(replacedSession);
        ref
            .read(deviceTelemetryStoreProvider.notifier)
            .removeOlderSessions(
              logicalDeviceId: key.logicalDeviceId,
              beforeConnectionSessionId: key.connectionSessionId,
              scope: _telemetryScope,
            );
      }
      return _DeviceAdmissionCommitted(replacedSession: replacedSession);
    } finally {
      _pendingAdmissionReservations.release(
        logicalDeviceId: key.logicalDeviceId,
        connectionSessionId: key.connectionSessionId,
      );
    }
  }

  bool get _isCurrentTelemetryScope => identical(
    ref.read(bleConnectionRegistryProvider).currentTelemetryScope,
    _telemetryScope,
  );

  bool _sameProfileFacts(DeviceProfileFacts left, DeviceProfileFacts right) {
    if (left.profileId != right.profileId || left.product != right.product) {
      return false;
    }
    final leftCapability = left.capability;
    final rightCapability = right.capability;
    if (leftCapability.version != rightCapability.version ||
        leftCapability.supportedChannels.length !=
            rightCapability.supportedChannels.length) {
      return false;
    }
    for (
      var index = 0;
      index < leftCapability.supportedChannels.length;
      index += 1
    ) {
      if (leftCapability.supportedChannels[index] !=
          rightCapability.supportedChannels[index]) {
        return false;
      }
    }
    return left.telemetrySupport.sameValueAs(right.telemetrySupport);
  }

  void _onRegistryConnections(List<BleManagedConnection> connections) {
    final bySession = <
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
          _deviceConnectionStateFromBle(connection.state) ==
              DeviceConnectionState.offline) {
        final runtime =
            ref
                .read(deviceRuntimeStoreProvider)
                .entriesByLogicalDeviceId[key.logicalDeviceId]
                ?.snapshot;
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
      _applyRuntimeEvent(
        RuntimeConnectionStateUpdated(
          logicalDeviceId: key.logicalDeviceId,
          connectionSessionId: key.connectionSessionId,
          connectionState: _deviceConnectionStateFromBle(connection.state),
          displayName: connection.displayName,
          isOutputAvailable: connection.isOutputAvailable,
        ),
      );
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
    _terminateTelemetryForSession(key);
    ref
        .read(deviceTelemetryStoreProvider.notifier)
        .removeExactSession(
          logicalDeviceId: key.logicalDeviceId,
          connectionSessionId: key.connectionSessionId,
          scope: _telemetryScope,
        );
  }

  /// Closes the callback before revoking its lease.  Both operations are
  /// exact-session scoped, so a late old callback cannot affect a replacement.
  void _terminateTelemetryForSession(_DeviceExactSessionKey key) {
    final lease = _telemetryLeases.remove(key);
    unawaited(_telemetrySubscriptions.remove(key)?.cancel() ?? Future.value());
    if (lease != null) {
      ref
          .read(bleConnectionRegistryProvider)
          .revokeTelemetryDelivery(scope: _telemetryScope, lease: lease);
    }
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
    final registry = ref.read(bleConnectionRegistryProvider);
    for (final entry in runtimeState.entriesByLogicalDeviceId.values) {
      final current = entry.snapshot;
      final replacements = connections.where(
        (connection) =>
            connection.logicalDeviceId == current.logicalDeviceId &&
            connection.connectionSessionId > current.connectionSessionId &&
            _deviceConnectionStateFromBle(connection.state) ==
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
      final confirmedConnection = _ConfirmedDeviceConnection(replacement);
      final facts = ref
          .read(deviceProfileFactCatalogProvider)
          .resolveConfirmed(confirmedConnection.profileId);
      if (facts == null) {
        unawaited(
          registry.requestDisconnect(
            replacement.logicalDeviceId,
            expectedConnectionSessionId: replacement.connectionSessionId,
          ),
        );
        continue;
      }
      final admission = _admit(
        _RecoveryReplacementAdmission(
          confirmedConnection: confirmedConnection,
          productIntent: entry.admissionProductIntent,
          replacingSession: oldKey,
        ),
        facts,
      );
      if (admission is _DeviceAdmissionRejected) {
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
                logicalDeviceId: oldKey.logicalDeviceId,
                connectionSessionId: oldKey.connectionSessionId,
              ),
            ),
      );
    }
  }

  /// Prepares an explicit same-scope Coordinator handoff. Normal disposal
  /// still terminates telemetry; callers must pass the result to the new
  /// Coordinator before disposing this instance.
  Future<DeviceTelemetryDeliveryHandoff> prepareTelemetryHandoff() async {
    final registry = ref.read(bleConnectionRegistryProvider);
    for (final subscription in _telemetrySubscriptions.values) {
      await subscription.cancel();
    }
    _telemetrySubscriptions.clear();
    final transferred =
        <
          ({String logicalDeviceId, int connectionSessionId}),
          BleTelemetryDeliveryLease
        >{};
    for (final item in _telemetryLeases.entries) {
      final result = registry.transferTelemetryDelivery(
        scope: _telemetryScope,
        from: item.value,
      );
      if (result case BleTelemetryActivated(:final lease)) {
        transferred[item.key] = lease;
      }
    }
    _telemetryLeases
      ..clear()
      ..addAll(transferred);
    _telemetryHandoffPrepared = true;
    return DeviceTelemetryDeliveryHandoff._(
      scope: _telemetryScope,
      leases: Map.unmodifiable(transferred),
    );
  }

  void adoptTelemetryHandoff(DeviceTelemetryDeliveryHandoff handoff) {
    if (!identical(handoff.scope, _telemetryScope)) {
      throw ArgumentError('Telemetry handoff belongs to another runtime scope');
    }
    for (final item in handoff.leases.entries) {
      _telemetryLeases[item.key] = item.value;
      _openTelemetrySubscription(item.key, item.value);
    }
  }

  bool _activateTelemetryDelivery(
    ({String logicalDeviceId, int connectionSessionId}) key,
  ) {
    final registry = ref.read(bleConnectionRegistryProvider);
    final activation = registry.activateTelemetryDelivery(
      scope: _telemetryScope,
      logicalDeviceId: key.logicalDeviceId,
      connectionSessionId: key.connectionSessionId,
    );
    if (activation case BleTelemetryActivated(:final lease)) {
      _telemetryLeases[key] = lease;
      _openTelemetrySubscription(key, lease);
      return true;
    }
    return false;
  }

  void _openTelemetrySubscription(
    ({String logicalDeviceId, int connectionSessionId}) key,
    BleTelemetryDeliveryLease lease,
  ) {
    _telemetrySubscriptions[key]?.cancel();
    _telemetrySubscriptions[key] = ref
        .read(bleConnectionRegistryProvider)
        .openTelemetrySubscription(scope: _telemetryScope, lease: lease)
        .listen(
          (event) => _onTelemetryDelta(lease, event),
          onError: (Object error, StackTrace stackTrace) {
            AppLogger().error(
              'DeviceConnectionCoordinator: telemetry subscription failed',
              error: error,
              stackTrace: stackTrace,
            );
            if (!_isCurrentTelemetryScope ||
                !ref
                    .read(bleConnectionRegistryProvider)
                    .isCurrentTelemetryDeliveryLease(
                      scope: _telemetryScope,
                      lease: lease,
                    )) {
              return;
            }
            _openTelemetrySubscription(key, lease);
          },
        );
  }

  void _onTelemetryDelta(
    BleTelemetryDeliveryLease lease,
    BleScopedTelemetryDelta event,
  ) {
    final delta = event.delta;
    final key = (
      logicalDeviceId: delta.logicalDeviceId,
      connectionSessionId: delta.connectionSessionId,
    );
    if (delta.sourceRevision <= 0 ||
        !_isCurrentTelemetryScope ||
        !identical(event.scope, _telemetryScope) ||
        !identical(_telemetryLeases[key], lease) ||
        !ref
            .read(bleConnectionRegistryProvider)
            .isCurrentTelemetryDeliveryLease(
              scope: _telemetryScope,
              lease: lease,
            ) ||
        !_acceptedSessionKeys.contains(key)) {
      return;
    }
    final entry =
        ref.read(deviceRuntimeStoreProvider).entriesByLogicalDeviceId[key
            .logicalDeviceId];
    final facts = entry?.profileFacts;
    if (entry?.snapshot.connectionSessionId != key.connectionSessionId ||
        facts == null) {
      return;
    }
    final patch = const DeviceTelemetryFactMapper().mapPatch(
      deviceInfo: delta.deviceInfoDelta,
      profile: facts,
      sourceRevision: delta.sourceRevision,
    );
    if (!_isCurrentTelemetryScope ||
        !ref
            .read(bleConnectionRegistryProvider)
            .isCurrentTelemetryDeliveryLease(
              scope: _telemetryScope,
              lease: lease,
            )) {
      return;
    }
    ref
        .read(deviceTelemetryStoreProvider.notifier)
        .applyPatch(
          logicalDeviceId: key.logicalDeviceId,
          connectionSessionId: key.connectionSessionId,
          patch: patch,
          scope: _telemetryScope,
        );
    _acknowledgeTelemetry(lease, delta.sourceRevision);
  }

  void _acknowledgeTelemetry(
    BleTelemetryDeliveryLease lease,
    int sourceRevision,
  ) {
    ref
        .read(bleConnectionRegistryProvider)
        .acknowledgeTelemetryDelivery(
          scope: _telemetryScope,
          lease: lease,
          sourceRevision: sourceRevision,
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
    final next = reducer.reduce(
      current: store.state,
      event: event,
      now: ref.read(deviceRuntimeClockProvider).now,
    );
    _activateProductConflictFences(next);
    store.replace(next);
    _releaseResolvedProductConflictFences(next);
    _scheduleTerminalExpiry();
  }

  void _activateProductConflictFences(DeviceRuntimeState state) {
    final entries = _entriesByProduct(state);
    final limits =
        ref.read(deviceConnectionPolicyProvider).maxActiveConnectionsByProduct;
    final manager = ref.read(deviceControlManagerProvider);
    for (final item in entries.entries) {
      if (item.value.length <= (limits[item.key] ?? 1)) continue;
      final fence = _productConflictFences.putIfAbsent(
        item.key,
        () => <String, DeviceExactSessionKey>{},
      );
      final newlyConflicted = <DeviceExactSessionKey>[];
      for (final key in _controlKeys(item.value)) {
        if (fence.containsKey(key.value)) continue;
        fence[key.value] = key;
        newlyConflicted.add(key);
      }
      if (newlyConflicted.isNotEmpty) {
        manager.setProductConflictFence(keys: newlyConflicted, active: true);
      }
    }
  }

  void _releaseResolvedProductConflictFences(DeviceRuntimeState state) {
    final entries = _entriesByProduct(state);
    final limits =
        ref.read(deviceConnectionPolicyProvider).maxActiveConnectionsByProduct;
    final manager = ref.read(deviceControlManagerProvider);
    for (final product in _productConflictFences.keys.toList()) {
      final snapshots = entries[product] ?? const <DeviceRuntimeSnapshot>[];
      if (snapshots.length > (limits[product] ?? 1)) continue;
      final fence = _productConflictFences.remove(product)!;
      manager.setProductConflictFence(keys: fence.values, active: false);
    }
  }

  Map<OmaoProductId, List<DeviceRuntimeSnapshot>> _entriesByProduct(
    DeviceRuntimeState state,
  ) {
    final result = <OmaoProductId, List<DeviceRuntimeSnapshot>>{};
    for (final entry in state.entriesByLogicalDeviceId.values) {
      final snapshot = entry.snapshot;
      final product = snapshot.product;
      if (product != null) {
        result
            .putIfAbsent(product, () => <DeviceRuntimeSnapshot>[])
            .add(snapshot);
      }
    }
    return result;
  }

  Iterable<DeviceExactSessionKey> _controlKeys(
    Iterable<DeviceRuntimeSnapshot> snapshots,
  ) => snapshots.map(
    (snapshot) => DeviceExactSessionKey(
      logicalDeviceId: snapshot.logicalDeviceId,
      connectionSessionId: snapshot.connectionSessionId,
    ),
  );

  void _scheduleTerminalExpiry() {
    _terminalExpiryTimer?.cancel();
    final terminals =
        ref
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
    final productIntent = state.productIntent;
    final scopedCandidates =
        productIntent == null
            ? candidates
            : candidates
                .where(
                  (candidate) =>
                      candidate.candidateProducts.contains(productIntent),
                )
                .toList(growable: false);
    final uniqueByPlatformId = <String, BleDeviceCandidate>{
      for (final candidate in scopedCandidates) candidate.device.id: candidate,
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
    final sorted =
        uniqueByPlatformId.values.toList()..sort((left, right) {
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
        final raw =
            state.candidates
                .where(
                  (item) => identical(
                    _refsByPlatformId[item.device.id],
                    candidate.ref,
                  ),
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
      final rawCandidate =
          state.candidates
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
    _ConfirmedDeviceConnection device,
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
              serialNumber:
                  device.serialNumber?.trim().isNotEmpty == true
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

  Future<void> _recordConfirmedProductHistory(
    _ConfirmedDeviceConnection device,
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
  }

  Future<void> _recordDeviceConnectionHistory(
    _ConfirmedDeviceConnection device,
  ) async {
    final deviceSn =
        device.serialNumber?.trim().isNotEmpty == true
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
            deviceModel:
                device.displayName.isNotEmpty ? device.displayName : null,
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
  BleConnectionFailureReason
      .ambiguousProfile => DeviceConnectionOperationFailure.identityUnconfirmed,
  BleConnectionFailureReason.profileConnectionLimitReached =>
    DeviceConnectionOperationFailure.productConnectionLimitReached,
  _ => DeviceConnectionOperationFailure.connectionFailed,
};

/// Core-state translation belongs to the Coordinator boundary: no public
/// compatibility mapper is exposed to Features.
DeviceConnectionState _deviceConnectionStateFromBle(BleConnectionState state) =>
    switch (state) {
      BleConnectionState.disconnected ||
      BleConnectionState.degraded => DeviceConnectionState.offline,
      BleConnectionState.connecting ||
      BleConnectionState.discovering => DeviceConnectionState.connecting,
      BleConnectionState.ready => DeviceConnectionState.ready,
      BleConnectionState.reconnecting => DeviceConnectionState.reconnecting,
      BleConnectionState.disconnecting => DeviceConnectionState.disconnecting,
    };

DeviceConnectionOperationFailure _mapAdmissionFailure(
  _DeviceAdmissionFailure failure,
) => switch (failure) {
  _DeviceAdmissionFailure.unsupportedProfile =>
    DeviceConnectionOperationFailure.unsupportedProfile,
  _DeviceAdmissionFailure.productMismatch =>
    DeviceConnectionOperationFailure.productMismatch,
  _DeviceAdmissionFailure.productConnectionLimitReached =>
    DeviceConnectionOperationFailure.productConnectionLimitReached,
  _DeviceAdmissionFailure.inconsistentFrozenFacts ||
  _DeviceAdmissionFailure.replacementNoLongerAllowed ||
  _DeviceAdmissionFailure.telemetryActivationFailed =>
    DeviceConnectionOperationFailure.connectionFailed,
};
