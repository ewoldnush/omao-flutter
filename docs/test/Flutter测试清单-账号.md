# Flutter测试清单-账号

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、产品逻辑测试

### 2.1 认证与权限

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

<br>

### 2.2 修改账号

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

<br>
<br>

## 三、其他测试


### 3.1 账号会话状态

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
| `BLE-participant-disconnects-when-stop-discovery-throws` | 退出时连接意图先被撤销；即使 `stopDiscovery()` 异常仍继续完成物理断连 | Service + fake BLE | ✅ | 同上 |
| `BLE-participant-closes-output-before-disconnecting` | BLE participant 先撤销输出、发送安全零包并撤销连接意图；随后尽力停止发现任务且完成物理断连 | Service + fake BLE | ✅ | 同上 |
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
| `controller-connection.disconnect-removes-active-registry-connection` | Flow 成功经 Registry 建链后，用户断开必须按当前 `logicalDeviceId` 移除 Registry 活动项、撤销输出域并实际请求 Manager 断开；不能回退为仅断开 Manager 而遗留 Registry 条目 | Provider + fake BLE / Registry adapter | ✅ | 同上 |
| `controller-connection.termination-rejects-late-scan-and-connect` | 终止后旧扫描、连接状态和设备信息不得改写匿名连接 UI | Provider + fake BLE | ✅ | 同上 |
| `controller-connection.projects-profile-recovery-lifecycle-to-ui` | Profile 自动恢复期间 `reconnecting` 必须投影为连接中；恢复失败投影为断开；新 Session `ready` 后恢复为已连接，页面不直接读取 BLE/GATT 状态 | Provider + fake BLE manager state stream | ✅ | 同上 |
| `controller-connection.uses-profile-candidates-structured-failure-and-active-request-reconnect-policy` | Flow 仅订阅 Registry 投影的 Profile 候选，并由 Registry 缓存候选上下文后经 `connectCandidate` 建链；结构化不兼容失败映射为断连状态与可展示提示；并且必须显式声明 `whileRequestIsActive`，以便意外断链进入 Core 自动恢复路径 | Provider + fake BLE / Registry adapter | ✅ | 同上 |
| `core.network.session-heartbeat.lifecycle-termination-cancels-timer-before-auth-state-changes` | lifecycle 先进入 terminating 时，心跳 timer 立即停止，即使认证 UI 状态尚未切换 | Provider + fake API | ✅ | `test/core/network/session_heartbeat_test.dart` |
| `core.network.session-heartbeat.login-starts-and-logout-cancels-timer` | active 会话启动心跳，退出后取消 timer；网络错误不错误强退 | Provider + fake API | ✅ | 同上 |
| `story-sync.flush-failure-after-termination-does-not-start-pull` | 旧会话 flush 在终止后抛错时，不得继续 pull/同步剧情；取消异常被隔离 | Provider + fake story repository | ✅ | `test/features/story/application/story_account_sync_test.dart` |
| `story-sync.flush-failure-after-termination-does-not-start-pull` | 剧情同步在终止后的失败/迟到结果不再触发 pull 或逐项写入 | Provider + fake story repository | ✅ | 同上 |
| `core.bluetooth.connection-manager.rejects-invalidated-session-generation` | 最终 GATT 写入边界拒绝已失效 generation 的普通包；安全包不受该规则阻断 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `account.password.code.screen-sends-and-submits` | 验证码改密成功后按发起 scope 的 generation 触发强制退出 | Widget + provider fake | ✅ | `test/features/profile/presentation/change_password_code_screen_test.dart` |
| `auth.account-switch.terminates-old-session-before-activating-new-one` | 不同账号登录时旧会话先完成终止，再激活新用户存储与新 generation | Provider + Riverpod harness | ✅ | 同上 |


真机 BLE/音频/Android 悬浮窗与服务端旧写请求拒绝属于外部验收，不计入本表的自动化通过项。



 
