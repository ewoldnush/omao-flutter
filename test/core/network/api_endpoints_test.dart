import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/network/api_endpoints.dart';

void main() {
  test('core.network.update-check.respects-the-debug-url-define', () {
    const override = String.fromEnvironment('OMAO_UPDATE_CHECK_URL');
    const enabled = bool.fromEnvironment(
      'OMAO_ENABLE_LOCAL_UPDATE_CHECK_OVERRIDE',
    );
    expect(
      ApiEndpoints.checkUpdate,
      kDebugMode && enabled && override.isNotEmpty
          ? override
          : '/app/check-update',
    );
  });

  test('core.network.update-check.allows-local-url-only-for-debug', () {
    expect(
      ApiEndpoints.resolveCheckUpdateUrl(
        isDebugMode: true,
        localOverrideEnabled: true,
        localOverrideUrl: 'http://127.0.0.1:8787/app/check-update',
      ),
      'http://127.0.0.1:8787/app/check-update',
    );
  });

  test('core.network.update-check.profile-and-release-ignore-local-url', () {
    const localUrl = 'http://127.0.0.1:8787/app/check-update';

    for (final build in ['profile/staging', 'release/production']) {
      expect(
        ApiEndpoints.resolveCheckUpdateUrl(
          isDebugMode: false,
          localOverrideEnabled: true,
          localOverrideUrl: localUrl,
        ),
        '/app/check-update',
        reason: '$build 安装包不得使用本地更新接口',
      );
    }
  });
}
