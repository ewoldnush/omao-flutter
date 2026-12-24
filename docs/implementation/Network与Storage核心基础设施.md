# Network 与 Storage 核心基础设施实现说明

> 本文说明 `lib/core/network/` 与 `lib/core/storage/` 的当前实现边界。二者共同处理 API 调用、会话凭据、用户隔离的文件/数据库，以及账号切换时的并发安全。

## 1. 总览

```text
Feature Repository / Provider
          │
          ├── ApiClient ──► Dio ──► App metadata ──► Auth ──► Safe logging ──► API
          │                                  │              │
          │                                  │              └── 401 / 业务码 → AuthNotifier.forceLogout
          │                                  └── 请求级风险扩展信息（仅显式请求）
          │
          └── UserStorageNotifier ──► users/<userId>/
                                      ├── omao.db（Drift）
                                      ├── imports/
                                      ├── avatars/
                                      └── exports/
```

| 范围 | 核心职责 | 主要入口 |
|---|---|---|
| Network | 统一 API 基址、Dio 配置、元数据、鉴权、脱敏日志和会话心跳 | `apiClientProvider`、`dioProvider` |
| Token storage | 在 SharedPreferences 保存当前 token 与用户 ID，并支持比较后清除 | `TokenStorage` |
| User storage | 为当前用户打开唯一的 Drift 库、管理目录和写入队列 | `userStorageNotifierProvider` |
| Media storage | 路径相对化、旧路径修复、导入临时文件判定、轻量文件管理 | `MediaPathResolver`、`ImportTempArtifacts`、`FileManager` |
| App preferences | 主题开关等不属于用户媒体的数据 | `AppStorage` |

## 2. 网络层

### 2.1 API Client 与 Endpoint

`ApiEndpoints` 集中维护相对 API 路径和生产基址 `https://app.erotouch.cn/api`。`ApiClient` 只暴露 `get`、`post`、`put` 三个返回 `Map<String, dynamic>` 的包装方法：响应 body 为空会转为 `DioException`；`FormData` 请求会自动使用 multipart content type。

默认 `Dio` 由 `dioProvider` 以 `keepAlive` 方式创建：连接和接收超时均为 10 秒，默认 `Content-Type` 为 JSON，拦截器按以下顺序注册：

```text
AppMetadataInterceptor → AuthInterceptor → LoggingInterceptor
```

Feature 的 Repository 应依赖 `ApiClient`，不要自行新建 Dio；需要直接下载二进制或图片时可读取同一个 `dioProvider`，以保留一致的鉴权与元数据规则。

生产/正式构建固定使用生产 API。只有 Debug 构建、且显式传入 `OMAO_ENABLE_LOCAL_API_BASE_URL_OVERRIDE=true` 和合法 `OMAO_API_BASE_URL` 时，才可覆盖基址。更新检查的本地地址也要求 Debug 加显式开关；两种覆盖逻辑均可通过 `ApiEndpoints` 的测试辅助方法验证。

### 2.2 请求元数据

`AppMetadataInterceptor` 为每个请求填充：

- `X-Device-Brand`、`X-Device-Model`、`X-Device-Os`、`X-Device-Type`
- `X-App-Version`、`X-App-Build`
- `X-Request-Id`（每请求一个 UUID；若调用方已提供则保留）
- 兼容后端的 `X-Platform`

包信息、设备信息和高风险扩展信息均在进程内缓存。收集有 300 ms 超时和 `unknown` 回退，不会因原生信息读取失败阻塞业务请求。所有头字段会过滤控制字符、限制长度；操作系统和设备类型还会限定为允许枚举，避免不可信原生字符串污染 HTTP 头或日志。

少数高风险请求可通过 `ApiClient.withClientRiskMetadata(options)` 显式标记。此时拦截器才会调用 Android MethodChannel `com.omao/risk_device_metadata`，将厂商 OS、版本和市场机型经净化后编码为 base64url JSON 的 `X-Client-Ext`。默认请求不收集也不发送该字段；字段缺失、超时、编码超过限制时静默省略。

