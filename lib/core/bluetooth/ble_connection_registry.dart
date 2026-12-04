import 'dart:async';
import 'dart:collection';

import '../logging/app_logger.dart';
import 'ble_connection_manager.dart';
import 'ble_device_discovery_service.dart';
import 'ble_device_output_router.dart';
import 'ble_logical_device_id_factory.dart';
import 'ble_output_stop_registry.dart';
import 'ble_device_profile.dart';
import 'ble_device_session.dart';
import 'ble_platform_device_identity.dart';
import 'ble_scanner.dart';
import 'ble_signal_transport.dart';
import 'models/ble_device.dart';

/// The proof used to bind a Profile-confirmed connection to a logical device.
///
/// Platform identifiers are suitable for Profiles whose platform address or
/// peer identifier is the approved identity. A serial-number proof is read
/// from the Profile-confirmed Device Information characteristic (`2A25`).
enum BleLogicalDeviceIdentityType { platformDeviceId, serialNumber }

/// Stable identity resolved from the facts of a Profile-confirmed connection.
///
/// [logicalDeviceId] is the Registry key. [platformDeviceId] remains available
/// for platform-specific operations and diagnostics even when a Profile uses a
/// serial number as its logical identity.
class BleLogicalDeviceIdentity {
  const BleLogicalDeviceIdentity({
    required this.logicalDeviceId,
    required this.platformDeviceId,
    required this.type,
  });

  final String logicalDeviceId;
  final String platformDeviceId;
  final BleLogicalDeviceIdentityType type;
}

/// Resolves a stable, feature-safe logical device identity after a Profile
/// Session has been confirmed. The registry deliberately does not depend on a
/// database or device-record implementation.
abstract interface class BleLogicalDeviceIdentityResolver {
  Future<BleLogicalDeviceIdentity> resolve(
    BleConfirmedDeviceConnection connection,
  );
}

/// Product identity policy derived exclusively from a confirmed Profile.
///
/// The scanner preserves the active adapter's Android MAC, iOS advertised MAC
/// (when supplied), or iOS system BLE identifier in [BleDevice.id]. Profiles
/// that declare serial-number identity instead require the manager to provide
/// the confirmed, non-empty `2A25` value.
class BleProfileConfirmedDeviceIdentityResolver
    implements BleLogicalDeviceIdentityResolver {
  const BleProfileConfirmedDeviceIdentityResolver({
    BleLogicalDeviceIdFactory logicalDeviceIdFactory =
        const BleLogicalDeviceIdFactory(),
  }) : _logicalDeviceIdFactory = logicalDeviceIdFactory;

  final BleLogicalDeviceIdFactory _logicalDeviceIdFactory;

  @override
  Future<BleLogicalDeviceIdentity> resolve(
    BleConfirmedDeviceConnection connection,
  ) async {
    final platformIdentity = BlePlatformDeviceIdentity.fromPlatformId(
      connection.platformDeviceId,
    );
    final platformDeviceId = platformIdentity.value;

    switch (connection.profile.configuration.recoveryIdentityStrategy) {
      case BleRecoveryIdentityStrategy.platformDeviceId:
        return BleLogicalDeviceIdentity(
          logicalDeviceId: _logicalDeviceIdFactory.forPlatformDeviceId(
            platformDeviceId,
          ),
          platformDeviceId: platformDeviceId,
          type: BleLogicalDeviceIdentityType.platformDeviceId,
        );
      case BleRecoveryIdentityStrategy.serialNumber:
        final serialNumber = connection.serialNumber?.trim();
        if (serialNumber == null || serialNumber.isEmpty) {
          throw StateError('Profile-confirmed connection has no serial number');
        }
        return BleLogicalDeviceIdentity(
          logicalDeviceId: _logicalDeviceIdFactory.forSerialNumber(
            profileId: connection.profile.id,
            serialNumber: serialNumber,
            casePolicy: connection.profile.configuration.serialNumberCasePolicy,
          ),
          platformDeviceId: platformDeviceId,
          type: BleLogicalDeviceIdentityType.serialNumber,
        );
    }
  }
}

/// Neutral facts available after a Profile-confirmed connection.
class BleConfirmedDeviceConnection {
  const BleConfirmedDeviceConnection({
    required this.candidate,
    required this.device,
    required this.profile,
    required this.connectionSessionId,
    this.serialNumber,
  });

  final BleDeviceCandidate candidate;
  final BleDevice device;
  final BleDeviceProfile profile;
  final int connectionSessionId;

  /// The Profile-confirmed `2A25` value, when its identity policy requires it.
  final String? serialNumber;

  String get platformDeviceId => device.id;
}

/// Product policy for the number of simultaneously managed devices sharing a
/// Profile. Protocol Profiles themselves must not own this policy.
abstract interface class BleProfileConnectionPolicy {
  int maxActiveConnections(String profileId);
}

/// Current product default: every Profile admits one connected/reconnecting
/// logical device. Callers may configure a different limit for a Profile.
class FixedBleProfileConnectionPolicy implements BleProfileConnectionPolicy {
  FixedBleProfileConnectionPolicy({
    Map<String, int> limits = const <String, int>{},
    this.defaultMaximum = 1,
  }) : _limits = Map<String, int>.unmodifiable(limits) {
    if (defaultMaximum < 1 || _limits.values.any((limit) => limit < 1)) {
      throw ArgumentError.value(
        limits,
        'limits',
        'Profile connection limits must be at least one',
      );
    }
  }

  final Map<String, int> _limits;
  final int defaultMaximum;

  @override
  int maxActiveConnections(String profileId) =>
      _limits[profileId] ?? defaultMaximum;
}

/// Contract of one independently managed physical-device connection.
///
/// The current [BleConnectionManager] is the single-device predecessor of
/// this contract. Registry tests and the future extracted implementation use
/// this narrow boundary so Registry never reaches into GATT/session details.
abstract interface class BleRegistryDeviceConnectionManager {
  Stream<BleConnectionState> get connectionStateStream;
  Stream<Map<String, dynamic>> get deviceInfoStream;
  BleConnectionState get connectionState;
  BleDeviceProfile? get activeProfile;
  int get connectionSessionId;
  String? get deviceSerialNumber;
  Map<String, dynamic> get deviceInfoSnapshot;
  BleDeviceOutputTransport get outputTransport;
  bool get hasConnectionIntent;

  Future<BleDeviceProfile> connectDiscoveredDevice(
    BleDiscoveredDevice discoveredDevice, {
    required BleConnectionRequest request,
  });
  Future<void> requestDisconnect({BleDisconnectReason reason});
  Future<void> dispose();
}

typedef BleRegistryManagerFactory =
    BleRegistryDeviceConnectionManager Function();

/// Schedules one Registry-owned discovery deadline.
typedef BleDiscoveryDeadlineTimer =
    Timer Function(Duration duration, void Function() callback);

/// A Core-only fact about the exact Router target owned by one Registry Entry.
///
/// It deliberately contains no business lease, producer, or UI state. Feature
/// code consumes this stream to create and invalidate its own control domain.
sealed class BleOutputTargetLifecycleEvent {
  const BleOutputTargetLifecycleEvent(this.target);

  final BleDeviceOutputTarget target;
}

final class BleOutputTargetReady extends BleOutputTargetLifecycleEvent {
  const BleOutputTargetReady(super.target);
}

enum BleOutputTargetInvalidationReason {
  disconnected,
  degraded,
  replaced,
  terminated,
}

final class BleOutputTargetInvalidated extends BleOutputTargetLifecycleEvent {
  const BleOutputTargetInvalidated(super.target, this.reason);

  final BleOutputTargetInvalidationReason reason;
}

/// Exact-session terminal fact emitted before Registry removes that session
/// from [watchConnections]. Device maps this Core reason to its business
/// availability reason without inferring it from a missing snapshot.
enum BleConnectionTerminationReason {
  userDisconnected,
  recoveryExhausted,
  adapterUnavailable,
  transportFailed,
  linkLost,
  unknown,
}

