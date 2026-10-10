# 测试清单

OMAO Flutter App 的普通自动化测试覆盖情况测试清单。

统计范围：`flutter test` 覆盖的 Dart / Flutter 测试。

不包含Patrol、真实后端、真实蓝牙硬件、系统选择器、原生实现、Unity 工程内部逻辑。
剧情功能只统计 Flutter 侧路由与 bridge 边界。

---

## 一、测试规范

### 1.1 命名规范

用例名采用“必选两层 + 可选业务层”的形式：

```text
<domain>[.<area>[.<entity>]].<behavior>.<expectation>
```

| 段 | 是否必选 | 含义 | 示例 |
|---|---|---|---|---|
| `domain` | 是 | 功能域或 Core 域 | `controller`、`resonance`、`auth`、`core` |
| `area` | 按需 | 业务区域 | `waveform`、`collection`、`storage` |
| `entity` | 按需 | 需进一步区分的业务对象 | `custom`、`favorite-slot`、`media-path` |
| `behavior` | 是 | 被触发的业务行为 | `save`、`delete`、`select`、`resolve` |
| `expectation` | 是 | 可观察、可断言的结果 | `persists`、`cleans-links`、`matches-baseline` |

规则：

- 默认使用 3～4 段；只有存在歧义时才加入 `area` 或 `entity`，最多 5 段。
- 名称表达产品业务，不表达测试技术层；不使用 `widget`、`repository`、`provider` 等词。
- 最后一段必须是结果，不能只写动作。
- 测试类型由文件路径区分：`domain/`、`data/`、`application/`、`presentation/`、`flows/`。
- 使用小写英文与连字符，例如 `controller.favorite-slot.remove.reindexes`。
- 文档请填写***可索引用例名***。
- 同文件的测试用例在本文档同表格中尽量放到一起（不同表格的根据情况放，不必硬放到一个表格中），除首行外，其他的文件都简写"同上"；注意在编写的时候看看原文件是否已经在表格中有测试项了，不要重复测试文件名；注意插入新测试项目的时候检查是否会导致上下的测试项的文件错误（"同上"导致的实际文件错误）。

#### 源码测试名与清单 ID 的关联

新增测试时，清单中的目标用例 ID 与源码测试的**逻辑 ID**必须可自动唯一关联。逻辑 ID 指所有嵌套 `group()` 名称与 `test()`/`testWidgets()` 名称以 `.` 拼接后的结果；不使用 Flutter 测试运行器显示名称中的空格作为 ID 分隔符。

- 优先让逻辑 ID 与清单 ID 完全相同。可将完整 ID 直接写进 `test()`，也可将公共命名空间写进 `group()`。
- 使用 `group()` 时，group 名应是清单 ID 的点号前缀，测试名应是其余业务后缀；两者拼接后应得到完整清单 ID。例如：

  ```dart
  group('core.network.auth-interceptor', () {
    test('injects-token', () async {
      // 逻辑 ID：core.network.auth-interceptor.injects-token
    });
  });
  ```

- 若历史结构无法完整相等，清单 ID 与逻辑 ID 至少应共享两个连续的尾部点号片段；不得依赖单个泛化词（如 `save`、`delete`）关联。
- 参数化测试可在源码名中使用 `$name` 或 `${name}` 作为**一个**点号片段通配符；每个展开后的清单 ID 必须唯一匹配该模板。例如 `controller.waveform.save.${channel.name}` 可分别对应 `.swing` 与 `.vibration`。
- 不要在源码测试名使用自然语言句子、重复 domain 前缀或测试技术词，除非该测试被明确标记为测试基础设施；普通业务测试应保持点号业务合同形式。
- 普通业务测试无法自动唯一关联时，应重命名或拆分测试；不得以别名映射、测试文件路径或人工理解绕过校验。

特殊结构按以下规则处理，并登记到文末“10.1 特殊测试登记”：

- **参数化测试**：登记模板逻辑 ID、参数值及每个展开后的清单 ID。模板本身不替代用例；每次展开后仍须一一对应一个业务合同。
- **测试基础设施**：fixture store、test harness、资源清理、fake 等不属于产品业务合同的测试，使用稳定的 `support.*` 或 `fixture.*` ID，并登记其用途和“不计入业务覆盖”的原因。


示例：

```text
controller.waveform.save.persists
controller.waveform.output.matches-baseline
resonance.collection.delete.cleans-links
auth.login.invalid-phone.rejects
core.storage.media-path.legacy-resolves
```

### 1.2 状态口径

| 标记 | 含义 |
|---|---|
| ✅ | 已实现，且当前已有普通测试文件直接验证并通过 |
| 🟡 | 已有部分覆盖，但关键分支、持久化或可观察结果仍缺失 |
| ❌ | 测试已实现但当前失败，已确认是生产缺陷，保留至修复后转为通过 |
| ⬜ | 待建立测试 |
| ⏸️ | 明确不纳入普通测试；需人工、硬件在环或 Unity 内部测试 |

“页面能打开”不等于业务合同已覆盖；只有数据、状态或对外输出被断言才可标记为 ✅。


## 1.3 测试层级与职责

每层只验证自己最擅长的事实。不要把所有边界条件放进一条巨大的页面测试，也不要只用纯单测
而遗漏 Provider、数据库和展示层之间的连接。

| 层级 | 运行对象 | 验证内容 | 例子 |
|---|---|---|---|
| Domain 单测 | 纯 Dart 模型/服务 | 规则、转换、边界值 | 强度归一化、排序、表单校验、权限计算 |
| Data/Repository 集成测试 | 真实 DAO + 内存数据库，或 repository + fake API | 存取、映射、失败处理、用户隔离 | 保存波形、消息已读、媒体合集关系 |
| Provider/Service 测试 | `ProviderContainer` + fake 依赖 | 状态迁移和副作用编排 | 登录态、播放列表、BLE 信号优先级 |
| Widget 测试 | 单页/组件 + Provider override | 用户可见结果与可访问性语义 | 错误提示、空态、列表项目、按钮 enabled |
| Feature 流程测试 | 少量真实 Flutter 层串联 | 跨层业务结果 | 创建合集→读回列表；编辑波形→写入 payload |
| 输出契约测试 | 真实编码/服务 + 记录器 | 对外 payload、消息、调用顺序 | BLE 五字节包、Unity bridge 消息、API 请求体 |


## 1.4 测试支撑约定

`test/` `test/support` 存放只供测试使用的基础设施，生产代码不得引用。新增测试优先复用以下工具，避免重复创建资源或遗漏释放：

| 工具 | 使用场景 | 清理方式 |
|---|---|---|
| `TestDatabase` | 需要独立的内存 Drift 数据库 | 交由 `TestResources.own(..., close)` 管理 |
| `RecordingHttpAdapter` | 需要断言 Dio 请求路径、查询参数、负载或返回受控响应 | 测试结束后关闭所属 Dio/adapter（若有） |
| `FakeUserStorage` | 不需要真实文件 SQLite 的用户存储流程 | `await dispose()`；会关闭服务并删除临时用户目录 |
| `TestAppHarness` | Widget、路由或 Riverpod 容器测试 | `await dispose(tester)`，先卸载 widget 再释放 router/container |
| `TestResources` | 组合容器、数据库、临时目录、订阅与其他可释放资源 | `addTearDown(resources.dispose)`；按注册的逆序释放 |

- 需要验证真实文件系统、持久化或后台 SQLite isolate 时，不能使用 `FakeUserStorage` 或内存 Drift；应在临时目录中构造 `UserStorageDependencies`，并使用 `NativeDatabase.createInBackground`。若测试依赖工作目录下的路径语义，可通过 `TestResources.temporaryDirectory(prefix, parent: Directory.current)` 创建并自动清理目录。

新增或迁移测试应遵守以下约定：

- 普通 `test/` 与 `patrol_test/` 的支撑体系保持独立。
- 每个测试必须独立建立状态，不依赖执行顺序、真实网络、真实时间、本机既有数据库或其他测试遗留数据。
- Repository/API 测试应通过可录制 fake HTTP 断言方法、路径、查询参数和负载等请求合同，不能只断言“调用过”。
- Widget 测试优先使用语义标识、`Key` 或稳定文本定位；避免依赖像素坐标、固定动画时长或易变的 Widget 层级。
- 异步、Timer 与 BLE 测试应注入可控的 clock、stream、transport 或 timer；订阅、发送器及其他后台资源必须在测试结束时释放。
- 涉及认证、权限或用户隔离时，测试需显式设置身份和权限前提，不得读取、污染全局认证状态或其他用户数据。
- 本地持久化测试除写入外，还应断言读回结果，以及删除、用户切换后的清理与隔离边界。
- 成功路径之外，应覆盖网络失败、空或非法响应、平台通道缺失与取消操作等失败/降级路径。
- 用例名使用业务合同式命名（如 `feature.action.expected-result`）；新增合同同步登记到本清单后方的对应模块表。
- 本清单中 [所需数据] 一栏填需要的外部fixture数据情况，如非 fixture 测试，一律填无。

---

## 二、core测试

### 2.1 Core 覆盖

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.error.maps-omao-exception` | HTTP 超时、服务端 msg、业务 code 与未知异常统一转换为可展示的应用错误 | Client/Domain | ✅ | `test/core/error/omao_exception_test.dart` |
| `core.error.display-maps-known-error` | 已知异常映射为稳定、面向用户的错误提示文案；未知对象有固定兜底提示 | Domain | ✅ | 同上 |
| `core.network.request.serializes-payload` | 请求方法、路径、查询参数和 JSON body 与 API 合同一致；空响应和非法 JSON 明确失败 | Client + fake HTTP | ✅ | `test/core/network/api_client_test.dart` |
| `core.network.request-metadata.normalizes-contract-values` | 品牌、型号、版本等异常输入清除控制字符并按字段上限截断；非法 OS/终端类型及空构建号降级为 `unknown` | 输出契约 | ✅ | 同上 |
| `core.network.api-base-url.allows-local-url-only-for-debug` | 显式启用时，Debug 构建接受合法的本地 HTTP/HTTPS API 根地址，并规范化尾部 `/`，用于 header mock 真机验证 | Endpoint 配置 | ✅ | `test/core/network/api_endpoints_test.dart` |
| `core.network.api-base-url.release-ignores-local-and-invalid-url` | Profile/Release 构建或非法地址始终回退生产 API 根地址，`omao.sh build release` 不会连接本地 mock | Endpoint 配置 | ✅ | 同上 |
| `core.network.logging.redacts-request-metadata-and-payload` | 请求日志仅输出安全路径、header 存在状态与 payload 结构；Authorization、Cookie、API key、风险扩展、query、请求/响应 body 中的敏感值和用户内容均不得出现 | Interceptor + fake logger | ✅ | `test/core/network/logging_interceptor_test.dart` |
| `core.network.logging.redacts-form-data-and-error-response` | FormData、5xx 响应与 Dio 异常日志仅输出字段/条目数量和状态码，不输出验证码、密码、错误响应内容或 API key | Interceptor + fake logger | ✅ | 同上 |
| `core.network.risk-context.omits-empty-header` | ROM/市场机型扩展信息均缺失时不生成 `X-Client-Ext`，避免将空 schema 作为设备画像上传 | Domain/输出契约 | ✅ | `test/core/network/client_risk_metadata_test.dart` |
| `core.network.risk-context.encodes-allowlisted-fields` | 风险扩展仅保留白名单字段，清除控制字符、截断超长值，并编码为无 `=` 填充的 Base64URL JSON | Domain/输出契约 | ✅ | 同上 |
| `core.diagnostics.error-log.deduplicates-repeated-failure` | 同一进程内同类重复异常只上报一次，避免错误风暴影响日志链路 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.never-inspects-error-to-string` | 自动日志生成摘要和去重指纹时不得调用异常实例的 `toString()`；即使自定义异常的该方法抛错，也不会产生新的未捕获异常或递归上报 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.network-failure-is-contained` | 错误日志请求超时、5xx 或网络失败被吞掉，不冒泡到 Flutter 错误路径、不触发登出且不产生递归上报 | Service + fake HTTP | ✅ | `test/core/error/client_error_reporter_test.dart` |
| `core.diagnostics.error-log.caps-reports-per-launch` | 同一进程超过 5 个不同异常类型后不再发送；相同事件类型和异常类型仍只发送一次 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.omits-untrusted-error-content` | 自动错误日志不得上传异常原文或任意 stack 文本；JSON 形式的 Authorization/Cookie、Bearer token、URL 参数、文件路径、身份证号及任意用户内容均不会进入 body，只保留固定异常摘要和允许格式的栈帧 | Service/输出契约 + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.disabled-does-not-install-reporting` | 未设置 `OMAO_ENABLE_CLIENT_ERROR_LOGS=true` 时不安装全局上报 handler、不创建错误日志网络请求；开启后才注册 handler | Service + feature-gate seam | ✅ | `test/core/error/client_error_reporter_test.dart` |
| `core.diagnostics.error-log.uncaught-errors-report-without-blocking-ui` | Flutter 框架异常、平台未捕获异常和 Zone 未捕获异常均交由上报器处理，同时保持原有错误呈现；上报 Future 不阻塞 UI | Service + fake reporter | ✅ | `test/core/error/client_error_reporter_test.dart` |
| `core.router.startup.resolves-route` | 登录态变化后，受保护页、认证页和注册/协议/隐私例外进入预期 Flutter 路由 | Router/Widget + Riverpod harness | ✅ | `test/core/router/app_router_test.dart` |
| `core.router.exploration.opens-for-authenticated-user` | 已登录用户访问 `/exploration` 时保持在体感探索路由，不被认证重定向拦截 | Router/Widget + Riverpod harness | ✅ | 同上 |
| `core.router.unknown-in-app.retains-current-route` | App 内部导航到非法或不存在的路由时，保留当前有效页面，不进入默认错误页 | Router/Widget + Riverpod harness | ✅ | 同上 |
| `core.startup.unity-prewarm.degrades-silently` | Unity 启动预热失败后静默降级，不阻断登录/主页流程，也不对未进入剧情的用户显示错误 | Widget + mock channel | ✅ | `test/core/startup/startup_failure_recovery_test.dart` |
| `core.startup.failure.retries-do-not-repeat-unity-initialization` | 同一启动会话重复请求 Unity 预热时复用首次 Future；成功或失败后都不重复调用原生初始化 | Service | ✅ | `test/core/startup/startup_bootstrap_test.dart` |
| `core.startup.failure.unity-init-error-degrades-once` | Unity 初始化首次失败后静默降级；同一启动会话后续请求复用已完成的失败结果，不重复调用原生初始化 | Service | ✅ | 同上 |
| `core.bluetooth.protocol.encodes-payload` | `BleSignal` 的通道值、时长和延迟编码为正确五字节协议包，并处理边界截断与空包兜底 | Domain | ✅ | `test/core/bluetooth/ble_device_protocol_test.dart` |
| `core.bluetooth.protocol.boundary-payload.matches-baseline` | 边界强度值的双通道 BLE payload 保持字节级基线兼容 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_protocol_golden_test.dart` |
| `core.bluetooth.connection.coalesces-same-device-requests` | 自动单设备选择与用户点击等并发入口请求同一设备时，复用同一个连接 Future，只能发起一次原生 `connect` | Service + fake BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.user-disconnect-cancels-inflight-recovery` | 平台掉线已启动自动恢复、尚在退避等待时用户手动断开；恢复继续后必须识别已撤销的连接意图，不得再次调用原生 `connect` | Service 集成 + 可控 recovery fake BLE | ✅ | 同上 |
| `core.bluetooth.arbitrator.prioritizes-source` | story、resonance、preset 多来源同时发信时按优先级接收、释放和停止 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.network.auth-interceptor.injects-token` | 本地有 token 时，出站请求自动附带 `satoken` header 与 `Cookie: satoken=…` | Client + fake storage | ✅ | `test/core/network/auth_interceptor_test.dart` |
| `core.network.auth-interceptor.force-logout-on-401` | HTTP 401 或业务 code `401`/`1020` 时清 token 并触发强退回调；并发响应只触发一次 | Client + fake storage | ✅ | 同上 |
| `core.network.auth-interceptor.skips-auth-paths` | `/auth/login` 等鉴权相关路径不触发强退；`getCurrentUserInfo` 仍可触发（供 heartbeat 踢下线） | Client + fake storage | ✅ | 同上 |
| `shared.task-progress-dialog.non-cancellable` | `canCancel: false` 时不显示取消按键 | Widget | ✅ | `test/shared/widgets/omao_task_progress_dialog_test.dart` |
| `shared.task-progress-dialog.cancellable` | 默认可取消模式保留取消入口并触发回调 | Widget | ✅ | 同上 |
| `shared.task-progress-dialog.blocks-system-back-when-requested` | `blockBackNavigation: true` 时，系统返回键不得关闭处理中弹窗；仅任务句柄可关闭它 | Widget | ✅ | 同上 |
| `core.bluetooth.sender.idle-stops-timer` | `BleSignalSender` 收到 idle 信号后停止 200ms 定时发送；断连时 skip/stop 行为符合预期 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.network.session-heartbeat.starts-on-login` | 登录后启动 session 定时检查，登出后取消 timer，网络错误不触发强退 | Provider + fake API + 短间隔 override | ✅ | `test/core/network/session_heartbeat_test.dart` |
--- 

### 2.2 账号会话状态

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.auth-interceptor.late-old-session-401-does-not-clear-new-session-token` | 旧会话业务码 `1020` 晚到时，不触发强退且不得清除新 token | Client + fake HTTP / token storage | ✅ | `test/core/network/auth_interceptor_test.dart` |
| `core.network.auth-interceptor.late-old-session-http-401-does-not-clear-new-session-token` | 旧会话 HTTP `401` 晚到时，不触发强退且不得清除新 token | Client + fake HTTP / token storage | ✅ | 同上 |
| `core.network.auth-interceptor.new-session-can-force-logout-after-an-earlier-force-logout` | 已处理过旧会话强退后，新会话仍可因新的 `401`/`1020` 触发一次强制退出 | Client + fake HTTP / token storage | ✅ | 同上 |
| `core.network.auth-interceptor.preserves-captured-credentials-over-current-storage` | 本地 token 已切换为 B 时，请求级冻结凭据仍只发送 A 的 token | Client + fake HTTP / token storage | ✅ | 同上 |
| `core.network.auth-interceptor.public-recovery-request-does-not-inherit-current-token` | 未登录找回密码请求不继承当前已登录账号的 token/Cookie | Client + fake HTTP | ✅ | 同上 |
| `auth.login.provider-updates-session` | 首次成功登录后显式开启共鸣、后台控制和播放器 gate | Provider + Riverpod harness | ✅ | `test/features/auth/application/auth_state_test.dart` |
| `auth.force-logout.ignores-a-stale-session-generation` | 认证层收到非当前 generation 的强退请求时，保留当前登录态且不执行 participant 终止 | Provider + Riverpod harness | ✅ | 同上 |
| `auth.security-operation.freezes-credentials-and-blocks-login` | 改密等安全操作冻结 A 凭据；操作完成前 B 登录必须排队 | Provider + Riverpod harness | ✅ | 同上 |
| `auth.security-operation.rejects-request-after-session-ends` | 安全操作跨 await 后若会话已终止，禁止继续构造/发送请求 | Provider + Riverpod harness | ✅ | 同上 |
| `auth.logout.success-clears-session` | 手动退出进入统一协调器并清理本地认证与会话状态 | Provider + Riverpod harness | ✅ | 同上 |
| `auth.force-logout.clears-state-and-user-data` | 401/1020 强退同步关闭输出，并异步清理用户存储与 token | Provider + Riverpod harness | ✅ | 同上 |
| `auth.account-deactivation.closes-output-before-local-logout` | 销户由认证层单一事务执行：先关闸，以 A 的冻结凭据提交，再清理 A；新 token 不被误删 | Provider + Riverpod harness | ✅ | 同上 |
| `auth.account-deactivation.failure-keeps-login-queued-and-preserves-relogin-token` | 销户超时/失败时认证锁持续到 scoped 清理结束；同账号新 token 不被旧 cleanup 删除，后续登录才可开始 | Provider + Riverpod harness | ✅ | 同上 |
| `core.session.account-security-operation-scope.frozen-request-options.single-use` | 活跃 A 会话的安全操作请求只能取得一次冻结的 `satoken` 请求选项；第二次读取抛出 `StateError` | Domain | ✅ | `test/core/session/account_security_operation_scope_test.dart` |
| `core.session.account-security-operation-scope.normal-request.rejects-after-termination` | 正常改密操作在会话开始终止后不得再取得请求选项 | Domain | ✅ | 同上 |
| `core.session.account-security-operation-scope.deactivation-request.allows-frozen-options-after-output-closes` | 销户操作允许在开始终止、输出已关闭后取得一次冻结的 A 凭据，但仍禁止第二次取得 | Domain | ✅ | 同上 |
| `BLE output cleanup continues to core safety stop after earlier errors` | 停止信号模式或隐藏悬浮控制抛错时，仍继续执行核心 BLE 安全停止步骤 | Application service | ✅ | `test/features/controller/application/ble_output_session_participant_test.dart` |
| `BLE output cleanup isolates a core BLE failure` | 核心 BLE 步骤自身抛错时被隔离并记录，不能中断会话终止协调流程 | Application service | ✅ | 同上 |
| `BLE-participant-disconnects-when-safety-stop-throws` | 零强度安全包写入出现非超时异常时，仍在 `finally` 执行用户主动断连 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_session_participant_test.dart` |
| `BLE-participant-disconnects-when-stop-scan-throws` | 退出时先停止 BLE 扫描；即使 `stopScan()` 异常仍继续断开连接 | Service + fake BLE | ✅ | 同上 |
| `BLE-participant-closes-output-before-disconnecting` | BLE participant 先撤销输出、发送安全零包、停止扫描，再执行断连 | Service + fake BLE | ✅ | 同上 |
| `anonymous-session-rejects-normal-output-until-explicitly-activated` | 发送端在未显式激活会话时拒绝普通信号；显式激活后才允许输出 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.forwards-captured-session-generation` | 普通 BLE 包将激活时捕获的 generation 传入最终 session-aware transport | Service + fake BLE | ✅ | 同上 |
| `core.bluetooth.sender.termination-rejects-late-output` | 终止后 timer 停止、仅发送一次安全零包，后续普通信号不再写入 | Service + fake BLE | ✅ | 同上 |
| `core.bluetooth.arbitrator.anonymous-session-rejects-all-producers` | 仲裁器在匿名态拒绝授权、普通信号和剧情独占控制 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.terminated-session-rejects-stale-producers` | 终止后旧授权、重连回调和剧情准备均不能重新激活 BLE 输出 | Service + fake BLE | ✅ | 同上 |
| `signal.mode.anonymous-session-rejects-user-output` | 匿名态拒绝预设/共鸣强度输入，保持 mode off，并验证播放 gate 未开启 | Provider + Riverpod harness | ✅ | `test/features/resonance/application/signal_mode_notifier_test.dart` |
| `signal.mode.session-lease-preserves-existing-output-contracts` | 共鸣/预设模式控制在显式 active lease 下保持原有切换和匿名态拒绝语义 | Provider + Riverpod harness | ✅ | 同上 |
| `core.session.lease.same-user-relogin-remains-invalid` | 同一账号退出后再次登录时，旧 lease 仍永久失效，新 lease 使用新 generation | Domain | ✅ | `test/core/session/session_lifecycle_test.dart` |
| `core.session.lease.anonymous-rejects-creation` | 匿名态不能取得 active lease，也不能启动需要账号会话的任务 | Domain | ✅ | 同上 |
| `core.session.lifecycle.state-transition-and-idempotent-termination` | 覆盖匿名→活动→终止→匿名、同步关闸、并发终止复用、过期完成忽略和终止中禁止新会话 | Domain | ✅ | 同上 |
| `core.session.task-registry.invalidates-each-task-once` | 同一 generation 被重复作废时，每个已登记任务的 cancel 最多执行一次 | Service | ✅ | `test/core/session/session_task_registry_test.dart` |
| `core.session.task-registry.cancellation-errors-are-isolated` | 一个任务 cancel 抛错时，后续任务仍被作废，并记录对应错误 | Service | ✅ | 同上 |
| `core.session.task-registry.late-registration-is-cancelled` | 已失效 lease 的迟到任务登记会立即触发其 cancel，不可重新进入活动集合 | Service | ✅ | 同上 |
| `core.session.task-registry.run-rejects-invalidated-lease-before-start` | 已失效 lease 调用原子 `run()` 时不会执行启动函数，且可选 cancel 被隔离执行 | Service | ✅ | 同上 |
| `core.session.task-registry.run-releases-completed-task` | 已完成任务自动注销，后续 generation 作废不会重复取消 | Service | ✅ | 同上 |
| `core.session.shutdown.invalidates-tasks-before-participants` | 终止同步关闸后，先作废旧 generation 任务，再执行 BLE/音频等 participant 清理 | Service | ✅ | `test/core/session/session_shutdown_coordinator_test.dart` |
| `core.session.shutdown.timeout-completes-anonymization` | participant 永久 pending 时，deadline 后仍继续后续清理并完成 anonymous 转换 | Service | ✅ | 同上 |
| `core.session.shutdown.orders-and-isolates-participants` | participant 在关闸后按注册顺序运行；单项异常不阻断后续清理；匿名态不运行 participant | Service | ✅ | 同上 |
| `core.session.shutdown.concurrent-callers-share-cleanup` | 并发退出调用复用同一 cleanup Future，participant 仅执行一次 | Service | ✅ | 同上 |
| `resonance.player.stale-initialize-cannot-load-or-play-after-relogin` | A 的音频初始化晚到且 B 已创建新会话时，旧任务不得设置 source、播放或写入 B 的播放器状态 | Provider + fake audio service | ✅ | `test/features/resonance/application/player_session_lease_test.dart` |
| `resonance.player.final-executor-rejects-stale-session` | 播放器加载的旧会话续体在重登后不得设置 source、播放或写入新会话 UI | Provider + fake audio service | ✅ | 同上 |
| `controller-connection.termination-rejects-late-scan-and-connect` | 会话终止后旧扫描结果和连接请求均被 Lease 拒绝，匿名 UI 不保留候选设备 | Provider + fake BLE | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller-connection.stale-connect-failure-does-not-update-ui` | 旧连接失败、ready 状态和设备信息晚到时，连接状态、设备名、电量不得污染匿名会话 | Provider + fake BLE | ✅ | 同上 |
| `controller-connection.termination-rejects-late-scan-and-connect` | 终止后旧扫描、连接状态和设备信息不得改写匿名连接 UI | Provider + fake BLE | ✅ | 同上 |
| `core.network.session-heartbeat.lifecycle-termination-cancels-timer-before-auth-state-changes` | lifecycle 先进入 terminating 时，心跳 timer 立即停止，即使认证 UI 状态尚未切换 | Provider + fake API | ✅ | `test/core/network/session_heartbeat_test.dart` |
| `core.network.session-heartbeat.login-starts-and-logout-cancels-timer` | active 会话启动心跳，退出后取消 timer；网络错误不错误强退 | Provider + fake API | ✅ | 同上 |
| `story-sync.flush-failure-after-termination-does-not-start-pull` | 旧会话 flush 在终止后抛错时，不得继续 pull/同步剧情；取消异常被隔离 | Provider + fake story repository | ✅ | `test/features/story/application/story_account_sync_test.dart` |
| `story-sync.flush-failure-after-termination-does-not-start-pull` | 剧情同步在终止后的失败/迟到结果不再触发 pull 或逐项写入 | Provider + fake story repository | ✅ | 同上 |
| `core.bluetooth.connection-manager.rejects-invalidated-session-generation` | 最终 GATT 写入边界拒绝已失效 generation 的普通包；安全包不受该规则阻断 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `account.password.code.screen-sends-and-submits` | 验证码改密成功后按发起 scope 的 generation 触发强制退出 | Widget + provider fake | ✅ | `test/features/profile/presentation/change_password_code_screen_test.dart` |
| `auth.account-switch.terminates-old-session-before-activating-new-one` | 不同账号登录时旧会话先完成终止，再激活新用户存储与新 generation | Provider + Riverpod harness | ✅ | 同上 |

