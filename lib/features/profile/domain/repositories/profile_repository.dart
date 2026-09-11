import 'package:dio/dio.dart';

import '../models/app_version.dart';
import '../models/cancellation_session.dart';
import '../models/profile.dart';
import '../models/update_check_result.dart';

abstract class ProfileRepository {
  Future<Profile> getProfile();
  Future<void> updateProfile(Profile profile);
  Future<void> updateNickname(String nickname);
  Future<void> updateAvatar(String avatarUrl);
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
    Options? options,
  });
  Future<void> changePasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
    Options? options,
  });
  Future<void> sendPasswordResetCode(String phone);
  Future<CancellationSession> sendDeactivateCode(String phone);
  Future<void> submitFeedback(String content);
  Future<AppVersion> getInstalledVersion();
  Future<UpdateCheckResult> checkForUpdate();
  Future<void> deactivateAccount({
    required CancellationSession session,
    required String code,
    Options? options,
  });

  /// 获取资源配置项，返回 resourceValue。
  Future<String?> getResourceInfo(String resourceKey);

  /// 批量获取资源配置项，返回 {resourceKey: resourceValue}。
  Future<Map<String, String?>> getResourceInfoBatch(List<String> resourceKeys);
}
