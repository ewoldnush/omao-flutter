import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bluetooth/ble_connection_manager.dart';
import '../../../../core/bluetooth/ble_device_discovery_service.dart';
import '../../../../core/bluetooth/ble_scanner.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../providers/device_binding_providers.dart';
import '../providers/device_history_providers.dart';
import '../providers/device_product_history_providers.dart';
import '../../domain/models/device_binding.dart';
import 'device_capability_catalog.dart';
import 'device_connection_store.dart';

/// Feature-neutral result of a connection operation.
///
/// Presentation maps these values to product-specific copy; it never needs to
/// interpret BLE exceptions or Profile/GATT details.
enum DeviceConnectionOperationFailure {
  scanFailed,
  candidateUnavailable,
  identityUnconfirmed,
  productMismatch,
  productConnectionLimitReached,
  connectionFailed,
}

/// Device-owned scan and connection operation state.
///
/// Confirmed connection facts remain in [DeviceConnectionStore]. This state
/// deliberately contains only the transient work needed to discover, choose
/// and connect a device.
class DeviceConnectionOperationState {
  const DeviceConnectionOperationState({
    this.candidates = const [],
    this.productIntent,
    this.isDiscovering = false,
    this.didTimeout = false,
    this.awaitingCandidateSelection = false,
    this.pendingSingleCandidate,
    this.connectingPlatformDeviceId,
    this.failure,
  });

  final List<BleDeviceCandidate> candidates;
  final OmaoProductId? productIntent;
  final bool isDiscovering;
  final bool didTimeout;
  final bool awaitingCandidateSelection;
  final BleDeviceCandidate? pendingSingleCandidate;
  final String? connectingPlatformDeviceId;
  final DeviceConnectionOperationFailure? failure;

  bool get isConnecting => connectingPlatformDeviceId != null;
  bool get hasMultipleCandidates => candidates.length > 1;

  DeviceConnectionOperationState copyWith({
    List<BleDeviceCandidate>? candidates,
    Object? productIntent = _unset,
    bool? isDiscovering,
    bool? didTimeout,
    bool? awaitingCandidateSelection,
    Object? pendingSingleCandidate = _unset,
    Object? connectingPlatformDeviceId = _unset,
    Object? failure = _unset,
  }) => DeviceConnectionOperationState(
    candidates: candidates ?? this.candidates,
    productIntent:
        identical(productIntent, _unset)
            ? this.productIntent
            : productIntent as OmaoProductId?,
    isDiscovering: isDiscovering ?? this.isDiscovering,
    didTimeout: didTimeout ?? this.didTimeout,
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
    failure:
        identical(failure, _unset)
            ? this.failure
            : failure as DeviceConnectionOperationFailure?,
  );
}

const _unset = Object();

final deviceConnectionOrchestratorProvider = NotifierProvider<
  DeviceConnectionOrchestrator,
  DeviceConnectionOperationState
>(DeviceConnectionOrchestrator.new);