2.2 全量 Flutter 测试于本轮执行通过（`flutter test`，149 项）。真机 BLE/音频/Android 悬浮窗与服务端旧写请求拒绝属于外部验收，不计入本表的自动化通过项。

### 2.3.1 数据库基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.database.user.isolates-records` | 不同用户的数据库、存储路径和查询结果互不串数据 | Service + 独立真实 SQLite | ✅ | `test/core/storage/user_storage_service_test.dart` |
| `core.database.waveform.save.persists-keyframes` | 写入波形主记录和关键帧后可按 id/频道完整读回，关键帧按时间排序 | DAO + 内存 Drift | ✅ | `test/core/database/controller_dao_test.dart` |
| `core.database.waveform.delete.cleans-dependents` | 删除波形后关键帧与常用槽位均不得残留，避免后续读到失效关联数据 | DAO/Repository + 内存 Drift | ✅ | 同上 |
| `core.database.foreign-keys.enables-on-open` | 新建或重新打开 v15 用户库时，连接必须启用 `PRAGMA foreign_keys`；`favorite_slots` 对被引用波形的删除限制才能实际生效。 | Schema + 真实 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `core.database.migration.v14-to-v15.favorite-slot-delete-is-restricted` | 已包含波形、关键帧和常用槽位的 v14 用户库升级到 v15 后，保留全部有效数据；删除被 `favorite_slots` 引用的波形必须受 `ON DELETE RESTRICT` 阻止，不能隐式级联删除槽位。 | Migration + 临时文件 SQLite | ✅ | 同上 |
| `core.database.migration.v14-to-v15.normalizes-favorite-slot-delete-action` | v14 `favorite_slots` 外键被外部写库改为 `CASCADE`、`SET NULL` 等删除动作时，升级必须重建为 v15 的 `RESTRICT`，并保留有效槽位。 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v14-to-v15.foreign-key-rebuild-failure-rolls-back-and-retries` | v14→v15 控制器表重建中发生失败时，波形、关键帧、槽位及旧 schema 必须整体回滚；修正故障后可安全重试升级。 | Migration + 真实 SQLite + 故障 schema | ✅ | 同上 |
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
| `core.database.user.device-binding.upsert-orders-and-deactivates` | 设备绑定按绑定时间倒序读取；同一绑定保存时更新，批量停用后不存在活动绑定且其他字段保留 | DAO + 内存 Drift | ✅ | 同上 |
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




### 2.3.2.1 数据库 - 官方预设波形更新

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
| `core.database.migration.v13-to-v15.normalizes-waveform-keyframe-foreign-key-actions` | 数据库已标记 v13 且 `waveform_keyframes` 外键被改为 `ON DELETE CASCADE` 等非标准动作时，升级恢复 v15 的标准 `NO ACTION` 语义。 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v15.normalizes-favorite-slot-foreign-key-actions` | 已标记 v13 的 `favorite_slots` 外键带有 `CASCADE`、`SET NULL` 等非标准更新/删除动作时，升级重建为 v15 的 `ON DELETE RESTRICT`；已有有效槽位必须保留。 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v14.adds-missing-v9-identity-columns-without-rebuilding` | v13 的三张控制器表及关联均正确、但 `kind`、`official_key`、`content_revision` 缺失时，仅补齐身份列和官方 key 索引；既有自定义 id、关键帧与槽位不重建、不丢失 | Migration + 真实 SQLite | ✅ | 同上 |
| `core.database.migration.v13-to-v15.normalizes-controller-foreign-key-update-actions` | `waveform_keyframes` 或 `favorite_slots` 外键为 `ON UPDATE CASCADE`、`SET NULL` 等非标准更新动作时，升级重建；关键帧恢复 `NO ACTION`，常用槽位恢复 v15 规定的 `ON DELETE RESTRICT`。 | Migration + 真实 SQLite | ✅ | 同上 |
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
| `controller.write-coordinator.rejects-local-config-legacy-remote-and-device-binding-after-lease-expiry` | 本地配置补齐、旧远端响应配置应用与设备绑定写入必须同样经过用户库写队列；账号切换/登出令 lease 失效后，三者均不得落库 | Repository + 真实 SQLite + 失效协调器 | ✅ | 同上 |
| `controller.device-binding.save-rolls-back-deactivation-on-failure` | 保存新设备绑定时，停用旧绑定与写入新绑定必须在同一 DAO 事务中；新写入失败时原活跃绑定保持不变 | Repository + 真实 SQLite + 注入 trigger 故障 | ✅ | 同上 |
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


### 2.4.1 网络基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `device.history.fetch.maps-success-response` | GET `/userDevices/me`，兼容数值/字符串 `code` 的 0/200 成功响应，并将合法设备记录映射为领域模型 | Repository + fake HTTP | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.history.fetch.reports-server-failure` | 设备历史接口返回非 0/200 时抛出服务端 `message`/`msg`；网络异常继续向调用方传播 | Repository + fake HTTP | ✅ | 同上 |
| `device.history.fetch.non-list-returns-empty` | 成功响应的 `data` 为 null、非 List 或含非法项时返回空或仅保留可映射设备，不抛类型异常 | Repository + fake HTTP | ✅ | 同上 |
| `device.history.has-ever-connected.returns-any-connected-record` | 设备历史为空时返回 false；任一设备已连接时返回 true | Repository + fake HTTP | ✅ | 同上 |
| `device.history.connection.serializes-contract` | POST `/userDevices` 时 trim 序列号和可选型号/品牌，发送连接次数、首末连接时间及后端约定时间格式 | Repository + fake HTTP | ✅ | 同上 |
| `device.history.connection.empty-serial.skips-request` | 空白设备序列号不发送请求 | Repository + fake HTTP | ✅ | 同上 |
| `device.history.connection.failure-is-contained` | 设备历史上报遇到网络或业务失败时不向连接流程抛异常，且不产生额外请求 | Repository + fake HTTP | ✅ | 同上 |
| `story.progress.pull.trims-story-code-and-persists-checkpoints` | GET trim 后的 `/checkPoints/storyProcess/{storyCode}`，映射远端 checkpoint 多种字段形式并 upsert 至真实 DAO 后读回 | Repository + fake HTTP + 内存 Drift | ✅ | `test/features/story/data/story_repository_test.dart` |
| `story.progress.pull.empty-story.skips-request` | 空白 story ID 返回空列表且不发送请求 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `story.progress.pull.non-list.keeps-local-checkpoints` | 服务端成功但 `data` 非 List 时保留并返回已有本地 checkpoint，不清空本地数据 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `story.progress.pull.server-failure.reports-message` | 拉取接口业务失败时抛出服务端消息且不对本地 checkpoint 产生部分写入 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `story.progress.upload.serializes-resolved-order` | POST `/userProgresses/batchCreate`，发送 trim 后的剧情/检查点/角色、解析出的顺序和后端约定时间格式 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `story.progress.upload.missing-order.skips-request` | 无法从本地 checkpoint 或编码解析顺序时不发送上传请求 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `story.progress.upload.server-failure.reports-message` | 上传接口业务失败时抛出服务端消息 | Repository + fake HTTP + 内存 Drift | ✅ | 同上 |
| `core.network.api-client.put.serializes-payload` | PUT 的方法、路径、查询参数、JSON body 与 Options 正确传递至 Dio | Client + fake HTTP | ✅ | `test/core/network/api_client_test.dart` |
| `core.network.api-client.multipart.sets-content-type` | `FormData` 请求使用 multipart content type；普通 JSON 请求不被改写 | Client + fake HTTP | ✅ | 同上 |
| `core.network.api-client.null-data.throws-bad-response` | HTTP 响应解码为 null data 时抛出 `DioExceptionType.badResponse` | Client + fake HTTP | ✅ | 同上 |
| `core.network.error.receive-timeout.maps-display-message` | `DioExceptionType.receiveTimeout` 经 `NetworkException.fromDio` 映射为稳定的连接超时错误码和面向用户的提示文案 | Error mapping | ✅ | `test/core/error/omao_exception_test.dart` |
| `core.network.error.connection-error.maps-display-message` | `DioExceptionType.connectionError` 经 `NetworkException.fromDio` 映射为稳定的连接超时错误码和面向用户的提示文案 | Error mapping | ✅ | 同上 |

重试与取消尚未登记为测试合同：当前 `ApiClient` 未定义重试条件、次数、退避、POST 幂等性或取消语义。产品策略明确并实现为可注入能力后，再登记次数、退避和取消无副作用用例。


### 2.4.2 服务端接口测试

本节登记 HTTP 请求/响应协议、预发联调和灰度验收；基础或组件测试保留在“2.1 Core 覆盖”。`⏸️` 项不计入 `flutter test` 覆盖率，不能因客户端单测通过而跳过。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.request-metadata.enriches-basic-and-risk-headers` | 普通请求统一携带基础设备/App header 与一次性请求关联 ID；显式标记的高风险请求额外携带 Base64URL 风险扩展，普通请求不得携带该扩展 | HTTP 输出契约 + fake HTTP | ✅ | `test/core/network/app_metadata_interceptor_test.dart` |
| `core.network.risk-context.high-risk-paths-carry-header` | 登录/注册及验证码、实名认证、改密/找回密码、注销、兑换码、绑定外设的真实 repository 请求均显式标记并最终携带风险扩展；当前已覆盖代表性路径，剩余路径待补齐 | Repository + fake HTTP | 🟡 | `test/features/auth/data/auth_repository_test.dart`、`test/features/profile/data/profile_repository_test.dart`、`test/features/permission/data/permission_repository_test.dart` |
| `device.history.connection.omits-risk-context` | 与绑定外设共用 `/userDevices` 的设备连接历史上报不得携带 `X-Client-Ext`，防止按 URL 误判为高风险操作 | Repository + fake HTTP | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `core.diagnostics.error-log.sends-sanitized-context` | 自动错误日志向独立端点发送版本、设备和屏幕诊断上下文；密码、token、手机号等敏感值必须脱敏 | HTTP 输出契约 + fake HTTP | ✅ | `test/core/error/client_error_reporter_test.dart` |
| `core.diagnostics.error-log.skips-anonymous-or-invalid-session` | 自动错误日志在匿名、空会话、损坏 token 或凭证读取失败时不创建网络请求，不消耗上报配额 | HTTP 输出契约 + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.attaches-current-session-credentials` | 自动错误日志请求显式携带当前 `satoken` 和 Cookie，但不接入会触发登出的通用认证拦截器 | HTTP 输出契约 + fake HTTP | ✅ | 同上 |
| `core.network.contract.server-parses-all-header-variants` | 后端对基础 header、空/合法/非法/未知版本/超长 `X-Client-Ext` 分别规范化、忽略或记录 `risk_ext_invalid`，主业务结果不受非法扩展影响 | 后端集成测试 | ⏸️ | 后端 CI |
| `core.diagnostics.error-log.server-validates-retention-and-redaction` | 后端拒绝超长或非法错误 body，二次脱敏敏感字段，限制查询权限并按 30 天自动删除；网关访问日志不记录完整 body/header | 后端集成测试 + 存储审计 | ⏸️ | 后端 CI / 数据治理任务 |
| `core.diagnostics.error-log.server-authenticates-and-rate-limits` | 后端拒绝匿名/失效会话日志；按账号、IP、设备上下文和错误指纹限流、采样、去重；超限不会写入日志或影响业务请求 | 后端集成测试 + 压测 | ⏸️ | 后端 CI / 网关限流配置 |
| `core.network.rollout.correlates-request-id-end-to-end` | 预发环境响应回传同一 `X-Request-Id`，并可通过该 ID 关联风险扩展解析状态与错误日志接收结果 | 预发端到端 + 抓包 | ⏸️ | 预发环境 / 后端监控 |
| `core.network.rollout.progresses-without-business-regression` | 1%→5%→20%→50%→100% 灰度期间，解析失败率、认证/改密/注销成功率、验证码挑战率与人工复核误伤率均不越过预设阈值；异常时可关闭规则并恢复仅观测 | 生产灰度验收 | ⏸️ | 发布平台 / 监控看板 / 安全复核 |
| `core.network.request-metadata.preserves-caller-request-id` | 调用方已提供 `X-Request-Id` 时必须原样透传；未提供时才生成单次 UUID，且不得持久化为设备标识 | Client + fake HTTP | ✅ | `test/core/network/app_metadata_interceptor_test.dart` |
| `core.network.request-metadata.collection-failure-degrades` | `PackageInfo`、设备信息或扩展信息采集抛错时，普通业务请求仍可继续；基础字段按约定降级为 `unknown`，高风险扩展不发送 | Client + fake HTTP | ✅ | 同上 |
| `core.network.request-metadata.collection-timeout-degrades-without-blocking-requests` | PackageInfo 或设备平台调用永不返回时，基础请求在 300ms 采集上限后仍会发出并使用 `unknown`；超时降级结果被缓存，后续请求不重复等待或重复调用平台通道 | Client + fake HTTP + pending Future | ✅ | 同上 |
| `core.network.request-metadata.caches-process-stable-values` | 同一进程的连续请求只读取一次 App、设备和 ROM 元数据，后续请求复用缓存但各自有新的请求关联 ID | Client + fake HTTP + call counter | ✅ | 同上 |
| `core.network.risk-context.collector-failure-omits-header` | Android ROM 原生通道抛错、返回非字符串或空 map 时，安全降级为不发送 `X-Client-Ext` | Adapter + mock MethodChannel | ✅ | `test/core/network/client_risk_metadata_test.dart` |
| `core.network.risk-context.collector-timeout-omits-header` | Android ROM 原生通道永不返回时，采集器在 300ms 上限后降级为空扩展；高风险请求仍按时发出且不带 `X-Client-Ext` | Adapter + pending Future + fake HTTP | ✅ | `test/core/network/client_risk_metadata_test.dart`、`test/core/network/app_metadata_interceptor_test.dart` |

### 2.5 存储

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|

| `core.storage.media-path.relative.preserves` | 导入目录及其子目录的绝对路径转换为可持久化的相对路径，且可无损还原 | Domain | ✅ | `test/core/storage/media_path_resolver_test.dart` |
| `core.storage.media-path.legacy.resolves` | 旧版仅存文件名的字幕路径仍能在历史子目录中被找到 | Domain + 临时目录 | ✅ | 同上 |
| `core.storage.media-path.flat-file.preserves-name` | imports 根目录下的媒体文件仅存文件名，resolve 时可还原为绝对路径 | Domain | ✅ | 同上 |
| `core.storage.media-path.resolve.restores-subdirectory` | 带子目录的相对路径 resolve 后指向 imports 下正确绝对路径 | Domain | ✅ | 同上 |
| `core.storage.media-path.migration.repairs-stored` | 启动时 `MediaPathMigration` 将库内绝对路径改写为相对路径，重复执行幂等 | Service + 内存 Drift + 临时目录 | ✅ | `test/core/storage/media_path_migration_test.dart` |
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


