import 'package:dio/dio.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../../core/network/interceptors/auth_interceptor.dart';
import '../../../core/session/account_security_operation_scope.dart';
import '../../../core/storage/token_storage.dart';
import '../domain/models/auth_exception.dart';
import '../domain/models/user.dart';
import '../domain/models/verification_result.dart';
import '../domain/models/verification_status.dart';
import '../domain/repositories/auth_repository.dart';

class AuthRepositoryImpl implements AuthRepository {
  final ApiClient _apiClient;
  final TokenStorage _tokenStorage;

  AuthRepositoryImpl(this._apiClient, this._tokenStorage);

  @override
  Future<User> loginWithCode({
    required String phone,
    required String code,
  }) async {
    final json = await _postWithBody(ApiEndpoints.loginByCode, {
      'mobile': phone,
      'code': code,
    });
    final user = _parseUserResponse(json);
    if (user.token != null) {
      await _tokenStorage.saveToken(user.token!);
    }
    await _persistCurrentUserId(user.id);
    return user;
  }

  @override
  Future<User> loginWithPassword({
    required String phone,
    required String password,
  }) async {
    final json = await _postWithBody(ApiEndpoints.loginByPassword, {
      'mobile': phone,
      'password': password,
    });
    final user = _parseUserResponse(json);
    if (user.token != null) {
      await _tokenStorage.saveToken(user.token!);
    }
    await _persistCurrentUserId(user.id);
    return user;
  }

  @override
  Future<User> register({
    required String phone,
    required String code,
    String? password,
  }) async {
    final json = await _postWithBody(ApiEndpoints.register, {
      'mobile': phone,
      'code': code,
      if (password != null) 'password': password,
      if (password != null) 'veryPassword': password,
    });
    AppLogger().info(
      '[Auth] register response: code=${json['code']}, '
      'dataKeys=${(json['data'] as Map?)?.keys.toList()}, '
      'message=${json['message']}',
    );
    final user = _parseUserResponse(
      json,
    ).copyWith(needsPasswordSetup: password == null);
    AppLogger().info(
      '[Auth] register parsed user: id=${user.id}, '
      'hasToken=${user.token != null}, '
      'phone=${user.phone}, nickname=${user.nickname}',
    );
    if (user.token == null || user.token!.isEmpty) {
      AppLogger().error('[Auth] register: server returned no token!');
      throw const AuthException(
        code: AuthErrorCode.unknown,
        message: '注册异常：服务器未返回认证令牌',
      );
    }
    if (user.id.trim().isEmpty) {
      AppLogger().error('[Auth] register: server returned no user ID!');
      throw const AuthException(
        code: AuthErrorCode.unknown,
        message: '注册异常：服务器未返回用户ID',
      );
    }
    await _tokenStorage.saveToken(user.token!);
    await _persistCurrentUserId(user.id);
    return user;
  }

  @override
  Future<void> setupPassword({
    required String password,
    required CapturedAuthRequest request,
  }) async {
    await _postWithBody(ApiEndpoints.setupPassword, {
      'password': password,
    }, options: request.takeOptions());
  }

  @override
  Future<void> sendVerificationCode(
    String phone, {
    bool isRegister = false,
  }) async {
    final endpoint =
        isRegister ? ApiEndpoints.sendRegisterCode : ApiEndpoints.sendLoginCode;
    await _postWithBody(endpoint, {'mobile': phone});
  }

