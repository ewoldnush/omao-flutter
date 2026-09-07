import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_provider.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_storage.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';
import 'package:omao_app/features/profile/presentation/screens/profile_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('profile.dark-mode.switch-updates-semantic-state-and-persists', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'first_dark_open': true});
    final storage = _MemoryAppearanceStorage(AppAppearanceMode.light);
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appAppearanceStorageProvider.overrideWith((ref) => storage),
          profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
          installedAppVersionProvider.overrideWith(
            (ref) async => const AppVersion(version: '1.0.0'),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('暗色模式，已关闭'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.bySemanticsLabel('暗色模式，已关闭'),
        matching: find.byType(GestureDetector),
      ),
    );
    await tester.pumpAndSettle();

    expect(storage.savedModes, [AppAppearanceMode.dark]);
    expect(find.bySemanticsLabel('暗色模式，已开启'), findsOneWidget);
    semantics.dispose();
  });
}

class _FixedProfileNotifier extends ProfileNotifier {
  @override
  Future<Profile> build() async =>
      const Profile(userId: 'test-user', nickname: '测试用户');
}

class _MemoryAppearanceStorage extends AppAppearanceStorage {
  _MemoryAppearanceStorage(this._stored);

  AppAppearanceMode _stored;
  final List<AppAppearanceMode> savedModes = [];

  @override
  Future<AppAppearanceMode> load() async => _stored;

  @override
  Future<void> save(AppAppearanceMode mode) async {
    savedModes.add(mode);
    _stored = mode;
  }
}
