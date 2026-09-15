import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'core.session.credentials.clear-if-matches.refuses-replaced',
    () async {
      final storage = TokenStorage();
      await storage.saveToken('token-a');
      await storage.saveCurrentUserId('user-a');
      final target = await storage.captureClearTarget();

      await storage.saveToken('token-b');
      await storage.saveCurrentUserId('user-b');

      expect(await storage.clearIfMatches(target!), isFalse);
      expect(await storage.getToken(), 'token-b');
      expect(await storage.getCurrentUserId(), 'user-b');
    },
  );

  test('core.session.credentials.clear-if-matches.clears-exact-capture', () async {
    final storage = TokenStorage();
    await storage.saveToken('token-a');
    await storage.saveCurrentUserId('user-a');

    expect(
      await storage.clearIfMatches((await storage.captureClearTarget())!),
      isTrue,
    );
    expect(await storage.getToken(), isNull);
    expect(await storage.getCurrentUserId(), isNull);
  });
}
