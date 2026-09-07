import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:omao_app/features/profile/domain/repositories/profile_repository.dart';

/// 个人中心仓库的替身，供阶段三 F3（反馈真提交）使用。
///
/// 真实现会 POST 到后端，测试里既打不通也不该打。`profileRepositoryProvider`
/// 是干净的接缝：反馈页直接 `ref.read(profileRepositoryProvider).submitFeedback(...)`，
/// 换掉它就同时绕开了 `apiClientProvider` 和 `userStorageNotifierProvider.requireValue`。
class FakeProfileRepository implements ProfileRepository {
  /// 记录每次提交的内容，用例据此断言页面确实把输入传了下来。
  final List<String> submittedFeedback = [];

  /// 置为非空则 `submitFeedback` 抛出它，用于验证失败分支。
  Object? feedbackError;

  @override
  Future<void> submitFeedback(String content) async {
    final error = feedbackError;
    if (error != null) {
      throw error;
    }
    submittedFeedback.add(content);
  }

  /// 个人中心页会渲染资料，进反馈页的路上必然调到它。
  @override
  Future<Profile> getProfile() async => const Profile(
    userId: 'patrol_test_user',
    nickname: 'Patrol',
    phone: '13800000000',
  );

  /// 个人中心的版本信息与手动检查更新均经由仓库。
  ///
  /// 默认模拟「当前已是最新版本」，避免 Patrol 依赖真实接口和设备的
  /// `PackageInfo` 平台实现；需要覆盖其他分支时，测试可直接修改
  /// [updateResult]。
  AppVersion installedVersion = const AppVersion(version: '1.0.0');
  UpdateCheckResult updateResult = const UpdateCheckSuccess(
    AppVersion(version: '1.0.0'),
  );

  @override
  Future<AppVersion> getInstalledVersion() async => installedVersion;

  @override
  Future<UpdateCheckResult> checkForUpdate() async => updateResult;

  /// 其余成员在这条用例里都不该被调用。用 noSuchMethod 兜底，既免去十来个
  /// 无意义的空实现，也让意外调用立刻以 NoSuchMethodError 暴露，而不是被
  /// 一个静默的空返回值掩盖过去。
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 把个人中心仓库换成替身，并把替身交还给用例做断言。
({Override override, FakeProfileRepository fake}) fakeProfileOverride() {
  final fake = FakeProfileRepository();
  return (
    override: profileRepositoryProvider.overrideWithValue(fake),
    fake: fake,
  );
}
