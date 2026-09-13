import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/database/daos/message_dao.dart';
import 'package:omao_app/features/message/application/providers/message_providers.dart';
import 'package:omao_app/features/message/domain/models/message.dart' as domain;
import 'package:omao_app/features/message/domain/repositories/message_repository.dart';

/// 消息域的本地数据预置与只读本地仓库替身。
abstract final class MessageSeed {
  static Future<void> clear(ProviderContainer container) async {
    final db = container.read(appDatabaseProvider);
    await db.delete(db.messages).go();
  }

  static Future<List<int>> seed(
    ProviderContainer container, {
    int unread = 2,
    int read = 1,
    bool longBody = false,
  }) async {
    await clear(container);
    final db = container.read(appDatabaseProvider);
    final ids = <int>[];
    final base = DateTime.now();
    for (var i = 0; i < unread + read; i++) {
      final id = await db.messageDao.insertMessage(
        MessagesCompanion.insert(
          title: '测试消息 ${i + 1}',
          body:
              longBody
                  ? List.filled(
                    80,
                    '这是第 ${i + 1} 条用于 Patrol 回归测试的本地消息。',
                  ).join('\n')
                  : '这是第 ${i + 1} 条用于 Patrol 回归测试的本地消息。',
          createdAt: Value(base.subtract(Duration(minutes: i))),
          isRead: Value(i >= unread),
        ),
      );
      ids.add(id);
    }
    return ids;
  }

  static Future<int> unreadCount(ProviderContainer container) =>
      container.read(messageRepositoryProvider).watchUnreadCount().first;

  /// 读回当前消息列表，供预置后的业务断言复用。
  static Future<List<domain.Message>> readback(ProviderContainer container) =>
      container.read(messageRepositoryProvider).getMessages();

  static Override get localOnly => messageRepositoryProvider.overrideWith(
    (ref) =>
        _LocalOnlyMessageRepository(ref.watch(appDatabaseProvider).messageDao),
  );
}

class _LocalOnlyMessageRepository implements MessageRepository {
  _LocalOnlyMessageRepository(this._dao);
  final MessageDao _dao;
  @override
  Future<void> syncMessages({DateTime? planSendTime}) async {}
  @override
  Future<List<domain.Message>> getMessages() async =>
      (await _dao.getAllMessages()).map(_toDomain).toList();
  @override
  Stream<List<domain.Message>> watchMessages() =>
      _dao.watchAllMessages().map((rows) => rows.map(_toDomain).toList());
  @override
  Future<void> markAsRead(int id) => _dao.markAsRead(id);
  @override
  Future<void> markAllAsRead() => _dao.markAllAsRead();
  @override
  Stream<int> watchUnreadCount() => _dao.watchUnreadCount();
  domain.Message _toDomain(Message row) => domain.Message(
    id: row.id,
    title: row.title,
    body: row.body,
    createdAt: row.createdAt,
    isRead: row.isRead,
  );
}
