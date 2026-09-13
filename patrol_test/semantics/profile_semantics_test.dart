import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/permission/application/providers/permission_providers.dart';
import 'package:omao_app/features/permission/domain/models/permission_code.dart';
import 'package:omao_app/features/permission/domain/repositories/permission_repository.dart';
import 'package:patrol/patrol.dart';

import '../support/app_launcher.dart';
import '../support/runtime/patrol_overrides.dart';
import '../support/patrol_extensions.dart';
import '../support/semantics_ids.dart';

/// 阶段三 3.2：个人中心基础功能。
void main() {
  final skipUnlessHome = !PatrolDartDefines.launchesHome;

  Future<void> openProfile(PatrolIntegrationTester $) async {
    await PatrolAppLauncher.launchHome($, activateTestUser: true);
    await $.tapById(SemanticsIds.tabProfile);
    await $.waitForSemanticsId(SemanticsIds.profileAccountSecurity);
  }

  Future<void> scrollProfileTo(
    PatrolIntegrationTester $,
    String identifier,
  ) async {
    // ListView 是 StatelessWidget；需要定位其内部真正持有 ScrollPosition 的
    // Scrollable，公共滚动辅助才能读取 maxScrollExtent。
    final list = find.byType(Scrollable).last;
    await $.scrollUntilSemanticsIdVisible(
      identifier,
      list,
      delta: const Offset(0, -500),
    );
  }

  patrolTest('mine.basic.01: profile menu entries are present', ($) async {
    await openProfile($);
    $.expectSemanticsIdVisible(SemanticsIds.profileAccountSecurity);
    $.expectSemanticsIdVisible(SemanticsIds.profileFeedback);
  }, skip: skipUnlessHome);

  patrolTest('mine.basic.02: dark mode toggle flips checked state', ($) async {
    await openProfile($);
    await $.waitForSemanticsId(SemanticsIds.profileDarkMode);
    final before = $.semanticsIdIsChecked(SemanticsIds.profileDarkMode);
    await $.tapById(SemanticsIds.profileDarkMode);
    $.expectSemanticsIdChecked(SemanticsIds.profileDarkMode, checked: !before);
    await $.tapById(SemanticsIds.profileDarkMode);
    $.expectSemanticsIdChecked(SemanticsIds.profileDarkMode, checked: before);
  }, skip: skipUnlessHome);

  patrolTest('mine.basic.03: feedback screen accepts input', ($) async {
    await openProfile($);
    await $.tapById(SemanticsIds.profileFeedback);
    await $.waitForSemanticsId(SemanticsIds.profileFeedbackInput);
    await $.enterText(
      $.semanticsId(SemanticsIds.profileFeedbackInput),
      'Patrol 回归测试占位文本',
    );
    $.expectSemanticsIdVisible(SemanticsIds.profileFeedbackSubmit);
  }, skip: skipUnlessHome);

  patrolTest(
    'mine.basic.04: device activation accepts input and confirm or cancel',
    ($) async {
      final activation = _FakePermissionRepository();
      await PatrolAppLauncher.pumpOmaoApp(
        $,
        activateTestUser: true,
        overrides: [permissionRepositoryProvider.overrideWithValue(activation)],
      );
      await PatrolAppLauncher.waitForHomeScreen($);
      await $.tapById(SemanticsIds.tabProfile);
      await scrollProfileTo($, SemanticsIds.profileDeviceActivation);

      await $.tapById(SemanticsIds.profileDeviceActivation);
      await $.waitForSemanticsId(SemanticsIds.profileDeviceActivationCode);
      $.expectSemanticsIdEnabled(
        SemanticsIds.profileDeviceActivationConfirm,
        enabled: false,
      );
      await $.enterText(
        $.semanticsId(SemanticsIds.profileDeviceActivationCode),
        'PATROL-ACTIVATION-CODE',
      );
      $.expectSemanticsIdEnabled(
        SemanticsIds.profileDeviceActivationConfirm,
        enabled: true,
      );
      await $.tapById(SemanticsIds.profileDeviceActivationCancel);
      $.expectSemanticsIdAbsent(SemanticsIds.profileDeviceActivationCode);

      await $.tapById(SemanticsIds.profileDeviceActivation);
      await $.enterText(
        $.semanticsId(SemanticsIds.profileDeviceActivationCode),
        'PATROL-ACTIVATION-CODE',
      );
      await $.tapById(SemanticsIds.profileDeviceActivationConfirm);
      expect(activation.activatedCodes, ['PATROL-ACTIVATION-CODE']);
      await $.waitForSemanticsId('profile.device-activation.result.confirm');
      await $.tapById('profile.device-activation.result.confirm');
    },
    skip: skipUnlessHome,
  );

  patrolTest('mine.basic.05: contact us page is usable', ($) async {
    await openProfile($);
    await scrollProfileTo($, SemanticsIds.profileContact);
    await $.tapById(SemanticsIds.profileContact);
    await $.waitForSemanticsId(SemanticsIds.profileContactRednote);
    $.expectSemanticsIdVisible(SemanticsIds.profileContactWechat);
  }, skip: skipUnlessHome);

  patrolTest(
    'mine.basic.06: legal pages open and scroll to the bottom',
    ($) async {
      await openProfile($);
      await scrollProfileTo($, SemanticsIds.profileUserAgreement);
      await $.tapById(SemanticsIds.profileUserAgreement);
      await _scrollToBottom($, SemanticsIds.profileUserAgreementScroll);

      await $.tapById(SemanticsIds.commonBack);
      await scrollProfileTo($, SemanticsIds.profilePrivacyPolicy);
      await $.tapById(SemanticsIds.profilePrivacyPolicy);
      await _scrollToBottom($, SemanticsIds.profilePrivacyPolicyScroll);
    },
    skip: skipUnlessHome,
  );

  patrolTest('mine.basic.07: app filing information page is usable', ($) async {
    await openProfile($);
    await scrollProfileTo($, SemanticsIds.profileAppInfo);
    await $.tapById(SemanticsIds.profileAppInfo);
    await $.waitForSemanticsId(SemanticsIds.profileAppInfoIcp);
    await $.tapById(SemanticsIds.profileAppInfoIcp);
  }, skip: skipUnlessHome);

  patrolTest('mine.basic.08: checking for updates is usable', ($) async {
    final profile = PatrolOverrides.profile();
    await PatrolAppLauncher.launchHome(
      $,
      activateTestUser: true,
      overrides: [profile.override],
    );
    await $.tapById(SemanticsIds.tabProfile);
    await scrollProfileTo($, SemanticsIds.profileCheckUpdate);
    await $.tapById(SemanticsIds.profileCheckUpdate);
    await $.tester.pump(const Duration(seconds: 1));
    $.expectSemanticsIdVisible(SemanticsIds.profileCheckUpdate);
  }, skip: skipUnlessHome);
}

Future<void> _scrollToBottom(
  PatrolIntegrationTester $,
  String scrollIdentifier,
) async {
  await $.waitForSemanticsId(scrollIdentifier);
  final scrollable = find.descendant(
    of: $.semanticsId(scrollIdentifier),
    matching: find.byType(Scrollable),
  );
  await $.scrollToEnd(scrollable);
}

class _FakePermissionRepository implements PermissionRepository {
  final activatedCodes = <String>[];

  @override
  Future<void> activatePermission(
    String code, {
    String? deviceSerialNumber,
  }) async {
    activatedCodes.add(code);
  }

  @override
  Future<List<PermissionCode>> getPermissions() async => const [];

  @override
  Future<bool> checkPermission(String code) async => false;

  @override
  Future<void> bindDevice(String deviceSn, {required String omaoId}) async {}
}
