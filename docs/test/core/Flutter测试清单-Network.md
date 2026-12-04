# Flutter测试清单-Network

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、测试清单


### 2.1 网络基础测试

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
| `core.network.request.serializes-payload` | 请求方法、路径、查询参数和 JSON body 与 API 合同一致；空响应和非法 JSON 明确失败 | Client + fake HTTP | ✅ | 同上 |
| `core.network.error.receive-timeout.maps-display-message` | `DioExceptionType.receiveTimeout` 经 `NetworkException.fromDio` 映射为稳定的连接超时错误码和面向用户的提示文案 | Error mapping | ✅ | `test/core/error/omao_exception_test.dart` |
| `core.network.error.connection-error.maps-display-message` | `DioExceptionType.connectionError` 经 `NetworkException.fromDio` 映射为稳定的连接超时错误码和面向用户的提示文案 | Error mapping | ✅ | 同上 |
| `core.network.error.maps-omao-exception` | HTTP 超时、服务端 msg、业务 code 与未知异常统一转换为可展示的应用错误 | Client/Domain | ✅ | 同上 |
| `core.error.display-maps-known-error` | 已知异常映射为稳定、面向用户的错误提示文案；未知对象有固定兜底提示 | Domain | ✅ | 同上 |
| `core.network.api-base-url.allows-local-url-only-for-debug` | 显式启用时，Debug 构建接受合法的本地 HTTP/HTTPS API 根地址，并规范化尾部 `/`，用于 header mock 真机验证 | Endpoint 配置 | ✅ | `test/core/network/api_endpoints_test.dart` |
| `core.network.api-base-url.release-ignores-local-and-invalid-url` | Profile/Release 构建或非法地址始终回退生产 API 根地址，`omao.sh build release` 不会连接本地 mock | Endpoint 配置 | ✅ | 同上 |
| `core.network.logging.redacts-request-metadata-and-payload` | 请求日志仅输出安全路径、header 存在状态与 payload 结构；Authorization、Cookie、API key、风险扩展、query、请求/响应 body 中的敏感值和用户内容均不得出现 | Interceptor + fake logger | ✅ | `test/core/network/logging_interceptor_test.dart` |
| `core.network.logging.redacts-form-data-and-error-response` | FormData、5xx 响应与 Dio 异常日志仅输出字段/条目数量和状态码，不输出验证码、密码、错误响应内容或 API key | Interceptor + fake logger | ✅ | 同上 |
| `core.network.logging.redacts-transport-error-details` | 网络异常及其底层错误包含敏感数据时，日志只输出异常类型和请求结构摘要，不输出查询参数、请求内容或异常原文。 | Interceptor + fake logger | 🟡（待运行） | 同上 |
| `core.network.auth-interceptor.injects-token` | 本地有 token 时，出站请求自动附带 `satoken` header 与 `Cookie: satoken=…` | Client + fake storage | ✅ | `test/core/network/auth_interceptor_test.dart` |
| `core.network.auth-interceptor.force-logout-on-401` | HTTP 401 或业务 code `401`/`1020` 时清 token 并触发强退回调；并发响应只触发一次 | Client + fake storage | ✅ | 同上 |
| `core.network.auth-interceptor.skips-auth-paths` | `/auth/login` 等鉴权相关路径不触发强退；`getCurrentUserInfo` 仍可触发（供 heartbeat 踢下线） | Client + fake storage | ✅ | 同上 |
| `core.network.session-heartbeat.starts-on-login` | 登录后启动 session 定时检查，登出后取消 timer，网络错误不触发强退 | Provider + fake API + 短间隔 override | ✅ | `test/core/network/session_heartbeat_test.dart` |

重试与取消尚未登记为测试合同：当前 `ApiClient` 未定义重试条件、次数、退避、POST 幂等性或取消语义。产品策略明确并实现为可注入能力后，再登记次数、退避和取消无副作用用例。


### 2.2 服务端接口测试

