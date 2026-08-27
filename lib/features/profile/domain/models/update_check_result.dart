import 'app_version.dart';
import 'update_check_failure.dart';

/// 检查更新结果：成功拿到远端版本信息，或明确失败。
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// 远端检查成功（无论是否有新版本）。
final class UpdateCheckSuccess extends UpdateCheckResult {
  const UpdateCheckSuccess(this.version);

  final AppVersion version;
}

/// 远端检查失败。
final class UpdateCheckFailure extends UpdateCheckResult {
  const UpdateCheckFailure({
    required this.reason,
    this.message,
    this.installedVersion,
  });

  final UpdateCheckFailureReason reason;
  final String? message;
  final AppVersion? installedVersion;
}
