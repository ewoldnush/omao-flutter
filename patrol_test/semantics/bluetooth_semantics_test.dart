import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/bluetooth/ble_connection_manager.dart';
import 'package:omao_app/core/platform/unity_surface_visibility.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/patrol_extensions.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/runtime/patrol_test_context.dart';
import '../support/semantics_ids.dart';

/// 全局蓝牙断连提示。
///
/// 真实 App 在 [BluetoothDisconnectNoticeListener] 中监听 BLE manager，并挂在根
/// Navigator overlay 上；因此不依赖控制器页是否已打开。本用例在两个 Flutter 页面
/// 触发同一底层断连事件，另行验证 Unity 取得前台时会抑制 Flutter 横幅。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  patrolTest(
    'bluetooth.basic.01: disconnect notice appears on flutter surfaces',
    ($) async {
      final controller = PatrolOverrides.controllerOffline(connected: true);
      final context = await PatrolTestContext.startHome(
        $,
        caseId: 'bluetooth.basic.01',
        overrides: controller.overrides,
      );
      final container = context.container;

      // 根 overlay 已挂载且 listener 的初始状态为 ready。
      await $.waitForSemanticsId(SemanticsIds.tabHome);
      await $.tester.pump();

      controller.ble.emitConnectionState(BleConnectionState.disconnected);
      await $.waitUntilVisible(find.text('蓝牙已断开'));
      expect(find.text('蓝牙已断开'), findsOneWidget);

      // 同一个根 listener 不应只在首页有效：切换到另一张 Flutter 页面后，重新
      // 模拟一次连接再突然断开，仍应在应用根 overlay 提示。
      await _waitForDisconnectNoticeToDismiss($);
      await $.tapById(SemanticsIds.tabMessage);
      await $.waitForSemanticsId(SemanticsIds.messageMarkAllRead);
      controller.ble.emitConnectionState(BleConnectionState.ready);
      controller.ble.emitConnectionState(BleConnectionState.disconnected);
      await $.waitUntilVisible(find.text('蓝牙已断开'));
      expect(find.text('蓝牙已断开'), findsOneWidget);

      // Unity 前台由 Unity 自己反馈。Flutter surface 标记为可见时，不能再插入一个
      // 用户看不到的 Flutter overlay。
      await _waitForDisconnectNoticeToDismiss($);
      container.read(unitySurfaceVisibleProvider.notifier).state = true;
      controller.ble.emitConnectionState(BleConnectionState.ready);
      controller.ble.emitConnectionState(BleConnectionState.disconnected);
      await $.tester.pump(const Duration(milliseconds: 500));
      expect(find.text('蓝牙已断开'), findsNothing);
    },
    skip: skipUnlessHome,
  );
}

Future<void> _waitForDisconnectNoticeToDismiss(
  PatrolIntegrationTester $,
) async {
  // TopBannerToast 的默认展示 1.6s，退场动画 0.3s；这里等待完整生命周期，
  // 防止前一次横幅还在时被下一次事件替换，导致“第二页也弹出”的断言失真。
  await $.tester.pump(const Duration(seconds: 2));
  expect(find.text('蓝牙已断开'), findsNothing);
}
