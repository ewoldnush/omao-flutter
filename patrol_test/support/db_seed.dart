import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omao_app/core/database/app_database.dart';
import 'package:omao_app/core/database/daos/message_dao.dart';
import 'package:omao_app/features/controller/application/providers/controller_providers.dart';
// app_database.dart 也导出了同名的 Drift 行类型，加前缀区分。
import 'package:omao_app/features/controller/domain/models/device_binding.dart'
    as controller_domain;
import 'package:omao_app/features/message/application/providers/message_providers.dart';
// app_database.dart 也导出了一个 Drift 行类型 Message，必须加前缀区分。
import 'package:omao_app/features/message/domain/models/message.dart' as domain;
import 'package:omao_app/features/message/domain/repositories/message_repository.dart';
import 'package:omao_app/features/resonance/application/providers/player_providers.dart';
import 'package:omao_app/features/resonance/application/providers/resonance_providers.dart';

/// 消息列表的本地数据预置。
///
/// 消息页 UI 读的是 Drift 本地表（`watchMessages`），后端同步是另一条独立链路，
/// 所以直接写库就能得到确定性的列表，不依赖登录态与后端可用性。
abstract final class MessageSeed {
  /// 清空消息表，保证用例之间互不干扰。
  static Future<void> clear(ProviderContainer container) async {
    final db = container.read(appDatabaseProvider);
    await db.delete(db.messages).go();
  }

  /// 先清空再插入 [unread] 条未读 + [read] 条已读，返回插入顺序对应的本地行 id。
  ///
  /// 行 id 即 `message.item.<id>` 锚点的后缀，见 `message_card.dart`。
  static Future<List<int>> seed(
    ProviderContainer container, {
    int unread = 2,
    int read = 1,
    bool longBody = false,
  }) async {
    await clear(container);

    final db = container.read(appDatabaseProvider);
    final ids = <int>[];
    // 时间递减，保证列表顺序稳定且与插入顺序一致。
    final base = DateTime.now();

    for (var i = 0; i < unread + read; i++) {
      final isRead = i >= unread;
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
          isRead: Value(isRead),
        ),
      );
      ids.add(id);
    }

    return ids;
  }

  /// 未读数量的当前值，用于断言「全部已读」的效果。
  static Future<int> unreadCount(ProviderContainer container) {
    return container.read(messageRepositoryProvider).watchUnreadCount().first;
  }

  /// 把消息仓库换成纯本地实现。
  ///
  /// 真实现的构造依赖 `apiClientProvider`，而后者最终读到
  /// `userStorageNotifierProvider.requireValue`。bypass 登录下没有用户，
  /// 该 provider 恒为 AsyncLoading，任何触碰 ApiClient 的调用都会抛
  /// `Bad state: ... requireValue`（消息页点「全部已读」即可复现）。
  ///
  /// 这里只保留本地库读写，语义与真实现一致，同时顺带屏蔽了必然失败的后端同步。
  static Override get localOnly {
    return messageRepositoryProvider.overrideWith((ref) {
      return _LocalOnlyMessageRepository(
        ref.watch(appDatabaseProvider).messageDao,
      );
    });
  }
}

/// 共振（音声 / 合集）的本地数据预置。
///
/// `filePath` 只是一条字符串记录，列表渲染不读取真实文件，因此不需要准备音频资源；
/// 涉及播放的用例（mini player、播放列表）不在此列。
abstract final class ResonanceSeed {
  /// 清空音声、合集与两者的关联。
  static Future<void> clear(ProviderContainer container) async {
    final db = container.read(appDatabaseProvider);
    await db.delete(db.entryCollectionCrossRef).go();
    await db.delete(db.audioCollections).go();
    await db.delete(db.audioEntries).go();
  }

  /// 先清空再插入音声，返回本地行 id（顺序与插入顺序一致）。
  ///
  /// 行 id 即 `resonance.audio.item.<id>` 锚点的后缀。
  ///
  /// [titles] 用于需要验证排序的用例：插入顺序即时间正序，标题则可以刻意打乱，
  /// 这样字母序与时间序的期望结果不同，才能区分排序是否真的生效。
  static Future<List<int>> seedEntries(
    ProviderContainer container, {
    int count = 3,
    List<String>? titles,
    List<String>? filePaths,
  }) async {
    await clear(container);
    return _insertEntries(container, count, titles, filePaths);
  }

