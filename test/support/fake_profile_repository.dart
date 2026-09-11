import 'package:omao_app/core/session/account_security_operation_scope.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/cancellation_session.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:omao_app/features/profile/domain/repositories/profile_repository.dart';

class FakeProfileRepository implements ProfileRepository {
  FakeProfileRepository({
    this.onSubmitFeedback,
    this.resourceInfo = const {},
    this.profile = const Profile(userId: 'test-user'),
    this.onUpdateNickname,
    this.onChangePassword,
    this.onChangePasswordByCode,
    this.onSendPasswordResetCode,
    this.onSendDeactivateCode,
    this.onDeactivateAccount,
  });

  final Future<void> Function(String content)? onSubmitFeedback;
  final Map<String, String?> resourceInfo;
  final Profile profile;
  final Future<void> Function(String nickname)? onUpdateNickname;
  final Future<void> Function(String oldPassword, String newPassword)?
  onChangePassword;
  final Future<void> Function(String phone, String code, String newPassword)?
  onChangePasswordByCode;
  final Future<void> Function(String phone)? onSendPasswordResetCode;
  final Future<CancellationSession> Function(String phone)?
  onSendDeactivateCode;
  final Future<void> Function(CancellationSession session, String code)?
  onDeactivateAccount;

  @override
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
    required CapturedAuthRequest request,
  }) async => onChangePassword?.call(oldPassword, newPassword);

  @override
  Future<void> changePasswordByCode({
    required String phone,
    required String code,
    required String newPassword,
    required CapturedAuthRequest request,
  }) async => onChangePasswordByCode?.call(phone, code, newPassword);

  @override
  Future<UpdateCheckResult> checkForUpdate() {
    throw UnimplementedError();
  }

  @override
  Future<void> deactivateAccount({
    required CancellationSession session,
    required String code,
    required CapturedAuthRequest request,
  }) async => onDeactivateAccount?.call(session, code);

  @override
  Future<Profile> getProfile() async => profile;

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
  Future<CancellationSession> sendDeactivateCode(String phone) async =>
      onSendDeactivateCode?.call(phone) ??
      CancellationSession.fromJson({'mobile': phone});

  @override
  Future<void> sendPasswordResetCode(String phone) async =>
      onSendPasswordResetCode?.call(phone);

  @override
  Future<void> submitFeedback(String content) async {
    await onSubmitFeedback?.call(content);
  }

  @override
  Future<void> updateAvatar(String avatarUrl) async {}

  @override
  Future<void> updateNickname(String nickname) async =>
      onUpdateNickname?.call(nickname);

  @override
  Future<void> updateProfile(Profile profile) async {}
}
