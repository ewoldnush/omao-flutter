import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/resonance/presentation/widgets/android_notification_permission_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  testWidgets(
    'notification-permission.checkbox.persists-only-explicit-choice',
    (tester) async {
      Future<NotificationPermissionPromptResult?>? resultFuture;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    resultFuture = AndroidNotificationPermissionSheet.show(
                      context,
                    );
                  },
                  child: const Text('打开'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('不再提醒'), findsOneWidget);
      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(checkbox.value, isFalse);

      await tester.tap(find.text('不再提醒'));
      await tester.pump();
      await tester.tap(find.text('暂不开启'));
      await tester.pumpAndSettle();

      final result = await resultFuture;
      expect(result?.openSettings, isFalse);
      expect(result?.dontRemindAgain, isTrue);
    },
  );

  testWidgets(
    'notification-permission.confirmation-hides-suppression-checkbox',
    (tester) async {
      Future<NotificationPermissionPromptResult?>? resultFuture;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                return ElevatedButton(
                  onPressed: () {
                    resultFuture = AndroidNotificationPermissionSheet.show(
                      context,
                      afterSettings: true,
                    );
                  },
                  child: const Text('打开'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('确认通知权限'), findsOneWidget);
      expect(find.text('不再提醒'), findsNothing);
      expect(find.text('已打开通知权限'), findsOneWidget);

      await tester.tap(find.text('已打开通知权限'));
      await tester.pumpAndSettle();

      final result = await resultFuture;
      expect(result?.openSettings, isFalse);
      expect(result?.dontRemindAgain, isFalse);
    },
  );
}