### 2.3 鉴权与会话安全

`AuthInterceptor` 从 `TokenStorage` 读取 token，并同时写入 `satoken` 与 `Cookie: satoken=<token>`。它还将当前 `SessionLifecycle` 代次写入 request extra，使晚到的响应不能影响已切换的会话。

| 场景 | 调用方式 | 作用 |
|---|---|---|
| 普通已登录请求 | 不传特殊 Options | 请求发出前读取当前 token |
| 忘记密码、验证码等公开请求 | `AuthInterceptor.withoutCredentials()` | 移除已有凭据并标记请求，避免错误携带登录用户 token |
| 退出/注销等必须属于原账号的请求 | `AuthInterceptor.withCapturedCredentials(target)` | 使用预先捕获的 userId + token，避免异步等待时被新登录账号的 token 替换 |

非认证接口遇到 HTTP 401，或 HTTP 200 body 内业务码为 `401` / `1020` 时，拦截器会请求 `AuthNotifier.forceLogout`。触发条件必须同时满足“请求保存的 session generation 仍是当前 generation”，且同一 generation 只触发一次。认证相关接口被排除，以免登录/退出失败引发递归退出；`getCurrentUserInfo` 刻意不排除，供心跳检测异地登录。

不要在拦截器里直接清 token：凭据清理由 `AuthNotifier` 的串行会话退出流程处理，才能避免旧会话的 401 擦除新会话刚保存的 token。

### 2.4 日志、可用性与心跳

`LoggingInterceptor` 记录方法、去 query 的目标 URL、HTTP 状态和数据结构，但不记录实际业务内容。Map/List/FormData 仅记录条目数；token、Cookie、授权头、API key、`X-Client-Ext` 等头均显示为 `<redacted>`。新增日志不得绕过此约束而输出请求 body 或鉴权值。

`ConnectivityNetworkAvailabilityService` 仅将网络连接变化转换为“网络似乎可用”的流；它不是请求成功证明。需要同步的 durable work 仍应在实际请求失败时保留，并在后续可用事件或自身重试策略中再尝试。

`SessionHeartbeat` 在登录且 session lifecycle 活跃时每 30 秒请求 `getCurrentUserInfo`。网络、超时等失败只记 debug 日志并跳过本轮；401/1020 则由 `AuthInterceptor` 发起强制退出。心跳使用 `SessionTaskRegistry` 注册任务，使会话终止能正确追踪在途工作。

## 3. 存储层

### 3.1 用户目录和数据库生命周期

`UserStorageService` 为每个账号建立以下结构：

```text
ApplicationDocumentsDirectory/
└── users/<userId>/
    ├── omao.db
    ├── imports/
    ├── avatars/
    └── exports/
```

初始化会创建目录、以 `NativeDatabase.createInBackground` 打开该用户的 Drift 数据库，并设置 WAL 与 5 秒 SQLite busy timeout。当前 Dart isolate 对同一 `omao.db` 只能持有一个 database lease；重复打开会抛错，生产 feature 必须从 `userStorageNotifierProvider` 取得当前打开实例，不能自行连接同一文件。

存储发布前，生产 `UserStorageNotifier` 首次初始化用户根时会尝试孤儿扫描：以进程级原生集合记录规范路径和可确认的目录身份，在路径迁移前后各读取一次完整引用，调用 Resonance 的受限扫描服务。直接打开也会消耗该根机会，但不能触发扫描；同根重开、登记失败或引用不完整时跳过，清理错误不阻断存储打开。机会不因 Provider 重建、切换、登出或失败而重置。登记不是跨进程锁：该安全窗口依赖当前单进程、统一存储入口；如增加可写同一根的其他进程或绕过入口的写入者，必须先补充安全准入。

