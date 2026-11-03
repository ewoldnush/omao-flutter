import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
import 'package:omao_app/features/controller/domain/models/controller_preset_candidates.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/domain/models/favorite_slot.dart';
import 'package:omao_app/features/controller/domain/models/waveform.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_one_product_content.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_motor_waveform_card.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_device_status_card.dart';

void main() {
  testWidgets('controller.one-content.renders-two-motor-cards', (tester) async {
    await _pumpContent(tester);

    expect(
      find.bySemanticsIdentifier('controller.content.one.scroll'),
      findsOneWidget,
    );
    expect(find.byType(ControllerDeviceStatusCard), findsOneWidget);
    expect(
      find.byKey(const PageStorageKey('controller.product.one.scroll')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('controller.motor-card.one-swing'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsIdentifier('controller.motor-card.one-vibration'),
      findsOneWidget,
    );
  });

  testWidgets('controller.one-content.forwards-channel-specific-selection', (
    tester,
  ) async {
    final selections = <WaveformChannel>[];
    await _pumpContent(
      tester,
      onWaveformSelected: (channel, _, _, _) => selections.add(channel),
    );

    _motorCard(tester, 'one-swing').onWaveformSelected!(0, 0);
    _motorCard(tester, 'one-vibration').onWaveformSelected!(0, 0);

    expect(selections, [WaveformChannel.swing, WaveformChannel.vibration]);
  });

  testWidgets('controller.one-content.maps-strength-per-channel', (
    tester,
  ) async {
    final swingValues = <int>[];
    final vibrationValues = <int>[];
    await _pumpContent(
      tester,
      onSwingIntensityChanged: swingValues.add,
      onVibrationIntensityChanged: vibrationValues.add,
    );

    _motorCard(tester, 'one-swing').onStrengthChanged!(3);
    _motorCard(tester, 'one-vibration').onStrengthChanged!(3);

    expect(swingValues, [100]);
    expect(vibrationValues, [100]);
  });

  testWidgets('controller.one-content.disconnected-forwards-disabled-intent', (
    tester,
  ) async {
    var connectRequiredCount = 0;
    await _pumpContent(
      tester,
      isConnected: false,
      onConnectRequired: () => connectRequiredCount++,
    );

    _motorCard(tester, 'one-swing').onStrengthDisabledInteraction!();

    expect(connectRequiredCount, 1);
  });

  testWidgets('controller.one-content.forwards-status-card-connection-intent', (
    tester,
  ) async {
    var connectionTapCount = 0;
    await _pumpContent(tester, onConnectionTap: () => connectionTapCount++);

    tester
        .widget<ControllerDeviceStatusCard>(
          find.byType(ControllerDeviceStatusCard),
        )
        .onConnectionTap();

    expect(connectionTapCount, 1);
  });

  testWidgets('controller.one-content.reports-own-scroll-position', (
    tester,
  ) async {
    final offsets = <double>[];
    await _pumpContent(tester, onContentScroll: offsets.add);

    await tester.drag(
      find.byKey(const PageStorageKey('controller.product.one.scroll')),
      const Offset(0, -240),
    );
    await tester.pump();

    expect(offsets, isNotEmpty);
    expect(offsets.last, greaterThan(0));
  });
}

Future<void> _pumpContent(
  WidgetTester tester, {
  ControllerOneWaveformSelected? onWaveformSelected,
  ValueChanged<int>? onSwingIntensityChanged,
  ValueChanged<int>? onVibrationIntensityChanged,
  VoidCallback? onConnectRequired,
  VoidCallback? onConnectionTap,
  ValueChanged<double>? onContentScroll,
  bool isConnected = true,
}) => tester.pumpWidget(
  ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: ControllerOneProductContent(
          candidates: _candidates(),
          uiState: const ControllerUiState(),
          isConnected: isConnected,
          deviceName: 'ONE 测试设备',
          batteryLevel: 72,
          connectionStatus: DeviceConnectionStatus.disconnected,
          onConnectionTap: onConnectionTap ?? () {},
          showTopGradient: false,
          onContentScroll: onContentScroll ?? (_) {},
          onWaveformSelected: onWaveformSelected ?? (_, _, _, _) {},
          onSwingIntensityChanged: onSwingIntensityChanged ?? (_) {},
          onVibrationIntensityChanged: onVibrationIntensityChanged ?? (_) {},
          onConnectRequired: onConnectRequired ?? () {},
          onStoryControlLocked: () {},
          onBackgroundControlSwitchTap: (_, _) async {},
        ),
      ),
    ),
  ),
);

ControllerPresetCandidates _candidates() {
  const swing = Waveform(
    id: 1,
    waveformKey: 'custom:1',
    name: '摇摆预设',
    channel: WaveformChannel.swing,
    kind: WaveformKind.custom,
    isBuiltIn: false,
  );
  const vibration = Waveform(
    id: 2,
    waveformKey: 'custom:2',
    name: '震动预设',
    channel: WaveformChannel.vibration,
    kind: WaveformKind.custom,
    isBuiltIn: false,
  );
  return ControllerPresetCandidates(
    swingSlots: const [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.swing,
          page: 0,
          index: 0,
          waveformId: 1,
        ),
        waveform: swing,
      ),
    ],
    vibrationSlots: const [
      ResolvedFavoriteSlotPreset(
        slot: FavoriteSlot(
          channel: WaveformChannel.vibration,
          page: 0,
          index: 0,
          waveformId: 2,
        ),
        waveform: vibration,
      ),
    ],
  );
}

ControllerMotorWaveformCard _motorCard(WidgetTester tester, String cardId) =>
    tester.widget<ControllerMotorWaveformCard>(
      find.byWidgetPredicate(
        (widget) =>
            widget is ControllerMotorWaveformCard && widget.cardId == cardId,
      ),
    );
