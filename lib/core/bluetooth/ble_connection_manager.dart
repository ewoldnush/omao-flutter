import 'dart:async';
import 'dart:math';

import 'package:riverpod/riverpod.dart';

import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import 'ble_connection_recovery_coordinator.dart';
import 'ble_connection_registry.dart';
import 'ble_device_profile_catalog.dart';
import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_device_discovery_service.dart';
import 'ble_device_session.dart';
import 'ble_device_output_encoder.dart';
import 'ble_device_output_router.dart';
import 'ble_gatt_session.dart';
import 'ble_platform_adapter.dart';
import 'ble_scanner.dart';
import 'ble_signal_transport.dart';
import 'gatt_command_queue.dart';
import 'models/ble_device.dart';

enum BleConnectionState {
  disconnected,
  connecting,
  discovering,
  ready,
  degraded,
  reconnecting,
  disconnecting,
}

enum BleDisconnectReason { userDisconnect, linkLost, recoveryReset, dispose }

enum BleReconnectPolicy { none, whileRequestIsActive }

class BleConnectionRequest {
  const BleConnectionRequest({this.reconnectPolicy = BleReconnectPolicy.none});

  final BleReconnectPolicy reconnectPolicy;
}

sealed class BleConnectionResult {
  const BleConnectionResult({required this.candidate});

  final BleDeviceCandidate candidate;
}

class BleConnectionSucceeded extends BleConnectionResult {
  const BleConnectionSucceeded({
    required super.candidate,
    required this.device,
    required this.sessionId,
    this.logicalDeviceId,
    this.platformDeviceId,
    this.serialNumber,
  });

  final BleDevice device;
  final int sessionId;

  /// Set by the multi-device registry after stable identity resolution.
  /// The single-device manager intentionally leaves it null.
  final String? logicalDeviceId;

  /// Platform connection identifier retained alongside the logical identity.
  final String? platformDeviceId;

  /// Confirmed Device Information serial number (`2A25`), when the Profile
  /// exposes one. This remains distinct from [logicalDeviceId].
  final String? serialNumber;
}

class BleConnectionFailed extends BleConnectionResult {
  const BleConnectionFailed({required super.candidate, required this.reason});

  final BleConnectionFailureReason reason;
}

enum BleConnectionFailureReason {
  candidateUnavailable,
  cancelled,
  linkFailed,
  gattDiscoveryFailed,
  incompatibleDevice,
  identityVerificationFailed,
  ambiguousProfile,
  profileConnectionLimitReached,
  identityResolutionFailed,
  routerRegistrationFailed,
  logicalDeviceAlreadyManaged,
  operationFailed,
}

/// Optional capability for delegating recovery candidate lookup to Registry.
abstract interface class BleRecoveryCandidateLocatorBindable {
  void bindRecoveryCandidateLocator(BleRecoveryCandidateLocator locator);
}

