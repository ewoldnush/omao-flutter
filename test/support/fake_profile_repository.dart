import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/cancellation_session.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:omao_app/features/profile/domain/repositories/profile_repository.dart';

class FakeProfileRepository implements ProfileRepository {
  FakeProfileRepository({this.onSubmitFeedback, this.resourceInfo = const {}});

  final Future<void> Function(String content)? onSubmitFeedback;
  final Map<String, String?> resourceInfo;

  @override
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {}

  @override
  Future<void> changePasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
  }) async {}

  @override
  Future<UpdateCheckResult> checkForUpdate() {
    throw UnimplementedError();
  }

  @override
  Future<void> deactivateAccount({
    required CancellationSession session,
    required String code,
  }) async {}

  @override
  Future<Profile> getProfile() async => const Profile(userId: 'test-user');

  @override
  Future<String?> getResourceInfo(String resourceKey) async =>
      resourceInfo[resourceKey];

  @override
  Future<Map<String, String?>> getResourceInfoBatch(
    List<String> resourceKeys,
  ) async => {for (final key in resourceKeys) key: resourceInfo[key]};

  @override
  Future<AppVersion> getInstalledVersion() async =>
      const AppVersion(version: '1.0.0');

  @override
  Future<CancellationSession> sendDeactivateCode(String phone) {
    throw UnimplementedError();
  }

  @override
  Future<void> sendPasswordResetCode(String phone) async {}

  @override
  Future<void> submitFeedback(String content) async {
    await onSubmitFeedback?.call(content);
  }

  @override
  Future<void> updateAvatar(String avatarUrl) async {}

  @override
  Future<void> updateNickname(String nickname) async {}

  @override
  Future<void> updateProfile(Profile profile) async {}
}
