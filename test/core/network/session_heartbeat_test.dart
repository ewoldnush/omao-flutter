import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/core/network/session_heartbeat.dart';
import 'package:omao_app/core/session/session_lifecycle.dart';
import 'package:omao_app/features/auth/application/providers/auth_providers.dart';
import 'package:omao_app/features/auth/domain/models/user.dart';
import 'package:riverpod/riverpod.dart';

import '../../support/test_resources.dart';

void main() {
  group('core.network.session-heartbeat', () {
    test('login.starts-and-logout-cancels-timer', () async {
      final apiClient = _RecordingApiClient();
      final resources = TestResources();
      final container = _container(resources, apiClient);
      addTearDown(resources.dispose);
      _startHeartbeat(container);
      final auth =
          container.read(authNotifierProvider.notifier) as _TestAuthNotifier;

      auth.setUser(_user);
      await _waitFor(() => apiClient.callCount >= 1);
      expect(apiClient.callCount, greaterThanOrEqualTo(1));

      auth.setUser(null);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final callCountAfterLogout = apiClient.callCount;
      await Future<void>.delayed(const Duration(milliseconds: 35));

      expect(apiClient.callCount, callCountAfterLogout);
    });

    test('network-failure.keeps-authenticated-state', () async {
      final apiClient = _RecordingApiClient(shouldThrow: true);
      final resources = TestResources();
      final container = _container(resources, apiClient);
      addTearDown(resources.dispose);
      _startHeartbeat(container);
      final auth =
          container.read(authNotifierProvider.notifier) as _TestAuthNotifier;

      auth.setUser(_user);
      await _waitFor(() => apiClient.callCount >= 1);

      expect(container.read(authNotifierProvider).valueOrNull, _user);
    });

    test(
      'lifecycle-termination.cancels-timer-before-auth-state-changes',
      () async {
        final apiClient = _RecordingApiClient();
        final resources = TestResources();
        final container = _container(resources, apiClient);
        addTearDown(resources.dispose);
        _startHeartbeat(container);
        final auth =
            container.read(authNotifierProvider.notifier) as _TestAuthNotifier;

        auth.setUser(_user);
        await _waitFor(() => apiClient.callCount >= 1);
        container
            .read(sessionLifecycleProvider)
            .beginTermination(SessionTerminationReason.userLogout);
        final callCountAtTermination = apiClient.callCount;

        await Future<void>.delayed(const Duration(milliseconds: 35));

        expect(container.read(authNotifierProvider).valueOrNull, _user);
        expect(apiClient.callCount, callCountAtTermination);
      },
    );
  });
}

ProviderContainer _container(
  TestResources resources,
  _RecordingApiClient apiClient,
) {
  return resources.providerContainer(
    overrides: [
      apiClientProvider.overrideWithValue(apiClient),
      authNotifierProvider.overrideWith(_TestAuthNotifier.new),
      sessionHeartbeatIntervalProvider.overrideWithValue(
        const Duration(milliseconds: 10),
      ),
    ],
  );
}

void _startHeartbeat(ProviderContainer container) {
  container.read(sessionLifecycleProvider).beginSession(_user.id);
  container.listen<void>(sessionHeartbeatProvider, (_, __) {});
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等待心跳请求超时');
}

const _user = User(id: '7', phone: '13800138000');

class _TestAuthNotifier extends AuthNotifier {
  @override
  AsyncValue<User?> build() => const AsyncData(null);

  void setUser(User? user) {
    state = AsyncData(user);
  }
}

class _RecordingApiClient extends ApiClient {
  _RecordingApiClient({this.shouldThrow = false}) : super(Dio());

  final bool shouldThrow;
  var callCount = 0;

  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    callCount++;
    if (shouldThrow) throw StateError('network unavailable');
    return const {'code': 200};
  }
}
