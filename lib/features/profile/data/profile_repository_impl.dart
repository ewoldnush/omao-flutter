import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../../../core/error/omao_exception.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../../core/session/account_security_operation_scope.dart';
import '../../../core/storage/token_storage.dart';
import '../domain/models/profile_exception.dart';
import '../domain/models/app_version.dart';
import '../domain/models/cancellation_session.dart';
import '../domain/models/profile.dart';
import '../domain/models/update_check_failure.dart';
import '../domain/models/update_check_result.dart';
import '../domain/repositories/profile_repository.dart';

class ProfileRepositoryImpl implements ProfileRepository {
  final ApiClient _apiClient;
  final TokenStorage _tokenStorage;
  final String _avatarDirectory;

  ProfileRepositoryImpl(this._apiClient, {required String avatarDirectory})
    : _tokenStorage = TokenStorage(),
      _avatarDirectory = avatarDirectory;

  @override
  Future<Profile> getProfile() async {
    Profile profile = _emptyProfile();
    try {
      final json = await _apiClient.get(ApiEndpoints.getCurrentUserInfo);
      final code = json['code'] as int?;
      final data = json['data'] as Map<String, dynamic>?;

      if (code == 200 && data != null) {
        final residentStatus =
            '${_readField(data, const ['residentStatus']) ?? '0'}';
        final phone =
            (_readField(data, const ['mobile', 'phone']) as String?) ?? '';
        final userId = _extractUserId(data);
        final nickname = _extractNickname(data);
        final avatarUrl = _extractAvatarUrl(data);
        profile = Profile(
          userId: userId,
          nickname: nickname,
          avatarUrl: avatarUrl,
          phone: _maskPhone(phone),
          isVerified: residentStatus == '1',
          avatarPreset: 'flower',
        );
        await _persistCurrentUserId(userId);
      }
    } catch (_) {}

    final cachedUserId = await _resolveCurrentUserId();
    final effectiveUserId =
        profile.userId.trim().isNotEmpty ? profile.userId.trim() : cachedUserId;
    if (effectiveUserId.isNotEmpty && profile.userId != effectiveUserId) {
      profile = profile.copyWith(userId: effectiveUserId);
    }

    // 读取用户目录下的本地头像
    final localAvatar = await _findLocalAvatar();
    if (localAvatar != null && await File(localAvatar).exists()) {
      profile = profile.copyWith(avatarUrl: localAvatar);
    }

    return profile;
  }

