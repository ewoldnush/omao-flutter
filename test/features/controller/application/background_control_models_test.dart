import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/device_channel.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/background_control_strength.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/models/background_control_card_view_model.dart';

void main() {
  test('controller.background-control.phase.derives-consistent-state', () {
    for (final phase in BackgroundControlPhase.values) {
      final state = BackgroundDeviceControlUiState(phase: phase);
      expect(state.isSwitchOn, phase == BackgroundControlPhase.on);
      expect(
        state.isPermissionPending,
        phase == BackgroundControlPhase.awaitingPermissionConfirmation ||
            phase == BackgroundControlPhase.awaitingSystemPermission,
      );
      expect(
        state.isBusy,
        phase == BackgroundControlPhase.activating ||
            phase == BackgroundControlPhase.closing,
      );
      expect(
        state.hasCleanupFailure,
        phase == BackgroundControlPhase.cleanupFailed,
      );
    }
  });
  test('controller.background-control.channel.maps-intensity-boundaries', () {
    for (final entry
        in <int, BackgroundStrengthLevel>{
          0: BackgroundStrengthLevel.off,
          1: BackgroundStrengthLevel.weak,
          33: BackgroundStrengthLevel.weak,
          34: BackgroundStrengthLevel.medium,
          66: BackgroundStrengthLevel.medium,
          67: BackgroundStrengthLevel.strong,
          100: BackgroundStrengthLevel.strong,
        }.entries) {
      expect(
        BackgroundControlChannel(
          channel: WaveformChannel.vibration,
          intensity: entry.key,
          controlStatus: PresetControlStatus.idle,
        ).level,
        entry.value,
      );
    }
    expect(
      () => BackgroundControlChannel(
        channel: WaveformChannel.vibration,
        intensity: 101,
        controlStatus: PresetControlStatus.idle,
      ),
      throwsArgumentError,
    );
  });
  test(
    'controller.background-control.product.validates-session-and-channels',
    () {
      final channel = BackgroundControlChannel(
        channel: WaveformChannel.vibration,
        intensity: 33,
        controlStatus: PresetControlStatus.granted,
      );
      final channels = [channel];
      final product = BackgroundControlProduct(
        productId: OmaoProductId.omaoMio,
        displayName: 'OMAO-MIO',
        connectionStatus: DeviceConnectionStatus.connected,
        logicalDeviceId: 'mio',
        connectionSessionId: 1,
        canControl: true,
        channels: channels,
      );
      channels.clear();
      expect(product.channels, [channel]);
      expect(() => product.channels.clear(), throwsUnsupportedError);
      expect(
        () => BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.disconnected,
          logicalDeviceId: 'old',
          connectionSessionId: 1,
          canControl: false,
          disabledReason: BackgroundControlDisabledReason.connectionNotReady,
          channels: [],
        ),
        throwsArgumentError,
      );
      expect(
        () => BackgroundControlProduct(
          productId: OmaoProductId.omaoMio,
          displayName: 'MIO',
          connectionStatus: DeviceConnectionStatus.connected,
          logicalDeviceId: 'mio',
          connectionSessionId: 1,
          canControl: true,
          channels: [
            BackgroundControlChannel(
              channel: WaveformChannel.swing,
              intensity: 0,
              controlStatus: PresetControlStatus.idle,
            ),
          ],
        ),
        throwsArgumentError,
      );
    },
  );
  test(
    'controller.background-control.snapshot.retains-immutable-offline-products',
    () {
      final offline = BackgroundControlProduct(
        productId: OmaoProductId.omaoOne,
        displayName: 'ONE',
        connectionStatus: DeviceConnectionStatus.disconnected,
        canControl: false,
        disabledReason: BackgroundControlDisabledReason.connectionNotReady,
        channels: [],
      );
      final products = [offline];
      final snapshot = BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 2,
        products: products,
      );
      products.clear();
      expect(
        snapshot.products.single.connectionStatus,
        DeviceConnectionStatus.disconnected,
      );
      expect(() => snapshot.products.clear(), throwsUnsupportedError);
      expect(
        () => BackgroundControlSnapshot(
          sessionGeneration: 1,
          activationGeneration: 2,
          products: [],
        ),
        throwsArgumentError,
      );
    },
  );
  test('controller.background-control.action.rejects-invalid-targets', () {
    expect(
      () => BackgroundControlChannelLevel(
        sessionGeneration: 1,
        activationGeneration: 2,
        productId: OmaoProductId.omaoMio,
        logicalDeviceId: 'mio',
        connectionSessionId: 1,
        channel: WaveformChannel.swing,
        intensity: 33,
      ),
      throwsArgumentError,
    );
    expect(
      () => BackgroundControlChannelLevel(
        sessionGeneration: 1,
        activationGeneration: 2,
        productId: OmaoProductId.omaoMio,
        logicalDeviceId: 'mio',
        connectionSessionId: 1,
        channel: WaveformChannel.vibration,
        intensity: 34,
      ),
      throwsArgumentError,
    );
  });
  test('controller.background-control.card.derives-interaction-state', () {
    for (final viewState in BackgroundControlCardViewState.values) {
      final card = BackgroundControlCardViewModel(
        cardId: 'one',
        viewState: viewState,
        statusText: '状态',
      );
      expect(
        card.canToggle,
        viewState == BackgroundControlCardViewState.off ||
            viewState == BackgroundControlCardViewState.on,
      );
      expect(card.isSwitchOn, viewState == BackgroundControlCardViewState.on);
    }
  });
  test(
    'controller.background-control.permission-phase.distinguishes-explanation-and-settings',
    () {
      for (final phase in BackgroundControlPhase.values) {
        final state = BackgroundDeviceControlUiState(phase: phase);
        expect(
          state.needsPermissionExplanation,
          phase == BackgroundControlPhase.awaitingPermissionConfirmation,
        );
        expect(
          state.awaitingOverlayGrant,
          phase == BackgroundControlPhase.awaitingSystemPermission,
        );
      }
      expect(
        const BackgroundDeviceControlUiState().phase,
        BackgroundControlPhase.off,
      );
    },
  );

  test(
    'controller.background-control.channel.separates-status-from-failure-reason',
    () {
      for (final status in [
        PresetControlStatus.requesting,
        PresetControlStatus.granted,
      ]) {
        expect(
          () => BackgroundControlChannel(
            channel: WaveformChannel.swing,
            intensity: 33,
            controlStatus: status,
            controlReason: BackgroundControlReason.policyRejected,
          ),
          throwsArgumentError,
        );
      }
      final denied = BackgroundControlChannel(
        channel: WaveformChannel.swing,
        intensity: 0,
        controlStatus: PresetControlStatus.rejected,
        controlReason: BackgroundControlReason.policyRejected,
      );
      expect(denied.controlReason, BackgroundControlReason.policyRejected);
      expect(
        () => BackgroundControlChannel(
          channel: WaveformChannel.swing,
          intensity: -1,
          controlStatus: PresetControlStatus.idle,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.background-control.product.keeps-offline-and-loading-distinct',
    () {
      for (final status in [
        DeviceConnectionStatus.disconnected,
        DeviceConnectionStatus.connecting,
        DeviceConnectionStatus.disconnecting,
      ]) {
        final product = BackgroundControlProduct(
          productId: OmaoProductId.omaoOne,
          displayName: 'ONE',
          connectionStatus: status,
          canControl: false,
          disabledReason: BackgroundControlDisabledReason.connectionNotReady,
          channels: [],
        );
        expect(product.logicalDeviceId, isNull);
        expect(product.connectionSessionId, isNull);
        expect(product.channels, isEmpty);
        expect(product.canControl, isFalse);
      }
      final loading = BackgroundControlProduct(
        productId: OmaoProductId.omaoMio,
        displayName: 'MIO',
        connectionStatus: DeviceConnectionStatus.connected,
        logicalDeviceId: 'mio',
        connectionSessionId: 2,
        canControl: false,
        disabledReason: BackgroundControlDisabledReason.contextLoading,
        channels: [],
      );
      expect(loading.connectionStatus, DeviceConnectionStatus.connected);
      expect(
        loading.disabledReason,
        BackgroundControlDisabledReason.contextLoading,
      );
      expect(loading.channels, isEmpty);
    },
  );

  test(
    'controller.background-control.product.rejects-inconsistent-availability',
    () {
      BackgroundControlProduct create({
        String? id = 'one',
        int? session = 1,
        bool available = true,
        BackgroundControlDisabledReason? reason,
        List<BackgroundControlChannel> channels = const [],
      }) => BackgroundControlProduct(
        productId: OmaoProductId.omaoOne,
        displayName: 'ONE',
        connectionStatus: DeviceConnectionStatus.connected,
        logicalDeviceId: id,
        connectionSessionId: session,
        canControl: available,
        disabledReason: reason,
        channels: channels,
      );
      expect(() => create(id: null), throwsArgumentError);
      expect(() => create(id: '  '), throwsArgumentError);
      expect(() => create(session: null), throwsArgumentError);
      expect(() => create(session: 0), throwsArgumentError);
      expect(() => create(available: false), throwsArgumentError);
      expect(
        () => create(reason: BackgroundControlDisabledReason.targetUnavailable),
        throwsArgumentError,
      );
      final swing = BackgroundControlChannel(
        channel: WaveformChannel.swing,
        intensity: 0,
        controlStatus: PresetControlStatus.idle,
      );
      expect(() => create(channels: [swing, swing]), throwsArgumentError);
    },
  );

  test('controller.background-control.product.compares-display-semantics', () {
    BackgroundControlProduct create(int intensity) => BackgroundControlProduct(
      productId: OmaoProductId.omaoOne,
      displayName: 'ONE',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'one',
      connectionSessionId: 1,
      canControl: true,
      channels: [
        BackgroundControlChannel(
          channel: WaveformChannel.swing,
          intensity: intensity,
          controlStatus: PresetControlStatus.granted,
        ),
        BackgroundControlChannel(
          channel: WaveformChannel.vibration,
          intensity: 0,
          controlStatus: PresetControlStatus.granted,
        ),
      ],
    );
    expect(create(33), equals(create(33)));
    expect(create(33).hashCode, create(33).hashCode);
    expect(create(33), isNot(equals(create(66))));
  });

  test('controller.background-control.snapshot.rejects-invalid-membership', () {
    final one = BackgroundControlProduct(
      productId: OmaoProductId.omaoOne,
      displayName: 'ONE',
      connectionStatus: DeviceConnectionStatus.disconnected,
      canControl: false,
      disabledReason: BackgroundControlDisabledReason.connectionNotReady,
      channels: [],
    );
    expect(
      () => BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 0,
        products: [one],
      ),
      throwsArgumentError,
    );
    expect(
      () => BackgroundControlSnapshot(
        sessionGeneration: -1,
        activationGeneration: 1,
        products: [one],
      ),
      throwsArgumentError,
    );
    expect(
      () => BackgroundControlSnapshot(
        sessionGeneration: 1,
        activationGeneration: 1,
        products: [one, one],
      ),
      throwsArgumentError,
    );
  });

  test(
    'controller.background-control.action.preserves-exact-operation-identity',
    () {
      for (final intensity in [0, 33, 66, 100]) {
        final action = BackgroundControlChannelLevel(
          sessionGeneration: 3,
          activationGeneration: 4,
          productId: OmaoProductId.omaoOne,
          logicalDeviceId: 'device',
          connectionSessionId: 5,
          channel: WaveformChannel.swing,
          intensity: intensity,
        );
        expect(
          (
            action.sessionGeneration,
            action.activationGeneration,
            action.logicalDeviceId,
            action.connectionSessionId,
            action.channel,
            action.intensity,
          ),
          (3, 4, 'device', 5, WaveformChannel.swing, intensity),
        );
      }
      expect(
        () => BackgroundControlChannelLevel(
          sessionGeneration: 1,
          activationGeneration: 0,
          productId: OmaoProductId.omaoOne,
          logicalDeviceId: 'one',
          connectionSessionId: 1,
          channel: WaveformChannel.swing,
          intensity: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => BackgroundControlChannelLevel(
          sessionGeneration: 1,
          activationGeneration: 1,
          productId: OmaoProductId.omaoOne,
          logicalDeviceId: ' ',
          connectionSessionId: 1,
          channel: WaveformChannel.swing,
          intensity: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => BackgroundControlChannelLevel(
          sessionGeneration: 1,
          activationGeneration: 1,
          productId: OmaoProductId.omaoOne,
          logicalDeviceId: 'one',
          connectionSessionId: 0,
          channel: WaveformChannel.swing,
          intensity: 0,
        ),
        throwsArgumentError,
      );
    },
  );

  test(
    'controller.background-control.action.represents-distinct-native-events',
    () {
      const actions = <BackgroundControlNativeAction>[
        BackgroundControlOpenApp(sessionGeneration: 1, activationGeneration: 2),
        BackgroundControlOverlayPermissionGranted(),
        BackgroundControlWindowInvalidated(
          sessionGeneration: 1,
          activationGeneration: 2,
          reason: BackgroundControlWindowInvalidationReason.permissionRevoked,
        ),
        BackgroundControlHostVisibilityChanged(
          sessionGeneration: 1,
          activationGeneration: 2,
          visibility: BackgroundControlHostVisibility.background,
        ),
      ];
      expect(actions[0], isA<BackgroundControlOpenApp>());
      expect(actions[1], isA<BackgroundControlOverlayPermissionGranted>());
      expect(
        (actions[2] as BackgroundControlWindowInvalidated).reason,
        BackgroundControlWindowInvalidationReason.permissionRevoked,
      );
      expect(
        (actions[3] as BackgroundControlHostVisibilityChanged).visibility,
        BackgroundControlHostVisibility.background,
      );
    },
  );

  test('controller.background-control.card.rejects-empty-display-fields', () {
    expect(
      () => BackgroundControlCardViewModel(
        cardId: ' ',
        viewState: BackgroundControlCardViewState.off,
        statusText: '状态',
      ),
      throwsArgumentError,
    );
    expect(
      () => BackgroundControlCardViewModel(
        cardId: 'one',
        viewState: BackgroundControlCardViewState.unavailable,
        statusText: '',
      ),
      throwsArgumentError,
    );
    final busy = BackgroundControlCardViewModel(
      cardId: 'one',
      viewState: BackgroundControlCardViewState.closing,
      statusText: '关闭中',
    );
    expect(busy.isBusy, isTrue);
    expect(busy.canToggle, isFalse);
  });
}