final class BleConnectionTerminated {
  const BleConnectionTerminated({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.reason,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final BleConnectionTerminationReason reason;
}

/// Immutable telemetry fact emitted for one exact physical BLE session.
///
/// The Registry assigns [sourceRevision] at the first synchronous boundary
/// after receiving telemetry. Delivery replay preserves that value.
final class BleTelemetryDelta {
  BleTelemetryDelta({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.sourceRevision,
    required Map<String, Object?> deviceInfoDelta,
  }) : deviceInfoDelta = Map.unmodifiable(Map.from(deviceInfoDelta)) {
    if (connectionSessionId <= 0 || sourceRevision <= 0) {
      throw ArgumentError('Telemetry session and revision must be positive');
    }
  }

  final String logicalDeviceId;
  final int connectionSessionId;
  final int sourceRevision;
  final Map<String, Object?> deviceInfoDelta;
}

/// A telemetry delta coupled to the opaque runtime scope that owns it.
final class BleScopedTelemetryDelta {
  const BleScopedTelemetryDelta({required this.scope, required this.delta});

  final Object scope;
  final BleTelemetryDelta delta;
}

/// Exact-session delivery authority issued by [BleConnectionRegistry].
final class BleTelemetryDeliveryLease {
  BleTelemetryDeliveryLease._({
    required this.identity,
    required this.logicalDeviceId,
    required this.connectionSessionId,
  });

  final Object identity;
  final String logicalDeviceId;
  final int connectionSessionId;

  /// Builds an opaque lease for a Registry fake. Production leases are only
  /// issued by [BleConnectionRegistry.activateTelemetryDelivery].
  factory BleTelemetryDeliveryLease.testing({
    required String logicalDeviceId,
    required int connectionSessionId,
  }) => BleTelemetryDeliveryLease._(
    identity: Object(),
    logicalDeviceId: logicalDeviceId,
    connectionSessionId: connectionSessionId,
  );
}

sealed class BleTelemetryActivation {
  const BleTelemetryActivation();
}

final class BleTelemetryActivated extends BleTelemetryActivation {
  const BleTelemetryActivated(this.lease);

  final BleTelemetryDeliveryLease lease;
}

enum BleTelemetryActivationRejection {
  scopeMismatch,
  sessionUnavailable,
  deliveryRevoked,
}

final class BleTelemetryActivationRejected extends BleTelemetryActivation {
  const BleTelemetryActivationRejected(this.reason);

  final BleTelemetryActivationRejection reason;
}

/// Context required to record a Registry-owned connection without reaching
/// into a per-device Manager. Identity and telemetry remain on the enclosing
/// [BleManagedConnection].
class BleConnectionRecordContext {
  const BleConnectionRecordContext({
    required this.profileId,
    required this.connectionSessionId,
    required this.connectedAt,
  });

  final String profileId;
  final int connectionSessionId;
  final DateTime connectedAt;
}

/// Read-only, feature-safe projection of one managed logical device.
class BleManagedConnection {
  BleManagedConnection({
    required this.logicalDeviceId,
    required this.platformDeviceId,
    required this.identityType,
    required this.connectionSessionId,
    required this.state,
    required this.displayName,
    required this.isOutputAvailable,
    required Map<String, dynamic> deviceInfo,
    required this.serialNumber,
    required this.connectionRecord,
    this.lastFailureReason,
  }) : deviceInfo = Map<String, dynamic>.unmodifiable(deviceInfo);

  final String logicalDeviceId;
  final String platformDeviceId;
  final BleLogicalDeviceIdentityType identityType;
  final int connectionSessionId;
  final BleConnectionState state;
  final String displayName;
  final bool isOutputAvailable;

  /// Latest Profile-confirmed telemetry for this logical device only.
  final Map<String, dynamic> deviceInfo;
  final String? serialNumber;
  final BleConnectionRecordContext connectionRecord;
  final BleConnectionFailureReason? lastFailureReason;

  BleManagedConnection copyWith({
    int? connectionSessionId,
    BleConnectionState? state,
    String? displayName,
    bool? isOutputAvailable,
    Map<String, dynamic>? deviceInfo,
    String? serialNumber,
    BleConnectionRecordContext? connectionRecord,
    BleConnectionFailureReason? lastFailureReason,
    bool clearFailureReason = false,
  }) => BleManagedConnection(
    logicalDeviceId: logicalDeviceId,
    platformDeviceId: platformDeviceId,
    identityType: identityType,
    connectionSessionId: connectionSessionId ?? this.connectionSessionId,
    state: state ?? this.state,
    displayName: displayName ?? this.displayName,
    isOutputAvailable: isOutputAvailable ?? this.isOutputAvailable,
    deviceInfo: deviceInfo ?? this.deviceInfo,
    serialNumber: serialNumber ?? this.serialNumber,
    connectionRecord: connectionRecord ?? this.connectionRecord,
    lastFailureReason:
        clearFailureReason ? null : lastFailureReason ?? this.lastFailureReason,
  );
}

/// One fact emitted by a shared Registry discovery session.
sealed class BleDiscoveryEvent {
  const BleDiscoveryEvent();
}

class BleDiscoveryCandidates extends BleDiscoveryEvent {
  const BleDiscoveryCandidates(this.candidates);

  final List<BleDeviceCandidate> candidates;
}

enum BleDiscoveryCompletionReason { completed, timedOut }

class BleDiscoveryCompleted extends BleDiscoveryEvent {
  const BleDiscoveryCompleted(this.reason);

  final BleDiscoveryCompletionReason reason;
}

enum BleDiscoveryFailure { startFailed, scanFailed }

class BleDiscoveryFailed extends BleDiscoveryEvent {
  const BleDiscoveryFailed(this.failure);

  final BleDiscoveryFailure failure;
}

/// Core BLE multi-device facade.
///
/// It owns the shared discovery cache and routes lifecycle operations to one
/// manager per logical device. It does not expose Profile/GATT/payload facts
/// to features, and it never performs signal arbitration.
///
/// Values issued by this allocator are the Registry's public physical-session
/// identity. They deliberately outlive individual Managers: a new Manager can
/// restart its private transport session counter at one without colliding with
/// a target, grant, telemetry lease, or stop record from an old Manager.
class BleRegistryConnectionSessionAllocator {
  final Map<String, int> _lastIssuedByLogicalDeviceId = <String, int>{};

  int issue(String logicalDeviceId) {
    final next = (_lastIssuedByLogicalDeviceId[logicalDeviceId] ?? 0) + 1;
    _lastIssuedByLogicalDeviceId[logicalDeviceId] = next;
    return next;
  }
}

class BleConnectionRegistry {
  BleConnectionRegistry({
    required BleDeviceDiscovery discoveryService,
    required BleRegistryManagerFactory managerFactory,
    required BleLogicalDeviceIdentityResolver identityResolver,
    BleDeviceOutputRouter? outputRouter,
    BleOutputStopRegistry? outputStopRegistry,
    BleProfileConnectionPolicy? profileConnectionPolicy,
    String? Function(String profileId)? connectionGroupForProfile,
    BleDiscoveryDeadlineTimer? discoveryDeadlineTimer,
    BleRegistryConnectionSessionAllocator? connectionSessionAllocator,
  }) : _discoveryService = discoveryService,
       _managerFactory = managerFactory,
       _identityResolver = identityResolver,
       _outputRouter = outputRouter ?? BleDeviceOutputRouter(),
       _outputStopRegistry = outputStopRegistry ?? BleOutputStopRegistry(),
       _ownsOutputRouter = outputRouter == null,
       _connectionGroupForProfile = connectionGroupForProfile,
       _discoveryDeadlineTimer = discoveryDeadlineTimer ?? Timer.new,
       _connectionSessionAllocator =
           connectionSessionAllocator ??
           BleRegistryConnectionSessionAllocator(),
       _profileConnectionPolicy =
           profileConnectionPolicy ?? FixedBleProfileConnectionPolicy();

  final BleDeviceDiscovery _discoveryService;
  final BleRegistryManagerFactory _managerFactory;
  final BleLogicalDeviceIdentityResolver _identityResolver;
  final BleDeviceOutputRouter _outputRouter;
  final BleOutputStopRegistry _outputStopRegistry;
  final bool _ownsOutputRouter;
  final BleProfileConnectionPolicy _profileConnectionPolicy;
  final String? Function(String profileId)? _connectionGroupForProfile;
  final BleDiscoveryDeadlineTimer _discoveryDeadlineTimer;
  final BleRegistryConnectionSessionAllocator _connectionSessionAllocator;

  final Map<String, BleDiscoveredDevice> _discoveredDevices =
      <String, BleDiscoveredDevice>{};
  final Expando<BleDiscoveredDevice> _issuedCandidates =
      Expando<BleDiscoveredDevice>('registry candidate');
  final Map<String, _PendingConnection> _pending =
      <String, _PendingConnection>{};
  final Map<String, _PendingPlatformConnection> _pendingByPlatformDeviceId =
      <String, _PendingPlatformConnection>{};
  final Map<String, _ManagedEntry> _entries = <String, _ManagedEntry>{};
  final Map<String, List<_ProfileSlot>> _profileSlots =
      <String, List<_ProfileSlot>>{};
  final _connectionsController =
      StreamController<List<BleManagedConnection>>.broadcast();
  StreamController<BleDiscoveryEvent>? _discoveryController;
  final _outputTargetLifecycleController =
      StreamController<BleOutputTargetLifecycleEvent>.broadcast();
  final _terminationController =
      StreamController<BleConnectionTerminated>.broadcast();

  StreamSubscription<List<BleDiscoveredDevice>>? _discoverySub;
  BleScanRequest? _activeScanRequest;
  Completer<void>? _discoveryDone;
  Timer? _discoveryDeadline;
  bool _discoveryTerminal = false;
  int _nextDiscoverySessionId = 0;
  int? _activeDiscoverySessionId;
  int _discoveryListeners = 0;
  int _recoveryDiscoveryClaims = 0;
  int _nextOperationId = 0;
  bool _disposed = false;
  Object? _currentTelemetryScope;
  final Set<Object> _terminatedTelemetryScopes = <Object>{};

  /// Identity-only fence used by Device before synchronous admission commits.
  Object? get currentTelemetryScope => _currentTelemetryScope;

  /// Binds the Registry's telemetry delivery boundary to one Device runtime.
  ///
  /// The scope is intentionally compared only by object identity. Rebinding a
  /// live Registry is rejected so an old account/coordinator cannot consume
  /// telemetry from a replacement runtime.
  void bindTelemetryScope(Object scope) {
    if (_currentTelemetryScope != null &&
        !identical(_currentTelemetryScope, scope)) {
      throw StateError('Telemetry scope is already bound');
    }
    _currentTelemetryScope = scope;
  }

  /// Joins the current shared discovery session or starts one for [request].
  ///
  /// Every session emits at most one typed terminal event before its stream
  /// closes. Cancelling a caller's subscription is not a terminal fact.
  Stream<BleDiscoveryEvent> discoverDevices(BleScanRequest request) {
    _ensureNotDisposed();
    late final StreamController<BleDiscoveryEvent> client;
    StreamSubscription<BleDiscoveryEvent>? sessionSubscription;
    var joined = false;
    var released = false;
    var cancelled = false;
    var sessionEnded = false;

    Future<void> release() async {
      if (!joined || released) return;
      released = true;
      await _releaseDiscovery();
    }

    Future<void> start() async {
      try {
        await _acquireDiscovery(
          request,
          allowActiveRequestReuse: _recoveryDiscoveryClaims > 0,
          onSessionAvailable: (session) {
            joined = true;
            sessionSubscription = session.stream.listen(
              client.add,
              onDone: () {
                sessionEnded = true;
                unawaited(client.close());
              },
            );
          },
          onSnapshot:
              () => client.add(BleDiscoveryCandidates(_candidateSnapshot())),
        );
        if (cancelled || sessionEnded) {
          await sessionSubscription?.cancel();
          await release();
          return;
        }
      } catch (error, stackTrace) {
        AppLogger().error(
          'BleConnectionRegistry: failed to start discovery',
          error: error,
          stackTrace: stackTrace,
        );
        await release();
        if (!joined && !cancelled && !client.isClosed) {
          client.add(const BleDiscoveryFailed(BleDiscoveryFailure.startFailed));
          await client.close();
        }
      }
    }

    client = StreamController<BleDiscoveryEvent>(
      onListen: () => unawaited(start()),
      onCancel: () async {
        cancelled = true;
        await sessionSubscription?.cancel();
        await release();
      },
    );
    return client.stream;
  }

  /// Stops discovery. A selected candidate can be retained briefly while its
  /// Profile-confirmed connection is being established.
  Future<void> stopDiscovery({bool clearCandidates = true}) =>
      _stopDiscovery(clearCandidates: clearCandidates);

  /// Connects a feature-selected discovery candidate.
  ///
  /// Concurrent requests for the same [BleDeviceCandidate.device] reuse the
  /// first pending operation. Its request owns the connection policy; callers
  /// receive the same result and Registry never creates a second platform
  /// connection or Manager for one platform device ID.
  ///
  /// A Profile limit is reserved before the platform connection when the
  /// advertisement has exactly one candidate Profile. Ambiguous candidates
  /// acquire their slot only after GATT confirmation.
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) {
    _ensureNotDisposed();
    final discovered = _issuedCandidates[candidate];
    if (discovered == null) {
      return Future<BleConnectionResult>.value(
        BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.candidateUnavailable,
        ),
      );
    }

    final pending = _pendingByPlatformDeviceId[candidate.device.id];
    if (pending != null) return pending.result;

    final pendingOperation = _PendingPlatformConnection();
    _pendingByPlatformDeviceId[candidate.device.id] = pendingOperation;
    pendingOperation.result = _connectCandidateWithPlatformDeviceLock(
      candidate: candidate,
      discovered: discovered,
      request: request,
      platformDeviceId: candidate.device.id,
      pendingOperation: pendingOperation,
    );
    return pendingOperation.result;
  }

