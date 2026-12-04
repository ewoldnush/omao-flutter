import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/logging/app_logger.dart';
import '../../../../core/platform/background_device_control_bridge.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../../../../core/session/session_task_registry.dart';
import '../../../../core/session/session_shutdown_coordinator.dart';
import '../../../device/application/control/device_control_providers.dart';
import '../../../device/application/control/device_target_provider.dart';
import '../../domain/models/background_control_strength.dart';
import 'controller_providers.dart';

/// 控制页底部悬浮开关状态。仅在 ControllerProductPage 存活期间有意义。
class BackgroundDeviceControlUiState {
  const BackgroundDeviceControlUiState({
    this.isSwitchOn = false,
    this.awaitingOverlayGrant = false,
  });

  final bool isSwitchOn;
  final bool awaitingOverlayGrant;

  BackgroundDeviceControlUiState copyWith({
    bool? isSwitchOn,
    bool? awaitingOverlayGrant,
  }) {
    return BackgroundDeviceControlUiState(
      isSwitchOn: isSwitchOn ?? this.isSwitchOn,
      awaitingOverlayGrant: awaitingOverlayGrant ?? this.awaitingOverlayGrant,
    );
  }
}

final backgroundDeviceControlBridgeProvider =
    Provider<BackgroundDeviceControlBridge>((ref) {
      final bridge = BackgroundDeviceControlBridge();
      ref.onDispose(bridge.dispose);
      return bridge;
    });

/// Kept injectable so the Android-only activation path can be verified without
/// requiring a platform channel in Flutter tests.
final isAndroidBackgroundControlPlatformProvider = Provider<bool>((ref) {
  return Platform.isAndroid;
});

final backgroundDeviceControlProvider = NotifierProvider<
  BackgroundDeviceControlNotifier,
  BackgroundDeviceControlUiState
>(BackgroundDeviceControlNotifier.new);

/// Stops every Flutter BLE producer before Device closes grants, performs the
/// exact-session safety stops, and closes physical connections.
final bleOutputSessionParticipantProvider = Provider<SessionParticipant>((ref) {
  return BleOutputSessionParticipant(
    stopBackgroundControl:
        ref
            .read(backgroundDeviceControlProvider.notifier)
            .terminateSessionControl,
    stopCoreBle:
        ref.read(deviceOutputSessionParticipantProvider).terminateSession,
  );
});

/// Ensures Flutter-side cleanup failures cannot prevent the physical BLE
/// safety stop. Each step is isolated because stopping device output has a
/// higher priority than successfully hiding UI or clearing in-memory state.
class BleOutputSessionParticipant implements SessionParticipant {
  BleOutputSessionParticipant({
    required Future<void> Function() stopBackgroundControl,
    required Future<void> Function(SessionTermination termination) stopCoreBle,
    void Function(String step, Object error, StackTrace stackTrace)?
    onStepError,
  }) : _stopBackgroundControl = stopBackgroundControl,
       _stopCoreBle = stopCoreBle,
       _onStepError = onStepError;

  final Future<void> Function() _stopBackgroundControl;
  final Future<void> Function(SessionTermination termination) _stopCoreBle;
  final void Function(String step, Object error, StackTrace stackTrace)?
  _onStepError;

  @override
  String get sessionParticipantName => 'ble-output';

  @override
  Future<void> terminateSession(SessionTermination termination) async {
    await _runStep('stopBackgroundControl', _stopBackgroundControl);
    await _runStep('stopCoreBle', () => _stopCoreBle(termination));
  }

  Future<void> _runStep(String step, Future<void> Function() operation) async {
    try {
      await operation();
    } catch (error, stackTrace) {
      AppLogger().error(
        '[SessionShutdown] BLE output step $step failed',
        error: error,
        stackTrace: stackTrace,
      );
      _onStepError?.call(step, error, stackTrace);
    }
  }
}

