import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/devices/models/omao_product_id.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/domain/models/device_connection_status.dart';
import 'package:omao_app/features/controller/presentation/models/background_control_card_view_model.dart';
import 'package:omao_app/features/controller/presentation/widgets/controller_background_control_card.dart';

BackgroundControlProduct product({bool available = true}) =>
    BackgroundControlProduct(
      productId: OmaoProductId.omaoOne,
      displayName: 'ONE',
      connectionStatus: DeviceConnectionStatus.connected,
      logicalDeviceId: 'device',
      connectionSessionId: 1,
      canControl: available,
      disabledReason:
          available ? null : BackgroundControlDisabledReason.contextLoading,
      channels: [],
    );

void main() {
  test('controller.background-card.phases.maps-visible-status', () {
    final cases = {
      BackgroundControlPhase.off: (
        BackgroundControlCardViewState.off,
        '允许在其他应用上层控制设备',
      ),
      BackgroundControlPhase.on: (BackgroundControlCardViewState.on, '悬浮控制已开启'),
      BackgroundControlPhase.awaitingPermissionConfirmation: (
        BackgroundControlCardViewState.awaitingPermission,
        '等待确认悬浮窗权限',
      ),
      BackgroundControlPhase.awaitingSystemPermission: (
        BackgroundControlCardViewState.awaitingPermission,
        '等待系统悬浮窗授权',
      ),
      BackgroundControlPhase.activating: (
        BackgroundControlCardViewState.activating,
        '正在开启悬浮控制',
      ),
      BackgroundControlPhase.closing: (
        BackgroundControlCardViewState.closing,
        '正在关闭悬浮控制',
      ),
      BackgroundControlPhase.cleanupFailed: (
        BackgroundControlCardViewState.unavailable,
        '悬浮窗清理失败',
      ),
    };
    for (final entry in cases.entries) {
      final model = BackgroundControlCardViewModel.fromState(
        cardId: 'one',
        isConnected: true,
        phase: entry.key,
        product: product(),
      );
      expect((model.viewState, model.statusText), entry.value);
    }
  });

  test(
    'controller.background-card.availability.respects-priority-and-close',
    () {
      BackgroundControlCardViewModel reduce(
        BackgroundControlPhase phase,
        bool connected,
        BackgroundControlProduct? current,
      ) => BackgroundControlCardViewModel.fromState(
        cardId: 'mio',
        isConnected: connected,
        phase: phase,
        product: current,
      );
      expect(
        reduce(BackgroundControlPhase.cleanupFailed, false, null).statusText,
        '悬浮窗清理失败',
      );
      expect(
        reduce(BackgroundControlPhase.on, false, null).statusText,
        '当前产品未连接',
      );
      expect(
        reduce(
          BackgroundControlPhase.off,
          true,
          product(available: false),
        ).statusText,
        '正在获取设备能力',
      );
      expect(
        reduce(
          BackgroundControlPhase.on,
          true,
          product(available: false),
        ).canToggle,
        isTrue,
      );
    },
  );

  testWidgets(
    'controller.background-card.busy.disables-toggle-and-keeps-help',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var toggles = 0;
        var help = 0;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: ControllerBackgroundControlCard(
                  model: BackgroundControlCardViewModel(
                    cardId: 'mio',
                    viewState: BackgroundControlCardViewState.activating,
                    statusText: '正在开启悬浮控制',
                  ),
                  onHelpTap: () => help++,
                  onSwitchTap: () => toggles++,
                  onUnavailableTap: () {},
                ),
              ),
            ),
          ),
        );
        expect(find.text('正在开启悬浮控制'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        await tester.tap(
          find.bySemanticsIdentifier(
            'controller.background-control.mio.toggle',
          ),
        );
        await tester.tap(
          find.bySemanticsIdentifier('controller.background-control.mio.help'),
        );
        expect(toggles, 0);
        expect(help, 1);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'controller.background-card.unavailable.explains-without-switching',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var toggles = 0;
        var explanations = 0;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: ControllerBackgroundControlCard(
                  model: BackgroundControlCardViewModel(
                    cardId: 'one',
                    viewState: BackgroundControlCardViewState.unavailable,
                    statusText: '悬浮窗清理失败',
                  ),
                  onHelpTap: () {},
                  onSwitchTap: () => toggles++,
                  onUnavailableTap: () => explanations++,
                ),
              ),
            ),
          ),
        );
        await tester.tap(
          find.bySemanticsIdentifier(
            'controller.background-control.one.unavailable',
          ),
        );
        await tester.tap(
          find.bySemanticsIdentifier(
            'controller.background-control.one.toggle',
          ),
        );
        expect(explanations, 1);
        expect(toggles, 0);
      } finally {
        semantics.dispose();
      }
    },
  );

  testWidgets(
    'controller.background-card.on.requests-close-without-local-mutation',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        var clicks = 0;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: ControllerBackgroundControlCard(
                  model: BackgroundControlCardViewModel(
                    cardId: 'one',
                    viewState: BackgroundControlCardViewState.on,
                    statusText: '悬浮控制已开启',
                  ),
                  onHelpTap: () {},
                  onSwitchTap: () => clicks++,
                  onUnavailableTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.tap(
          find.bySemanticsIdentifier(
            'controller.background-control.one.toggle',
          ),
        );
        expect(clicks, 1);
        expect(find.text('悬浮控制已开启'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    },
  );
}