  @override
  Future<void> updateProfile(Profile profile) async {
    final nickname = profile.nickname?.trim();
    if (nickname != null && nickname.isNotEmpty) {
      await updateNickname(nickname);
    }
    final avatarUrl = profile.avatarUrl?.trim();
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      await updateAvatar(avatarUrl);
    }
  }

  @override
  Future<void> updateNickname(String nickname) async {
    final value = nickname.trim();
    if (value.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyNickname,
        message: '',
      );
    }

    final json = await _apiClient.put(
      ApiEndpoints.updateNickname,
      queryParameters: {'userName': value},
    );
    ensureApiSuccess(json, fallbackMessage: '修改用户名失败');
  }

  @override
  Future<void> updateAvatar(String avatarUrl) async {
    final value = avatarUrl.trim();
    if (value.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyAvatar,
        message: '',
      );
    }

    final localFile = _resolveLocalFile(value);
    if (localFile == null || !await localFile.exists()) {
      throw const ProfileException(
        code: ProfileErrorCode.avatarNotFound,
        message: '',
      );
    }

    // 确保头像目录存在
    final avatarDir = Directory(_avatarDirectory);
    if (!await avatarDir.exists()) {
      await avatarDir.create(recursive: true);
    }

    final ext = p.extension(localFile.path);
    final destPath = p.join(
      _avatarDirectory,
      'avatar_${DateTime.now().millisecondsSinceEpoch}$ext',
    );

    await _deleteAllLocalAvatars();

    final destFile = File(destPath);
    if (await destFile.exists()) {
      await destFile.delete();
    }

    await localFile.copy(destPath);
  }

  @override
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
    required CapturedAuthRequest request,
  }) async {
    final previousValue = oldPassword.trim();
    final nextValue = newPassword.trim();
    if (previousValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyOldPassword,
        message: '',
      );
    }
    if (nextValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyNewPassword,
        message: '',
      );
    }

    try {
      final json = await _apiClient.post(
        ApiEndpoints.updatePwd,
        data: {
          'oldPwd': previousValue,
          'newPwd': nextValue,
          'confirmPassword': nextValue,
        },
        options: ApiClient.withClientRiskMetadata(request.takeOptions()),
      );
      _ensurePasswordChangeSuccess(json);
    } on DioException catch (e) {
      // 修改密码成功后，后端可能会使当前 token 失效并返回 401。
      // 此时密码已经修改成功，不应视为失败。
      final statusCode = e.response?.statusCode;
      final responseData = e.response?.data;
      AppLogger().warning(
        '[ChangePassword] DioException: status=$statusCode, '
        'type=${e.type}, data=$responseData, msg=${e.message}',
      );
      if (statusCode == 401) return;
      throw NetworkException.fromDio(e, fallbackMessage: '修改密码失败');
    } catch (e) {
      AppLogger().warning(
        '[ChangePassword] Unexpected error: ${e.runtimeType}: $e',
      );
      rethrow;
    }
  }

  @override
  Future<void> changePasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
    required CapturedAuthRequest request,
  }) async {
    final phoneValue = phone.trim();
    final codeValue = code.trim();
    final passwordValue = newPassword.trim();
    if (phoneValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyPhone,
        message: '',
      );
    }
    if (codeValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyCode,
        message: '',
      );
    }
    if (passwordValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyNewPassword,
        message: '',
      );
    }

    try {
      final json = await _apiClient.post(
        ApiEndpoints.forgotPwd,
        data: {
          'mobile': phoneValue,
          'code': codeValue,
          'newPwd': passwordValue,
        },
        options: ApiClient.withClientRiskMetadata(request.takeOptions()),
      );
      _ensurePasswordChangeSuccess(json);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final responseData = e.response?.data;
      AppLogger().warning(
        '[ChangePasswordByCode] DioException: status=$statusCode, '
        'type=${e.type}, data=$responseData, msg=${e.message}',
      );
      if (statusCode == 401) return;
      throw NetworkException.fromDio(e, fallbackMessage: '修改密码失败');
    } catch (e) {
      AppLogger().warning(
        '[ChangePasswordByCode] Unexpected error: ${e.runtimeType}: $e',
      );
      rethrow;
    }
  }

  @override
  Future<void> sendPasswordResetCode(String phone) async {
    final phoneValue = phone.trim();
    if (phoneValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyPhone,
        message: '',
      );
    }

    final json = await _apiClient.post(
      ApiEndpoints.forgotPwdSendCode,
      data: {'mobile': phoneValue},
      options: ApiClient.withClientRiskMetadata(null),
    );
    final code = json['code'] as int?;
    final msg = '${json['message'] ?? json['msg'] ?? ''}'.trim();
    if (code != null && code >= 400) {
      throw ProfileException(
        code:
            msg.isNotEmpty
                ? ProfileErrorCode.serverMessage
                : ProfileErrorCode.sendCodeFailed,
        message: msg.isNotEmpty ? msg : '验证码发送失败',
      );
    }
  }

  @override
  Future<CancellationSession> sendDeactivateCode(String phone) async {
    final phoneValue = phone.trim();
    if (phoneValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyPhone,
        message: '',
      );
    }

    try {
      final json = await _apiClient.post(
        ApiEndpoints.sendCancelCode,
        data: await _buildSimpleCancelPayload(mobile: phoneValue),
        options: ApiClient.withClientRiskMetadata(null),
      );
      ensureApiSuccess(json, fallbackMessage: '验证码发送失败');
    } on DioException catch (error) {
      throw NetworkException.fromDio(
        error,
        fallbackMessage: '验证码发送失败，请检查网络后重试',
      );
    }

    // 返回简单 session，用于后续 cancel 调用
    return CancellationSession(
      id: 0,
      logId: 0,
      userId: 0,
      mobile: phoneValue,
      accountStatus: 0,
      accountDeletedTimestamp: '',
      operator: '',
      verifiedStatus: 0,
      ipAddress: '',
      ipInfo: '',
      deviceModel: '',
      deviceOs: Platform.operatingSystem,
      deviceType: _resolveDeviceType(),
      deviceInfo: _buildDeviceInfoJson(),
      appInfo: await _buildAppInfoJson(),
      createdAt: '',
    );
  }

  @override
  Future<void> submitFeedback(String content) async {
    if (content.trim().isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyFeedback,
        message: '',
      );
    }

    final json = await _apiClient.post(
      ApiEndpoints.feedback,
      data: {
        'content': content.trim(),
        'deviceOs': Platform.operatingSystem,
        'deviceType': _resolveDeviceType(),
        'deviceInfo': _buildDeviceInfoJson(),
        'appInfo': await _buildAppInfoJson(),
      },
    );
    ensureApiSuccess(json, fallbackMessage: '反馈提交失败');
  }

  @override
  Future<AppVersion> getInstalledVersion() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersion(version: info.version, buildNumber: info.buildNumber);
  }

  @override
  Future<UpdateCheckResult> checkForUpdate() async {
    final installedVersion = await getInstalledVersion();
    final currentVersion = installedVersion.version;

    try {
      final json = await _apiClient.get(
        ApiEndpoints.checkUpdate,
        queryParameters: {
          'platform': _resolveUpdatePlatform(),
          'version': currentVersion,
        },
      );
      final code = json['code'] as int?;
      final data = json['data'] as Map<String, dynamic>?;

      if (code == 200 && data != null) {
        final latestVersion =
            (data['latestVersion'] as String?)?.trim() ??
            (data['version'] as String?)?.trim() ??
            currentVersion;
        final downloadUrl = _normalizeOptionalString(
          _readField(data, const [
            'downloadUrl',
            'apkUrl',
            'androidUrl',
            'url',
          ]),
        );
        final appStoreUrl = _normalizeOptionalString(
          _readField(data, const ['appStoreUrl', 'iosUrl', 'storeUrl']),
        );
        final changelog = _normalizeOptionalString(
          _readField(data, const ['changelog']),
        );
        final calculatedHasUpdate = _isNewerVersion(
          latestVersion,
          currentVersion,
        );
        final hasUpdate =
            _readStrictBoolean(data, 'hasUpdate') ?? calculatedHasUpdate;
        final forceUpdateDirective = _readStrictBoolean(data, 'forceUpdate');
        final isForceUpdate = forceUpdateDirective ?? false;
        final revokeRequiredUpdate =
            _readStrictBoolean(data, 'revokeRequiredUpdate') ?? false;
        final revokedRequiredVersion = _readStrictOptionalString(
          data['revokedRequiredVersion'],
        );
        final minSupportedVersion = _normalizeOptionalString(
          data['minSupportedVersion'],
        );
        AppLogger().info(
          '[Profile] checkForUpdate: platform=${_resolveUpdatePlatform()}, '
          'current=$currentVersion, latest=$latestVersion, '
          'hasUpdate=$hasUpdate, forceUpdate=$isForceUpdate, '
          'revokeRequiredUpdate=$revokeRequiredUpdate, '
          'revokedRequiredVersion=$revokedRequiredVersion, '
          'minSupportedVersion=$minSupportedVersion, downloadUrl=$downloadUrl, '
          'appStoreUrl=$appStoreUrl',
        );
        return UpdateCheckSuccess(
          AppVersion(
            version: currentVersion,
            buildNumber: installedVersion.buildNumber,
            hasUpdate: hasUpdate,
            isForceUpdate: isForceUpdate,
            forceUpdateDirective: forceUpdateDirective,
            revokeRequiredUpdate: revokeRequiredUpdate,
            revokedRequiredVersion: revokedRequiredVersion,
            latestVersion: latestVersion,
            minSupportedVersion: minSupportedVersion,
            downloadUrl: downloadUrl,
            appStoreUrl: appStoreUrl,
            changelog: changelog,
          ),
        );
      }

      return UpdateCheckFailure(
        reason: UpdateCheckFailureReason.server,
        message: json['message'] as String?,
        installedVersion: installedVersion,
      );
    } on DioException catch (error, stackTrace) {
      AppLogger().warning('[Profile] checkForUpdate network error: $error');
      AppLogger().debug('[Profile] checkForUpdate stackTrace: $stackTrace');
      return UpdateCheckFailure(
        reason: UpdateCheckFailureReason.network,
        installedVersion: installedVersion,
      );
    } catch (error, stackTrace) {
      AppLogger().warning('[Profile] checkForUpdate parse error: $error');
      AppLogger().debug('[Profile] checkForUpdate stackTrace: $stackTrace');
      return UpdateCheckFailure(
        reason: UpdateCheckFailureReason.parse,
        installedVersion: installedVersion,
      );
    }
  }

  /// 比较语义版本号，latestVersion > currentVersion 时返回 true
  bool _isNewerVersion(String latest, String current) {
    final latestParts =
        latest.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final currentParts =
        current.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final length =
        latestParts.length > currentParts.length
            ? latestParts.length
            : currentParts.length;
    for (var i = 0; i < length; i++) {
      final l = i < latestParts.length ? latestParts[i] : 0;
      final c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  bool? _readStrictBoolean(Map<String, dynamic> data, String field) {
    final value = data[field];
    if (value == null) {
      return null;
    }
    if (value is bool) {
      return value;
    }
    AppLogger().warning('[Profile] checkForUpdate ignored non-boolean $field');
    return null;
  }

  String? _readStrictOptionalString(Object? value) {
    if (value is! String) {
      if (value != null) {
        AppLogger().warning(
          '[Profile] checkForUpdate ignored non-string '
          'revokedRequiredVersion',
        );
      }
      return null;
    }
    final normalized = value.trim();
    return normalized.isEmpty ? null : normalized;
  }

  @override
  Future<void> deactivateAccount({
    required CancellationSession session,
    required String code,
    required CapturedAuthRequest request,
  }) async {
    final codeValue = code.trim();
    if (codeValue.isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.emptyCode,
        message: '',
      );
    }
    if (session.mobile.trim().isEmpty) {
      throw const ProfileException(
        code: ProfileErrorCode.codeNotRequested,
        message: '',
      );
    }

    try {
      final payload = await _buildSimpleCancelPayload(mobile: session.mobile);
      payload['verificationCode'] = codeValue;

      final json = await _apiClient.post(
        ApiEndpoints.deactivateAccount,
        data: payload,
        options: ApiClient.withClientRiskMetadata(request.takeOptions()),
      );
      ensureApiSuccess(json, fallbackMessage: '注销失败，请重试');
    } on DioException catch (error) {
      throw NetworkException.fromDio(error, fallbackMessage: '注销失败，请检查网络后重试');
    }
  }

  Future<Map<String, dynamic>> _buildSimpleCancelPayload({
    required String mobile,
  }) async {
    return {
      'mobile': mobile,
      'appInfo': await _buildAppInfoJson(),
      'deviceInfo': _buildDeviceInfoJson(),
      'deviceModel': '',
      'deviceOs': Platform.operatingSystem,
      'deviceType': _resolveDeviceType(),
    };
  }

  String _resolveUpdatePlatform() {
    if (Platform.isAndroid) {
      return 'android';
    }
    if (Platform.isIOS) {
      return 'ios';
    }
    return Platform.operatingSystem;
  }

  String _resolveDeviceType() {
    if (Platform.isAndroid || Platform.isIOS) {
      return 'mobile';
    }
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      return 'desktop';
    }
    return Platform.operatingSystem;
  }

  static String _buildDeviceInfoJson() {
    return json.encode({
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
    });
  }

  static Future<String> _buildAppInfoJson() async {
    final info = await PackageInfo.fromPlatform();
    return json.encode({
      'version': info.version,
      'buildNumber': info.buildNumber,
      'package': info.packageName,
      'platform': Platform.operatingSystem,
    });
  }

  String _maskPhone(String phone) {
    if (phone.length != 11) return phone;
    return '${phone.substring(0, 3)}****${phone.substring(7)}';
  }

  /// 在用户头像目录中查找 avatar.* 文件。
  Future<String?> _findLocalAvatar() async {
    final avatarDir = Directory(_avatarDirectory);
    if (!await avatarDir.exists()) return null;

    FileSystemEntity? latestAvatar;
    DateTime? latestModifiedAt;

    await for (final entity in avatarDir.list()) {
      if (entity is File) {
        final basename = p.basenameWithoutExtension(entity.path);
        if (!basename.startsWith('avatar')) {
          continue;
        }

        final modifiedAt = await entity.lastModified();
        if (latestModifiedAt == null || modifiedAt.isAfter(latestModifiedAt)) {
          latestAvatar = entity;
          latestModifiedAt = modifiedAt;
        }
      }
    }

    return latestAvatar?.path;
  }

  File? _resolveLocalFile(String value) {
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return null;
    }
    if (value.startsWith('file://')) {
      final uri = Uri.tryParse(value);
      if (uri == null) return null;
      final filePath = uri.toFilePath();
      return File(filePath);
    }
    return File(value);
  }

  Profile _emptyProfile() {
    return const Profile(
      userId: '',
      nickname: null,
      phone: '',
      avatarPreset: 'flower',
    );
  }

  String _extractUserId(Map<String, dynamic> data) {
    // userId/loginId 才是用户维度标识，id 可能只是资料记录主键。
    final raw = _readField(data, const ['userId', 'loginId', 'id']);
    if (raw == null) return '';
    return '$raw'.trim();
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

  String? _extractAvatarUrl(Map<String, dynamic> data) {
    return _normalizeOptionalString(
      _readField(data, const ['avatarUrl', 'avatar', 'headImage', 'headImg']),
    );
  }

  String? _normalizeOptionalString(Object? value) {
    final normalized = '$value'.trim();
    if (value == null || normalized.isEmpty || normalized == 'null') {
      return null;
    }
    return normalized;
  }

  Future<void> _persistCurrentUserId(String userId) async {
    if (userId.trim().isEmpty) return;
    await _tokenStorage.saveCurrentUserId(userId);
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

  Future<String> _resolveCurrentUserId() async {
    final cachedUserId = (await _tokenStorage.getCurrentUserId())?.trim() ?? '';
    if (cachedUserId.isNotEmpty) {
      return cachedUserId;
    }

    try {
      final json = await _apiClient.get(ApiEndpoints.getCurrentUserInfo);
      final code = json['code'] as int?;
      final data = json['data'] as Map<String, dynamic>?;
      if (code == 200 && data != null) {
        final userId = _extractUserId(data);
        if (userId.isNotEmpty) {
          await _persistCurrentUserId(userId);
          return userId;
        }
      }
    } catch (_) {}

    return '';
  }

  Future<void> _deleteFileIfExists(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  @override
  Future<String?> getResourceInfo(String resourceKey) async {
    final results = await getResourceInfoBatch([resourceKey]);
    return results[resourceKey];
  }

  @override
  Future<Map<String, String?>> getResourceInfoBatch(
    List<String> resourceKeys,
  ) async {
    final result = <String, String?>{for (final key in resourceKeys) key: null};
    AppLogger().info('[ResourceInfo] request keys=${resourceKeys.join(', ')}');
    try {
      final json = await _apiClient.post(
        ApiEndpoints.resourceInfosByKeys,
        data: {'resourceKeys': resourceKeys},
      );
      final code = json['code'];
      final message = json['message'];
      final numericCode =
          code is int ? code : int.tryParse('${code ?? ''}'.trim());
      final data = json['data'];
      AppLogger().info(
        '[ResourceInfo] response code=$code message=$message '
        'dataType=${data?.runtimeType}',
      );
      if ((numericCode == 0 || numericCode == 200) &&
          data != null &&
          data is Map<String, dynamic>) {
        for (final key in resourceKeys) {
          final entry = data[key];
          if (entry != null && entry is Map<String, dynamic>) {
            final value = entry['resourceValue'] as String?;
            if (value != null && value.trim().isNotEmpty) {
              result[key] = value.trim();
              AppLogger().info(
                '[ResourceInfo] ${_resourceKeyLabel(key)}($key) '
                'remote=success value=${_resourceValuePreview(value.trim())} '
                'kind=${_resourceValueKind(value.trim())}',
              );
            } else {
              AppLogger().warning(
                '[ResourceInfo] ${_resourceKeyLabel(key)}($key) '
                'remote=empty resourceValue=$value entry=$entry',
              );
            }
          } else {
            AppLogger().warning(
              '[ResourceInfo] ${_resourceKeyLabel(key)}($key) '
              'remote=missing entry=$entry',
            );
          }
        }
      } else {
        AppLogger().warning(
          '[ResourceInfo] remote=failed invalid response '
          'code=$code data=$data',
        );
      }
    } on DioException catch (e, stackTrace) {
      AppLogger().error(
        '[ResourceInfo] remote=network_error '
        'status=${e.response?.statusCode} type=${e.type} '
        'data=${e.response?.data} msg=${e.message}',
        error: e,
        stackTrace: stackTrace,
      );
    } catch (e, stackTrace) {
      AppLogger().error(
        '[ResourceInfo] remote=unexpected_error ${e.runtimeType}: $e',
        error: e,
        stackTrace: stackTrace,
      );
    }
    return result;
  }

  String _resourceKeyLabel(String key) {
    return switch (key) {
      'infoICP' => '备案号',
      'infoCopyright' => '公司名',
      'appinfo' => '简介',
      'wxQR' => '企微二维码',
      'rednoteQR' => '小红书二维码',
      _ => key,
    };
  }

  String _resourceValuePreview(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    const maxLength = 80;
    if (trimmed.length <= maxLength) {
      return trimmed;
    }
    return '${trimmed.substring(0, maxLength)}...(len=${trimmed.length})';
  }

  String _resourceValueKind(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return 'url';
    }
    if (trimmed.startsWith('data:image')) {
      return 'base64-data-uri';
    }
    if (RegExp(
      r'\.(png|jpe?g|gif|webp|bmp)$',
      caseSensitive: false,
    ).hasMatch(trimmed)) {
      return 'uploaded-file-name';
    }
    return 'text';
  }

  /// 密码修改接口专用的响应校验。
  ///
  /// 修改密码成功后，后端可能使旧 token 失效，返回的 business code
  /// 可能是 401 / 1020 等"会话失效"标识而非 0 / 200。
  /// 这种场景下密码已经修改成功，不应视为失败。
  void _ensurePasswordChangeSuccess(Map<String, dynamic> json) {
    // 历史改密接口返回的是 {success: true}，不走标准 code/message 包装。
    // 这类响应在业务上已经成功，不能继续按失败分支处理。
    final successFlag = json['success'];
    if (successFlag == true) return;

    final code = json['code'];
    final numeric = code is int ? code : int.tryParse('${code ?? ''}'.trim());
    // 标准成功
    if (numeric == 200 || numeric == 0) return;
    // 会话失效 → 密码已改，视为成功
    if (numeric == 401 || numeric == 1020) return;

    final msg = '${json['message'] ?? json['msg'] ?? ''}'.trim();
    throw NetworkException(
      code: NetworkErrorCode.serverError,
      message: msg.isEmpty ? '修改密码失败' : msg,
    );
  }

  Future<void> _deleteAllLocalAvatars() async {
    final avatarDir = Directory(_avatarDirectory);
    if (!await avatarDir.exists()) {
      return;
    }

    await for (final entity in avatarDir.list()) {
      if (entity is! File) {
        continue;
      }

      final basename = p.basenameWithoutExtension(entity.path);
      if (!basename.startsWith('avatar')) {
        continue;
      }

      await _deleteFileIfExists(entity.path);
    }
  }
}
