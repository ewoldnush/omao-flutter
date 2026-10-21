import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:riverpod/riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import 'ble_device_profile.dart';
import 'ble_device_profile_resolver.dart';
import 'ble_device_discovery_service.dart';
import 'ble_device_session.dart';
import 'ble_device_output_encoder.dart';
import 'ble_device_protocol.dart';
import 'ble_gatt_session.dart';
import 'ble_platform_adapter.dart';
import 'ble_scanner.dart';
import 'ble_signal_transport.dart';
import 'gatt_command_queue.dart';
import 'models/ble_device.dart';
import 'profiles/legacy_dual_motor_ble_device_profile.dart';

part 'ble_connection_manager.g.dart';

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
  });

  final BleDevice device;
  final int sessionId;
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
  operationFailed,
}

class BleScanException implements Exception {
  const BleScanException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Manages BLE scanning, connection, and disconnection.
class BleConnectionManager
    implements
        SessionAwareBleSignalTransport,
        BleDeviceOutputTransport,
        SessionAwareBleDeviceOutputTransport {
  static const _tag = 'BleConnectionManager';

  /// 连续写失败达到该次数才考虑降级，单次失败视为瞬时抖动。
  static const _maxConsecutiveWriteFailures = 3;

  /// 单个 GATT 读/订阅操作的超时，避免设备无响应时阻塞整条串行队列。
  static const _gattOperationTimeout = Duration(seconds: 3);
  static const _serviceDiscoveryTimeout = Duration(seconds: 10);

  /// 信号通路丢失后的原地恢复退避序列，用尽仍失败则真断开链路。
  static const _defaultSignalPathRecoveryDelays = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];
  static const _maxRecoveryCyclesPerIntent = 3;
  static const _connectionIntentLifetime = Duration(minutes: 10);

  BleConnectionManager({
    BlePlatformAdapter? platform,
    List<BleDeviceProfile>? profiles,
    List<Duration>? signalPathRecoveryDelays,
    Random? recoveryJitter,
    Future<void> Function(int attempt)? recoveryDelay,
    Duration? gattOperationTimeout,
    Duration? serviceDiscoveryTimeout,
    bool Function(int sessionGeneration)? isSessionGenerationActive,
    BleScanSource? scanSource,
  }) : _platform = platform ?? const FlutterBluePlusPlatformAdapter(),
       _profiles = List<BleDeviceProfile>.unmodifiable(
         profiles ?? <BleDeviceProfile>[LegacyDualMotorBleDeviceProfile()],
       ),
       _signalPathRecoveryDelays =
           signalPathRecoveryDelays ?? _defaultSignalPathRecoveryDelays,
       _recoveryJitter = recoveryJitter ?? Random(),
       _recoveryDelayOverride = recoveryDelay,
       _gattOperationTimeoutOverride = gattOperationTimeout,
       _serviceDiscoveryTimeoutOverride = serviceDiscoveryTimeout,
       _isSessionGenerationActive = isSessionGenerationActive {
    _discoveryService = BleDeviceDiscoveryService(
      scanner: scanSource ?? BleScanner(platform: _platform),
      resolver: BleDeviceProfileResolver(_profiles),
    );
  }

  final BlePlatformAdapter _platform;
  final List<BleDeviceProfile> _profiles;
  final List<Duration> _signalPathRecoveryDelays;
  final Future<void> Function(int attempt)? _recoveryDelayOverride;
  final Duration? _gattOperationTimeoutOverride;
  final Duration? _serviceDiscoveryTimeoutOverride;
  final bool Function(int sessionGeneration)? _isSessionGenerationActive;
  late final BleDeviceDiscoveryService _discoveryService;
  final Map<String, BleDiscoveredDevice> _discoveredDevices =
      <String, BleDiscoveredDevice>{};

  Duration get _effectiveGattOperationTimeout =>
      _gattOperationTimeoutOverride ?? _gattOperationTimeout;

  Duration get _effectiveServiceDiscoveryTimeout =>
      _serviceDiscoveryTimeoutOverride ?? _serviceDiscoveryTimeout;

  BlePlatformDevice? _connectedDevice;
  BleDeviceSession? _deviceSession;
  StreamSubscription<BleDeviceSessionSnapshot>? _deviceSessionSub;
  BlePlatformCharacteristic? _writeCharacteristic;
  BlePlatformCharacteristic? _notifyCharacteristic;
  BleDeviceProfile? _activeProfile;
  final Map<String, BleDeviceProfileResolutionInput> _scanInputs =
      <String, BleDeviceProfileResolutionInput>{};
  final Map<String, List<BleDeviceProfile>> _scanCandidates =
      <String, List<BleDeviceProfile>>{};

  final _connectionStateController =
      StreamController<BleConnectionState>.broadcast();
  final _deviceInfoController =
      StreamController<Map<String, dynamic>>.broadcast();

  StreamSubscription<bool>? _connectionSub;
  StreamSubscription<List<int>>? _notifySub;
  final List<StreamSubscription<List<int>>> _deviceInfoSubs =
      <StreamSubscription<List<int>>>[];

  final GattCommandQueue _gattQueue = GattCommandQueue();
  bool _hasLoggedGattBusySkip = false;

  int _consecutiveWriteFailures = 0;
  Future<bool>? _recoveryInFlight;
  Future<void>? _connectInFlight;
  Future<void> _supervisorTail = Future<void>.value();

  /// 连接代数，用于让上一轮连接残留的平台事件失效。
  int _connectionGeneration = 0;
  int _connectionSessionId = 0;
  int _intentGeneration = 0;
  _ConnectionIntent? _connectionIntent;
  BleConnectionState _state = BleConnectionState.disconnected;
  final Random _recoveryJitter;