  @override
  Future<VerificationResult> verifyIdentity({
    required String name,
    required String idNumber,
    required CapturedAuthRequest request,
  }) async {
    // 服务端 @RequestBody —— 必须走 JSON body，不能用 queryParameters。
    // 另外：服务端所有非 200 结果都是 Result.error(code, ...)，
    // 带业务 code（1000/1004/1005/1007/1008…），不能走 _postWithBody
    // 否则会被统一当异常吞掉。
    Map<String, dynamic> json;
    try {
      json = await _apiClient.post(
        ApiEndpoints.realNameVerify,
        data: {
          'residentIdCard': idNumber,
          'residentIdCardName': name,
          // auditCheck/modify 服务端用于区分补充认证场景，默认不传即可
        },
        options: ApiClient.withClientRiskMetadata(request.takeOptions()),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError) {
        throw const AuthException(
          code: AuthErrorCode.networkError,
          message: '网络连接失败',
        );
      }
      final data = e.response?.data;
      if (data is Map<String, dynamic>) {
        json = data;
      } else {
        throw AuthException(
          code: AuthErrorCode.unknown,
          message: e.message ?? '请求失败',
        );
      }
    }

    final code = json['code'] as int?;
    final data = json['data'];
    final message = json['message'] as String?;

    AppLogger().info(
      '[Auth] verifyIdentity response: code=$code, '
      'dataType=${data.runtimeType}, message=$message',
    );

    // 200：成年 + 身份一致（data 为完整 response 对象）
    if (code == 200) {
      if (data is Map<String, dynamic>) {
        final isAdult = data['isAdult'] as bool? ?? true;
        return VerificationResult(
          status:
              isAdult
                  ? VerificationStatus.verified
                  : VerificationStatus.underage,
          message: data['message'] as String? ?? message,
        );
      }
      return VerificationResult(
        status: VerificationStatus.verified,
        message: message ?? '认证成功',
      );
    }

    // 服务端业务码映射（与 UserAccountService#realNameVerify 完全对齐）
    return switch (code) {
      // 已认证成年（重复调用）
      1000 => const VerificationResult(
        status: VerificationStatus.verified,
        message: '您实名验证已成功',
      ),
      // 身份证/姓名格式错误
      1002 || 1003 || 1006 => VerificationResult(
        status: VerificationStatus.failed,
        message: message ?? '身份证或姓名格式不正确',
      ),
      // 身份信息不一致
      1004 => VerificationResult(
        status: VerificationStatus.failed,
        message: message ?? '身份信息与身份证不一致',
      ),
      // 身份一致但未成年
      1005 => const VerificationResult(
        status: VerificationStatus.underage,
        message: '实名认证未满18周岁',
      ),
      // 之前未成年，重验仍未成年
      1007 => const VerificationResult(
        status: VerificationStatus.underage,
        message: '您仍然未成年',
      ),
      // 之前未成年，重验已成年（服务端已更新为已认证）
      1008 => const VerificationResult(
        status: VerificationStatus.verified,
        message: '实名验证更新成功',
      ),
      _ => VerificationResult(
        status: VerificationStatus.failed,
        message: message ?? '认证失败',
      ),
    };
  }

  @override
  Future<void> logout({TokenClearTarget? credentials}) async {
    try {
      await _apiClient.get(
        ApiEndpoints.logout,
        queryParameters:
            credentials != null ? {'userId': credentials.userId} : null,
        options:
            credentials == null
                ? null
                : AuthInterceptor.withCapturedCredentials(credentials),
      );
    } catch (_) {
      // Server logout is best effort. Local cleanup is handled by AuthNotifier
      // with compare-and-clear, so this delayed request cannot clear new creds.
    }
  }

  @override
  Future<User?> getCurrentUser() async {
    final token = await _tokenStorage.getToken();
    if (token == null) return null;

    try {
      final json = await _apiClient.get(ApiEndpoints.getCurrentUserInfo);
      final code = json['code'] as int?;
      if (code == 200 && json['data'] != null) {
        final data = json['data'] as Map<String, dynamic>;
        final residentStatus = _normalizeResidentStatus(
          _readField(data, const ['residentStatus']),
        );
        final user = User(
          id: _extractUserId(data),
          phone: (_readField(data, const ['mobile', 'phone']) as String?) ?? '',
          omaoId: _readField(data, const ['omaoId']) as String?,
          nickname: _extractNickname(data),
          token: token,
          verificationStatus: switch (residentStatus) {
            '1' => VerificationStatus.verified,
            '2' => VerificationStatus.underage,
            _ => VerificationStatus.unverified,
          },
          isVerified: residentStatus == '1',
        );
        await _persistCurrentUserId(user.id);
        return user;
      }
    } catch (e) {
      AppLogger().warning('getCurrentUser failed: $e');
      // Credential cleanup belongs to AuthNotifier's scoped termination path.
      // This repository call may be the delayed result of an old session and
      // must never delete whichever token happens to be current now.
      if (e is DioException && e.response?.statusCode == 401) {
        return null;
      }
    }

    // Fallback: return minimal user from token
    return User(
      id: (await _tokenStorage.getCurrentUserId()) ?? '',
      phone: '',
      token: token,
    );
  }

  @override
  Future<void> saveToken(String token) => _tokenStorage.saveToken(token);

  @override
  Future<void> clearToken() => _tokenStorage.clearToken();

  @override
  Future<String?> getToken() => _tokenStorage.getToken();

  // ── Helpers ──

