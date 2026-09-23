import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/application/services/app_update_coordinator.dart';
import 'package:omao_app/features/profile/application/services/required_update_storage.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/update_check_result.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'OMAO',
      packageName: 'com.omao.test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  test('refresh-activates-and-persists-a-forced-update', () async {
    final container = ProviderContainer(
      overrides: [
        profileRepositoryProvider.overrideWithValue(
          _UpdateRepository(
            const UpdateCheckSuccess(
              AppVersion(
                version: '1.0.0',
                hasUpdate: true,
                isForceUpdate: true,
                latestVersion: '1.1.0',
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    final state = container.read(appUpdateCoordinatorProvider);
    expect(state.requiredUpdate?.requiredVersion, '1.1.0');
    expect(state.hasUpdateAvailable, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getString(
        'app.required_update_record.v1',
      ),
      isNotNull,
    );
  });

  test('refresh-activates-when-installed-version-is-below-minimum', () async {
    final container = _container(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        latestVersion: '1.2.0',
        minSupportedVersion: '1.1.0',
      ),
    );
    addTearDown(container.dispose);

    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.1.0',
    );
  });

  test('refresh-does-not-activate-for-optional-update', () async {
    final container = _container(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        latestVersion: '1.1.0',
        isForceUpdate: false,
      ),
    );
    addTearDown(container.dispose);

    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    final state = container.read(appUpdateCoordinatorProvider);
    expect(state.requiredUpdate, isNull);
    expect(state.hasUpdateAvailable, isTrue);
  });

  test(
    'startup-restores-required-update-for-an-old-installed-version',
    () async {
      await RequiredUpdateStorage().save(_record);
      final container = _container(const AppVersion(version: '1.0.0'));
      addTearDown(container.dispose);

      container.read(appUpdateCoordinatorProvider);
      await _drainAsyncWork();

      expect(
        container
            .read(appUpdateCoordinatorProvider)
            .requiredUpdate
            ?.requiredVersion,
        '1.1.0',
      );
    },
  );

  test('startup-clears-record-after-target-version-is-installed', () async {
    PackageInfo.setMockInitialValues(
      appName: 'OMAO',
      packageName: 'com.omao.test',
      version: '1.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    await RequiredUpdateStorage().save(_record);
    final container = _container(const AppVersion(version: '1.1.0'));
    addTearDown(container.dispose);

    container.read(appUpdateCoordinatorProvider);
    await _drainAsyncWork();

    expect(container.read(appUpdateCoordinatorProvider).requiredUpdate, isNull);
    expect(await RequiredUpdateStorage().read(), isNull);
  });

  test(
    'optional-response-does-not-release-a-restored-required-update',
    () async {
      await RequiredUpdateStorage().save(_record);
      final container = _container(
        const AppVersion(
          version: '1.0.0',
          hasUpdate: true,
          latestVersion: '1.1.0',
          isForceUpdate: false,
        ),
      );
      addTearDown(container.dispose);

      container.read(appUpdateCoordinatorProvider);
      await _drainAsyncWork();
      await container
          .read(appUpdateCoordinatorProvider.notifier)
          .refreshRequiredUpdate();

      expect(
        container
            .read(appUpdateCoordinatorProvider)
            .requiredUpdate
            ?.requiredVersion,
        '1.1.0',
      );
      expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.1.0');
    },
  );

  test('failed-refresh-does-not-release-a-restored-required-update', () async {
    await RequiredUpdateStorage().save(_record);
    final container = ProviderContainer(
      overrides: [
        profileRepositoryProvider.overrideWithValue(_FailingUpdateRepository()),
      ],
    );
    addTearDown(container.dispose);

    container.read(appUpdateCoordinatorProvider);
    await _drainAsyncWork();
    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.1.0',
    );
    expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.1.0');
  });

  test(
    'explicit-revoke-clears-only-the-matching-restored-required-update',
    () async {
      await RequiredUpdateStorage().save(_record);
      final container = _container(
        const AppVersion(
          version: '1.0.0',
          hasUpdate: false,
          revokeRequiredUpdate: true,
          revokedRequiredVersion: '1.1.0',
        ),
      );
      addTearDown(container.dispose);

      container.read(appUpdateCoordinatorProvider);
      await _drainAsyncWork();
      await container
          .read(appUpdateCoordinatorProvider.notifier)
          .refreshRequiredUpdate();

      expect(
        container.read(appUpdateCoordinatorProvider).requiredUpdate,
        isNull,
      );
      expect(await RequiredUpdateStorage().read(), isNull);
    },
  );

  test('mismatched-explicit-revoke-does-not-release-required-update', () async {
    await RequiredUpdateStorage().save(_record);
    final container = _container(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: false,
        revokeRequiredUpdate: true,
        revokedRequiredVersion: '1.1.1',
      ),
    );
    addTearDown(container.dispose);

    container.read(appUpdateCoordinatorProvider);
    await _drainAsyncWork();
    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.1.0',
    );
    expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.1.0');
  });

  test('new-forced-update-takes-priority-over-matching-revoke', () async {
    await RequiredUpdateStorage().save(_record);
    final container = _container(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        isForceUpdate: true,
        latestVersion: '1.2.0',
        revokeRequiredUpdate: true,
        revokedRequiredVersion: '1.1.0',
      ),
    );
    addTearDown(container.dispose);

    container.read(appUpdateCoordinatorProvider);
    await _drainAsyncWork();
    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.2.0',
    );
    expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.2.0');
  });

  test('minimum-version-update-takes-priority-over-matching-revoke', () async {
    await RequiredUpdateStorage().save(_record);
    final container = _container(
      const AppVersion(
        version: '1.0.0',
        hasUpdate: true,
        latestVersion: '1.3.0',
        minSupportedVersion: '1.2.0',
        revokeRequiredUpdate: true,
        revokedRequiredVersion: '1.1.0',
      ),
    );
    addTearDown(container.dispose);

    container.read(appUpdateCoordinatorProvider);
    await _drainAsyncWork();
    await container
        .read(appUpdateCoordinatorProvider.notifier)
        .refreshRequiredUpdate();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.2.0',
    );
    expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.2.0');
  });

  testWidgets('cancelled-manual-check-still-activates-forced-update', (
    tester,
  ) async {
    final completer = Completer<UpdateCheckResult>();
    final container = ProviderContainer(
      overrides: [
        profileRepositoryProvider.overrideWithValue(
          _DeferredUpdateRepository(completer.future),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => container
                          .read(appUpdateCoordinatorProvider.notifier)
                          .runManualCheck(context),
                  child: const Text('检查更新'),
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('检查更新'));
    // 不定进度条会持续产生帧；两帧足以完成 OmaoDialogFrame 的尺寸测量。
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    completer.complete(
      const UpdateCheckSuccess(
        AppVersion(
          version: '1.0.0',
          hasUpdate: true,
          isForceUpdate: true,
          latestVersion: '1.1.0',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      container
          .read(appUpdateCoordinatorProvider)
          .requiredUpdate
          ?.requiredVersion,
      '1.1.0',
    );
    expect(find.text('发现新版本 v1.1.0'), findsNothing);
  });

  testWidgets(
    'auto-check-with-unmounted-context-still-activates-required-update',
    (tester) async {
      final completer = Completer<UpdateCheckResult>();
      final container = ProviderContainer(
        overrides: [
          profileRepositoryProvider.overrideWithValue(
            _DeferredUpdateRepository(completer.future),
          ),
        ],
      );
      addTearDown(container.dispose);
      late Future<bool> check;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder:
                  (context) => TextButton(
                    onPressed:
                        () =>
                            check = container
                                .read(appUpdateCoordinatorProvider.notifier)
                                .runAutoCheck(context),
                    child: const Text('自动检查'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('自动检查'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());

      completer.complete(
        const UpdateCheckSuccess(
          AppVersion(
            version: '1.0.0',
            hasUpdate: true,
            isForceUpdate: true,
            latestVersion: '1.1.0',
          ),
        ),
      );
      expect(await check, isTrue);

      expect(
        container
            .read(appUpdateCoordinatorProvider)
            .requiredUpdate
            ?.requiredVersion,
        '1.1.0',
      );
      expect((await RequiredUpdateStorage().read())?.requiredVersion, '1.1.0');
    },
  );
}

ProviderContainer _container(AppVersion version) => ProviderContainer(
  overrides: [
    profileRepositoryProvider.overrideWithValue(
      _UpdateRepository(UpdateCheckSuccess(version)),
    ),
  ],
);

class _UpdateRepository extends FakeProfileRepository {
  _UpdateRepository(this.result);

  final UpdateCheckResult result;

  @override
  Future<UpdateCheckResult> checkForUpdate() async => result;
}

class _FailingUpdateRepository extends FakeProfileRepository {
  @override
  Future<UpdateCheckResult> checkForUpdate() async =>
      throw StateError('offline');
}

class _DeferredUpdateRepository extends FakeProfileRepository {
  _DeferredUpdateRepository(this.result);

  final Future<UpdateCheckResult> result;

  @override
  Future<UpdateCheckResult> checkForUpdate() => result;
}

const _record = RequiredUpdateRecord(
  requiredVersion: '1.1.0',
  latestVersion: '1.1.0',
  downloadUrl: null,
  appStoreUrl: null,
  changelog: null,
);

Future<void> _drainAsyncWork() =>
    Future<void>.delayed(const Duration(milliseconds: 20));
