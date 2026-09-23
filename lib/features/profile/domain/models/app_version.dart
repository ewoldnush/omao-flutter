import 'package:freezed_annotation/freezed_annotation.dart';

part 'app_version.freezed.dart';
part 'app_version.g.dart';

@freezed
class AppVersion with _$AppVersion {
  const factory AppVersion({
    required String version,
    String? buildNumber,
    @Default(false) bool hasUpdate,
    @Default(false) bool isForceUpdate,
    bool? forceUpdateDirective,
    @Default(false) bool revokeRequiredUpdate,
    String? revokedRequiredVersion,
    String? latestVersion,
    String? minSupportedVersion,
    String? downloadUrl,
    String? appStoreUrl,
    String? changelog,
  }) = _AppVersion;

  factory AppVersion.fromJson(Map<String, dynamic> json) =>
      _$AppVersionFromJson(json);
}
