import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/application/services/notification_permission_prompt_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('notification-permission.suppression.survives-app-restart', () async {
    final firstInstance = NotificationPermissionPromptStorage(
      appVersion: () async => '1.4.0+108',
    );
    await firstInstance.suppressForAccount('account-a');

    // A new storage instance represents a new app process. The preference
    // remains available even though all in-memory objects were recreated.
    final afterRestart = NotificationPermissionPromptStorage(
      appVersion: () async => '1.4.0+108',
    );
    expect(await afterRestart.isSuppressedForAccount('account-a'), isTrue);
  });

  test('notification-permission.suppression.scopes-account', () async {
    final storage = NotificationPermissionPromptStorage(
      appVersion: () async => '1.4.0+108',
    );

    await storage.suppressForAccount('account-a');

    expect(await storage.isSuppressedForAccount('account-a'), isTrue);
    expect(await storage.isSuppressedForAccount('account-b'), isFalse);
  });

  test(
    'notification-permission.suppression.expires-on-version-change',
    () async {
      final oldVersion = NotificationPermissionPromptStorage(
        appVersion: () async => '1.4.0+108',
      );
      await oldVersion.suppressForAccount('account-a');

      final newVersion = NotificationPermissionPromptStorage(
        appVersion: () async => '1.4.1+109',
      );
      expect(await newVersion.isSuppressedForAccount('account-a'), isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(
          'notification_permission_prompt_suppressed_version.account-a',
        ),
        isNull,
      );
    },
  );

  test('notification-permission.suppression.clears-when-enabled', () async {
    final storage = NotificationPermissionPromptStorage(
      appVersion: () async => '1.4.0+108',
    );
    await storage.suppressForAccount('account-a');

    await storage.clearForAccount('account-a');

    expect(await storage.isSuppressedForAccount('account-a'), isFalse);
  });
}