### 2.6 平台

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.platform.native.prewarm.failure-degrades` | `tryInitUnityEngine` 遇到 `PlatformException` 或 `MissingPluginException` 返回 false，不阻断启动 | Adapter + mock channel | ✅ | `test/core/platform/native_bridge_test.dart` |
| `core.platform.native.lifecycle.serializes-methods` | `switchToUnity`、`switchToFlutter`、`initUnityEngine`、`destroyUnityEngine` 分别调用既定方法名、无多余参数，成功空返回可完成 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.risk-metadata.native-collector.degrades-on-unsupported-rom` | Android 真机/原生测试验证白名单 `getprop` 读取；不支持 ROM、命令失败或字段为空时返回空 map，不读取唯一设备标识 | Android 原生测试 + 真机回归 | ⏸️ | `android/app/src/main/kotlin/com/erotouch/omao/RiskDeviceMetadataHost.kt` |
| `core.platform.risk-metadata.ios-omits-header` | iOS 真机验证高风险请求不读取 ROM/市场机型，也不会生成 `X-Client-Ext`；基础 header 仍可用 | iOS 真机回归 + 抓包 | ⏸️ | `ios/`、真机回归 |
| `core.platform.unity-message.roundtrips-json` | `UnityMessage` JSON 序列化/反序列化合同稳定，type 与 data 字段不丢失 | Domain | ✅ | `test/core/platform/unity_message_test.dart` |
| `core.platform.unity-bridge.send.serializes-and-contains-failure` | `sendToUnity` 发送完整 JSON payload；`PlatformException` 或 `MissingPluginException` 不向调用方传播 | Adapter + mock channel | ✅ | `test/core/platform/unity_bridge_test.dart` |
| `core.platform.unity-bridge.inbound.parses-and-ignores-invalid` | `onUnityMessage` 解析合法 JSON；畸形 JSON、非字符串参数和未知 channel 方法不发出错误事件 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.unity-bridge.dispose.clears-inbound-handler` | dispose 后清除 `com.omao/unity` 入站 handler，不再处理迟到消息或向已关闭 stream 写入；不改变 Unity 消息协议 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.background-control.outbound.serializes-contract` | Android 下 overlay 权限、浮窗显示/隐藏、会话失效、退后台和 UI 同步均调用正确方法名及完整参数；bool 空值返回 false | Adapter + mock channel + Android target override | ✅ | 同上 |
| `core.platform.background-control.inbound.maps-valid-actions` | 原生 `onChannelLevelChanged`、`onOpenAppFromFloating`、`onOverlayPermissionGranted` 映射为正确 action，保留可选 session generation | Adapter + mock channel + stream | ✅ | 同上 |
| `core.platform.background-control.inbound.invalid-is-ignored-and-dispose-clears-handler` | 非法参数或未知方法不发 action；dispose 后不保留 handler | Adapter + mock channel + stream | ✅ | 同上 |
| `core.platform.background-control.failure-and-missing-plugin-degrade` | Android channel 的 `PlatformException` 与 `MissingPluginException` 安全降级：bool 查询回退 false，void 操作完成但不抛出，不使控制流程崩溃 | Adapter + mock channel + Android target override | ✅ | 同上 |
| `core.platform.translation.empty-input.skips-channel` | 空 texts 直接返回空列表，不调用 channel | Adapter + mock channel | ✅ | `test/core/platform/text_translation_bridge_test.dart` |
| `core.platform.translation.serializes-and-maps-response` | `translateBatch` 发送 texts/sourceLanguage/targetLanguage；成功结果按字符串列表返回 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.translation.null-platform-error-and-missing-plugin-map` | null 结果、`PlatformException`、`MissingPluginException` 均转换为稳定、可展示的错误 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.audio-analysis.serializes-success-empty-and-platform-error` | 移动端调用 `analyzeAudio` 传递 `audioFilePath`；成功返回 JSON，空结果和 `PlatformException` 映射为稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | `test/core/platform/audio_bridges_test.dart` |
| `core.platform.audio-analysis.missing-plugin-degrades` | 移动端缺少音频分析插件时转换为“当前平台暂不支持音频分析”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-artwork.serializes-success-empty-and-platform-error` | 移动端调用 `extractEmbeddedArtwork` 传递 input/output 路径；有效路径返回、null/空返回 null、`PlatformException` 映射稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-artwork.missing-plugin-degrades` | 移动端缺少封面提取插件时转换为“当前平台暂不支持音频封面提取”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-metadata.serializes-and-normalizes-response` | 移动端调用 `extractEmbeddedMetadata` 传递 inputPath；有效字段 trim，null/空 map/全空字段返回 null | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-metadata.platform-error-and-missing-plugin-degrade` | `PlatformException` 与缺插件转换为稳定可展示结果；缺插件提示“当前平台暂不支持音频元信息读取” | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-extraction.serializes-success-empty-and-platform-error` | 移动端调用 `extractAudio` 传递 input/output 路径；有效路径返回，空值与 `PlatformException` 转换为稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-extraction.missing-plugin-degrades` | 移动端缺少媒体抽取插件时转换为“当前平台暂不支持视频音频抽取”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-store.export.serializes-success-empty-and-platform-error` | 导出保存 channel 发送文件路径、显示名和 MIME；成功 URI、空 URI、`PlatformException` 均符合导出服务合同 | Service + mock channel | ✅ | `test/features/resonance/application/export_service_test.dart` |
| `core.platform.media-store.export.missing-plugin-degrades` | 缺少 MediaStore channel 时转换为“当前设备暂不支持保存到下载目录”，不暴露裸插件异常 | Service + mock channel | ✅ | 同上 |

说明：四个音频 bridge 与导出服务均通过可选的平台能力判断注入覆盖移动端 channel 分支；默认实现仍使用 `dart:io Platform`，不改变正常运行时的平台分支。所有“缺插件降级”项均以测试固定用户可见结果，不能把裸插件异常当作通过。

### 2.7 强制登录和门禁

门禁解除条件：仅在以下任一情形成立时解除已持久化的强制更新门禁：

1. 当前安装版本达到或高于本地 `RequiredUpdateRecord.requiredVersion`。
2. 检查更新响应明确要求撤销：`revokeRequiredUpdate == true`，且 `revokedRequiredVersion` 与本地 `requiredVersion` 精确一致；同时本次响应不得仍为强更（`forceUpdate != true`），且本地版本不得低于本次 `minSupportedVersion`。

接口字段缺失或非法、撤销目标不匹配、普通 `forceUpdate=false`、网络失败/离线、下载或安装失败，均不得解除门禁。若同一响应同时携带撤销与新的强更策略，新的强更门禁优先保留。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.app-metadata.adds-version-and-platform-to-every-request` | 经全局 Dio 发出的公开、认证和免认证请求均覆盖/携带 `X-App-Version`、`X-Platform`；调用方传入的伪造值不得覆盖安装包真实值 | Interceptor + fake HTTP | ✅ | `test/core/network/app_metadata_interceptor_test.dart` |
| `core.network.update-check.local-override-is-debug-only` | 本地检查更新 URL 仅在 Debug、显式启用开关和非空地址同时满足时生效；Profile/预发与 Release/生产即使传入完整本地参数也必须使用生产 `/app/check-update` 路径 | Endpoint policy / compile-time define | ✅ | `test/core/network/api_endpoints_test.dart` |
| `profile.update-check.maps-server-force-and-min-supported-version` | `hasUpdate`、严格布尔 `forceUpdate`、可选 `minSupportedVersion` 映射到 `AppVersion`；iOS `downloadUrl=null` 与 App Store URL 正常保留 | Repository + fake API | ✅ | `test/features/profile/data/profile_repository_test.dart` |
| `profile.update-check.invalid-force-value-is-not-forced` | `forceUpdate` 为字符串、数字、null 或缺失时不得触发强制状态；缺失 `hasUpdate` 时仅为兼容旧响应而回退到本地版本比较 | Repository + fake API | ✅ | 同上 |
| `profile.app-update-dialog.default-content-and-platform-action` | 普通更新弹窗在无 `changelog` 时展示稳定默认说明；Android 使用 APK 下载动作、iOS 使用外部 App Store 动作 | Widget + injected platform action | ✅ | `test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.required-update-record.roundtrips-app-scope` | 强制更新记录以应用级 SharedPreferences 保存和恢复；记录包含 required/latest version、下载地址、商店地址与更新说明，且不依赖登录用户 | Storage + mock SharedPreferences | ✅ | `test/features/profile/application/required_update_storage_test.dart` |
| `profile.required-update-record.malformed-does-not-unlock` | JSON 损坏、缺少 required/latest version、非法字段类型时安全忽略该损坏记录且不抛异常；不得将其解释为“已升级” | Storage + mock SharedPreferences | ✅ | `test/features/profile/application/required_update_storage_test.dart` |
| `profile.required-update.coordinator.activates-for-force-or-minimum-version` | `hasUpdate && forceUpdate` 或安装版本低于 `minSupportedVersion` 时写入记录并发布 `requiredUpdate`；可选更新不得写入 | Coordinator + fake Repository/Storage/PackageInfo | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.coordinator.cancelled-manual-check-still-locks` | 手动检查的 loading 被取消、自动检查页面 context 已卸载时，已返回的强制结果仍必须持久化并激活门禁 | Coordinator + fake Repository/Storage | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.restore-blocks-offline-old-version` | 冷启动读取记录后，本地版本低于 requiredVersion 即恢复门禁；该恢复流程不依赖网络请求 | Coordinator + mock SharedPreferences/PackageInfo | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.restore-clears-after-target-version-installed` | 本地安装版本达到 requiredVersion 后删除持久化记录并不显示门禁；版本仍低于目标时不得清除 | Coordinator + mock SharedPreferences/PackageInfo | ✅ | 同上 |
| `profile.required-update.record-is-sticky-across-server-false` | 已持久化的强制策略不因后续 `forceUpdate=false` 或网络失败解除；仅安装到 requiredVersion 后可清除 | Coordinator + fake Repository/Storage | ✅ | 同上 |
| `profile.required-update.explicit-revoke-requires-version-match` | 仅当 `revokeRequiredUpdate=true`、`revokedRequiredVersion` 精确匹配本地 requiredVersion，且本次响应不再构成强更时解除门禁；普通 `forceUpdate=false`、缺失/非法撤销字段及目标不匹配均不得解锁。若响应仍 `forceUpdate=true` 或本地低于 `minSupportedVersion`，新/现行门禁必须优先保留 | Repository + Policy + Coordinator + fake Storage | ✅ | `test/features/profile/data/profile_repository_test.dart`；`test/features/profile/application/required_update_policy_test.dart`；`test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.force-update-gate.blocks-system-back-and-taps` | 门禁不含“稍后再说”，系统返回和下层点击均不能关闭或触达业务页面 | Widget | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.uses-home-background-and-theme-colors` | 门禁使用主页背景图、半透明内容卡与应用主题色，避免强更状态退化为默认 Material 外观 | Widget | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.renders-version-changelog-and-platform-action` | 展示目标版本和可选更新说明；门禁将持久化记录中的版本、APK/App Store 链接交给更新启动器，启动器再按 Android/iOS 分发 | Widget + platform/download launcher fake | ✅ | `test/features/profile/presentation/force_update_gate_test.dart`；`test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.force-update-gate.shows-download-progress-and-disables-duplicate-start` | 下载状态流的中间进度、未知进度均有可访问文本；下载中禁用重复开始，门禁重建后展示最近下载状态 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.shows-installing-feedback` | 下载完成并拉起安装器期间展示“安装中”状态，不误显示为可重新下载或已完成 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.download-failure-retries` | 下载服务发布失败状态时显示稳定错误与“重试更新”；重试仅针对当前记录的 URL/版本 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.install-permission-guides-settings` | Android 未授予未知来源安装权限时显示“前往设置”；从设置返回后可重新尝试安装，拒绝权限不解除门禁 | Widget + fake permission/downloader | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.resume-after-installer-or-store` | Android 从安装器返回且未完成时下载服务转换为可重试状态；应用恢复时根部同时刷新强制策略。iOS App Store 的真实跳转/回调仍需真机验证 | Download service + App lifecycle + Widget | 🟡 | `test/features/profile/application/app_update_download_service_test.dart`；真机回归清单 |
| `profile.app-update-download.cache-reuses-only-matching-apk` | APK 缓存仅在 URL、版本、文件名匹配且未超过 7 天（含 TTL 临界值）时复用；过期或 manifest 不匹配时不得复用 | Download service + temporary filesystem | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |
| `profile.app-update-download.cache-cleanup-is-scoped-and-resilient` | 清理过期/已安装旧 APK 与损坏 manifest，但保留较新、无关和活动下载文件；单个文件删除失败及旧 support-directory 缓存均不影响其余清理 | Download service + temporary filesystem | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |

说明：服务端最低版本错误码拦截（方案 B/C）尚未实施，不在本节标记为客户端已覆盖。真机验证另需覆盖 Android 未知来源安装权限、真实 APK 下载/安装器取消及 iOS App Store 跳转；这些不替代上述可重复运行的 Flutter 测试。



## 三、账号业务测试

### 3.1 认证与权限

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `auth.login.code-request.sends-payload` | 请求验证码时向 fake API 发送正确手机号和请求参数 | Repository + fake API | ✅ | `test/features/auth/data/auth_repository_test.dart` |
| `auth.login.repository.persists-token-and-user-id` | 验证码登录成功后持久化 token 与用户 ID，并返回服务端用户信息 | Repository + fake API/Storage | ✅ | 同上 |
| `auth.register.success.requires-token-and-id` | 注册成功时持久化 token 与用户 ID | Repository + fake API/Storage | ✅ | 同上 |
| `auth.register.rejects-a-response-without-token-or-user-id` | 注册响应缺少 token 或用户 ID 时拒绝建立成功登录态 | Repository + fake API/Storage | ✅ | 同上 |
| `auth.current-user.401-does-not-clear-global-credentials` | 获取当前用户遇到 401 时，仓储不直接改写全局凭证；全局强退由网络鉴权拦截器统一处理 | Repository + fake API/Storage | ✅ | 同上 |
| `auth.current-user.falls-back-to-minimal-local-user` | 获取当前用户的其他读取失败时回退最小本地用户 | Repository + fake API/Storage | ✅ | 同上 |
| `auth.identity-verification.repository.maps-statuses` | 成年、未成年、身份信息不匹配、重复认证等服务端业务码映射正确 | Repository + fake API | ✅ | 同上 |
| `auth.logout.repository.failure-does-not-mutate-local-token` | 后端退出接口失败时，仓储不直接改写本地凭证；认证状态层负责最终会话清理 | Repository + fake API/Storage | ✅ | 同上 |
| `auth.logout.repository-uses-captured-credentials` | logout 请求将调用时捕获的 `userId` 写入 query，并携带同一份捕获的 `satoken` / Cookie | Repository + fake HTTP | ✅ | 同上 |
| `auth.logout.interceptor-does-not-overwrite-captured-credentials` | Auth interceptor 不得用当前全局凭证覆盖 logout 调用时捕获的 token、Cookie 或 query userId | Repository + fake HTTP/Storage | ✅ | 同上 |
| `auth.login.provider-updates-session` | 登录成功后认证状态更新为用户信息，并切换对应用户存储 | Provider + fake Repository/Storage | ✅ | `test/features/auth/application/auth_state_test.dart` |
| `auth.logout.success.clears-session` | 退出成功后清理认证状态、用户存储与依赖用户的数据入口 | Provider/Storage | ✅ | 同上 |
| `auth.refresh-preserves-verified-state` | 本地已实名但服务端短暂返回未实名时，刷新不能回退已认证状态 | Provider + fake Repository | ✅ | 同上 |
| `auth.identity-verification.provider-updates-state` | 实名认证结果为成年、未成年时，认证侧用户实名状态按约定更新 | Provider + fake Repository | ✅ | 同上 |
| `auth.logout.provider.failure-clears-user-data` | 退出流程即使服务端调用失败，仍清理用户存储、依赖用户数据入口与认证状态 | Provider + fake Repository/Storage | ✅ | 同上 |
| `auth.force-logout.clears-state-and-user-data` | 强制退出时清理播放器、用户存储与本地认证状态 | Provider + fake Storage | ✅ | 同上 |
| `auth.verification-guard.gates-entry` | 未登录时拦截；本地已实名或刷新后已实名时直接放行 | Service/Widget + fake Notifier | ✅ | `test/features/auth/application/verification_guard_test.dart` |
| `auth.verification-guard.force-remote-check-refreshes-cache` | 高风险入口即使本地缓存已实名也必须刷新服务端认证结果；服务端返回未认证时不可按缓存放行 | Service/Widget + fake Notifier | ✅ | 同上 |
| `injects-token` | 请求自动携带 `satoken` 与 Cookie token | Network + fake Dio/Storage | ✅ | `test/core/network/auth_interceptor_test.dart` |
| `force-logout-on-401.triggers-once-and-clears-token` | 会话失效业务码只触发一次强制退出并清除 token | Network + fake Dio/Storage | ✅ | 同上 |
| `skips-auth-paths` | 登录等认证接口不触发强制退出；用户信息检查接口仍可触发 | Network + fake Dio/Storage | ✅ | 同上 |
| `auth.login.invalid-phone.rejects` | 非法手机号、空值或未同意协议时不能请求验证码/登录，并展示对应校验状态 | Domain/Widget | ✅ | `test/features/auth/presentation/login_form_test.dart` |
| `auth.password-login.success-and-errors` | 密码登录提交手机号和密码正确；成功更新认证态，密码错误展示错误提示 | Widget + fake Auth Notifier | ✅ | `test/features/auth/presentation/password_login_screen_test.dart` |
| `auth.register.validation.rejects-invalid-input` | 注册页手机号或协议不满足条件时不请求验证码，并展示对应校验提示 | Widget | ✅ | `test/features/auth/presentation/register_form_test.dart` |
| `auth.verification-code.resend-and-countdown` | 验证码倒计时期间不可重复发送；倒计时结束后恢复可发送并重新开始倒计时 | Widget + fake Repository | ✅ | `test/features/auth/presentation/verification_code_screen_test.dart` |
| `auth.verification-code.flow-routes` | 注册验证码输入完成后将验证码返回上一级流程 | Widget/Router + fake Repository | ✅ | 同上 |
| `auth.forgot-password.resets-and-routes` | 忘记密码页发送验证码并进入重置流程；重置请求携带手机号、验证码和 trim 后的新密码；成功确认后跳转密码登录 | Widget/Router + fake API | ✅ | 同上 |
| `permission.catalog.maps-feature-access` | 后端权限码被正确转换为各功能是否可用的权限目录 | Domain/Repository | ✅ | `test/features/permission/data/permission_repository_test.dart` |
| `permission.repository.error-and-malformed-data` | 权限接口异常、非 200、空列表、畸形项与重复权限码时，权限结果保持可预期且安全拒绝 | Repository + fake API | ✅ | 同上 |
| `posts-voucher-code-and-optional-device-serial-number` | 激活请求携带兑换码和可选设备序列号 | Repository + fake API | ✅ | 同上 |
| `omits-empty-device-serial-number` | 激活请求忽略空设备序列号 | Repository + fake API | ✅ | 同上 |
| `throws-server-message-when-redemption-is-rejected` | 激活被拒绝时透传服务端错误消息 | Repository + fake API | ✅ | 同上 |
| `permission.activation-and-bind-device.contract` | 设备绑定请求体正确，且兼容 `code=0` 成功响应 | Repository + fake API | ✅ | 同上 |


### 3.2 修改账号

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `maps-profile-fields-and-masks-phone` | 映射服务端用户信息、手机号脱敏和实名认证状态 | Repository + fake API | ✅ | `test/features/profile/data/profile_repository_test.dart` |
| `falls-back-to-cached-user-id-and-local-avatar-on-read-failure` | 读取失败时回退缓存用户 ID 与本地头像 | Repository + fake API/临时目录 | ✅ | 同上 |
| `trims-nickname-before-sending-update-request` | 修改昵称请求使用 trim 后的昵称 | Repository + fake API | ✅ | 同上 |
| `copies-avatar-and-removes-previous-local-avatar` | 有效头像复制到当前用户目录并清理旧头像 | Repository + 临时目录 | ✅ | 同上 |
| `account.password.original.repository-sends-payload-and-accepts-401` | 原密码修改请求 payload 正确；后端在成功后返回 401 时按成功处理 | Repository + fake API | ✅ | 同上 |
| `account.password.code.repository-sends-trimmed-payload` | 验证码修改请求使用 trim 后的手机号、验证码和新密码 | Repository + fake API | ✅ | 同上 |
| `account.deactivate.repository-sends-session-and-code` | 请求注销验证码并确认注销时，请求顺序和验证码 payload 正确 | Repository + fake API | ✅ | 同上 |
| `account.profile.notifier.nickname-updates-profile-and-auth-state` | 修改昵称成功后同步资料和认证态 | Provider + fake Repository | ✅ | `test/features/profile/application/profile_notifier_test.dart` |
| `account.profile.notifier.nickname-restores-previous-value-on-failure` | Repository 失败后昵称回滚为原值 | Provider + fake Repository | ✅ | 同上 |
| `account.profile-edit.prefills-nickname-and-opens-avatar-choices` | 编辑资料页预填昵称；头像入口展示相册、相机和取消操作 | Widget | ✅ | `test/features/profile/presentation/profile_edit_screen_test.dart` |
| `account.profile-edit.trims-nickname-before-saving` | 保存时昵称 trim 后提交 | Widget + fake Repository | ✅ | 同上 |
| `account.password.routes-to-change-methods` | 原密码、验证码修改入口和返回栈正确 | Widget/Router | ✅ | `test/features/profile/presentation/change_password_screen_test.dart` |
| `account.password.original.validation-rejects-mismatch` | 原密码修改页两次密码不一致时不发起请求 | Widget | ✅ | 同上 |
| `account.password.code.screen-sends-and-submits` | 验证码修改页发送验证码，并提交正确手机号、验证码及新密码 | Widget + fake Repository | ✅ | `test/features/profile/presentation/change_password_code_screen_test.dart` |
| `account.password.code.validation-rejects-mismatch` | 验证码修改页两次密码不一致时不发起请求 | Widget | ✅ | 同上 |
| `account.deactivate.screen-requests-code-and-confirms` | 页面请求验证码返回 session；直接注销确认后携带验证码并执行本地退出 | Widget + fake Repository | ✅ | `test/features/profile/presentation/deactivate_account_screen_test.dart` |
| `account.deactivate.export-choice.cancel-keeps-account` | 注销前展示直接注销与一键导出选择；取消确认不触发注销 | Widget | ✅ | 同上 |
| `account.logout.cancellation-does-not-log-out` | 退出登录确认框取消时不调用 logout，并保留当前页 | Widget/Router + fake Auth Notifier | ✅ | `test/features/profile/presentation/account_security_screen_test.dart` |
| `account.logout.confirmation-logs-out-and-routes-to-login` | 退出登录确认后调用 notifier 并跳转登录页 | Widget/Router + fake Auth Notifier | ✅ | 同上 |

---


## 四、主页、消息、设备与个人中心

### 4.1 个人中心

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `profile.account-security.renders-basic-account-entries` | 账号与安全页展示已脱敏手机号、修改密码、退出登录、注销账号入口，且不展示原始手机号 | Widget | ✅ | `test/features/profile/presentation/account_basic_navigation_test.dart` |
| `profile.account-security.routes-to-password-and-deactivate-entries` | 修改密码和注销账号入口进入正确路由，返回后仍回到账号与安全页 | Widget + Router | ✅ | 同上 |
| `profile.root.routes-to-account-security` | 个人中心可进入账号与安全，返回后仍展示个人中心入口 | Widget + Router | ✅ | 同上 |
| `profile.edit.seeds-nickname-and-shows-avatar-entry` | 编辑资料页预填昵称并展示头像编辑入口 | Widget | ✅ | 同上 |
| `profile.dark-mode.switch-updates-semantic-state-and-persists` | 初始亮色语义状态正确；点击开关后切换为暗色、写入外观存储，并更新无障碍语义状态 | Widget + fake Storage | ✅ | `test/features/profile/presentation/profile_dark_mode_test.dart` |
| `rejects-an-empty-library` | 空媒体库导出时抛出错误 | Service + fake Repository/Platform | ✅ | `test/features/resonance/application/export_service_test.dart` |
| `stops-before-packing-when-cancelled-during-entry-collection` | 收集媒体期间取消导出，不生成 ZIP | Service + fake Repository/Platform | ✅ | 同上 |
| `packages-media-and-companion-files-with-sanitized-names` | 导出 ZIP 包含媒体、封面、字幕和台本，文件名安全且进度完整 | Service + fake Repository/Platform | ✅ | 同上 |
| `posts-voucher-code-and-optional-device-serial-number` | 激活请求携带兑换码和可选设备序列号 | Repository + fake API | ✅ | `test/features/permission/data/permission_repository_test.dart` |
| `omits-empty-device-serial-number` | 激活请求忽略空设备序列号 | Repository + fake API | ✅ | 同上 |
| `throws-server-message-when-redemption-is-rejected` | 激活被拒绝时抛出服务端错误消息 | Repository + fake API | ✅ | 同上 |
| `profile.device-activation.blank-code-disables-confirm-and-clear` | 空激活码时确认操作禁用 | Widget + fake Repository | ✅ | `test/features/profile/presentation/device_activation_dialog_test.dart` |
| `profile.device-activation.submits-a-trimmed-code-and-shows-success` | 输入激活码后 trim 提交，并展示成功结果 | Widget + fake Repository | ✅ | 同上 |
| `profile.device-activation.shows-failure-result-when-activation-fails` | 激活失败时展示失败结果 | Widget + fake Repository | ✅ | 同上 |
| `rejects-blank-feedback-without-request` | 空反馈不发起请求 | Repository + fake API | ✅ | `test/features/profile/data/profile_repository_test.dart` |
| `submits-trimmed-feedback-with-device-and-app-metadata` | 提交内容 trim，且请求包含设备与 App 元信息 | Repository + fake API | ✅ | 同上 |
| `uses-installed-version-and-recognizes-newer-semantic-version` | 检查更新请求携带当前版本和平台；识别更高的语义化版本 | Repository + fake API | ✅ | 同上 |
| `does-not-treat-an-older-or-equal-version-as-an-update` | 当前或更低版本不被识别为可更新版本 | Repository + fake API | ✅ | 同上 |
| `maps-a-non-success-response-to-server-failure` | 非成功响应映射为服务端检查更新失败 | Repository + fake API | ✅ | 同上 |
| `profile.feedback.blank-content-keeps-submit-disabled` | 反馈页空内容时提交操作保持不可用 | Widget | ✅ | `test/features/profile/presentation/feedback_screen_test.dart` |
| `profile.feedback.submits-trimmed-content-and-returns` | 反馈页提交 trim 后内容，成功后返回 | Widget + fake Repository | ✅ | 同上 |
| `profile.feedback.failure-restores-submit-action` | 反馈提交失败后显示提示并恢复提交操作 | Widget + fake Repository | ✅ | 同上 |
| `profile.legal.user-agreement.prefers-remote-content` | 用户协议优先展示远端非空内容 | Widget + Provider override | ✅ | `test/features/profile/presentation/profile_support_screens_test.dart` |
| `profile.legal.user-agreement.falls-back-on-blank` | 用户协议远端内容为空时回退本地文本 | Widget + Provider override | ✅ | 同上 |
| `profile.legal.privacy-policy.falls-back-on-error` | 隐私政策远端请求异常时回退本地文本 | Widget + Provider override | ✅ | 同上 |
| `profile.contact.small-viewport-does-not-overflow` | 小视口下联系方式页面可滚动且无布局溢出 | Widget | ✅ | 同上 |
| `profile.contact.fallback-renders-channels` | 联系方式远端配置异常时仍显示小红书、企业微信及内置二维码回退入口 | Widget | ✅ | 同上 |
| `profile.app-info.uses-remote-values` | App 信息页展示远端版权、ICP 和安装版本 | Widget + Provider override | ✅ | 同上 |
| `profile.app-info.falls-back-to-bundled-values` | App 信息远端值缺失时回退内置版权及备案号 | Widget + Provider override | ✅ | 同上 |
| `profile.app-update-dialog.shows-latest-version-and-changelog` | 更新确认框展示最新版本、变更说明和操作按钮 | Widget | ✅ | `test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.app-update-dialog.uses-default-message-without-changelog` | 更新确认框在无变更说明时展示默认文案 | Widget | ✅ | 同上 |


### 4.2 其他

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `home.message-count.reflects-unread` | 首页未读角标与消息仓库的未读数量同步更新 | Provider/Widget | ✅ | `test/features/home/home_state_test.dart` |
| `home.menu.renders-two-top-level-entries` | 首页仅暴露“设备控制”和“体感探索”两个一级入口的稳定语义锚点；旧三入口文案不再出现 | Widget + Provider override | ✅ | `test/features/home/presentation/home_navigation_test.dart` |
| `home.controller.opens-controller` | 点击“设备控制”后进入控制器路由目标 | Widget + Router + Provider override | ✅ | 同上 |
| `home.exploration.opens-exploration` | 点击“体感探索”后进入体感探索二级页 | Widget + Router + Provider override | ✅ | 同上 |
| `exploration.menu.renders-two-child-entries` | 体感探索页展示“沉浸播放”和“联动音声功能演示”两个二级入口的稳定语义锚点 | Widget | ✅ | 同上 |
| `exploration.resonance.opens-resonance` | 点击“沉浸播放”后进入共鸣路由目标 | Widget + Router | ✅ | 同上 |
| `exploration.linked-audio-demo.opens-story` | 实名认证和设备历史均通过时，点击“联动音声功能演示”后进入剧情路由目标 | Widget + Router + fake Auth/Provider | ✅ | 同上 |
| `message.list.empty-renders-empty-state` | 消息为空时展示空态，非空时不误展示空态 | Widget | ✅ | `test/features/message/message_list_test.dart` |
| `message.mark-read.persists` | 单条消息标记已读后数据库记录和未读计数同步改变 | Repository + 内存 Drift | ✅ | `test/features/message/message_repository_test.dart` |
| `message.mark-all.clears-unread-count` | 全部已读后所有行状态更新且未读计数归零，消息不被删除 | Repository + 内存 Drift | ✅ | 同上 |
| `message.detail.internal-app-bar-keeps-background-fullscreen` | 消息详情背景从屏幕顶部铺满；页面内部 `OmaoAppBar` 位于正文上方，消息滚动区域紧贴其下方，不因重复 top padding 整体下移或溢出 | Widget | ✅ | `test/features/message/presentation/message_detail_screen_test.dart` |
| `message.detail.back-and-title-keep-semantics` | 消息详情页迁移内部顶部栏后仍暴露 `message.detail.title` 和默认返回语义，正文滚动区域仍暴露 `message.detail.scroll` | Widget/Semantics | ✅ | 同上 |
| `shared.top-banner-toast.replaces-active-banner` | 连续显示“旧提示”和“新提示”时，旧横幅立即消失，仅保留新横幅；随后消耗退场 timer，避免 widget 测试残留异步任务 | Widget | ✅ | `test/shared/widgets/top_banner_toast_test.dart` |
| `loads-light-for-missing-or-invalid-stored-value` | 外观存储缺失或无效值时读取亮色模式 | Storage | ✅ | `test/core/theme/appearance/app_appearance_test.dart` |
| `saves-and-loads-dark-mode` | 外观存储可写入并读回暗色模式 | Storage | ✅ | 同上 |
| `hydrates-the-stored-mode-after-first-frame` | Provider 在首帧后恢复已保存的外观模式 | Provider/Storage | ✅ | 同上 |
| `sets-and-persists-a-new-mode-only-on-change` | 修改外观模式后写入存储；重复设置同一模式不重复写入 | Provider/Storage | ✅ | 同上 |

---

## 五、控制器

### 5.1 控制器基础逻辑测试

自定义波形基线使用固定 JSON fixture；官方内置预设的完整输出基线已集中登记于“2.3.2.1 数据库 - 官方预设波形”。真实扫描、连接、GATT 发现和电机物理输出仍不纳入普通自动化测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform.json.round-trips-storage-fields` | 包含时长、发送间隔、延迟和 7 个关键帧的自定义波形 JSON 往返后与原对象相等，字段值和关键帧数量不变 | Golden/Domain | ✅ | `test/features/controller/waveform_golden_test.dart` |
| `controller.waveform.strength.normalizes-designed-boundaries` | 固定断言设计值 0/1/2/3/7/8/14/15/16/33/66/100 的归一化结果保持兼容 | Golden/Domain | ✅ | 同上 |
| `controller.waveform.strength.applies-modes-and-rounds` | 固定断言波形值 8/15/16/33/66/100 在 33%、66%、100% 三档强度下的输出与取整结果保持兼容 | Golden/Domain | ✅ | 同上 |
| `controller.waveform.custom.mapping-preserves-input` | 编辑器中的名称、频道及首个滑块值保存后映射为自定义 Waveform；波形值按既定阈值归一化 | Widget + 内存 Drift | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.favorite-slot.select-updates-player` | 控制器分别选择震动、摇摆波形并设置对应强度后，状态与播放器均持有同一 Waveform | Provider/Service | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.favorite-slot.select-swing-updates-player` | 控制器分别选择震动、摇摆波形并设置对应强度后，状态与播放器均持有同一 Waveform | Provider/Service | ✅ | 同上 |
| `controller.connection.disconnected-resets-intensity` | fake BLE 断开时两个强度归零、播放器停止且不再保留预设信号源 | Provider + fake BLE | ✅ | 同上 |
| `controller.connection.initial-ready-keeps-output-off` | 刚连接且用户尚未操作时，可保留两个频道的默认常用波形选中，但摇摆、震动强度均为 0，预设播放器不得启动 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.custom.output-matches-baseline` | 数据库读回 fixture 中的自定义波形后，连续 1 个周期及回绕首包的 `逻辑时间:payload` 与 fixture 一致 | 输出契约 | ✅ | `test/features/controller/application/custom_waveform_output_test.dart` |
| `controller.waveform.custom.delete-cleans-slots` | 删除自定义波形后，数据库中的波形、关键帧及关联常用槽位均不再保留 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |


### 5.2 业务场景-常用配置

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot.save-persists` | 设置后再移出槽位时，保留槽位的页码、序号和波形 id 正确持久化并重新编号 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.favorite-slot.remove-compacts-page-and-keeps-other-channel` | 移除某频道页内的中间槽位后，后续槽位前移压缩；另一频道的槽位完全不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.reorder-persists-page-order` | Repository 页内重排后，波形 id 与位置顺序可完整持久化读回 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-custom-response-persists-slots-and-waveform` | 无本地同名项的有效远端自定义配置，写入自定义波形、关键帧和常用槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-existing-custom-keeps-local-content` | 远端自定义项与本地同名时复用本地行，不以远端关键帧覆盖本地内容 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-invalid-response-keeps-local-config` | 业务失败或结构无效的远程响应返回失败且不得改写原有本地波形、槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-empty-response-is-rejected-with-local-config-kept` | 远端返回空频道响应时必须判为失败；不得创建空名称 marker 或清空本地槽位。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-codec-rejects-empty-channel-response` | 协议解码层拒绝没有任何非空槽位的远端频道响应，阻止其进入远端应用事务。 | Codec / Domain | ✅ | `test/features/controller/data/controller_waveform_config_codec_test.dart` |
| `controller.config.remote-codec-rejects-overlong-channel-response` | 远端频道槽位数超过 12 时，协议解码层整体拒绝；不得静默截断第 13 项及之后的数据。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-explicit-twelve-empty-slots` | 协议解码层拒绝显式提供完整 12 个空槽位的远端频道响应，语义与空数组相同。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-mixed-waveform-keys` | 同一远端频道的非空槽位部分携带 `waveformKey`、部分缺失时，协议解码层整体拒绝，不进入名称兼容或写库流程。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-invalid-timestamp` | `createdAt` 或 `updatedAt` 存在但不能解析为时间时，协议解码层整体拒绝该频道响应。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-invalid-kind` | 非空远端槽位的 `kind` 既不是 `official` 也不是 `custom` 时，协议解码层整体拒绝该频道响应。 | Codec / Domain | ✅ | 同上 |
| `controller.catalog-init.blank-custom-row-does-not-block-default-slots` | 已处于 v15 的历史库若仍残留空名称 custom 行、但频道没有槽位，初始化必须忽略该行并补齐该频道默认槽位。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.catalog-init.default-slots-are-isolated-per-channel` | 摇摆已有槽位、震动无槽位时，只初始化震动默认槽位；摇摆的槽位、顺序与引用不得重写，反向情形同理。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-explicit-twelve-empty-slots-is-rejected` | 远端显式返回完整 12 个空槽位时，与空数组同样判为无效；本地波形、槽位和待处理状态保持不变。 | Codec + Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_waveform_config_codec_test.dart`、`test/features/controller/data/controller_repository_test.dart` |
| `controller.config.use-cloud.empty-channel-shows-sync-failure` | 用户在更新弹窗选择“使用自定义记录”后，若重新拉取到整频道全空响应，必须保留本地配置、记录失败，并展示现有“配置同步失败”提示。 | Widget + fake API + 内存 Drift | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.favorite-slot.save-persists-config-changes.swing` | 摇摆与震动配置页保存后，新增槽位的波形、页码与位置和草稿修改一致 | Widget + 内存 Drift + fake API | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.save-persists-config-changes.vibration` | 摇摆与震动配置页保存后，新增槽位的波形、页码与位置和草稿修改一致 | Widget + 内存 Drift + fake API | ✅ | 同上 |
| `controller.favorite-slot.replace-channels.rolls-back-on-second-channel-failure` | 双频道替换事务中，若震动频道写入失败，已开始替换的摇摆频道也必须回滚；两个频道原槽位均保持完整，不能留下半保存状态。 | Repository + 内存 Drift + SQLite failure trigger | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.favorite-slot.save-both-channels.enqueues-and-uploads-each-latest-snapshot` | 双标签页保存成功后，摇摆、震动都必须各自产生最新 revision/outbox，并分别向对应保存接口发送包含该频道最新槽位的 payload；任一 POST 失败仅保留该频道的 outbox。 | Widget + recording fake API + 内存 Drift | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.cancel-keeps-original-config.swing` | 摇摆与震动配置页取消后，数据库槽位保持修改前的波形、页码与位置 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-original-config.vibration` | 摇摆与震动配置页取消后，数据库槽位保持修改前的波形、页码与位置 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.swing` | 摇摆与震动配置页取消时只丢弃槽位草稿，不回滚其中完成的自定义波形新建或编辑 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.vibration` | 摇摆与震动配置页取消时只丢弃槽位草稿，不回滚其中完成的自定义波形新建或编辑 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-remove-from-favorites.swing` | 摇摆与震动中正在播放的自定义波形不可从常用槽位移除；提示错误后保存，持久化槽位保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-remove-from-favorites.vibration` | 摇摆与震动中正在播放的自定义波形不可从常用槽位移除；提示错误后保存，持久化槽位保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.other-waveform-does-not-lock-removal.swing` | 摇摆与震动中仅当前播放的波形被锁定；同频道其他常用波形仍可正常移除并保存 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.other-waveform-does-not-lock-removal.vibration` | 摇摆与震动中仅当前播放的波形被锁定；同频道其他常用波形仍可正常移除并保存 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-open-editor.swing` | 摇摆与震动中正在播放的自定义波形不可进入编辑页，并显示需先停止的错误提示 | Widget | ✅ | 同上 |
| `controller.waveform.playing.cannot-open-editor.vibration` | 摇摆与震动中正在播放的自定义波形不可进入编辑页，并显示需先停止的错误提示 | Widget | ✅ | 同上 |
| `controller.waveform.custom.displays-as-custom` | 自定义波形在震动频道的“自定义预设”区域展示；非内置波形不会混入官方预设 | Widget | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.waveform.catalog.separates-official-and-custom` | 官方波形只显示在官方区，自定义波形只显示在自定义区；分类不依赖本地预设名称白名单 | Widget | ✅ | `test/features/controller/presentation/controller_waveform_catalog_test.dart` |
| `controller.waveform.catalog.respects-channel` | 切换摇摆/震动频道后，只显示当前频道的候选波形 | Widget | ✅ | 同上 |
| `controller.waveform.official.edit-is-unavailable` | 官方波形没有可用编辑入口 | Widget | ✅ | 同上 |
| `controller.waveform.official.delete-is-unavailable` | 官方预设没有删除入口 | Widget | ✅ | 同上 |
| `controller.waveform.configured.cannot-add-again` | 已加入常用的官方和自定义波形均不可再次添加 | Widget | ✅ | 同上 |
| `controller.waveform.cannot-add.styles-all-presets-gray` | 已加入常用时，官方和自定义候选的文字与边框均为禁用灰色 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-page-full.disables-candidate-gray` | 当前常用页 4 格满时，未加入的官方候选不可添加，且文字与边框为禁用灰态 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-channel-full.disables-candidate-gray` | 当前频道 12 格满时，未加入的官方候选不可添加，且文字与边框为禁用灰态 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-page-switch.refreshes-candidate` | 从满页切换到有空位页后，官方候选立即恢复可添加状态 | Widget | ✅ | 同上 |
| `controller.waveform.custom.edit-is-available` | 自定义波形始终有可用编辑入口，并可触发编辑行为；已加入常用的场景由下一条用例覆盖 | Widget | ✅ | `test/features/controller/presentation/controller_waveform_catalog_test.dart` |
| `controller.waveform.custom.configured.edit-remains-active` | 已加入常用的自定义波形不可再次添加，但编辑入口仍可点击并保持正常编辑图标 | Widget | ✅ | 同上 |
| `controller.waveform.config-page-full.disables-candidates` | 当前常用页 4 格满时，未加入的自定义候选不可添加 | Widget | ✅ | 同上 |
| `controller.waveform.config-channel-full.disables-candidates` | 当前频道 12 格满时，未加入的自定义候选不可添加 | Widget | ✅ | 同上 |
| `controller.waveform.config-page-switch.refreshes-candidates` | 从满页切换到有空位的页后，自定义候选立即恢复可添加状态 | Widget | ✅ | 同上 |
| `controller.config.remote-partial-failure-falls-back-per-channel` | 摇摆同步成功而震动请求失败时，成功频道保留远端配置，失败频道仍独立回填本地配置 | Provider + fake API + 内存 Drift | ✅ | `test/features/controller/application/controller_waveform_sync_test.dart` |

