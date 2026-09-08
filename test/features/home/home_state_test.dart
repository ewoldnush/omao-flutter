import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/features/message/application/providers/message_providers.dart';
import 'package:omao_app/features/message/domain/models/message.dart';
import 'package:omao_app/features/message/domain/repositories/message_repository.dart';
import 'package:omao_app/shared/widgets/omao_tab_bar.dart';

void main() {
  testWidgets('home.message-count.reflects-unread', (tester) async {
    final repository = _MessageRepositoryFake();
    addTearDown(repository.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [messageRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(home: _UnreadTabBar()),
      ),
    );
    await tester.pump();
    repository.unreadCounts.add(0);
    await tester.pump();

    expect(find.bySemanticsLabel('消息'), findsOneWidget);

    repository.unreadCounts.add(3);
    await tester.pump();
    await tester.pump();

    expect(find.bySemanticsLabel('消息，3 条未读'), findsOneWidget);
  });
}

class _UnreadTabBar extends ConsumerWidget {
  const _UnreadTabBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: OmaoTabBar(
          currentIndex: 0,
          unreadCount: ref.watch(unreadMessageCountProvider).valueOrNull ?? 0,
          onTap: (_) {},
        ),
      ),
    );
  }
}

class _MessageRepositoryFake implements MessageRepository {
  final unreadCounts = StreamController<int>.broadcast();

  void dispose() => unreadCounts.close();

  @override
  Future<List<Message>> getMessages() async => const [];

  @override
  Future<void> markAllAsRead() async {}

  @override
  Future<void> markAsRead(int id) async {}

  @override
  Future<void> syncMessages({DateTime? planSendTime}) async {}

  @override
  Stream<List<Message>> watchMessages() => Stream.value(const []);

  @override
  Stream<int> watchUnreadCount() => unreadCounts.stream;
}
