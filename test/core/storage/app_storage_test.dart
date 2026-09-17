import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/storage/app_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('core.storage.app-storage', () {
    test('init.restores-dark-preference', () async {
      SharedPreferences.setMockInitialValues({});
      await AppStorage.init();
      expect(AppStorage.isDarkOpen, isFalse);

      SharedPreferences.setMockInitialValues({'is_dark_open': true});
      await AppStorage.init();
      expect(AppStorage.isDarkOpen, isTrue);
    });

    test('save-dark.updates-memory-and-persistence', () async {
      SharedPreferences.setMockInitialValues({});
      await AppStorage.init();

      await AppStorage.saveDark(true);

      expect(AppStorage.isDarkOpen, isTrue);
      expect(
        (await SharedPreferences.getInstance()).getBool('is_dark_open'),
        isTrue,
      );
    });

    test('get-dark.refreshes-memory-cache', () async {
      SharedPreferences.setMockInitialValues({'is_dark_open': false});
      await AppStorage.init();
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool('is_dark_open', true);

      expect(await AppStorage.getDark(), isTrue);
      expect(AppStorage.isDarkOpen, isTrue);
    });

    test('first-dark.persists-with-default', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AppStorage.getFirstDark(), isFalse);

      await AppStorage.saveFirstDark(true);
      expect(await AppStorage.getFirstDark(), isTrue);

      await AppStorage.saveFirstDark(false);
      expect(await AppStorage.getFirstDark(), isFalse);
    });
  });
}
