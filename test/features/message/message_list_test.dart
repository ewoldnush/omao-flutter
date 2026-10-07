import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/message/application/providers/message_providers.dart';
import 'package:omao_app/features/message/domain/models/message.dart';
import 'package:omao_app/features/message/domain/repositories/message_repository.dart';
import 'package:omao_app/features/message/presentation/screens/message_list_screen.dart';
import 'package:omao_app/shared/widgets/omao_app_bar.dart';

void main() {
  testWidgets('message.list.empty-renders-empty-state', (tester) async {
    await _pumpList(tester, const []);

    expect(find.text('暂无系统消息'), findsOneWidget);

    await _pumpList(tester, [
      Message(
        id: 1,
        title: '欢迎使用',
        body: '这是一条系统消息',
        createdAt: DateTime(2026, 1, 1),
      ),
    ]);

    expect(find.text('暂无系统消息'), findsNothing);
    expect(find.text('欢迎使用'), findsOneWidget);
    expect(find.text('这是一条系统消息'), findsOneWidget);
  });

  testWidgets('message.list.app-bar.has-actions-without-title-or-back', (
    tester,
  ) async {
    final repository = _MessageRepositoryFake(const []);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [messageRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(body: MessageListScreen(isActive: false)),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(OmaoAppBar), findsOneWidget);
    expect(find.bySemanticsIdentifier('common.back'), findsNothing);
    expect(find.bySemanticsIdentifier('message.mark-all-read'), findsOneWidget);

    await tester.tap(find.bySemanticsIdentifier('message.mark-all-read'));
    expect(repository.markAllAsReadCalls, 1);
  });
}

Future<void> _pumpList(WidgetTester tester, List<Message> messages) async {
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey(messages.isEmpty),
      overrides: [
        messageRepositoryProvider.overrideWithValue(
          _MessageRepositoryFake(messages),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(body: MessageListScreen(isActive: false)),
      ),
    ),
  );
  await tester.pump();
}

class _MessageRepositoryFake implements MessageRepository {
  _MessageRepositoryFake(this.messages);

  final List<Message> messages;
  int markAllAsReadCalls = 0;

  @override
  Future<List<Message>> getMessages() async => messages;

  @override
  Future<void> markAllAsRead() async {
    markAllAsReadCalls++;
  }

  @override
  Future<void> markAsRead(int id) async {}

  @override
  Future<void> syncMessages({DateTime? planSendTime}) async {}

  @override
  Stream<List<Message>> watchMessages() => Stream.value(messages);

  @override
  Stream<int> watchUnreadCount() => Stream.value(0);
}
