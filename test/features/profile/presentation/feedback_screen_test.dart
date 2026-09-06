import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/features/profile/application/providers/profile_providers.dart';
import 'package:omao_app/features/profile/presentation/screens/feedback_screen.dart';

import '../../../support/fake_profile_repository.dart';

void main() {
  testWidgets('profile.feedback.blank-content-keeps-submit-disabled', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_app(FakeProfileRepository()));

    expect(
      tester
          .getSemantics(find.bySemanticsLabel('提交'))
          .hasFlag(SemanticsFlag.isEnabled),
      isFalse,
    );
    semantics.dispose();
  });

  testWidgets('profile.feedback.submits-trimmed-content-and-returns', (
    tester,
  ) async {
    String? submitted;
    await tester.pumpWidget(
      _app(
        FakeProfileRepository(
          onSubmitFeedback: (content) async => submitted = content,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '  很喜欢这个应用  ');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('提交'));
    await tester.pump();

    expect(submitted, '很喜欢这个应用');
    expect(find.text('感谢您的反馈'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('profile.feedback.failure-restores-submit-action', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        FakeProfileRepository(
          onSubmitFeedback: (_) => Future<void>.error(StateError('offline')),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '问题描述');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('提交'));
    await tester.pump();

    expect(find.textContaining('提交失败:'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('提交'))
          .hasFlag(SemanticsFlag.isEnabled),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 2));
  });
}

Widget _app(FakeProfileRepository repository) {
  return ProviderScope(
    overrides: [profileRepositoryProvider.overrideWith((ref) => repository)],
    child: const MaterialApp(home: FeedbackScreen()),
  );
}
