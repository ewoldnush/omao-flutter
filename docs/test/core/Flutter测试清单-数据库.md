# Flutter测试清单-Resonance

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、基础测试


### 2.1 数据库基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.database.user.isolates-records` | 不同用户的数据库、存储路径和查询结果互不串数据 | Service + 独立真实 SQLite | ✅ | `test/core/storage/user_storage_service_test.dart` |
| `core.database.waveform.save.persists-keyframes` | 写入波形主记录和关键帧后可按 id/频道完整读回，关键帧按时间排序 | DAO + 内存 Drift | ✅ | `test/core/database/controller_dao_test.dart` |
| `core.database.waveform.delete.cleans-dependents` | 删除波形后关键帧与常用槽位均不得残留，避免后续读到失效关联数据 | DAO/Repository + 内存 Drift | ✅ | 同上 |
| `core.database.usage-log.sync-state-and-empty-ids` | 使用日志按开始时间读取未同步记录；标记同步、批量删除仅影响指定 ID，空 ID 不产生写入或误删 | DAO + 内存 Drift | ✅ | `test/core/database/controller_dao_test.dart` |
| `core.database.resonance.entry.write-read.persists` | 写入、更新、按 id/ids 查询及删除音频条目后，字段与返回结果一致；空 ids 查询或删除不产生记录或异常 | DAO + 内存 Drift | ✅ | `test/core/database/resonance_dao_test.dart` |
| `core.database.resonance.entry.watch.emits-current-records` | 音频条目新增、更新和删除后，`watchAllEntries` 发出与当前记录一致的列表 | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.resonance.collection.membership.orders-and-deduplicates` | 合集添加单个或批量条目时保留加入顺序、忽略重复关联；重排后读回顺序正确，空批量不产生关联 | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.resonance.collection.watch.emits-current-records` | 合集新增、更新和删除后，`watchAllCollections` 发出与当前记录一致的列表 | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.resonance.entry.delete-completely.cleans-relations` | 批量彻底删除音频条目后，合集关联、播放列表项、字幕、信号文件和台本文件均不残留；空 ids 不误删其他数据 | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.message.list.orders-and-watches` | 消息按创建时间倒序读回；新增、更新或删除读状态后，消息列表与未读数 stream 发出正确结果 | DAO + 内存 Drift | ✅ | `test/core/database/message_dao_test.dart` |
| `core.database.message.server-id.lookup-deduplicates-and-empty-returns-empty` | 按服务端消息 ID 查询时忽略重复输入并返回匹配本地记录；空输入直接返回空列表 | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.story.progress.upsert.replaces-existing` | 同一角色和剧情重复保存进度时原地更新而不新增重复行；不同角色或剧情互不覆盖 | DAO + 内存 Drift | ✅ | `test/core/database/story_dao_test.dart` |
| `core.database.story.checkpoint.upsert-orders-and-unlocks` | 同一剧情和 checkpoint 重复保存时原地更新；读取按 checkpoint 行 id 排序，解锁只改写指定 checkpoint | DAO + 内存 Drift | ✅ | 同上 |
| `core.database.user.preference.upsert.replaces-value` | 同一偏好 key 重复保存后读回最新值；不存在 key 返回空值 | DAO + 内存 Drift | ✅ | `test/core/database/user_dao_test.dart` |
| `core.database.device-binding.upsert-logical-device.preserves-other-products` | 保存 ONE 后保存 MIO 时两条 resolved binding 都保持 active；更新 ONE 只更新其逻辑设备行，按逻辑设备停用和带 write token 的条件删除均不得影响 MIO | DAO + 内存 Drift | 🟡 | 同上 |
| `core.database.device-binding.delete-logical-device.preserves-other-products` | 定向删除 ONE 的 logicalDeviceId 后，ONE 不可再读；MIO binding 必须仍可按自身 logicalDeviceId 读回 | DAO + 内存 Drift | 🟡 | 同上 |
| `core.database.device-binding.identity-fields.persist` | resolved binding 必须完整读回 legacy deviceId、logicalDeviceId、平台设备 ID、序列号、profileId 与 write token | DAO + 内存 Drift | 🟡 | 同上 |
| `core.database.device-binding.compatibility-read.ignores-legacy` | 过渡期旧单 binding 读取 API 只能返回最近的 resolved binding，不得因较新的 legacy 行把不确定身份暴露给旧调用方 | DAO + 内存 Drift | 🟡 | 同上 |
| `core.database.migration.v14-to-v15.device-binding-preserves-legacy` | v14 无法确认身份的旧行必须保留为 legacy；不得补造 logicalDeviceId 或作为恢复候选 | Migration + 真实 SQLite | 🟡 | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v14-to-v15.device-binding-creates-missing-table` | 旧库缺失 `device_bindings` 时，迁移必须创建包含 profile、identity status、write token 的 v15 当前表 | Migration + 真实 SQLite | 🟡 | 同上 |
| `core.database.migration.v14-to-v15.device-binding-restores-profile-serial` | 旧行同时拥有 profileId 和 serialNumber 时，迁移必须恢复确定的 `profileId:serialNumber` logicalDeviceId 并标记 resolved | Migration + 真实 SQLite | 🟡 | 同上 |
| `core.database.migration.v14-to-v15.device-binding-preserves-identity-conflict` | profileId + serialNumber 推导出的身份已被另一 resolved 行占用时，冲突旧行必须保留为 legacy，不能静默合并或覆盖 resolved 行 | Migration + 真实 SQLite | 🟡 | 同上 |
| `core.database.migration.v14-to-v15.device-binding-normalizes-empty-identity` | 空串或仅空白 logicalDeviceId 必须归一为 null legacy；多条此类旧行迁移不得违反 resolved 唯一索引 | Migration + 真实 SQLite | 🟡 | 同上 |
| `core.database.migration.v14-to-v15.device-binding-enforces-logical-uniqueness` | 升级后 SQLite partial unique index 必须拒绝同一非空 logicalDeviceId 的第二条记录，确保并发/外部写入不能制造重复 resolved binding | Migration + 真实 SQLite | 🟡 | 同上 |
| `core.database.schema.v15.device-binding-enforces-logical-uniqueness` | 新建 v15 用户库也必须安装 logicalDeviceId 唯一索引；不能仅在升级路径具备该约束 | Schema + 内存 Drift | 🟡 | 同上 |
| `core.database.schema.v15.pre-release-repairs-scoped-waveform-key-uniqueness` | 对已被预发布包标记为 v15、但仍使用全局 `waveform_key` 唯一约束的数据库，启动时在保持 `user_version = 15` 的前提下修复为 `(configuration_scope, waveform_key)`；ONE 与 MIO 可保留同一官方 key，既有 ONE 波形、关键帧和收藏槽位不得丢失。 | Migration + 真实 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v8-to-v10.completes-compatible-partial-v9-schema` | 旧安装已正确存在部分 v9 列时不重复 add column，只补缺失列和唯一索引；既有 v9 字段值、波形关联数据保持，重开幂等 | Migration + 真实 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v8-to-v9.schema-failure-rolls-back-before-retry` | v8→v9 结构升级遇到不兼容的同名唯一索引时，新增列必须整体回滚，schema 和波形关联数据保持 v8；修复旧索引后可重新升级 | Migration + 真实 SQLite + 故障 schema | ✅ | 同上 |
| `core.database.migration.v1-to-v14.initializes-controller-cards` | 按 v1 迁移边界构造的历史 schema 直升 v14 后，官方波形目录与默认常用槽位可完成初始化；摇摆、震动两个频道均能读出可展示的波形和常用槽位 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v2-to-v14.initializes-controller-cards` | 按 v2 迁移边界构造的历史 schema 直升 v14 后，官方波形目录与默认常用槽位可完成初始化；摇摆、震动两个频道均能读出可展示的波形和常用槽位 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v3-to-v14.initializes-controller-cards` | 按 v3 迁移边界构造的历史 schema 直升 v14 后，官方波形目录与默认常用槽位可完成初始化；摇摆、震动两个频道均能读出可展示的波形和常用槽位 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v4-to-v14.initializes-controller-cards` | 按 v4 迁移边界构造的历史 schema 直升 v14 后，官方波形目录与默认常用槽位可完成初始化；摇摆、震动两个频道均能读出可展示的波形和常用槽位 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v5-to-v14.initializes-controller-cards` | 按 v5 迁移边界构造的历史 schema 直升 v14 后，官方波形目录与默认常用槽位可完成初始化；摇摆、震动两个频道均能读出可展示的波形和常用槽位 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v6-to-v14.initializes-controller-cards` | v6 历史官方行无同频道同名 bundled 项时删除；同页后方可匹配的历史官方槽位应映射到重建后的 bundled 官方 id 并前移补位；摇摆、震动卡片均可加载 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v7-to-v14.initializes-controller-cards` | v7 历史官方行无同频道同名 bundled 项时删除；同页后方可匹配的历史官方槽位应映射到重建后的 bundled 官方 id 并前移补位；摇摆、震动卡片均可加载 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v14.initializes-controller-cards` | 线上 v8 真实 schema 升级后，无 bundled 对应项的旧官方槽位清除；`isBuiltIn=false` 的明确自定义波形及其槽位保留，并在原页内向前补齐；持久化层兼容历史 `waveforms.created_at` 无默认值结构 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v14.cloud-apply-new-custom-writes-timestamps` | 线上 v8 真实 schema 升级后，用户选择使用远端自定义配置且本地不存在该波形时，必须显式写入创建/更新时间；波形、关键帧与槽位原子落库，不依赖历史表默认值 | Migration + 真实 SQLite + Repository | ✅ | 同上 |

