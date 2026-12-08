import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../../../../core/session/session_lifecycle.dart';
import '../models/background_control_models.dart';
import '../services/background_control_bridge.dart';
import '../services/background_control_coordinator.dart';
import '../services/background_control_window_session.dart';
import 'background_control_products_provider.dart';
import 'background_device_control_providers.dart';
import 'controller_providers.dart';

final multiProductBackgroundControlBridgeProvider =
    Provider<BackgroundControlBridge>((ref) {
      final bridge = BackgroundControlBridge(
        ref.read(backgroundDeviceControlBridgeProvider),
      );
      ref.onDispose(bridge.dispose);
      return bridge;
    });

typedef BackgroundWindowSessionFactory =
    BackgroundControlWindowSession Function(SessionLease lease, int activation);

/// Builds a window session against the existing Controller product operations.
/// The global coordinator owns activation and disposal of the returned object.
final backgroundWindowSessionFactoryProvider =
    Provider<BackgroundWindowSessionFactory>((ref) {
      bool apply(BackgroundControlChannelLevel action) {
        switch (action.productId) {
          case OmaoProductId.omaoOne:
            final controller = ref.read(
              oneControllerStateNotifierProvider.notifier,
            );
            return switch (action.channel) {
              WaveformChannel.swing => controller.setSwingIntensity(
                action.intensity,
                logicalDeviceId: action.logicalDeviceId,
                connectionSessionId: action.connectionSessionId,
              ),
              WaveformChannel.vibration => controller.setVibrationIntensity(
                action.intensity,
                logicalDeviceId: action.logicalDeviceId,
                connectionSessionId: action.connectionSessionId,
              ),
            };
          case OmaoProductId.omaoMio:
            if (action.channel != WaveformChannel.vibration) return false;
            return ref
                .read(mioControllerStateNotifierProvider.notifier)
                .setStrength(
                  action.intensity,
                  logicalDeviceId: action.logicalDeviceId,
                  connectionSessionId: action.connectionSessionId,
                );
        }
      }

      return (lease, activation) => BackgroundControlWindowSession(
        sessionGeneration: lease.generation,
        activationGeneration: activation,
        initialProducts: ref.read(backgroundControlProductsProvider),
        readProducts: () => ref.read(backgroundControlProductsProvider),
        isLeaseCurrent: () => lease.isCurrent,
        applyIntensity: apply,
        bridge: ref.read(multiProductBackgroundControlBridgeProvider),
      );
    });

typedef BackgroundCoordinatorFactory =
    BackgroundControlCoordinator Function(
      SessionLease lease,
      void Function(BackgroundDeviceControlUiState state) onState,
      void Function(BackgroundControlFailure failure)? onFailure,
    );

/// The app-wide owner creates at most one coordinator per active lease.
final backgroundCoordinatorFactoryProvider =
    Provider<BackgroundCoordinatorFactory>((ref) {
      return (lease, onState, onFailure) {
        final makeSession = ref.read(backgroundWindowSessionFactoryProvider);
        return BackgroundControlCoordinator(
          bridge: ref.read(multiProductBackgroundControlBridgeProvider),
          createSession: (activation) => makeSession(lease, activation),
          isLeaseCurrent: () => lease.isCurrent,
          onState: onState,
          onFailure: onFailure,
        );
      };
    });
