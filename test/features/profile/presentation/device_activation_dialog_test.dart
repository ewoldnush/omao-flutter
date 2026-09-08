import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/permission/application/providers/permission_providers.dart';
import 'package:omao_app/features/permission/domain/models/permission_code.dart';
import 'package:omao_app/features/permission/domain/repositories/permission_repository.dart';
import 'package:omao_app/features/profile/presentation/widgets/device_activation_dialog.dart';

void main() {
  testWidgets(
    'profile.device-activation.blank-code-disables-confirm-and-clear',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_app(_FakePermissionRepository()));
      await tester.tap(find.text('打开验证'));
      await tester.pumpAndSettle();

      expect(find.text('设备验证&激活'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
      expect(find.text('确定'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('确定'))
            .hasFlag(SemanticsFlag.isEnabled),
        isFalse,
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'profile.device-activation.submits-a-trimmed-code-and-shows-success',
    (tester) async {
      final repository = _FakePermissionRepository();
      await tester.pumpWidget(_app(repository));
      await tester.tap(find.text('打开验证'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '  CODE-123  ');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('确定'));
      await tester.pumpAndSettle();

      expect(repository.activatedCodes, ['CODE-123']);
      expect(find.text('验证成功'), findsOneWidget);
    },
  );

  testWidgets(
    'profile.device-activation.shows-failure-result-when-activation-fails',
    (tester) async {
      await tester.pumpWidget(
        _app(_FakePermissionRepository(shouldFail: true)),
      );
      await tester.tap(find.text('打开验证'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'BAD-CODE');
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('确定'));
      await tester.pumpAndSettle();

      expect(find.text('验证码异常，请联系客服'), findsOneWidget);
    },
  );
}

Widget _app(PermissionRepository repository) {
  return ProviderScope(
    overrides: [permissionRepositoryProvider.overrideWith((ref) => repository)],
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (context) => Center(
                child: TextButton(
                  onPressed: () => DeviceActivationDialog.show(context),
                  child: const Text('打开验证'),
                ),
              ),
        ),
      ),
    ),
  );
}

class _FakePermissionRepository implements PermissionRepository {
  _FakePermissionRepository({this.shouldFail = false});

  final bool shouldFail;
  final List<String> activatedCodes = [];

  @override
  Future<void> activatePermission(
    String code, {
    String? deviceSerialNumber,
  }) async {
    activatedCodes.add(code);
    if (shouldFail) throw StateError('invalid');
  }

  @override
  Future<void> bindDevice(String deviceSn, {required String omaoId}) async {}

  @override
  Future<bool> checkPermission(String code) async => false;

  @override
  Future<List<PermissionCode>> getPermissions() async => const [];
}