#### 备注：远程常用配置同步

- 上传官方项携带 officialKey。
- 拉取官方项按 officialKey 引用本地官方波形，不覆盖官方内容。
- 旧后端未带 key 时，按本地同名波形兼容，且本地内容优先。
- 同名自定义波形不被远端关键帧覆盖；本地不存在才新建远端自定义项。
- 同一份配置混合官方与自定义项。
- 未知 key、频道不符、部分可解析部分不可解析时，整份配置不发生部分写入。
- 有效/无效/空配置、双频道网络失败兜底均已测。

### 5.3 业务场景-编辑波形

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform.custom.save-persists` | 自定义波形保存后名称、频道、时长、`kind=custom`、`isBuiltIn=false` 及归一化后的关键帧可从数据库完整读回 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.name-duplicate.rejects` | Repository 层拒绝同频道同名称的新建波形，不能只依赖编辑页的临时 UI 校验 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.startup-deduplicates-and-enforces-name-index` | 历史同频道同名自定义波形保留更新时间最新的一条，重复项槽位合并至保留项并删除其关键帧/主记录；随后数据库部分唯一索引拒绝新的重复自定义，但允许同名官方 | Repository + 真实 SQLite | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.update-missing-id.rejects` | 编辑不存在的非零 id 必须失败，不能返回传入 id 作为成功结果 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.save-failure.rolls-back` | 主记录更新或关键帧替换任一步失败时，原波形和原关键帧完整保留 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.waveform.custom.save-success.completes-before-return` | `saveWaveform` 成功返回时，主记录和全部关键帧已可立即从数据库读回 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.update-replaces-keyframes` | 编辑已有波形时保留原 id、替换旧关键帧且不产生重复记录 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.update-preserves-waveform-key` | 自定义波形改名、替换关键帧后，数据库 `id` 和 `waveform_key` 均保持不变；不能因普通编辑生成新的跨端身份。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.slot-move-preserves-waveform-key` | 自定义波形被移动、重排或替换到另一常用槽位后，槽位引用变化但被引用波形的 `waveform_key` 不得改变。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-recreate-same-name-generates-new-key` | 删除 custom 后重新新建同频道同规范化名称时，允许新建，但新行的 `waveform_key` 必须不同于已删除行。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.empty-name-does-not-save` | 编辑页名称仅为空白字符时，点击保存不得写入数据库且留在当前页面 | Widget + 内存 Drift | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.waveform.custom.edit-restores-four-pages-and-preserves-timeline` | 编辑已有 32 秒波形时，四页关键帧均正确恢复；不修改直接保存后时长和完整时间轴保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.duplicate-name-save-shows-feedback-and-does-not-save` | 保存同频道重复名称时，显示错误提示、不写入且留在当前页 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.edit-save-is-blocked.swing` | 摇摆与震动中正在播放的既有自定义波形，即使已处于编辑页，点击保存也不得覆盖数据库内容并提示先停止 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.edit-save-is-blocked.vibration` | 摇摆与震动中正在播放的既有自定义波形，即使已处于编辑页，点击保存也不得覆盖数据库内容并提示先停止 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.editor.boundary-pages.disable-navigation` | 第 1 页上一段、第 4 页下一段均不可操作，并使用禁用箭头视觉；点击后仍停留原页 | Widget | ✅ | 同上 |
| `controller.waveform.editor.next-requires-current-page-enabled` | 仅当前页已启用时可进入下一页；未启用时下一段箭头禁用且保持当前页 | Widget | ✅ | 同上 |
| `controller.waveform.editor.disable-follows-page-enabled-state` | 仅已启用页的停用按钮可用且为有效视觉；停用后恢复禁用视觉 | Widget | ✅ | 同上 |
| `controller.waveform.editor.disabled-page-values-are-not-saved` | 已停用页已有的波形值不会写入时长或关键帧 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.editor.disabled-page-disables-reset` | 已停用页的重置按钮应禁用、置灰且点击不得改变其已有值 | Widget | ✅ | 同上 |
| `controller.waveform.editor.reset-clears-current-page-values` | 重置将当前页全部 8 个波形值归零 | Widget | ✅ | 同上 |
| `controller.waveform.editor.reset-does-not-change-other-pages` | 重置只影响当前页，其他页的波形值保持不变 | Widget | ✅ | 同上 |
| `controller.waveform.editor.all-pages-save-32-seconds` | 四页均启用时，保存结果为 32000ms、32 个按秒递增的关键帧 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-cleans-all-persisted-data` | 编辑页确认删除后，波形主记录、关键帧及关联常用槽位均被清理 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-cancel-keeps-persisted-data` | 删除确认框选择取消后，波形、关键帧和关联常用槽位均保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.output-matches-baseline` | 编辑器实际保存的自定义波形可读回，且进入播放器后首个实际 BLE payload 保持预期；展示分类由相邻 Widget 合同覆盖 | Feature 流程 | ✅ | 同上 |
| `controller.screen.settings-entry-opens-matching-channel` | 从控制页分别点击摇摆/震动设置入口后，路由进入常用配置页，并默认选中对应频道标签 | Widget + Router + Provider | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |


### 5.4 控制器主页

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot.defaults-select-one-waveform-per-channel` | 常用配置加载后，摇摆与震动各自默认选中第一个有效槽位波形；每个频道状态只保留一个当前选中项 | Provider + fake BLE | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.catalog-init.recovers-keyed-channel-mismatch` | `officialKey` 可确认但频道错误的历史官方行必须由目录初始化修复；波形和常用槽位 Provider 返回修复后的正确频道数据，不能进入失败降级态 | Provider + 内存 Drift | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.catalog-init.unexpected-database-error-is-not-downgraded` | SQLite 写入异常不得被误认为历史目录冲突；目录 Provider 必须维持 error，而非读取可能不可靠的旧数据 | Provider + SQLite trigger | ✅ | 同上 |
| `controller.screen.waveform-load-failure.shows-retry` | 波形或常用槽位加载发生未降级的异常时，控制器页保留连接卡并显示可访问的失败提示、重试入口和“重置控制器配置”入口；确认弹窗必须说明自定义波形、关键帧和常用槽位可能被删除且操作不可撤销，取消不得修改数据 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.screen.waveform-load-failure.confirm-reset-executes-and-refreshes-cards` | 用户确认重置后显示不可取消进度态，完成后按结果刷新波形/槽位卡片 | Widget + Provider override + fake API | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.catalog-init.retry-gate-backs-off-per-storage-epoch` | 同一用户存储 epoch 的已知目录冲突在 30 秒退避内不重复重试；epoch 改变或退避到期后允许新尝试 | Domain | ✅ | 同上 |
| `controller.favorite-slot.defaults-select-from-later-pages` | 第 1 页为空、摇摆仅在第 2 页且震动仅在第 3 页有常用波形时，两个频道仍默认选中各自首个有效槽位 | Provider + fake BLE | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.connection.disconnected-resets-intensity` | 连接断开后摇摆与震动强度归零，播放器停止并清除两个频道的输出波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.favorite-slot.empty-clears-selection-and-intensity` | 常用槽位变为空且此前已选中并有强度时，摇摆/震动选中项清空、强度归零并停止播放器 | Provider + fake BLE | ✅ | 同上 |
| `controller.favorite-slot.removing-selected-falls-back-to-next` | 移除当前选中的常用槽位后，自动选中同频道下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.deleting-selected-falls-back-to-next` | 当前选中波形被删除、旧槽位短暂残留时，自动跳过失效引用并回退到下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.moving-selected-out-of-channel-falls-back` | 当前选中波形被移出频道、旧槽位短暂残留时，自动跳过跨频道引用并回退到同频道下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.selected-item-opens-its-page` | 控制器卡片以当前选中波形所在标签页作为初始展示页 | Widget | ✅ | 同上 |
| `controller.swing.disconnected-cannot-change-strength` | 未连接时摇摆强度滑杆语义为不可用，点击不得触发强度变更 | Widget | ✅ | `test/features/controller/presentation/controller_setting_card_test.dart` |
| `controller.vibration.disconnected-cannot-change-strength` | 未连接时震动强度滑杆语义为不可用，点击不得触发强度变更 | Widget | ✅ | 同上 |
| `controller.waveform.empty-slot-cannot-select` | 没有配置波形的常用槽位不可触发选中回调 | Widget | ✅ | 同上 |
| `controller.waveform.no-config-disables-strength` | 页面没有任何配置波形时，传入禁用状态的强度控件为不可用语义，点击不得改变强度 | Widget | ✅ | 同上 |
| `controller.connection.flow-disconnect-stops-output-and-keeps-background-control` | 可推送连接 flow 从已连接切至断开时，控制器页状态和按钮同步更新，两个强度控件禁用、预设强度归零、播放器停止；后台悬浮控制保持开启，并同步未连接状态 | Widget + Provider + fake BLE / 悬浮桥 | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.screen.selected-waveforms-resolve-to-their-slot-pages` | ControllerScreen 根据已选摇摆/震动波形及其常用槽位，分别自动展示第 3 页对应卡片，而非仅由卡片接收页码 | Widget + Provider | ✅ | 同上 |
| `controller.favorite-slot.remove-save-reopen-compacts-page.swing` | 摇摆与震动配置页移除页内中间槽位、保存并重新进入后，剩余槽位位置压缩并持久化，页面可正常读取 | Widget + 内存 Drift + fake API | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.remove-save-reopen-compacts-page.vibration` | 摇摆与震动配置页移除页内中间槽位、保存并重新进入后，剩余槽位位置压缩并持久化，页面可正常读取 | Widget + 内存 Drift + fake API | ✅ | 同上 |

### 5.5 远程常用配置同步

