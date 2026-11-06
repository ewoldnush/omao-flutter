import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_provider.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_storage.dart';
import 'package:omao_app/features/home/presentation/screens/home_screen.dart';
import 'package:omao_app/features/message/application/providers/message_providers.dart';
import 'package:omao_app/features/message/domain/models/message.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/domain/models/app_version.dart';
import 'package:omao_app/features/profile/domain/models/profile.dart';

import '../../../support/test_app_harness.dart';

void main() {
  testWidgets('home.screen.status-bar-stays-transparent', (tester) async {
    final harness = TestAppHarness(
      overrides: [
        unreadMessageCountProvider.overrideWith((_) => Stream<int>.value(0)),
        watchMessagesProvider.overrideWith(
          (_) => Stream<List<Message>>.value(const <Message>[]),
        ),
        profileNotifierProvider.overrideWith(_FixedProfileNotifier.new),
        installedAppVersionProvider.overrideWith(
          (_) async => const AppVersion(version: '1.0.0'),
        ),
        appAppearanceStorageProvider.overrideWith(
          (_) => _MemoryAppearanceStorage(),
        ),
      ],
    );
    addTearDown(() => harness.dispose(tester));

    await tester.pumpWidget(harness.material(home: const HomeScreen()));
    await tester.pump();

    final systemBar = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byWidgetPredicate(
        (widget) =>
            widget is AnnotatedRegion<SystemUiOverlayStyle> &&
            widget.value.statusBarColor == Colors.transparent &&
            widget.value.systemStatusBarContrastEnforced == false,
      ),
    );

    expect(systemBar.value.statusBarIconBrightness, Brightness.light);
  });
}

class _FixedProfileNotifier extends ProfileNotifier {
  @override
  Future<Profile> build() async => const Profile(userId: 'test-user');
}

class _MemoryAppearanceStorage extends AppAppearanceStorage {
  @override
  Future<AppAppearanceMode> load() async => AppAppearanceMode.light;

  @override
  Future<void> save(AppAppearanceMode mode) async {}
}
