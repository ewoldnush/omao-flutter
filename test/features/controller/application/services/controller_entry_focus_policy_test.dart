import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/controller/application/services/controller_entry_focus_policy.dart';
import 'package:omao_app/features/controller/presentation/models/controller_product.dart';

void main() {
  const policy = ControllerEntryFocusPolicy();

  test(
    'controller.entry-focus.prefers-first-active-strength-in-input-order',
    () {
      final focus = policy.resolve(
        orderedProducts: const [
          ControllerProduct.omaoMio,
          ControllerProduct.omaoOne,
        ],
        factsByProduct: const {
          ControllerProduct.omaoOne: ControllerProductEntryFacts(
            hasActiveStrengthOutput: true,
            isConnected: true,
          ),
          ControllerProduct.omaoMio: ControllerProductEntryFacts(
            hasActiveStrengthOutput: true,
            isConnected: true,
          ),
        },
      );

      expect(focus, isA<ControllerProductEntryFocus>());
      expect(
        (focus as ControllerProductEntryFocus).product,
        ControllerProduct.omaoMio,
      );
    },
  );

  test(
    'controller.entry-focus.prefers-active-strength-over-earlier-connection',
    () {
      final focus = policy.resolve(
        orderedProducts: const [
          ControllerProduct.omaoOne,
          ControllerProduct.omaoMio,
        ],
        factsByProduct: const {
          ControllerProduct.omaoOne: ControllerProductEntryFacts(
            hasActiveStrengthOutput: false,
            isConnected: true,
          ),
          ControllerProduct.omaoMio: ControllerProductEntryFacts(
            hasActiveStrengthOutput: true,
            isConnected: true,
          ),
        },
      );

      expect(
        (focus as ControllerProductEntryFocus).product,
        ControllerProduct.omaoMio,
      );
    },
  );

  test('controller.entry-focus.uses-first-ready-connection-when-no-output', () {
    final focus = policy.resolve(
      orderedProducts: const [
        ControllerProduct.omaoMio,
        ControllerProduct.omaoOne,
      ],
      factsByProduct: const {
        ControllerProduct.omaoOne: ControllerProductEntryFacts(
          hasActiveStrengthOutput: false,
          isConnected: true,
        ),
        ControllerProduct.omaoMio: ControllerProductEntryFacts(
          hasActiveStrengthOutput: false,
          isConnected: false,
        ),
      },
    );

    expect(
      (focus as ControllerProductEntryFocus).product,
      ControllerProduct.omaoOne,
    );
  });

  test('controller.entry-focus.falls-back-to-connect-device', () {
    final focus = policy.resolve(
      orderedProducts: const [ControllerProduct.omaoOne],
      factsByProduct: const {
        ControllerProduct.omaoOne: ControllerProductEntryFacts(
          hasActiveStrengthOutput: false,
          isConnected: false,
        ),
      },
    );

    expect(focus, isA<ControllerConnectDeviceEntryFocus>());
  });

  test('controller.entry-focus.missing-facts-falls-back-to-connect-device', () {
    final focus = policy.resolve(
      orderedProducts: const [ControllerProduct.omaoOne],
      factsByProduct: const {},
    );

    expect(focus, isA<ControllerConnectDeviceEntryFocus>());
  });
}