  Future<BleConnectionResult> _connectCandidateWithPlatformDeviceLock({
    required BleDeviceCandidate candidate,
    required BleDiscoveredDevice discovered,
    required BleConnectionRequest request,
    required String platformDeviceId,
    required _PendingPlatformConnection pendingOperation,
  }) async {
    try {
      return await _connectCandidate(
        candidate: candidate,
        discovered: discovered,
        request: request,
      );
    } finally {
      if (identical(
        _pendingByPlatformDeviceId[platformDeviceId],
        pendingOperation,
      )) {
        _pendingByPlatformDeviceId.remove(platformDeviceId);
      }
    }
  }

  Future<BleConnectionResult> _connectCandidate({
    required BleDeviceCandidate candidate,
    required BleDiscoveredDevice discovered,
    required BleConnectionRequest request,
  }) async {
    await _stopDiscovery(clearCandidates: false);
    final existing = _disconnectedEntryForPlatformDeviceId(candidate.device.id);
    if (existing != null) {
      return _reconnectKnownCandidate(
        entry: existing,
        candidate: candidate,
        discovered: discovered,
        request: request,
      );
    }
    final operationId = 'pending-${++_nextOperationId}';
    final uniqueProfile =
        discovered.candidateProfiles.length == 1
            ? discovered.candidateProfiles.single
            : null;
    if (uniqueProfile != null &&
        !_reserveProfile(uniqueProfile.id, operationId)) {
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.profileConnectionLimitReached,
      );
    }

