import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/device/application/composition/device_runtime_composition_internal.dart';

void main() {
  test(
    'device.telemetry.runtime-scope-token-is-unique-and-composition-issued',
    () {
      final first = ProviderContainer();
      final second = ProviderContainer();
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      expect(
        identical(
          first.read(deviceRuntimeScopeProvider),
          second.read(deviceRuntimeScopeProvider),
        ),
        isFalse,
      );
    },
  );
}
