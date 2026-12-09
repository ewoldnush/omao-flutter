import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_products_provider.dart';
import 'package:omao_app/features/controller/application/providers/background_control_window_session_provider.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';

class _One extends OneControllerStateNotifier {
  @override
  OneControllerUiState build() => const OneControllerUiState(
    logicalDeviceId: 'one',
    connectionSessionId: 1,
  );
  @override
  bool setSwingIntensity(
    int value, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (logicalDeviceId != 'one' || connectionSessionId != 1) return false;
    state = state.copyWith(swingIntensity: value);
    return true;
  }

  @override
  bool setVibrationIntensity(
    int value, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (logicalDeviceId != 'one' || connectionSessionId != 1) return false;
    state = state.copyWith(vibrationIntensity: value);
    return true;
  }
}

class _Mio extends MioControllerStateNotifier {
  @override
  MioControllerUiState build() => const MioControllerUiState(
    logicalDeviceId: 'mio',
    connectionSessionId: 2,
    isSelectedTarget: true,
  );
  @override
  bool setStrength(
    int value, {
    String? logicalDeviceId,
    int? connectionSessionId,
  }) {
    if (logicalDeviceId != 'mio' || connectionSessionId != 2) return false;
    state = state.copyWith(intensity: value);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'controller.background-session.dispatch.routes-each-product',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.omao/background_control');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final snapshots = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'syncFloatingUi') {
          snapshots.add(call.arguments as Map);
        }
        return true;
      });
      final lifecycle = SessionLifecycle()..beginSession('test');
      addTearDown(lifecycle.dispose);
      final container = ProviderContainer(
        overrides: [
          oneControllerStateNotifierProvider.overrideWith(_One.new),
          mioControllerStateNotifierProvider.overrideWith(_Mio.new),
          backgroundControlProductsProvider.overrideWith((ref) {
            final one = ref.watch(oneControllerStateNotifierProvider);
            final mio = ref.watch(mioControllerStateNotifierProvider);
            BackgroundControlChannel ch(
              WaveformChannel channel,
              int intensity,
            ) => BackgroundControlChannel(
              channel: channel,
              intensity: intensity,
              controlStatus: PresetControlStatus.idle,
            );
            return [
              BackgroundControlProduct(
                productId: OmaoProductId.omaoOne,
                displayName: 'ONE',
                connectionStatus: DeviceConnectionStatus.connected,
                canControl: true,
                logicalDeviceId: 'one',
                connectionSessionId: 1,
                channels: [
                  ch(WaveformChannel.swing, one.swingIntensity),
                  ch(WaveformChannel.vibration, one.vibrationIntensity),
                ],
              ),
              BackgroundControlProduct(
                productId: OmaoProductId.omaoMio,
                displayName: 'MIO',
                connectionStatus: DeviceConnectionStatus.connected,
                canControl: true,
                logicalDeviceId: 'mio',
                connectionSessionId: 2,
                channels: [ch(WaveformChannel.vibration, mio.intensity)],
              ),
            ];
          }),
        ],
      );
      addTearDown(container.dispose);
      final lease = lifecycle.activeLease!;
      final session = container.read(backgroundWindowSessionFactoryProvider)(
        lease,
        1,
      );
      addTearDown(session.close);
      Future<bool> apply(
        OmaoProductId product,
        WaveformChannel channel,
        int intensity,
      ) => session.handleChannelLevel(
        BackgroundControlChannelLevel(
          sessionGeneration: lease.generation,
          activationGeneration: 1,
          productId: product,
          logicalDeviceId: product == OmaoProductId.omaoOne ? 'one' : 'mio',
          connectionSessionId: product == OmaoProductId.omaoOne ? 1 : 2,
          channel: channel,
          intensity: intensity,
        ),
      );
      expect(
        await apply(OmaoProductId.omaoOne, WaveformChannel.swing, 33),
        isTrue,
      );
      expect(
        container.read(oneControllerStateNotifierProvider).swingIntensity,
        33,
      );
      expect(container.read(mioControllerStateNotifierProvider).intensity, 0);
      expect(
        await apply(OmaoProductId.omaoOne, WaveformChannel.vibration, 66),
        isTrue,
      );
      expect(
        container.read(oneControllerStateNotifierProvider).vibrationIntensity,
        66,
      );
      expect(
        await apply(OmaoProductId.omaoMio, WaveformChannel.vibration, 100),
        isTrue,
      );
      expect(container.read(mioControllerStateNotifierProvider).intensity, 100);
      expect(
        container.read(oneControllerStateNotifierProvider).swingIntensity,
        33,
      );
      expect(snapshots, hasLength(3));
      final members = (snapshots.last['products'] as List).cast<Map>();
      expect((members.last['channels'] as List).single['intensity'], 100);
    },
  );
}
