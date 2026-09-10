import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/auth/application/providers/auth_providers.dart';
import '../logging/app_logger.dart';
import '../session/session_lifecycle.dart';
import '../session/session_task_registry.dart';
import 'api_client.dart';
import 'api_endpoints.dart';

part 'session_heartbeat.g.dart';

/// 心跳检查间隔。生产环境固定 30 秒；测试可 override 为短间隔。
final sessionHeartbeatIntervalProvider = Provider<Duration>(
  (_) => const Duration(seconds: 30),
);

/// Periodically checks session validity by calling a lightweight API.
/// When the server returns 401 (e.g. user logged in on another device),
/// the [AuthInterceptor] triggers [forceLogout] automatically.
@Riverpod(keepAlive: true)
class SessionHeartbeat extends _$SessionHeartbeat {
  Timer? _timer;
  StreamSubscription<SessionSnapshot>? _lifecycleSubscription;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final lifecycle = ref.watch(sessionLifecycleProvider);
    final isLoggedIn = authState.valueOrNull != null && lifecycle.isActive;
    final interval = ref.watch(sessionHeartbeatIntervalProvider);

    _timer?.cancel();
    _timer = null;

    if (isLoggedIn) {
      _timer = Timer.periodic(interval, (_) => _check());
    }

    _lifecycleSubscription ??= lifecycle.changes.listen((snapshot) {
      if (!snapshot.isActive) {
        // SessionLifecycle is a mutable provider value, so ref.watch alone
        // does not rebuild this notifier when termination starts.
        _timer?.cancel();
        _timer = null;
      }
    });

    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
      _lifecycleSubscription?.cancel();
      _lifecycleSubscription = null;
    });
  }

  Future<void> _check() async {
    final lifecycle = ref.read(sessionLifecycleProvider);
    final lease = lifecycle.activeLease;
    if (lease == null) return;
    final registration = ref
        .read(sessionTaskRegistryProvider)
        .register(lease, label: 'session-heartbeat');
    try {
      await ref.read(apiClientProvider).get(ApiEndpoints.getCurrentUserInfo);
      if (!lease.isCurrent) return;
    } catch (e) {
      // 401 is handled by AuthInterceptor → forceLogout.
      // Other errors (network, timeout) are harmless — just skip.
      AppLogger().debug('[Heartbeat] session check failed: $e');
    } finally {
      registration.complete();
    }
  }
}