/// Owns the Feature-neutral scan → confirmed connection → binding lifecycle.
class DeviceConnectionOrchestrator
    extends Notifier<DeviceConnectionOperationState> {
  StreamSubscription<List<BleDeviceCandidate>>? _scanSubscription;
  StreamSubscription<SessionSnapshot>? _sessionSubscription;
  Timer? _singleCandidateTimer;
  Timer? _timeoutTimer;

  @override
  DeviceConnectionOperationState build() {
    _sessionSubscription = ref.read(sessionLifecycleProvider).changes.listen((
      snapshot,
    ) {
      if (!snapshot.isActive) unawaited(_stopForSessionTermination());
    });
    ref.onDispose(() {
      _scanSubscription?.cancel();
      _sessionSubscription?.cancel();
      _singleCandidateTimer?.cancel();
      _timeoutTimer?.cancel();
    });
    return const DeviceConnectionOperationState();
  }

  Future<void> startDiscovery({
    OmaoProductId? productIntent,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final lease = _activeLease;
    if (lease == null) return;
    final registry = ref.read(bleConnectionRegistryProvider);
    await _stopDiscoveryInternal(clearCandidates: true, stopRegistry: false);
    if (!lease.isCurrent) return;
    state = DeviceConnectionOperationState(
      productIntent: productIntent,
      isDiscovering: true,
    );
    _timeoutTimer = Timer(timeout, () {
      if (!lease.isCurrent ||
          !state.isDiscovering ||
          state.candidates.isNotEmpty) {
        return;
      }
      state = state.copyWith(isDiscovering: false, didTimeout: true);
    });
    _scanSubscription = registry
        .discoverDevices(BleScanRequest(timeout: timeout))
        .listen(
          (candidates) => _onCandidates(candidates, lease),
          onError: (Object error, StackTrace _) {
            if (!lease.isCurrent) return;
            state = state.copyWith(
              isDiscovering: false,
              failure: DeviceConnectionOperationFailure.scanFailed,
              productIntent: null,
            );
          },
        );
  }

  Future<void> stopDiscovery() =>
      _stopDiscoveryInternal(clearCandidates: true, stopRegistry: true);

  Future<void> cancelCandidateSelection() async {
    await _stopDiscoveryInternal(clearCandidates: true, stopRegistry: true);
    state = state.copyWith(awaitingCandidateSelection: false);
  }

  Future<void> connectPendingSingleCandidate() async {
    final candidate = state.pendingSingleCandidate;
    if (candidate != null) await connect(candidate);
  }

  Future<void> connect(BleDeviceCandidate candidate) async {
    final lease = _activeLease;
    if (lease == null || state.isConnecting) return;
    final registry = ref.read(bleConnectionRegistryProvider);
    final productIntent = state.productIntent;
    await _stopDiscoveryInternal(
      clearCandidates: false,
      stopRegistry: true,
      preserveRegistryCandidates: true,
    );
    if (!lease.isCurrent) return;
    state = state.copyWith(
      connectingPlatformDeviceId: candidate.device.id,
      awaitingCandidateSelection: false,
      pendingSingleCandidate: null,
      failure: null,
    );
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
      if (!lease.isCurrent) return;
      if (result case BleConnectionFailed(:final reason)) {
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: _mapConnectionFailure(reason),
        );
        return;
      }
      final success = result as BleConnectionSucceeded;
      final logicalDeviceId = success.logicalDeviceId?.trim();
      if (logicalDeviceId == null || logicalDeviceId.isEmpty) {
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.identityUnconfirmed,
        );
        return;
      }
      final connection = registry.connectionOf(logicalDeviceId);
      if (connection == null) {
        await registry.requestDisconnect(logicalDeviceId);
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
      if (productIntent != null && device.product != productIntent) {
        await registry.requestDisconnect(logicalDeviceId);
        state = state.copyWith(
          connectingPlatformDeviceId: null,
          productIntent: null,
          failure: DeviceConnectionOperationFailure.productMismatch,
        );
        return;
      }
      final bindingWrite = await ref
          .read(deviceBindingRepositoryProvider)
          .saveResolved(
            DeviceBinding(
              deviceId: device.platformDeviceId,
              logicalDeviceId: logicalDeviceId,
              platformDeviceId: device.platformDeviceId,
              serialNumber:
                  device.serialNumber?.trim().isNotEmpty == true
                      ? device.serialNumber!.trim()
                      : null,
              profileId: device.profileId,
              capabilityVersion:
                  DeviceCapabilityCatalog.resolve(device.profileId)?.version,
              deviceName: device.displayName,
              boundAt: DateTime.now(),
              identityStatus: DeviceBindingIdentityStatus.resolved,
            ),
          );
      if (!lease.isCurrent) {
        await ref
            .read(deviceBindingRepositoryProvider)
            .deleteIfWriteTokenMatches(
              bindingWrite.logicalDeviceId,
              bindingWrite.writeToken,
            );
        return;
      }
      ref.invalidate(activeDeviceBindingsProvider);
      ref.invalidate(deviceBindingByLogicalDeviceProvider(logicalDeviceId));
      await _recordConnection(device);
      if (!lease.isCurrent) return;
      ref
          .read(deviceConnectionStoreProvider.notifier)
          .selectCurrent(logicalDeviceId);
      state = const DeviceConnectionOperationState();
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
    final store = ref.read(deviceConnectionStoreProvider);
    final isSelected = store.selectedLogicalDeviceId == logicalDeviceId;
    final registry = ref.read(bleConnectionRegistryProvider);
    await registry.requestDisconnect(logicalDeviceId);
    if (isSelected) {
      await registry.stopDiscovery();
      ref.read(deviceConnectionStoreProvider.notifier).selectCurrent(null);
    }
  }

  void selectCurrent(String logicalDeviceId) => ref
      .read(deviceConnectionStoreProvider.notifier)
      .selectCurrent(logicalDeviceId);

  void clearFailure() {
    if (state.failure != null) state = state.copyWith(failure: null);
  }

  SessionLease? get _activeLease =>
      ref.read(sessionLifecycleProvider).activeLease;

  void _onCandidates(List<BleDeviceCandidate> candidates, SessionLease lease) {
    if (!lease.isCurrent) return;
    final sorted = [...candidates]
      ..sort((left, right) => right.device.rssi.compareTo(left.device.rssi));
    state = state.copyWith(
      candidates: sorted,
      pendingSingleCandidate: sorted.length == 1 ? sorted.single : null,
    );
    if (sorted.length > 1) {
      _presentCandidateSelection(sorted);
      return;
    }
    if (sorted.isEmpty || _singleCandidateTimer != null) return;
    _singleCandidateTimer = Timer(const Duration(seconds: 2), () {
      _singleCandidateTimer = null;
      if (!lease.isCurrent ||
          !state.isDiscovering ||
          state.candidates.length != 1) {
        return;
      }
      unawaited(connect(state.candidates.single));
    });
  }

  void _presentCandidateSelection(List<BleDeviceCandidate> candidates) {
    _singleCandidateTimer?.cancel();
    _singleCandidateTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    unawaited(_scanSubscription?.cancel());
    _scanSubscription = null;
    unawaited(
      ref
          .read(bleConnectionRegistryProvider)
          .stopDiscovery(clearCandidates: false),
    );
    state = state.copyWith(
      candidates: candidates,
      isDiscovering: false,
      awaitingCandidateSelection: true,
    );
  }

  Future<void> _stopForSessionTermination() async {
    state = const DeviceConnectionOperationState();
    await _stopDiscoveryInternal(clearCandidates: true, stopRegistry: true);
  }

  Future<void> _stopDiscoveryInternal({
    required bool clearCandidates,
    required bool stopRegistry,
    bool preserveRegistryCandidates = false,
  }) async {
    final subscription = _scanSubscription;
    _scanSubscription = null;
    await subscription?.cancel();
    _singleCandidateTimer?.cancel();
    _singleCandidateTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    if (stopRegistry) {
      await ref
          .read(bleConnectionRegistryProvider)
          .stopDiscovery(clearCandidates: !preserveRegistryCandidates);
    }
    state = state.copyWith(
      isDiscovering: false,
      candidates: clearCandidates ? const [] : state.candidates,
      pendingSingleCandidate: null,
    );
  }

  Future<void> _recordConnection(DeviceConnectionViewState device) async {
    if (device.product != null) {
      await ref
          .read(deviceProductHistoryRepositoryProvider)
          .recordProductConnected(
            product: device.product!,
            connectedAt: DateTime.now(),
            deviceId: device.platformDeviceId,
            deviceName: device.displayName,
          );
    }
    final deviceSn =
        device.serialNumber?.trim().isNotEmpty == true
            ? device.serialNumber!.trim()
            : device.platformDeviceId.trim();
    if (deviceSn.isNotEmpty) {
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