  /// 插入一个合集及其 [entryCount] 条音声，返回 (合集 id, 音声 id 列表)。
  ///
  /// 合集 id 即 `resonance.collection.item.<id>` 锚点的后缀。
  static Future<({int collectionId, List<int> entryIds})> seedCollection(
    ProviderContainer container, {
    String title = 'Patrol 测试合集',
    int entryCount = 2,
    List<String>? titles,
  }) async {
    await clear(container);

    final db = container.read(appDatabaseProvider);
    final entryIds = await _insertEntries(container, entryCount, titles, null);

    final collectionId = await db.resonanceDao.insertCollection(
      AudioCollectionsCompanion.insert(title: title),
    );
    await db.resonanceDao.addEntriesToCollection(entryIds, collectionId);

    return (collectionId: collectionId, entryIds: entryIds);
  }

  /// 当前库里的音声，按 id 升序。用于断言重命名、删除等落库结果。
  static Future<List<AudioEntry>> entries(ProviderContainer container) async {
    final rows =
        await container.read(appDatabaseProvider).resonanceDao.getAllEntries();
    return rows.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  /// [collectionId] 里的音声 id，按 id 升序。
  ///
  /// 「加入合集」「从合集移除」「删除音频时连带清理关联」都要查这张关联表，
  /// 光看界面看不出关联到底有没有写进去。
  static Future<List<int>> entryIdsIn(
    ProviderContainer container,
    int collectionId,
  ) async {
    final rows = await container
        .read(appDatabaseProvider)
        .resonanceDao
        .getEntriesForCollection(collectionId);
    return rows.map((row) => row.id).toList()..sort();
  }

  /// 新建一个合集并可选地放入 [entryIds]，**不清库**。
  ///
  /// 与 [seedCollection] 的区别：那个会先清空，只适合「一个合集」的场景；
  /// 要验证「删除音频后各个合集都被清理」这类跨合集行为就得能叠加。
  static Future<int> addCollection(
    ProviderContainer container, {
    required String title,
    List<int> entryIds = const [],
    DateTime? createdAt,
  }) async {
    final dao = container.read(appDatabaseProvider).resonanceDao;
    final collectionId = await dao.insertCollection(
      AudioCollectionsCompanion.insert(
        title: title,
        createdAt:
            createdAt == null ? const Value.absent() : Value(createdAt),
      ),
    );
    if (entryIds.isNotEmpty) {
      await dao.addEntriesToCollection(entryIds, collectionId);
    }
    return collectionId;
  }

  /// 当前库里的合集，按 id 升序。
  ///
  /// 新建 / 重命名 / 删除这类用例要断言的是**落库结果**而非仅仅界面变化，
  /// 而新建出来的合集 id 由数据库分配，只能这样回读。
  static Future<List<AudioCollection>> collections(
    ProviderContainer container,
  ) async {
    final rows =
        await container
            .read(appDatabaseProvider)
            .resonanceDao
            .getAllCollections();
    return rows.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  static Future<List<int>> _insertEntries(
    ProviderContainer container,
    int count,
    List<String>? titles,
    List<String>? filePaths,
  ) async {
    final db = container.read(appDatabaseProvider);
    final ids = <int>[];
    final total = titles?.length ?? count;
    assert(
      filePaths == null || filePaths.length == total,
      'filePaths 的数量必须与预置音声数量一致',
    );

    // createdAt 的默认值 currentDateAndTime 在 SQLite 里是**秒级**时间戳，
    // 同一秒内插入的几条完全相同，按时间排序就退化成未定义顺序。
    // 显式拉开间隔，让「插入顺序 == 时间正序」成立且稳定。
    final base = DateTime(2026, 1, 1);

    for (var i = 0; i < total; i++) {
      final id = await db.resonanceDao.insertEntry(
        AudioEntriesCompanion.insert(
          createdAt: Value(base.add(Duration(minutes: i))),
          title: titles?[i] ?? '测试音声 ${i + 1}',
          // 列表类用例不触碰文件系统，默认用不存在的路径即可；播放用例传入
          // MediaFixtures 生成的真实 WAV 路径，才会实际交给 just_audio 解码。
          filePath: filePaths?[i] ?? '/patrol/test/audio_${i + 1}.mp3',
          durationMs: const Value(60000),
        ),
      );
      ids.add(id);
    }

    return ids;
  }
}

/// 控制器的设备绑定预置。
///
/// `/controller` 实际渲染的是 `ControllerEntryScreen`：它 watch
/// [activeDeviceBindingProvider]，绑定为空时给的是 `FirstConnectionScreen`
/// 而不是 `ControllerScreen`。所以要测控制器页，必须先有一条激活的绑定。
///
/// 绑定只是本地一行记录，写它**不会**触发任何蓝牙调用——真正碰 FlutterBluePlus
/// 的只有 `startScan()`，而那只由点击连接按钮触发。
abstract final class ControllerSeed {
  static const deviceId = 'patrol-fake-device';
  static const deviceName = 'OMAO Patrol';

  /// 写入一条激活的设备绑定，让控制器页可达。
  ///
  /// 设备并未真的连上：连接状态由 `BleConnectionManager` 决定，这里不碰它，
  /// 因此页面会稳定停在「设备未连接」，正是用例要断言的状态。
  static Future<void> seedBinding(ProviderContainer container) async {
    // 与真实连接成功后的写入完全同路径（见 controller_connection_flow
    // `_connectToDevice`），只是不调 manager.connect() 也不上报后端。
    // saveDeviceBinding 内部已先 deactivateAllBindings，无需在外面重复。
    await container
        .read(controllerRepositoryProvider)
        .saveDeviceBinding(
          controller_domain.DeviceBinding(
            deviceId: deviceId,
            deviceName: deviceName,
            boundAt: DateTime(2026, 1, 1),
          ),
        );
    // provider 是 Future 型且已被 entry screen watch，不失效就还是旧的 null。
    container.invalidate(activeDeviceBindingProvider);
  }

  /// 清理当前测试用户的设备绑定，让 `/controller` 进入首次连接页。
  static Future<void> clearBinding(ProviderContainer container) async {
    await container.read(controllerRepositoryProvider).deactivateAllBindings();
    container.invalidate(activeDeviceBindingProvider);
  }
}

class _LocalOnlyMessageRepository implements MessageRepository {
  _LocalOnlyMessageRepository(this._dao);

  final MessageDao _dao;

  @override
  Future<void> syncMessages({DateTime? planSendTime}) async {}

  @override
  Future<List<domain.Message>> getMessages() async {
    final rows = await _dao.getAllMessages();
    return rows.map(_toDomain).toList();
  }

  @override
  Stream<List<domain.Message>> watchMessages() {
    return _dao.watchAllMessages().map((rows) => rows.map(_toDomain).toList());
  }

  @override
  Future<void> markAsRead(int id) => _dao.markAsRead(id);

  @override
  Future<void> markAllAsRead() => _dao.markAllAsRead();

  @override
  Stream<int> watchUnreadCount() => _dao.watchUnreadCount();

  domain.Message _toDomain(Message row) {
    return domain.Message(
      id: row.id,
      title: row.title,
      body: row.body,
      createdAt: row.createdAt,
      isRead: row.isRead,
    );
  }
}

/// 播放列表的运行时预置。
///
/// 播放列表**不落库**：`PlaylistService` 是纯内存状态（见其类注释），
/// 所以不能像音声列表那样写 Drift，只能调服务本身。
abstract final class PlaylistSeed {
  /// 预置音声并把它们加进当前播放列表，返回列表项的 uid（顺序与加入顺序一致）。
  ///
  /// uid 是每次运行随机生成的 v4，无法写死，锚点后缀只能这样回读。
  ///
  /// 不碰任何播放接口：`addEntry` 只改内存状态，而 `playEntry` 一类会走到
  /// `setSource` 去读真实文件，预置的假路径必然失败。
  static Future<List<String>> seed(
    ProviderContainer container, {
    int count = 3,
    List<String>? filePaths,
  }) async {
    final entryIds = await ResonanceSeed.seedEntries(
      container,
      count: count,
      filePaths: filePaths,
    );

    // 走仓库而不是直接读 DAO：DAO 返回的是 Drift 行类型，与播放列表要的领域模型
    // 同名但不同类；仓库还会顺带解析文件路径，与 UI 拿到的对象保持一致。
    final entries =
        await container.read(resonanceRepositoryProvider).getAllEntries();

    // playlistStream 是广播流：必须先实例化 notifier 让它订阅上，
    // 否则下面这几次发射没有听众，mini player 的 currentEntry 会一直是 null。
    container.read(playerStateNotifierProvider);
    final notifier = container.read(playerStateNotifierProvider.notifier);

    // getAllEntries 不保证顺序，按预置顺序重排后再加入。
    final byId = {for (final entry in entries) entry.id: entry};
    for (final id in entryIds) {
      final entry = byId[id];
      if (entry != null) {
        notifier.addToCurrentPlaylist(entry);
      }
    }

    return container
        .read(playlistServiceProvider)
        .currentPlaylist
        .items
        .map((item) => item.uid)
        .toList();
  }

  /// 当前播放项的 uid。
  ///
  /// 删除**当前项**时 `removeFromPlaylist` 会自动切到下一首，进而走
  /// `setSource` 去读真实文件，预置的假路径必然抛「音频文件 不存在」。
  /// 用例要用它避开当前项。
  static String? currentUid(ProviderContainer container) {
    return container
        .read(playlistServiceProvider)
        .currentPlaylist
        .currentItem
        ?.uid;
  }
}
