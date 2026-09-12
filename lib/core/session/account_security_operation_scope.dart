import 'package:dio/dio.dart';

import '../network/interceptors/auth_interceptor.dart';
import '../storage/token_storage.dart';
import '../storage/user_storage_service.dart';
import 'session_lifecycle.dart';

/// The kind of sensitive account operation protected by a session scope.
///
/// Keeping this explicit makes security-sensitive call sites auditable and
/// prevents them from silently falling back to the ambient, current token.
enum AccountSecurityOperationType {
  accountDeactivation,
  passwordChange,
  deviceUnbind,
  identityUpdate,
}

/// An opaque request capability produced only by an
/// [AccountSecurityOperationScope].
///
/// Security repositories accept this type rather than a nullable generic
/// [Options], so callers cannot accidentally fall back to ambient credentials.
class CapturedAuthRequest {
  CapturedAuthRequest._(this._scope, this._options);

  final AccountSecurityOperationScope _scope;
  final Options _options;
  var _wasTaken = false;

  /// Returns frozen request options exactly once, immediately before network
  /// dispatch.
  ///
  /// A normal security operation must still belong to its originating active
  /// session at this point. Account deactivation is the sole exception: its
  /// transaction deliberately closes local output first while retaining its
  /// frozen credentials under the auth-transition lock.
  Options takeOptions() {
    if (_wasTaken) {
      throw StateError('Captured auth request options have already been used');
    }
    _wasTaken = true;
    if (!_scope.allowsTerminatedRequestDispatch) {
      _scope.throwIfInvalid();
    }
    return _options;
  }
}

/// Immutable capability for a sensitive account operation.
///
/// The scope is captured before the operation crosses an asynchronous
/// boundary. Requests must be built with [capturedRequest], and callers must
/// call [throwIfInvalid] after every await before changing local/UI state.
/// A scope never becomes valid again: a re-login of the same user has a new
/// [SessionLease] generation.
class AccountSecurityOperationScope {
  const AccountSecurityOperationScope({
    required this.type,
    required this.lease,
    required this.credentials,
    this.storageTarget,
    this.allowsTerminatedRequestDispatch = false,
  });

  final AccountSecurityOperationType type;
  final SessionLease lease;
  final TokenClearTarget credentials;

  /// Captured only for operations that also need scoped local cleanup.
  final UserStorageClearTarget? storageTarget;

  /// Account deactivation closes local output before it contacts the server.
  /// Only that transaction may dispatch with an already-revoked lease; its
  /// credentials remain frozen and its auth-transition lock remains held.
  final bool allowsTerminatedRequestDispatch;

  bool get isCurrent => lease.isCurrent;

  void throwIfInvalid() => lease.throwIfInvalid();

  /// Builds a request capability that forces this request to use frozen
  /// credentials.
  ///
  /// The returned capability validates the lease when the repository takes
  /// its options immediately before dispatch, so it cannot be cached across
  /// an async boundary and later reused.
  CapturedAuthRequest capturedRequest({Options? base}) {
    return CapturedAuthRequest._(
      this,
      AuthInterceptor.withCapturedCredentials(credentials, base: base),
    );
  }
}