打开数据库后会运行 `MediaPathMigration.repairStoredPaths`：它先读取共鸣媒体、合集封面、字幕、信号和脚本的原始路径，再将当前用户目录内可确认的现存普通文件绝对路径改写为相对路径。仅有 basename、未知外部绝对路径、符号链接路径及无法确认的路径均保留原值；当前尚不根据同名文件猜测旧沙盒路径，因此无法承诺自动恢复所有沙盒迁移后的旧引用。

`UserStorageNotifier` 串行化 `switchUser`、`clear` 和 `clearSessionScope`，并在存储实例切换、清理、销毁后推进 `userStorageEpochProvider`。依赖用户数据库或用户文件的 provider 应 watch epoch，并在异步边界后确认 epoch / session lease 仍有效，避免把 A 用户结果发布给 B 用户。

### 3.2 数据库写入协调

每个 `UserStorageService` 有一个 `UserDatabaseWriteCoordinator`。调用 `runDatabaseWrite(operation, action)` 后，写入段按 FIFO 串行执行，以规避多个 feature 同时写入导致的 SQLite 锁冲突。

- 网络、蓝牙、文件拷贝等长操作必须在 action 之外完成；action 只保留短小的数据库读写事务。
- 对 `SQLITE_BUSY` / `SQLITE_LOCKED` 会以 50、150、450 ms 退避重试；超过次数会抛出带操作名、账号 hash 和 SQLite 结果码的 `UserDatabaseWriteRetryExhaustedException`。
- 会话切换/退出会先拒绝尚未开始的写入，再等待正在执行的写入结束，随后关闭数据库。因此过期队列任务收到 `UserDatabaseWriteLeaseExpiredException`，而运行中的事务不会被强行断开。
- 单次写入失败不会阻塞后续队列任务。

### 3.3 会话凭据与安全清理

`TokenStorage` 使用 SharedPreferences 保存 `auth_token` 与 `current_user_id`。清理时不要采用“延迟后无条件 clear”：先调用 `captureClearTarget()` 获得不可变的 `(userId, token)`，再调用 `clearIfMatches(target)`。若此间用户已重新登录或换号，比较失败且当前凭据保持不变。

`UserStorageClearTarget` 同样捕获 `SessionResourceContext`、用户根目录和 storage epoch。认证终止必须使用 `captureClearTarget` + `clearSessionScope`，而不是无 target 的 `clear`：后者保留给普通维护场景。`clearSessionScope` 会拒绝用户、目录或 epoch 不相符的陈旧清理请求；仅在显式 `deleteCurrentUserData: true` 时删除捕获到的用户根目录。

```text
账号 A 退出 / 被强退
  │
  ├── 捕获 A 的 token target + storage clear target
  ├── 串行结束 A 的会话任务与数据库写入
  └── 比较后清凭据、按 target 关闭/可选删除 A 的目录

账号 B 在中途登录
  └── A 的 target 与当前 token / 用户 / epoch 不匹配 → 忽略 A 的陈旧清理
```

### 3.4 媒体路径与临时数据

`MediaPathResolver` 是媒体路径入库和读取的统一规则：

- 写入时：`imports/` 下文件保存为相对 imports 的路径；`avatars/` 或用户根目录下文件保存为相对用户根目录的路径；外部路径只保留 basename。
- 读取时：兼容旧绝对路径和新相对路径。属于当前用户根目录的绝对路径原样使用；外部绝对路径回落到当前 `imports/` 的同名文件。
- 读取旧 basename 时，会额外尝试 `imports/translated_subtitles/`，兼容历史翻译字幕位置。

新增媒体资源不得直接把绝对路径写入数据库，应通过 Resolver 或 feature 的文件存储服务归一化。`MediaPathDiagnostics` 是排查工具，可记录沙盒 UUID、预计 imports 目录、同名文件和缺失路径摘要；默认未在初始化中启用，以避免生产日志过多。

