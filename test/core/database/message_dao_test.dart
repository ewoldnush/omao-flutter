import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omao_app/core/database/app_database.dart';

import '../../support/test_database.dart';
import '../../support/test_resources.dart';

void main() {
  late TestDatabase database;
  late TestResources resources;

  setUp(() {
    resources = TestResources();
    database = resources.own(TestDatabase(), (database) => database.close());
  });

  tearDown(() => resources.dispose());

  group('core.database.message', () {
    test('list.orders-and-watches', () async {
      final olderId = await _insertMessage(
        database,
        title: '较早消息',
        createdAt: DateTime(2026, 1, 1),
      );
      final newerId = await _insertMessage(
        database,
        title: '较新消息',
        createdAt: DateTime(2026, 1, 2),
      );

      expect(
        (await database.db.messageDao.getAllMessages()).map(
          (message) => message.id,
        ),
        [newerId, olderId],
      );
      final listEmissions =
          database.db.messageDao.watchAllMessages().take(2).toList();
      final unreadEmissions =
          database.db.messageDao.watchUnreadCount().take(2).toList();

      await database.db.messageDao.markAsRead(olderId);

      expect(
        (await listEmissions).last
            .singleWhere((message) => message.id == olderId)
            .isRead,
        isTrue,
      );
      expect(await unreadEmissions, [2, 1]);
    });

    test('server-id.lookup-deduplicates-and-empty-returns-empty', () async {
      final first = await _insertMessage(
        database,
        title: '服务端一',
        createdAt: DateTime(2026, 1, 1),
        serverId: 10,
      );
      final second = await _insertMessage(
        database,
        title: '服务端二',
        createdAt: DateTime(2026, 1, 2),
        serverId: 20,
      );

      expect(await database.db.messageDao.getMessagesByServerIds([]), isEmpty);
      expect(
        (await database.db.messageDao.getMessagesByServerIds([
          20,
          10,
          20,
        ])).map((message) => message.id),
        containsAll([first, second]),
      );
    });
  });
}

Future<int> _insertMessage(
  TestDatabase database, {
  required String title,
  required DateTime createdAt,
  int? serverId,
}) {
  return database.db.messageDao.insertMessage(
    MessagesCompanion.insert(
      title: title,
      body: '$title 内容',
      createdAt: Value(createdAt),
      serverId: Value(serverId),
    ),
  );
}
