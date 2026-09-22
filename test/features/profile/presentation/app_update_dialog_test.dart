import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/presentation/widgets/app_update_dialog.dart';

void main() {
  testWidgets('profile.app-update-dialog.shows-latest-version-and-changelog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () => showAppUpdateConfirmDialog(
                      context,
                      const AppVersion(
                        version: '1.0.0',
                        hasUpdate: true,
                        latestVersion: '1.1.0',
                        changelog: '修复闪退问题',
                      ),
                    ),
                child: const Text('检查更新'),
              ),
        ),
      ),
    );

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.1.0'), findsOneWidget);
    expect(find.text('修复闪退问题'), findsOneWidget);
    expect(find.text('稍后再说'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets(
    'profile.app-update-dialog.uses-default-message-without-changelog',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => TextButton(
                  onPressed:
                      () => showAppUpdateConfirmDialog(
                        context,
                        const AppVersion(version: '1.0.0', hasUpdate: true),
                      ),
                  child: const Text('检查更新'),
                ),
          ),
        ),
      );

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('我们对应用做了一些改进，建议立即更新到最新版本。'), findsOneWidget);
    },
  );

  testWidgets('profile.app-update-start.selects-injected-platform-action', (
    tester,
  ) async {
    final calls = <String>[];
    const info = AppVersion(
      version: '1.0.0',
      latestVersion: '1.1.0',
      downloadUrl: 'https://example.test/omao.apk',
      appStoreUrl: 'https://apps.apple.com/app/id',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed: () async {
                  await startUpdateDownload(
                    context,
                    info,
                    platform: AppUpdateTargetPlatform.android,
                    onAndroid:
                        (_, version) async =>
                            calls.add('android:${version.downloadUrl}'),
                    onExternal:
                        (_, version) async =>
                            calls.add('external:${version.appStoreUrl}'),
                  );
                  await startUpdateDownload(
                    context,
                    info,
                    platform: AppUpdateTargetPlatform.ios,
                    onAndroid: (_, _) async => calls.add('android'),
                    onExternal:
                        (_, version) async =>
                            calls.add('external:${version.appStoreUrl}'),
                  );
                },
                child: const Text('启动更新'),
              ),
        ),
      ),
    );

    await tester.tap(find.text('启动更新'));
    await tester.pump();

    expect(calls, [
      'android:https://example.test/omao.apk',
      'external:https://apps.apple.com/app/id',
    ]);
  });
}
