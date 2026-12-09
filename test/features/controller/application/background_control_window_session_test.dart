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
    'controller.background-session.reconnect.rejects-stale-action',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      final snapshots = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncFloatingUi') {
          snapshots.add(call.arguments as Map);
        }
        return true;
      });
      var products = [product(OmaoProductId.omaoMio)];
      final applied = <int>[];
      final session = BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: 1,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (action) {
          applied.add(action.connectionSessionId);
          return true;
        },
        bridge: BackgroundControlBridge(transport),
      );
      addTearDown(session.close);
      BackgroundControlChannelLevel action(int connection) =>
          BackgroundControlChannelLevel(
            sessionGeneration: 1,
            activationGeneration: 1,
            productId: OmaoProductId.omaoMio,
            logicalDeviceId: OmaoProductId.omaoMio.name,
            connectionSessionId: connection,
            channel: WaveformChannel.vibration,
            intensity: 33,
          );
      products = [product(OmaoProductId.omaoMio, connected: false)];
      final offline = session.snapshot().products.single;
      expect(offline.logicalDeviceId, isNull);
      expect(offline.connectionSessionId, isNull);
      expect(await session.handleChannelLevel(action(1)), isFalse);
      products = [product(OmaoProductId.omaoMio, session: 2)];
      expect(await session.handleChannelLevel(action(1)), isFalse);
      expect(await session.handleChannelLevel(action(2)), isTrue);
      expect(applied, [2]);
      final member = (snapshots.last['products'] as List).single as Map;
      expect(member['connectionSessionId'], 2);
    },
  );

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

  test(
    'controller.background-session.action.rejects-invalid-session-and-channel',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      var syncs = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncFloatingUi') syncs++;
        return true;
      });
      var leaseCurrent = true;
      var applied = 0;
      var products = [
        product(OmaoProductId.omaoMio),
        product(OmaoProductId.omaoOne),
      ];
      final session = BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: 2,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => leaseCurrent,
        applyIntensity: (_) {
          applied++;
          return true;
        },
        bridge: BackgroundControlBridge(transport),
      );
      BackgroundControlChannelLevel action({
        int generation = 1,
        int activation = 2,
        int connection = 1,
        WaveformChannel channel = WaveformChannel.vibration,
        OmaoProductId productId = OmaoProductId.omaoMio,
      }) => BackgroundControlChannelLevel(
        sessionGeneration: generation,
        activationGeneration: activation,
        productId: productId,
        logicalDeviceId: productId.name,
        connectionSessionId: connection,
        channel: channel,
        intensity: 33,
      );

      expect(await session.handleChannelLevel(action(generation: 3)), isFalse);
      expect(await session.handleChannelLevel(action(activation: 3)), isFalse);
      expect(syncs, 0);
      expect(await session.handleChannelLevel(action(connection: 9)), isFalse);
      expect(
        await session.handleChannelLevel(
          action(
            productId: OmaoProductId.omaoOne,
            channel: WaveformChannel.swing,
          ),
        ),
        isFalse,
      );
      products = [product(OmaoProductId.omaoMio, connected: false)];
      expect(await session.handleChannelLevel(action()), isFalse);
      expect(syncs, 3);
      expect(applied, 0);
      leaseCurrent = false;
      expect(await session.handleChannelLevel(action()), isFalse);
      leaseCurrent = true;
      session.close();
      expect(await session.handleChannelLevel(action()), isFalse);
      expect(syncs, 3);
      expect(applied, 0);
    },
  );

  test(
    'controller.background-session.action.failure-resyncs-current-state',
    () async {
      final transport = BackgroundDeviceControlBridge();
      addTearDown(transport.dispose);
      var failSync = false;
      var syncs = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncFloatingUi') {
          syncs++;
          return !failSync;
        }
        return true;
      });
      var applied = 0;
      final products = [product(OmaoProductId.omaoMio)];
      final session = BackgroundControlWindowSession(
        sessionGeneration: 1,
        activationGeneration: 2,
        initialProducts: products,
        readProducts: () => products,
        isLeaseCurrent: () => true,
        applyIntensity: (_) {
          applied++;
          return false;
        },
        bridge: BackgroundControlBridge(transport),
      );
      final action = BackgroundControlChannelLevel(
        sessionGeneration: 1,
        activationGeneration: 2,
        productId: OmaoProductId.omaoMio,
        logicalDeviceId: OmaoProductId.omaoMio.name,
        connectionSessionId: 1,
        channel: WaveformChannel.vibration,
        intensity: 33,
      );
      expect(await session.handleChannelLevel(action), isFalse);
      expect(syncs, 1);
      expect(applied, 1);
      failSync = true;
      await expectLater(session.handleChannelLevel(action), throwsStateError);
      expect(syncs, 2);
      expect(applied, 2);
    },
  );
}
