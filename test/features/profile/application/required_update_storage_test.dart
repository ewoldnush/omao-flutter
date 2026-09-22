import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/profile/application/services/required_update_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('persists-and-restores-required-update-record', () async {
    final storage = RequiredUpdateStorage();
    const record = RequiredUpdateRecord(
      requiredVersion: '1.1.16',
      latestVersion: '1.1.16',
      downloadUrl: null,
      appStoreUrl: 'https://apps.apple.com/app/id',
      changelog: '修复问题',
    );

    await storage.save(record);
    final restored = await storage.read();

    expect(restored?.requiredVersion, '1.1.16');
    expect(restored?.latestVersion, '1.1.16');
    expect(restored?.appStoreUrl, 'https://apps.apple.com/app/id');
    expect(restored?.toAppVersion().isForceUpdate, isTrue);
  });

  test('ignores-malformed-record-without-throwing', () async {
    SharedPreferences.setMockInitialValues({
      'app.required_update_record.v1': '{not-json',
    });

    expect(await RequiredUpdateStorage().read(), isNull);
  });

  test('rejects-record-with-missing-or-invalid-required-version', () async {
    SharedPreferences.setMockInitialValues({
      'app.required_update_record.v1':
          '{"requiredVersion":12,"latestVersion":"1.1.16"}',
    });

    expect(await RequiredUpdateStorage().read(), isNull);
  });

  test('clear-removes-a-persisted-record', () async {
    final storage = RequiredUpdateStorage();
    await storage.save(
      const RequiredUpdateRecord(
        requiredVersion: '1.1.16',
        latestVersion: '1.1.16',
        downloadUrl: null,
        appStoreUrl: null,
        changelog: null,
      ),
    );

    await storage.clear();

    expect(await storage.read(), isNull);
  });
}