class BackgroundDeviceControlNotifier
    extends Notifier<BackgroundDeviceControlUiState> {
  static const _tag = 'BackgroundDeviceControlNotifier';

  StreamSubscription<BackgroundControlNativeAction>? _nativeActionSub;
  late final BackgroundDeviceControlBridge _bridge;
  DateTime? _selfBackgroundedAt;
  bool _isActivating = false;
  bool _sessionControlEnabled = false;
  SessionLease? _sessionLease;

  bool get _hasActiveSessionLease {
    final lease = _sessionLease;
    return _sessionControlEnabled && lease != null && lease.isCurrent;
  }

  bool _isCurrentLease(SessionLease lease) {
    return _sessionControlEnabled &&
        identical(_sessionLease, lease) &&
        lease.isCurrent;
  }

  @override
  BackgroundDeviceControlUiState build() {
    ref.onDispose(_disposeSubscriptions);

    _bridge = ref.read(backgroundDeviceControlBridgeProvider);
    _nativeActionSub ??= _bridge.actionStream.listen(_onNativeAction);

    ref.listen(oneControllerStateNotifierProvider, (previous, next) {
      if (!state.isSwitchOn) {
        return;
      }
      unawaited(_syncFloatingUi());
    });

    ref.listen<ControllerSelectedDeviceContext>(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
      (previous, next) {
        final previousTarget = switch (previous?.target) {
          DeviceTargetAvailable(:final target) => target,
          _ => null,
        };
        final selected = switch (next.target) {
          DeviceTargetAvailable(:final target) => target,
          _ => null,
        };
        if ((state.isSwitchOn || state.awaitingOverlayGrant) &&
            selected != null &&
            (next.product != OmaoProductId.omaoOne ||
                previousTarget != null &&
                    (previousTarget.logicalDeviceId !=
                            selected.logicalDeviceId ||
                        previousTarget.connectionSessionId !=
                            selected.connectionSessionId))) {
          unawaited(disableSwitch());
          return;
        }
        if (!state.isSwitchOn) {
          return;
        }
        unawaited(_syncFloatingUi());
      },
    );

    return const BackgroundDeviceControlUiState();
  }

  Future<bool> tryEnableSwitch() async {
    final lease = _sessionLease;
    if (lease == null || !_isCurrentLease(lease)) return false;
    final selected = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    if (!selected.isOutputAvailable ||
        selected.product != OmaoProductId.omaoOne) {
      return false;
    }

    if (!ref.read(isAndroidBackgroundControlPlatformProvider)) {
      return false;
    }

    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    final granted = await bridge.isOverlayPermissionGranted();
    if (!_isCurrentLease(lease)) return false;
    if (!granted) {
      state = state.copyWith(awaitingOverlayGrant: true);
      return false;
    }

    return _activate(lease);
  }

  Future<void> onOverlayPermissionGranted() async {
    final lease = _sessionLease;
    if (lease == null || !_isCurrentLease(lease)) return;
    if (!state.awaitingOverlayGrant || state.isSwitchOn) {
      return;
    }
    await _activate(lease);
  }

  /// 从系统设置返回后重试检测悬浮窗权限（部分机型 Settings 更新有延迟）。
  Future<bool> retryActivateAfterOverlayGrant() async {
    final lease = _sessionLease;
    if (lease == null || !_isCurrentLease(lease)) return false;
    if (!state.awaitingOverlayGrant || state.isSwitchOn) {
      return false;
    }

    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    const retryDelays = [
      Duration.zero,
      Duration(milliseconds: 300),
      Duration(milliseconds: 800),
    ];

    for (final delay in retryDelays) {
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      if (!_isCurrentLease(lease)) return false;
      final granted = await bridge.isOverlayPermissionGranted();
      if (!_isCurrentLease(lease)) return false;
      if (granted) {
        return _activate(lease);
      }
    }
    return false;
  }

  void markAwaitingOverlayGrant() {
    if (!_hasActiveSessionLease) return;
    state = state.copyWith(awaitingOverlayGrant: true);
  }

  Future<void> handleForegroundFromAppEntry() async {
    if (!state.isSwitchOn || _isActivating) {
      return;
    }
    final selfBackgroundedAt = _selfBackgroundedAt;
    if (selfBackgroundedAt != null &&
        DateTime.now().difference(selfBackgroundedAt) <
            const Duration(milliseconds: 800)) {
      return;
    }
    _selfBackgroundedAt = null;
    await disableSwitch();
  }

  Future<void> disableSwitch() async {
    if (!state.isSwitchOn && !state.awaitingOverlayGrant) {
      await ref
          .read(backgroundDeviceControlBridgeProvider)
          .hideFloatingWindow();
      return;
    }
    state = state.copyWith(isSwitchOn: false, awaitingOverlayGrant: false);
    await ref.read(backgroundDeviceControlBridgeProvider).hideFloatingWindow();
    AppLogger().info('$_tag: switch disabled, device intensity kept');
  }

  /// Normal page disposal disables the switch as usual. Some test hosts tear
  /// down their ProviderContainer before Flutter unmounts the page; in that
  /// order, use the cached bridge to perform the required native cleanup
  /// without attempting another provider read.
  Future<void> disableSwitchForPageDisposal() async {
    try {
      await disableSwitch();
    } on StateError {
      await _bridge.hideFloatingWindow();
    }
  }

  Future<bool> _activate(SessionLease lease) async {
    if (!_isCurrentLease(lease)) return false;
    final target = ref.read(
      controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
    );
    if (!target.isOutputAvailable || target.product != OmaoProductId.omaoOne) {
      return false;
    }
    bool targetStillAvailable() {
      final selected = ref.read(
        controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
      );
      return _isCurrentLease(lease) &&
          selected.isOutputAvailable &&
          selected.logicalDeviceId == target.logicalDeviceId &&
          selected.connectionSessionId == target.connectionSessionId &&
          selected.product == OmaoProductId.omaoOne;
    }

    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'background-overlay-activation');
    _isActivating = true;
    _selfBackgroundedAt = DateTime.now();
    try {
      state = state.copyWith(isSwitchOn: true, awaitingOverlayGrant: false);
      final bridge = ref.read(backgroundDeviceControlBridgeProvider);
      final shown = await bridge.showFloatingWindow(
        sessionGeneration: lease.generation,
      );
      if (!shown) {
        state = state.copyWith(isSwitchOn: false, awaitingOverlayGrant: false);
        return false;
      }
      if (!targetStillAvailable()) {
        state = state.copyWith(isSwitchOn: false, awaitingOverlayGrant: false);
        await bridge.hideFloatingWindow();
        return false;
      }
      await _syncFloatingUi(lease: lease);
      if (!targetStillAvailable()) {
        state = state.copyWith(isSwitchOn: false, awaitingOverlayGrant: false);
        await bridge.hideFloatingWindow();
        return false;
      }
      await bridge.moveAppToBackground(sessionGeneration: lease.generation);
      if (!targetStillAvailable()) {
        state = state.copyWith(isSwitchOn: false, awaitingOverlayGrant: false);
        await bridge.hideFloatingWindow();
        return false;
      }
      _selfBackgroundedAt = DateTime.now();
    } finally {
      _isActivating = false;
      registration.complete();
    }
    AppLogger().info('$_tag: switch enabled, floating window shown');
    return true;
  }

  Future<void> _syncFloatingUi({SessionLease? lease}) async {
    final activeLease = lease ?? _sessionLease;
    if (activeLease == null || !_isCurrentLease(activeLease)) return;
    final controller = ref.read(oneControllerStateNotifierProvider);
    final connected =
        ref
            .read(controllerProductDeviceContextProvider(OmaoProductId.omaoOne))
            .isOutputAvailable;
    final swing = BackgroundStrengthLevelX.fromIntensity(
      controller.swingIntensity,
    );
    final vibration = BackgroundStrengthLevelX.fromIntensity(
      controller.vibrationIntensity,
    );
    await ref
        .read(backgroundDeviceControlBridgeProvider)
        .syncFloatingUi(
          sessionGeneration: activeLease.generation,
          swingStatus: swing.swingStatusLabel,
          vibrationStatus: vibration.vibrationStatusLabel,
          isConnected: connected,
        );
    if (!_isCurrentLease(activeLease)) {
      await ref
          .read(backgroundDeviceControlBridgeProvider)
          .hideFloatingWindow();
    }
  }

  Future<void> _onNativeAction(BackgroundControlNativeAction action) async {
    if (!_hasActiveSessionLease) return;
    final lease = _sessionLease;
    if (lease == null) return;
    if (action.type != BackgroundControlActionType.overlayPermissionGranted &&
        action.sessionGeneration != lease.generation) {
      return;
    }
    switch (action.type) {
      case BackgroundControlActionType.overlayPermissionGranted:
        await onOverlayPermissionGranted();
      case BackgroundControlActionType.openApp:
        await disableSwitch();
      case BackgroundControlActionType.channelLevel:
        final channel = action.channel;
        final intensity = action.intensity;
        if (channel == null || intensity == null) {
          return;
        }
        final selected = ref.read(
          controllerProductDeviceContextProvider(OmaoProductId.omaoOne),
        );
        final logicalDeviceId = selected.logicalDeviceId;
        final connectionSessionId = selected.connectionSessionId;
        if (logicalDeviceId == null || connectionSessionId == null) return;
        if (selected.product == OmaoProductId.omaoOne) {
          final controller = ref.read(
            oneControllerStateNotifierProvider.notifier,
          );
          if (channel == 'swing') {
            controller.setSwingIntensity(
              intensity,
              logicalDeviceId: logicalDeviceId,
              connectionSessionId: connectionSessionId,
            );
          } else if (channel == 'vibration') {
            controller.setVibrationIntensity(
              intensity,
              logicalDeviceId: logicalDeviceId,
              connectionSessionId: connectionSessionId,
            );
          }
        } else if (selected.product == OmaoProductId.omaoMio &&
            channel == 'vibration') {
          ref
              .read(mioControllerStateNotifierProvider.notifier)
              .setStrength(
                intensity,
                logicalDeviceId: logicalDeviceId,
                connectionSessionId: connectionSessionId,
              );
        }
    }
  }

  /// Hides the overlay and rejects delayed native callbacks from the old
  /// account session. A new session must explicitly reactivate this control.
  Future<void> terminateSessionControl() async {
    final invalidatedGeneration = _sessionLease?.generation;
    _sessionControlEnabled = false;
    _sessionLease = null;
    _isActivating = false;
    _selfBackgroundedAt = null;
    state = const BackgroundDeviceControlUiState();
    final bridge = ref.read(backgroundDeviceControlBridgeProvider);
    if (invalidatedGeneration != null) {
      await bridge.invalidateSession(invalidatedGeneration);
    }
    await bridge.hideFloatingWindow();
  }

  void activateSessionControl() {
    final lease = ref.read(sessionLifecycleProvider).activeLease;
    if (lease == null) {
      _sessionControlEnabled = false;
      _sessionLease = null;
      return;
    }
    _sessionLease = lease;
    _sessionControlEnabled = true;
    state = const BackgroundDeviceControlUiState();
  }

  void _disposeSubscriptions() {
    unawaited(_nativeActionSub?.cancel());
    unawaited(_bridge.hideFloatingWindow());
  }
}