/// Manages BLE scanning, connection, and disconnection.
class BleConnectionManager
    implements
        BleDeviceOutputTransport,
        SessionAwareBleDeviceOutputTransport,
        BleRegistryDeviceConnectionManager,
        BleRecoveryCandidateLocatorBindable {
  static const _tag = 'BleConnectionManager';

  /// 信号通路丢失后的原地恢复退避序列，用尽仍失败则真断开链路。
  static const _defaultSignalPathRecoveryDelays = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  BleConnectionManager({
    BlePlatformAdapter? platform,
    List<BleDeviceProfile>? profiles,
    BleDeviceProfileResolver? profileResolver,
    BlePlatformDevice Function(String deviceId)? platformDeviceFinder,
    List<Duration>? signalPathRecoveryDelays,
    Random? recoveryJitter,
    Future<void> Function(int attempt)? recoveryDelay,
    bool Function(int sessionGeneration)? isSessionGenerationActive,
    BleDeviceOutputRouter? outputRouter,
    bool managesOutputTargets = true,
    BleRecoveryCandidateLocator? recoveryCandidateLocator,
  }) : _platform = platform ?? const FlutterBluePlusPlatformAdapter(),
       _profiles = List<BleDeviceProfile>.unmodifiable(
         profiles ?? createSupportedBleDeviceProfiles(),
       ),
       _signalPathRecoveryDelays =
           signalPathRecoveryDelays ?? _defaultSignalPathRecoveryDelays,
       _recoveryJitter = recoveryJitter ?? Random(),
       _recoveryDelayOverride = recoveryDelay,
       _isSessionGenerationActive = isSessionGenerationActive,
       _outputRouter = outputRouter ?? BleDeviceOutputRouter(),
       _ownsOutputRouter = outputRouter == null,
       _managesOutputTargets = managesOutputTargets {
    _profileResolver = profileResolver ?? BleDeviceProfileResolver(_profiles);
    _platformDeviceFinder = platformDeviceFinder ?? _platform.deviceFromId;
    _recoveryCandidateLocator = recoveryCandidateLocator;
    _recoveryCoordinator = BleConnectionRecoveryCoordinator(
      attemptRecovery: _recoverDiscoveredDevice,
      retryDelays: _signalPathRecoveryDelays,
      wait: (_, attempt) => _recoveryDelay(attempt - 1),
    );
  }

  final BlePlatformAdapter _platform;
  final List<BleDeviceProfile> _profiles;
  late final BleDeviceProfileResolver _profileResolver;
  late final BlePlatformDevice Function(String deviceId) _platformDeviceFinder;
  final List<Duration> _signalPathRecoveryDelays;
  final Future<void> Function(int attempt)? _recoveryDelayOverride;
  final bool Function(int sessionGeneration)? _isSessionGenerationActive;
  final BleDeviceOutputRouter _outputRouter;
  final bool _ownsOutputRouter;

  /// Registry-managed Managers do not register Router targets themselves:
  /// only Registry knows the Profile-confirmed logical-device identity.
  final bool _managesOutputTargets;
  late final BleConnectionRecoveryCoordinator _recoveryCoordinator;
  BleRecoveryCandidateLocator? _recoveryCandidateLocator;

  BleDeviceSession? _deviceSession;
  StreamSubscription<BleDeviceSessionSnapshot>? _deviceSessionSub;
  BleDeviceProfile? _activeProfile;
  BleDeviceOutputTarget? _activeOutputTarget;

  final _connectionStateController =
      StreamController<BleConnectionState>.broadcast();
  final _deviceInfoController =
      StreamController<Map<String, dynamic>>.broadcast();

  final List<StreamSubscription<List<int>>> _deviceInfoSubs =
      <StreamSubscription<List<int>>>[];

  final GattCommandQueue _gattQueue = GattCommandQueue();
  Future<void> _supervisorTail = Future<void>.value();

  /// 连接代数，用于让上一轮连接残留的平台事件失效。
  int _connectionGeneration = 0;
  int _connectionSessionId = 0;
  int _profileRequestGeneration = 0;
  BleConnectionState _state = BleConnectionState.disconnected;
  bool _disposed = false;
  final Random _recoveryJitter;

  BleDevice? _currentDevice;
  BleDevice? _lastKnownDevice;
  String? _deviceSerialNumber;
  _RecoveryDeviceIdentity? _recoveryIdentity;
  Map<String, dynamic> _lastDeviceInfo = <String, dynamic>{};

  @override
  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  @override
  BleConnectionState get connectionState => _state;

  /// 设备上报信息流（电池、档位等）
  @override
  Stream<Map<String, dynamic>> get deviceInfoStream =>
      _deviceInfoController.stream;

  BleDevice? get connectedDevice => _currentDevice;

  /// Last Profile-confirmed device; used only as UI/telemetry context.
  BleDevice? get lastKnownDevice => _lastKnownDevice;

  /// Whether Profile-session recovery currently has in-memory authorization.
  /// Persisted device bindings never count as user intent.
  @override
  bool get hasConnectionIntent => _recoveryCoordinator.hasRecoveryAuthorization;

  /// 已连接设备的序列号（如 DVS251NRWWST20250930001）
  @override
  String? get deviceSerialNumber => _deviceSerialNumber;

  /// Profile selected for the active GATT session, if one has been resolved.
  @override
  BleDeviceProfile? get activeProfile => _activeProfile;

  /// The profile-confirmed connection path.
  BleDeviceSession? get activeSession => _deviceSession;

  /// Monotonically increasing identifier for the current BLE connection.
  ///
  /// This scopes in-memory output ownership to one physical connection. It is
  /// not a persistent hardware identifier.
  @override
  int get connectionSessionId => _connectionSessionId;

  /// The current session-scoped output target, if its Profile was confirmed.
  BleDeviceOutputTarget? get activeOutputTarget => _activeOutputTarget;

  /// Whether this standalone Manager owns output-target registration.
  ///
  /// The production Registry factory sets this to false so every production
  /// target is registered exactly once as `logicalDeviceId + connectionSessionId`.
  bool get managesOutputTargets => _managesOutputTargets;

  /// Core-owned router registered from the active Session lifecycle.
  BleDeviceOutputRouter get outputRouter => _outputRouter;

  /// Shared pure resolver injected by the Registry composition root.
  BleDeviceProfileResolver get profileResolver => _profileResolver;

  /// Platform-device lookup boundary injected by the Registry composition root.
  BlePlatformDevice Function(String deviceId) get platformDeviceFinder =>
      _platformDeviceFinder;

  @override
  BleDeviceOutputTransport get outputTransport => this;

  /// Binds the Registry-owned recovery candidate lookup.
  ///
  /// A Manager never starts a private recovery scan. Directly constructed
  /// Managers must bind a locator explicitly if they need recovery.
  @override
  void bindRecoveryCandidateLocator(BleRecoveryCandidateLocator locator) {
    _recoveryCandidateLocator = locator;
  }

  /// 物理链路是否仍在。仅供内部恢复流程判断，不代表可以发信。
  @override
  bool get hasActiveLink =>
      _deviceSession?.state == BleDeviceSessionState.ready;

  /// 对外的「已连接」语义 = 链路在 **且** 信号通路可用。
  /// 平台仍报连接但特征句柄丢失时按未连接对外呈现，避免用户以为能下发强度。
  @override
  bool get isConnected => _deviceSession?.state == BleDeviceSessionState.ready;

  /// Immutable telemetry snapshot owned by this Manager's active session.
  /// Registry republishes this as the Entry snapshot for feature consumers.
  @override
  Map<String, dynamic> get deviceInfoSnapshot =>
      Map<String, dynamic>.unmodifiable(_lastDeviceInfo);

  /// Legacy single-device read API. New feature code must read the matching
  /// [BleManagedConnection.deviceInfo] from Registry instead.
  Map<String, dynamic> get lastDeviceInfo => deviceInfoSnapshot;

  /// Connects a discovery result through the profile-confirming session path.
  ///
  /// Unlike [connect], this entry point deliberately requires the complete
  /// discovery context rather than a bare device id. The session can therefore
  /// validate the advertised candidates against discovered GATT facts before
  /// normal signal output is enabled.
  @override
  Future<BleDeviceProfile> connectDiscoveredDevice(
    BleDiscoveredDevice discoveredDevice, {
    required BleConnectionRequest request,
  }) {
    // Every explicit candidate selection replaces any retained recovery
    // authorization before it enters the serial connection supervisor. This
    // makes a manual retry for the same runtime device win over an exhausted
    // or in-flight automatic recovery attempt.
    final requestGeneration = ++_profileRequestGeneration;
    _recoveryCoordinator.revokeRequest();
    return _runSupervisor(() async {
      if (requestGeneration != _profileRequestGeneration) {
        throw const GattCommandCancelled();
      }
      final profile = await _connectDiscoveredDeviceLocked(
        discoveredDevice,
        requestGeneration: requestGeneration,
      );
      if (requestGeneration != _profileRequestGeneration) {
        throw const GattCommandCancelled();
      }
      _recoveryCoordinator.activate(device: discoveredDevice, request: request);
      return profile;
    });
  }

  Future<BleDeviceProfile> _connectDiscoveredDeviceLocked(
    BleDiscoveredDevice discoveredDevice, {
    bool isRecovery = false,
    int? requestGeneration,
  }) async {
    if (requestGeneration != null &&
        requestGeneration != _profileRequestGeneration) {
      throw const GattCommandCancelled();
    }
    await _disconnectLocked(
      BleDisconnectReason.recoveryReset,
      publishDisconnected: !isRecovery,
    );

    final session = BleDeviceSession(
      discoveredDevice: discoveredDevice,
      device: _platformDeviceFinder(discoveredDevice.device.id),
      resolver: _profileResolver,
    );
    _deviceSession = session;
    await _deviceSessionSub?.cancel();
    _deviceSessionSub = session.states.listen(_onDeviceSessionSnapshot);

    _transition(
      isRecovery
          ? BleConnectionState.reconnecting
          : BleConnectionState.connecting,
      reason: isRecovery ? 'authorizedProfileRecovery' : 'discoveredDevice',
    );
    try {
      final profile = await session.connect();
      if (requestGeneration != null &&
          requestGeneration != _profileRequestGeneration) {
        throw const GattCommandCancelled();
      }
      if (!identical(_deviceSession, session)) {
        throw StateError('The device session was replaced while connecting');
      }
      final identity = await _resolveRecoveryIdentity(
        session: session,
        profile: profile,
        device: discoveredDevice.device,
      );
      final expectedIdentity = _recoveryIdentity;
      if (isRecovery &&
          (expectedIdentity == null || identity != expectedIdentity)) {
        throw const BleDeviceSessionException(
          'Recovered candidate does not match the previously confirmed device',
          reason: BleDeviceSessionFailureReason.identityMismatch,
        );
      }
      _recoveryIdentity = identity;
      _activeProfile = profile;
      _currentDevice = discoveredDevice.device.copyWith(isConnected: true);
      _lastKnownDevice = _currentDevice;
      _lastDeviceInfo = {'deviceName': discoveredDevice.device.name};
      await _startSessionTelemetry(session, profile);
      _connectionSessionId++;
      if (_managesOutputTargets) {
        final target = BleDeviceOutputTarget(
          logicalDeviceId: discoveredDevice.device.id,
          connectionSessionId: _connectionSessionId,
        );
        await _outputRouter.registerReadySession(
          target: target,
          profile: profile,
          transport: this,
        );
        _activeOutputTarget = target;
      }
      _transition(BleConnectionState.ready, reason: 'profileConfirmed');
      return profile;
    } catch (_) {
      if (identical(_deviceSession, session)) {
        _deviceSession = null;
        await _deviceSessionSub?.cancel();
        _deviceSessionSub = null;
        await session.close();
        _activeProfile = null;
        _invalidateOwnedOutputTarget();
        _currentDevice = null;
        _transition(
          isRecovery
              ? BleConnectionState.reconnecting
              : BleConnectionState.disconnected,
          reason: 'sessionFailed',
        );
      }
      rethrow;
    }
  }

  void _onDeviceSessionSnapshot(BleDeviceSessionSnapshot snapshot) {
    final session = _deviceSession;
    if (session == null || session.snapshot.deviceId != snapshot.deviceId) {
      return;
    }
    switch (snapshot.state) {
      case BleDeviceSessionState.idle:
        return;
      case BleDeviceSessionState.connecting:
        _transition(
          BleConnectionState.discovering,
          reason: 'sessionConnecting',
        );
      case BleDeviceSessionState.ready:
        _activeProfile = snapshot.confirmedProfile;
        // The Session reports ready before Manager has registered its
        // session-scoped output domain. Publish connection ready only after
        // _connectDiscoveredDeviceLocked completes that registration.
        return;
      case BleDeviceSessionState.failed:
      case BleDeviceSessionState.closed:
        // A Session can terminate itself after a link loss, without a caller
        // first entering [_disconnectLocked]. Clear Manager-owned telemetry
        // subscriptions on that path as well. The helper clears its list
        // synchronously, so a subsequent recovery/reset cannot cancel the
        // same subscription twice.
        unawaited(_cancelDeviceInfoSubs());
        _invalidateOwnedOutputTarget();
        _activeProfile = null;
        _currentDevice = null;
        final shouldRecover =
            snapshot.state == BleDeviceSessionState.failed &&
            snapshot.failureReason == BleDeviceSessionFailureReason.linkLost &&
            _recoveryCoordinator.hasRecoveryAuthorization;
        if (shouldRecover) {
          // Backoff, scan, GATT discovery and identity verification are one
          // connecting operation from the user's perspective. Do not publish
          // a terminal disconnected state until recovery is cancelled/fails.
          _transition(
            BleConnectionState.reconnecting,
            reason: 'linkLostRecoveryPending',
          );
          final requestGeneration = _profileRequestGeneration;
          unawaited(
            _recoverProfileSessionAfterLinkLoss(session, requestGeneration),
          );
        } else {
          _transition(
            BleConnectionState.disconnected,
            reason: snapshot.state.name,
          );
        }
    }
  }

  Future<void> _recoverProfileSessionAfterLinkLoss(
    BleDeviceSession failedSession,
    int requestGeneration,
  ) async {
    if (!identical(_deviceSession, failedSession) ||
        requestGeneration != _profileRequestGeneration) {
      return;
    }

    await _disconnectLocked(
      BleDisconnectReason.recoveryReset,
      publishDisconnected: false,
    );
    if (requestGeneration != _profileRequestGeneration) return;
    final recovered = await _recoveryCoordinator.ensureReady(isReady: false);
    if (recovered || requestGeneration != _profileRequestGeneration) return;

    // A finite recovery policy has reached its terminal failure. Retaining
    // authorization here would leave Registry holding this Profile slot even
    // though UI correctly shows the device as disconnected.
    _recoveryCoordinator.revokeRequest();
    _recoveryIdentity = null;
    _transition(BleConnectionState.degraded, reason: 'recoveryExhausted');
    _transition(BleConnectionState.disconnected, reason: 'recoveryExhausted');
  }

  Future<bool> _recoverDiscoveredDevice(BleDiscoveredDevice discovered) async {
    final requestGeneration = _profileRequestGeneration;
    try {
      final locator = _recoveryCandidateLocator;
      if (locator == null) {
        AppLogger().warning(
          '$_tag: recovery skipped because no candidate locator is bound',
        );
        return false;
      }
      final recoveryCandidate = await locator(discovered);
      if (recoveryCandidate == null ||
          requestGeneration != _profileRequestGeneration) {
        AppLogger().info(
          '$_tag: recovery scan did not find platform device '
          '${discovered.device.id}',
        );
        return false;
      }
      return await _runSupervisor(() async {
        await _connectDiscoveredDeviceLocked(
          recoveryCandidate,
          isRecovery: true,
          requestGeneration: requestGeneration,
        );
        return _deviceSession?.state == BleDeviceSessionState.ready;
      });
    } catch (error) {
      AppLogger().warning(
        '$_tag: Profile-session recovery attempt failed: $error',
      );
      return false;
    }
  }

  Future<_RecoveryDeviceIdentity> _resolveRecoveryIdentity({
    required BleDeviceSession session,
    required BleDeviceProfile profile,
    required BleDevice device,
  }) async {
    switch (profile.configuration.recoveryIdentityStrategy) {
      case BleRecoveryIdentityStrategy.platformDeviceId:
        return _RecoveryDeviceIdentity.platformDeviceId(
          profileId: profile.id,
          deviceId: device.id,
        );
      case BleRecoveryIdentityStrategy.serialNumber:
        final definition = profile.configuration.characteristicFor(
          BleCharacteristicRole.serialNumber,
        );
        final gatt = session.gattSession;
        if (definition?.serviceUuid == null || gatt == null) {
          throw const BleDeviceSessionException(
            'Serial-number identity is unavailable',
            reason: BleDeviceSessionFailureReason.identityReadFailed,
          );
        }
        try {
          final value = await gatt.read(
            BleGattCharacteristicRef(
              serviceUuid: definition!.serviceUuid!,
              characteristicUuid: definition.characteristicUuid,
            ),
          );
          final serial = String.fromCharCodes(value).trim();
          if (serial.isEmpty) {
            throw const BleDeviceSessionException(
              'Serial-number identity is empty',
              reason: BleDeviceSessionFailureReason.identityMismatch,
            );
          }
          _deviceSerialNumber = serial;
          return _RecoveryDeviceIdentity.serialNumber(
            profileId: profile.id,
            serialNumber: serial,
          );
        } on BleDeviceSessionException {
          rethrow;
        } catch (_) {
          throw const BleDeviceSessionException(
            'Could not read serial-number identity',
            reason: BleDeviceSessionFailureReason.identityReadFailed,
          );
        }
    }
  }

  /// Ensures the retained, Profile-confirmed request is ready for signal
  /// output. This never recreates a deprecated bare-device connection.
  Future<bool> ensureReadyForSignals() async {
    if (isConnected) return true;

    if (_recoveryCoordinator.hasRecoveryAuthorization) {
      return _recoveryCoordinator.ensureReady(isReady: false);
    }
    AppLogger().info(
      '$_tag: ensureReadyForSignals denied, no active profile-session request',
    );
    return false;
  }

  /// Reads and subscribes to telemetry declared by a confirmed Profile.
  ///
  /// This is deliberately Session/GATT based: the old bare-device discovery
  /// path must not be used to obtain data for a Profile-session connection.
  Future<void> _startSessionTelemetry(
    BleDeviceSession session,
    BleDeviceProfile profile,
  ) async {
    final gatt = session.gattSession;
    if (gatt == null) return;
    await _cancelDeviceInfoSubs();
    const roles = <BleCharacteristicRole>[
      BleCharacteristicRole.serialNumber,
      BleCharacteristicRole.batteryLevel,
      BleCharacteristicRole.deviceName,
      BleCharacteristicRole.currentGear,
      BleCharacteristicRole.vibrationType,
      BleCharacteristicRole.remainingTime,
      BleCharacteristicRole.controlSource,
    ];
    for (final role in roles) {
      final definition = profile.configuration.characteristicFor(role);
      final serviceUuid = definition?.serviceUuid;
      if (definition == null || serviceUuid == null) continue;
      final ref = BleGattCharacteristicRef(
        serviceUuid: serviceUuid,
        characteristicUuid: definition.characteristicUuid,
      );
      if (definition.supports(BleGattAccess.read)) {
        try {
          _handleTelemetryValue(role, await gatt.read(ref));
        } catch (error) {
          AppLogger().warning(
            '$_tag: session telemetry read $role failed: $error',
          );
        }
      }
      if (definition.supports(BleGattAccess.notify)) {
        try {
          final subscription = gatt
              .subscribe(ref)
              .listen(
                (value) {
                  if (identical(session, _deviceSession)) {
                    _handleTelemetryValue(role, value);
                  }
                },
                onError: (Object error, StackTrace stackTrace) {
                  AppLogger().warning(
                    '$_tag: session telemetry notification $role failed: $error',
                  );
                },
              );
          _deviceInfoSubs.add(subscription);
        } catch (error) {
          AppLogger().warning(
            '$_tag: session telemetry subscribe $role failed: $error',
          );
        }
      }
    }
  }

  void _handleTelemetryValue(BleCharacteristicRole role, List<int> value) {
    if (role == BleCharacteristicRole.serialNumber) {
      if (value.isNotEmpty) {
        _deviceSerialNumber = String.fromCharCodes(value).trim();
      }
      return;
    }
    _handleCharacteristicValue(role, value);
  }

  @override
  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) {
    if (reason == BleDisconnectReason.userDisconnect ||
        reason == BleDisconnectReason.dispose) {
      _profileRequestGeneration++;
      _recoveryCoordinator.revokeRequest();
      _recoveryIdentity = null;
    }
    _connectionGeneration++;
    _gattQueue.cancelPending();
    if (reason == BleDisconnectReason.userDisconnect &&
        _state != BleConnectionState.disconnected) {
      _transition(BleConnectionState.disconnecting, reason: reason.name);
    }
    return _runSupervisor(() => _disconnectLocked(reason));
  }

  Future<void> _invalidateOwnedOutputTarget({bool waitForCompletion = false}) {
    final target = _activeOutputTarget;
    _activeOutputTarget = null;
    if (target == null) return Future<void>.value();

    final invalidation = _outputRouter.invalidate(target);
    if (!waitForCompletion) {
      unawaited(invalidation);
      return Future<void>.value();
    }
    return invalidation;
  }

  Future<void> _disconnectLocked(
    BleDisconnectReason reason, {
    bool publishDisconnected = true,
  }) async {
    _connectionGeneration++;
    await _invalidateOwnedOutputTarget(waitForCompletion: true);
    // Notification cancellation disables CCCD at the platform layer. It must
    // happen while the GATT link is still valid; cancelling after session.close
    // can call setNotifyValue(false) on an already disconnected device.
    await _cancelDeviceInfoSubs();
    final session = _deviceSession;
    if (session != null) {
      _deviceSession = null;
      await _deviceSessionSub?.cancel();
      _deviceSessionSub = null;
      await session.close();
      _activeProfile = null;
      _currentDevice = null;
    }
    _activeProfile = null;
    _currentDevice = null;
    _deviceSerialNumber = null;
    if (publishDisconnected) {
      _transition(BleConnectionState.disconnected, reason: reason.name);
    }
  }

  /// Writes a profile-encoded signal to the endpoint confirmed for the active
  /// [BleDeviceSession].
  @override
  Future<bool> writeOutput(
    BleDeviceOutput output, {
    bool isSafetyStop = false,
  }) => _writeOutput(output, isSafetyStop: isSafetyStop);

  @override
  Future<bool> writeOutputForSession(
    BleDeviceOutput output, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) => _writeOutput(
    output,
    isSafetyStop: isSafetyStop,
    sessionGeneration: sessionGeneration,
  );

  Future<bool> _writeOutput(
    BleDeviceOutput output, {
    required bool isSafetyStop,
    int? sessionGeneration,
  }) async {
    if (!isSafetyStop && !_isCurrentSessionGeneration(sessionGeneration)) {
      AppLogger().info('$_tag: rejected stale session profile output');
      return false;
    }
    final session = _deviceSession;
    if (session == null) {
      // A payload is writable only after BleDeviceSession has confirmed both
      // the profile and its GATT endpoints.  In particular, do not fall back
      // to a characteristic retained by the deprecated bare-device path:
      // that path has no session-level proof that this output belongs to the
      // connected device.
      AppLogger().info('$_tag: rejected output without a ready device session');
      return false;
    }
    final profile = session.confirmedProfile;
    final gatt = session.gattSession;
    if (session.state != BleDeviceSessionState.ready ||
        profile == null ||
        gatt == null ||
        profile.id != output.profileId ||
        !_sameEndpoint(profile.signalEndpoints, output.signalEndpoints)) {
      AppLogger().info(
        '$_tag: rejected output for inactive or mismatched profile',
      );
      return false;
    }

    Future<bool> performWrite() async {
      if (!identical(session, _deviceSession) ||
          session.state != BleDeviceSessionState.ready) {
        return false;
      }
      try {
        await gatt.write(
          BleGattCharacteristicRef(
            serviceUuid: output.signalEndpoints.serviceUuid,
            characteristicUuid: output.signalEndpoints.writeCharacteristicUuid,
          ),
          output.payload,
        );
        return identical(session, _deviceSession) &&
            session.state == BleDeviceSessionState.ready;
      } catch (error, stackTrace) {
        AppLogger().error(
          '$_tag: profile output write failed',
          error: error,
          stackTrace: stackTrace,
        );
        return false;
      }
    }

    final queued =
        isSafetyStop
            ? _gattQueue.run<bool>(
              type: 'profileSafetyStop',
              priority: GattCommandPriority.safety,
              action: performWrite,
              onLog: _logGattCommand,
            )
            : _gattQueue.tryRun<bool>(
              type: 'profileWrite',
              action: performWrite,
              onLog: _logGattCommand,
            );
    if (queued == null) return false;
    try {
      return await queued;
    } on GattCommandCancelled {
      return false;
    }
  }

  bool _sameEndpoint(BleSignalEndpoints left, BleSignalEndpoints right) =>
      left.serviceUuid.toUpperCase() == right.serviceUuid.toUpperCase() &&
      left.writeCharacteristicUuid.toUpperCase() ==
          right.writeCharacteristicUuid.toUpperCase();

  bool _isCurrentSessionGeneration(int? sessionGeneration) {
    final checker = _isSessionGenerationActive;
    return sessionGeneration == null ||
        checker == null ||
        checker(sessionGeneration);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _profileRequestGeneration++;
    _recoveryCoordinator.revokeRequest();
    _connectionGeneration++;
    _gattQueue.cancelPending();
    final session = _deviceSession;
    _deviceSession = null;
    await _deviceSessionSub?.cancel();
    _deviceSessionSub = null;
    await _cancelDeviceInfoSubs();
    if (session != null) await session.close();
    if (_ownsOutputRouter) await _outputRouter.dispose();
    await _connectionStateController.close();
    await _deviceInfoController.close();
  }

  Future<void> _cancelDeviceInfoSubs() async {
    if (_deviceInfoSubs.isEmpty) {
      return;
    }
    final subs = List<StreamSubscription<List<int>>>.from(_deviceInfoSubs);
    _deviceInfoSubs.clear();
    for (final sub in subs) {
      try {
        await sub.cancel();
      } catch (error) {
        // Link loss may make a plugin-side notify-disable fail while the
        // StreamSubscription is being torn down. Disconnect still has to
        // converge to its terminal state.
        AppLogger().warning(
          '$_tag: session telemetry cancellation failed: $error',
        );
      }
    }
  }

  void _handleCharacteristicValue(BleCharacteristicRole role, List<int> value) {
    if (value.isEmpty) return;

    final info = <String, dynamic>{};

    switch (role) {
      case BleCharacteristicRole.batteryLevel:
        info['batteryLevel'] = value[0] & 0xFF;
      case BleCharacteristicRole.deviceName:
        info['deviceName'] = String.fromCharCodes(value);
      case BleCharacteristicRole.currentGear:
        info['currentGear'] = value;
      case BleCharacteristicRole.vibrationType:
        info['vibrationType'] = value[0] & 0xFF;
      case BleCharacteristicRole.remainingTime:
        info['remainingTime'] = value[0] & 0xFF;
      case BleCharacteristicRole.controlSource:
        info['controlSource'] = value[0] & 0xFF;
      default:
        break;
    }

    if (info.isNotEmpty) {
      _lastDeviceInfo = {..._lastDeviceInfo, ...info};
      _deviceInfoController.add(Map<String, dynamic>.from(_lastDeviceInfo));
    }
  }

  Future<void> _recoveryDelay(int attempt) {
    final override = _recoveryDelayOverride;
    if (override != null) return override(attempt);
    final base = _signalPathRecoveryDelays[attempt];
    final jitter = Duration(milliseconds: _recoveryJitter.nextInt(251));
    return Future<void>.delayed(base + jitter);
  }

  Future<T> _runSupervisor<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    final previous = _supervisorTail;
    _supervisorTail = previous.catchError((_) {}).then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _transition(BleConnectionState next, {required String reason}) {
    final previous = _state;
    if (previous == next) return;
    if (!_isLegalTransition(previous, next)) {
      AppLogger().error(
        '$_tag: [BT-Sync] illegal state transition '
        '${previous.name}->${next.name} reason=$reason',
      );
    }
    _state = next;
    AppLogger().info(
      '$_tag: [BT-Sync] state ${previous.name}->${next.name} '
      'reason=$reason session=$_connectionSessionId '
      'generation=$_connectionGeneration intent=$hasConnectionIntent',
    );
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(next);
    }
  }

  void _logGattCommand(String message) {
    AppLogger().info(
      '$_tag: [BT-Sync] GattQueue $message '
      'generation=$_connectionGeneration session=$_connectionSessionId',
    );
  }

  bool _isLegalTransition(BleConnectionState from, BleConnectionState to) {
    if (to == BleConnectionState.disconnected) return true;
    return switch (from) {
      BleConnectionState.disconnected =>
        to == BleConnectionState.connecting ||
            to == BleConnectionState.reconnecting ||
            to == BleConnectionState.degraded,
      BleConnectionState.connecting || BleConnectionState.reconnecting =>
        to == BleConnectionState.discovering ||
            to == BleConnectionState.degraded ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.discovering =>
        to == BleConnectionState.ready ||
            to == BleConnectionState.degraded ||
            to == BleConnectionState.reconnecting ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.ready =>
        to == BleConnectionState.reconnecting ||
            to == BleConnectionState.degraded ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.degraded =>
        to == BleConnectionState.discovering ||
            to == BleConnectionState.reconnecting ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.disconnecting => false,
    };
  }
}

