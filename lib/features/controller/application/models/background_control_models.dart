import 'package:flutter/foundation.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../domain/models/background_control_strength.dart';
import '../../domain/models/device_connection_status.dart';
import '../providers/controller_providers.dart' show PresetControlStatus;

enum BackgroundControlPhase {
  off,
  awaitingPermissionConfirmation,
  awaitingSystemPermission,
  activating,
  on,
  closing,
  cleanupFailed,
}

enum BackgroundControlFailure {
  activation,
  permissionSettings,
  synchronization,
  permissionRevoked,
  windowUnavailable,
}

/// The target lifecycle contract; the existing coordinator is migrated separately.
@immutable
class BackgroundDeviceControlUiState {
  const BackgroundDeviceControlUiState({
    this.phase = BackgroundControlPhase.off,
  });
  final BackgroundControlPhase phase;
  bool get isSwitchOn => phase == BackgroundControlPhase.on;
  bool get needsPermissionExplanation =>
      phase == BackgroundControlPhase.awaitingPermissionConfirmation;
  bool get awaitingOverlayGrant =>
      phase == BackgroundControlPhase.awaitingSystemPermission;
  bool get isPermissionPending =>
      needsPermissionExplanation || awaitingOverlayGrant;
  bool get isBusy =>
      phase == BackgroundControlPhase.activating ||
      phase == BackgroundControlPhase.closing;
  bool get hasCleanupFailure => phase == BackgroundControlPhase.cleanupFailed;
}

enum BackgroundControlDisabledReason {
  connectionNotReady,
  contextLoading,
  contextFailed,
  outputStopping,
  targetUnavailable,
  productConflict,
  controlStateNotAligned,
}

enum BackgroundControlReason {
  targetUnavailable,
  outputDomainUnavailable,
  policyRejected,
  safetyStopFailed,
  replaced,
  productConflict,
  connectionLost,
  sessionReplaced,
  outputWriteFailed,
}

@immutable
class BackgroundControlChannel {
  BackgroundControlChannel({
    required this.channel,
    required this.intensity,
    required this.controlStatus,
    this.controlReason,
  }) {
    if (intensity < 0 || intensity > 100) {
      throw ArgumentError.value(intensity, 'intensity');
    }
    if ((controlStatus == PresetControlStatus.granted ||
            controlStatus == PresetControlStatus.requesting) &&
        controlReason != null) {
      throw ArgumentError(
        'Active or pending control cannot carry an old failure reason',
      );
    }
  }
  final WaveformChannel channel;
  final int intensity;
  final PresetControlStatus controlStatus;
  final BackgroundControlReason? controlReason;
  BackgroundStrengthLevel get level =>
      BackgroundStrengthLevelX.fromIntensity(intensity);
  @override
  bool operator ==(Object other) =>
      other is BackgroundControlChannel &&
      channel == other.channel &&
      intensity == other.intensity &&
      controlStatus == other.controlStatus &&
      controlReason == other.controlReason;
  @override
  int get hashCode =>
      Object.hash(channel, intensity, controlStatus, controlReason);
}