## 三、数据库升级测试

### 3.1 官方预设波形更新

> **现行口径（v15）**：下方早期 v10–v14 条目是历史设计记录，不可用于判断当前自动化覆盖。当前代码将官方身份收敛、错误历史官方项清理和槽位修复统一放在 v15 升级事务；页面初始化不会重建既有官方目录，用户库打开也不会按名称清理波形。

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.database.schema.v15.fresh-database-rejects-unsupported-controller-channels` | 新库拒绝未知频道，并验证 v15 最终控制器 schema 生效。 | Schema + 真实 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v1-to-v14.initializes-controller-cards` 至 `v7-to-v14...` | 参数化构造 v1–v7 历史库并直升当前 v15；验证双频道目录和默认槽位可读。源码保留历史组名，实际断言版本为 15。 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v14.preserves-legacy-records`、`cleans-known-invalid-waveforms` | v8 直升 v15 时，不可映射历史官方项及已知错误官方预设被清除；custom 保留、获得 `custom:` key，槽位仍有效。 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v14-compatibility.*` | 覆盖部分 v9 schema、重复官方身份、异常索引及迁移失败后重试，最终满足 v15 key/约束契约。 | Migration + 真实 SQLite + 故障 schema | ✅ | 同上 |
| `core.database.migration.v12-to-v14.*`、`v13-to-v14.*` | 覆盖直升 v15 时的错误 CHECK/外键/索引/触发器、脏频道、关键帧、孤儿和跨频道槽位，以及事务回滚与修复后重试。 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.v15-removes-empty-name-waveforms-and-their-child-references` | v13 直升 v15 时，名称为空或仅含空白的历史波形必须删除；其 `waveform_keyframes` 与 `favorite_slots` 引用均不得遗留。 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.storage.user-root.opening-storage-keeps-same-named-custom-waveform` | 重开用户库后，同频道同名 `custom` 波形仍存在；防止重新引入按名称的启动期删除。 | Storage service + 真实 SQLite | ✅ | `test/core/storage/user_storage_service_test.dart` |

