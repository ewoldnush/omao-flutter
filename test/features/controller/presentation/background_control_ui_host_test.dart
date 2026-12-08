import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/controller/application/models/background_control_models.dart';
import 'package:omao_app/features/controller/application/providers/background_control_coordinator_provider.dart';
import 'package:omao_app/features/controller/presentation/widgets/background_control_ui_host.dart';

class _Owner extends BackgroundControlCoordinatorOwner {
  final controller = StreamController<BackgroundControlUiEvent>.broadcast(
    sync: true,
  );
  (int, int)? token = (1, 1);
  int confirms = 0;
  int closes = 0;
  int retries = 0;
  bool retryFails = false;

  @override
  BackgroundDeviceControlUiState build() {
    ref.onDispose(controller.close);
    return const BackgroundDeviceControlUiState();
  }

  @override
  Stream<BackgroundControlUiEvent> get events => controller.stream;
  @override
  (int, int)? get permissionToken => token;
  void setPhase(BackgroundControlPhase value) =>
      state = BackgroundDeviceControlUiState(phase: value);
  @override
  Future<void> confirmPermission() async {
    confirms++;
  }

  @override
  Future<void> close() async {
    closes++;
    setPhase(BackgroundControlPhase.off);
  }

  @override
  Future<void> permissionHostDestroyed((int, int)? token) async {}
  @override
  Future<void> retryCleanup() async {
    retries++;
    if (retryFails) {
      setPhase(BackgroundControlPhase.closing);
      setPhase(BackgroundControlPhase.cleanupFailed);
    }
  }

  @override
  void showCleanupRecovery() =>
      controller.add(const BackgroundControlUiEvent.recovery());
  @override
  bool takeCleanupPrompt() => true;
}

void main() {
  testWidgets(
    'controller.background-host.permission.cancellation-removes-only-owned-route',
    (tester) async {
      final owner = _Owner();
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backgroundControlCoordinatorProvider.overrideWith(() => owner),
          ],
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(
              navigatorKey: key,
              home: const Scaffold(body: Text('主页')),
            ),
          ),
        ),
      );
      owner.setPhase(BackgroundControlPhase.awaitingPermissionConfirmation);
      await tester.pumpAndSettle();
      expect(find.text('开启悬浮框权限'), findsWidgets);
      unawaited(
        key.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('其他页面')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      owner.token = null;
      owner.setPhase(BackgroundControlPhase.off);
      await tester.pumpAndSettle();
      expect(find.text('开启悬浮框权限'), findsNothing);
      expect(find.text('其他页面'), findsOneWidget);
      key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('主页'), findsOneWidget);
      expect(owner.confirms, 0);
      expect(owner.closes, 0);
    },
  );

  testWidgets(
    'controller.background-host.cleanup.dismiss-and-reopen-offers-retry',
    (tester) async {
      final owner = _Owner();
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backgroundControlCoordinatorProvider.overrideWith(() => owner),
          ],
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(
              navigatorKey: key,
              home: const Scaffold(body: Text('主页')),
            ),
          ),
        ),
      );
      owner.setPhase(BackgroundControlPhase.cleanupFailed);
      await tester.pumpAndSettle();
      expect(find.text('悬浮窗清理失败'), findsOneWidget);
      await tester.tap(find.text('暂不处理'));
      await tester.pumpAndSettle();
      expect(find.text('悬浮窗清理失败'), findsNothing);
      owner.showCleanupRecovery();
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试清理'));
      await tester.pumpAndSettle();
      expect(owner.retries, 1);
    },
  );

  testWidgets(
    'controller.background-host.cleanup.failed-retry-reopens-recovery',
    (tester) async {
      final owner = _Owner()..retryFails = true;
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            backgroundControlCoordinatorProvider.overrideWith(() => owner),
          ],
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(
              navigatorKey: key,
              home: const Scaffold(body: Text('主页')),
            ),
          ),
        ),
      );
      owner.setPhase(BackgroundControlPhase.cleanupFailed);
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试清理'));
      await tester.pumpAndSettle();
      expect(owner.retries, 1);
      expect(find.text('悬浮窗清理失败'), findsOneWidget);
    },
  );

  testWidgets(
    'controller.background-host.feedback.reports-only-current-session',
    (tester) async {
      final owner = _Owner();
      final key = GlobalKey<NavigatorState>();
      final container = ProviderContainer(
        overrides: [
          backgroundControlCoordinatorProvider.overrideWith(() => owner),
        ],
      );
      addTearDown(container.dispose);
      final lifecycle = container.read(sessionLifecycleProvider);
      lifecycle.beginSession('user');
      final generation = lifecycle.generation;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: BackgroundControlUiHost(
            navigatorKey: key,
            child: MaterialApp(
              navigatorKey: key,
              home: const Scaffold(body: Text('主页')),
            ),
          ),
        ),
      );
      owner.controller.add(
        BackgroundControlUiEvent.failure(
          BackgroundControlFailure.synchronization,
          generation,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('同步失败，请重新开启悬浮控制'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      lifecycle.beginTermination(SessionTerminationReason.userLogout);
      owner.controller.add(
        BackgroundControlUiEvent.failure(
          BackgroundControlFailure.synchronization,
          generation,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('同步失败，请重新开启悬浮控制'), findsNothing);
    },
  );
}