    final BleRegistryDeviceConnectionManager manager;
    try {
      manager = _managerFactory();
      if (manager case final BleRecoveryCandidateLocatorBindable bindable) {
        bindable.bindRecoveryCandidateLocator(_locateRecoveryCandidate);
      }
    } catch (_) {
      _releaseProfileSlotForOperation(operationId);
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.operationFailed,
      );
    }
    final operation = _PendingConnection(
      id: operationId,
      candidate: candidate,
      discovered: discovered,
      request: request,
      manager: manager,
      telemetryScope: _currentTelemetryScope,
    );
    _pending[operation.id] = operation;

    try {
      final profile = await operation.manager.connectDiscoveredDevice(
        discovered,
        request: request,
      );
      if (operation.telemetryScope != null &&
          _terminatedTelemetryScopes.contains(operation.telemetryScope)) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.cancelled,
        );
      }
      if (!_isPendingCurrent(operation)) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.cancelled,
        );
      }

      if (!_claimConfirmedProfile(operation, profile.id)) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.profileConnectionLimitReached,
        );
      }

      final BleLogicalDeviceIdentity identity;
      try {
        identity = await _identityResolver.resolve(
          BleConfirmedDeviceConnection(
            candidate: candidate,
            device: discovered.device,
            profile: profile,
            connectionSessionId: operation.manager.connectionSessionId,
            serialNumber: operation.manager.deviceSerialNumber,
          ),
        );
      } catch (_) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.identityResolutionFailed,
        );
      }
      if (!_isPendingCurrent(operation) ||
          identity.logicalDeviceId.isEmpty ||
          identity.platformDeviceId.isEmpty) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.identityResolutionFailed,
        );
      }

      if (_entries.containsKey(identity.logicalDeviceId)) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.logicalDeviceAlreadyManaged,
        );
      }

      final connectionSessionId = _connectionSessionAllocator.issue(
        identity.logicalDeviceId,
      );
      final target = BleDeviceOutputTarget(
        logicalDeviceId: identity.logicalDeviceId,
        connectionSessionId: connectionSessionId,
      );
      try {
        await _outputRouter.registerReadySession(
          target: target,
          profile: profile,
          transport: operation.manager.outputTransport,
        );
      } catch (_) {
        await _closePending(operation);
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.routerRegistrationFailed,
        );
      }

      final entry = _ManagedEntry(
        identity: identity,
        candidate: candidate,
        request: request,
        manager: operation.manager,
        profileId: profile.id,
        target: target,
        connectionSessionId: connectionSessionId,
        managerConnectionSessionId: operation.manager.connectionSessionId,
        state: BleConnectionState.ready,
        telemetryScope: _currentTelemetryScope,
      );
      entry.subscription = entry.manager.connectionStateStream.listen(
        (state) => unawaited(_handleManagerState(entry, state)),
      );
      entry.telemetrySubscription = entry.manager.deviceInfoStream.listen(
        (deviceInfo) => _handleManagerTelemetry(entry, deviceInfo),
      );
      _entries[identity.logicalDeviceId] = entry;
      _journalTelemetry(entry);
      _pending.remove(operation.id);
      _releaseTerminatedScopeIfUnused(operation.telemetryScope);
      _bindProfileSlot(profile.id, operation.id, identity.logicalDeviceId);
      _releaseProfileSlotForOperation(operation.id);
      AppLogger().debug(
        '[BleConnectionRegistry] output target ready '
        'source=initialConnect '
        'logicalDeviceId=${identity.logicalDeviceId} '
        'manager=${identityHashCode(operation.manager)} '
        'managerSession=${operation.manager.connectionSessionId} '
        'target=${target.logicalDeviceId}#${target.connectionSessionId}',
      );
      _publishOutputTargetLifecycle(BleOutputTargetReady(target));
      _publishConnections();
      return BleConnectionSucceeded(
        candidate: candidate,
        device: discovered.device,
        sessionId: connectionSessionId,
        logicalDeviceId: identity.logicalDeviceId,
        platformDeviceId: identity.platformDeviceId,
        serialNumber: operation.manager.deviceSerialNumber,
      );
    } on BleDeviceSessionException catch (error, stackTrace) {
      AppLogger().warning(
        '[BleConnectionRegistry] candidate connection rejected '
        'reason=${error.reason.name} '
        'message=${error.message}\n$stackTrace',
      );
      await _closePending(operation);
      return BleConnectionFailed(
        candidate: candidate,
        reason: _mapSessionFailureReason(error.reason),
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        '[BleConnectionRegistry] candidate connection failed unexpectedly',
        error: error,
        stackTrace: stackTrace,
      );
      await _closePending(operation);
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.operationFailed,
      );
    }
  }

  BleConnectionFailureReason _mapSessionFailureReason(
    BleDeviceSessionFailureReason reason,
  ) => switch (reason) {
    BleDeviceSessionFailureReason.missingRequiredService ||
    BleDeviceSessionFailureReason.missingRequiredCharacteristic ||
    BleDeviceSessionFailureReason.missingRequiredAccess ||
    BleDeviceSessionFailureReason
        .incompatibleProfile => BleConnectionFailureReason.incompatibleDevice,
    BleDeviceSessionFailureReason.identityReadFailed ||
    BleDeviceSessionFailureReason.identityMismatch =>
      BleConnectionFailureReason.identityVerificationFailed,
    BleDeviceSessionFailureReason.ambiguousProfile =>
      BleConnectionFailureReason.ambiguousProfile,
    BleDeviceSessionFailureReason.linkFailed ||
    BleDeviceSessionFailureReason
        .linkLost => BleConnectionFailureReason.linkFailed,
    BleDeviceSessionFailureReason.gattDiscoveryFailed =>
      BleConnectionFailureReason.gattDiscoveryFailed,
    BleDeviceSessionFailureReason.cancelled =>
      BleConnectionFailureReason.cancelled,
    BleDeviceSessionFailureReason.operationFailed =>
      BleConnectionFailureReason.operationFailed,
  };

  /// A platform device id is only a runtime routing key (Android MAC or iOS
  /// system BLE id).  It lets a user retry the same disconnected device
  /// without consuming a second Profile slot; it is not a persistent hardware
  /// identity.
  _ManagedEntry? _disconnectedEntryForPlatformDeviceId(String deviceId) {
    for (final entry in _entries.values) {
      if (entry.candidate.device.id == deviceId &&
          entry.state == BleConnectionState.disconnected &&
          entry.manager.connectionState == BleConnectionState.disconnected) {
        return entry;
      }
    }
    return null;
  }

  Future<BleConnectionResult> _reconnectKnownCandidate({
    required _ManagedEntry entry,
    required BleDeviceCandidate candidate,
    required BleDiscoveredDevice discovered,
    required BleConnectionRequest request,
  }) async {
    try {
      final profile = await entry.manager.connectDiscoveredDevice(
        discovered,
        request: request,
      );
      if (!identical(_entries[entry.logicalDeviceId], entry)) {
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.cancelled,
        );
      }
      // The same platform device is expected to confirm the same Profile in
      // one app runtime.  Do not silently move an occupied Profile slot to a
      // different Profile as part of a retry.
      if (profile.id != entry.profileId) {
        await entry.manager.requestDisconnect(
          reason: BleDisconnectReason.recoveryReset,
        );
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.operationFailed,
        );
      }
      entry.lastFailureReason = null;
      entry.connectedAt = DateTime.now();
      await _handleManagerState(entry, BleConnectionState.ready);
      return BleConnectionSucceeded(
        candidate: candidate,
        device: discovered.device,
        sessionId: entry.connectionSessionId,
        logicalDeviceId: entry.logicalDeviceId,
        platformDeviceId: entry.identity.platformDeviceId,
        serialNumber: entry.manager.deviceSerialNumber,
      );
    } on BleDeviceSessionException catch (error) {
      return BleConnectionFailed(
        candidate: candidate,
        reason: _mapSessionFailureReason(error.reason),
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        '[BleConnectionRegistry] retrying known candidate failed unexpectedly',
        error: error,
        stackTrace: stackTrace,
      );
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.operationFailed,
      );
    }
  }

  BleManagedConnection? connectionOf(String logicalDeviceId) =>
      _entries[logicalDeviceId]?.snapshot;

  /// Current read-only Entry snapshots. Long-lived UI should prefer
  /// [watchConnections] so telemetry and lifecycle updates are observed.
  List<BleManagedConnection> get connectionsSnapshot => _connectionSnapshot();

  /// Ordered facts published only after Router registration/invalidation has
  /// completed for an exact target.
  Stream<BleOutputTargetLifecycleEvent> get outputTargetLifecycle =>
      _outputTargetLifecycleController.stream;

  /// Ordered exact-session termination facts. A terminal event is always
  /// published before the matching connection disappears from the snapshot.
  Stream<BleConnectionTerminated> get connectionTerminations =>
      _terminationController.stream;

  /// Safety-stop records belong to the physical Registry session, rather
  /// than to a rebuildable Device control manager.
  BleOutputStopRegistry get outputStopRegistry => _outputStopRegistry;

  /// Exact targets that are currently ready in the Router.
  ///
  /// This is intentionally a snapshot rather than a replaying event stream.
  /// Consumers that own long-lived lifecycle state must first subscribe to
  /// [outputTargetLifecycle] and then reconcile this snapshot, so a target
  /// which became ready before their subscription is not silently omitted.
  List<BleDeviceOutputTarget> get outputTargetsSnapshot =>
      List<BleDeviceOutputTarget>.unmodifiable(
        _entries.values
            .where((entry) => entry.state == BleConnectionState.ready)
            .map((entry) => entry.target)
            .whereType<BleDeviceOutputTarget>(),
      );

  Stream<List<BleManagedConnection>> watchConnections() async* {
    _ensureNotDisposed();
    yield _connectionSnapshot();
    yield* _connectionsController.stream;
  }

  /// Activates delivery only after Device has committed the exact session.
  BleTelemetryActivation activateTelemetryDelivery({
    required Object scope,
    required String logicalDeviceId,
    required int connectionSessionId,
  }) {
    final entry = _entries[logicalDeviceId];
    if (!identical(_currentTelemetryScope, scope) ||
        !identical(entry?.telemetryScope, scope)) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.scopeMismatch,
      );
    }

    if (entry == null ||
        entry.connectionSessionId != connectionSessionId ||
        entry.manager.connectionSessionId != entry.managerConnectionSessionId ||
        entry.telemetrySessionId != connectionSessionId) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.sessionUnavailable,
      );
    }
    if (entry.telemetryDeliveryRevoked) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.deliveryRevoked,
      );
    }
    final existing = entry.telemetryLease;
    if (existing != null) return BleTelemetryActivated(existing);
    final lease = BleTelemetryDeliveryLease._(
      identity: Object(),
      logicalDeviceId: logicalDeviceId,
      connectionSessionId: connectionSessionId,
    );
    entry.telemetryLease = lease;
    return BleTelemetryActivated(lease);
  }

  /// Opens the current lease and replays every revision not yet acknowledged.
  Stream<BleScopedTelemetryDelta> openTelemetrySubscription({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) {
    final entry = _entries[lease.logicalDeviceId];
    if (!_isCurrentTelemetryLease(entry, scope, lease)) {
      return const Stream<BleScopedTelemetryDelta>.empty();
    }
    final current = entry!;
    late final StreamController<BleScopedTelemetryDelta> controller;
    controller = StreamController<BleScopedTelemetryDelta>(
      onListen: () {
        for (final delta in current.telemetryJournal.values) {
          controller.add(BleScopedTelemetryDelta(scope: scope, delta: delta));
        }
      },
    );
    current.telemetryDeliveryController?.close();
    current.telemetryDeliveryController = controller;
    return controller.stream;
  }

  void acknowledgeTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
    required int sourceRevision,
  }) {
    final entry = _entries[lease.logicalDeviceId];
    if (!_isCurrentTelemetryLease(entry, scope, lease) || sourceRevision <= 0) {
      return;
    }
    entry!.telemetryJournal.remove(sourceRevision);
  }

  /// Atomically invalidates [from] and issues a new lease for the same
  /// scope/session, preserving the unacknowledged delivery journal.
  BleTelemetryActivation transferTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease from,
  }) {
    final entry = _entries[from.logicalDeviceId];
    if (!_isCurrentTelemetryLease(entry, scope, from)) {
      return const BleTelemetryActivationRejected(
        BleTelemetryActivationRejection.sessionUnavailable,
      );
    }
    final current = entry!;
    unawaited(current.telemetryDeliveryController?.close());
    current.telemetryDeliveryController = null;
    final lease = BleTelemetryDeliveryLease._(
      identity: Object(),
      logicalDeviceId: from.logicalDeviceId,
      connectionSessionId: from.connectionSessionId,
    );
    current.telemetryLease = lease;
    return BleTelemetryActivated(lease);
  }

  bool isCurrentTelemetryDeliveryLease({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) => _isCurrentTelemetryLease(_entries[lease.logicalDeviceId], scope, lease);

  bool revokeTelemetryDelivery({
    required Object scope,
    required BleTelemetryDeliveryLease lease,
  }) {
    final entry = _entries[lease.logicalDeviceId];
    if (!_isCurrentTelemetryLease(entry, scope, lease)) return false;
    _revokeTelemetryDelivery(entry!);
    return true;
  }

  /// Invalidates every telemetry lease and journal belonging to [scope].
  ///
  /// The caller remains responsible for requesting physical disconnects; this
  /// method only closes the data-delivery authority synchronously.
  void terminateTelemetryDeliveryScope(Object scope) {
    if (!identical(_currentTelemetryScope, scope)) return;
    _terminatedTelemetryScopes.add(scope);
    for (final entry in _entries.values) {
      if (identical(entry.telemetryScope, scope)) {
        _revokeTelemetryDelivery(entry);
      }
    }
    _currentTelemetryScope = null;
  }

  bool _isCurrentTelemetryLease(
    _ManagedEntry? entry,
    Object scope,
    BleTelemetryDeliveryLease lease,
  ) =>
      entry != null &&
      identical(_currentTelemetryScope, scope) &&
      identical(entry.telemetryScope, scope) &&
      identical(entry.telemetryLease, lease) &&
      !entry.telemetryDeliveryRevoked &&
      entry.manager.connectionSessionId == entry.managerConnectionSessionId &&
      entry.connectionSessionId == lease.connectionSessionId;

  void _revokeTelemetryDelivery(_ManagedEntry entry) {
    entry.telemetryDeliveryRevoked = true;
    entry.telemetryLease = null;
    entry.telemetryJournal.clear();
    unawaited(entry.telemetryDeliveryController?.close());
    entry.telemetryDeliveryController = null;
  }

  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
    int? expectedConnectionSessionId,
  }) async {
    final entry = _entries[logicalDeviceId];
    if (entry == null) return;
    if (expectedConnectionSessionId != null &&
        entry.connectionSessionId != expectedConnectionSessionId) {
      return;
    }
    // Keep a terminal-transition snapshot visible until the Manager closes
    // the physical link. Removing the entry first made Registry consumers
    // jump from ready to absent and left connection UIs without a reliable
    // `disconnecting` state.
    entry.state = BleConnectionState.disconnecting;
    entry.requestedTerminationReason =
        reason == BleDisconnectReason.userDisconnect
            ? BleConnectionTerminationReason.userDisconnected
            : BleConnectionTerminationReason.unknown;
    await _invalidateEntryOutput(
      entry,
      reason: BleOutputTargetInvalidationReason.terminated,
    );
    _publishConnections();
    await entry.manager.requestDisconnect(reason: reason);
    if (identical(_entries[logicalDeviceId], entry)) {
      _outputStopRegistry.finalizeTerminatedSession(
        BleDeviceOutputTarget(
          logicalDeviceId: logicalDeviceId,
          connectionSessionId: entry.connectionSessionId,
        ),
      );
      _publishTermination(entry, entry.requestedTerminationReason!);
      _entries.remove(logicalDeviceId);
      _releaseProfileSlot(entry.profileId, logicalDeviceId);
      await entry.subscription?.cancel();
      await entry.telemetrySubscription?.cancel();
      await entry.manager.dispose();
      _publishConnections();
    }
  }

  Future<void> requestDisconnectAll(BleDisconnectReason reason) async {
    final ids = _entries.keys.toList(growable: false);
    await Future.wait(ids.map((id) => requestDisconnect(id, reason: reason)));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _stopDiscovery(clearCandidates: true);
    final pending = _pending.values.toList(growable: false);
    _pending.clear();
    _pendingByPlatformDeviceId.clear();
    for (final operation in pending) {
      _releaseProfileSlotForOperation(operation.id);
      await operation.manager.requestDisconnect(
        reason: BleDisconnectReason.dispose,
      );
      await operation.manager.dispose();
    }
    await requestDisconnectAll(BleDisconnectReason.dispose);
    if (_ownsOutputRouter) await _outputRouter.dispose();
    await _connectionsController.close();
    await _outputTargetLifecycleController.close();
    await _terminationController.close();
  }

  Future<void> _handleManagerState(
    _ManagedEntry entry,
    BleConnectionState state,
  ) async {
    if (!identical(_entries[entry.logicalDeviceId], entry)) return;
    entry.state = state;
    if (state == BleConnectionState.ready) {
      final profile = entry.manager.activeProfile;
      if (profile == null) {
        entry.lastFailureReason = BleConnectionFailureReason.operationFailed;
        _publishConnections();
        return;
      }
      final managerSessionId = entry.manager.connectionSessionId;
      if (entry.managerConnectionSessionId != managerSessionId) {
        await _invalidateEntryOutput(
          entry,
          reason: BleOutputTargetInvalidationReason.replaced,
        );
        final connectionSessionId = _connectionSessionAllocator.issue(
          entry.logicalDeviceId,
        );
        final target = BleDeviceOutputTarget(
          logicalDeviceId: entry.logicalDeviceId,
          connectionSessionId: connectionSessionId,
        );
        try {
          await _outputRouter.registerReadySession(
            target: target,
            profile: profile,
            transport: entry.manager.outputTransport,
          );
          entry.target = target;
          entry.connectionSessionId = connectionSessionId;
          entry.managerConnectionSessionId = managerSessionId;
          AppLogger().debug(
            '[BleConnectionRegistry] output target ready '
            'source=managerReady '
            'logicalDeviceId=${entry.logicalDeviceId} '
            'manager=${identityHashCode(entry.manager)} '
            'managerSession=$managerSessionId '
            'target=${target.logicalDeviceId}#${target.connectionSessionId}',
          );
          _publishOutputTargetLifecycle(BleOutputTargetReady(target));
          entry.profileId = profile.id;
          _setProfileSlotState(
            profile.id,
            entry.logicalDeviceId,
            _ProfileSlotState.ready,
          );
        } catch (_) {
          entry.lastFailureReason =
              BleConnectionFailureReason.routerRegistrationFailed;
          entry.state = BleConnectionState.degraded;
        }
      }
      if (entry.state == BleConnectionState.ready &&
          identical(_entries[entry.logicalDeviceId], entry) &&
          entry.manager.connectionSessionId == managerSessionId &&
          entry.managerConnectionSessionId == managerSessionId &&
          entry.telemetrySessionId != entry.connectionSessionId) {
        _revokeTelemetryDelivery(entry);
        entry.telemetryDeliveryRevoked = false;
        entry.telemetrySessionId = entry.connectionSessionId;
        entry.nextTelemetryRevision = 0;
        entry.deviceInfo = _immutableDeviceInfo(entry.manager.deviceInfoSnapshot);
        _journalTelemetry(entry);
      }
    } else if (state == BleConnectionState.disconnected ||
        state == BleConnectionState.degraded ||
        state == BleConnectionState.reconnecting) {
      await _invalidateEntryOutput(
        entry,
        reason:
            state == BleConnectionState.degraded
                ? BleOutputTargetInvalidationReason.degraded
                : BleOutputTargetInvalidationReason.disconnected,
      );
      _setProfileSlotState(
        entry.profileId,
        entry.logicalDeviceId,
        entry.manager.hasConnectionIntent
            ? _ProfileSlotState.reconnecting
            : _ProfileSlotState.released,
      );
      if (!entry.manager.hasConnectionIntent) {
        _outputStopRegistry.finalizeTerminatedSession(
          BleDeviceOutputTarget(
            logicalDeviceId: entry.logicalDeviceId,
            connectionSessionId: entry.connectionSessionId,
          ),
        );
        _publishTermination(entry, _terminationReasonFor(entry, state));
        _entries.remove(entry.logicalDeviceId);
        _releaseProfileSlot(entry.profileId, entry.logicalDeviceId);
        await entry.subscription?.cancel();
        await entry.telemetrySubscription?.cancel();
        await entry.manager.dispose();
      }
    }
    _publishConnections();
  }

  Future<void> _invalidateEntryOutput(
    _ManagedEntry entry, {
    BleOutputTargetInvalidationReason reason =
        BleOutputTargetInvalidationReason.terminated,
  }) async {
    final target = entry.target;
    entry.target = null;
    if (target == null) return;
    AppLogger().warning(
      '[BleConnectionRegistry] output target invalidated '
      'logicalDeviceId=${entry.logicalDeviceId} '
      'manager=${identityHashCode(entry.manager)} '
      'managerSession=${entry.manager.connectionSessionId} '
      'target=${target.logicalDeviceId}#${target.connectionSessionId} '
      'reason=${reason.name}',
    );
    _outputStopRegistry.markOutputInvalidated(target);
    await _outputRouter.invalidate(target);
    _publishOutputTargetLifecycle(BleOutputTargetInvalidated(target, reason));
  }

  void _publishOutputTargetLifecycle(BleOutputTargetLifecycleEvent event) {
    if (!_outputTargetLifecycleController.isClosed) {
      _outputTargetLifecycleController.add(event);
    }
  }

  BleConnectionTerminationReason _terminationReasonFor(
    _ManagedEntry entry,
    BleConnectionState state,
  ) {
    final requested = entry.requestedTerminationReason;
    if (requested != null) return requested;
    if (state == BleConnectionState.degraded) {
      return entry.lastFailureReason ==
              BleConnectionFailureReason.routerRegistrationFailed
          ? BleConnectionTerminationReason.adapterUnavailable
          : BleConnectionTerminationReason.transportFailed;
    }
    if (state == BleConnectionState.disconnected &&
        entry.request.reconnectPolicy == BleReconnectPolicy.none) {
      return BleConnectionTerminationReason.linkLost;
    }
    return BleConnectionTerminationReason.recoveryExhausted;
  }

  void _publishTermination(
    _ManagedEntry entry,
    BleConnectionTerminationReason reason,
  ) {
    if (entry.terminalPublished) return;
    entry.terminalPublished = true;
    if (!_terminationController.isClosed) {
      _terminationController.add(
        BleConnectionTerminated(
          logicalDeviceId: entry.logicalDeviceId,
          connectionSessionId: entry.connectionSessionId,
          reason: reason,
        ),
      );
    }
  }

  void _handleManagerTelemetry(
    _ManagedEntry entry,
    Map<String, dynamic> deviceInfo,
  ) {
    // Recovery reads occur before the Manager commits the new session ID.
    // The ready transition seeds those reads from the new session's snapshot.
    if (!identical(_entries[entry.logicalDeviceId], entry) ||
        entry.manager.connectionState != BleConnectionState.ready ||
        entry.manager.connectionSessionId != entry.managerConnectionSessionId ||
        entry.telemetrySessionId != entry.connectionSessionId) {
      return;
    }
    entry.deviceInfo = _immutableDeviceInfo(deviceInfo);
    _journalTelemetry(entry);
    _publishConnections();
  }

  void _journalTelemetry(_ManagedEntry entry) {
    final scope = entry.telemetryScope;
    if (entry.deviceInfo.isNotEmpty &&
        scope != null &&
        !entry.telemetryDeliveryRevoked &&
        identical(_currentTelemetryScope, scope)) {
      final delta = BleTelemetryDelta(
        logicalDeviceId: entry.logicalDeviceId,
        connectionSessionId: entry.telemetrySessionId,
        sourceRevision: ++entry.nextTelemetryRevision,
        deviceInfoDelta: entry.deviceInfo,
      );
      entry.telemetryJournal[delta.sourceRevision] = delta;
      if (entry.telemetryLease != null) {
        entry.telemetryDeliveryController?.add(
          BleScopedTelemetryDelta(scope: scope, delta: delta),
        );
      }
    }
  }

  Map<String, dynamic> _immutableDeviceInfo(Map<String, dynamic> deviceInfo) =>
      Map<String, dynamic>.unmodifiable(Map<String, dynamic>.from(deviceInfo));

  bool _isPendingCurrent(_PendingConnection operation) =>
      !_disposed && identical(_pending[operation.id], operation);

  Future<void> _closePending(_PendingConnection operation) async {
    if (!identical(_pending.remove(operation.id), operation)) return;
    _releaseTerminatedScopeIfUnused(operation.telemetryScope);
    _releaseProfileSlotForOperation(operation.id);
    await operation.manager.requestDisconnect(
      reason: BleDisconnectReason.recoveryReset,
    );
    await operation.manager.dispose();
  }

  void _releaseTerminatedScopeIfUnused(Object? scope) {
    if (scope == null || !_terminatedTelemetryScopes.contains(scope)) return;
    if (_pending.values.any(
      (operation) => identical(operation.telemetryScope, scope),
    )) {
      return;
    }
    _terminatedTelemetryScopes.remove(scope);
  }

  bool _reserveProfile(String profileId, String operationId) {
    final group = _connectionGroupForProfile?.call(profileId);
    if (group != null &&
        _profileSlots.entries.any(
          (entry) =>
              _connectionGroupForProfile?.call(entry.key) == group &&
              entry.value.any((slot) => slot.owner != operationId),
        )) {
      return false;
    }
    final slots = _profileSlots.putIfAbsent(profileId, () => <_ProfileSlot>[]);
    if (slots.length >=
        _profileConnectionPolicy.maxActiveConnections(profileId)) {
      return false;
    }
    slots.add(
      _ProfileSlot(
        profileId: profileId,
        owner: operationId,
        state: _ProfileSlotState.reserved,
      ),
    );
    return true;
  }

  bool _claimConfirmedProfile(_PendingConnection operation, String profileId) {
    final existing = _findProfileSlot(profileId, operation.id);
    if (existing != null) return true;
    return _reserveProfile(profileId, operation.id);
  }

  void _bindProfileSlot(
    String profileId,
    String operationId,
    String logicalDeviceId,
  ) {
    final slot = _findProfileSlot(profileId, operationId);
    if (slot == null) {
      throw StateError('Confirmed profile slot is missing for $profileId');
    }
    slot.owner = logicalDeviceId;
    slot.state = _ProfileSlotState.ready;
  }

  void _setProfileSlotState(
    String profileId,
    String owner,
    _ProfileSlotState state,
  ) {
    final slot = _findProfileSlot(profileId, owner);
    if (slot != null) slot.state = state;
  }

  _ProfileSlot? _findProfileSlot(String profileId, String owner) {
    for (final slot in _profileSlots[profileId] ?? const <_ProfileSlot>[]) {
      if (slot.owner == owner) return slot;
    }
    return null;
  }

  void _releaseProfileSlot(String profileId, String owner) {
    final slots = _profileSlots[profileId];
    if (slots == null) return;
    slots.removeWhere((slot) => slot.owner == owner);
    if (slots.isEmpty) _profileSlots.remove(profileId);
  }

  void _releaseProfileSlotForOperation(String operationId) {
    for (final profileId in _profileSlots.keys.toList(growable: false)) {
      _releaseProfileSlot(profileId, operationId);
    }
  }

  Future<void> _acquireDiscovery(
    BleScanRequest request, {
    bool allowActiveRequestReuse = false,
    void Function(StreamController<BleDiscoveryEvent> session)?
    onSessionAvailable,
    void Function()? onSnapshot,
  }) async {
    final active = _activeScanRequest;
    if (active != null &&
        !_sameRequest(active, request) &&
        !allowActiveRequestReuse) {
      throw StateError('A different BLE discovery request is already active');
    }
    _discoveryListeners++;
    if (_discoverySub != null) {
      final controller = _discoveryController;
      if (controller != null) {
        onSessionAvailable?.call(controller);
        onSnapshot?.call();
      }
      return;
    }
    final sessionId = ++_nextDiscoverySessionId;
    final controller = StreamController<BleDiscoveryEvent>.broadcast();
    _activeScanRequest = request;
    _discoveryDone = Completer<void>();
    _discoveryTerminal = false;
    _activeDiscoverySessionId = sessionId;
    _discoveryController = controller;
    _discoveredDevices.clear();
    try {
      onSessionAvailable?.call(controller);
      final source = _discoveryService.discover(request);
      onSnapshot?.call();
      _discoveryDeadline = _discoveryDeadlineTimer(request.timeout, () {
        unawaited(
          _finishDiscovery(
            sessionId,
            controller,
            const BleDiscoveryCompleted(BleDiscoveryCompletionReason.timedOut),
            stopSource: true,
          ),
        );
      });
      final subscription = source.listen(
        (devices) {
          if (!_isCurrentDiscoverySession(sessionId, controller)) return;
          for (final device in devices) {
            _discoveredDevices[device.device.id] = device;
          }
          if (!controller.isClosed) {
            controller.add(BleDiscoveryCandidates(_candidateSnapshot()));
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!_isCurrentDiscoverySession(sessionId, controller)) return;
          AppLogger().error(
            'BleConnectionRegistry: discovery stream failed',
            error: error,
            stackTrace: stackTrace,
          );
          unawaited(
            _finishDiscovery(
              sessionId,
              controller,
              const BleDiscoveryFailed(BleDiscoveryFailure.scanFailed),
              stopSource: true,
            ),
          );
        },
        onDone: () {
          if (!_isCurrentDiscoverySession(sessionId, controller)) return;
          unawaited(
            _finishDiscovery(
              sessionId,
              controller,
              const BleDiscoveryCompleted(
                BleDiscoveryCompletionReason.completed,
              ),
              stopSource: false,
            ),
          );
        },
      );
      if (_isCurrentDiscoverySession(sessionId, controller)) {
        _discoverySub = subscription;
      } else {
        await subscription.cancel();
      }
    } catch (_) {
      await _abortDiscoveryStart(sessionId, controller);
      rethrow;
    }
  }

  /// Uses the Registry-owned discovery task to locate one recovery candidate.
  /// A recovery claim keeps a shared scan alive while its matcher waits and
  /// permits a UI scan with different presentation timeout options to join it.
  Future<BleDiscoveredDevice?> _locateRecoveryCandidate(
    BleDiscoveredDevice expected,
  ) async {
    _ensureNotDisposed();
    _recoveryDiscoveryClaims++;
    try {
      await _acquireDiscovery(_activeScanRequest ?? const BleScanRequest());
      BleDiscoveredDevice? matchingCandidate() =>
          _discoveredDevices[expected.device.id];
      final cached = matchingCandidate();
      if (cached != null) return cached;

      final result = Completer<BleDiscoveredDevice?>();
      final controller = _discoveryController;
      if (controller == null) return null;
      late final StreamSubscription<BleDiscoveryEvent> subscription;
      subscription = controller.stream.listen(
        (event) {
          if (event is! BleDiscoveryCandidates) return;
          final candidate = matchingCandidate();
          if (candidate != null && !result.isCompleted) {
            result.complete(candidate);
          }
        },
        onDone: () {
          if (!result.isCompleted) result.complete(null);
        },
      );
      try {
        await Future.any<void>(<Future<void>>[
          result.future.then((_) {}),
          (_discoveryDone?.future ?? Future<void>.value()).then((_) {
            if (!result.isCompleted) result.complete(null);
          }),
        ]);
        return result.future;
      } finally {
        await subscription.cancel();
      }
    } finally {
      _recoveryDiscoveryClaims--;
      await _releaseDiscovery();
    }
  }

  void _completeDiscovery([Completer<void>? done]) {
    done ??= _discoveryDone;
    if (done != null && !done.isCompleted) done.complete();
  }

  Future<void> _releaseDiscovery() async {
    if (_discoveryListeners > 0) _discoveryListeners--;
    if (_discoveryListeners == 0 &&
        !_disposed &&
        _activeDiscoverySessionId != null) {
      await _stopDiscovery(clearCandidates: false);
    }
  }

  Future<void> _stopDiscovery({required bool clearCandidates}) async {
    final subscription = _discoverySub;
    final controller = _discoveryController;
    final done = _discoveryDone;
    _discoverySub = null;
    _discoveryController = null;
    _activeDiscoverySessionId = null;
    _discoveryDone = null;
    _activeScanRequest = null;
    _discoveryTerminal = true;
    _discoveryDeadline?.cancel();
    _discoveryDeadline = null;
    if (subscription != null) await subscription.cancel();
    await _discoveryService.stop();
    if (controller != null && !controller.isClosed) await controller.close();
    _completeDiscovery(done);
    if (clearCandidates) _discoveredDevices.clear();
  }

  Future<void> _finishDiscovery(
    int sessionId,
    StreamController<BleDiscoveryEvent> controller,
    BleDiscoveryEvent terminal, {
    required bool stopSource,
  }) async {
    if (!_isCurrentDiscoverySession(sessionId, controller) ||
        _discoveryTerminal) {
      return;
    }
    _discoveryTerminal = true;
    _discoveryDeadline?.cancel();
    _discoveryDeadline = null;
    final subscription = _discoverySub;
    final done = _discoveryDone;
    _discoverySub = null;
    _discoveryController = null;
    _activeDiscoverySessionId = null;
    _discoveryDone = null;
    _activeScanRequest = null;
    if (stopSource) {
      await subscription?.cancel();
      await _discoveryService.stop();
    }
    if (!controller.isClosed) {
      controller.add(terminal);
      await controller.close();
    }
    _completeDiscovery(done);
  }

  bool _isCurrentDiscoverySession(
    int sessionId,
    StreamController<BleDiscoveryEvent> controller,
  ) =>
      _activeDiscoverySessionId == sessionId &&
      identical(_discoveryController, controller);

  Future<void> _abortDiscoveryStart(
    int sessionId,
    StreamController<BleDiscoveryEvent> controller,
  ) async {
    if (!_isCurrentDiscoverySession(sessionId, controller)) return;
    _discoveryTerminal = true;
    _discoveryDeadline?.cancel();
    _discoveryDeadline = null;
    final done = _discoveryDone;
    _discoverySub = null;
    _discoveryController = null;
    _activeDiscoverySessionId = null;
    _discoveryDone = null;
    _activeScanRequest = null;
    if (!controller.isClosed) {
      controller.add(const BleDiscoveryFailed(BleDiscoveryFailure.startFailed));
      await controller.close();
    }
    _completeDiscovery(done);
  }

  List<BleDeviceCandidate> _candidateSnapshot() =>
      List<BleDeviceCandidate>.unmodifiable(
        _discoveredDevices.values.map((device) {
          final candidate = device.candidate;
          _issuedCandidates[candidate] = device;
          return candidate;
        }),
      );

  List<BleManagedConnection> _connectionSnapshot() =>
      List<BleManagedConnection>.unmodifiable(
        _entries.values.map((entry) => entry.snapshot),
      );

  void _publishConnections() {
    if (!_connectionsController.isClosed) {
      _connectionsController.add(_connectionSnapshot());
    }
  }

  bool _sameRequest(BleScanRequest left, BleScanRequest right) =>
      left.timeout == right.timeout &&
      left.androidUsesFineLocation == right.androidUsesFineLocation;

  void _ensureNotDisposed() {
    if (_disposed) throw StateError('BleConnectionRegistry has been disposed');
  }
}