@immutable
class BackgroundControlProduct {
  BackgroundControlProduct({
    required this.productId,
    required this.displayName,
    required this.connectionStatus,
    required this.canControl,
    required List<BackgroundControlChannel> channels,
    this.logicalDeviceId,
    this.connectionSessionId,
    this.disabledReason,
  }) : channels = List.unmodifiable(channels) {
    if (displayName.trim().isEmpty) {
      throw ArgumentError.value(displayName, 'displayName');
    }
    final connected = connectionStatus == DeviceConnectionStatus.connected;
    if (connected
        ? logicalDeviceId == null ||
            logicalDeviceId!.trim().isEmpty ||
            connectionSessionId == null ||
            connectionSessionId! <= 0
        : logicalDeviceId != null ||
            connectionSessionId != null ||
            channels.isNotEmpty ||
            canControl) {
      throw ArgumentError('Connection status and session details do not match');
    }
    if (canControl == (disabledReason != null)) {
      throw ArgumentError(
        'Control availability and disabled reason do not match',
      );
    }
    if (channels.map((entry) => entry.channel).toSet().length !=
            channels.length ||
        productId == OmaoProductId.omaoMio &&
            channels.any(
              (entry) => entry.channel != WaveformChannel.vibration,
            )) {
      throw ArgumentError('Invalid or duplicate product channels');
    }
  }
  final OmaoProductId productId;
  final String displayName;
  final DeviceConnectionStatus connectionStatus;
  final String? logicalDeviceId;
  final int? connectionSessionId;
  final bool canControl;
  final BackgroundControlDisabledReason? disabledReason;
  final List<BackgroundControlChannel> channels;
  @override
  bool operator ==(Object other) =>
      other is BackgroundControlProduct &&
      productId == other.productId &&
      displayName == other.displayName &&
      connectionStatus == other.connectionStatus &&
      logicalDeviceId == other.logicalDeviceId &&
      connectionSessionId == other.connectionSessionId &&
      canControl == other.canControl &&
      disabledReason == other.disabledReason &&
      listEquals(channels, other.channels);
  @override
  int get hashCode => Object.hash(
    productId,
    displayName,
    connectionStatus,
    logicalDeviceId,
    connectionSessionId,
    canControl,
    disabledReason,
    Object.hashAll(channels),
  );
}

@immutable
class BackgroundControlSnapshot {
  BackgroundControlSnapshot({
    required this.sessionGeneration,
    required this.activationGeneration,
    required List<BackgroundControlProduct> products,
  }) : products = List.unmodifiable(products) {
    if (sessionGeneration < 0 ||
        activationGeneration <= 0 ||
        products.isEmpty ||
        products.map((p) => p.productId).toSet().length != products.length) {
      throw ArgumentError('Invalid background control snapshot');
    }
  }
  final int sessionGeneration;
  final int activationGeneration;
  final List<BackgroundControlProduct> products;
}

enum BackgroundControlWindowInvalidationReason {
  permissionRevoked,
  windowDetached,
  windowOperationFailed,
}

enum BackgroundControlHostVisibility { background, foreground }

/// Typed target protocol; bridge integration and decoding are a later step.
sealed class BackgroundControlNativeAction {
  const BackgroundControlNativeAction();
}

final class BackgroundControlChannelLevel
    extends BackgroundControlNativeAction {
  BackgroundControlChannelLevel({
    required this.sessionGeneration,
    required this.activationGeneration,
    required this.productId,
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.channel,
    required this.intensity,
  }) {
    if (sessionGeneration < 0 ||
        activationGeneration <= 0 ||
        logicalDeviceId.trim().isEmpty ||
        connectionSessionId <= 0 ||
        !const [0, 33, 66, 100].contains(intensity) ||
        productId == OmaoProductId.omaoMio &&
            channel != WaveformChannel.vibration) {
      throw ArgumentError('Invalid background control action');
    }
  }
  final int sessionGeneration,
      activationGeneration,
      connectionSessionId,
      intensity;
  final OmaoProductId productId;
  final String logicalDeviceId;
  final WaveformChannel channel;
}

final class BackgroundControlOpenApp extends BackgroundControlNativeAction {
  const BackgroundControlOpenApp({
    required this.sessionGeneration,
    required this.activationGeneration,
  });
  final int sessionGeneration, activationGeneration;
}

final class BackgroundControlOverlayPermissionGranted
    extends BackgroundControlNativeAction {
  const BackgroundControlOverlayPermissionGranted();
}

final class BackgroundControlWindowInvalidated
    extends BackgroundControlNativeAction {
  const BackgroundControlWindowInvalidated({
    required this.sessionGeneration,
    required this.activationGeneration,
    required this.reason,
  });
  final int sessionGeneration, activationGeneration;
  final BackgroundControlWindowInvalidationReason reason;
}

final class BackgroundControlHostVisibilityChanged
    extends BackgroundControlNativeAction {
  const BackgroundControlHostVisibilityChanged({
    required this.sessionGeneration,
    required this.activationGeneration,
    required this.visibility,
  });
  final int sessionGeneration, activationGeneration;
  final BackgroundControlHostVisibility visibility;
}
