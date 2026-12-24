# Flutter测试清单-Storage

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、测试清单


| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|

| `core.storage.media-path.relative.preserves` | 导入目录及其子目录的绝对路径转换为可持久化的相对路径，且可无损还原 | Domain | ✅ | `test/core/storage/media_path_resolver_test.dart` |
| `core.storage.media-path.legacy.resolves` | 旧版仅存文件名的字幕路径仍能在历史子目录中被找到 | Domain + 临时目录 | ✅ | 同上 |
| `core.storage.media-path.flat-file.preserves-name` | imports 根目录下的媒体文件仅存文件名，resolve 时可还原为绝对路径 | Domain | ✅ | 同上 |
| `core.storage.media-path.resolve.restores-subdirectory` | 带子目录的相对路径 resolve 后指向 imports 下正确绝对路径 | Domain | ✅ | 同上 |
| `core.storage.media-path.migration.repairs-stored-and-is-idempotent` | 启动时将当前用户目录内可确认的绝对路径改写为相对路径，重复执行幂等 | Service + 内存 Drift + 临时目录 | ✅ | `test/core/storage/media_path_migration_test.dart` |
| `core.storage.media-path.migration.ambiguous-preserved` | 未知外部绝对路径及 basename 不因同名文件命中而改写 | Service + 内存 Drift + 临时目录 | ✅ | 同上 |
| `core.storage.media-path.migration.symlink-preserved` | 不迁移穿过符号链接的绝对路径 | Service + 内存 Drift + 临时目录 | ✅ | 同上 |
| `core.storage.media-path.basename.preserves-all-candidates` | 索引保留枚举器返回的深层同名候选并报告歧义 | Service + 枚举器替身 | ✅ | `test/core/storage/conservative_media_path_resolver_test.dart` |
| `core.storage.media-path.basename.rejects-incomplete-index` | 枚举器报告不完整时保留候选并报告不确定 | Service + 枚举器替身 | ✅ | 同上 |
| `core.storage.media-path.external-remains-uncertain` | 外部绝对路径及包含上级目录的路径不被猜测映射 | Service + 临时目录 | ✅ | 同上 |
| `core.storage.user-root.switches` | 登录用户切换后使用新的用户根目录和对应数据库，不继续读取前一用户数据 | Service + 真实临时目录/SQLite | ✅ | `test/core/storage/user_storage_service_test.dart` |
| `core.storage.user-root.single-instance-rejects-duplicate-open` | 主 Dart isolate 中同一路径的第二个用户库打开请求必须失败；首实例 dispose 后才允许重新打开 | Service + 内存 Drift + 临时目录 | ✅ | 同上 |
| `core.storage.user-root.switch-rejects-old-queued-writes` | 切换账号请求开始后，旧库正在执行的短写入可完成，但尚未开始的排队写入必须因 lease 失效而不执行；新账号库正常打开 | Service + 内存 Drift + 可控异步任务 | ✅ | 同上 |
| `core.storage.user-root.logout-rejects-old-queued-writes` | 登录终止的 `clearSessionScope` 请求开始后，旧库尚未开始的排队写入不得执行；运行中的短写入结束后才关闭库 | Service + 内存 Drift + 可控异步任务 | ✅ | 同上 |
| `core.storage.user-database-write-coordinator.invalidates-queued-writes` | coordinator 失效后必须等待运行中写入结束、拒绝尚未开始的写入，且不让被拒绝动作进入数据库逻辑 | Unit + 可控异步任务 | ✅ | `test/core/storage/user_database_write_coordinator_test.dart` |
| `core.storage.user-database-write-coordinator.retries-sqlite-locked` | action 前几次抛出 `SQLITE_LOCKED` 后成功时，协调器必须按有限退避重试并返回成功结果；后续队列任务不得被阻塞或跳过 | Unit + 可控重试间隔 | ✅ | `test/core/storage/user_database_write_coordinator_test.dart` |
| `core.storage.user-database-write-coordinator.fails-after-busy-locked-retry-limit` | 持续 `SQLITE_BUSY` 或 `SQLITE_LOCKED` 超过最大重试次数时，协调器必须停止重试、向调用方抛出明确的 SQLite 失败，且后续排队任务仍可执行 | Unit + 可控重试间隔 | ✅ | 同上 |
| `core.storage.user-database-write-coordinator.does-not-retry-non-retryable-sqlite-error` | action 抛出 `SQLITE_CONSTRAINT` 等非 busy/locked SQLite 错误时，协调器必须在首次尝试立即原样抛出，不进入退避；后续队列任务仍可执行 | Unit + 可控重试间隔 | ✅ | `test/core/storage/user_database_write_coordinator_test.dart` |
| `core.storage.user-database-write-coordinator.invalidation-during-backoff-aborts-retry` | 首次 busy/locked 后正处于退避时 lease 失效，协调器不得发起下一次 action 尝试，必须以 `UserDatabaseWriteLeaseExpiredException` 结束 | Unit + 可控退避 Future | ✅ | 同上 |
| `core.storage.user-database-write-coordinator.retry-exhaustion-includes-operation-diagnostics` | busy/locked 重试耗尽时，向调用方提供操作名、脱敏账号 hash、实际重试次数及原始 SQLite 错误；不得仅原样抛出缺少上下文的 SQLite 异常；用户存储层传入的 hash 必须稳定且不得为原始 userId | Unit + UserStorageService diagnostics | ✅ | `test/core/storage/user_database_write_coordinator_test.dart`、`test/core/storage/user_storage_service_test.dart` |
| `core.storage.user-database-write-coordinator.real-sqlite-lock.retries-after-release` | 同一真实临时 SQLite 文件的独立连接持有 `BEGIN IMMEDIATE` 写锁时，协调器写入首次收到 busy/locked；锁释放后必须按退避重试并成功写入 | Storage integration + 临时文件 + 两个真实 SQLite 连接 | ✅ | `test/core/storage/user_database_write_coordinator_integration_test.dart` |
| `core.storage.user-database-write-coordinator.real-sqlite-lock.exhaustion-reports-diagnostics` | 独立连接持续持有真实 SQLite 写锁超过重试上限时，协调器必须返回带操作名、账号 hash、重试次数及原始 busy/locked 错误的诊断异常，不得写入部分数据 | Storage integration + 临时文件 + 两个真实 SQLite 连接 | ✅ | 同上 |
| `core.storage.user-purge.deletes-root` | 账号注销时 `UserStorageNotifier.clear(deleteCurrentUserData: true)` 删除对应用户根目录 | Service + 临时目录 | ✅ | 同上 |
| `core.storage.user-root.stale-clear-target-cannot-delete-new-account` | A 捕获清理目标后切至 B，A 的延迟清理不得删除或卸载 B 的用户存储 | Service + 临时目录 | ✅ | 同上 |
| `core.storage.user-root.clear-target-requires-session-resource-context` | 清理目标必须绑定冻结的 userId、generation、storage epoch 与 root；跨账号切换后拒绝执行 | Service + 临时目录 | ✅ | 同上 |
| `core.storage.token-storage.clear-if-matches.refuses-replaced` | A 捕获 token/userId 后切换为 B 时，A 的 scoped 清理必须拒绝，B 的凭据保持不变 | Storage service + mock SharedPreferences | ✅ | `test/core/storage/token_storage_test.dart` |
| `core.storage.token-storage.clear-if-matches.clears-exact-capture` | 凭据未切换时，按捕获目标 scoped 清理成功并同时移除 token 与当前用户 ID | Storage service + mock SharedPreferences | ✅ | 同上 |
| `core.storage.import-temp.startup-target.matches-owned-prefixes` | 仅以 `omao_zip_` 或 `omao_cover_staging_` 命名的临时目录被识别为冷启动清理目标；普通目录不匹配 | Domain | ✅ | `test/core/storage/import_temp_artifacts_test.dart` |
| `core.storage.import-temp.export-zip.matches-owned-name` | 仅匹配 `omao_*.zip` 导出临时文件；普通 ZIP 和非 ZIP 文件不匹配 | Domain | ✅ | 同上 |
| `core.storage.import-temp.cached-archive.rejects-managed-import-media` | 仅将 temp/cache/file_picker 中的 ZIP 识别为可删除缓存；用户 imports 内的媒体或 ZIP 不得被当作缓存 | Domain | ✅ | 同上 |
| `core.storage.startup-cleanup.removes-temp-only` | `StartupArtifactCleanupService` 冷启动只删受管临时 artifact 与 file_picker 缓存，不触碰用户 imports 正式媒体或不相关 ZIP | Service + 临时目录 | ✅ | `test/core/startup/startup_artifact_cleanup_test.dart` |
| `core.storage.startup-cleanup.failure-degrades` | 临时文件清理 Provider 异常时记录并降级为成功完成，不阻断应用后续启动 | Provider + fake cleanup service | ✅ | 同上 |
| `core.storage.file-manager.import-directory.exposes-user-root` | `FileManager` 返回注入的用户 imports 根目录，不重写为缓存或其他用户路径 | Unit | ✅ | `test/core/storage/file_manager_test.dart` |
| `core.storage.file-manager.cache-size.counts-recursive-files` | imports 目录不存在时返回 0；存在时递归统计各层普通文件字节数，目录不计入 | Unit + 临时目录 | ✅ | 同上 |
| `core.storage.app-storage.init.restores-dark-preference` | 无持久化值时使用 false；初始化后从 SharedPreferences 恢复暗色模式并同步内存缓存 | Unit + mock SharedPreferences | ✅ | `test/core/storage/app_storage_test.dart` |
| `core.storage.app-storage.save-dark.updates-memory-and-persistence` | 保存暗色模式后，`isDarkOpen` 立即更新且 SharedPreferences 可读回相同值 | Unit + mock SharedPreferences | ✅ | 同上 |
| `core.storage.app-storage.get-dark.refreshes-memory-cache` | 外部持久化值变化后，`getDark` 返回最新值并刷新 `isDarkOpen` 内存缓存 | Unit + mock SharedPreferences | ✅ | 同上 |
| `core.storage.app-storage.first-dark.persists-with-default` | `getFirstDark` 缺省为 false；`saveFirstDark` 后可持久化读回 true/false | Unit + mock SharedPreferences | ✅ | 同上 |
| `core.storage.app-update-cache.hit-within-ttl` | 相同 URL/版本的 APK 在 7 天 TTL 内命中缓存，复用前校验 manifest、文件存在和修改时间 | Service + 临时目录 + 可控时钟 | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |
| `core.storage.app-update-cache.expired-is-not-reused` | APK 超过 7 天 TTL 时不复用，后续流程进入重新下载；边界时间定义明确 | Service + 临时目录 + 可控时钟 | ✅ | 同上 |
| `core.storage.app-update-cache.hit.rejects-manifest-mismatch` | manifest 的 URL 或版本与当前下载目标不一致时，已有 APK 不得被复用 | Service + 临时目录 + 可控时钟 | ✅ | 同上 |
| `core.storage.app-update-cache.hit.accepts-exact-ttl-boundary` | APK 修改时间恰为 7 天 TTL 边界时仍可命中；超过边界才视为过期 | Service + 临时目录 + 可控时钟 | ✅ | 同上 |
| `core.storage.app-update-cache.cleanup.deletes-expired-and-obsolete-apks` | 冷启动清理仅删除过期 APK 或不高于已安装版本的可解析 APK，并清理无对应 APK 的孤儿 manifest | Service + 临时目录 | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |
| `core.storage.app-update-cache.cleanup.keeps-newer-and-unrelated-files` | 清理保留比已安装版本更新的 APK、无法解析版本的 APK、非 APK 文件；不得扫描或删除同一临时根下的用户 imports 正式文件 | Service + 临时目录 | ✅ | 同上 |
| `core.storage.app-update-cache.cleanup.keeps-active-download` | 清理期间保留正在下载的 APK 和其 manifest，不因版本或 TTL 规则误删 | Service + 可注入下载任务状态 | ✅ | 同上 |
| `core.storage.app-update-cache.cleanup.delete-failure-degrades` | 删除过期 APK 或孤儿 manifest 失败时继续处理其他目标，不阻断启动或后续下载流程 | Service + 可注入文件操作失败 | ✅ | 同上 |
| `core.storage.app-update-cache.cleanup.legacy-support-directory` | 兼容旧版 application support 目录中的 APK：同样按 TTL/版本规则清理 | Service + 临时目录 + 可控时钟 | ✅ | 同上 |

说明：`FileManager` 指向用户正式 imports 目录，当前不应登记“清空缓存”测试或把该目录纳入缓存过期清理。APK 缓存测试依赖可注入缓存目录、时钟及文件删除失败替身；完成这些可测试性边界后再实现上述用例。




