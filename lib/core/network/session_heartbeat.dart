import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/auth/application/providers/auth_providers.dart';
import '../logging/app_logger.dart';
import 'api_client.dart';
import 'api_endpoints.dart';

part 'session_heartbeat.g.dart';

/// Periodically checks session validity by calling a lightweight API.
/// When the server returns 401 (e.g. user logged in on another device),
/// the [AuthInterceptor] triggers [forceLogout] automatically.
@Riverpod(keepAlive: true)
class SessionHeartbeat extends _$SessionHeartbeat {
  static const _interval = Duration(seconds: 30);

  Timer? _timer;

  @override
  void build() {
    final authState = ref.watch(authNotifierProvider);
    final isLoggedIn = authState.valueOrNull != null;

    _timer?.cancel();
    _timer = null;

    if (isLoggedIn) {
      _timer = Timer.periodic(_interval, (_) => _check());
    }

    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
    });
  }

  Future<void> _check() async {
    try {
      await ref.read(apiClientProvider).get(
        ApiEndpoints.getCurrentUserInfo,
      );
    } catch (e) {
      // 401 is handled by AuthInterceptor → forceLogout.
      // Other errors (network, timeout) are harmless — just skip.
      AppLogger().debug('[Heartbeat] session check failed: $e');
    }
  }
}
