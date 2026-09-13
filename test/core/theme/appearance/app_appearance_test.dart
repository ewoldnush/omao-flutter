import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_mode.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_provider.dart';
import 'package:omao_app/core/theme/appearance/app_appearance_storage.dart';
import 'package:riverpod/riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/test_resources.dart';

void main() {
  group('core.theme.app-appearance-storage', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('loads-light-for-missing-or-invalid-stored-value', () async {
      final storage = AppAppearanceStorage();

      expect(await storage.load(), AppAppearanceMode.light);

      SharedPreferences.setMockInitialValues({'app.appearance_mode': 'system'});
      expect(await storage.load(), AppAppearanceMode.light);
    });

    test('saves-and-loads-dark-mode', () async {
      final storage = AppAppearanceStorage();

      await storage.save(AppAppearanceMode.dark);

      expect(await storage.load(), AppAppearanceMode.dark);
    });
  });

  group('core.theme.app-appearance-provider', () {
    test('hydrates-the-stored-mode-after-first-frame', () async {
      final storage = _MemoryAppearanceStorage(AppAppearanceMode.dark);
      final resources = TestResources();
      final container = resources.providerContainer(
        overrides: [
          appAppearanceStorageProvider.overrideWith((ref) => storage),
        ],
      );
      addTearDown(resources.dispose);

      expect(container.read(appAppearanceProvider), AppAppearanceMode.light);
      await Future<void>.delayed(Duration.zero);

      expect(container.read(appAppearanceProvider), AppAppearanceMode.dark);
    });

    test('sets-and-persists-a-new-mode-only-on-change', () async {
      final storage = _MemoryAppearanceStorage(AppAppearanceMode.light);
      final resources = TestResources();
      final container = resources.providerContainer(
        overrides: [
          appAppearanceStorageProvider.overrideWith((ref) => storage),
        ],
      );
      addTearDown(resources.dispose);

      final notifier = container.read(appAppearanceProvider.notifier);
      await notifier.setMode(AppAppearanceMode.dark);
      await notifier.setMode(AppAppearanceMode.dark);

      expect(container.read(appAppearanceProvider), AppAppearanceMode.dark);
      expect(storage.savedModes, [AppAppearanceMode.dark]);
    });
  });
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
