import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/providers/controller_product_providers.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';
import 'package:omao_app/main_debug.dart' as debug;
import 'package:riverpod/riverpod.dart';

void main() {
  test('controller.debug-entry.exposes-one-and-mio-pages', () async {
    final container = ProviderContainer(
      overrides: debug.debugControllerEntryOverrides(),
    );
    addTearDown(container.dispose);

    expect(
      await container.read(connectedControllerProductsProvider.future),
      const [ControllerProduct.omaoOne, ControllerProduct.omaoMio],
    );
  });
}
