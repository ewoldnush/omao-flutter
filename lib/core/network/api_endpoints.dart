import 'package:flutter/foundation.dart';

/// Centralized API endpoint definitions.
class ApiEndpoints {
  ApiEndpoints._();

  static const String productionBaseUrl = 'https://app.erotouch.cn/api';

  // Auth v2（参数走 JSON Body，与 /auth 下旧接口等价）
  static const String loginByCode = '/auth/v2/loginByCode';
  static const String loginByPassword = '/auth/v2/login';
  static const String register = '/auth/v2/registerApp';
  static const String setupPassword = '/auth/v2/setPassword';
  static const String resetPassword = '/auth/resetPassword';
  static const String changePassword = '/auth/changePassword';
  static const String updatePwd = '/auth/updatePwd';
  static const String forgotPwd = '/auth/v2/forgotPwd';
  static const String forgotPwdSendCode = '/auth/v2/forgot-pwd/send-code';
  static const String sendLoginCode = '/auth/v2/sendLoginCode';
  static const String sendRegisterCode = '/auth/v2/sendRegisterCode';
  static const String sendCancelCode = '/auth/sendCancelCode';
  static const String logout = '/auth/logout';
  static const String deactivateAccount = '/auth/cancel';
  static const String getCurrentUserInfo = '/auth/getCurrentUserInfo';

  // Identity verification
  static const String realNameVerify = '/userAccounts/realNameVerify';

  // Permission
  static const String permissions = '/permissions';

  // Device
  static const String userDevices = '/userDevices';
  static const String userDevicesMe = '/userDevices/me';
  static const String redeemCode = '/voucherList/deductByCode'; // POST 兑换码扣减

  // Resonance
  static const String audioEntries = '/resonance/entries';
  static const String audioCollections = '/resonance/collections';

  // Controller
  static const String waveformSync = '/controller/waveforms/sync';
  static const String saveSwing = '/usrSwingWaveFormConfig/save/default/swing';
  static const String saveVibration =
      '/usrSwingWaveFormConfig/save/default/vibration';
  static const String querySwing = '/usrSwingWaveFormConfig/info/default/swing';
  static const String queryVibration =
      '/usrSwingWaveFormConfig/info/default/vibration';
  static const String waveformUsageLogs = '/waveformUsageLogs';
  static const String waveformUsageLogsBatch = '/waveformUsageLogs/batch';

  // Story
  static const String storyProgress = '/story/progress';
  static const String storyCheckpoints = '/checkPoints';
  static const String userProgresses = '/userProgresses';

  static String storyProcess(String storyCode) =>
      '$storyCheckpoints/storyProcess/$storyCode';

  // Profile
  static const String profile = '/user/profile';
  static const String updateNickname = '/userAccounts/updateUserName';
  static const String updateAvatar = '/user/avatar';
  static const String feedback = '/userFeedbacks';
  static const String clientErrorLogs = '/clientErrorLogs';

  /// 仅供真机调试覆盖更新检查地址；未传时始终使用生产 API。
  ///
  /// 示例：`--dart-define=OMAO_UPDATE_CHECK_URL=http://192.168.1.10:8787/app/check-update`
  static const String _updateCheckUrlOverride = String.fromEnvironment(
    'OMAO_UPDATE_CHECK_URL',
  );
  static const bool _enableLocalUpdateCheckOverride = bool.fromEnvironment(
    'OMAO_ENABLE_LOCAL_UPDATE_CHECK_OVERRIDE',
  );
  static const String _apiBaseUrlOverride = String.fromEnvironment(
    'OMAO_API_BASE_URL',
  );
  static const bool _enableLocalApiBaseUrlOverride = bool.fromEnvironment(
    'OMAO_ENABLE_LOCAL_API_BASE_URL_OVERRIDE',
  );

  /// Debug-only override for the complete API origin, used by the local header
  /// mock. Release/Profile builds always retain [productionBaseUrl].
  static String get baseUrl => resolveApiBaseUrl(
    isDebugMode: kDebugMode,
    localOverrideEnabled: _enableLocalApiBaseUrlOverride,
    localOverrideUrl: _apiBaseUrlOverride,
  );

  @visibleForTesting
  static String resolveApiBaseUrl({
    required bool isDebugMode,
    required bool localOverrideEnabled,
    required String localOverrideUrl,
  }) {
    final override = localOverrideUrl.trim();
    final uri = Uri.tryParse(override);
    if (!isDebugMode ||
        !localOverrideEnabled ||
        uri == null ||
        !uri.hasScheme ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return productionBaseUrl;
    }
    return override.replaceFirst(RegExp(r'/+$'), '');
  }

  static String get checkUpdate {
    return resolveCheckUpdateUrl(
      isDebugMode: kDebugMode,
      localOverrideEnabled: _enableLocalUpdateCheckOverride,
      localOverrideUrl: _updateCheckUrlOverride,
    );
  }

  /// 本地更新接口只能在显式启用的 Debug 构建中使用。
  ///
  /// Profile/Release（包括预发、生产安装包）一律返回生产相对路径。
  @visibleForTesting
  static String resolveCheckUpdateUrl({
    required bool isDebugMode,
    required bool localOverrideEnabled,
    required String localOverrideUrl,
  }) {
    final override = localOverrideUrl.trim();
    if (!isDebugMode || !localOverrideEnabled || override.isEmpty) {
      return '/app/check-update';
    }
    return override;
  }

  // Message
  static const String messages = '/messageBatch/app/planSendTime';
  static const String markMessageRead = '/messages/read';
  static const String markAllMessagesRead = '/messages/read-all';

  // Resource
  static const String commonDownload = '/common/download';
  static const String downloadUrl = '/encrypted/downloadUrl';
  static const String resourceInfos = '/resourceInfos';
  static const String resourceInfosByKeys = '/resourceInfos/listByResourceKeys';
}