本节仅覆盖常用槽位的远程配置拉取、比较、确认和上传；未被常用槽引用的自定义波形库不在本期远程同步范围。所有 API 用例使用可录制 fake HTTP，断言 method、endpoint 与 payload；持久化用例使用独立内存 Drift 或临时用户存储，不访问真实网络或真实时间。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.config.sync-launcher.waits-for-current-user-storage` | 会话已 active 但 `UserStorageNotifier` 仍为 loading 或属于另一用户时，不构造控制器仓库、不发起拉取；当前用户存储 ready 后才启动一次 | Service + Riverpod harness | ✅ | `test/features/controller/application/waveform_config_sync_launcher_test.dart` |
| `controller.config.sync-launcher.switches-user-after-storage-matches` | A 会话结束后 B 会话已 active 但存储仍属 A 时不启动；存储切为 B 后只为 B 启动一次 | Service + `SessionLifecycle` fake | ✅ | 同上 |
| `controller.config.sync-launcher.retries-outbox-on-network-recovery` | 网络恢复事件仅在当前会话有效且对应用户存储已就绪时触发一次出站队列重试；无会话或存储不匹配时跳过 | Service + `SessionLifecycle` + controllable stream | ✅ | 同上 |
| `controller.config.snapshot.distinguishes-slot-content` | 自定义名称、任一滑杆值、槽位位置、空槽或频道变化均产生不同 hash；缺失值补零与尾部零行裁剪保持稳定 | Domain | ✅ | `test/features/controller/data/controller_waveform_config_snapshot_test.dart` |
| `controller.config.snapshot.ignores-waveform-identity-and-timestamps-in-hash` | 同一通道、槽位、名称和滑杆值仅改变 `waveformKey`、`createdAt` 或 `updatedAt` 时 hash 保持不变；这些本地/服务端元数据不得制造伪差异 | Domain | ✅ | 同上 |
| `controller.config.snapshot.round-trips-canonical-json` | 规范化快照经 canonical JSON 持久化和读回后 hash、通道和全部槽位内容保持不变；waveform key 与创建/更新时间不参与一致性 hash | Domain | ✅ | 同上 |
| `controller.config.check.same-hash-records-success-without-pending` | 远端与本地 hash 相同时，仅更新最近成功检查时间，不留下待确认快照 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.check.different-hash-persists-pending-snapshot` | hash 不同时按通道保存规范化远端快照、hash 与拉取时间，另一通道状态不受影响 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.pending.local-catch-up-clears-stale-snapshot` | 消费待确认快照时若本地已追平同一 hash，自动清除 stale pending；仍不同则保留 | Service + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.cloud-apply.commits-channel-atomically` | 使用云端时，目标通道的自定义波形引用、常用槽位和同步状态在同一事务提交后才可见；事务完成后本地规范化快照 hash 与远端 hash 收敛 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.config.cloud-apply.failure-rolls-back-channel` | 云端应用任一步写入失败时完整回滚；旧槽位、旧同步状态和未引用自定义波形保持不变 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-custom-key-from-another-channel-before-write` | 远端 custom `waveformKey` 若已属于另一频道，应用前明确拒绝；不得依赖 SQLite 写入失败，两个频道的现有波形和槽位均保持不变。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.cloud-apply.rejects-custom-key-with-invalid-namespace-before-write` | 远端 custom `waveformKey` 不以 `custom:` 开头时，应用前明确拒绝；不得创建波形或改写槽位。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-repeated-custom-key-before-write` | 同一频道远端快照中两个 custom 槽位声明同一 `waveformKey`（即使名称不同）时，应用前明确拒绝；不得等待槽位唯一约束失败或留下部分写入。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-repeated-custom-name-before-write` | 同一频道远端快照中两个 custom 槽位使用同一规范化名称（即使 `waveformKey` 不同）时，应用前明确拒绝；不得任意保留其中一条或留下部分写入。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.resolution.records-specific-custom-key-rejection` | 用户选择云端后，如远端 custom key 属于另一频道，协调器保留本地、不应用远端，并把具体拒绝原因写入该频道同步错误状态。 | Coordinator + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.keep-local.does-not-mutate-waveforms` | 用户在整频道冲突弹窗选择保留当前配置时，只生成/上传当前本地快照；波形主记录、关键帧和槽位均不得被远端快照改写。 | Coordinator + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.cloud-apply.keyed-same-name-different-key-replaces-local-custom` | 完整 key 响应中，本地同名 custom 的 key 与远端不同：删除本地行及其旧引用，以远端 key 新建 custom，并使最终槽位引用新 ID。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.cloud-apply.keyed-rename-preserves-referenced-old-key` | 完整 key 响应同时声明“同名新 key”与“旧 key 改名”时，先按 key 保留并改名旧行，再新建新 key；不得因槽位处理顺序删掉仍被远端引用的旧 key。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.keyed-name-swap-is-atomic` | 两个既有 custom key 交换名称时，应用必须在一个事务内临时让出名称并完成交换，不能触发 custom 名称唯一索引的中间态失败。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.keyed-name-swap-rolls-back-on-slot-failure` | 已临时让名并完成 key 身份更新后，如最终槽位替换失败，整个事务必须回滚，两个本地名称均恢复到应用前状态。 | Repository + 内存 Drift + SQLite trigger | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-same-name-custom-overwrites-content` | 无 key 历史响应中，同名 custom 原地保留本地 ID/key，但名称、时长、关键帧更新为远端内容。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-new-custom-generates-local-key` | 无 key 历史响应中无同名 custom 时，新增 custom 必须生成本地 `custom:` key，并由远端槽位引用。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-official-wins-over-same-name-custom` | 无 key 历史响应的名称同时命中本地官方与 custom 时，必须引用官方波形；不得把官方槽位当作 custom 覆盖。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-complete-custom-metadata` | 远端 custom 同时提供 `kind`、`createdAt`、`updatedAt` 时可被兼容解析并正确应用；本地记录的创建/更新时间仍按本地写入语义生成，不能复用远端时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-custom-metadata-all-missing` | 远端 custom 缺失 `kind`、`createdAt`、`updatedAt` 时按历史兼容规则解析为 custom；新建时间使用当前时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-partially-missing-custom-metadata` | 远端 custom 仅缺少部分 `kind` / `createdAt` / `updatedAt` 时，按字段级兼容规则应用；既有行保留本地创建时间，更新操作使用本地写入时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.local-duplicate-custom-auto-deduplicates-before-apply` | 本地同频道存在重复规范化名称 custom 时，云端应用在同一事务内按初始化规则保留最新项、删除旧项，再继续成功应用远端快照。 | Repository + 内存 Drift + SQLite 脏数据 | ✅ | 同上 |
| `controller.config.cloud-apply.protects-local-change-after-dialog-guard` | 弹窗基线后的本地 revision 变化（即使 hash 恰好相同）禁止云端覆盖；最新远端 pending 与本地 outbox 均保留 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.startup.deduplicates-current-session` | 同一 session/generation 的并发启动复用同一组请求，不重复 GET 或写同步状态 | Service + fake API | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.resolution.cloud-refetches-latest-snapshot` | 用户选择云端后重新 GET 对应频道，并应用该次请求返回的最新远端快照，而非弹窗打开时的旧快照 | Service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.preserves-local-save-during-refetch` | 受控 GET 返回前发生本地保存时，云端选择返回 `localChanged`，不覆盖本地槽位且保留最新本地上传队列 | Service + controllable future + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.use-cloud.discards-response-after-account-switch` | 用户选择使用云端后 GET 迟到，账号切换使 lease 失效；不得应用远端波形、写 pending 或记录同步失败，结果标记为取消。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.use-cloud.discards-completed-response-before-apply-after-account-switch` | GET 已完成、但协调器尚未解码/应用前账号切换时，必须仍以旧 lease 取消；不得写波形、槽位或同步失败状态。 | Service + controllable future + `SessionLifecycle` | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.startup.respects-thirty-minute-ttl` | 最近成功检查未过 30 分钟时不拉取；过期、无成功记录或上次失败时重新拉取 | Repository + 可控时间 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.startup.discards-stale-session-result` | A 的 GET 未完成即退出或切换 B 时，A 的迟到响应不得写入数据库；旧任务结束后 B 自动补启动一次 | Service + fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.session.stale-cloud-response-cannot-write-new-user-storage` | 旧账号“使用云端”请求迟到；真实 `UserStorageNotifier` 已切换到第二账号库后才返回时，第二账号的波形、常用槽位、同步状态及本地上传队列均不得被旧响应写入。 | Provider + `UserStorageNotifier` + 可控 API + 两个隔离内存 Drift 用户库 | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.config.keep-local.retains-pending-after-upload-failure` | POST 失败、异常或非 `0`/`200` 时不清 pending/处理记录；成功后才清除对应通道 | Service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.keep-local.discards-post-completion-after-account-switch` | 用户选择保留本地后 POST 迟到，账号切换使 lease 失效；不得完成/清除旧 outbox，结果标记为取消。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.keep-local.cancelled-keeps-pending-remote-and-is-silent` | 保留本地 POST 等待期间账号切换时，除 outbox 外，原待确认远端快照也必须保留；不得触发状态回调或被页面展示为同步失败。 | Service + controllable fake API + `SessionLifecycle` + callback spy | ✅ | 同上 |
| `controller.config.local-edit.does-not-clear-remote-pending-after-account-switch` | 编辑开始时捕获的 lease 在保存完成前失效后，不得清理旧账号的待确认远端快照，也不得发布同步状态变更。 | Service + `SessionLifecycle` + 内存 Drift + callback spy | ✅ | 同上 |
| `controller.config.local-edit.does-not-refresh-data-after-account-switch` | 编辑开始时捕获的 lease 在保存完成前失效后，不得递增控制器数据版本或刷新旧页面 Provider。 | Service + `SessionLifecycle` + callback spy | ✅ | 同上 |
| `controller.config.upload.coalesces-latest-local-revision` | 同频道连续修改只保留最终 revision；旧请求迟到返回不得清除最新待上传状态 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.upload.restores-pending-after-restart` | 重建 Repository/协调器后，持久化的本地出站快照与 revision 仍被读取，并在新会话启动时继续尝试上传 | Service + fake API + 两阶段内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.upload.retries-after-network-recovery` | 首次 POST 网络失败后保留队列；同一会话后续显式 flush 或下一会话启动在网络恢复后上传成功并清空队列 | Service + 可切换 fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.upload.coalesces-concurrent-retry-triggers` | 网络恢复与重复进页等并发重试触发复用同一轮上传；同一频道只发送一次 POST | Service + controllable futures + 内存 Drift | ✅ | 同上 |
| `controller.config.upload.late-old-completion-keeps-newer-revision` | revision N 的 POST 未完成期间产生 N+1；N 迟到成功后不得清除 N+1，最终仅 N+1 可完成清队列 | Service + controllable futures + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.upload.discards-post-completion-after-account-switch` | 网络恢复重试的 POST 迟到，账号切换使 lease 失效；不得完成 outbox 或继续发送下一 revision。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.upload.cancelled-post-does-not-drain-newer-revision` | revision N 的 POST 等待期间产生 N+1 后账号切换；N 返回不得完成 N、不得递归发送 N+1，两个 pending 保护条件均保持。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.screen.renders-local-cards-during-remote-check` | pending/远端检查加载、失败或超时时，摇摆和震动卡片始终由本地 Provider 显示，不出现整页空白 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.merges-channel-update-dialog` | 两通道均有差异时仅显示一个合并确认弹窗；单通道只显示对应更新文案 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.defers-dialog-while-editing-or-blocked` | 非控制器页、后台、编辑/保存中或已有 Dialog 时不弹窗；条件恢复且 pending 仍有效后才提示 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.editing.remote-result-defers-then-cancel-reconciles` | 编辑期间远端 GET 返回只保存 deferred pending；取消编辑后按当前本地 hash 对账，仍不同才提示、已追平则清除 | Service + controllable futures + `WaveformConfigEditingSession` + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.editing.remote-result-save-discards-stale-pending` | 编辑期间远端 GET 返回后保存本地修改；保存标记本地优先并弃用旧远端 pending，旧响应不得再次创建确认冲突 | Service + controllable futures + `WaveformConfigEditingSession` + 内存 Drift | ✅ | 同上 |
| `controller.config.screen.processing-locks-actions` | 用户确认本地选择后显示公共处理弹窗；遮罩和系统返回不能中断或重复触发处理，结束后才关闭 | Widget + controllable futures + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.account-switch-dismisses-stale-confirmation` | 已显示远端配置确认框时账号切换：必须主动关闭旧账号弹窗；不得继续进入“使用云端”或“保留本地”流程，也不得刷新旧页面卡片或显示同步结果。 | Widget + controllable future + `SessionLifecycle` + Provider override | ✅ | 同上 |
| `controller.config.screen.account-switch-during-confirmation-preparation-is-silent` | 待处理远端快照/本地 guard 尚在读取时账号切换：旧读取即使随后完成，也不得再显示确认框、刷新旧页面或显示同步结果。 | Widget + 可控 Repository future + `SessionLifecycle` + Provider override | ✅ | 同上 |
| `controller.config.screen.keep-local-cancelled-by-account-switch-is-silent` | 用户已点击“保留本地”、首个 POST 尚未返回时切换账号；进度框必须关闭且页面保留，不得显示成功/失败、刷新旧页面或继续上传另一频道。 | Widget + 可控 POST + `SessionLifecycle` + Provider override | ✅ | 同上 |
| `controller.config.screen.partial-result-refreshes-success-only` | 两频道处理时一成功一失败：处理弹窗关闭后仅成功频道的数据版本刷新，失败频道保留出站队列，并展示明确的部分失败提示 | Widget + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.data-version.cloud-apply-refreshes-providers` | 云端事务成功提交后递增配置数据版本，`waveforms`、全量/按频道常用槽 Provider 自动重新读取；事务失败时版本和读取结果不变 | Provider + 内存 Drift + provider listener | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.config.data-version.local-edit-refreshes-providers` | 常用槽编辑或自定义波形保存成功后递增配置数据版本，相关 Provider 刷新；上传失败不改变已提交卡片数据 | Provider + 内存 Drift + provider listener | ✅ | 同上 |
| `controller.config.data-version.legacy-sync-refreshes-only-on-success` | 旧远端同步入口仅在至少一个频道实际同步成功时递增配置数据版本；双频道失败时不刷新 | Provider + fake API + 内存 Drift + provider listener | ✅ | 同上 |

### 备注：当前实现

`waveforms` 表当前包含 `kind`（`official` / `custom`）、`officialKey`、`contentRevision` 与过渡兼容字段 `isBuiltIn`。领域层通过 `effectiveKind` 兼容旧数据：`kind == custom` 或 `isBuiltIn == false` 的记录视为自定义，其余视为官方。

配置页按当前频道和 `WaveformPolicy` 分组：官方项进入“官方预设”，自定义项进入“自定义预设”；名称不再是 UI 分组条件。官方项无编辑入口，普通 Repository CRUD 也会拒绝修改或删除；自定义项可编辑、可删除。

- Repository 在未知 officialKey 或频道不匹配时只会返回失败、保持本地数据不变；随后 syncWaveformsFromRemote() 这个 Provider 层流程才会对失败频道执行本地兜底。用户主流程的描述是对的，但不是 Repository 单独承担兜底。
- 没有任何官方记录时，写入整套离线目录。
- 已有历史官方记录时，只对通道和名称均精确匹配的记录补 `officialKey`，并保留本地 `id` 和 `favorite_slots` 关联。
- 当前离线 `officialKey` 仍由“通道 + 列表序号”生成；目录重排前应改为每条预设显式声明固定 key，否则不能保证跨版本稳定。
- `OfficialWaveformSyncService` 已能接收已校验的 `OfficialWaveformChange`；`upsert` 按 `officialKey` 原地更新，`delete` 删除关联常用槽位后删除波形。真实官方目录网络协议尚未接入。

- 上传远程时官方槽位携带 `officialKey`；拉取时带 `officialKey` 的槽位只按该稳定身份引用同频道本地官方行，远端名称和关键帧均不覆盖官方内容。旧后端尚未携带 key 时，客户端兼容地按同频道本地名称复用既有官方或自定义行，并始终以本地内容为准；本地完全没有同名项时才创建远端自定义波形。
- 未知 key 或频道不匹配拒绝该频道的整份常用配置，并只对该失败频道执行本地兜底；另一个频道仍可独立同步成功。


---

## 六、共鸣



### 6.1 基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.audio.create-persists` | 新增音声后标题、路径、时长、创建时间等元数据可完整读回 | Repository + 内存 Drift | ✅ | `test/features/resonance/data/resonance_repository_test.dart` |
| `resonance.audio.delete-cleans-collections` | 删除音声后其与所有合集的关联同时清除，其他音声不受影响 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.create-persists` | 新建合集后标题和关联音声 id 可读回，列表顺序稳定 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-cleans-links` | 删除合集只删除合集及交叉关联，不误删音声实体 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.sort-orders-items` | 改变排序方式后音声/合集返回预期顺序，排序条件不退化为插入顺序 | Provider/Repository | ✅ | `test/features/resonance/application/sort_test.dart` |
| `resonance.playlist.update-keeps-order` | 播放列表增删和重排后内存顺序与当前项一致；播放列表不承担持久化职责 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.subtitle.translation-toggles-state` | 字幕翻译/跟随开关改变 Provider 状态，并对相关 UI 显示生效 | Provider/Widget | ✅ | `test/features/resonance/presentation/subtitle_view_test.dart` |
| `resonance.signal.sync-writes-payload` | 音频进度、信号文件和强度换算为预期 BLE payload，停止时释放信号源 | Service + fake BLE | ✅ | `test/features/resonance/application/signal_sync_service_test.dart` |

真实音频播放、系统媒体控制、系统选择器、视频转码为 ⏸️。


### 6.2.1 播放测试-新增/修改播放列表

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.playlist.direct-all.empty-creates-single-entry` | 点击“全部”条目且当前无播放列表时，创建仅含该条目的播放列表，将其设为当前项 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.playlist.direct-all.new-entry-inserts-and-selects` | 点击“全部”中未在当前播放列表的条目时，将其插入原当前项后一位、设为当前项；原播放列表其余项不被替换 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-all.existing-moves-and-selects` | 点击“全部”中已在当前播放列表的非当前条目时，将其移动到原当前项后一位、设为当前项，且不产生重复 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.sequential-rebuilds` | 点击合集中条目，已有播放列表且用户模式为顺序循环时，清空旧列表并按合集原顺序重建；选中条目索引与合集一致，模式保持顺序循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.single-rebuilds` | 点击合集中条目，已有播放列表且用户模式为单曲循环时，清空旧列表并按合集原顺序重建；选中条目索引与合集一致，模式保持单曲循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.empty-rebuilds-sequential` | 点击合集中条目，且生成前无播放列表时，按合集原顺序创建播放列表、模式为顺序循环；选中条目的索引与其在合集中的索引一致 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.shuffle-rebuilds-complete-cycle` | 点击合集中条目，已有播放列表且用户模式为随机播放时，清空旧列表；所选条目位于新播放列表第一项，其余条目随机排列，一个无干扰播放周期内与合集条目一一对应、无缺少无重复；不要求每次排列不同于合集顺序 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.new-entry` | 使用添加到播放列表，将不在当前播放列表中的条目插入当前项后方，且当前项不变 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.existing-entry` | 使用添加到播放列表，将已在当前播放列表中的条目移动到当前项后方，且不产生重复 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.empty-playlist` | 使用添加到播放列表，没有播放列表时新增仅含该条目的播放列表 | PlaylistService | ✅ | 同上 |
| `resonance.player.direct-all.loads-selected` | 点击“全部”条目后，播放器加载并播放所选条目 | PlayerStateNotifier + fake audio service | ✅ | `test/features/resonance/application/player_state_test.dart` |
| `resonance.player.direct-collection.sequential-loads-selected` | 点击合集中条目，顺序循环模式下，播放器加载并播放所选条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.direct-collection.single-enables-track-loop` | 点击合集中条目，单曲循环模式下，播放器加载并播放所选条目，且底层单曲循环标记开启 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.direct-collection.shuffle-loads-selected` | 点击合集中条目，随机模式下，播放器加载并播放位于新播放列表第一项的所选条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.add-preserves-playback-state` | 添加到当前播放列表不改变正在播放或暂停状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |



### 6.2.2 播放测试-播放操作

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.playlist.repeat-mode-preserves-current` | 依次切换单曲循环、随机播放、列表一次、列表循环时，当前播放条目保持不变 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.playlist.repeat-mode.single-preserves-queue` | 用户切换为单曲循环时，播放列表条目内容、顺序和当前项均不变，仅模式变为单曲循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.repeat-mode.shuffle-reorders-upcoming` | 用户切换为随机播放时，当前项移动为第一项；其余条目只改变顺序，且与切换前一一对应、数量不变 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.shuffle.next-before-tail-keeps-order` | 随机列表当前项不是队尾时，下一首按当前随机队列的后一项推进，不重新生成队列 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.tail-next-by-repeat-mode.wraps` | 队尾下一首在单曲循环、列表循环、列表一次时切至第一首 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.tail-next-by-repeat-mode.shuffle-rebuilds` | 随机模式下用户手动在队尾切换下一首时，基于当前播放列表重建无重复随机列表，并切至新列表第一首 | PlaylistService | ✅ | 同上 |
| `resonance.player.repeat-mode.default-is-sequential` | 无本地播放模式偏好时，首次初始化恢复为列表循环，而非列表一次 | PlayerStateNotifier + mock SharedPreferences | ✅ | `test/features/resonance/application/player_state_test.dart` |
| `resonance.player.play-pause-delegates` | 播放、暂停操作正确委派给底层音频服务 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.single-entry.sequential-keeps-looping` | 列表循环仅有一条时，底层保持当前 source 循环且持续播放，不在曲终暂停 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.single-entry.shuffle-keeps-looping` | 随机播放仅有一条时，沿用持续播放语义：底层保持当前 source 循环，不在曲终暂停 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.repeat-mode-unified-writes` | 循环模式经 PlayerStateNotifier 统一同步到播放列表、底层单曲循环标记和本地偏好 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.repeat-mode.shuffle-preserves-playback-state` | 用户切换为随机播放时，底层播放/暂停状态保持不变，不额外加载或播放条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.shuffle.tail-manual-next-plays-reshuffled-first` | 随机列表在队尾时，用户手动下一首后加载并播放新随机列表第一项 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.shuffle.tail-completion-plays-reshuffled-first` | 随机列表在队尾自然播放结束后，加载并播放新随机列表第一项 | PlayerStateNotifier + fake audio service + completion stream | ✅ | 同上 |
| `resonance.player.next-previous-autoplay` | 上一首、下一首正确更新当前项，并重新加载和自动播放相邻条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.clear-stops-and-resets` | 清空播放列表时停止底层音频，并重置当前条目和播放状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-non-current` | 删除非当前曲目不重新加载音频，当前播放内容保持不变 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-next-preserves-state` | 删除非队尾当前曲目时切至下一首，并保持循环模式和正在播放状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-tail-wraps-first-preserves-paused` | 删除队尾当前曲目时切至第一首，并保持循环模式和暂停状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-only-stops` | 删除唯一当前曲目时停止底层播放并清空列表 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.surface-sync.mini-to-full` | MiniPlayer 暂停后，全屏播放控件同步显示为播放状态 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/player_surface_sync_test.dart` |
| `resonance.player.surface-sync.full-to-mini` | 全屏播放控件开始播放后，MiniPlayer 同步显示为暂停状态 | Widget + fake audio service | ✅ | 同上 |


### 6.3 列表测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.collection.entry-displays-metadata` | “全部”和合集中的条目可读回标题、封面、时长、艺人、专辑、媒体路径等展示信息 | Repository + 内存 Drift | ✅ | `test/features/resonance/data/resonance_repository_test.dart` |
| `resonance.collection.create-persists` | 新建合集后标题和关联音声 id 可读回，列表顺序稳定 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.add-entry` | “全部/合集”条目通过单条添加可正确写入目标合集 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.add-entry-idempotent` | 同一条目重复添加到同一合集不会产生重复关联 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.picker-membership-state` | 单条或批量选择添加时，已包含全部所选条目的合集 id 能被准确识别为不可选状态 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection-picker.all-entry-existing-membership-disabled` | 从“全部”条目的更多菜单进入“添加到合集”弹窗时，已包含该条目的合集显示“已添加”且语义为 disabled；未包含该条目的合集仍可选择并使“完成”可用。 | Widget + 内存 Drift | ✅ | `test/features/resonance/presentation/collection_picker_dialog_test.dart` |
| `resonance.screen.tabs-stay-below-internal-app-bar` | 共鸣“全部/合集”标签页在内部 AppBar 下方正常排列；背景仍铺满屏幕，切换标签不产生重复顶部空白或布局溢出 | Widget + Provider | ✅ | `test/features/resonance/presentation/resonance_screen_layout_test.dart` |
| `resonance.collection.detail-stays-below-internal-app-bar` | 合集内部详情页背景全屏，合集标题栏位于内容上方，合集头部和条目列表紧贴 toolbar 下方 | Widget + Provider | ✅ | 同上 |
| `resonance.collection.batch-add-missing-only` | 从合集中批量添加时，已有条目与未添加条目状态正确，最终只补齐缺失条目 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.remove-preserves-entry-data` | 从合集移除条目不影响条目存储、全部列表及其他合集中的关联 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-cleans-links` | 删除合集只删除合集及交叉关联，不误删音声实体 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.rename-from-list` | 合集列表入口重命名通过统一操作持久化新名称 | Service + 内存 Drift | ✅ | `test/features/resonance/application/collection_service_test.dart` |
| `resonance.collection.rename-from-detail` | 合集内入口重命名通过统一操作持久化新名称 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-from-list` | 合集列表入口删除通过统一操作移除合集 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-from-detail` | 合集内入口删除通过统一操作移除合集 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.replace-cover` | 修改合集封面时复制新文件、更新合集封面路径，并在成功后清理旧封面 | Service + 内存 Drift + 临时文件 | ✅ | 同上 |
| `resonance.entry.delete-completely-cleans-media` | 从“全部”删除条目时，音频、图片、字幕、信号、台本文件及数据库附带信息全部清理，并从所有合集移除 | Repository + 内存 Drift + 临时文件 | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.removes-noncurrent` | 从“全部”确认删除非当前播放条目时，先从运行时播放列表移除该条目，不重新加载、不停止或打断当前播放；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | `test/features/resonance/presentation/audio_entry_delete_playback_test.dart` |
| `resonance.entry.delete.runtime-playlist.current-advances-preserving-play-state` | 从“全部”确认删除非队尾当前播放条目时，播放列表切至下一条并加载；删除前正在播放则继续播放，删除前暂停则保持暂停；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.current-tail-wraps-preserving-paused` | 从“全部”确认删除队尾当前播放条目时，播放列表回绕至第一条并加载，暂停状态保持；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.current-only-stops-and-resets` | 从“全部”确认删除唯一当前播放条目时，停止底层播放，清空运行时播放列表及 `currentEntry`、位置、时长；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.rename-propagates` | 从任一列表重命名后，全部和所有拥有该条目的合集显示一致的新名称 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.sort-orders-entries` | 条目列表验证字母正序、字母倒序、时间正序、时间倒序，切换排序后按目标字段返回而非退化为插入顺序 | Provider/Repository | ✅ | `test/features/resonance/application/sort_test.dart` |
| `resonance.collection.sort-orders-collections` | 合集列表验证字母正序、字母倒序、时间正序、时间倒序，切换排序后按目标字段返回而非退化为插入顺序 | Provider/Repository | ✅ | 同上 |


### 6.4 导入匹配规则

本节只覆盖自动匹配：从文件集输入到 `ImportService` 的导入执行结果（音频的字幕、封面、台本路径）为止。不进入封面暂存、人工选择、跳过或确认覆盖阶段；这些交互另行测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.match.exact-basename` | 音/视频与去除后缀后同名的字幕、封面、台本自动关联；例如 `文件.wav` 对应 `文件.vtt`、`文件.png`、`文件.txt` | Service | ✅ | `test/features/resonance/application/import_matching_test.dart` | 无 |
| `resonance.import.match.media-basename-prefix` | 资源文件以完整音/视频 basename 开头时自动关联；例如 `文件.wav` 对应 `文件.wav.vtt`、`文件.wav.1.png` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.first-segment` | 前两种规则均未命中时，以第一个 `.` 前的名称关联；例如 `文件.声音.wav` 对应 `文件.字幕.vtt`、`文件.第一幕.png` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.rule-priority` | 同一资源可满足多条名称规则时，严格按完全同名、完整媒体 basename 前缀、首段名称的顺序选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.subtitle-format-priority` | 同一名称规则内有多个字幕候选时，按 `srt > vtt > sub > stl > lrc` 选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.cover-format-priority` | 同一名称规则内有多个封面候选时，按 `jpeg > jpg > png > tiff > tif > gif > webp > bmp > heif > heic > hdr` 选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.lexical-tiebreak` | 名称规则和格式优先级仍相同时，按稳定字典序选择第一个候选；例如 `文件.wav.a.vtt` 优先于 `文件.wav.b.vtt` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.multi-media-independent` | 多个同名或近似名音/视频分别独立选择最优字幕、封面、台本，不因其他媒体已匹配而被占用 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.unmatched-resources-not-auto-bound` | 未匹配的字幕、封面、台本不自动写入任何音频；无资源匹配的音/视频仍正常导入。封面是否进入后续人工匹配不属于本合同 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.zip-and-files-consistent` | 直接文件与 ZIP 导入在相同相对文件集下使用同一自动匹配规则并得到等价关联结果 | Service + 动态 ZIP | ✅ | 同上 | 无 |
| `resonance.import.match.txt-subtitle-detects-format` | `.txt` 资源自动识别为字幕格式后参与匹配 | Service + 临时文件 | ⏸️ | 后续优化：待确定文本字幕格式识别规则 | 无 |


### 6.5 基础导入测试

