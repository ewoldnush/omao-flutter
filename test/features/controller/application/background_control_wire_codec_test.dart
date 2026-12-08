import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/background_control_wire_codec.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

void main() {
  test(
    'controller.background-wire.snapshot.encodes-online-and-offline-products',
    () {
      final snapshot = BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 2,
        products: [
          BackgroundControlProduct(
            productId: OmaoProductId.omaoOne,
            displayName: 'ONE',
            connectionStatus: DeviceConnectionStatus.connected,
            logicalDeviceId: 'one',
            connectionSessionId: 3,
            canControl: true,
            channels: [
              BackgroundControlChannel(
                channel: WaveformChannel.swing,
                intensity: 33,
                controlStatus: PresetControlStatus.granted,
              ),
            ],
          ),
          BackgroundControlProduct(
            productId: OmaoProductId.omaoMio,
            displayName: 'MIO',
            connectionStatus: DeviceConnectionStatus.disconnected,
            canControl: false,
            disabledReason: BackgroundControlDisabledReason.connectionNotReady,
            channels: [],
          ),
        ],
      );
      final wire = BackgroundControlWireCodec.snapshot(snapshot);
      expect(wire['activationGeneration'], 2);
      final products = wire['products'] as List;
      expect(products[0]['productId'], 'omao_one');
      expect(products[0]['channels'][0], {
        'channel': 'swing',
        'intensity': 33,
        'level': 'weak',
        'controlStatus': 'granted',
        'controlReason': null,
      });
      expect(products[1]['productId'], 'omao_mio');
      expect(products[1]['logicalDeviceId'], isNull);
      expect(products[1]['channels'], isEmpty);
    },
  );
  test(
    'controller.background-wire.action.preserves-identity-and-validates-input',
    () {
      final args = <String, Object?>{
        'sessionGeneration': 1,
        'activationGeneration': 2,
        'productId': 'omao_mio',
        'logicalDeviceId': 'mio',
        'connectionSessionId': 3,
        'channel': 'vibration',
        'intensity': 66,
      };
      final action =
          BackgroundControlWireCodec.decodeAction(
                MethodCall('onChannelLevelChanged', args),
              )
              as BackgroundControlChannelLevel;
      expect(
        (
          action.sessionGeneration,
          action.activationGeneration,
          action.productId,
          action.logicalDeviceId,
          action.connectionSessionId,
          action.channel,
          action.intensity,
        ),
        (1, 2, OmaoProductId.omaoMio, 'mio', 3, WaveformChannel.vibration, 66),
      );
      for (final invalid in [
        {...args, 'activationGeneration': 0},
        {...args, 'connectionSessionId': null},
        {...args, 'productId': 'unknown'},
        {...args, 'channel': 'swing'},
        {...args, 'intensity': 34},
      ]) {
        expect(
          () => BackgroundControlWireCodec.decodeAction(
            MethodCall('onChannelLevelChanged', invalid),
          ),
          throwsFormatException,
        );
      }
    },
  );
  test('controller.background-wire.events.reject-unknown-variants', () {
    expect(
      BackgroundControlWireCodec.decodeAction(
        const MethodCall('onOverlayPermissionGranted'),
      ),
      isA<BackgroundControlOverlayPermissionGranted>(),
    );
    const ids = {'sessionGeneration': 1, 'activationGeneration': 2};
    expect(
      BackgroundControlWireCodec.decodeAction(
        const MethodCall('onOpenAppFromFloating', ids),
      ),
      isA<BackgroundControlOpenApp>(),
    );
    expect(
      BackgroundControlWireCodec.decodeAction(
        const MethodCall('onFloatingHostVisibilityChanged', {
          ...ids,
          'visibility': 'foreground',
        }),
      ),
      isA<BackgroundControlHostVisibilityChanged>(),
    );
    expect(
      () => BackgroundControlWireCodec.decodeAction(
        const MethodCall('onFloatingWindowInvalidated', {
          ...ids,
          'reason': 'invalid',
        }),
      ),
      throwsFormatException,
    );
    expect(
      () => BackgroundControlWireCodec.decodeAction(
        const MethodCall('onOverlayPermissionGranted', ids),
      ),
      throwsFormatException,
    );
  });
}