  BleDevice? _currentDevice;
  BleDevice? _lastKnownDevice;
  String? _deviceSerialNumber;
  Map<String, dynamic> _lastDeviceInfo = <String, dynamic>{};

  Stream<BleConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  BleConnectionState get connectionState => _state;

  /// 设备上报信息流（电池、档位等）
  Stream<Map<String, dynamic>> get deviceInfoStream =>
      _deviceInfoController.stream;

  BleDevice? get connectedDevice => _currentDevice;

  /// Last device that connected successfully; used to recover after Unity
  /// container switches that drop the GATT session.
  BleDevice? get lastKnownDevice => _lastKnownDevice;

  bool get hasConnectionIntent => _connectionIntent != null;

  /// 已连接设备的序列号（如 DVS251NRWWST20250930001）
  String? get deviceSerialNumber => _deviceSerialNumber;

  /// Profile selected for the active GATT session, if one has been resolved.
  BleDeviceProfile? get activeProfile => _activeProfile;

  /// The profile-confirmed connection path. Legacy connections keep using the
  /// existing platform/GATT fields until their migration is complete.
  BleDeviceSession? get activeSession => _deviceSession;

  /// Monotonically increasing identifier for the current BLE connection.
  ///
  /// This scopes in-memory output ownership to one physical connection. It is
  /// not a persistent hardware identifier.
  int get connectionSessionId => _connectionSessionId;

  /// 物理链路是否仍在。仅供内部恢复流程判断，不代表可以发信。
  @override
  bool get hasActiveLink =>
      _connectedDevice != null ||
      _deviceSession?.state == BleDeviceSessionState.ready;

  /// 对外的「已连接」语义 = 链路在 **且** 信号通路可用。
  /// 平台仍报连接但特征句柄丢失时按未连接对外呈现，避免用户以为能下发强度。
  @override
  bool get isConnected =>
      (_connectedDevice != null && _writeCharacteristic != null) ||
      _deviceSession?.state == BleDeviceSessionState.ready;

  Map<String, dynamic> get lastDeviceInfo =>
      Map<String, dynamic>.unmodifiable(_lastDeviceInfo);

  /// Discovers feature-safe device candidates through the Profile-aware path.
  ///
  /// The complete [BleDiscoveredDevice] records remain private to Core BLE so
  /// a later connection can validate their candidate profiles against GATT.
  Stream<List<BleDeviceCandidate>> discoverDevices(
    BleScanRequest request,
  ) async* {
    await _discoveryService.stop();
    _discoveredDevices.clear();
    await for (final discovered in _discoveryService.discover(request)) {
      for (final device in discovered) {
        _discoveredDevices[device.device.id] = device;
      }
      yield List<BleDeviceCandidate>.unmodifiable(
        _discoveredDevices.values.map((device) => device.candidate),
      );
    }
  }

  /// Stops the active Profile-aware discovery task.
  ///
  /// Cached discovery records intentionally remain available until a new
  /// discovery begins, so a selected candidate can be connected afterwards.
  Future<void> stopDiscovery() => _discoveryService.stop();

