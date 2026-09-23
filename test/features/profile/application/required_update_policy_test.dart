import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/profile/application/services/required_update_policy.dart';
import 'package:omao_app/features/profile/application/services/required_update_storage.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';

void main() {
  test('force-update-requires-latest-version', () {
    final record = RequiredUpdatePolicy.recordFor(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        isForceUpdate: true,
        latestVersion: '1.2.0',
      ),
    );
    expect(record?.requiredVersion, '1.2.0');
  });

  test('minimum-version-requires-minimum-version', () {
    final record = RequiredUpdatePolicy.recordFor(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        latestVersion: '1.2.0',
        minSupportedVersion: '1.1.0',
      ),
    );
    expect(record?.requiredVersion, '1.1.0');
  });

  test('optional-update-does-not-require-gate', () {
    expect(
      RequiredUpdatePolicy.recordFor(
        const AppVersion(
          version: '1.1.0',
          hasUpdate: true,
          latestVersion: '1.2.0',
          minSupportedVersion: '1.0.0',
        ),
      ),
      isNull,
    );
  });

  test('old-installed-version-keeps-required-update-record', () {
    expect(
      RequiredUpdatePolicy.isSatisfiedByInstalledVersion(
        installedVersion: '1.1.15',
        record: _record,
      ),
      isFalse,
    );
  });

  test('target-installed-version-satisfies-required-update-record', () {
    expect(
      RequiredUpdatePolicy.isSatisfiedByInstalledVersion(
        installedVersion: '1.1.16',
        record: _record,
      ),
      isTrue,
    );
  });

  test('newer-installed-version-satisfies-required-update-record', () {
    expect(
      RequiredUpdatePolicy.isSatisfiedByInstalledVersion(
        installedVersion: '1.1.17',
        record: _record,
      ),
      isTrue,
    );
  });

  test('optional-server-response-cannot-release-existing-record', () {
    final optionalResponse = RequiredUpdatePolicy.recordFor(
      const AppVersion(
        version: '1.1.15',
        hasUpdate: true,
        latestVersion: '1.1.16',
        isForceUpdate: false,
      ),
    );

    expect(optionalResponse, isNull);
    expect(
      RequiredUpdatePolicy.shouldRetainExistingRecord(
        installedVersion: '1.1.15',
        record: _record,
      ),
      isTrue,
    );
  });

  test('explicit-revoke-releases-only-the-matching-required-version', () {
    expect(
      RequiredUpdatePolicy.shouldRevokeRequiredUpdate(
        response: const AppVersion(
          version: '1.1.15',
          revokeRequiredUpdate: true,
          revokedRequiredVersion: '1.1.16',
        ),
        record: _record,
      ),
      isTrue,
    );
    expect(
      RequiredUpdatePolicy.shouldRevokeRequiredUpdate(
        response: const AppVersion(
          version: '1.1.15',
          revokeRequiredUpdate: true,
          revokedRequiredVersion: '1.1.17',
        ),
        record: _record,
      ),
      isFalse,
    );
  });

  test('explicit-revoke-cannot-release-when-response-still-forces-update', () {
    expect(
      RequiredUpdatePolicy.shouldRevokeRequiredUpdate(
        response: const AppVersion(
          version: '1.1.15',
          hasUpdate: true,
          isForceUpdate: true,
          latestVersion: '1.1.17',
          revokeRequiredUpdate: true,
          revokedRequiredVersion: '1.1.16',
        ),
        record: _record,
      ),
      isFalse,
    );
  });

  test('explicit-revoke-cannot-release-when-response-is-below-minimum', () {
    expect(
      RequiredUpdatePolicy.shouldRevokeRequiredUpdate(
        response: const AppVersion(
          version: '1.0.0',
          hasUpdate: true,
          latestVersion: '1.2.0',
          minSupportedVersion: '1.1.0',
          revokeRequiredUpdate: true,
          revokedRequiredVersion: '1.1.16',
        ),
        record: _record,
      ),
      isFalse,
    );
  });

  test('missing-or-false-revoke-directive-cannot-release-existing-record', () {
    for (final response in [
      const AppVersion(version: '1.1.15'),
      const AppVersion(
        version: '1.1.15',
        revokeRequiredUpdate: false,
        revokedRequiredVersion: '1.1.16',
      ),
      const AppVersion(
        version: '1.1.15',
        revokeRequiredUpdate: true,
        revokedRequiredVersion: '   ',
      ),
    ]) {
      expect(
        RequiredUpdatePolicy.shouldRevokeRequiredUpdate(
          response: response,
          record: _record,
        ),
        isFalse,
      );
    }
  });
}

const _record = RequiredUpdateRecord(
  requiredVersion: '1.1.16',
  latestVersion: '1.1.16',
  downloadUrl: null,
  appStoreUrl: null,
  changelog: null,
);