class _PendingConnection {
  const _PendingConnection({
    required this.id,
    required this.candidate,
    required this.discovered,
    required this.request,
    required this.manager,
    required this.telemetryScope,
  });

  final String id;
  final BleDeviceCandidate candidate;
  final BleDiscoveredDevice discovered;
  final BleConnectionRequest request;
  final BleRegistryDeviceConnectionManager manager;
  final Object? telemetryScope;
}

class _PendingPlatformConnection {
  late final Future<BleConnectionResult> result;
}

class _ManagedEntry {
  _ManagedEntry({
    required this.identity,
    required this.candidate,
    required this.request,
    required this.manager,
    required this.profileId,
    required this.target,
    required this.connectionSessionId,
    required this.managerConnectionSessionId,
    required this.state,
    required this.telemetryScope,
  }) : telemetrySessionId = connectionSessionId,
       deviceInfo = _immutableDeviceInfo(manager.deviceInfoSnapshot),
       connectedAt = DateTime.now();

  final BleLogicalDeviceIdentity identity;
  String get logicalDeviceId => identity.logicalDeviceId;
  final BleDeviceCandidate candidate;
  final BleConnectionRequest request;
  final BleRegistryDeviceConnectionManager manager;
  String profileId;
  BleDeviceOutputTarget? target;
  int connectionSessionId;
  int managerConnectionSessionId;
  BleConnectionState state;
  BleConnectionFailureReason? lastFailureReason;
  BleConnectionTerminationReason? requestedTerminationReason;
  final Object? telemetryScope;
  // Registry-issued session associated with the current telemetry journal.
  int telemetrySessionId;
  int nextTelemetryRevision = 0;
  bool telemetryDeliveryRevoked = false;
  BleTelemetryDeliveryLease? telemetryLease;
  StreamController<BleScopedTelemetryDelta>? telemetryDeliveryController;
  final SplayTreeMap<int, BleTelemetryDelta> telemetryJournal =
      SplayTreeMap<int, BleTelemetryDelta>();
  bool terminalPublished = false;
  StreamSubscription<BleConnectionState>? subscription;
  StreamSubscription<Map<String, dynamic>>? telemetrySubscription;
  Map<String, dynamic> deviceInfo;
  DateTime connectedAt;

  BleManagedConnection get snapshot => BleManagedConnection(
    logicalDeviceId: logicalDeviceId,
    platformDeviceId: identity.platformDeviceId,
    identityType: identity.type,
    connectionSessionId: connectionSessionId,
    state: state,
    displayName: candidate.device.name,
    isOutputAvailable: target != null && state == BleConnectionState.ready,
    deviceInfo: deviceInfo,
    serialNumber: manager.deviceSerialNumber,
    connectionRecord: BleConnectionRecordContext(
      profileId: profileId,
      connectionSessionId: connectionSessionId,
      connectedAt: connectedAt,
    ),
    lastFailureReason: lastFailureReason,
  );
}

Map<String, dynamic> _immutableDeviceInfo(Map<String, dynamic> deviceInfo) =>
    Map<String, dynamic>.unmodifiable(Map<String, dynamic>.from(deviceInfo));

enum _ProfileSlotState { reserved, ready, reconnecting, released }

class _ProfileSlot {
  _ProfileSlot({
    required this.profileId,
    required this.owner,
    required this.state,
  });

  final String profileId;
  String owner;
  _ProfileSlotState state;
}