/// Session-scoped proof retained only while an authorized recovery request is
/// alive. It deliberately never becomes a persisted device record.
class _RecoveryDeviceIdentity {
  const _RecoveryDeviceIdentity._({
    required this.profileId,
    required this.kind,
    required this.value,
  });

  factory _RecoveryDeviceIdentity.platformDeviceId({
    required String profileId,
    required String deviceId,
  }) => _RecoveryDeviceIdentity._(
    profileId: profileId,
    kind: BleRecoveryIdentityStrategy.platformDeviceId,
    value: deviceId,
  );

  factory _RecoveryDeviceIdentity.serialNumber({
    required String profileId,
    required String serialNumber,
  }) => _RecoveryDeviceIdentity._(
    profileId: profileId,
    kind: BleRecoveryIdentityStrategy.serialNumber,
    value: serialNumber,
  );

  final String profileId;
  final BleRecoveryIdentityStrategy kind;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is _RecoveryDeviceIdentity &&
      other.profileId == profileId &&
      other.kind == kind &&
      other.value == value;

  @override
  int get hashCode => Object.hash(profileId, kind, value);
}

/// Shared Profile catalog for Discovery and all connection managers.
final bleDeviceProfilesProvider = Provider<List<BleDeviceProfile>>(
  (ref) => createSupportedBleDeviceProfiles(),
);

