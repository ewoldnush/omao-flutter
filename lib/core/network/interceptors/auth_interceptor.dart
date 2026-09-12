import 'package:dio/dio.dart';

import '../../storage/token_storage.dart';

class AuthInterceptor extends Interceptor {
  static const _sessionGenerationKey = 'authSessionGeneration';

  /// A request-scoped credential frozen by the session exit path.
  ///
  /// This must take precedence over storage: a delayed logout for A must not
  /// be silently rewritten with B's token after B logs in.
  static const capturedCredentialsExtraKey = 'capturedAuthCredentials';

  /// Marks a public credential-recovery request that must never inherit an
  /// already logged-in account's token.
  static const unauthenticatedRequestExtraKey = 'unauthenticatedRequest';

  static Options withoutCredentials({Options? base}) {
    final headers = Map<String, dynamic>.from(base?.headers ?? const {});
    headers.removeWhere((name, _) {
      final normalizedName = name.toLowerCase();
      return normalizedName == 'satoken' || normalizedName == 'cookie';
    });
    return (base ?? Options()).copyWith(
      headers: headers,
      extra: {...?base?.extra, unauthenticatedRequestExtraKey: true},
    );
  }

  final TokenStorage _tokenStorage;
  final int? Function()? currentSessionGeneration;
  final void Function(int sessionGeneration)? onForceLogout;

  /// Generation already handled by a 401/1020 response. This must not be a
  /// permanent boolean: a newly logged-in account is a different session.
  int? _logoutTriggeredGeneration;

  AuthInterceptor(
    this._tokenStorage, {
    this.currentSessionGeneration,
    this.onForceLogout,
  });

  /// Attaches credentials captured from a specific account session.
  ///
  /// Security-sensitive requests must use this instead of depending on the
  /// interceptor's later read of the ambient token.  The extra marker also
  /// ensures [onRequest] cannot replace these headers after another account
  /// logs in.
  static Options withCapturedCredentials(
    TokenClearTarget credentials, {
    Options? base,
  }) {
    return (base ?? Options()).copyWith(
      headers: {
        ...?base?.headers,
        'satoken': credentials.token,
        'Cookie': 'satoken=${credentials.token}',
      },
      extra: {...?base?.extra, capturedCredentialsExtraKey: credentials},
    );
  }

  /// Clears the per-session 401 de-duplication marker after a new login.
  void beginSession(int generation) {
    if (_logoutTriggeredGeneration != generation) {
      _logoutTriggeredGeneration = null;
    }
  }

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final sessionGeneration = currentSessionGeneration?.call();
    if (sessionGeneration != null) {
      options.extra[_sessionGenerationKey] = sessionGeneration;
    }
    if (options.extra[unauthenticatedRequestExtraKey] == true) {
      handler.next(options);
      return;
    }
    final capturedCredentials = options.extra[capturedCredentialsExtraKey];
    if (capturedCredentials is TokenClearTarget) {
      options.headers['satoken'] = capturedCredentials.token;
      options.headers['Cookie'] = 'satoken=${capturedCredentials.token}';
      handler.next(options);
      return;
    }
    final token = await _tokenStorage.getToken();
    if (token != null) {
      options.headers['satoken'] = token;
      options.headers['Cookie'] = 'satoken=$token';
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    if (_isAuthRelatedRequest(response.requestOptions)) {
      handler.next(response);
      return;
    }
    // Check for server-side forced logout in response body.
    // The server may return HTTP 200 but with a business code indicating
    // the session was invalidated (e.g. logged in on another device).
    final data = response.data;
    if (data is Map<String, dynamic>) {
      final code = data['code'];
      if (code == 401 || code == 1020) {
        _triggerForceLogout(response.requestOptions);
      }
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.response?.statusCode == 401 &&
        !_isAuthRelatedRequest(err.requestOptions)) {
      _triggerForceLogout(err.requestOptions);
    }
    handler.next(err);
  }

  /// Returns true if the request is a login/logout/register call that should
  /// not trigger a force-logout. This prevents loops where logout/deactivate
  /// calls or pre-deactivation checks cause the interceptor to force a
  /// second logout.
  ///
  /// Note: `/auth/getCurrentUserInfo` is intentionally NOT excluded so that
  /// session heartbeat checks can detect being kicked off by another device.
  bool _isAuthRelatedRequest(RequestOptions options) {
    final path = options.path;
    if (!path.contains('/auth/')) return false;
    // Allow force-logout for user-info checks (heartbeat)
    if (path.contains('getCurrentUserInfo')) return false;
    return true;
  }

  void _triggerForceLogout(RequestOptions requestOptions) {
    final requestGeneration = requestOptions.extra[_sessionGenerationKey];
    if (requestGeneration is! int ||
        currentSessionGeneration?.call() != requestGeneration) {
      return;
    }
    if (_logoutTriggeredGeneration == requestGeneration) return;

    _logoutTriggeredGeneration = requestGeneration;
    // Credential cleanup is owned by AuthNotifier's serialized session-exit
    // sequence. Clearing it here asynchronously could erase a token saved by
    // a new login while the old 401 is still being handled.
    onForceLogout?.call(requestGeneration);
  }
}