ZIP 的预览、选择、解压和密码流程均适合在普通 Service / Widget 测试中覆盖：测试运行时用 `ZipEncoder` 生成最小 ZIP（加密包也在运行时生成），不依赖下载或保存二进制 fixture。只有验证第三方工具生成的 ZIP 兼容性时，才使用外部真实 fixture；ZIP 与普通文件的自动匹配等价性仍登记在 6.4。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.preview-classifies-files` | 临时 fixture 文件被正确识别为音频、字幕、封面、台本、信号或不支持文件；关联资源匹配到同名音频 | Service + 临时文件 | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.preview-rejects-mixed-directory` | 常规文件导入拒绝来自多个真实目录的混合选择，避免资源关联歧义 | Service + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.resource-storage.isolated-by-entry-and-type` | 手动导入与首次导入匹配资源均按条目 ID 与资源类型隔离存放；同名源文件不共享或覆盖物理路径 | Unit + 临时文件 | ✅ | `test/features/resonance/application/resource_import_file_storage_test.dart` | 无 |
| `resonance.import.preview-selection.toggle` | 预览中单项选择/取消只影响可选项，不改变资源关联和不可选项状态 | Provider | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.preview-selection.select-all` | 全选只选中支持导入的文件，不选中不可导入文件 | Provider | ✅ | 同上 | 无 |
| `resonance.import.preview-selection.invert` | 反选行为正确，且不可选项状态保持不变 | Provider | ✅ | 同上 | 无 |
| `resonance.import.zip.preview-lists-and-classifies-entries` | 读取 ZIP 中央目录后列出非隐藏文件，并按正式导入规则识别媒体、字幕、封面、台本和不支持文件；预览阶段不得解压条目 | Service + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_preview_test.dart` | 无 |
| `resonance.import.zip.preview-selection.toggle` | ZIP 预览中选择/取消一个可选条目只改变该条目的选中状态；不支持条目不可选，资源与媒体的自动关联保持不变 | Provider + 动态 ZIP 预览 | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.zip.preview-selection.select-all-and-invert` | ZIP 预览的全选和反选只作用于可导入条目，并保留不支持条目与自动匹配关系 | Provider + 动态 ZIP 预览 | ✅ | 同上 | 无 |
| `resonance.import.zip.extracts-selected-media-and-matched-resources` | 确认导入 ZIP 后，仅解压并导入用户选中的媒体，以及与该媒体自动匹配的字幕、封面和台本；未选媒体及其资源不得出现在解压临时目录、imports 或数据库 | Service 集成 + 内存 Drift + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.zip.cleans-temporary-extraction` | ZIP 导入成功、失败或取消后清理 `omao_zip_` 解压目录；保留用户 imports 中已成功持久化的文件 | Service 集成 + 临时目录 + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.zip.password-entry-and-submit` | 用户开启 ZIP 密码开关后显示密码输入框；选择 ZIP 时将 trim 后的密码传给导入 Provider，关闭开关则传 `null` | Widget + fake ImportNotifier | ✅ | `test/features/resonance/presentation/import_source_view_test.dart` | 无 |
| `resonance.import.zip.encryption.detects-password-requirement` | 仅扫描加密 ZIP 的中央目录即可建立预览并标记“需要密码”；预览阶段不创建 imports 或解压目录 | Service + 动态加密 ZIP | ✅ | `test/features/resonance/application/import_zip_password_test.dart` | 无 |
| `resonance.import.zip.encryption.preview-does-not-verify-password` | 加密 ZIP 的预览只负责识别加密和展示条目；密码正确性保留至后续导入阶段验证 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-precheck.accepts-and-rejects-aes` | AES ZIP 使用轻量密码预检时，错误密码被拒绝、正确密码被接受；不解压条目正文 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-precheck.leaves-extraction-artifacts-untouched` | 轻量密码预检前后不得创建 `omao_zip_*` 解压目录或 imports 文件；确保预检不进入正式解压路径 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-aes.imports-with-correct-password` | AES ZIP 使用正确密码时完成分块解密、认证和正式导入；导入结果指向持久化媒体文件 | Service 集成 + 动态 AES ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-aes.streams-large-entry-without-artifacts` | 2 MiB 不可压缩 AES 条目完成分块解密、认证和导入后，持久化文件内容必须完全一致，解压目录不得遗留 `.compressed` 中间文件 | Service 集成 + 动态 AES ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-zipcrypto.imports-with-correct-password` | 运行时由 Info-ZIP 生成的传统 ZipCrypto ZIP 使用正确密码后完成分块解密与导入 | Service 集成 + 动态 ZipCrypto ZIP | ✅ | 同上 | 测试主机需提供 `zip` 命令 |
| `resonance.import.zip.password-precheck.provider-updates-state` | 输入密码后 Provider 先进入 `unchecked`；调用真实轻量预检器后，错误密码写回 `rejected`、正确密码写回 `accepted` | Provider + 动态加密 ZIP | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.zip.password-cancel-keeps-preview-usable-for-retry` | 密码 ZIP 开始导入后取消，必须保留当前预览依赖的源 ZIP；再次点击开始导入会重新完成轻量预检并成功导入，不得卡在 `checking` | Provider 集成 + 动态 ZIP + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.zip.preview.password-required-guides-entry` | 加密 ZIP 预览明确提示密码、提供受保护输入框；不显示独立“验证密码”按钮，输入密码后可直接点击开始导入 | Widget + fake ImportState | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.zip.preview.password-error-guides-reentry` | 预检拒绝后在密码框下方显示红色“密码错误，请重新输入”；开始导入仍可再次触发预检，不要求额外验证步骤 | Widget + fake ImportState | ✅ | 同上 | 无 |
| `resonance.import.preview.extraction-progress-is-visibly-moving` | ZIP 解压等无确定百分比阶段显示“正在解压”与循环移动条；移动色块在时间推进后必须改变位置，不能呈现静态进度 | Widget | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.preview.item-progress-remains-visibly-moving` | 导入计数到达 `12/12` 时仍显示循环移动条和“正在导入 12/12”；不得显示静止的确定性百分比条，避免用户将最后一项处理或后续整理误解为卡死 | Widget + ImportState | ✅ | 同上 | 无 |
| `resonance.import.preview.shows-and-invokes-cancel` | 导入中显示“取消导入”按钮，点击后调用取消回调 | Widget + fake callback | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.cancellation.stops-before-zip-extraction` | 取消令牌在 ZIP 解压开始前中止导入，抛出取消异常且不创建新的 `omao_zip_*` 或 imports 产物 | Service 集成 + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.cancellation.stops-active-zip-worker-and-cleans-artifacts` | ZIP worker 已创建后取消，必须终止任务、删除新建的 `omao_zip_*` 目录及部分输出，且不得返回导入结果 | Service 集成 + worker 启动钩子 | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.cancellation.cleans-media-created-before-duration-resolves` | 媒体已复制、正等待时长解析时取消；当前异步调用返回后必须删除本轮 imports 媒体并抛出取消异常 | Service 集成 + 可控 duration Future | ✅ | 同上 | 无 |
| `resonance.import.cancellation.rolls-back-persistence` | 数据库条目插入后取消，必须删除已插入条目、`entries/<id>/` 资源目录和本轮媒体文件，并回到预览状态 | Provider 集成 + 内存 Drift + 可取消 Repository | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancel-confirmation.actions` | 取消弹窗左侧“取消导入”才返回取消确认；右侧深色“继续导入”及系统返回均不得停止任务 | Dialog Widget | ✅ | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.cancellation.cleans-cover-staging` | 封面候选暂存目录已创建后取消，`omao_cover_staging_*` 必须删除，且不得进入封面匹配页 | Provider 集成 + 封面暂存钩子 | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancellation.is-idempotent` | 用户连续两次确认取消时，只执行一次清理，最终回到预览状态且不残留媒体或数据库条目 | Provider/Service 集成 | ✅ | 同上 | 无 |
| `resonance.import.cancellation.dispose-stops-active-import` | 导入页退出、Provider 销毁时，必须取消活动令牌和 ZIP worker；待异步任务结束后不得残留 `omao_zip_*`、imports 文件或数据库条目 | Provider 生命周期 + Service 集成 + 动态 ZIP | 🟡 | `test/features/resonance/application/import_progress_test.dart` 或新增生命周期测试文件 | 无 |
| `resonance.import.cancellation.rolls-back-resources-and-multiple-entries` | 多条媒体及封面、字幕、信号、台本的持久化过程中取消；此前已完成和正在处理的条目、关联表、`entries/<id>/` 资源目录与本轮媒体均必须全部回滚 | Provider 集成 + 内存 Drift + 临时文件 | 🟡 | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancel-confirmation.drives-import-state` | 导入中点击“取消导入”后，左侧确认按钮使真实 Provider 进入 `cancelling` 并最终回到预览；右侧“继续导入”和系统返回保持导入不变 | Screen Widget + Provider + 可控慢导入 | 🟡 | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.cancellation.video-cleans-after-native-extraction-returns` | 原生视频提取进行中取消时不要求立即中断；待 bridge 返回后必须停止后续处理、清除提取音频及持久化数据，并回到预览 | Service/Provider 集成 + 可控 `MediaExtractionBridge` | 🟡 | `test/features/resonance/application/import_service_test.dart` 或新增集成测试文件 | 无 |
| `resonance.import.cancellation.zipcrypto-cleans-compressed-artifacts` | 加密 ZipCrypto 条目解压期间取消后，`omao_zip_*` 目录及其中短暂生成的 `.compressed` 中间文件必须全部删除 | Service 集成 + 动态 ZipCrypto ZIP | 🟡 | `test/features/resonance/application/import_zip_integration_test.dart` | 测试主机需提供 `zip` 命令 |
| `resonance.import.cancellation.worker-completion-race-is-terminal` | ZIP worker 正常结束与取消竞争时，只能收敛到一次稳定终态：成功则产物完整，取消则产物全清；不得卡在 `cancelling`、重复回滚或遗留临时目录 | Service/Provider 集成 + 可控 worker 时序 | 🟡 | `test/features/resonance/application/import_zip_integration_test.dart` 或新增 worker 测试文件 | 无 |
| `resonance.import.preview.hides-footer-while-keyboard-is-open` | ZIP 密码输入唤起键盘后，由页面外层传入键盘状态；预览页必须收起底部按钮和次要说明，避免 `RenderFlex` 底部溢出 | Widget + 受限高度 | ✅ | 同上 | 无 |
| `resonance.import.zip.external-archive-compatibility` | 验证第三方工具生成的 ZIP（例如 ZipCrypto/AES、中文文件名、常见压缩方法）可被预览和解压；这是 ZIP 格式兼容性，不覆盖日常选择或密码 UI 流程 | Service + 真实 ZIP fixture | ⏸️ | `test/real_fixtures/resonance/import_zip_compatibility_real_fixture_test.dart` | 外部工具生成、带格式说明和 SHA 的 ZIP fixture |
| `resonance.import.real-fixture.audio-persists-private-copy` | 真实 profile/cache 的音频复制进测试私有 imports 后，副本 SHA 与缓存一致、路径不同，并且入库条目指向该私有副本 | Service 集成 + 真实 fixture + SQLite | ✅ | `test/real_fixtures/resonance/resonance_playback_real_fixture_test.dart` | `resonancePlayback` 已校验音频 fixture |
| `resonance.import.real-fixture.cache-remains-immutable` | 真实 fixture 缓存文件保持原样；导入副本必须位于测试私有 imports，且不位于缓存目录 | Service 集成 + 真实 fixture + SQLite | ✅ | 同上 | `resonancePlayback` 已校验音频 fixture |
| `resonance.import.real-fixture.subtitle-parses-declared-cues` | 真实 LRC 导入后建立字幕数据库关联，解析出 profile 声明的文本；若声明 cues，逐条校验毫秒时间点和文本 | Service 集成 + 真实 fixture + SQLite | ✅ | 同上 | `resonancePlayback` 已校验音频 + LRC fixture |
| `resonance.import.confirm-persists-entry` | 确认导入后音频条目正确写入数据库 | Service + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-persists-resources` | 确认导入后字幕、封面、台本路径分别写入正确数据库字段和关联表 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-skips-unselected-resources` | 取消选择资源后，不写入对应字幕、封面或台本关联 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-persists-failures` | 部分媒体导入失败时，成功项保存，失败项不产生残留记录 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm.files-persists-resources` | 普通文件导入确认后，音频/视频及其字幕、封面、台本均正确写入数据库和文件存储 | Service 集成 + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm.zip-persists-resources` | ZIP 导入确认后，音频/视频及其字幕、封面、台本均正确解压、写入数据库和文件存储 | Service 集成 + 动态 ZIP + 内存 Drift | ✅ | 同上 | 测试时生成 ZIP；可注入媒体探测 |
| `resonance.import.format.case-insensitive` | 大小写扩展名均能正确识别，如 `.MP3`、`.SRT`、`.JPG` | Service | ✅ | `test/features/resonance/application/import_format_test.dart` | 无 |
| `resonance.import.format.supported-matrix` | 音频、视频、字幕、封面、台本的全部支持扩展名均能正确分类 | Service | ✅ | 同上 | 无 |
| `resonance.import.format.unsupported-rejected` | 不支持扩展名和无扩展名文件被正确标记或拒绝 | Service | ✅ | 同上 | 无 |
| `resonance.import.media-content-extension-mismatch` | 扩展名虽支持但文件内容明显不是媒体时，导入被拒绝 | Service | ✅ | `test/features/resonance/application/media_format_validation_test.dart` | 无 |


### 6.6 导入业务逻辑测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.entry-only-in-all` | “全部”页显示导入入口，合集页不显示；系统文件选择与完整导入链路由 Patrol 覆盖 | Widget | ✅ | `test/features/resonance/presentation/import_entry_test.dart` | 无 |
| `resonance.import.internal-app-bar-keeps-content-below-toolbar` | 资源导入页背景全屏，内部 AppBar 位于导入预览/错误提示上方，正文不再通过重复 top padding 被整体推下 | Widget + Provider | ✅ | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.top-bar.renders-white-title-and-help-action` | 资源导入页标题保持白色，右侧操作使用帮助按钮资源并保留可操作语义；搜索状态和取消操作不受影响 | Widget | ✅ | 同上 | 无 |
| `resonance.import.title.deduplicates-sequentially` | 导入文件名去掉扩展名后作为条目名；已有同名、同名1、同名2 时，新条目按十进制连续命名为同名3 | Service + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.preview.rejects-duplicate-basename` | 同一次普通文件选择出现来自不同目录的同 basename 时，拒绝并给出稳定错误，避免资源自动匹配歧义 | Service + 临时文件 | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.preview.selection-count-displays` | 勾选、取消、全选和反选后，预览页“已选 x/y”始终正确；不支持文件不计入 | Widget + fake ImportState | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.result.displays-success-and-failure-counts` | 导入结果页显示成功数、失败数；部分失败时显示每项失败原因 | Widget + fake ImportResult | ✅ | `test/features/resonance/presentation/import_result_view_test.dart` | 无 |
| `resonance.import.result.zero-failure-displays` | 全部成功时显示成功数量与失败 0，且不显示失败原因区域 | Widget + fake ImportResult | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.files-enters-matching-phase` | 普通文件导入预览识别封面并关联到对应音频，进入统一人工封面匹配输入 | Service | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.manual-cover.zip-enters-matching-phase` | ZIP 导入预览识别封面并关联到对应音频，进入统一人工封面匹配输入 | Service + 动态 ZIP | ✅ | 同上 | 测试时生成 ZIP；无真实 fixture |
| `resonance.resource-replacement.invalid-subtitle-restores-old` | 新字幕为空或解析失败时，旧字幕记录和文件保持不变，失败导入文件清理 | Service + 内存 Drift + 临时文件 | ✅ | 同上 | 无 |
| `resonance.resource-replacement.script-cleans-old-file` | 替换台本成功后，旧台本数据库记录和旧文件清理，新台本记录和文件保留 | Service + 内存 Drift + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover-selection-tracks-and-prevents-duplicates` | 人工封面匹配选择可选中/取消；同一音频已被其它封面选择时不可重复分配 | Provider | ✅ | `test/features/resonance/application/manual_cover_matching_test.dart` | 无 |
| `resonance.import.manual-cover-confirm-persists-cover-and-cleans-old` | 确认人工封面匹配后更新音频封面，清理旧封面并保留源封面文件 | Provider + Repository + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.auto-refreshes-entry-list` | 确认手动封面匹配后，已订阅的音频列表自动重算并读到新封面路径，无需额外刷新操作 | Provider + Repository + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.auto-refreshes-mini-player` | 当前播放条目完成手动封面匹配后，播放器内存中的当前条目自动换为新封面路径，供迷你播放器立即重建渲染 | Provider + fake PlayerState + Repository | ✅ | 同上 | 无 |
| `resonance.collection-cover.import-entry.list-more` | 合集列表中点击指定合集卡片的“更多操作”后，必须出现“修改合集封面”；选择该操作后调用图片选择器。复制、数据库更新与旧封面清理由 `resonance.collection.replace-cover` 服务测试覆盖。 | Widget + mock FilePicker | ✅ | `test/features/resonance/presentation/collection_cover_import_test.dart` | 无 |
| `resonance.collection-cover.import-entry.detail-button` | 合集内页头部提供“修改合集封面”按钮（`resonance.collection-detail.change-cover`）；点击后调用与列表“更多”同一图片选择入口。当前入口暂不开放，保留为后续实现合同（暂不做功能入口）。 | Widget + mock FilePicker | ⬜ | `test/features/resonance/presentation/collection_cover_import_test.dart` | 无 |
| `resonance.resource-import.cover-entry` | 从“全部”及“合集”条目右侧更多进入资源导入页，封面入口可见且可定位 | Widget | ✅ | `test/features/resonance/presentation/audio_entry_action_sheet_test.dart` | 无 |
| `resonance.resource-import.subtitle-script-entry` | 从“全部”及“合集”条目右侧更多进入资源导入页，字幕和台本入口均可见且可定位 | Widget | ✅ | 同上 | 无 |
| `resonance.subtitle-script.import-entry.more-menu` | 全屏播放页的“字幕选项”更多菜单提供“导入字幕/封面/台本”，并复用统一资源导入 Sheet | Widget + fake player state；Patrol 覆盖文件选择 | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 当前播放音频 |


### 6.7 播放全屏

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.player.fullscreen.empty-state` | 无当前播放条目时，全屏页显示无播放状态，播放、上一首、下一首和播放列表控件处于禁用状态 | Widget + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 无 |
| `resonance.player.fullscreen.metadata` | 有当前条目时，全屏页显示标题、艺术家、播放列表标题和封面/唱片区域 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.cover-display` | 当前播放条目设置本地封面路径时，全屏封面/唱片区域使用该文件路径渲染封面 | Widget + fake player state | ✅ | 同上 | 本地 PNG fixture |
| `resonance.player.fullscreen.imported-cover-refreshes-display` | 当前播放条目导入新封面成功后，播放器状态更新会使全屏封面区域立即改用新文件路径渲染 | Widget + fake player state | ✅ | 同上 | 两个本地 PNG fixture |
| `resonance.player.fullscreen.repeat-settings` | 全屏页播放设置入口可打开循环模式设置，选择模式后按钮图标和播放状态同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.playlist-entry` | 全屏页播放列表入口可打开播放列表页面，当前播放列表和当前项保持一致 | Widget + fake playlist service | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.display-mode-cycle` | 全屏页可在封面、字幕、台本三种显示模式间切换，标题和主体内容随模式更新 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.playback-animation-sync` | 播放、暂停和切换当前条目时，唱片旋转与唱针动画状态同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.short-title-static` | 歌名和歌手文本未超过可显示长度时保持固定显示，不触发滚动 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.long-title-marquee-loops` | 歌名和歌手文本超过可显示长度时，从开头滚动到末尾后跳回开头并循环显示全名 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.bottom-control-panel` | 全屏页底部显示播放控制面板，并与当前播放状态保持同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.cover-subtitle-horizontal-swipe` | 封面页和字幕页支持左右滑动切换显示模式 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.script-horizontal-swipe-disabled` | 台本页不响应页面级左右滑动，手势保留给台本内部渲染器 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.play-pause` | 全屏页播放/暂停按钮根据当前状态显示，并正确委派播放和暂停操作 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/player_controls_test.dart` | 无 |
| `resonance.player.fullscreen.previous-next` | 全屏页上一首/下一首按钮正确委派相邻曲目切换，并同步当前条目 | Widget + fake audio service | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.seek` | 全屏页拖动进度条将目标位置委派给播放器，当前进度显示同步更新 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/seek_bar_test.dart` | 无 |


### 6.8 字幕与台本显示

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.player.fullscreen.subtitle-options` | 字幕选项入口、字幕翻译开关和字幕跟随状态可操作，并反映到对应 Provider 状态 | Widget + fake subtitle state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 无 |
| `resonance.resource-replacement.subtitle-cleans-old-file` | 替换字幕成功后，旧字幕数据库记录和旧文件清理，新字幕记录和文件保留 | Service + 内存 Drift + 临时文件 | ✅ | `test/features/resonance/application/resource_replacement_service_test.dart` | 无 |
| `resonance.subtitle-import.replaces-active-entry` | 导入字幕复制文件、解析格式并将字幕关联到当前播放音频；不影响其他音频的字幕关联 | Service 集成 + 内存 Drift + 临时文件 | ✅ | 同上 | 两条音频记录、`.lrc` fixture |
| `resonance.script-import.replaces-active-entry` | 导入台本复制文件并关联到当前播放音频；替换时清理旧台本记录和文件，不影响其他音频 | Service 集成 + 内存 Drift + 临时文件 | ✅ | 同上 | 两条音频记录、`.md` fixture |
| `resonance.subtitle-import.single-select` | 从资源面板选择“字幕”后，仅接受一个字幕文件；取消选择不产生文件或数据库变更 | Patrol + 系统文件选择器 fake/driver | ⬜ | `patrol_test/features/resonance/subtitle_script_import_test.dart` | 有效 `.lrc`/`.srt` fixture |
| `resonance.script-import.single-select` | 从资源面板选择“台本”后，仅接受一个台本文件；取消选择不产生文件或数据库变更 | Patrol + 系统文件选择器 fake/driver | ⬜ | 同上 | 有效 `.md`/`.pdf` fixture |
| `resonance.subtitle-import.shared-flow.replaces-and-refreshes-entry` | 字幕空态页和资源 Sheet 共用的导入核心会校验、隔离存储并替换当前条目旧字幕 | Service 集成 + 内存 Drift + 临时文件 | ✅ | `test/features/resonance/application/subtitle_resource_import_service_test.dart` | `.lrc` fixture |
| `resonance.subtitle-import.shared-flow.rejects-invalid-format` | 共用字幕导入核心拒绝不支持的文件格式，且不写入资源或关联 | Service + 临时文件 | ✅ | 同上 | `.txt` fixture |
| `resonance.subtitle-import.invalid-format` | 选择非字幕扩展名时显示格式错误，不写入文件、不替换既有字幕 | Service/Widget + fake picker | ✅ | 同上 | `.txt` 或图片 fixture |
| `resonance.subtitle.follow-auto-scroll` | 播放进度跨越字幕时间点时，开启跟随会将当前字幕滚动到视口中心；用户手动滚动后暂停跟随，超时后恢复 | Widget + fake subtitle/player state | ✅ | `test/features/resonance/presentation/subtitle_view_test.dart` | 三条以上已解析字幕 |
| `resonance.subtitle.follow-toggle` | 更多菜单的“字幕跟随”开关可关闭/开启自动跟随；关闭后回到顶部且不再因播放进度自动滚动 | Widget + fake subtitle/player state | ✅ | 同上 | 三条以上已解析字幕 |
| `resonance.subtitle.translation.display` | 开启字幕翻译后请求翻译 Provider，并按时间轴在原字幕下展示译文；关闭后只展示原文 | Widget + fake subtitle translation state | ✅ | 同上 | 原字幕及对应译文 fixture |
| `resonance.subtitle.translation.failure` | 翻译加载中显示提示，失败时保留原字幕并显示降级提示，不阻断播放或字幕跟随 | Widget + fake failing translation service | ✅ | 同上 | 原字幕 fixture |
| `resonance.subtitle.import-entry.empty-state` | 无字幕时，字幕页显示“导入字幕”入口；点击后直接进入单文件字幕选择流程 | Widget + callback fake；Patrol 尚待补文件选择 | 🟡 | 同上 | 无字幕音频、`.lrc` fixture |
| `resonance.subtitle.scroll-and-seek` | 字幕列表可上下滑动；点击某条字幕委派 seek 到该条起始时间，并恢复跟随状态 | Widget + fake audio service/subtitle state | ✅ | 同上 | 多条已解析字幕 |
| `resonance.script.display` | 已导入的文本台本在台本模式加载并显示内容；缺失、空文件或读取失败时显示空状态 | Widget + fake repository + 可注入文本读取 | ✅ | `test/features/resonance/presentation/script_view_test.dart` | 无 |
| `resonance.script.scroll` | 文本台本可独立上下滚动；在台本模式下页面级左右滑动保持禁用，不与台本滚动冲突 | Widget + fake repository / 长文本；Widget + fake player state | ✅ | `test/features/resonance/presentation/script_view_test.dart`、`player_screen_test.dart` | 无 |


### 6.9 数据支持格式测试