/// Shared platform boundary for BLE discovery and every per-device manager.
///
/// The adapter is stateless, but composing it here ensures that Registry
/// entries receive the same platform boundary rather than constructing hidden
/// defaults of their own.
final blePlatformAdapterProvider = Provider<BlePlatformAdapter>(
  (ref) => const FlutterBluePlusPlatformAdapter(),
);

/// Shared, pure Profile resolver for Discovery and every connection Manager.
final bleDeviceProfileResolverProvider = Provider<BleDeviceProfileResolver>(
  (ref) => BleDeviceProfileResolver(ref.watch(bleDeviceProfilesProvider)),
);

/// Shared platform-device lookup boundary used by every connection Manager.
final blePlatformDeviceFinderProvider =
    Provider<BlePlatformDevice Function(String deviceId)>(
      (ref) => ref.watch(blePlatformAdapterProvider).deviceFromId,
    );

/// Shared output-domain registry for every runtime BLE connection.
///
/// It is intentionally composed above both [BleConnectionRegistry] and
/// per-device connection managers. A manager may register or invalidate only
/// its own target, but never owns the router's lifecycle.
final bleDeviceOutputRouterProvider = Provider<BleDeviceOutputRouter>((ref) {
  final router = BleDeviceOutputRouter();
  ref.onDispose(() => unawaited(router.dispose()));
  return router;
});

