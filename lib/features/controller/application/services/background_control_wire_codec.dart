import 'package:flutter/services.dart';

import '../../../../core/devices/models/device_channel.dart';
import '../../../../core/devices/models/omao_product_id.dart';
import '../models/background_control_models.dart';

/// MethodChannel payloads for the multi-product overlay protocol.
/// Runtime session and membership authorization remains with the coordinator.
abstract final class BackgroundControlWireCodec {
  static Map<String, Object?> snapshot(BackgroundControlSnapshot value) => {
    'sessionGeneration': value.sessionGeneration,
    'activationGeneration': value.activationGeneration,
    'products': [
      for (final product in value.products)
        {
          'productId': product.productId.storageCode,
          'displayName': product.displayName,
          'connectionStatus': product.connectionStatus.name,
          'logicalDeviceId': product.logicalDeviceId,
          'connectionSessionId': product.connectionSessionId,
          'canControl': product.canControl,
          'disabledReason': product.disabledReason?.name,
          'channels': [
            for (final channel in product.channels)
              {
                'channel': channel.channel.name,
                'intensity': channel.intensity,
                'level': channel.level.name,
                'controlStatus': channel.controlStatus.name,
                'controlReason': channel.controlReason?.name,
              },
          ],
        },
    ],
  };

  static BackgroundControlNativeAction decodeAction(MethodCall call) {
    if (call.method == 'onOverlayPermissionGranted') {
      if (call.arguments != null)
        throw const FormatException('Unexpected permission arguments');
      return const BackgroundControlOverlayPermissionGranted();
    }
    final args = call.arguments;
    if (args is! Map) throw const FormatException('Expected event arguments');
    final generation = _integer(args, 'sessionGeneration', minimum: 0);
    final activation = _integer(args, 'activationGeneration', minimum: 1);
    switch (call.method) {
      case 'onChannelLevelChanged':
        final productCode = _string(args, 'productId');
        final product = OmaoProductId.tryParseStorageCode(productCode);
        final channelName = _string(args, 'channel');
        final channel =
            WaveformChannel.values
                .where((value) => value.name == channelName)
                .firstOrNull;
        if (product == null || channel == null)
          throw const FormatException('Unknown product or channel');
        try {
          return BackgroundControlChannelLevel(
            sessionGeneration: generation,
            activationGeneration: activation,
            productId: product,
            logicalDeviceId: _string(args, 'logicalDeviceId'),
            connectionSessionId: _integer(
              args,
              'connectionSessionId',
              minimum: 1,
            ),
            channel: channel,
            intensity: _integer(args, 'intensity', minimum: 0),
          );
        } on ArgumentError {
          throw const FormatException('Invalid channel action');
        }
      case 'onOpenAppFromFloating':
        return BackgroundControlOpenApp(
          sessionGeneration: generation,
          activationGeneration: activation,
        );
      case 'onFloatingWindowInvalidated':
        final name = _string(args, 'reason');
        final reason =
            BackgroundControlWindowInvalidationReason.values
                .where((value) => value.name == name)
                .firstOrNull;
        if (reason == null)
          throw const FormatException('Unknown invalidation reason');
        return BackgroundControlWindowInvalidated(
          sessionGeneration: generation,
          activationGeneration: activation,
          reason: reason,
        );
      case 'onFloatingHostVisibilityChanged':
        final name = _string(args, 'visibility');
        final visibility =
            BackgroundControlHostVisibility.values
                .where((value) => value.name == name)
                .firstOrNull;
        if (visibility == null)
          throw const FormatException('Unknown visibility');
        return BackgroundControlHostVisibilityChanged(
          sessionGeneration: generation,
          activationGeneration: activation,
          visibility: visibility,
        );
      default:
        throw const FormatException('Unknown background control event');
    }
  }

  static int _integer(
    Map<dynamic, dynamic> args,
    String key, {
    required int minimum,
  }) {
    final value = args[key];
    if (value is! int || value < minimum) throw FormatException('Invalid $key');
    return value;
  }

  static String _string(Map<dynamic, dynamic> args, String key) {
    final value = args[key];
    if (value is! String || value.trim().isEmpty)
      throw FormatException('Invalid $key');
    return value;
  }
}