本节验证真实文件经过正式解析/识别逻辑后，是否能产出后续业务可消费的数据：字幕必须产出带文本和起始时间的时间轴 cue，音频必须通过导入前的媒体内容校验，视频必须被识别并进入音轨抽取路径，图片必须被识别为可选封面。本节不覆盖字幕页面跟随、播放器控制或导入确认后的数据库持久化；这些行为见前文对应测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.format.subtitle.srt.parses-real-cues` | SRT 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_subtitle_format_real_fixture_test.dart` | 1 个 SRT，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.vtt.parses-real-cues` | WebVTT 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 VTT，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.lrc.parses-real-cues` | LRC 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 LRC，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.sub.parses-real-cues` | Micro DVD 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 SUB，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.stl.parses-real-cues` | Spruce STL 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 STL，并在 profile 填 `lines`、`cues` |
| `resonance.format.audio.mp3.accepts-real-fixture` | MP3 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_audio_format_real_fixture_test.dart` | 1 个可播放 MP3 |
| `resonance.format.audio.flac.accepts-real-fixture` | FLAC 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 FLAC |
| `resonance.format.audio.wav.accepts-real-fixture` | WAV 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 WAV |
| `resonance.format.audio.aac.accepts-real-fixture` | AAC 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 AAC |
| `resonance.format.audio.m4a.accepts-real-fixture` | M4A 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 M4A |
| `resonance.format.audio.ogg.accepts-real-fixture` | Ogg 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 Ogg |
| `resonance.format.video.mp4.routes-to-audio-extraction` | 含音轨 MP4 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_video_format_real_fixture_test.dart` | 1 个含音轨 MP4 |
| `resonance.format.video.mov.routes-to-audio-extraction` | 含音轨 MOV 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 MOV |
| `resonance.format.video.mkv.routes-to-audio-extraction` | 含音轨 MKV 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 MKV |
| `resonance.format.video.avi.routes-to-audio-extraction` | 含音轨 AVI 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 AVI |
| `resonance.format.cover.jpeg.classifies-as-real-cover` | JPEG/JPG 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart` | 1 个真实 JPEG/JPG 图像 |
| `resonance.format.cover.png.classifies-as-real-cover` | PNG 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个真实 PNG 图像 |
| `resonance.format.cover.tiff.classifies-as-real-cover` | TIFF 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_tiff_format_real_fixture_test.dart` | 1 个真实 TIFF 图像 |
| `resonance.format.cover.gif.classifies-as-real-cover` | GIF 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_gif_format_real_fixture_test.dart` | 1 个真实 GIF 图像 |
| `resonance.format.cover.webp.classifies-as-real-cover` | WebP 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_webp_format_real_fixture_test.dart` | 1 个真实 WebP 图像 |
| `resonance.format.script.pdf.classifies-as-real-script` | 真实 PDF 台本在正式导入预览中必须识别为可选择台本，并关联至同名音频条目 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_script_format_real_fixture_test.dart` | 1 个真实 PDF 台本，并在 profile 填 SHA |

---


### 6.10 下拉栏/锁屏控制

本节的普通 Flutter 测试只验证 Dart 侧媒体会话合同：向 `audio_service` 发布的元数据/播放状态，以及系统命令回调到播放领域后的业务结果。测试不启动 Android `MediaSession`、前台服务或通知栏；通知卡片在具体 ROM 的实际展示、媒体按键分发与后台存活由 Patrol、Android instrumentation 或人工真机回归负责。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.media-session.metadata.publishes-current-entry` | 加载/切换曲目时，媒体会话发布的 `MediaItem` 必须与当前 `AudioEntry` 一致：id、标题、作者、专辑、有效时长及可选本地封面 URI 均不得使用上一首残留值 | Service / 纯 Dart projection | ✅ | `test/features/resonance/application/media_session_bridge_test.dart` | 内存 `AudioEntry`；不需要真实媒体文件 |
| `resonance.media-session.playback-state.publishes-controls-and-progress` | 播放器的 loading/buffering/ready/completed、播放布尔值、当前位置、缓冲位置和速度必须转换为预期媒体会话状态；控制项固定为上一首、播放/暂停、下一首，紧凑通知索引保持 `[0, 1, 2]` | Service / 纯 Dart projection | ✅ | 同上 | 内存播放事件序列 |
| `resonance.media-session.command.play-pause.routes-to-player-state` | 系统 `play`、`pause` 指令必须通过会话门控路由到已注册的业务播放/暂停回调；无活跃会话、会话已终止或过期回调不得恢复播放 | Service / 纯 Dart command router | ✅ | 同上；`test/features/resonance/application/player_session_lease_test.dart` | 无 |
| `resonance.media-session.command.skip.routes-to-playlist` | 系统上一首/下一首指令必须分别路由到已注册的 `previous`/`next` 业务回调；无活跃会话时不得分发指令 | Service / 纯 Dart command router | ✅ | `test/features/resonance/application/media_session_bridge_test.dart` | 无 |
| `resonance.media-session.command.seek.routes-to-player` | 系统 seek 指令必须传递原始 `Duration` 给已注册播放器回调；会话不可用时不得发生 seek | Service / 纯 Dart command router | ✅ | 同上 | 内存时长 |
| `resonance.media-session.transition.keeps-session-alive-between-tracks` | 自动切歌的短暂间隙必须临时发布 `loading + playing`，防止会话被提前清空；新曲目加载完成或失败后必须结束保活并发布真实状态 | Service / 纯 Dart projection | ✅ | 同上 | 内存播放状态序列 |
| `resonance.media-session.session-termination.revokes-late-commands` | 会话终止后，播放、暂停、切歌和 seek 的迟到系统命令均不得到达业务回调或恢复旧曲目 | Service / 纯 Dart command router | ✅ | 同上；`test/features/resonance/application/player_session_lease_test.dart` | 无 |
| `resonance.media-session.android-notification-and-coloros-surface` | Android 前台媒体服务、系统下拉栏/锁屏卡片、封面/按钮展示、耳机媒体键、切 Unity 后后台存活及 ColorOS 通知/省电策略下的行为 | Android instrumentation / Patrol 辅助 + 人工真机回归 | ⏸️ | 不纳入普通 `flutter test` | Android/ColorOS 真机、真实可播放音频、已授予通知权限 |
| `resonance.media-session.notification-permission.checks-disabled-state` | 播放开始前正确识别应用级通知、Android 13+ `POST_NOTIFICATIONS` 以及 `com.omao.audio` 通知频道状态；通知已开启、应用通知关闭、权限拒绝、频道关闭分别得到正确结果 | Android native / MethodChannel + 真机回归 | ⬜ | `test/features/resonance/application/notification_permission_bridge_test.dart`；Android instrumentation | Android 13+ 与 Vivo 真机；可切换应用通知和通知频道 |
| `resonance.media-session.notification-permission.prompts-with-overlay-style` | 通知状态不可用时，首次播放触发与控制器悬浮窗权限弹窗同款的引导弹窗；标题、说明、“去系统设置”和“暂不开启”按钮及无障碍语义正确 | Widget / Provider | ⬜ | `test/features/resonance/presentation/android_notification_permission_sheet_test.dart` | Provider override；模拟通知权限关闭 |
| `resonance.media-session.notification-permission.opens-app-settings` | 点击“去系统设置”关闭引导弹窗，并通过 Android 原生桥接跳转当前 OMAO 的通知设置页；不误跳转悬浮窗或应用详情页 | Android instrumentation / MethodChannel + 人工真机回归 | ⬜ | `test/features/resonance/application/notification_permission_bridge_test.dart`；Android instrumentation | Vivo/Android 真机；系统设置可用 |
| `resonance.media-session.notification-permission.dismiss-keeps-playback` | 通知权限关闭时点击“暂不开启”仍继续当前播放；MediaSession active、播放状态、媒体元数据、系统媒体控制和 Android 原生媒体通道均不因弹窗结果改变 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 内存播放事件；真实可播放音频；通知权限关闭 |
| `resonance.media-session.notification-permission.prompts-once-per-session` | 同一 `PlayerStateNotifier` 生命周期内，只要通知权限提示弹出过，后续播放/暂停/系统播放命令不得重复弹出；临时防重复变量不承担跨重启持久化 | Provider / Widget | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart` | 模拟多次播放命令；通知权限关闭 |
| `resonance.media-session.notification-permission.suppression.survives-app-restart` | 用户选择“不再提醒”后，在账号、App 版本和通知权限均未变化的情况下重启 App；重新开始播放时不得再次弹出通知权限提示，且后台播放和媒体控制正常 | Storage / Provider + 真机回归 | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart`；真机回归 | SharedPreferences 持久数据；新 Storage 实例模拟重启 |
| `resonance.media-session.notification-permission.checks-on-every-playback` | 每次开始播放都重新检查通知权限；临时防重复变量只能抑制弹窗，不能跳过“权限已开启时清除持久抑制记录”的检查 | Provider / Service | ✅ | `test/features/resonance/application/player_notification_permission_test.dart` | MethodChannel fake；多次播放；通知状态为已开启 |
| `resonance.media-session.notification-permission.suppression.scopes-account` | 账号 A 选择“不再提醒”后，账号 B 在相同版本、相同通知权限状态下仍正常显示权限提示；切回账号 A 才使用 A 的抑制状态 | Storage | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart` | SharedPreferences fake；账号 A/B；版本固定 |
| `resonance.media-session.notification-permission.suppression.expires-on-version-change` | 账号 A 在旧版本选择“不再提醒”后，App 版本或 build number 变化时，旧抑制记录不得继续生效；新版本重新显示权限提示 | Storage / Service | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart` | SharedPreferences fake；可注入旧/新版本 |
| `resonance.media-session.notification-permission.suppression.clears-when-enabled` | 账号 A 选择“不再提醒”后，只要任意一次权限检查发现通知已开启，就清除抑制记录；随后再次关闭通知权限，下次播放必须重新弹窗 | Storage / Provider | ✅ | `test/features/resonance/application/player_notification_permission_test.dart`；`notification_permission_prompt_storage_test.dart` | MethodChannel fake；SharedPreferences fake；开启状态 |
| `resonance.media-session.notification-permission.checkbox.persists-only-explicit-choice` | 首次引导默认未勾选；用户勾选“不再提醒”并点击任一关闭弹窗操作后返回显式选择结果；持久化写入由 Storage 测试覆盖 | Widget / Storage | 🟡 | `test/features/resonance/presentation/android_notification_permission_sheet_test.dart`；`notification_permission_prompt_storage_test.dart` | Widget tester；SharedPreferences fake |
| `resonance.media-session.notification-permission.return-confirmation.republishes-notification` | 用户从系统设置返回后显示“确认通知权限”；点击“已打开通知权限”且权限确实开启时清除抑制记录，并强制重发当前播放状态，使通知栏/系统播放组件立即挂载 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 正在播放的真实音频；权限关闭→开启；Vivo/Android 真机 |
| `resonance.media-session.notification-permission.suppression.never-blocks-playback` | 选择“不再提醒”、关闭弹窗或未授予通知权限时，后台音频、MediaSession、锁屏控制、系统媒体命令和 Android 原生媒体通道均保持可用 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 内存播放事件；真实可播放音频；通知权限关闭 |


---

<br>
<br>

## 七、蓝牙

### 7.1 蓝牙仲裁

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `signal.mode.sync-to-preset.stops-sync-and-clears-sync-strength` | 同步共鸣有非零强度时，开启预设强度必须停止同步、清零同步强度，并启动预设播放器 | Provider / 状态机 | ✅ | `test/features/resonance/application/signal_mode_notifier_test.dart` |
| `signal.mode.preset-to-sync.stops-preset-and-clears-preset-strength` | 预设有非零强度时，开启同步共鸣必须停止预设播放器、清零预设强度，并保留新的同步强度 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.audio-playback-only-controls-sync-mode` | 音频播放/暂停仅在同步共鸣模式下恢复/暂停同步服务，预设模式不受影响 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.automatic-playback-events-keep-strengths-off` | 初始关闭状态下，音频引擎自动播放/暂停事件不得开启预设或同步共鸣强度、启动预设播放器或恢复同步服务 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.background-keeps-active-output` | App 收到后台生命周期事件时，预设或同步共鸣不因生命周期本身停止；后续发送仍保持当前授权来源与最新强度 | Widget + Provider + fake BLE | ✅ | 同上 |
| `signal.mode.bluetooth-stop.never-restores-preset-strength-automatically` | 蓝牙停止后，预设强度被清零、播放器停止；音频等自动状态变化不得重新开启预设强度或输出 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.bluetooth-stop.never-restores-sync-strength-automatically` | 蓝牙停止后，同步共鸣强度被清零、同步服务停止；后续音频播放状态变化不得恢复同步强度或输出 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.story-exclusive.clears-output-and-blocks-user-input` | 进入剧情立即清零并停止既有输出；剧情独占期间拒绝预设和同步共鸣的强度写入；退出后恢复用户原先选择的模式上下文，但绝不恢复旧强度 | Provider + 仲裁器 | ✅ | 同上；`test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `story-exclusive-control.rejects-other-sources-before-first-story-packet` | 剧情进入独占到 Unity 首包到达前，预设和同步共鸣的遗留信号均不得恢复输出 | 单元 / 仲裁器 | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `authorized-source.rejects-unexpected-higher-source` | 已由协调器授权预设或同步来源后，未获当前授权的其他来源不能抢占；切换授权会先发送停止信号 | 单元 / 仲裁器 | ✅ | 同上 |
| `unauthorized-source.cannot-start-output-before-authorization` | 协调器尚未授权时，任何普通来源的信号均被拒绝，不启动发送器或产生输出 | 单元 / 仲裁器 | ✅ | 同上 |
| `controller.mode.resonance-leaves-controller-defaults-and-intensities-off` | 当前为同步共鸣时进入控制器，两个频道仍显示各自默认选中波形，但摇摆、震动强度均为 0，不启动预设输出 | Provider / 状态机 | ✅ | 同上 |
| `controller.screen.strength-change-activates-preset-mode` | 当前为同步共鸣时，在控制器页打开任一电机强度，必须停止同步、清零同步强度，并切换为预设输出 | Provider / 状态机 | ✅ | 同上 |
| `resonance.player.preset-strength-change-activates-preset-mode` | 当前为同步共鸣时，在共鸣页切到预设并打开任一电机强度，必须停止同步、清零同步强度，并使用全局已选预设输出 | Provider / 状态机 | ✅ | 同上 |
| `controller.waveform.story-lock-exposes-disabled-hint` | 剧情独占时，控制器强度滑杆必须禁用，并向辅助功能暴露不可操作原因 | Widget / Semantics | ✅ | `test/features/controller/presentation/controller_setting_card_test.dart` |
| `resonance.signal-mode.story-lock-disables-all-segments` | 剧情独占时，共鸣页关闭、同步共鸣、预设三个模式入口必须全部禁用，并具备稳定语义标识 | Widget / Semantics | ✅ | `test/features/resonance/presentation/signal_mode_toggle_test.dart` |
| `story.entry.interrupts-preset-before-first-story-signal` | 从预设波形进入剧情选择/剧情会话时，路由事件即清零预设、停止预设输出并授予剧情独占；不等待 Unity 首包 | Story service | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.exit.unity-request-releases-exclusive-control` | Unity 发出 `requestExit` 后，Flutter 切回自身界面但不回发退出消息；剧情仲裁独占与授权必须释放 | Story service + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.flutter-return-releases-exclusive-control` | Flutter 主动返回时，向 Unity 发送 `exitScene`、切回 Flutter，并释放剧情仲裁独占与授权 | Story service + fake BLE 仲裁器 | ✅ | 同上 |
| `signal.mode.non-story-navigation-keeps-active-output` | 预设或同步共鸣输出中进入任意非剧情页面，不得切换模式、清零强度或停止当前蓝牙输出 | Widget + Provider + fake BLE | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |


### 7.2 蓝牙功能测试


| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.gatt-queue.cancel-pending-preserves-active` | 断开/销毁取消排队命令时，排队命令以 `GattCommandCancelled` 完成、正在执行的命令不被中断，随后队列仍可继续接受新命令 | Service | ✅ | `test/core/bluetooth/gatt_command_queue_test.dart` |
| `core.bluetooth.gatt-queue.failure-releases-next-command` | 单个 GATT 命令异常后，异常正确透出，后续已排队命令仍按顺序执行，不会永久占用队列 | Service | ✅ | 同上 |
| `core.bluetooth.sender.disconnected-sends-latest-after-ready` | 链路未就绪时，非 idle 周期信号不调用底层写入；恢复可写后才在后续 tick 继续发送最新信号 | Service + fake transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.idle-without-link.stops-without-write` | 已无物理链路时收到 idle 信号，不尝试写入且立即停止定时发送，避免后台空转 | Service + fake transport | ✅ | 同上 |
| `core.bluetooth.sender.slow-write.sends-latest-next-tick` | 前一包慢写期间更新强度/波形时不重叠写入；写完成后的下一 tick 必须编码并发送最新信号 | Service + fake transport | ✅ | 同上 |
| `core.bluetooth.connection.write-payload.rejects-without-ready-path` | 无连接或无写特征时 `writePayload` 返回 `false` 且不调用平台；普通帧在 GATT 忙时丢弃，idle 安全帧可排队等待当前写入完成 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.signal-recovery.requires-user-intent` | 初始未连接且不存在本次进程内的用户连接意图时，信号恢复检查必须返回 `false`，不得调用平台 `connect` 或自行开始重连 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.disconnect-notice.shows-on-flutter-surfaces` | BLE 状态由 `ready` 跃迁至 `disconnected` 时，根级监听器必须在当前 Flutter 页面根 Overlay 显示一次“蓝牙已断开”，不依赖控制器页是否已挂载 | Widget + fake BLE manager | ✅ | `test/shared/widgets/bluetooth_disconnect_notice_listener_test.dart` |
| `core.bluetooth.disconnect-notice.suppresses-while-unity-visible` | Unity 原生界面正在前台时发生同一断开跃迁，根级 Flutter 提示不得创建；Unity 内提示由原生/Unity 层负责 | Widget + fake BLE manager + Unity 可见状态 | ✅ | 同上 |
| `core.bluetooth.scan-empty-notice.shows-on-flutter-surfaces` | 控制器扫描超时产生“未搜索到设备”信息时，根级监听器必须在当前 Flutter 页面根 Overlay 显示一次，不依赖发起扫描的控制器页是否仍挂载 | Widget + mutable connection flow | ✅ | `test/features/controller/presentation/controller_connection_notice_listener_test.dart` |
| `core.bluetooth.scan-empty-notice.suppresses-while-unity-visible` | Unity 原生界面正在前台时发生同一扫描超时，信息必须被消费但不得创建 Flutter 提示；Unity 内反馈由原生/Unity 层负责 | Widget + mutable connection flow + Unity 可见状态 | ✅ | 同上 |
| `core.bluetooth.connection.normal-write.drops-while-busy-safety-queues` | 无连接或无写特征时 `writePayload` 返回 `false` 且不调用平台；普通帧在 GATT 忙时丢弃，idle 安全帧可排队等待当前写入完成 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.disconnect.cancels-queued-safety-stop` | 断开或 dispose 时取消尚未执行的安全停止写；`writePayload` 以 `false` 返回，不向调用方泄露取消异常 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.stale-disconnect.preserves-new-ready-session` | 重连/断开后，旧连接代数残留的平台断开事件不得覆盖新会话状态，也不得把旧特征继续用于写入 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.discovery-failure.cleans-session` | 服务发现或必需写特征缺失时，主动断开物理链路、清空特征和当前设备，并最终发布 `disconnected` | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.write-failure.rediscovers-signal-path` | 连续三次写失败且平台链路仍在时进入 degraded 并串行重发现；连续恢复达到当前用户连接意图的次数上限后清除意图并断开 | Connection manager + fake platform BLE + fake clock | ✅ | 同上 |
| `core.bluetooth.connection.recovery.respects-user-intent-limit` | 连续三次写失败且平台链路仍在时进入 degraded 并串行重发现；连续恢复达到当前用户连接意图的次数上限后清除意图并断开 | Connection manager + fake platform BLE + fake clock | ✅ | 同上 |
| `core.bluetooth.connection.user-disconnect.blocks-stale-reconnect` | 用户主动断开后清除内存连接意图；随后旧平台断开事件不得触发自动重连 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.scan.filters-deduplicates-and-cleans` | fake 扫描结果仅保留目标名称设备、按设备 id 去重并更新 RSSI；订阅取消、扫描结束及错误时均取消订阅、停止扫描并关闭流 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.scan.error-stops-and-propagates` | fake 扫描错误后停止活跃扫描，并将原始错误透出给调用方 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.device-info.reads-notifies-and-merges` | 设备信息特征的首次读取和后续通知正确解析电量、名称、档位、模式、剩余时间和控制源，并以增量合并形式发布 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.platform-options.preserve-connect-scan-write` | 管理器经适配器发起连接时固定传 `autoConnect: false` 与 15 秒超时；扫描传入调用方 timeout 与 Android 定位参数；写入按特征 `writeWithoutResponse` 属性选择模式 | Connection manager + recording fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.reconnect.cancels-stale-subscriptions` | 断开或重连后，旧信号通知、设备信息通知和旧特征流不得再更新当前会话数据 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.connection.operation-timeout.releases-queue-and-degrades` | 服务发现、读、订阅或写入超时后，队列不被永久占用；必需通路失败清理会话，可选设备信息失败不阻断可写连接 | Connection manager + fake platform BLE + fake clock | ✅ | 同上 |
| `core.bluetooth.connection.recovery.shares-inflight-operation` | 多次并发调用 `ensureReadyForSignals()` 时共用同一次恢复，不重复服务发现或并发重连 | Connection manager + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.platform-adapter.scan.forwards-plugin-options` | 真实 adapter 经 `flutter_blue_plus` 静态 API 发起扫描时，插件平台收到预期的 Android 定位选项及默认扫描设置；停止扫描也只转发一次 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | `test/core/bluetooth/ble_platform_adapter_contract_test.dart` |
| `core.bluetooth.platform-adapter.gatt.forwards-device-characteristic-requests` | 真实 adapter 的连接、服务发现、写入、通知与读取经 `flutter_blue_plus` 到达插件平台时，保留 remoteId、语义等价的 GATT UUID、payload、`withoutResponse` 和通知 enable 参数 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | 同上 |
| `core.bluetooth.platform-adapter.failure.propagates-plugin-error` | 插件平台扫描调用抛错时，adapter Future 原样以该错误完成，不吞掉或改写异常 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | 同上 |
| `core.bluetooth.platform-adapter.transient-state.ignores-disconnect` | 平台若异常发出 `connecting` / `disconnecting` 过渡状态，不得被适配器映射为断链；只有明确 `disconnected` 才触发会话清理 | Adapter + mock plugin stream | ✅ | `test/core/bluetooth/ble_platform_adapter_test.dart` |
| `core.bluetooth.hardware.scan-connect-discover` | 在已开启蓝牙、已授权权限的真机上扫描到目标外设，选择后连接并发现写特征；验证 Android/iOS 系统限制和实际 UUID | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 真机回归清单 |
| `core.bluetooth.hardware.write-and-stop` | 真机连接后改变摇摆/震动强度、切换波形并归零，确认设备实际响应且最终停止包生效；覆盖 `writeWithoutResponse` 的固件兼容性 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 同上 |
| `core.bluetooth.hardware.link-loss-and-recovery` | 外设关机、离开范围或 App 前后台切换导致链路丢失后，界面归零；仍有用户连接意图时按上限恢复，主动断开时绝不重连 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 同上 |
| `core.bluetooth.hardware.adapter-off-and-permission-denied` | 蓝牙关闭、权限拒绝/撤销及恢复后，扫描给出可恢复错误，不残留扫描或连接会话 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 同上 |

### 7.3 其他

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.resonance.preset-state.controller-to-player-panel` | 控制器页已选定摇摆、震动预设并以非零强度播放时，进入共鸣模块及展开其底部设备控制面板，均必须直接展示“使用预设”及两个频道相同的名称、选中项和强度档位；两个动作都不得重置强度、切换为同步共鸣或重启预设播放器 | Widget + Provider + fake BLE | ✅ | `test/features/resonance/presentation/preset_cross_surface_consistency_test.dart` |
| `controller.resonance.preset-state.player-panel-to-controller` | 在共鸣模块的“使用预设”中分别选择摇摆、震动的已配置常用波形并调整强度后，进入控制器页必须选中同一对常用槽位、保持同一强度档位，且输出所用波形不变 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.resonance.preset-candidates.matches-favorite-slots` | 共鸣模块“使用预设”的摇摆、震动候选必须严格等于各频道 `favorite_slots` 所关联的有效波形；未加入常用配置的波形不得展示或被选择 | Widget + Provider | ✅ | 同上 |
| `controller.resonance.preset-state.channels-remain-independent` | 跨模块同步时摇摆与震动必须独立：只修改一个频道的波形或强度，另一频道的波形、强度和当前输出不得被覆盖或清零 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.resonance.preset-state.cross-surface-observation-preserves-output` | 预设正在输出时，在控制器页与共鸣模块之间往返查看预设设置，授权来源保持 `preset`、强度和选中波形保持不变，且不会额外产生模式切换的停止包 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.selection-is-shared-between-controller-and-resonance` | 用户当前使用预设时，在控制器页或共鸣页切换选中波形后，另一页面读取同一摇摆/震动选中波形与所在常用页 | Provider / 全局状态 | ✅ | `test/features/resonance/application/signal_mode_notifier_test.dart` |


### 备注：仲裁实现

协调职责收敛在 `SignalModeNotifier`：它持有实际输出模式 `off | preset | resonance | story`，并额外保存用户最近选择的 `requestedMode`。剧情期间实际模式为 `story`；退出剧情后只恢复用户的界面模式上下文，不恢复先前非零强度或蓝牙输出。

```text
UI 手动强度操作 / 音频播放状态 / 剧情桥接事件
                    │
                    ▼
          SignalModeNotifier
          ├─ 切换模式时停止旧引擎、清零旧强度
          ├─ 授权 preset / resonance / none
          └─ 进入、退出 story 独占
                    │
                    ▼
WaveformPlayerService / SignalSyncService / StoryBridgeService
                    │
                    ▼
          BleSignalArbitrator
          ├─ 只接受当前已授权来源的普通信号
          ├─ story 独占时只接受 story 信号
          └─ 交接、释放时下发安全停止信号；断链时停止发送器
                    │
                    ▼
             BleSignalSender
             └─ 定时、串行地编码并写入 BLE