`ImportTempArtifacts` 统一约定并识别导入期间可清理的临时位置：ZIP 解压目录 `omao_zip_*`、封面暂存目录 `omao_cover_staging_*`、系统临时导出 ZIP、file picker/cache 下的 ZIP。只有判定为受管理的临时来源时，导入才应优先 `rename` 到 `imports/`，从而避免额外复制和误删用户原始文件。

正在开发的 `AnchoredFileSystem` 通过本地原生文件句柄逐级打开目录和文件，并提供身份复核及专属文件的基础操作；当前尚未作为既有导入和历史清理的入口。`AnchoredBasenameTreeReader` 在名称等价规则未获平台确认时返回不完整结果；锚定路径或索引本身均不授予历史文件删除权限。

现已增加面向受约束既有目录的单文件排他创建和同句柄按需 flush，创建结果区分冲突、普通错误和创建后身份未确认。`AsyncExclusiveImportWriter` 使用 worker isolate 持有句柄并按源块背压写入，已接入导入准备及共享资源复制；移动平台验证待完成。

`FileManager` 是当前用户 `imports/` 的轻量门面，提供导入目录和递归缓存大小统计；它通过 `fileManagerProvider` 绑定当前 `UserStorageService`，不可跨用户缓存实例或路径。

### 3.5 应用级偏好

`AppStorage` 也基于 SharedPreferences，但保存的是跨账号的轻量应用偏好：`is_dark_open` 与 `first_dark_open`。`main.dart` / `main_debug.dart` 在启动时调用 `AppStorage.init()` 预热主题缓存，UI 可同步读取 `AppStorage.isDarkOpen`；写入暗色开关时会同时更新内存和持久化值。

不要把 token、用户媒体路径、数据库状态或需要会话隔离的数据写入 `AppStorage`。

## 4. 维护清单

1. 新增 HTTP 请求优先经 `ApiClient`，不要绕开既有拦截器；公开请求必须明确调用 `withoutCredentials`。
2. 只有经过安全审查的接口才能使用 `withClientRiskMetadata`；不要把任意设备信息塞入普通请求头。
3. 不记录完整请求/响应体、token、Cookie 或风险扩展头。为日志添加字段时应采用结构摘要或脱敏值。
4. Repository 的用户库写入应通过当前 `UserStorageService.runDatabaseWrite` 进入串行队列，并将网络/文件工作移到队列外。
5. 账号终止使用捕获 target 的 APIs，禁止在异步链末端按“当前用户”无条件删 token、关闭库或删除目录。
6. 写入媒体路径时采用 `MediaPathResolver` 规则；改变目录结构、路径兼容逻辑或临时文件命名时，同步更新迁移、清理逻辑与测试。
7. 相关测试位于 `test/core/network/` 和 `test/core/storage/`，涵盖元数据净化、鉴权强退、日志脱敏、URL 覆盖、token 比较清理、用户切换、写入队列、媒体路径迁移与临时文件判定。

## 5. 关键代码导航

| 主题 | 入口 |
|---|---|
| API 包装与 provider | `core/network/api_client.dart`、`api_endpoints.dart` |
| 请求元数据和风险扩展 | `core/network/interceptors/app_metadata_interceptor.dart`、`client_risk_metadata.dart` |
| 凭据附加与强制退出 | `core/network/interceptors/auth_interceptor.dart`、`core/storage/token_storage.dart` |
| 脱敏日志、连接提示、心跳 | `logging_interceptor.dart`、`network_availability_service.dart`、`session_heartbeat.dart` |
| 用户目录、数据库、切换和清理 | `core/storage/user_storage_service.dart` |
| 数据库写入队列 | `core/storage/user_database_write_coordinator.dart` |
| 路径兼容与迁移 | `media_path_resolver.dart`、`media_path_migration.dart`、`media_path_diagnostics.dart` |
| 临时文件与导入目录 | `import_temp_artifacts.dart`、`file_manager.dart` |
| 应用级主题偏好 | `app_storage.dart` |

