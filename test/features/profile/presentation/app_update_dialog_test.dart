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
}