```

仲裁逻辑：普通 `preset`、`resonance` 信号在未被 `SignalModeNotifier` 显式授权时一律拒绝；剧情通过显式独占覆盖其他来源。因此，遗留定时器或旧调用方不能在模式交接后抢回蓝牙控制权。

核心行为如下：

| 事件 | 结果 |
|---|---|
| 在任一页面选择预设波形 | 更新全局 ControllerState，两个页面看到相同选中项；不自动启动输出 |
| 控制器页打开任一强度 | 统一切到 preset；停止同步共鸣；同步共鸣强度归零；预设开始输出 |
| 共鸣页开启同步共鸣任一强度 | 统一切到 resonance；停止预设播放器；预设强度归零；音频播放时开始同步输出 |
| 同步共鸣暂停/播放 | 仅在 resonance 模式下暂停/恢复同步蓝牙信号 |
| 共鸣页切到预设后开启强度 | 同上，进入 preset，使用全局已选预设 |
| 进入剧情页面/Unity 场景 | 立即停止预设或同步共鸣，清零其强度；剧情取得独占发送权，等待 Unity 剧情信号 |
| 剧情未结束时 | 预设、同步共鸣的任何提交都不应改变实际蓝牙输出 |
| 普通页面跳转 | 不改变当前控制模式、不停止蓝牙 |
| 进入后台 | 不因生命周期事件主动停止蓝牙；是否能持续由真机后台回归验证 |

生产入口已经统一使用 `SignalModeNotifier` 的 `setPresetSwingIntensity`、`setPresetVibrationIntensity`、`setResonanceSwingIntensity`、`setResonanceVibrationIntensity` 和 `enterStoryControl` / `exitStoryControl`；UI 不直接启动另一类引擎或直接授权蓝牙来源。`ControllerStateNotifier` 与共鸣强度状态仍是底层状态写入者，但模式交接由上述入口先完成。

主要边界与安全行为：

- 控制器页、共鸣页“使用预设”和后台悬浮控件修改非零预设强度时，均先切换到 `preset`，停止同步共鸣并清零同步强度。
- 共鸣页修改非零同步强度时，均先切换到 `resonance`，停止预设播放器并清零预设强度；音频播放/暂停仅在该模式下恢复/暂停同步发送。
- 两处预设界面复用 `ControllerStateNotifier` 的选中波形与强度；进入或展开共鸣控制面板本身不切换模式、不重启播放器。
- `StoryBridgeService` 进入 Unity 菜单或场景前调用 `enterStoryControl`：立即停止预设/同步、清零强度，并在 Unity 首包之前建立 `story` 独占。Unity `requestExit` 或 Flutter 主动返回时调用 `exitStoryControl` 释放独占。
- 蓝牙断开或降级时，仲裁器停止发送；信号模式清零为 `off`，同步服务停止。连接恢复不会重放旧的非零信号。
- 无用户连接意图时，信号恢复检查不得自行发起蓝牙连接；刚连接后也维持强度为 0，只有用户手动操作或剧情内信号才可开始输出。


---

## 八、Flutter 侧剧情宿主（不含 Unity 内部）

### 备注：flutter通信实现

Flutter 与 Unity 通过 `com.omao/unity` MethodChannel 通信：`UnityBridge` 将 Flutter 发出的 `UnityMessage` 作为 JSON 交给原生 `sendToUnity`，并把原生回调 `onUnityMessage` 解析后广播给订阅者。原生 Android/iOS 层负责 Unity 引擎初始化、显示/隐藏 Unity 窗口和消息转发；Flutter 不直接管理 Unity 场景内容。

`StoryBridgeService` 是 Flutter 侧的业务桥：进入菜单或指定剧情时先初始化引擎、暂停共鸣音频、进入剧情蓝牙独占并显示 Unity；指定剧情还会同步进度并依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 和缓存的蓝牙状态。它还处理 Unity 回传的退出、蓝牙信号/开关、进度、章节完成、剧情完成、下一剧情和 Unity 就绪等事件。

### 8.1 通信 Bridge 及基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.platform.unity-message.roundtrips-json` | `UnityMessage` 的 type 与 data 经 JSON 序列化/反序列化后保持一致 | Unit | ✅ | `test/core/platform/unity_message_test.dart` |
| `core.platform.unity-bridge.forwards-valid-channel-message` | 原生 `onUnityMessage` 的合法 JSON 被解析并广播；Flutter 发送消息时以正确的 MethodChannel 方法和 JSON 负载转发 | Adapter + mock MethodChannel | ✅ | `test/core/platform/unity_bridge_test.dart` |
| `core.platform.unity-bridge.send.failure-is-contained` | `sendToUnity` 的 MethodChannel 抛错时调用 Future 仍完成，既有 Unity 入站消息订阅可继续接收后续消息 | Adapter + mock MethodChannel | ✅ | 同上 |
| `core.platform.unity-bridge.contains-malformed-or-unknown-message` | 原生回调携带非 JSON、非字符串或未知 type 时，不令 Flutter 崩溃或关闭正常消息流；未知业务 type 不得造成状态写入 | Adapter + mock MethodChannel + Service | ✅ | `test/core/platform/unity_bridge_test.dart`；`test/features/story/application/story_bridge_service_test.dart` |
| `core.platform.native-bridge.show-hide.failure-degrades` | 切入 Unity 或切回 Flutter 的原生通道失败时，剧情服务返回可恢复错误并清理剧情独占，不残留活动剧情控制状态 | Service + mock MethodChannel | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.entry.gate.refreshes-remote-verification-before-device-history` | 入场先请求服务端实名认证状态，认证通过后才查询远程 `/userDevices/me` 连接历史 | Widget + fake Notifier/Provider | ✅ | `test/features/story/application/story_entry_gate_test.dart` |
| `story.entry.gate.blocks-before-device-history-when-remote-verification-is-not-approved` | 服务端认证未通过时阻止 Unity 入场，且不得请求设备历史接口 | Widget + fake Notifier/Provider | ✅ | 同上 |
| `story.entry.gate.blocks-when-remote-device-history-is-empty` | 服务端成功返回空设备历史时阻止进入，不能被本地绑定记录绕过 | Widget + fake Provider | ✅ | 同上 |
| `story.entry.gate.uses-local-binding-only-when-device-history-request-fails` | 仅远程设备历史请求异常时允许本地 active binding 兜底；正常空响应不可兜底放行 | Widget + fake Provider | ✅ | 同上 |
| `story.screen.direct-route-runs-remote-verification-and-device-history-gates` | 直达 `/story` 路由仍依次完成远程实名认证与远程设备历史校验，二者通过后才启动 Unity | Router/Widget + fake Unity bridge/Provider | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.entry.menu-initializes-pauses-and-enters-exclusive-control` | 打开 Unity 剧情菜单时按“初始化引擎 → 暂停共鸣音频 → 进入剧情独占 → 显示 Unity”执行；Unity 首包前不允许旧来源恢复输出 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.entry.scene-bootstrap-sends-progress-and-cached-bluetooth-state` | 直接进入指定剧情时，完成进度同步后依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 及缓存的蓝牙状态；消息包含角色、场景、剧情、权限和检查点合同 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.entry.init-or-show-failure-releases-exclusive-control` | Unity 初始化或显示失败时，向调用方返回可恢复错误；不保留活动剧情会话或剧情蓝牙独占 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.unity-request-releases-exclusive-control` | Unity 发出 `requestExit` 后切回 Flutter、不回发 `exitScene`，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.flutter-return-releases-exclusive-control` | Flutter 主动返回时向 Unity 发送 `exitScene`、切回 Flutter，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.bridge.bluetooth-state-and-toggle-stay-synchronized` | Flutter 连接状态变化及 Unity `unityReady` 后，Unity 收到缓存的 `bluetoothState` 与 `bluetoothToggle`；Unity 关闭蓝牙时释放剧情来源，后续有效剧情信号可恢复转发 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `core.platform.activity-lifecycle.native-owned` | Android/iOS Activity 前后台切换与返回手势分发由原生宿主负责；Flutter 仅消费桥接后的结果 | Patrol + 原生测试/人工真机回归 | ⏸️ | `android/`、`ios/`、Patrol 真机回归 |
| `core.platform.unity-surface-lifecycle.native-owned` | Unity Surface 创建、销毁、恢复和跨 Activity 复用由原生 Unity 宿主负责 | Android/iOS 原生测试 + 人工真机回归 | ⏸️ | `android/`、`ios/`、Unity 工程 |
| `core.platform.native-resource-release.native-owned` | Unity 引擎、Surface、音频及 Android/iOS 原生资源的最终释放由宿主层验证 | Android/iOS 原生测试 + 内存/生命周期真机回归 | ⏸️ | 同上 |
| `story.bridge.unity-ready-prepares-one-ble-session-per-visit` | 同一次 Unity 显示会话中，`showUnity` 与 `unityReady` 重复触发时只共享一次成功的 BLE 就绪准备；失败后允许后续重试 | Provider + fake native bridge + fake BLE | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.unity-ready.processes-before-account-session` | `unityReady` 属于 Unity 生命周期消息；账号 session 尚未激活时仍应完成当前 Unity visit 的 BLE 就绪准备 | Provider + fake native bridge + fake BLE | ✅ | 同上 |
| `story.bridge.startup.defers-user-storage-service` | App 根部创建常驻 Unity 入站监听时，不得提前创建依赖用户数据库的剧情 service；用户存储仍为 `AsyncLoading` 时协调器必须可安全创建 | Provider + mock MethodChannel | ✅ | 同上 |
| `story.bridge.config-ready.publishes-account-progress` | 活跃账号会话收到 Unity `configReady` 后，协调器常驻监听并为目录全部剧情依次发送 `userProgress` 与 `restoreUnlockProgress`，不依赖剧情页面是否已创建 | Provider + mock MethodChannel + fake Repository | ✅ | 同上 |
| `story.bridge.account-session.progress-request.suppresses-when-inactive` | 匿名或终止中的会话收到 Unity `requestUserProgress` 时，协调器不得向 Unity 发送任何账号剧情进度消息 | Provider + mock MethodChannel + fake Repository | ✅ | 同上 |
| `story.bridge.account-session.termination.blocks-inflight-publish` | Unity 请求进度后，若服务端同步尚未返回账号会话已终止，旧会话 continuation 不得发送 `userProgress` 或 `restoreUnlockProgress` | Provider + mock MethodChannel + 可控 fake Repository | ✅ | 同上 |
| `story.bridge.app-root.keeps-coordinator-subscribed-before-story-route` | 挂载真实 `OmaoApp` 后、剧情路由尚未创建时，根 Widget 必须创建常驻 Unity 协调器；移除根部 `watch` 时测试失败 | App/Widget + mock Router + fake Unity bridge | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.storage-transition.rebuilds-coordinator-without-ref-lifecycle-error` | `UserStorage` 从 `AsyncLoading` 变为可用时，持续监听的协调器安全重建；不得触发 `requiredValue` 或 Riverpod dependency-change 断言 | Provider + 可控 UserStorage + mock MethodChannel | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.storage-transition.active-session-config-ready-is-not-lost` | storage 尚为 `AsyncLoading` 时先收到非可重放 `configReady`，随后 storage/session 就绪后必须完整发送 `userProgress` 与 `restoreUnlockProgress` | Provider + 可控 UserStorage + mock MethodChannel + fake Repository | ✅ | 同上 |
| `story.bridge.account-switch.old-session-cannot-publish-into-new-session` | A 账号的进度同步尚未完成时切换到 B，A 的异步 continuation 不得发送；B 的后续请求仍可发送当前会话进度数据 | Provider + mock MethodChannel + 可控 fake Repository | ✅ | 同上 |
| `story.bridge.config-ready-is-idempotent-per-unity-visit` | 同一 Unity visit 重复收到 `configReady` 时只执行一次完整同步，不得并发交错、半套发送或重复上传 | Service + fake Unity bridge + fake Repository | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.bridge.service-recreation.does-not-double-subscribe-or-double-publish` | Provider 因用户存储状态变化重建后，同一条 Unity 入站消息只被一个有效协调器消费，不得双订阅或双份推送进度 | Provider + 可控 UserStorage + mock MethodChannel + fake Repository | ✅ | 同上 |
| `story.bridge.send-failure-does-not-stop-later-progress-sync` | 一次 `sendToUnity(userProgress)` 原生通道失败后，后续 `requestUserProgress` 仍能完成进度及解锁信息同步 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.progress-payload.contract-for-every-catalog-story` | 对剧情目录的每个 story 校验 `userProgress`、`restoreUnlockProgress` 的 type、必填字段、数据类型、storyId 映射及检查点顺序合同 | Service + fake Unity bridge + fixture Repository | ✅ | 同上 |
| `story.bridge.inbound-message-contract.dispatches-every-supported-type` | 表驱动遍历每个 `UnityToFlutterMessages` 已声明 type，均可安全进入分发；未知 type 安全忽略且不产生额外业务输出 | Service + fake Unity bridge + fake Repository | ✅ | `test/features/story/application/story_bridge_service_test.dart` |


| `story.bridge.config-ready-and-request-progress-publish-correct-scope` | Unity `configReady` 或 `requestUserProgress` 时，有活动剧情则始终推送该剧情进度；仅菜单态按请求的 `storyId` 推送，不混入其他剧情 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.progress-events-persist-and-invalidate-correctly` | `sectionComplete`、`checkpointReached`、`checkpointProgress`、`storyComplete` 分别保存本地进度/检查点、触发对应缓存失效，并在上传失败时保留本地可恢复状态 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.request-next-story-transitions-without-dropping-session` | Unity 请求下一剧情时，Flutter 按目录解析下一项、释放上一段剧情信号、同步新进度并发送新 `enterScene`；无下一项或未知当前项时不退出 Unity、不误改会话 | Service + fake Unity bridge + fake Repository + fake BLE 仲裁器 | ✅ | 同上 |
| `story.screen.request-exit-pops-once-via-coordinator` | Unity `requestExit` 由常驻 coordinator 消费并完成剧情/BLE 清理，剧情页只响应 Flutter 退出事件并返回一次；页面销毁后不再重复 pop 或发送 `exitScene` | Widget + fake bridge + coordinator | ✅ | `test/features/story/presentation/story_screen_test.dart` |

Unity 场景、Live2D、Timeline、Unity 脚本和 Unity 内消息后的实际画面为 ⏸️。


### 8.2 业务逻辑测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.signal.protocol.encodes-timing-fields` | 剧情信号的 swing=14、vibration=15、duration=`0x1234`、delay=100 必须编码为 `[14, 15, 0x12, 0x34, 100]`，保持字节级协议兼容 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_protocol_golden_test.dart` |
| `story.entry.scene-bootstrap-sends-progress-and-cached-bluetooth-state` | 直接进入指定剧情时，完成进度同步后依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 及缓存的蓝牙状态；消息包含角色、场景、剧情、权限和检查点合同 | Service + fake Unity bridge + fake Repository | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.bridge.story-entered-restores-progress-for-menu-entry` | Unity 从菜单进入已知剧情并发送 `storyEntered` 时，Flutter 建立正确会话、同步服务端进度并回传两种解锁进度消息 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.config-ready-and-request-progress-publish-correct-scope` | Unity `configReady` 或 `requestUserProgress` 时，有活动剧情则始终推送该剧情进度；仅菜单态按请求的 `storyId` 推送，不混入其他剧情 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.progress-events-persist-and-invalidate-correctly` | `sectionComplete`、`checkpointReached`、`checkpointProgress`、`storyComplete` 分别保存本地进度/检查点、触发对应缓存失效，并在上传失败时保留本地可恢复状态 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.request-next-story-transitions-without-dropping-session` | Unity 请求下一剧情时，Flutter 按目录解析下一项、释放上一段剧情信号、同步新进度并发送新 `enterScene`；无下一项或未知当前项时不退出 Unity、不误改会话 | Service + fake Unity bridge + fake Repository + fake BLE 仲裁器 | ✅ | 同上 |
| `story.screen.request-exit-pops-once-via-coordinator` | Unity `requestExit` 由常驻 coordinator 消费并完成剧情/BLE 清理，剧情页只响应 Flutter 退出事件并返回一次；页面销毁后不再重复 pop 或发送 `exitScene` | Widget + fake bridge + coordinator | ✅ | `test/features/story/presentation/story_screen_test.dart` |


---


<br>
<br>

## 九、其他测试


### 9.1 通用组件 OmaoAppBar

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `shared.app-bar.back-button.size-is-40` | 默认返回键实际渲染尺寸为 40×40px | Widget | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |
| `shared.app-bar.back-button.left-inset-is-20` | 默认返回键左侧边缘距离页面左侧为 20px，且普通页面不重复覆盖该定位 | Widget/Geometry | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |
| `shared.app-bar.preferred-size-includes-top-padding` | `toolbarHeight` 与 `topPadding` 合并后，组件 `preferredSize` 高度正确 | Widget | ✅ | 同上 |
| `shared.app-bar.renders-default-back-button-and-title` | 默认配置同时渲染标题和默认返回键语义 | Widget/Semantics | ✅ | 同上 |
| `shared.app-bar.can-hide-back-button` | `showBackButton: false` 时保留标题但不渲染返回键语义 | Widget | ✅ | 同上 |
| `shared.app-bar.prefers-custom-leading-and-title-widget` | 自定义 `leading` 和 `titleWidget` 可替换默认内容，且不重复生成默认返回键 | Widget | ✅ | 同上 |
| `shared.app-bar.primary-false.renders-internal-toolbar` | `primary: false` 放入页面 `Column` 时保留标题、返回键语义和 56px toolbar，不额外叠加系统状态栏 inset | Widget | ✅ | 同上 |
| `shared.app-bar.primary-true.keeps-scaffold-app-bar-contract` | 默认 `primary: true` 传给 `Scaffold.appBar` 时，返回键和标题正常渲染，并保留 `preferredSize` 与状态栏承载行为 | Widget | ✅ | 同上 |
| `shared.app-bar.back-style.white-resolves-white-asset` | `OmaoBackStyle.white` 使用白色返回键资源，`OmaoBackStyle.dark` 使用深色返回键资源 | Widget/Asset | ✅ | 同上 |
| `controller.screen.internal-app-bar-keeps-background-fullscreen` | 控制器主页的 toolbar 高度、返回键尺寸与左侧 inset、透明背景和 body 背景透出与迁移约定一致 | Widget/Geometry | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.first-connection.internal-app-bar-keeps-content-below-toolbar` | 首次连接页的 toolbar 高度、返回键尺寸与左侧 inset、透明背景和白色返回键与迁移约定一致 | Widget/Geometry | ✅ | `test/features/controller/presentation/first_connection_screen_test.dart` |
| `resonance.player.top-title.preserves-toolbar-and-spacer` | 播放器 toolbar 高度、透明背景、左右对称限位组件和标题整体居中符合统一布局 | Widget/Geometry + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `resonance.player.top-title.marquee-keeps-metadata-visible` | 播放器歌曲名和艺术家过长时实际顶部标题均能滚动，且标题不覆盖左侧返回键或右侧对称限位区域 | Widget/Geometry + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `resonance.player.cover-title.displays-and-marquees` | 封面模式合集标题正常显示；标题过长时使用 `MarqueeText` 滚动 | Widget + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `shared.app-bar.actions.render-by-state` | `OmaoAppBar.actions` 可按状态显示或隐藏右侧操作；消息列表无标题/无返回键但保留“全部已读”操作；共鸣和资源导入按页面状态显示或隐藏入口 | Widget | ✅ | `test/shared/widgets/omao_app_bar_test.dart`、`test/features/message/message_list_test.dart`、`test/features/resonance/presentation/import_entry_test.dart`、`test/features/resonance/presentation/import_screen_test.dart` |
| `message.list.app-bar.has-actions-without-title-or-back` | 消息列表使用无标题、无返回键的 `OmaoAppBar`，右侧“全部已读”操作可见并可触发 | Widget/Semantics | ✅ | `test/features/message/message_list_test.dart` |
| `shared.app-bar.back-button.preserves-action-and-semantics` | 默认 `OmaoBackButton` 保留点击返回逻辑、label 和 identifier；自定义 `onBack` 时只替换行为，不重复实现返回键外观 | Widget/Semantics | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |

页面重复顶部栏配置属于静态代码审查项，不登记为自动化测试 ID；本次已核对统一页面没有活动的 `leadingWidth`、手写返回键尺寸或重复返回键左侧 padding。


---

<br>
<br>

## 十、清单用例 ID 与源码测试 ID 映射

清单的“目标用例名”是稳定的业务合同 ID；源码可以使用 `group()` 组织测试，或用参数化模板生成测试名，因此两者**不要求完全相同**。CI 校验应将源码的逻辑测试 ID 规范化为“所有 `group` 名称加测试名，以 `.` 拼接”。

自动关联按以下顺序进行：

1. 完全相等；
2. 两者存在至少两个以 `.` 分隔的连续尾部片段相等（例如清单 `core.storage.user-root.switches` 与源码 `core.storage.user-root.user-root.switches` 以 `user-root.switches` 对应）；
3. 源码测试名中的 `$name` 或 `${name}` 视为一个点号片段通配符；参数化模板必须能分别唯一关联至清单的每个展开 ID；
4. 对参数化和测试基础设施，按“10.1 特殊测试登记”声明其有意的结构差异；普通业务测试（包括原子协议/Golden 回归）不得使用例外登记绕过唯一关联。

每个清单 ID 必须最终唯一关联一个源码测试；每个源码测试也必须被一个清单 ID 覆盖，或在清单中明确标注为测试基础设施/不计入业务覆盖。

### 10.1 特殊测试登记

| 类型 | 源码逻辑测试 ID / 模板 | 清单 ID 或覆盖性质 | 测试文件 | 说明 |
|---|---|---|---|
| 参数化测试 | `controller.favorite-slot.save-persists-config-changes.${channel.name}` | `controller.favorite-slot.save-persists-config-changes.swing`、`controller.favorite-slot.save-persists-config-changes.vibration` | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` | `channel.name` 分别展开为 `swing` 与 `vibration`；每个展开用例独立对应清单合同。 |
| 参数化测试 | `core.database.migration.v${version}-to-v14.initializes-controller-cards` | `core.database.migration.v1-to-v14.initializes-controller-cards` 至 `core.database.migration.v7-to-v14.initializes-controller-cards` | `test/core/database/app_database_migration_test.dart` | `version` 依次为 1～7；每个历史迁移边界均在独立真实 SQLite 文件中直接升级并验证 v15 最终控制器目录和双通道可读性。 |
| 测试基础设施 | `support.resources.releases-owned-resources-in-reverse-order` | 不计入业务覆盖 | `test/support/test_support_test.dart` | 验证 `TestResources` 的释放顺序和幂等性。 |
| 测试基础设施 | `support.fake-storage.isolates-user-directories` | 不计入业务覆盖 | 同上 | 验证 FakeUserStorage 为不同用户创建隔离的临时根目录与数据库。 |
| 测试基础设施 | `support.app-harness.mounts-and-unmounts-a-widget` | 不计入业务覆盖 | 同上 | 验证 TestAppHarness 可挂载 widget，并在释放时卸载 widget、释放测试资源。 |
| 测试基础设施 | `support.app-harness.smoke-mounts-minimal-app` | 不计入业务覆盖 | `test/widget_test.dart` | 验证默认 Flutter 测试入口可通过 TestAppHarness 挂载最小 Riverpod/Material 应用。 |
| 测试基础设施 | `fixture.profile.v1.parses-unknown-slots` | 不计入业务覆盖 | `test/fixtures/fixture_profile_test.dart` | 验证 schema v1 profile 解析、未知槽位前向兼容和 expected 字段读取。 |
| 测试基础设施 | `fixture.profile.validation.rejects-unsafe-path-and-checksum` | 不计入业务覆盖 | 同上 | 验证 fixture profile 在解析阶段拒绝逃逸路径和非法 SHA-256。 |
| 测试基础设施 | `fixture.flutter-scenario.resonance-playback.declares-independent-contract` | 不计入业务覆盖 | 同上 | 验证 Flutter `resonancePlayback` 的必需槽、测试路径、用途和字幕 expected 合同；不依赖 Patrol 或真实素材。 |
| 测试基础设施 | `fixture.resonance-playback.prepares-private-imports` | 不计入业务覆盖 | `test/support/resonance_fixture_scenarios_test.dart` | 验证准备器仅从临时 fixture cache 复制到测试私有 imports，建立数据库关联并在资源释放时清理临时目录；不读取真实素材。 |
| 测试基础设施 | `fixture.store.profile.rejects-id-mismatch` | 不计入业务覆盖 | `test/support/fixture_test_store_test.dart` | 缓存 profile 的 id 与配置 profileName 不一致时，拒绝读取槽位。 |
| 测试基础设施 | `fixture.store.scenario.rejects-missing-required-slot` | 不计入业务覆盖 | 同上 | 请求 Flutter fixture 场景时，拒绝缺少必需槽位的 profile。 |
| 测试基础设施 | `fixture.store.profile.rejects-unsafe-path` | 不计入业务覆盖 | 同上 | 在解析缓存文件前拒绝 profile 中的逃逸路径。 |
| 测试基础设施 | `fixture.store.cache.rejects-missing-blob` | 不计入业务覆盖 | 同上 | 拒绝 profile 已声明但 content-addressed cache blob 缺失的 fixture。 |
| 测试基础设施 | `fixture.store.cache.rejects-sha256-mismatch` | 不计入业务覆盖 | 同上 | 拒绝 cache blob 内容与 profile SHA-256 不匹配的 fixture。 |
| 测试基础设施 | `fixture.store.contract.rejects-extension-mismatch` | 不计入业务覆盖 | 同上 | 拒绝不符合 fixture slot 扩展名合同的文件。 |
| 测试基础设施 | `fixture.store.slot.resolves-verified-fixture` | 不计入业务覆盖 | 同上 | 读取单槽 fixture 后验证 source path、内容和 expected 元数据。 |
| 测试基础设施 | `fixture.store.scenario.resolves-immutable-fixtures` | 不计入业务覆盖 | 同上 | 读取多槽场景后验证全部 fixture、expected 元数据及返回对象的不可变性。 |

<br>
<br>

## 备注：日常命令

```bash
# 全量普通测试
flutter test

# 按域运行
flutter test test/core
flutter test test/features/controller
flutter test test/features/resonance

# 静态检查
flutter analyze
```

<br>
<br>
