import '../../domain/models/app_version.dart';
import 'required_update_storage.dart';

class RequiredUpdatePolicy {
  static RequiredUpdateRecord? recordFor(AppVersion version) {
    if (!version.hasUpdate) return null;
    final latest = version.latestVersion?.trim();
    if (latest == null || latest.isEmpty) return null;
    final minimum = version.minSupportedVersion?.trim();
    final belowMinimum =
        minimum != null &&
        minimum.isNotEmpty &&
        compareVersions(version.version, minimum) < 0;
    if (!version.isForceUpdate && !belowMinimum) return null;
    return RequiredUpdateRecord(
      requiredVersion: version.isForceUpdate ? latest : minimum!,
      latestVersion: latest,
      downloadUrl: version.downloadUrl,
      appStoreUrl: version.appStoreUrl,
      changelog: version.changelog,
    );
  }

  static int compareVersions(String left, String right) {
    final leftParts =
        left.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    final rightParts =
        right.split('.').map((part) => int.tryParse(part) ?? 0).toList();
    final length =
        leftParts.length > rightParts.length
            ? leftParts.length
            : rightParts.length;
    for (var index = 0; index < length; index++) {
      final l = index < leftParts.length ? leftParts[index] : 0;
      final r = index < rightParts.length ? rightParts[index] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  static bool isSatisfiedByInstalledVersion({
    required String installedVersion,
    required RequiredUpdateRecord record,
  }) => compareVersions(installedVersion, record.requiredVersion) >= 0;

  /// 远端不再要求更新不能解除既有本地门禁；仅安装版本达标可解除。
  static bool shouldRetainExistingRecord({
    required String installedVersion,
    required RequiredUpdateRecord record,
  }) =>
      !isSatisfiedByInstalledVersion(
        installedVersion: installedVersion,
        record: record,
      );

  /// 只有本次响应不再要求强制更新，且后端明确撤销命中本地目标时，
  /// 才允许远程解除。若响应同时携带新的强更，新的强更必须优先保留。
  static bool shouldRevokeRequiredUpdate({
    required AppVersion response,
    required RequiredUpdateRecord record,
  }) {
    final revokedVersion = response.revokedRequiredVersion?.trim();
    return !response.isForceUpdate &&
        recordFor(response) == null &&
        response.revokeRequiredUpdate &&
        revokedVersion != null &&
        revokedVersion.isNotEmpty &&
        revokedVersion == record.requiredVersion;
  }
}