  /// Connects a feature-selected candidate through the profile-confirming
  /// session path and returns an operation-specific result.
  ///
  /// Expected connection failures are represented by [BleConnectionFailed],
  /// so feature code never has to parse an exception or inspect GATT state.
  /// The current implementation accepts the request as the explicit origin of
  /// a connection attempt; automatic recovery for profile sessions is added
  /// separately from this one-shot operation result.
  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  ) async {
    final discovered = _discoveredDevices[candidate.device.id];
    if (discovered == null) {
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.candidateUnavailable,
      );
    }

    await stopDiscovery();
    try {
      await connectDiscoveredDevice(discovered);
      final device = _currentDevice;
      if (device == null) {
        return BleConnectionFailed(
          candidate: candidate,
          reason: BleConnectionFailureReason.cancelled,
        );
      }
      return BleConnectionSucceeded(
        candidate: candidate,
        device: device,
        sessionId: _connectionSessionId,
      );
    } on BleDeviceSessionException catch (error) {
      return BleConnectionFailed(
        candidate: candidate,
        reason: _mapSessionFailureReason(error.reason),
      );
    } on GattCommandCancelled {
      return BleConnectionFailed(
        candidate: candidate,
        reason: BleConnectionFailureReason.cancelled,
      );
    } catch (_) {
      rethrow;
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

  // /// 扫描附近的 OMAO 设备
  // Stream<List<BleDevice>> scanDevices({
  //   Duration timeout = const Duration(seconds: 10),
  // }) {
  //   final discoveredDevices = <String, BleDevice>{};
  //   final controller = StreamController<List<BleDevice>>();
  //
  //   FlutterBluePlus.startScan(
  //     timeout: timeout,
  //     androidUsesFineLocation: true,
  //   );
  //
  //   final scanSub = FlutterBluePlus.scanResults.listen((results) {
  //     for (final r in results) {
  //       if (!_isTargetDevice(r)) continue;
  //
  //       final deviceName = r.advertisementData.advName.isNotEmpty
  //           ? r.advertisementData.advName
  //           : r.device.platformName;
  //
  //       if (deviceName.isEmpty) continue;
  //
  //       discoveredDevices[r.device.remoteId.str] = BleDevice(
  //         id: r.device.remoteId.str,
  //         name: deviceName,
  //         rssi: r.rssi,
  //       );
  //       controller.add(discoveredDevices.values.toList());
  //     }
  //   });
  //
  //   FlutterBluePlus.isScanning.listen((scanning) {
  //     if (!scanning) {
  //       scanSub.cancel();
  //       controller.close();
  //     }
  //   });
  //
  //   return controller.stream;
  // }

  /// 扫描附近的 OMAO 设备,修复首次无法连接蓝牙
  Stream<List<BleDevice>> scanDevices({
    Duration timeout = const Duration(seconds: 10),
  }) async* {
    final discoveredDevices = <String, BleDevice>{};
    final controller = StreamController<List<BleDevice>>();
    StreamSubscription<List<ScanResult>>? scanSub;
    StreamSubscription<bool>? scanStateSub;

    Future<void> cancelSubscriptions() async {
      await scanSub?.cancel();
      await scanStateSub?.cancel();
      scanSub = null;
      scanStateSub = null;
    }

    Future<void> closeController() async {
      if (!controller.isClosed) {
        await controller.close();
      }
    }

    controller.onCancel = () async {
      await cancelSubscriptions();
      if (_platform.isScanningNow) {
        await _platform.stopScan();
      }
    };

    try {
      final isSupported = await _platform.isSupported;
      if (!isSupported) {
        throw const BleScanException('当前设备不支持蓝牙');
      }

      // iOS CoreBluetooth 冷启动时首个状态是 unknown，需等其过渡到确定状态
      final adapterState = await _platform.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => BluetoothAdapterState.off,
          );
      if (adapterState != BluetoothAdapterState.on) {
        throw const BleScanException('请先开启蓝牙');
      }

      await _platform.stopScan();

      scanSub = _platform.scanResults.listen(
        (results) {
          for (final result in results) {
            if (!_isTargetDevice(result)) {
              continue;
            }

            final deviceName =
                result.advertisementData.advName.isNotEmpty
                    ? result.advertisementData.advName
                    : result.device.platformName;

            if (deviceName.isEmpty) {
              continue;
            }

            discoveredDevices[result.device.remoteId.str] = BleDevice(
              id: result.device.remoteId.str,
              name: deviceName,
              rssi: result.rssi,
            );
            controller.add(discoveredDevices.values.toList());
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          AppLogger().error(
            '$_tag: scan stream failed',
            error: error,
            stackTrace: stackTrace,
          );
          controller.addError(error, stackTrace);
          unawaited(() async {
            await _platform.stopScan();
            await closeController();
          }());
        },
      );

      var hasStartedScanning = false;
      scanStateSub = _platform.isScanning.listen((scanning) {
        if (scanning) {
          hasStartedScanning = true;
          return;
        }

        if (!hasStartedScanning) {
          return;
        }

        unawaited(cancelSubscriptions());
        unawaited(closeController());
      });

      await _platform.startScan(
        timeout: timeout,
        androidUsesFineLocation: true,
      );
    } catch (error, stackTrace) {
      AppLogger().error(
        '$_tag: start scan failed',
        error: error,
        stackTrace: stackTrace,
      );
      controller.addError(error, stackTrace);
      await cancelSubscriptions();
      await closeController();
    }

    try {
      yield* controller.stream;
    } finally {
      await cancelSubscriptions();
    }
  }

  /// 停止扫描
  Future<void> stopScan() async {
    await _platform.stopScan();
  }

  /// Connects a discovery result through the profile-confirming session path.
  ///
  /// Unlike [connect], this entry point deliberately requires the complete
  /// discovery context rather than a bare device id. The session can therefore
  /// validate the advertised candidates against discovered GATT facts before
  /// normal signal output is enabled.
  Future<BleDeviceProfile> connectDiscoveredDevice(
    BleDiscoveredDevice discoveredDevice,
  ) async {
    await _runSupervisor(() async {
      await _disconnectLocked(BleDisconnectReason.recoveryReset);
    });

    final session = BleDeviceSession(
      discoveredDevice: discoveredDevice,
      device: _platform.deviceFromId(discoveredDevice.device.id),
      resolver: BleDeviceProfileResolver(_profiles),
    );
    _deviceSession = session;
    await _deviceSessionSub?.cancel();
    _deviceSessionSub = session.states.listen(_onDeviceSessionSnapshot);

    _transition(BleConnectionState.connecting, reason: 'discoveredDevice');
    try {
      final profile = await session.connect();
      if (!identical(_deviceSession, session)) {
        throw StateError('The device session was replaced while connecting');
      }
      _activeProfile = profile;
      _currentDevice = discoveredDevice.device.copyWith(isConnected: true);
      _lastKnownDevice = _currentDevice;
      _lastDeviceInfo = {'deviceName': discoveredDevice.device.name};
      _connectionSessionId++;
      _transition(BleConnectionState.ready, reason: 'profileConfirmed');
      return profile;
    } catch (_) {
      if (identical(_deviceSession, session)) {
        _deviceSession = null;
        await _deviceSessionSub?.cancel();
        _deviceSessionSub = null;
        _activeProfile = null;
        _currentDevice = null;
        _transition(BleConnectionState.disconnected, reason: 'sessionFailed');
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
        _transition(BleConnectionState.ready, reason: 'sessionReady');
      case BleDeviceSessionState.failed:
      case BleDeviceSessionState.closed:
        _activeProfile = null;
        _currentDevice = null;
        _transition(
          BleConnectionState.disconnected,
          reason: snapshot.state.name,
        );
    }
  }

  /// Creates an in-memory user-authorized connection intent and connects.
  /// App restarts intentionally lose this intent, so background flows cannot
  /// reconnect merely because a persisted device binding exists.
  Future<void> requestConnect(BleDevice device) {
    final existingIntent = _connectionIntent;
    final existingConnect = _connectInFlight;
    // Both the automatic single-device picker and a user tap can reach this
    // method before the controller UI has observed `connecting`. Deduplicate
    // at the manager boundary so they cannot queue two native connect calls.
    if (existingConnect != null && existingIntent?.device.id == device.id) {
      return existingConnect;
    }
    final intent = _ConnectionIntent(
      generation: ++_intentGeneration,
      device: device,
    );
    _connectionIntent = intent;
    _lastKnownDevice = device;
    final connect = _runSupervisor(
      () => _connectLocked(device, intent, isRecovery: false),
    );
    _connectInFlight = connect;
    connect.then<void>(
      (_) {
        if (identical(_connectInFlight, connect)) {
          _connectInFlight = null;
        }
      },
      onError: (_, __) {
        if (identical(_connectInFlight, connect)) {
          _connectInFlight = null;
        }
      },
    );
    return connect;
  }

  /// Backwards-compatible user initiated entry point.
  Future<void> connect(BleDevice device) => requestConnect(device);

  Future<void> _connectLocked(
    BleDevice device,
    _ConnectionIntent intent, {
    required bool isRecovery,
  }) async {
    if (isConnected && _currentDevice?.id == device.id) {
      AppLogger().info(
        '$_tag: [BT-Sync] connect skipped, already ready device=${device.name}',
      );
      _transition(BleConnectionState.ready, reason: 'alreadyReady');
      return;
    }

    if (_connectedDevice != null) {
      await _disconnectLocked(BleDisconnectReason.recoveryReset);
    }

    _assertIntent(intent);
    _transition(
      isRecovery
          ? BleConnectionState.reconnecting
          : BleConnectionState.connecting,
      reason: isRecovery ? 'authorizedRecovery' : 'userConnect',
    );
    AppLogger().info('$_tag: connecting to ${device.name} (${device.id})');

    // 旧订阅必须先取消，否则上一轮设备的 disconnected 事件会把新连接一并清掉。
    await _connectionSub?.cancel();
    _connectionSub = null;
    final generation = ++_connectionGeneration;
    BlePlatformDevice? btDevice;

    try {
      btDevice = _platform.deviceFromId(device.id);

      await btDevice.connect(
        autoConnect: false,
        timeout: const Duration(seconds: 15),
      );
      _assertIntent(intent);

      _connectedDevice = btDevice;
      _currentDevice = device.copyWith(isConnected: true);
      _lastDeviceInfo = {'deviceName': device.name};
      _consecutiveWriteFailures = 0;

      _connectionSub = btDevice.connectionState.listen((state) {
        if (generation != _connectionGeneration) {
          AppLogger().info(
            '$_tag: [BT-Sync] ignore stale connectionState=$state '
            'generation=$generation current=$_connectionGeneration',
          );
          return;
        }
        AppLogger().info(
          '$_tag: [BT-Sync] platform connectionState=$state '
          'device=${device.name} ts=${DateTime.now().toIso8601String()}',
        );
        if (!state) {
          _onPlatformDisconnected(generation);
        }
      });

      _transition(BleConnectionState.discovering, reason: 'linkConnected');
      await _discoverAndSetupServices(btDevice, generation);
      _assertIntent(intent);
      if (generation != _connectionGeneration ||
          _writeCharacteristic == null ||
          _state == BleConnectionState.degraded) {
        throw StateError('GATT setup completed without a valid write path');
      }

      _connectionSessionId++;
      _transition(BleConnectionState.ready, reason: 'gattReady');
      AppLogger().info(
        '$_tag: [BT-Sync] connected to ${device.name} '
        'write=${_writeCharacteristic != null} notify=${_notifyCharacteristic != null} '
        'session=$_connectionSessionId generation=$generation '
        'ts=${DateTime.now().toIso8601String()}',
      );
    } catch (e, stackTrace) {
      AppLogger().error('$_tag: connection failed', error: e);
      _connectionGeneration++;
      await _connectionSub?.cancel();
      _connectionSub = null;
      // A physical link can exist even when discovery/setup failed. Explicitly
      // release it so the peripheral can advertise again.
      try {
        await btDevice?.disconnect();
      } catch (disconnectError, disconnectStackTrace) {
        AppLogger().error(
          '$_tag: cleanup disconnect after setup failure failed',
          error: disconnectError,
          stackTrace: disconnectStackTrace,
        );
      }
      await _clearConnectionFields(clearCurrentDevice: true);
      _transition(BleConnectionState.disconnected, reason: 'connectFailed');
      AppLogger().debug('$_tag: connect failure stackTrace=$stackTrace');
      rethrow;
    }
  }

  /// Ensures GATT is ready to accept signal writes. Re-discovers services when
  /// the link looks connected but characteristics were cleared, or reconnects
  /// the last known device after an implicit disconnect.
  Future<bool> ensureReadyForSignals() async {
    if (isConnected) return true;

    final intent = _connectionIntent;
    if (intent == null) {
      AppLogger().info(
        '$_tag: [BT-Sync] ensureReadyForSignals denied, no user intent',
      );
      return false;
    }

    final existing = _recoveryInFlight;
    if (existing != null) return existing;

    final recovery = _runSupervisor(() => _recoverLocked(intent));
    _recoveryInFlight = recovery;
    try {
      return await recovery;
    } finally {
      if (identical(_recoveryInFlight, recovery)) {
        _recoveryInFlight = null;
      }
    }
  }

  Future<void> requestDisconnect({
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  }) {
    if (reason == BleDisconnectReason.userDisconnect ||
        reason == BleDisconnectReason.dispose) {
      _connectionIntent = null;
      _intentGeneration++;
    }
    _connectionGeneration++;
    _gattQueue.cancelPending();
    return _runSupervisor(() => _disconnectLocked(reason));
  }

  /// Backwards-compatible user initiated disconnect entry point.
  Future<void> disconnect() => requestDisconnect();

  Future<void> _disconnectLocked(BleDisconnectReason reason) async {
    _connectionGeneration++;
    final session = _deviceSession;
    if (session != null) {
      _deviceSession = null;
      await _deviceSessionSub?.cancel();
      _deviceSessionSub = null;
      await session.close();
      _activeProfile = null;
      _currentDevice = null;
    }
    final device = _connectedDevice;
    if (device == null) {
      await _clearConnectionFields();
      _transition(BleConnectionState.disconnected, reason: reason.name);
      return;
    }
    _transition(BleConnectionState.disconnecting, reason: reason.name);
    AppLogger().info('$_tag: disconnecting reason=${reason.name}');

    try {
      await _notifySub?.cancel();
      _notifySub = null;
      await device.disconnect();
    } catch (e) {
      AppLogger().error('$_tag: disconnect error', error: e);
    } finally {
      await _clearConnectionFields();
      _transition(BleConnectionState.disconnected, reason: reason.name);
    }
  }

  /// 写入原始蓝牙负载
  @override
  Future<bool> writePayload(
    Uint8List payload, {
    bool isSafetyStop = false,
  }) async {
    return _writePayload(payload, isSafetyStop: isSafetyStop);
  }

  @override
  Future<bool> writePayloadForSession(
    Uint8List payload, {
    required int sessionGeneration,
    bool isSafetyStop = false,
  }) async {
    return _writePayload(
      payload,
      isSafetyStop: isSafetyStop,
      sessionGeneration: sessionGeneration,
    );
  }

  /// Writes a profile-encoded signal to the endpoint confirmed for the active
  /// [BleDeviceSession]. This is intentionally separate from [writePayload],
  /// whose UUID-less semantics exist only for the legacy protocol path.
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
      // OMAO-ONE still uses the established manager connection path during
      // migration. That path has nevertheless resolved an active Profile, so
      // it may use Profile output only for its exact declared endpoint.
      final profile = _activeProfile;
      if (profile == null ||
          profile.id != output.profileId ||
          !_sameEndpoint(profile.signalEndpoints, output.signalEndpoints)) {
        AppLogger().info(
          '$_tag: rejected output for inactive or mismatched legacy profile',
        );
        return false;
      }
      return _writePayload(
        output.payload,
        isSafetyStop: isSafetyStop,
        sessionGeneration: sessionGeneration,
      );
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

  Future<bool> _writePayload(
    Uint8List payload, {
    required bool isSafetyStop,
    int? sessionGeneration,
  }) async {
    if (!isSafetyStop && !_isCurrentSessionGeneration(sessionGeneration)) {
      AppLogger().info('$_tag: rejected stale session BLE write');
      return false;
    }
    if (_connectedDevice == null ||
        (!isSafetyStop && _writeCharacteristic == null)) {
      AppLogger().info(
        '$_tag: [BT-Sync] skip writePayload '
        'connected=${_connectedDevice != null} '
        'hasWrite=${_writeCharacteristic != null} '
        'payloadLen=${payload.length}',
      );
      return false;
    }

    final generation = _connectionGeneration;
    Future<bool> performWrite() async {
      if (!isSafetyStop && !_isCurrentSessionGeneration(sessionGeneration)) {
        return false;
      }
      if (generation != _connectionGeneration) return false;
      final writeCharacteristic = _writeCharacteristic;
      if (writeCharacteristic == null) return false;
      try {
        final withoutResponse =
            writeCharacteristic.properties.writeWithoutResponse;
        await writeCharacteristic
            .write(payload.toList(), withoutResponse: withoutResponse)
            .timeout(_effectiveGattOperationTimeout);
        if (generation != _connectionGeneration) return false;
        _consecutiveWriteFailures = 0;
        return true;
      } catch (e, stackTrace) {
        await _handleWriteFailure(e, stackTrace);
        return false;
      }
    }

    final Future<bool>? queued;
    if (isSafetyStop) {
      queued = _gattQueue.run<bool>(
        type: 'safetyStop',
        priority: GattCommandPriority.safety,
        action: performWrite,
        onLog: _logGattCommand,
      );
    } else {
      queued = _gattQueue.tryRun<bool>(
        type: 'write',
        action: performWrite,
        onLog: _logGattCommand,
      );
    }

    if (queued == null) {
      if (!_hasLoggedGattBusySkip) {
        _hasLoggedGattBusySkip = true;
        AppLogger().info(
          '$_tag: [BT-Sync] skip normal writePayload, gatt queue busy',
        );
      }
      return false;
    }
    _hasLoggedGattBusySkip = false;
    try {
      return await queued;
    } on GattCommandCancelled {
      // A disconnect/dispose cancels queued safety stops. At this transport
      // boundary cancellation means the packet was not sent, rather than an
      // application error that a periodic sender needs to surface.
      AppLogger().info('$_tag: write cancelled while disconnecting');
      return false;
    }
  }

  bool _isCurrentSessionGeneration(int? sessionGeneration) {
    final checker = _isSessionGenerationActive;
    return sessionGeneration == null ||
        checker == null ||
        checker(sessionGeneration);
  }

  /// 写失败不再等同于断连：先容忍瞬时抖动，达到阈值后以平台连接状态为准，
  /// 链路仍在则尝试刷新特征句柄，确认掉线才走断连流程。
  Future<void> _handleWriteFailure(Object error, StackTrace stackTrace) async {
    _consecutiveWriteFailures++;

    if (_consecutiveWriteFailures < _maxConsecutiveWriteFailures) {
      AppLogger().info(
        '$_tag: [BT-Sync] write failed '
        '($_consecutiveWriteFailures/$_maxConsecutiveWriteFailures), '
        'tolerated: $error',
      );
      return;
    }

    AppLogger().error(
      '$_tag: write failed $_consecutiveWriteFailures times consecutively',
      error: error,
      stackTrace: stackTrace,
    );

    if (!_isLinkAliveOnPlatform()) {
      AppLogger().warning(
        '$_tag: [BT-Sync] platform reports link down, treating as disconnected',
      );
      _onPlatformDisconnected(_connectionGeneration);
      return;
    }

    AppLogger().warning(
      '$_tag: [BT-Sync] link still alive, degrading signal path',
    );
    _consecutiveWriteFailures = 0;
    _writeCharacteristic = null;
    _notifyCharacteristic = null;
    _transition(BleConnectionState.degraded, reason: 'writeFailureThreshold');
    // Never await recovery from inside the GATT consumer itself.
    unawaited(ensureReadyForSignals());
  }

  /// 以平台连接状态为准判断链路是否还活着，而非仅凭一次写异常。
  bool _isLinkAliveOnPlatform() {
    final device = _connectedDevice;
    if (device == null) {
      return false;
    }
    return device.isConnected;
  }

  void dispose() {
    _connectionIntent = null;
    _intentGeneration++;
    _connectionGeneration++;
    _gattQueue.cancelPending();
    unawaited(_discoveryService.stop());
    final session = _deviceSession;
    _deviceSession = null;
    _deviceSessionSub?.cancel();
    _deviceSessionSub = null;
    if (session != null) unawaited(session.close());
    _connectionSub?.cancel();
    _notifySub?.cancel();
    unawaited(_cancelDeviceInfoSubs());
    _connectedDevice?.disconnect();
    _connectionStateController.close();
    _deviceInfoController.close();
  }

  bool _isTargetDevice(ScanResult result) {
    final name =
        result.advertisementData.advName.isNotEmpty
            ? result.advertisementData.advName
            : result.device.platformName;

    if (name.isEmpty) return false;

    final input = BleDeviceProfileResolutionInput(
      name: name,
      manufacturerData: result.advertisementData.manufacturerData,
      serviceUuids: result.advertisementData.serviceUuids.map(
        (uuid) => uuid.str128,
      ),
    );
    final candidates = BleDeviceProfileResolver(
      _profiles,
    ).candidatesForAdvertisement(input);
    final compatibleLegacyProfile = _legacyScanCompatibilityProfile(input);
    final resolvedCandidates = <BleDeviceProfile>[
      ...candidates,
      if (compatibleLegacyProfile != null &&
          !candidates.contains(compatibleLegacyProfile))
        compatibleLegacyProfile,
    ];
    if (resolvedCandidates.isEmpty) return false;

    final deviceId = result.device.remoteId.str;
    _scanInputs[deviceId] = input;
    _scanCandidates[deviceId] = List<BleDeviceProfile>.unmodifiable(
      resolvedCandidates,
    );
    return true;
  }

  /// The previous scanner accepted a legacy device based on its known name
  /// prefix even when Android/iOS omitted manufacturer data from an
  /// advertisement. Retain that behaviour while all new profiles use their
  /// declared match rules exclusively.
  BleDeviceProfile? _legacyScanCompatibilityProfile(
    BleDeviceProfileResolutionInput input,
  ) {
    BleDeviceProfile? legacyProfile;
    for (final profile in _profiles) {
      if (profile.id == LegacyDualMotorBleDeviceProfile.profileId) {
        legacyProfile = profile;
        break;
      }
    }
    if (legacyProfile == null) return null;

    final trimmedName = input.name.trim();
    final nameMatch = BleDeviceProtocol.targetNamePrefixes.any(
      (prefix) => trimmedName.startsWith(prefix),
    );
    return nameMatch ? legacyProfile : null;
  }

  Future<void> _discoverAndSetupServices(
    BlePlatformDevice device,
    int generation,
  ) async {
    // Invalidate handles before discovery starts. A thrown discovery must not
    // leave a characteristic from the previous connection generation usable.
    _writeCharacteristic = null;
    _notifyCharacteristic = null;
    await _cancelDeviceInfoSubs();

    final services = await _gattQueue.run<List<BlePlatformService>>(
      type: 'discover',
      action:
          () => device.discoverServices().timeout(
            _effectiveServiceDiscoveryTimeout,
          ),
      onLog: _logGattCommand,
    );
    if (generation != _connectionGeneration) {
      throw const GattCommandCancelled();
    }
    final profile = await _resolveProfileForServices(services);
    if (generation != _connectionGeneration) {
      throw const GattCommandCancelled();
    }
    _activeProfile = profile;
    BlePlatformCharacteristic? discoveredWrite;
    BlePlatformCharacteristic? discoveredNotify;

    for (final service in services) {
      for (final char in service.characteristics) {
        final role = profile.configuration.roleFor(
          serviceUuid: service.uuid,
          characteristicUuid: char.uuid,
        );
        if (role == BleCharacteristicRole.signalWrite) {
          discoveredWrite = char;
          if (profile.configuration
              .characteristicFor(BleCharacteristicRole.signalWrite)!
              .supports(BleGattAccess.notify)) {
            discoveredNotify = char;
          }
        } else if (role == BleCharacteristicRole.signalNotify) {
          discoveredNotify = char;
        }
      }
    }

    AppLogger().info(
      '$_tag: service discovery '
      'write=${discoveredWrite != null} notify=${discoveredNotify != null} '
      'generation=$generation',
    );
    // Publish only the handle discovered for this generation. This must happen
    // before notify/info setup so a queued safety stop can run immediately
    // after the discover command instead of waiting for optional metadata.
    _writeCharacteristic = discoveredWrite;

    if (discoveredNotify != null) {
      try {
        await _notifySub?.cancel();
        _notifySub = null;
        await _gattQueue.run<void>(
          type: 'setNotify:${discoveredNotify.uuid}',
          action:
              () => discoveredNotify!
                  .setNotifyValue(true)
                  .timeout(_effectiveGattOperationTimeout),
          onLog: _logGattCommand,
        );
        if (generation != _connectionGeneration) {
          throw const GattCommandCancelled();
        }
        _notifySub = discoveredNotify.lastValueStream.listen(
          (value) => _handleCharacteristicValue(
            BleCharacteristicRole.signalNotify,
            value,
          ),
        );
      } catch (e, stackTrace) {
        AppLogger().warning(
          '$_tag: notify setup failed, continue without notify',
        );
        AppLogger().error(
          '$_tag: notify setup failed',
          error: e,
          stackTrace: stackTrace,
        );
        discoveredNotify = null;
      }
    }

    await _readDeviceInfo(services, profile);
    if (generation != _connectionGeneration) {
      throw const GattCommandCancelled();
    }
    _writeCharacteristic = discoveredWrite;
    _notifyCharacteristic = discoveredNotify;
  }

  /// 逐个串行读取/订阅设备信息特征。并发发起会与服务发现、周期发包争抢
  /// 同一条 GATT 队列，导致间歇性失败。
  Future<void> _readDeviceInfo(
    List<BlePlatformService> services,
    BleDeviceProfile profile,
  ) async {
    for (final service in services) {
      for (final char in service.characteristics) {
        final role = profile.configuration.roleFor(
          serviceUuid: service.uuid,
          characteristicUuid: char.uuid,
        );
        if (role == null) continue;

        if (role == BleCharacteristicRole.serialNumber) {
          if (char.properties.read) {
            final value = await _safeRead(char);
            if (value != null && value.isNotEmpty) {
              _deviceSerialNumber = String.fromCharCodes(value).trim();
              AppLogger().info(
                '$_tag: device serial number: $_deviceSerialNumber',
              );
            }
          }
          continue;
        }

        if (_publishesDeviceInfo(role)) {
          if (char.properties.read) {
            final value = await _safeRead(char);
            if (value != null) {
              _handleCharacteristicValue(role, value);
            }
          }
          if (char.properties.notify && await _safeSetNotify(char)) {
            _deviceInfoSubs.add(
              char.lastValueStream.listen((value) {
                _handleCharacteristicValue(role, value);
              }),
            );
          }
        }
      }
    }
  }

  bool _publishesDeviceInfo(BleCharacteristicRole role) => switch (role) {
    BleCharacteristicRole.batteryLevel ||
    BleCharacteristicRole.deviceName ||
    BleCharacteristicRole.currentGear ||
    BleCharacteristicRole.vibrationType ||
    BleCharacteristicRole.remainingTime ||
    BleCharacteristicRole.controlSource => true,
    _ => false,
  };

  Future<BleDeviceProfile> _resolveProfileForServices(
    List<BlePlatformService> services,
  ) async {
    final device = _currentDevice;
    if (device == null) {
      throw StateError('Cannot resolve a profile without a connected device');
    }
    final scanInput = _scanInputs[device.id];
    final candidates = _scanCandidates[device.id] ?? _profiles;
    final characteristicValues = <String, List<int>>{};
    final expectedUuids =
        candidates
            .expand(
              (profile) => profile.configuration.matchRule.readExpectations.map(
                (expectation) => expectation.resolveCharacteristicUuid(
                  profile.configuration,
                ),
              ),
            )
            .map((uuid) => uuid.toUpperCase())
            .toSet();

    if (expectedUuids.isNotEmpty) {
      for (final service in services) {
        for (final char in service.characteristics) {
          if (!expectedUuids.contains(char.uuid.toUpperCase()) ||
              !char.properties.read) {
            continue;
          }
          final value = await _safeRead(char);
          if (value != null) {
            characteristicValues[char.uuid] = value;
          }
        }
      }
    }

    final input = BleDeviceProfileResolutionInput(
      name: scanInput?.name ?? device.name,
      manufacturerData: scanInput?.manufacturerData ?? const {},
      serviceUuids: services.map((service) => service.uuid),
      characteristicValues: characteristicValues,
    );
    final resolved = BleDeviceProfileResolver(candidates).resolve(input);
    if (resolved != null) return resolved;

    // Preserve the pre-Profile legacy contract: some platforms do not expose
    // manufacturer data during scanning, yet the old OMAO prefixes were a
    // supported way to connect. New profiles never use this fallback.
    final legacyFallback = _legacyScanCompatibilityProfile(input);
    if (legacyFallback != null && candidates.contains(legacyFallback)) {
      return legacyFallback;
    }

    throw StateError('No compatible BLE device profile was resolved');
  }

  Future<List<int>?> _safeRead(BlePlatformCharacteristic char) async {
    try {
      return await _gattQueue.run<List<int>>(
        type: 'read:${char.uuid}',
        action: () => char.read().timeout(_effectiveGattOperationTimeout),
        onLog: _logGattCommand,
      );
    } catch (e) {
      AppLogger().warning('$_tag: read ${char.uuid} failed: $e');
      return null;
    }
  }

  Future<bool> _safeSetNotify(BlePlatformCharacteristic char) async {
    try {
      await _gattQueue.run<void>(
        type: 'setNotify:${char.uuid}',
        action:
            () => char
                .setNotifyValue(true)
                .timeout(_effectiveGattOperationTimeout),
        onLog: _logGattCommand,
      );
      return true;
    } catch (e) {
      AppLogger().warning('$_tag: setNotify ${char.uuid} failed: $e');
      return false;
    }
  }

  Future<void> _cancelDeviceInfoSubs() async {
    if (_deviceInfoSubs.isEmpty) {
      return;
    }
    final subs = List<StreamSubscription<List<int>>>.from(_deviceInfoSubs);
    _deviceInfoSubs.clear();
    for (final sub in subs) {
      await sub.cancel();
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

  Future<bool> _recoverLocked(_ConnectionIntent intent) async {
    if (!_isCurrentIntent(intent)) return false;
    if (isConnected) return true;
    if (!intent.canStartRecovery(
      maxCycles: _maxRecoveryCyclesPerIntent,
      lifetime: _connectionIntentLifetime,
    )) {
      AppLogger().warning(
        '$_tag: [BT-Sync] recovery authorization exhausted '
        'device=${intent.device.name} cycles=${intent.recoveryCycles}',
      );
      _connectionIntent = null;
      _intentGeneration++;
      if (hasActiveLink) {
        await _disconnectLocked(BleDisconnectReason.recoveryReset);
      }
      return false;
    }
    intent.recoveryCycles++;

    // Prefer rediscovery while the physical link is still alive.
    if (hasActiveLink && _isLinkAliveOnPlatform()) {
      _transition(BleConnectionState.degraded, reason: 'signalPathUnavailable');
      for (
        var attempt = 0;
        attempt < _signalPathRecoveryDelays.length;
        attempt++
      ) {
        await _recoveryDelay(attempt);
        if (!_isCurrentIntent(intent)) return false;
        final device = _connectedDevice;
        if (device == null || !_isLinkAliveOnPlatform()) break;

        final generation = _connectionGeneration;
        _transition(BleConnectionState.discovering, reason: 'rediscovery');
        try {
          await _discoverAndSetupServices(device, generation);
          _assertIntent(intent);
          if (generation == _connectionGeneration &&
              _writeCharacteristic != null &&
              _state == BleConnectionState.discovering) {
            _consecutiveWriteFailures = 0;
            _connectionSessionId++;
            _transition(BleConnectionState.ready, reason: 'rediscovered');
            return true;
          }
        } catch (error, stackTrace) {
          AppLogger().error(
            '$_tag: signal path rediscovery failed',
            error: error,
            stackTrace: stackTrace,
          );
          _transition(BleConnectionState.degraded, reason: 'rediscoveryFailed');
          if (!_isCurrentIntent(intent)) return false;
        }
      }

      await _disconnectLocked(BleDisconnectReason.recoveryReset);
    }

    // Reconnect is bounded and only valid for the same in-memory user intent.
    for (
      var attempt = 0;
      attempt < _signalPathRecoveryDelays.length;
      attempt++
    ) {
      await _recoveryDelay(attempt);
      if (!_isCurrentIntent(intent)) return false;
      try {
        await _connectLocked(intent.device, intent, isRecovery: true);
        return isConnected;
      } catch (error) {
        AppLogger().warning(
          '$_tag: authorized reconnect attempt ${attempt + 1}/'
          '${_signalPathRecoveryDelays.length} failed: $error',
        );
      }
    }
    return false;
  }

  Future<void> _recoveryDelay(int attempt) {
    final override = _recoveryDelayOverride;
    if (override != null) return override(attempt);
    final base = _signalPathRecoveryDelays[attempt];
    final jitter = Duration(milliseconds: _recoveryJitter.nextInt(251));
    return Future<void>.delayed(base + jitter);
  }

  void _onPlatformDisconnected(int generation) {
    if (generation != _connectionGeneration) return;
    unawaited(_handlePlatformDisconnected(generation));
  }

  Future<void> _handlePlatformDisconnected(int generation) async {
    if (generation != _connectionGeneration) return;
    _connectionGeneration++;
    AppLogger().info(
      '$_tag: [BT-Sync] disconnected '
      'hadDevice=${_connectedDevice != null} '
      'generation=$generation intent=${_connectionIntent != null} '
      'ts=${DateTime.now().toIso8601String()}',
    );
    await _clearConnectionFields();
    _transition(BleConnectionState.disconnected, reason: 'linkLost');
    if (_connectionIntent != null) {
      unawaited(ensureReadyForSignals());
    }
  }

  Future<void> _clearConnectionFields({bool clearCurrentDevice = false}) async {
    _connectedDevice = null;
    _writeCharacteristic = null;
    _notifyCharacteristic = null;
    _activeProfile = null;
    _deviceSerialNumber = null;
    _currentDevice =
        clearCurrentDevice
            ? null
            : _currentDevice?.copyWith(isConnected: false);
    _consecutiveWriteFailures = 0;
    _hasLoggedGattBusySkip = false;
    await _connectionSub?.cancel();
    _connectionSub = null;
    await _notifySub?.cancel();
    _notifySub = null;
    await _cancelDeviceInfoSubs();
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

  bool _isCurrentIntent(_ConnectionIntent intent) {
    return identical(_connectionIntent, intent) &&
        intent.generation == _intentGeneration;
  }

  void _assertIntent(_ConnectionIntent intent) {
    if (!_isCurrentIntent(intent)) {
      throw StateError('Connection intent expired');
    }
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
      'generation=$_connectionGeneration intent=${_connectionIntent != null}',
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
            to == BleConnectionState.reconnecting,
      BleConnectionState.connecting || BleConnectionState.reconnecting =>
        to == BleConnectionState.discovering ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.discovering =>
        to == BleConnectionState.ready ||
            to == BleConnectionState.degraded ||
            to == BleConnectionState.disconnecting,
      BleConnectionState.ready =>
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

class _ConnectionIntent {
  _ConnectionIntent({required this.generation, required this.device})
    : createdAt = DateTime.now();

  final int generation;
  final BleDevice device;
  final DateTime createdAt;
  int recoveryCycles = 0;

  bool canStartRecovery({required int maxCycles, required Duration lifetime}) {
    return recoveryCycles < maxCycles &&
        DateTime.now().difference(createdAt) <= lifetime;
  }
}

@Riverpod(keepAlive: true)
BleConnectionManager bleConnectionManager(Ref ref) {
  final lifecycle = ref.watch(sessionLifecycleProvider);
  final manager = BleConnectionManager(
    isSessionGenerationActive: lifecycle.isActiveGeneration,
  );
  ref.onDispose(manager.dispose);
  return manager;
}