/// Creates one independent connection manager for each Registry entry.
///
/// The factory captures only shared, immutable composition dependencies. Its
/// result deliberately owns all mutable connection state (Session, GATT queue,
/// recovery coordinator and subscriptions) so two entries never share a
/// device lifecycle.
final bleRegistryManagerFactoryProvider = Provider<BleRegistryManagerFactory>((
  ref,
) {
  final lifecycle = ref.watch(sessionLifecycleProvider);
  final platform = ref.watch(blePlatformAdapterProvider);
  final profiles = ref.watch(bleDeviceProfilesProvider);
  final profileResolver = ref.watch(bleDeviceProfileResolverProvider);
  final platformDeviceFinder = ref.watch(blePlatformDeviceFinderProvider);
  final outputRouter = ref.watch(bleDeviceOutputRouterProvider);
  return () => BleConnectionManager(
    platform: platform,
    isSessionGenerationActive: lifecycle.isActiveGeneration,
    profiles: profiles,
    profileResolver: profileResolver,
    platformDeviceFinder: platformDeviceFinder,
    outputRouter: outputRouter,
    managesOutputTargets: false,
  );
});

/// Core-owned, Profile-aware discovery boundary.
///
/// Registry is its only production consumer. A connection manager never owns
/// this service, so per-device managers cannot start competing platform scans.
final bleDeviceDiscoveryProvider = Provider<BleDeviceDiscovery>((ref) {
  final platform = ref.watch(blePlatformAdapterProvider);
  final resolver = ref.watch(bleDeviceProfileResolverProvider);
  return BleDeviceDiscoveryService(
    scanner: BleScanner(platform: platform),
    resolver: resolver,
  );
});

/// Registry composition entry point for feature scanning and candidate
/// connection. Each Entry receives a fresh manager from
/// [bleRegistryManagerFactoryProvider].
final bleConnectionRegistryProvider = Provider<BleConnectionRegistry>((ref) {
  final discoveryService = ref.watch(bleDeviceDiscoveryProvider);
  final managerFactory = ref.watch(bleRegistryManagerFactoryProvider);
  final outputRouter = ref.watch(bleDeviceOutputRouterProvider);
  final registry = BleConnectionRegistry(
    discoveryService: discoveryService,
    managerFactory: managerFactory,
    identityResolver: const BleProfileConfirmedDeviceIdentityResolver(),
    outputRouter: outputRouter,
  );
  ref.onDispose(registry.dispose);
  return registry;
});