  Future<Map<String, dynamic>> _postWithBody(
    String path,
    Map<String, dynamic> body, {
    Options? options,
  }) async {
    try {
      final json = await _apiClient.post(
        path,
        data: body,
        options: ApiClient.withClientRiskMetadata(options),
      );
      final code = json['code'] as int?;

      if (code == 200 || code == 0) return json;

      // Map server error codes to AuthException
      throw AuthException.fromServerError({
        'code': _mapServerCode(code),
        'message': json['message'] as String? ?? '请求失败',
        'error_count': json['errorCount'],
        'retry_after': json['retryAfter'],
      });
    } on AuthException {
      rethrow;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError) {
        throw const AuthException(
          code: AuthErrorCode.networkError,
          message: '网络连接失败',
        );
      }
      final data = e.response?.data;
      if (data is Map<String, dynamic>) {
        throw AuthException.fromServerError({
          'code': _mapServerCode(data['code'] as int?),
          'message': data['message'] as String? ?? '请求失败',
        });
      }
      throw AuthException(
        code: AuthErrorCode.unknown,
        message: e.message ?? '请求失败',
      );
    }
  }

  String? _mapServerCode(int? code) {
    return switch (code) {
      1001 => 'ACCOUNT_NOT_REGISTERED',
      1002 => 'INVALID_PHONE',
      1003 => 'INVALID_CODE',
      1004 => 'INVALID_PASSWORD',
      1005 => 'ACCOUNT_ALREADY_REGISTERED',
      1006 => 'INVALID_PHONE',
      1008 => 'ACCOUNT_LOCKED',
      1009 => 'TOO_MANY_REQUESTS',
      1010 => 'PASSWORD_MISMATCH',
      1011 => 'NEEDS_PASSWORD_SETUP',
      _ => null,
    };
  }

  User _parseUserResponse(Map<String, dynamic> json) {
    final data = json['data'] as Map<String, dynamic>? ?? {};
    final token =
        _readField(data, const [
              'token',
              'accessToken',
              'tokenValue',
              'satoken',
            ])
            as String?;
    final residentStatus = _normalizeResidentStatus(
      _readField(data, const ['residentStatus']),
    );

    return User(
      id: _extractUserId(data),
      phone: (_readField(data, const ['mobile', 'phone']) as String?) ?? '',
      omaoId: _readField(data, const ['omaoId']) as String?,
      nickname: _extractNickname(data),
      token: token,
      needsPasswordSetup: data['needsPasswordSetup'] as bool? ?? false,
      verificationStatus: switch (residentStatus) {
        '1' => VerificationStatus.verified,
        '2' => VerificationStatus.underage,
        _ => VerificationStatus.unverified,
      },
      isVerified: residentStatus == '1',
    );
  }

  String _normalizeResidentStatus(Object? value) {
    final normalized = '${value ?? '0'}'.trim();
    if (normalized.isEmpty || normalized == 'null') {
      return '0';
    }
    return normalized;
  }

  Future<void> _persistCurrentUserId(String userId) async {
    if (userId.trim().isEmpty) return;
    await _tokenStorage.saveCurrentUserId(userId);
  }

  String _extractUserId(Map<String, dynamic> data) {
    final id = _readField(data, const ['id']);
    final userId = _readField(data, const ['userId']);
    final loginId = _readField(data, const ['loginId']);
    AppLogger().info(
      '[Auth] _extractUserId: id=$id, userId=$userId, loginId=$loginId',
    );
    // userId 是真正的用户标识，id 可能是会话/记录 id
    final raw = userId ?? loginId ?? id;
    if (raw == null) return '';
    return '$raw'.trim();
  }

  String? _normalizeOptionalString(Object? value) {
    final normalized = '$value'.trim();
    if (value == null || normalized.isEmpty || normalized == 'null') {
      return null;
    }
    return normalized;
  }

  String? _extractNickname(Map<String, dynamic> data) {
    return _normalizeOptionalString(
      _readField(data, const [
        'userName',
        'username',
        'nickName',
        'nickname',
        'name',
      ]),
    );
  }

  Object? _readField(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final direct = data[key];
      if (direct != null) {
        return direct;
      }
    }

    for (final nestedKey in const [
      'userInfo',
      'userAccount',
      'account',
      'profile',
    ]) {
      final nested = data[nestedKey];
      if (nested is! Map) {
        continue;
      }

      final nestedMap = Map<String, dynamic>.from(nested);
      for (final key in keys) {
        final value = nestedMap[key];
        if (value != null) {
          return value;
        }
      }
    }

    return null;
  }
}
