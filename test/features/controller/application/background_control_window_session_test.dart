import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/platform/background_device_control_bridge.dart'
    show BackgroundDeviceControlBridge;
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/application/services/background_control_bridge.dart';
import 'package:omao_app/features/controller/application/services/background_control_window_session.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

BackgroundControlProduct product(
  OmaoProductId id, {
  bool connected = true,
  int session = 1,
}) => BackgroundControlProduct(
  productId: id,
  displayName: id.name,
  connectionStatus:
      connected
          ? DeviceConnectionStatus.connected
          : DeviceConnectionStatus.disconnected,
  logicalDeviceId: connected ? id.name : null,
  connectionSessionId: connected ? session : null,
  canControl: connected,
  disabledReason:
      connected ? null : BackgroundControlDisabledReason.connectionNotReady,
  channels:
      connected
          ? [
            BackgroundControlChannel(
              channel: WaveformChannel.vibration,
              intensity: 0,
              controlStatus: PresetControlStatus.idle,
            ),
          ]
          : [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.omao/background_control');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'controller.background-session.members.retains-disconnected-and-adds-connected',
    () {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      var products = [
        product(OmaoProductId.omaoMio),
        product(OmaoProductId.omaoOne, connected: false),
      ];
      final session = BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: 1,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (_) => true,
        bridge: BackgroundControlBridge(transport),
      );
      expect(session.snapshot().products.map((p) => p.productId), [
        OmaoProductId.omaoMio,
      ]);
      products = [
        product(OmaoProductId.omaoMio, connected: false),
        product(OmaoProductId.omaoOne),
      ];
      final snapshot = session.snapshot();
      expect(snapshot.products.map((p) => p.productId), [
        OmaoProductId.omaoOne,
        OmaoProductId.omaoMio,
      ]);
      expect(snapshot.products.last.channels, isEmpty);
      expect(snapshot.products.last.logicalDeviceId, isNull);
    },
  );

  test(
    'controller.background-session.action.rejects-replaced-connection-and-syncs',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      var sent = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        sent++;
        return true;
      });
      var applied = 0;
      var products = [product(OmaoProductId.omaoMio)];
      final session = BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: 1,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (_) {
          applied++;
          return true;
        },
        bridge: BackgroundControlBridge(transport),
      );
      products = [product(OmaoProductId.omaoMio, session: 2)];
      final accepted = await session.handleChannelLevel(
        BackgroundControlChannelLevel(
          sessionGeneration: 1,
          activationGeneration: 1,
          productId: OmaoProductId.omaoMio,
          logicalDeviceId: OmaoProductId.omaoMio.name,
          connectionSessionId: 1,
          channel: WaveformChannel.vibration,
          intensity: 33,
        ),
      );
      expect(accepted, isFalse);
      expect(applied, 0);
      expect(sent, 1);
    },
  );
}
