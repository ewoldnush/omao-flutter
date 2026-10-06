import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/message/application/providers/message_providers.dart';
import 'package:omao_app/features/message/domain/models/message.dart';
import 'package:omao_app/features/message/presentation/screens/message_detail_screen.dart';

void main() {
  testWidgets('message.detail.internal-app-bar-keeps-background-fullscreen', (
    tester,
  ) async {
    await _pumpDetail(tester);

    expect(find.text('消息'), findsOneWidget);
    expect(find.bySemanticsIdentifier('message.detail.title'), findsOneWidget);
    expect(find.bySemanticsIdentifier('message.detail.scroll'), findsOneWidget);
    expect(find.text('正文内容'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('message.detail.back-and-title-keep-semantics', (tester) async {
    await _pumpDetail(tester);

    expect(find.bySemanticsIdentifier('message.detail.title'), findsOneWidget);
    expect(find.bySemanticsIdentifier('message.detail.scroll'), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsOneWidget);
  });
}

Future<void> _pumpDetail(WidgetTester tester) async {
  final message = Message(
    id: 1,
    title: '测试消息',
    body: '正文内容',
    createdAt: DateTime(2026, 1, 1),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        watchMessagesProvider.overrideWith((ref) => Stream.value([message])),
      ],
      child: const MaterialApp(home: MessageDetailScreen(messageId: 1)),
    ),
  );
  await tester.pump();
}