本节登记 HTTP 请求/响应协议、预发联调和灰度验收；基础或组件测试保留在“2.1 Core 覆盖”。`⏸️` 项不计入 `flutter test` 覆盖率，不能因客户端单测通过而跳过。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.request-metadata.enriches-basic-and-risk-headers` | 普通请求统一携带基础设备/App header 与一次性请求关联 ID；显式标记的高风险请求额外携带 Base64URL 风险扩展，普通请求不得携带该扩展 | HTTP 输出契约 + fake HTTP | ✅ | `test/core/network/app_metadata_interceptor_test.dart` |
| `core.network.request-metadata.normalizes-contract-values` | 品牌、型号、版本等异常输入清除控制字符并按字段上限截断；非法 OS/终端类型及空构建号降级为 `unknown` | 输出契约 | ✅ | 同上 |
| `core.network.risk-context.high-risk-paths-carry-header` | 登录/注册及验证码、实名认证、改密/找回密码、注销、兑换码、绑定外设的真实 repository 请求均显式标记并最终携带风险扩展；当前已覆盖代表性路径，剩余路径待补齐 | Repository + fake HTTP | 🟡 | `test/features/auth/data/auth_repository_test.dart`、`test/features/profile/data/profile_repository_test.dart`、`test/features/permission/data/permission_repository_test.dart` |
| `device.history.connection.omits-risk-context` | 与绑定外设共用 `/userDevices` 的设备连接历史上报不得携带 `X-Client-Ext`，防止按 URL 误判为高风险操作 | Repository + fake HTTP | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `core.diagnostics.error-log.sends-sanitized-context` | 自动错误日志向独立端点发送版本、设备和屏幕诊断上下文；密码、token、手机号等敏感值必须脱敏 | HTTP 输出契约 + fake HTTP | ✅ | `test/core/error/client_error_reporter_test.dart` |
| `core.diagnostics.error-log.skips-anonymous-or-invalid-session` | 自动错误日志在匿名、空会话、损坏 token 或凭证读取失败时不创建网络请求，不消耗上报配额 | HTTP 输出契约 + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.attaches-current-session-credentials` | 自动错误日志请求显式携带当前 `satoken` 和 Cookie，但不接入会触发登出的通用认证拦截器 | HTTP 输出契约 + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.deduplicates-repeated-failure` | 同一进程内同类重复异常只上报一次，避免错误风暴影响日志链路 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.never-inspects-error-to-string` | 自动日志生成摘要和去重指纹时不得调用异常实例的 `toString()`；即使自定义异常的该方法抛错，也不会产生新的未捕获异常或递归上报 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.network-failure-is-contained` | 错误日志请求超时、5xx 或网络失败被吞掉，不冒泡到 Flutter 错误路径、不触发登出且不产生递归上报 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.caps-reports-per-launch` | 同一进程超过 5 个不同异常类型后不再发送；相同事件类型和异常类型仍只发送一次 | Service + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.omits-untrusted-error-content` | 自动错误日志不得上传异常原文或任意 stack 文本；JSON 形式的 Authorization/Cookie、Bearer token、URL 参数、文件路径、身份证号及任意用户内容均不会进入 body，只保留固定异常摘要和允许格式的栈帧 | Service/输出契约 + fake HTTP | ✅ | 同上 |
| `core.diagnostics.error-log.disabled-does-not-install-reporting` | 未设置 `OMAO_ENABLE_CLIENT_ERROR_LOGS=true` 时不安装全局上报 handler、不创建错误日志网络请求；开启后才注册 handler | Service + feature-gate seam | ✅ | 同上 |
| `core.diagnostics.error-log.uncaught-errors-report-without-blocking-ui` | Flutter 框架异常、平台未捕获异常和 Zone 未捕获异常均交由上报器处理，同时保持原有错误呈现；上报 Future 不阻塞 UI | Service + fake reporter | ✅ | 同上 |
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
| `core.network.risk-context.omits-empty-header` | ROM/市场机型扩展信息均缺失时不生成 `X-Client-Ext`，避免将空 schema 作为设备画像上传 | Domain/输出契约 | ✅ | `test/core/network/client_risk_metadata_test.dart` |
| `core.network.risk-context.encodes-allowlisted-fields` | 风险扩展仅保留白名单字段，清除控制字符、截断超长值，并编码为无 `=` 填充的 Base64URL JSON | Domain/输出契约 | ✅ | 同上 |


