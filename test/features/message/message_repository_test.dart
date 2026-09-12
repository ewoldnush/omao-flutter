import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart' as db;
import 'package:omao_app/core/network/api_client.dart';
import 'package:omao_app/features/message/data/message_repository_impl.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late MessageRepositoryImpl repository;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
    repository = MessageRepositoryImpl(
      database.db.messageDao,
      ApiClient(Dio()),
    );
  });

  tearDown(() => resources.dispose());

  test('message.mark-read.persists', () async {
    final unreadId = await _insertMessage(database, title: '未读消息');
    await _insertMessage(database, title: '已读消息', isRead: true);

    await repository.markAsRead(unreadId);

    final messages = await repository.getMessages();
    expect(
      messages.singleWhere((message) => message.id == unreadId).isRead,
      isTrue,
    );
    expect(await repository.watchUnreadCount().first, 0);
  });

  test('message.mark-all.clears-unread-count', () async {
    await _insertMessage(database, title: '第一条未读');
    await _insertMessage(database, title: '第二条未读');
    await _insertMessage(database, title: '已读消息', isRead: true);

    await repository.markAllAsRead();

    final messages = await repository.getMessages();
    expect(messages, hasLength(3));
    expect(messages.every((message) => message.isRead), isTrue);
    expect(await repository.watchUnreadCount().first, 0);
  });
}

Future<int> _insertMessage(
  TestDatabase database, {
  required String title,
  bool isRead = false,
}) {
  return database.db.messageDao.insertMessage(
    db.MessagesCompanion.insert(
      title: title,
      body: '$title 内容',
      createdAt: Value(DateTime(2026, 1, 1)),
      isRead: Value(isRead),
    ),
  );
}
