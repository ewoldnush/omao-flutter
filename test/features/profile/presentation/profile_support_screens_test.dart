import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/presentation/screens/app_info_screen.dart';
import 'package:omao_app/features/profile/presentation/screens/contact_screen.dart';
import 'package:omao_app/features/profile/presentation/screens/privacy_policy_screen.dart';
import 'package:omao_app/features/profile/presentation/screens/user_agreement_screen.dart';

void main() {
  group('profile.legal-documents', () {
    testWidgets('user-agreement-prefers-nonblank-remote-content', (
      tester,
    ) async {
      await tester.pumpWidget(
        _scope(
          const UserAgreementScreen(),
          overrides: [
            userAgreementDocProvider.overrideWith((ref) async => '远端用户协议'),
            userAgreementFallbackProvider.overrideWith((ref) async => '本地用户协议'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('远端用户协议'), findsOneWidget);
      expect(find.text('本地用户协议'), findsNothing);
    });

    testWidgets('user-agreement-falls-back-when-remote-content-is-blank', (
      tester,
    ) async {
      await tester.pumpWidget(
        _scope(
          const UserAgreementScreen(),
          overrides: [
            userAgreementDocProvider.overrideWith((ref) async => '  '),
            userAgreementFallbackProvider.overrideWith((ref) async => '本地用户协议'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('本地用户协议'), findsOneWidget);
    });

    testWidgets('privacy-policy-uses-local-content-after-remote-error', (
      tester,
    ) async {
      await tester.pumpWidget(
        _scope(
          const PrivacyPolicyScreen(),
          overrides: [
            privacyPolicyDocProvider.overrideWith(
              (ref) => Future<String?>.error(StateError('offline')),
            ),
            privacyPolicyFallbackProvider.overrideWith((ref) async => '本地隐私政策'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('本地隐私政策'), findsOneWidget);
    });
  });

  group('profile.contact', () {
    testWidgets('does-not-overflow-on-small-viewport', (tester) async {
        tester.view.physicalSize = const Size(393, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _scope(
          const ContactScreen(),
          overrides: [
            contactQrInfoProvider.overrideWith(
              (ref) async => (wxQr: null, rednoteQr: null),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: '小视口下联系方式页面应可完整布局，且不得发生 RenderFlex overflow。',
      );
    });

    testWidgets('renders-both-contact-methods-when-remote-config-fails', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _scope(
          const ContactScreen(),
          overrides: [
            contactQrInfoProvider.overrideWith(
              (ref) => Future<({String? wxQr, String? rednoteQr})>.error(
                StateError('offline'),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('小红书'), findsOneWidget);
      expect(find.text('企业微信'), findsOneWidget);
    });
  });

  group('profile.app-info', () {
    testWidgets('uses-remote-registration-and-copyright-values', (
      tester,
    ) async {
      await tester.pumpWidget(
        _scope(
          const AppInfoScreen(),
          overrides: [
            appResourceInfoProvider.overrideWith(
              (ref) async => (
                icp: '沪ICP备测试号',
                copyright: '测试公司 版权所有',
                appinfo: null,
              ),
            ),
            installedAppVersionProvider.overrideWith(
              (ref) async => const AppVersion(version: '2.3.4'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('测试公司 版权所有'), findsOneWidget);
      expect(
        find.text('ICP 备案号: 沪ICP备测试号', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('版本 2.3.4'), findsOneWidget);
    });

    testWidgets('falls-back-to-bundled-registration-and-copyright', (
      tester,
    ) async {
      await tester.pumpWidget(
        _scope(
          const AppInfoScreen(),
          overrides: [
            appResourceInfoProvider.overrideWith(
              (ref) async => (icp: null, copyright: '  ', appinfo: null),
            ),
            installedAppVersionProvider.overrideWith(
              (ref) async => const AppVersion(version: '2.3.4'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('ICP 备案号: 沪ICP备2025135544号-4A', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('上海爱洛拓奇科技有限公司'), findsOneWidget);
    });
  });
}

Widget _scope(Widget child, {required List<Override> overrides}) {
  return ProviderScope(overrides: overrides, child: MaterialApp(home: child));
}