- 已有 officialKey 官方预设更新
  - 新版启动并执行 initializeOfficialCatalog() 时，写入并校验 bundledContentRevision 。
  - 已能识别到 officialKey 的旧官方预设，只要其 contentRevision < 2，就会按 officialKey 原地更新：波形名称、时长、间隔、关键帧等官方内容都会被新版内置目录覆盖。
  - 保留原数据库 id，所以常用槽位仍指向同一条记录，不会因更新而断引用。
  - 用户自定义波形不受影响。
  - 已有常用槽位也不会被重新初始化；默认槽位仅在该通道完全没有槽位且没有“空配置标记”时补入。
- 无 officialKey 上古版本官方预设更新
  - 如果该记录是内置波形、频道相同、名称也与新版某个官方预设完全相同：
    1. 先补上新版对应的 officialKey；
    2. 将 contentRevision 置空；
    3. 随后按新版目录版本升级，因此官方内容会被覆盖为新版预设。
  - 如果名称不再相同、频道不匹配，或它不是内置波形：
    - 不会被认定为同一个官方预设，也不会强制覆盖；
    - 新版会插入自己的带 officialKey 的官方预设；
    - 旧记录保留，可能形成一条“历史遗留官方/自定义样式”的重复波形。
- 数据库 v10 会一次性清理已知历史脏数据，实际删除：
  - 摇摆：丝绒摩挲、耳鬓厮磨
  - 震动：深海潜流




| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.database.migration.v8-to-v10.preserves-legacy-records` | 以 `fcb2db1d33ff2ed5808b5f1b507cf8f5b9056f10` 对应的线上 v8 真实 schema 升级至当前 v10 后，既有波形、关键帧与常用槽位可完整读回；历史行的 `kind` 默认 `official`，`officialKey` 与 `contentRevision` 保持 `null`；历史自定义行保留 `isBuiltIn: false` 并经兼容语义识别为 custom；关闭再打开数据库后数据和 schema 保持稳定 | Migration + 真实 SQLite + Repository | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v8-to-v10.enforces-official-key-uniqueness` | 线上 v8 真实 schema 升级至当前 v10 后，`officialKey` 唯一索引存在且拒绝重复的非空值；多个历史 `null` 值仍可保留 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v8-to-v12.deduplicates-official-key-before-index` | 升级前已存在重复非空 `officialKey` 的异常部分 v9 schema，创建唯一索引前按更新时间、id 保留最新行，重定向槽位并删除其余关键帧/主记录 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v12-to-v13.repairs-controller-schema` | 数据库已标记 v12 但控制器表缺少 v9 身份列、`favorite_slots` 表缺失、官方 key 索引错误且存在写入阻断 trigger 时，升级须修复结构、清理残留 trigger、保留可验证自定义数据，并允许官方目录与卡片恢复加载 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v12-to-v13.repairs-controller-index-and-trigger` | 数据库已标记 v12 且三表存在，但 `officialKey` 索引错误、存在重复 key 及残留 waveform trigger 时，升级须删除异常 schema 对象、按时间/id 去重并重定向槽位，之后官方目录可写入 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v12-to-v13.rebuilds-incompatible-waveform-schema` | 数据库已标记 v12、三表均存在，但 `kind` 列定义错误或 `waveforms` 带异常表级唯一约束时，升级须重建三表并仅保留可验证自定义波形、关键帧与槽位 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v8-to-v13.removes-residual-controller-trigger-before-migration` | 初始 v8 库带有会拒绝波形写入的残留 trigger 时，任何 v9 前迁移写入前须仅清理三张控制器表的 trigger；升级完成后官方目录和双通道卡片可加载 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-nonprimary-waveform-id-foreign-key` | 数据库已标记 v13、子表表面上引用 `waveforms(id)`，但 `waveforms.id` 不再是主键/唯一键时，升级须重建控制器表；官方目录写入关键帧不得发生 `foreign key mismatch` | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.normalizes-controller-foreign-key-actions` | 数据库已标记 v13 且控制器子表外键被改为 `ON DELETE CASCADE` 等非标准动作时，升级须恢复当前 `NO ACTION` 语义 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.normalizes-favorite-slot-foreign-key-actions` | 已标记 v13 的 `favorite_slots` 外键带有非标准更新/删除动作时，升级恢复 `NO ACTION` 语义 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.adds-missing-v9-identity-columns-without-rebuilding` | v13 的三张控制器表及关联均正确、但 `kind`、`official_key`、`content_revision` 缺失时，仅补齐身份列和官方 key 索引；既有自定义 id、关键帧与槽位不重建、不丢失 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.normalizes-controller-foreign-key-update-actions` | `waveform_keyframes` 或 `favorite_slots` 外键为 `ON UPDATE CASCADE`、`SET NULL` 等非标准更新动作时，升级重建并恢复 `NO ACTION` | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-missing-controller-foreign-key` | 任一控制器子表缺失 `waveforms(id)` 外键时，升级重建三表、保留有效自定义数据并恢复可用目录 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-wrong-controller-foreign-key-target` | 任一控制器子表的 `waveform_id` 外键指向错误表或列时，升级重建三表并恢复指向 `waveforms(id)` 的标准外键 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-missing-or-wrong-controller-unique-indexes` | 关键帧 `(waveform_id,time_ms)` 或槽位 `(channel,page,slot_index)` 唯一索引缺失、字段顺序错误或多出字段时，升级重建并恢复标准唯一约束 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-wrong-controller-unique-indexes` | 关键帧或槽位仅存在字段顺序错误、字段数不匹配的唯一索引时，升级必须识别为不兼容并重建为标准唯一约束 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.removes-child-table-triggers-before-rebuild` | `waveform_keyframes` 或 `favorite_slots` 残留写入 trigger 时，升级在结构重建前清除 trigger，后续保留数据与官方目录初始化可写入 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.recreates-multiple-missing-controller-tables` | `waveform_keyframes`、`favorite_slots` 同时缺失或与 `waveforms` 一同缺失时，升级创建完整三表及索引；官方目录可正常初始化 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-controller-schema-missing-channel-check-constraints` | v13 控制器表缺少 `channel IN ('swing', 'vibration')` 的 `CHECK` 约束时，升级必须重建三张控制器表以补齐约束，并保留有效自定义波形、关键帧与槽位 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-when-only-favorite-slot-channel-check-is-missing` | 即使仅 `favorite_slots.channel` 缺少频道 `CHECK`，升级也必须识别为不兼容、完整重建控制器表并保留有效槽位，不能误判为兼容而遗漏约束 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-when-only-waveform-channel-check-is-missing` | 即使仅 `waveforms.channel` 缺少频道 `CHECK`，升级也必须识别为不兼容、完整重建控制器表并保留有效槽位，不能误判为兼容而遗漏约束 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.cleans-unsupported-channel-data-with-compatible-check-constraints` | 即使 v13 两张表已带频道 `CHECK`，但外部写库曾临时忽略该约束而留下未知频道波形、关键帧和槽位，升级无需重建也必须清理未知波形及引用，并让保留槽位前移 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.cleans-unsupported-slot-channel-pointing-to-supported-waveform` | 即使未知频道槽位引用的是合法 `swing` / `vibration` 波形，升级无需重建也必须删除该槽位，并将同页合法槽位前移；不能仅依赖删除未知波形的连带效果 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-check-only-schema-rolls-back-and-retries` | 控制器结构仅缺频道 `CHECK`、因此需按“保留全部合法波形”路径重建时，若历史 `is_built_in` 脏值在恢复到 v14 布尔约束时失败，升级必须整体回滚到 v13；修正故障后可重试并保留波形与槽位 | Migration + 真实 SQLite + 故障数据 | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-extra-restrictive-channel-check` | 控制器表虽包含标准频道 `CHECK`、但另有 `channel = 'swing'` 等额外限制时，升级重建为精确的 v14 约束并允许 `vibration` 写入 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.schema.v14.fresh-database-rejects-out-of-range-keyframe-value` | 全新 v14 用户库在 SQLite 层拒绝关键帧 `value < 0` 或 `value > 100`，并允许硬件边界 `0`、`100`；边界不能被 DAO 或外部 SQL 绕过 | Schema + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-missing-keyframe-value-check-and-discards-invalid-frames` | v13 缺少关键帧强度 `CHECK` 时升级必须重建；历史负值或大于 100 的关键帧删除，合法关键帧保留，不阻塞波形加载 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.cleans-invalid-keyframe-values-with-compatible-check-constraint` | 即使关键帧表已带正确强度 `CHECK`，但外部写库曾绕过约束写入 `-1`、`101` 时，升级无需重建也必须删除越界行，保留 `0`、`100` 等合法边界帧 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-extra-restrictive-keyframe-value-check` | 标准 `value BETWEEN 0 AND 100` 外再叠加 `value <= 80` 等额外限制时，升级必须重建为精确约束，随后允许写入 `81–100` 的合法硬件强度 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.schema.v14.fresh-database-rejects-unsupported-waveform-kind` | 全新 v14 用户库必须在 SQLite 层拒绝 `official`、`custom` 之外的 `waveforms.kind` 值 | Schema + 真实 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v12-to-v14.normalizes-unsupported-waveform-kind-to-custom` | v12 表已有正确 kind `CHECK` 但外部写库曾绕过约束留下异常 kind 时，升级必须将其规范为 custom，并清空官方身份字段 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v12-to-v14.rebuilds-missing-kind-check-and-normalizes-unsupported-kind` | v12 表缺少 kind `CHECK` 时，升级必须重建出精确约束；历史异常 kind 必须规范为 custom，不能导致恢复失败 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-extra-restrictive-kind-check` | 标准 `kind IN ('official', 'custom')` 外再叠加 `kind = 'custom'` 等额外限制时，升级必须重建为精确约束；随后官方 `kind = 'official'` 写入必须成功 | Migration + 真实 SQLite | ⏳ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v12-to-v14.normalizes-invalid-kind-that-occupies-official-key` | 异常 kind 行若占用内置官方 `official_key`，升级必须先规范为 custom 并释放官方身份；进入控制器页初始化目录时必须能重新写入该官方波形，不得发生唯一索引冲突 | Migration + 真实 SQLite + Repository | ⏳ | 同上 |
| `controller.config.write-coordinator-serializes-shared-outbox-writes` | 两个控制器 Repository 共享同一用户库写入协调器并发创建同频道待上传状态时，`local_revision` 必须连续递增，不丢失后提交的状态 | Repository + 真实 SQLite | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.write-coordinator.serializes-catalog-initialization-and-remote-apply` | 官方目录初始化与同一用户库的远端配置应用并发开始时，两者必须经同一写队列串行完成；最终官方目录、远端波形、关键帧、槽位及同步状态均完整且无覆盖或约束异常 | Repository + 真实 SQLite + 共享协调器 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.write-coordinator.serializes-catalog-initialization-and-outbox-write` | 官方目录初始化与本地待上传状态写入并发开始时，待上传快照必须基于完整且一致的目录数据生成，`local_revision` 正确递增且不发生 busy/locked 或部分落库 | Repository + 真实 SQLite + 共享协调器 | ✅ | 同上 |
| `controller.config.reset-to-official-defaults.clears-only-waveform-configuration` | 在一个用户库事务内仅清空 `waveforms`、`waveform_keyframes`、`favorite_slots` 和控制器配置同步状态，再写入最新官方目录与默认槽位；自定义波形消失，使用日志及其他用户数据不得受影响 | Repository + 真实 SQLite | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.factory-reset.transport-failure-retains-official-defaults` | 用户确认重新初始化后，远端请求超时/离线时不得把失败当作数据库错误；本地自定义配置已清除，官方默认卡片保持可用 | Service + fake API + 真实 SQLite | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.factory-reset.applies-valid-remote-configuration` | 重新初始化先恢复官方默认，再在不持有数据库写锁期间拉取双频道；完整合法的远端配置必须在短事务中覆盖对应默认槽位 | Service + fake API + 真实 SQLite | ✅ | 同上 |
| `controller.config.factory-reset.invalid-remote-restores-official-defaults` | 双频道远端结果任一份缺字段、解析失败或无法应用时，不得留下另一频道的部分远端写入；必须再次整体恢复官方默认 | Service + fake API + 真实 SQLite | ✅ | 同上 |
| `controller.config.factory-reset.discards-response-after-account-switch` | 重新初始化的远端请求返回前切换账号时，旧会话 lease 失效；旧响应不得写入当前会话的控制器配置，也不得触发二次兜底清理 | Service + controllable fake API + 真实 SQLite | ✅ | 同上 |
| `controller.config.factory-reset.stale-invalid-response-skips-fallback-reset` | 恢复默认后的迟到响应在账号切换后返回非法数据时，旧 lease 必须直接取消；不得再执行第二次官方默认恢复或发布配置变更。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.factory-reset.account-switch-between-channels-restores-official-defaults` | 恢复默认时摇摆远端已写入、震动写入被阻塞；账号切换后不得留下半完成远端配置，必须仅通过旧 Repository 恢复两频道官方默认，且不发布旧 UI 状态。 | Service + 阻塞第二频道落库的 Repository + `SessionLifecycle` + 真实 SQLite | ✅ | 同上 |
| `controller.config.reset-to-official-defaults.rolls-back-on-local-restore-failure` | 重置事务清空旧控制器配置后，若写入官方预设或默认槽位发生 SQLite 失败，整个事务必须回滚，原有自定义波形、关键帧、槽位及同步状态均不得丢失 | Repository + 真实 SQLite + 故障触发器 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.factory-reset.remote-apply-database-failure-restores-official-defaults` | 远端配置通过解析、但在某频道落库时发生 SQLite 失败时，不得遗留另一频道已应用的远端数据；移除一次性故障后必须二次清理并恢复完整官方默认 | Service + fake API + 真实 SQLite + 故障触发器 | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.factory-reset.mixed-remote-result-keeps-default-for-unavailable-channel` | 一个频道远端配置成功、另一个频道无响应/超时时，成功频道应用远端配置；不可用频道必须保留官方默认，而非清空、报整体失败或覆盖成功频道 | Service + controllable fake API + 真实 SQLite | ✅ | 同上 |
| `controller.config.factory-reset.network-wait-does-not-hold-database-write-lock` | 重置在双频道 GET 网络等待期间，另一项控制器数据库写入必须能通过同一用户库写队列完成；网络请求不得持有 SQLite 写锁 | Service + controllable fake API + 真实 SQLite + 共享协调器 | ✅ | 同上 |
| `controller.config.network-wait-does-not-hold-database-write-lock` | 待上传 POST/GET 网络请求悬挂期间，另一项控制器数据库写入应可立即进入并完成；网络等待不得被包入用户库写队列 | Sync service + 真实 SQLite + 可控网络 Future | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.write-coordinator.production-provider-prevents-old-controller-write-after-account-switch` | 通过真实 `UserStorageNotifier → controllerRepositoryProvider` 取得 A 的 Repository 后，在其写队列中排队一个控制器写入并切换至 B；该旧写入必须因 A 的 lease 失效而不执行，B 库不得出现 A 的写入 | Provider + UserStorageService + 真实/内存 Drift + 可控异步任务 | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.write-coordinator.rejects-local-config-and-device-binding-writes-after-lease-expiry` | 本地配置补齐、旧远端响应配置应用与设备 binding 写入必须同样经过用户库写队列；lease 失效后，三者均不得落库 | Repository + 真实 SQLite + 失效协调器 | 🟡 | 同上 |
| `controller.device-binding.save.preserves-products` | 保存 ONE 后保存 MIO 时两个型号 binding 均可读；更新 ONE 的同一 logicalDeviceId 只能更新 ONE，表内不得产生重复行 | Repository + 真实 SQLite | 🟡 | 同上 |
| `controller.device-binding.replace-product.keeps-other-product` | 同型号新设备替换旧 binding 时仅停用旧型号的旧 logicalDeviceId；MIO 等其他型号 binding 必须继续 active | Repository + 真实 SQLite | 🟡 | 同上 |
| `controller.device-binding.write-token.protects-newer-binding` | 延迟清理仅能删除持有相同 write token 的写入；旧 receipt 不能删除同一 logicalDeviceId 后续会话写入的新 binding | Repository + 真实 SQLite | 🟡 | 同上 |
| `controller.device-binding.save.rejects-unresolved-identity` | 缺少 logicalDeviceId 或已确认 profileId 的写入必须失败，且不得留下任何 active binding | Repository + 真实 SQLite | 🟡 | 同上 |
| `controller.device-binding.unknown-profile.keeps-independent-bindings` | 未识别 profile 不得被数据库硬编码为同一产品；不同 logicalDeviceId 的未知 profile binding 必须独立保留 | Repository + 真实 SQLite | 🟡 | 同上 |
| `controller.device-binding.save.failure-preserves-replaced-product` | 同产品替换中若新 binding 写入失败，事务必须恢复原 active binding，不能留下该产品无恢复候选的中间态 | Repository + 真实 SQLite + 注入 trigger 故障 | 🟡 | 同上 |
| `controller.config.legacy-remote-response.failure-rolls-back-waveform-and-slots` | 旧远端响应适配在写入自定义波形后若槽位替换失败，波形、关键帧和槽位必须整体回滚，不留下部分配置 | Repository + 真实 SQLite + 注入 trigger 故障 | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.delete-failure-rolls-back-slots` | 删除自定义波形时，若最终波形删除失败，先前删除的关键帧和常用槽位必须整体回滚 | Repository + 真实 SQLite + 注入 trigger 故障 | ✅ | 同上 |
| `controller.favorite-slot.remove-failure-rolls-back-page` | 删除槽位并使同页后续槽位前移时，若重写槽位失败，原页面槽位不得留下删除或空洞等部分结果 | Repository + 真实 SQLite + 注入 trigger 故障 | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-extra-restrictive-favorite-slot-channel-check` | `favorite_slots.channel` 在标准频道 `CHECK` 外再叠加 `channel = 'swing'` 时，升级必须识别为不兼容并重建，随后允许写入 `vibration` 槽位 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuilds-when-channel-check-only-appears-in-comment` | 建表 SQL 注释中的伪频道 `CHECK` 不能被误判为实际约束；若 `favorite_slots` 缺少真实约束，升级必须重建并拒绝未知频道写入 | Migration + 真实 SQLite | ✅ | 解析器跳过行/块注释后判定真实约束 |
| `core.database.migration.v13-to-v14.accepts-quoted-equivalent-channel-check-constraints` | 两表使用 `[channel]`、`"channel"` 等带引号标识符表示的等价频道约束时，应判定为兼容，不应无谓重建表 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.schema.v14.fresh-database-rejects-unsupported-controller-channels` | 全新 v14 用户库创建后，`waveforms.channel` 和 `favorite_slots.channel` 均必须在 SQLite 层拒绝非 `swing` / `vibration` 写入 | Schema + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v12-to-v14.cleans-invalid-favorite-slots-and-compacts-pages` | v12 控制器 schema 已兼容、但外部写库关闭外键后留下孤儿/跨频道槽位，或 `page` 不在 0–2、`slot_index` 不在 0–3 时，升级无需重建也必须清除非法槽位；每个频道每页的后续合法槽位按原顺序前移至从 0 连续的位置，不跨页、不跨频道，随后官方目录可正常补齐卡片 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v12-to-v14.removes-unsupported-channel-waveforms-and-dependent-rows` | v12 控制器 schema 已兼容但外部写入了非 `swing` / `vibration` 的波形时，升级必须先删除引用该波形的槽位和关键帧，再删除该波形；其余同页合法槽位按顺序前移，不留下未知频道或悬空引用 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v12-to-v14.compacts-sparse-favorite-slot-pages` | v12 控制器 schema 已兼容且所有槽位记录均合法、但同页位置存在空洞时，升级无需依赖非法记录删除，也必须让每个频道每页的合法槽位按原顺序压缩为从 0 连续的位置；不跨页、不跨频道 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v12-to-v14.rebuild-failure-rolls-back-and-retries` | 线上 v12 库在 v14 控制器表重建已删旧表、重建和恢复数据的中途失败时，`user_version` 保持 v12 且旧表/数据完整；移除故障后可重试直升 v14 | Migration + 真实 SQLite + 故障数据 | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuild-failure-rolls-back-and-retries` | v14 控制器表重建失败时版本和原数据整体回滚；移除故障后可重试成功 | Migration + 真实 SQLite + 故障注入 | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuild-preserves-valid-custom-and-discards-orphans` | 重建保留多条有效自定义及同页槽位顺序，丢弃孤儿/非法关联而不阻塞目录加载 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuild-preserves-legacy-is-built-in-custom` | 重建时 `kind` 仍为 `official`、但 `is_built_in=false` 的历史自定义波形及其关键帧、槽位必须保留，并规范为 custom | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v13-to-v14.rebuild-discards-cross-channel-favorite-slot` | 重建时槽位频道与所引用自定义波形频道不一致属于非法关联，必须丢弃，不能在错误频道展示或播放该波形 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v10.cleans-known-invalid-waveforms` | 线上 v8 真实 schema 升级至当前 v10 时，仅清理三类指定错误官方预设及其关键帧/常用槽位；同名但正确的摇摆“深海潜流”、自定义波形及其他关联数据保持不变 | Migration + 真实 SQLite + Repository | ✅ | 同上 |
| `core.database.migration.v8-to-v10.repair-failure-keeps-database-usable-and-retries` | v8 结构升级完成后，v10 错误预设清理失败不得阻塞数据库使用；新列与既有数据完整可读，移除故障后同一 repair 可重试成功且不留关联孤儿记录 | Migration + 真实 SQLite + 故障触发器 | ✅ | 同上 |
| `core.storage.user-root.opening-storage-keeps-same-named-custom-waveform` | 用户存储重开后不得按历史废弃官方名称删除同频道 custom 波形；该清理由 v15 迁移一次性负责，而非启动期 repair。 | Storage service + 真实 SQLite | ✅ | `test/core/storage/user_storage_service_test.dart` |
| `controller.waves.consistency.01` | 直接读取 24 条内置预设，与写死基线逐项比对：摇摆/震动各 12 条的名称、频道、顺序、时长、发送间隔、发送延迟、内置标记和全部关键帧一致 | 输出契约 | ✅ | `test/features/controller/controller_waveform_output_consistency_test.dart` |
| `controller.waves.consistency.02` | 每条预设以 fixture 的 33/66/100 强度直接经过播放器、仲裁器、发送器和协议编码；断言从首包至周期结束后一个发送间隔的逻辑时间/payload 序列，并且停止包只写一次 | 输出契约 | ✅ | 同上 |
| `controller.waves.consistency.03` | 固定摇摆/震动预设的 33/66、66/33、100/100 三组组合，断言合成后的完整逻辑时间/payload 序列 | 输出契约 | ✅ | 同上 |
| `controller.waves.consistency.04` | 固定第一条摇摆预设：399ms 前无写入，400ms 时出现基线首包 | 输出契约 | ✅ | 同上 |
| `controller.waveform.catalog.initialize-rebuilds-stale-official-and-remaps-slots` | 官方预设内容落后 bundled 时，删除旧官方集合并写入 bundled；可确认 `officialKey` 的常用槽位映射到新 id，自定义波形与槽位保留 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.catalog.initialize-rebuilds-all-stale-officials` | 模拟完整旧版官方目录：全部 24 条预设的 `contentRevision` 均低于 bundled；初始化后应重建为 bundled 内容和版本，且不产生重复官方记录 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-adds-missing-official-with-existing-catalog` | 数据库已存在部分官方预设时，bundled 新增的 `officialKey` 必须补入；既有预设的 ID、内容和常用槽位关联保持正确 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-rebuilds-legacy-official-and-remaps-slot` | 无 `officialKey` 但同频道同名的历史内置波形属于旧官方集合，重建时删除并写入 bundled；其槽位映射到新 id 并在原页内补位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-removes-unmatched-legacy-and-keeps-custom` | 无 `officialKey` 的改名/跨频道历史内置波形必须删除；`isBuiltIn=false` 的无确认历史行归类为自定义并清除官方身份字段；同名自定义波形保持不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-rebuilds-keyed-channel-mismatch-and-remaps-slot` | 已有 `officialKey` 与 bundled 频道不一致时，初始化删除旧官方集合并写入 bundled；关联槽位按 key 映射到新 id | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-compacts-recovered-slots-within-page` | 官方重建后，每个频道每页仅在四个槽位内按原相对顺序前移有效自定义/可确认官方项；不跨页移动，尾部保持为空 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-is-idempotent` | 重复调用初始化（含并发调用）后，官方预设数量、`officialKey`、内容版本、数据库 ID 和常用槽位均保持稳定，不得重复写入或产生重复记录 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-rebuilds-higher-local-official-content` | 本地官方预设即使带有更高 `contentRevision`，只要其内容与 bundled 不一致，仍删除并重建为 bundled；远端同步不承载官方预设内容版本 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-rebuilds-keyed-invalid-official` | 已有稳定 `officialKey` 的官方行其频道或分类值损坏时，删除旧官方集合并写入 bundled；旧 id 不得继续存在 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-key-wins-over-legacy-name` | 同一历史行的已知 `officialKey` 与同频道同名规则指向不同 bundled 官方项时，必须以 `officialKey` 为准重建并映射槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-normalizes-unknown-key-custom` | `isBuiltIn=false` 且携带未知非空 `officialKey` 的历史行不得删除；应归为自定义并清除官方 key/版本，同时保留槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.initialize-skips-invalid-custom` | 频道或分类值损坏、且不具备可靠官方身份的自定义行保留在库中但不得出现在控制器读取结果或阻塞目录初始化 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.read-skips-invalid-channel` | 常用槽位频道值损坏时跳过该行，其他有效槽位仍可正常读取，不得阻塞控制器卡片 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.catalog.type-round-trips` | 官方波形经目录 `upsert`、自定义波形经普通保存后，读回的分类身份保持不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.official.upsert-preserves-id-and-favorite-slot` | 官方目录以同一 `officialKey` 更新内容时原地更新，保留本地 id 及关联常用槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.official.normal-crud-rejects` | 普通 `saveWaveform` 与 `deleteWaveform` 均不得修改或删除官方波形，原记录保持不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.official.delete-cleans-favorite-slots` | 官方目录删除时，官方波形及其关联常用槽位一并清理 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-official-key-resolves-catalog-waveform` | 远端官方引用按 `officialKey` 定位本地官方行，忽略远端名称与关键帧，不覆盖官方目录内容 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-missing-official-key-falls-back-to-local-name` | 兼容旧后端：远端未携带 key 时，按同频道本地名称复用官方或自定义波形，且本地内容优先 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-mixed-official-and-custom-resolves-each` | 同一份远端配置可同时引用官方 key 与携带自定义内容，两类槽位分别落到正确本地波形 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-unresolved-item-does-not-partially-write` | 配置中任一官方 key 不可解析时，前序自定义项和全部槽位均不得部分写入 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-unknown-official-key-keeps-local-config` | 远端 `officialKey` 本地不存在时，整份配置失败且原有本地槽位不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-official-key-rejects-channel-mismatch` | 远端 `officialKey` 与当前频道不一致时，整份配置失败且不写入槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.snapshot.normalizes-equivalent-content` | 本地与远端的同一官方/自定义 12 槽语义配置得到相同 hash；本地 id、创建/更新时间不参与 hash | Domain | ✅ | `test/features/controller/data/controller_waveform_config_snapshot_test.dart` |
| `controller.config.check.invalid-response-keeps-local-slots` | 非法响应、未知官方 key 或频道不匹配仅记录该通道失败，不修改既有常用槽位 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.save-payload-includes-official-key-only-for-official` | 上传常用配置时官方项携带稳定 `officialKey`；自定义项只携带名称与关键帧内容 | Codec | ✅ | `test/features/controller/data/controller_waveform_config_codec_test.dart` |
| `controller.config.keep-local.uploads-latest-slot-snapshot` | 选择保留本地时重新读取最新 12 槽数据；POST 断言对应 endpoint、官方 key 与自定义滑杆 payload | Service + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.startup.fetches-channels-before-comparing` | 官方目录初始化后并发请求摇摆、震动；取得结果后才逐通道比较并持久化 | Service + fake API + controllable futures | ✅ | 同上 |
| `controller.config.remote-failure-falls-back-to-local-config` | 双频道远程请求均失败时，以各自离线官方目录恢复本地常用配置 | Provider + fake API + 内存 Drift | ✅ | `test/features/controller/application/controller_waveform_sync_test.dart` |

