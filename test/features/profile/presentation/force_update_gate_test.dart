import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/theme/app_colors.dart';
import 'package:omao_app/features/profile/application/services/app_update_download_service.dart';
import 'package:omao_app/features/profile/application/services/required_update_storage.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/presentation/widgets/force_update_gate.dart';
import 'package:omao_app/shared/widgets/omao_page_background.dart';

void main() {
  testWidgets('cannot-be-dismissed-with-system-back', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ForceUpdateGate(
          record: RequiredUpdateRecord(
            requiredVersion: '1.1.16',
            latestVersion: '1.1.16',
            downloadUrl: null,
            appStoreUrl: 'https://apps.apple.com/app/id',
            changelog: null,
          ),
        ),
      ),
    );

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('需要更新应用'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
  });

  testWidgets('uses-home-background-and-brand-colors', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: ForceUpdateGate(record: _record)),
    );

    expect(find.byType(OmaoPageBackground), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('需要更新应用')).style?.color,
      AppColors.primary,
    );
  });

  testWidgets('blocks-taps-from-reaching-the-underlying-app', (tester) async {
    var businessTapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Center(
              child: TextButton(
                onPressed: () => businessTapCount++,
                child: const Text('业务入口'),
              ),
            ),
            const Positioned.fill(child: ForceUpdateGate(record: _record)),
          ],
        ),
      ),
    );

    await tester.tap(find.text('业务入口'), warnIfMissed: false);

    expect(businessTapCount, 0);
    expect(find.text('需要更新应用'), findsOneWidget);
  });

  testWidgets('shows-download-progress-and-disables-update-action', (
    tester,
  ) async {
    final states = StreamController<AppUpdateDownloadState>();
    var startCount = 0;
    addTearDown(states.close);

    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(
          record: _record,
          downloadStates: states.stream,
          onStartUpdate: (_, _) async => startCount++,
        ),
      ),
    );
    states.add(
      const AppUpdateDownloadState(
        AppUpdateDownloadPhase.downloading,
        progress: 0.42,
      ),
    );
    await tester.pump();

    expect(find.text('正在下载更新 42%'), findsOneWidget);
    expect(find.text('正在下载'), findsOneWidget);
    await tester.tap(find.text('正在下载'));
    expect(startCount, 0);
  });

  testWidgets('starts-update-with-the-required-update-record', (tester) async {
    AppVersion? dispatched;
    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(
          record: _record,
          onStartUpdate: (_, info) async => dispatched = info,
        ),
      ),
    );

    await tester.tap(find.text('立即更新'));

    expect(dispatched?.latestVersion, _record.latestVersion);
    expect(dispatched?.downloadUrl, _record.downloadUrl);
    expect(dispatched?.appStoreUrl, _record.appStoreUrl);
  });

  testWidgets('shows-failure-and-retries-current-update', (tester) async {
    final states = StreamController<AppUpdateDownloadState>();
    var startCount = 0;
    addTearDown(states.close);

    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(
          record: _record,
          downloadStates: states.stream,
          onStartUpdate: (_, _) async => startCount++,
        ),
      ),
    );
    states.add(
      const AppUpdateDownloadState(
        AppUpdateDownloadPhase.failed,
        message: '下载失败，请重试',
      ),
    );
    await tester.pump();

    expect(find.text('下载失败，请重试'), findsOneWidget);
    await tester.tap(find.text('重试更新'));
    expect(startCount, 1);
  });

  testWidgets('guides-install-permission-settings-without-redownloading', (
    tester,
  ) async {
    final states = StreamController<AppUpdateDownloadState>();
    var startCount = 0;
    var settingsCount = 0;
    addTearDown(states.close);

    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(
          record: _record,
          downloadStates: states.stream,
          onStartUpdate: (_, _) async => startCount++,
          onOpenInstallPermissionSettings: () async => settingsCount++,
        ),
      ),
    );
    states.add(
      const AppUpdateDownloadState(
        AppUpdateDownloadPhase.installPermissionRequired,
        message: '请允许安装未知来源应用后重试。',
      ),
    );
    await tester.pump();

    expect(find.text('请允许安装未知来源应用后重试。'), findsOneWidget);
    await tester.tap(find.text('前往设置'));

    expect(settingsCount, 1);
    expect(startCount, 0);
  });

  testWidgets('shows-indeterminate-download-progress', (tester) async {
    final states = StreamController<AppUpdateDownloadState>();
    addTearDown(states.close);

    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(record: _record, downloadStates: states.stream),
      ),
    );
    states.add(
      const AppUpdateDownloadState(AppUpdateDownloadPhase.downloading),
    );
    await tester.pump();

    expect(find.text('正在下载更新…'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
  });

  testWidgets('renders-the-most-recent-download-state-on-gate-restore', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ForceUpdateGate(
          record: _record,
          initialDownloadState: AppUpdateDownloadState(
            AppUpdateDownloadPhase.downloading,
            progress: 0.42,
          ),
        ),
      ),
    );

    expect(find.text('正在下载更新 42%'), findsOneWidget);
    expect(find.text('正在下载'), findsOneWidget);
  });

  testWidgets('renders-target-version-and-changelog', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ForceUpdateGate(
          record: RequiredUpdateRecord(
            requiredVersion: '1.1.16',
            latestVersion: '1.2.0',
            downloadUrl: null,
            appStoreUrl: 'https://apps.apple.com/app/id',
            changelog: '修复连接问题',
          ),
        ),
      ),
    );

    expect(find.textContaining('v1.2.0'), findsOneWidget);
    expect(find.text('修复连接问题'), findsOneWidget);
  });

  testWidgets('shows-installing-feedback', (tester) async {
    final states = StreamController<AppUpdateDownloadState>();
    addTearDown(states.close);

    await tester.pumpWidget(
      MaterialApp(
        home: ForceUpdateGate(record: _record, downloadStates: states.stream),
      ),
    );
    states.add(const AppUpdateDownloadState(AppUpdateDownloadPhase.installing));
    await tester.pump();

    expect(find.text('正在打开安装程序…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}

const _record = RequiredUpdateRecord(
  requiredVersion: '1.1.16',
  latestVersion: '1.1.16',
  downloadUrl: null,
  appStoreUrl: 'https://apps.apple.com/app/id',
  changelog: null,
);
