# Flutter测试清单-UnityBridge

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>


## 备注：flutter通信实现

Flutter 与 Unity 通过 `com.omao/unity` MethodChannel 通信：`UnityBridge` 将 Flutter 发出的 `UnityMessage` 作为 JSON 交给原生 `sendToUnity`，并把原生回调 `onUnityMessage` 解析后广播给订阅者。原生 Android/iOS 层负责 Unity 引擎初始化、显示/隐藏 Unity 窗口和消息转发；Flutter 不直接管理 Unity 场景内容。

`StoryBridgeService` 是 Flutter 侧的业务桥：进入菜单或指定剧情时先初始化引擎、暂停共鸣音频、进入剧情蓝牙独占并显示 Unity；指定剧情还会同步进度并依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 和缓存的蓝牙状态。它还处理 Unity 回传的退出、蓝牙信号/开关、进度、章节完成、剧情完成、下一剧情和 Unity 就绪等事件。

<br>
<br>


## 二、产品逻辑测试

### 2.1 业务逻辑测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.signal.protocol.encodes-timing-fields` | 剧情信号的 swing=14、vibration=15、duration=`0x1234`、delay=100 必须编码为 `[14, 15, 0x12, 0x34, 100]`，保持字节级协议兼容 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_protocol_golden_test.dart` |
| `story.entry.scene-bootstrap-sends-progress-and-cached-bluetooth-state` | 直接进入指定剧情时，完成进度同步后依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 及缓存的蓝牙状态；消息包含角色、场景、剧情、权限和检查点合同 | Service + fake Unity bridge + fake Repository | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.bridge.story-entered-restores-progress-for-menu-entry` | Unity 从菜单进入已知剧情并发送 `storyEntered` 时，Flutter 建立正确会话、同步服务端进度并回传两种解锁进度消息 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.config-ready-and-request-progress-publish-correct-scope` | Unity `configReady` 或 `requestUserProgress` 时，有活动剧情则始终推送该剧情进度；仅菜单态按请求的 `storyId` 推送，不混入其他剧情 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.progress-events-persist-and-invalidate-correctly` | `sectionComplete`、`checkpointReached`、`checkpointProgress`、`storyComplete` 分别保存本地进度/检查点、触发对应缓存失效，并在上传失败时保留本地可恢复状态 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.bridge.request-next-story-transitions-without-dropping-session` | Unity 请求下一剧情时，Flutter 按目录解析下一项、经当前获授的 Story Device 输出提交双零空闲帧、同步新进度并发送新 `enterScene`；无下一项或未知当前项时不退出 Unity、不误改会话 | Service + fake Unity bridge + fake Repository + fake Device 输出 | ✅ | 同上 |

<br>
<br>

## 三、通信基础测试

### 3.1 通信 Bridge 及基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `bridge.preparation.termination.reduces-before-device-cancel` | 取消或超时先归约终止事件和撤销资格，再调用原 request.cancel | Service + 可控 Device | ⬜ | `test/bridges/unity_device/device_preparation_coordinator_test.dart` |
| `bridge.preparation.termination.blocks-reentrant-replacement` | 终止事件重入时，同一精确 session 不得在原取消责任登记前发起新申请 | Service + 可控 Device | ⬜ | 同上 |
| `bridge.preparation.identity.unique-per-visit-and-exact-session` | 同 visit 和精确 session 复用准备身份及原期限，新 visit 或 session 独立登记 | Service + 可控时钟 | ⬜ | `test/bridges/unity_device/device_preparation_coordinator_test.dart` |
| `bridge.preparation.delayed-timer.refuses-expired-request` | 准备超时事件尚未归约时，收到可申请事实仍先按绝对期限终结，不调用 Device，也不重复报告超时 | Service + 可控时钟与归约队列 | ⬜ | 同上 |
| `bridge.availability.stale-ack-timer.ignores-completed-attempt` | 已排队的旧回执计时事件在原提交完成后归约，不得误报传输故障 | Service + 可控时钟与归约队列 | ⬜ | `test/bridges/unity_device/unity_availability_send_pump_test.dart` |
| `bridge.communication.next-entry.preserves-startup-deadline` | 切篇后启动计时关联新操作身份但继续使用原绝对期限 | Service + fake 时钟 | ⬜ | `test/bridges/unity_device/unity_communication_coordinator_test.dart` |
| `bridge.communication.next-entry.preserves-relay-deadline` | 切篇后 relay 计时继续使用原绝对期限 | Service + fake 时钟 | ⬜ | 同上 |
| `bridge.output.frame-timer.stale-callback-cannot-reschedule-replacement` | 旧帧计时回调排队后替换帧，旧回调不得重排新帧 | Service + 可控时钟与归约队列 | ⬜ | `test/bridges/unity_device/device_output_sequencer_test.dart` |
| `bridge.output.submit-rechecks-frame-deadline-before-device-call` | 帧在实际提交前过期时不调用 Device 输出 | Service + 可控时钟 | ⬜ | 同上 |
| `bridge.idle.rechecks-stop-deadline-before-device-call` | idle 通知期间停止期限到达时不再调用 Device idle | Service + 可控时钟 | ⬜ | 同上 |
| `bridge.grant-ledger.late-negative-needs-grant-evidence` | 新 grant 登记后，旧 idle 通知不能证明其授权终结；确认原 grant 后仅释放一次，调用及授权均收敛后解除隔离 | Service + 可控授权流 | ⬜ | `test/bridges/unity_device/device_grant_ledger_test.dart` |
| `bridge.grant-ledger.reordered-grants.cleans-only-observed-original` | 模拟旧授权乱序和再次有效，仅按可观察的最新身份清理原 grant，不把它解释为真实 Manager 的必然时序 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-waits-for-cancel-and-processes-same-revision` | 观察故障等待外层取消完成；相同 revision 的恢复首包触发首次精确释放，第二次故障不再重订阅 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-deadline-never-reopens` | 外层取消超过原恢复期限后，迟到完成不能重启观察或释放 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.original-call-deadline-survives-route-end` | 重复追踪同一 Future 复用原记录；路由终结后仍按原 deadline 超时并追踪迟到完成 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.grant-ledger.transitioning.defers-release` | transitioning 保留授权责任并延迟释放；再次确认原 grant 后释放 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-first-snapshot.covers-registered-grants` | 恢复观察建立前登记的 grant 可由相同 revision 的当前首包确认终结 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.old-generation.ignores-queued-state` | 故障后旧观察代次排队的状态不能终结授权，恢复首包仍可触发首次清理 | Service + 可控归约队列 | ⬜ | 同上 |
| `bridge.grant-ledger.watch-throws.limits-recovery` | 同步订阅异常只使用一次恢复额度，持续隔离且不释放 | Service + fake Device | ⬜ | 同上 |
| `bridge.grant-ledger.invalid-recovery-snapshot.remains-isolated` | 恢复首包 revision 回退时不接纳状态、不再次恢复 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-snapshot.excludes-later-grant` | 观察建立之后登记的 grant 不被迟到首包的覆盖集合错误包含 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.release-timeout.retains-original-call` | 授权终结而原 release 挂起时按原期限记未知，继续隔离且不重复调用，迟到完成后收尾 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.grant-ledger.session-end.preserves-late-grant-identity` | 已结束物理 session 的迟到 grant 保留原身份，不重建观察或 release | Service + fake Device | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-first-missing.expires-original-budget` | 等待外层取消及新首包共用故障发生时的原恢复期限 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-conflicting-revision.rejects-snapshot` | 相同 revision 但内容冲突的恢复首包不能解除隔离或触发释放 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.recovery-after-release.does-not-repeat-call` | 已经发起 release 后恢复相同授权快照不重复调用 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.cancel-failure.prevents-resubscription` | 外层取消失败时保留未知隔离，不重订阅或释放 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.grant-ledger.stream-done.starts-single-recovery` | 外层流结束后仅恢复一次，transitioning 首包不触发释放 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.grant-ledger.session-isolation.does-not-block-other-session` | 一个 exact session 的观察故障和终结不影响另一 session 的授权清理 | Service + 可控授权流 | ⬜ | 同上 |
| `core.platform.unity-message.roundtrips-json` | `UnityMessage` 的 type 与 data 经 JSON 序列化/反序列化后保持一致 | Unit | ✅ | `test/core/platform/unity_message_test.dart` |
| `core.platform.unity-bridge.forwards-valid-channel-message` | 原生 `onUnityMessage` 的合法 JSON 被解析并广播；Flutter 发送消息时以正确的 MethodChannel 方法和 JSON 负载转发 | Adapter + mock MethodChannel | ✅ | `test/core/platform/unity_bridge_test.dart` |
| `core.platform.unity-bridge.send.failure-is-contained` | `sendToUnity` 的 MethodChannel 抛错时调用 Future 仍完成，既有 Unity 入站消息订阅可继续接收后续消息 | Adapter + mock MethodChannel | ✅ | 同上 |
| `core.startup.unity-prewarm.degrades-silently` | Unity 启动预热失败后静默降级，不阻断登录/主页流程，也不对未进入剧情的用户显示错误 | Widget + mock channel | ✅ | `test/core/startup/startup_failure_recovery_test.dart` |
| `core.startup.failure.retries-do-not-repeat-unity-initialization` | 同一启动会话重复请求 Unity 预热时复用首次 Future；成功或失败后都不重复调用原生初始化 | Service | ✅ | `test/core/startup/startup_bootstrap_test.dart` |
| `core.startup.failure.unity-init-error-degrades-once` | Unity 初始化首次失败后静默降级；同一启动会话后续请求复用已完成的失败结果，不重复调用原生初始化 | Service | ✅ | 同上 |
| `core.platform.unity-bridge.contains-malformed-or-unknown-message` | 原生回调携带非 JSON、非字符串或未知 type 时，不令 Flutter 崩溃或关闭正常消息流；未知业务 type 不得造成状态写入 | Adapter + mock MethodChannel + Service | ✅ | `test/core/platform/unity_bridge_test.dart`；`test/features/story/application/story_bridge_service_test.dart` |
| `core.platform.native-bridge.show-hide.failure-degrades` | 切入 Unity 或切回 Flutter 的原生通道失败时，剧情服务返回可恢复错误并清理剧情独占，不残留活动剧情控制状态 | Service + mock MethodChannel | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.entry.gate.refreshes-remote-verification-before-device-history` | 入场先请求服务端实名认证状态，认证通过后才查询远程 `/userDevices/me` 连接历史 | Widget + fake Notifier/Provider | ✅ | `test/features/story/application/story_entry_gate_test.dart` |
| `story.entry.gate.blocks-before-device-history-when-remote-verification-is-not-approved` | 服务端认证未通过时阻止 Unity 入场，且不得请求设备历史接口 | Widget + fake Notifier/Provider | ✅ | 同上 |
| `story.entry.gate.blocks-when-remote-device-history-is-empty` | 服务端成功返回空设备历史时阻止进入，不能被本地绑定记录绕过 | Widget + fake Provider | ✅ | 同上 |
| `story.entry.resolved-binding.allows-offline-fallback` | 仅远程设备历史请求异常时允许任一 resolved local binding 兜底；正常空响应不可兜底放行 | Widget + fake Provider | ✅ | 同上 |
| `story.entry.legacy-binding.blocks-offline-fallback` | 远程设备历史不可用时，身份仍为 legacy 的本地 binding 不能放行剧情，必须继续展示去连接提示 | Widget + fake Provider | ✅ | 同上 |
| `story.screen.direct-route-runs-remote-verification-and-device-history-gates` | 直达 `/story` 路由仍依次完成远程实名认证与远程设备历史校验，二者通过后才启动 Unity | Router/Widget + fake Unity bridge/Provider | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.entry.menu-initializes-pauses-and-enters-exclusive-control` | 打开 Unity 剧情菜单时按“初始化引擎 → 暂停共鸣音频 → 进入剧情独占 → 显示 Unity”执行；Unity 首包前不允许旧来源恢复输出 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.entry.scene-bootstrap-sends-progress-and-cached-bluetooth-state` | 直接进入指定剧情时，完成进度同步后依次发送 `enterScene`、`userProgress`、`restoreUnlockProgress` 及缓存的蓝牙状态；消息包含角色、场景、剧情、权限和检查点合同 | Service + fake Unity bridge + fake Repository | ✅ | 同上 |
| `story.entry.init-or-show-failure-releases-exclusive-control` | Unity 初始化或显示失败时，向调用方返回可恢复错误；不保留活动剧情会话或剧情蓝牙独占 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.unity-request-releases-exclusive-control` | Unity 发出 `requestExit` 后切回 Flutter、不回发 `exitScene`，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.flutter-return-releases-exclusive-control` | Flutter 主动返回时向 Unity 发送 `exitScene`、切回 Flutter，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.bridge.bluetooth-state-and-toggle-stay-synchronized` | Flutter 连接状态变化及 Unity `unityReady` 后，Unity 收到缓存的 `bluetoothState` 与 `bluetoothToggle`；Unity 关闭蓝牙或结束当前信号时，经 `DeviceStorySignalOutput` 提交双零空闲帧且保留剧情控制权，后续有效剧情信号可恢复转发 | Service + fake Unity bridge + fake Device 输出 | ✅ | 同上 |
| `story.bridge.grant-output-converts-unity-frame-and-timing` | 已获 Device grant 时，Unity 信号和 `prepare` 只能走该 target/session 的逻辑输出，并完整保留强度、duration、delay；不得隐式写全局 arbitrator。 | Service + fake Unity bridge + fake Device 输出 | 无 | 🟡 | 待补充 |
| `story.output-grant.scopes-output-and-revocation` | Story 未获 grant 时拒绝输出；授权后仅写入该 target/session，释放写空闲帧；替换 session 后仅新 grant 可接收输出。 | Service + recording Device output | 无 | ✅ | `test/features/story/application/story_device_signal_output_test.dart` |
| `story.output-grant.avoids-device-domain-and-ble-dependencies` | Bridge 只依赖 Device grant/output 契约；不得反查 Device 内部控制状态、保存 BLE lease 或 import BLE arbitrator/`DeviceSignal`。 | Architecture contract | 无 | ✅ | `test/features/story/application/story_output_access_dependency_test.dart` |
| `story.control-state.hides-device-arbitration-facts` | Story 面向 Unity/UI 的来源状态只能公开本来源的授权结果；不得泄露 Device control state、active owner/grant 或内部请求代次。 | 静态投影契约 | 无 | ✅ | 同上 |
| `story.bridge.bluetooth-signal-without-grant-is-dropped` | 未获 Story grant 时，Unity `bluetoothSignal` 必须被丢弃，不能回退为其他来源输出或重启外设。 | Service + fake Unity bridge + fake Device 输出 | 无 | 🟡 | 待补充 |
| `story.bridge.exit-stops-output-and-drops-late-unity-signal` | Story 退出时先提交空闲帧；退出后的迟到 Unity 信号不得再写入原输出目标 | Service + fake Unity bridge + fake Device 输出 | ✅ | 同上 |
| `story.bridge.story-complete-stops-current-output` | Unity 声明当前剧情完成后，Flutter 保存进度并提交空闲帧，避免完成页仍维持外设非零输出 | Service + fake Unity bridge + fake Device 输出 | ✅ | 同上 |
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
Unity 场景、Live2D、Timeline、Unity 脚本和 Unity 内消息后的实际画面为 ⏸️。

<br>
<br>

### 3.2 通信数据服务 `StoryDataBridgeService`

`StoryDataBridgeService` 只负责账号会话范围内的剧情数据读写和 Unity 数据 payload；不持有 Unity 入站订阅、页面可见性或蓝牙独占控制。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.data-bridge.progress.publishes-restore-pair` | 活跃账号同步单个剧情时，先刷新本地进度并按既有协议依次发送 `userProgress`、`restoreUnlockProgress`；检查点、章节完成集合和 JSON 解锁 payload 保持一致 | Service + fake Repository + recording Unity sender | ✅ | `test/features/story/application/story_data_bridge_service_test.dart` |
| `story.data-bridge.session.inactive-suppresses-output` | 匿名或未激活 session 时，不发送任何账号进度消息，且不构造 `enterScene` bootstrap | Service + fake Repository + recording Unity sender | ✅ | 同上 |
| `story.data-bridge.progress.sync-failure-publishes-local-restore` | 服务端进度刷新失败时，仍使用可读的本地检查点发送完整的进度/解锁恢复对；不伪造缓存失效 | Service + fake failing Repository + recording Unity sender | ✅ | 同上 |
| `story.data-bridge.session.termination-blocks-pending-publish` | 服务端刷新尚未完成时 session 终止，旧账号 continuation 不得发送任一进度消息 | Service + controllable fake Repository + SessionLifecycle | ✅ | 同上 |
| `story.data-bridge.session.termination-blocks-restore-after-progress` | `userProgress` 已开始发送后 session 终止，后续不得补发 `restoreUnlockProgress`，避免跨账号半套恢复数据 | Service + controllable Unity sender + SessionLifecycle | ✅ | 同上 |
| `story.data-bridge.menu.numeric-id-resolves-catalog-story` | Unity 数字剧情 ID 字符串必须解析为 Flutter 目录中的规范 storyId 和 unityStoryId，再发送唯一剧情的恢复对 | Service + fake Repository + recording Unity sender | ✅ | 同上 |
| `story.data-bridge.menu.all-stories-publish-restore-pairs` | 菜单全量恢复时，目录中每个剧情均发送一组 `userProgress` / `restoreUnlockProgress`；用目录长度断言，避免新增剧情漏同步 | Service + fake Repository + recording Unity sender | ✅ | 同上 |
| `story.data-bridge.entry.builds-session-guarded-bootstrap` | 活跃 session 构造的 `enterScene` 包含角色、场景、权限、Unity storyId 与检查点编码合同 | Service + fake Repository | ✅ | 同上 |
| `story.data-bridge.entry.termination-returns-no-bootstrap` | 读取检查点期间 session 终止时，不得返回可发送的 `enterScene` bootstrap | Service + controllable fake Repository + SessionLifecycle | ✅ | 同上 |
| `story.data-bridge.section-complete.saves-and-invalidates` | 章节完成保存到当前用户 Repository 后，失效正确的角色/剧情进度缓存 | Service + recording fake Repository | ✅ | 同上 |
| `story.data-bridge.section-complete.invalid-input-suppresses-write` | 空章节 ID 不产生任何用户数据写入 | Service + recording fake Repository | ✅ | 同上 |
| `story.data-bridge.section-complete.inactive-session-suppresses-write` | session 未激活时，即使章节 ID 合法也不得写入用户剧情进度 | Service + recording fake Repository + SessionLifecycle | ✅ | 同上 |




<br>
<br>

### 3.3 剧情控制租约 `StoryControlLeaseCoordinator`

2026-12-08 目标设计改为所有 ready 设备分别输出，见 [设计 2.3](../implementation/UnityBridge剧情通信.md)。本节唯一目标/多设备拒绝用例的 ✅ 仅记录现有代码通过的历史结果，实施时由 3.4 新契约替换，不能继续作为目标验收要求。

`StoryControlLeaseCoordinator` 是 app/session 常驻的蓝牙独占控制所有者；它用 token 与 session generation 隔离 visit 和账号，不依赖可重建的用户存储服务。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.control.provider.owns-session-lifetime-device-grant` | app-lifetime Provider 将租约的 enter/exit 回调接到 Device `story` grant；session terminating 时由同一常驻租约归还授权。 | Provider + Device actions fake + SessionLifecycle | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.host-cutover.lease-owns-exact-native-entry` | 切换模式下租约登记发起原身份握手、退出先关 visit 并精确取消；迟到显示不恢复 | Provider + 可控宿主 | ⬜ | 同上 |
| `story.host-cutover.native-exit.reentrant-new-visit-survives-without-service` | 无数据 service 时，页面退出与原生退出重入、新 visit 和旧显示迟到交错，旧退出不能释放或取消新 visit；后续当前退出仍能清理 | Provider + 可控宿主 + MethodChannel | ⬜ | 同上 |
| `story.host-cutover.show-uses-reserved-native-entry` | Story 显示使用已预留宿主身份，直达剧情保留数据消息且不发送旧蓝牙状态 | Provider + 可控宿主 / MethodChannel | ⬜ | 同上 |
| `story.host-cutover.account-switch.cancels-only-old-entry` | 切号时取消旧宿主身份，迟到旧握手不能绑定或取消新 visit | Provider + 可控宿主 | ⬜ | 同上 |
| `story.target-policy.rejects-ambiguous-ready-devices` | Unity 没有设备选择器时，Story 仅在恰有一个 ready/output-capable Device target 时可用；多个 ready 设备必须明确不可用，不能按列表顺序回退选择。 | Provider + RuntimeCatalog fake | ✅ | 同上 |
| `story.target-policy.resolves-the-only-ready-device` | 恰有一个 ready/output-capable Device 时，Story 必须请求并返回该逻辑设备的 exact-session target，不得构造全局或匿名 target。 | Provider + RuntimeCatalog/target fake | ✅ | 同上 |
| `story.output-grant.acquires-the-only-ready-exact-target` | Story 取得控制租约后，必须只为唯一 ready Device 的 exact target 申请 `story` grant，不能使用匿名或全局输出。 | Provider + RuntimeCatalog/target/actions fake + SessionLifecycle | ✅ | 同上 |
| `story.output-grant.same-owner-new-grant-detaches-unity-output` | Device 状态即使仍为 `story` owner，只要 active grant ID 已不匹配当前 Unity 绑定，Story 必须立即解除输出绑定并向 UI 投影未授权；不得继续向旧 grant 发送。 | Provider + controllable Device actions state stream + SessionLifecycle | ⬜ | 同上 |
| `story.control-state.projects-requesting-and-target-unavailable` | Story 申请输出时先投影 `requesting`；Device 以 `targetUnavailable` 拒绝后，状态必须转为 `unavailable`、保留拒绝原因且不能让 Unity 输出视为已授权。 | Provider + controllable Device actions + SessionLifecycle | ⬜ | 同上 |
| `story.control.late-grant.releases-old-without-touching-new-visit` | 旧请求在退出及新 visit 获授权后才返回时，只释放旧 grant 并保留新 visit 的授权 | Provider + controllable Device actions + SessionLifecycle | ⬜ | 同上 |
| `story.control.app-root.creates-lease-coordinator-before-story-route` | 挂载真实 `OmaoApp`、剧情路由尚未创建时，app-root 必须创建控制租约 Provider；移除根部 watch 时测试失败。 | App/Widget + mock Router | ✅ | 同上 |
| `story.control.provider.storage-transition-preserves-active-lease` | 用户存储从 `AsyncLoading` 切换为可用时，已取得的控制租约对象、token 与 Device 授权状态保持不变；不得发生额外 acquire/release 或 coordinator 重建。 | Provider + controllable UserStorage + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-durable-lease-after-service-recreation` | `UserStorage` 重建出没有私有剧情状态的新 service 后，Unity `requestExit` 仍先释放原 app-lifetime 租约；不得依赖新 service 的 `_storyControlActive`。 | Provider + controllable UserStorage + mock MethodChannel | ✅ | 同上 |
| `story.control.recreated-service.return.restores-ble-arbitration` | 剧情页通过旧 service 显示 Unity 后，`UserStorage` 的 loading→ready 转换使 service 重建；原生 MethodChannel 的 `requestExit` 仍须关闭剧情页、清空常驻剧情 lease，且新 service 完成 Unity surface 收尾 | Feature flow / Widget + ProviderContainer + controllable UserStorage + mock MethodChannel + fake BLE arbitrator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.return.restores-controller-output` | Unity `requestExit` 释放剧情 grant 后，控制器选择波形并调高强度，必须重新取得 `preset` grant，并经真实 `WaveformPlayerService` 与 session-aware transport 写出非零 payload；不得只更新 Flutter UI 状态。 | Feature flow / Widget + ProviderContainer + recording BLE transport + WaveformPlayerService | 🟡 | 待补充 |
| `story.control.request-exit.release-failure-still-cleans-up-and-returns` | BLE 底层 release 抛错时，`requestExit` 仍须完成旧 service 的协议收尾并通知 Flutter 页面返回；租约不得残留 | Sync coordinator + failing fake control port + fake StoryBridgeService dependencies | ✅ | 同上 |
| `story.control.account-switch.old-termination-cannot-release-new-session-lease` | 真实 A→B `SessionLifecycle` 切号后，模拟迟到的 A 终止 continuation；其 generation 不得释放 B 新取得的控制租约。 | Provider + Device actions fake + SessionLifecycle | ✅ | 同上 |
| `story.control.entry.failure-releases-acquired-lease` | 剧情页已 acquire 租约但 Unity 显示失败时，按 token 释放 BLE 控制并调用 Flutter 返回收尾；不得留下 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.exit-paths.release-durable-lease` | Unity `requestExit` 与 Flutter 主动路由返回均释放 durable lease；进入时登记 Bridge visit，Unity 退出时关闭；前者不回发 `exitScene`，后者发送一次 `exitScene`，重复 Unity 退出不再触发额外释放或 pop | Widget + fake Unity bridge + fake control port + coordinator | ✅ | 同上 |
| `story.control.entry.init-failure-releases-acquired-lease` | 已 acquire 租约后 `initUnityEngine` 失败，必须按 token 释放 BLE 控制并返回 Flutter；不得调用 `showUnity` 或遗留 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.request-exit.service-cleanup-failure-still-returns` | `requestExit` 的旧 service 协议收尾抛错时，仍须通知 Flutter 页面返回；不得重新释放 lease 或让异常冒泡中断入站流 | Sync coordinator + fake failing StoryBridgeService dependencies + fake control port | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.control.exit-race.flutter-route-and-unity-request-exit-is-idempotent` | Flutter 主动路由返回与 Unity `requestExit` 交错到达时，BLE 底层 exit 最多一次、页面最多返回一次，且不得重复发送 `exitScene` | Widget + fake Unity bridge + controllable control port + coordinator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.protocol.late-request-exit-does-not-release-new-account-lease` | 原始 Unity 消息无 visit/token，无法精确区分新 visit 内到达的旧消息；本次不修改 Unity，此项保留为协议限制，不作为本次实施前置条件，也不得以 Flutter 本地 token 测试宣称覆盖 | 协议限制 | ⏸️ | 不在本次实现范围 |
| `story.control.native-lifecycle.background-return-releases-or-preserves-lease-as-specified` | Android/iOS 的 Unity Activity `onPause/onStop`、系统回收与快速重入，验证租约、Unity visit、BLE 仲裁和 Flutter 页面状态符合定义的保留/释放策略 | Android/iOS 真机集成测试 + logcat/Xcode 生命周期证据 | ⏸️ | Android/iOS 原生测试与真机回归 |
| `story.control.acquire.enters-exclusive-story-mode` | 活跃账号进入 Story 时创建带 session generation 的租约并只执行一次 BLE 独占 hand-off；同一 visit 重复 acquire 复用 token | Service + fake control port + SessionLifecycle | ✅ | `test/features/story/application/story_control_lease_coordinator_test.dart` |
| `story.control.entry.registers-before-device-wait` | 设备准备等待前登记 visit 和绝对启动期限，准备完成后不重置期限 | Service + 可控时钟 | ⬜ | 同上 |
| `story.control.entry.failure-rejects-before-device-work` | 登记失败不启动设备准备并清除当前租约 | Service | ⬜ | 同上 |
| `story.control.acquire.rejects-without-active-session` | 匿名或终止中账号不能取得 Story BLE 控制租约，也不得调用底层 enter 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.acquire.concurrent-reuses-single-lease` | 两个并发的同账号 acquire 只能执行一次底层 enter，并在 enter 尚未完成时最终返回同一 token | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.visible.marking-preserves-current-token` | Unity 显示就绪只能将匹配 token 从 entering 标记为 active；错误 token 不得修改当前租约 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.matching-token-exits-exclusive-story-mode` | Flutter 主动退出以匹配 token 释放租约并执行一次底层 BLE hand-off | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.entering-eventually-releases` | Unity 尚未显示、底层 enter 仍在进行时，Flutter 主动退出立即释放租约并只执行一次 exit | Service + controllable fake control port + SessionLifecycle | ⬜ | 同上 |
| `story.control.release.pending-device-work-does-not-block-next-visit` | 准备和清理 Future 均挂起时仍能退出并取得新租约，旧 token 和迟到完成不影响新 visit | Service + controllable fake control port + SessionLifecycle | ⬜ | 同上 |
| `story.control.release.stale-token-cannot-release-new-visit` | Flutter 持有旧 token 的迟到释放回调不得释放新 visit；不覆盖无 token 的原始 Unity 消息 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-current-lease-idempotently` | 原生/Unity `requestExit` 按当前 durable lease 释放，不依赖可重建的 Story data service；重复消息只释放一次 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.releases-only-old-generation` | 仅被终止的账号 generation 可强制释放其 Story 租约，其他 generation 不受影响 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.auto-releases-active-lease` | `SessionLifecycle` 进入 terminating 时自动关闭当前 Story 租约和 BLE 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination-during-entering-releases-output` | 进入 Story 的异步 hand-off 尚未完成时账号终止，立即撤销租约且迟到完成不得复活 | Service + controllable fake control port + SessionLifecycle | ⬜ | 同上 |
| `story.control.enter.failure-clears-lease-and-recovers` | 底层 enter 抛错后不得遗留租约；后续新进入可重新取得租约，串行队列不被失败操作阻塞 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.exit.failure-clears-lease-and-recovers` | 底层 exit 抛错时租约须先被清除；后续进入或退出仍可执行，避免 BLE 状态错误与操作队列永久失败 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.dispose.detaches-session-listener` | 常驻协调器销毁后取消对 `SessionLifecycle` 的订阅；后续 session terminating 不再触发已销毁实例的 BLE 回调 | Service + fake control port + SessionLifecycle | ✅ | 同上 |


### 3.4 UnityDeviceBridge 设备准备与剧情信号适配（目标契约，待实施）

阶段 A 已覆盖的基础 visit 身份用例：

| 用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `bridge.visit.stale-exit.preserves-current` | 旧账号 visit 的退出不能结束当前 visit | Service | ✅ | `test/bridges/unity_device/unity_device_bridge_test.dart` |
| `bridge.ready.capability-change.invalidates-preparation` | 当前能力版本变化或 visit 退出后旧准备身份不能继续确认 | Service | ⬜ | 同上 |
| `bridge.device.session-change.invalidates-only-old-binding` | session 替换仅失效对应绑定，能力版本变化失效其原绑定 | Service | ⬜ | 同上 |
| `bridge.device.provider-change.invalidates-old-session` | 设备观察 Provider 更新时同步归约并失效旧 session 绑定 | Provider | ⬜ | 同上 |
| `bridge.story-boundary.stale-visit.cannot-change-current` | Story 接口拒绝旧 visit 的各项操作，重复退出不改变状态并提供只读投影 | Provider | ⬜ | 同上 |
| `bridge.operation.identity.invalidates-on-entry-and-exit` | 重复进入保留身份，切篇和退出使原进入操作身份失效 | Service | ✅ | 同上 |
| `bridge.reducer.events.apply-in-synchronous-order` | 停止消息同步归约后退出清除状态，迟到显示确认不生效 | Service | ✅ | 同上 |
| `bridge.visit.delayed-entry.cannot-replace-current` | 迟到的旧进入不能替换新 visit，退出后不能重新打开同一 visit | Service | ✅ | 同上 |
| `bridge.visit.terminated-session.cannot-reenter` | 已终止账号的迟到进入不能以新 token 重新建立 visit | Service | ✅ | 同上 |
| `bridge.visit.late-provider.rejects-old-session` | Bridge 在账号切换后创建时拒绝旧代次进入，并允许当前账号进入 | Provider | ✅ | 同上 |
| `bridge.visit.session-replacement.closes-old-visit` | 新账号代次直接替换旧账号时同步关闭旧 visit 并拒绝其重新进入 | Provider | ✅ | 同上 |
| `bridge.visit.duplicate-entry.is-idempotent` | 同一 visit 重复进入不增加进入代次 | Service | ✅ | 同上 |
| `bridge.ingress.missing-evidence.rejects-start` | 无原生证据的开启输入在组合骨架中被拒绝，启动期限使用单调时钟 | Service | ✅ | 同上 |
| `bridge.ingress.idle-signals.do-not-require-start` | 全零信号、结束和关闭不被分类为开启请求 | Service | ✅ | 同上 |
| `bridge.ingress.closed-gate.stop-keeps-host-identity` | 门槛关闭期间停止仍按宿主身份接收，旧宿主和已退出 visit 不能影响当前状态 | Service | ✅ | 同上 |
| `bridge.binding.old-visit.cannot-install` | 新 visit 开始或当前 visit 结束后，旧 visit 不能安装绑定；安装本身不报告设备就绪 | Service | ✅ | 同上 |
| `bridge.visit.operations.check-identity` | 显示、下一篇、重同步及退出操作检查 visit 身份 | Service | ✅ | 同上 |
| `bridge.lifecycle.data-rebuild.preserves-visit-and-clock` | 数据依赖重建后保留 Bridge 实例、visit、时钟和启动期限 | Provider | ✅ | 同上 |
| `bridge.lifecycle.session-termination.closes-matching-visit` | 账号终止同步关闭对应 visit，旧终止事件不关闭新账号 visit | Provider | ✅ | 同上 |
| `bridge.entry-targets.capture.excludes-unconfirmed-sessions` | 初始集合包含能力未就绪但已连接的 session，不包含恢复和断开中的 session | Provider | ⬜ | `test/bridges/unity_device/unity_device_entry_targets_test.dart` |
| `bridge.entry-targets.next-entry.captures-current-sessions` | 重复进入不扩展集合，下一篇同步捕获替换及新增 session，旧快照保持不变 | Provider | ⬜ | 同上 |
| `bridge.entry-targets.catalog-change.tracks-current-sessions` | 连接替换、新增与失效更新当前集合，不修改已捕获的进入集合 | Provider | ⬜ | 同上 |
| `bridge.lifecycle.catalog-rebuild.preserves-publisher-and-pump` | Catalog 与剧情数据依赖更新时，常驻 Bridge、发布器及发送槽保持同一实例 | Provider | ⬜ | 同上 |
| `bridge.projection.ready.requires-confirmed-resource` | 只有已确认授权、当前能力及可用执行器可建立 ready，能力失效同步撤销 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_ready_projection_test.dart` |
| `bridge.projection.entry-without-device.has-no-intent` | 无设备进入时不保留开启意向或报告连接与播放 | Service | ⬜ | 同上 |
| `bridge.projection.local-loss.preserves-other-ready` | 单设备失效只撤销对应 ready，最后一个失效才报告未连接 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.playback.last-active-loss.keeps-inactive-ready-closed` | 最后活动设备失效时保留其他 ready、拒绝旧门槛及非零信号，等待新 true | Service + 可控时间 | ⬜ | 同上 |
| `bridge.playback.relay-timeout.blocks-late-proof-and-old-signal` | 准备成功后关闭 relay 到期仍未证明时，统一归约取消进入意向；迟到证明与此前信号不能恢复播放或提交输出 | Service + 可控时钟 / 宿主 / Device | ⬜ | 同上 |
| `bridge.playback.transitioning-loss.preserves-healthy-branch` | 一台设备 transitioning 且 idle 挂起时保留健康活动分支；未知授权不释放，最后分支失效后强制关闭并发布 | Service + 可控授权流 / Future | ⬜ | 同上 |
| `bridge.playback.stale-submit.closes-exact-ready-route` | 原账号失效后迟到 submit 只关闭原 ready 路由并推进门槛，不恢复播放 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.playback.normal-stop.recovers-original-scope` | 进入意向需完整关闭证明；普通停止和 idle 不换门槛，局部失效保留其他分支，强制关闭使旧证据失效且禁止信号自动恢复 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.initial-join.ready-adds-only-future-signals` | 同次进入的慢设备加入同一播放代次，不回放补入前信号 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.ingress.queued-frame.rechecks-account-and-session` | 拒绝接收时关闭的证据；延迟帧保持原接收时间，账号失效或 session 更换后不提交 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.initial-join.next-preserves-deadline-and-invalidates-session` | 切篇复用准备期限，旧连接失效，按各自原期限清除候选和进入意向 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.late-result.tracks-exact-old-grant` | 旧 visit 的迟到授权进入台账并等待授权事实，不改变新 visit 的 ready 或进入意向 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.lifecycle.preserves-deadlines-and-cleans-old-session` | 能力加载、切篇、session 替换及退出沿用原准备期限并精确取消和清理 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_preparation_lifecycle_test.dart` |
| `bridge.preparation.activation.uses-public-authorization-facts` | 准备生命周期不依赖自有 transitioning 判定器 | Service | ⬜ | 同上 |
| `bridge.preparation.grant.confirms-before-ready-and-cleans-on-exit` | 获批后等待原 grant 首包，安装独立执行器后才 ready，退出时精确释放 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.transitioning-idle.keeps-cleanup-without-ready` | 真实准备协调组合配合可控授权流，transitioning 与永久挂起保留原清理责任和期限，旧 grant 再次有效才释放 | Service + 可控授权流 / Future | ⬜ | 同上 |
| `bridge.preparation.old-observation.cannot-remove-new-session-ready` | 准备组合中延迟归约旧观察回调，不能删除新 session 的 ready 或误释放新 grant | Service + 可控归约队列 | ⬜ | 同上 |
| `bridge.preparation.concurrent-timeout.preserves-ready-and-cleans-late-grant` | 两设备并发准备时，一台超时及迟到授权不影响另一台 ready；未知时不释放，确认原 grant 后只清理一次 | Service + 可控授权流 / 时间 | ⬜ | 同上 |
| `bridge.preparation.exit-before-first-state.keeps-original-cleanup` | 已获 grant 但首包未到时退出，匹配首包触发原 grant 清理，其他 grant 首包仅确认旧授权终结 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.preparation.late-first-state.cannot-beat-absolute-deadline` | 即使超时计时回调尚未执行，超出准备原期限的首包也不能安装 ready，只能按事实清理 | Service + 可控时间 / 授权流 | ⬜ | 同上 |
| `bridge.preparation.catalog-replacement.retains-original-result-identity` | 真实准备 Provider 经 Catalog 替换精确取消旧申请，迟到 grant 属于旧 session，新 session 可独立安装和清理 | Provider + 可控 Device | ⬜ | `test/bridges/unity_device/unity_preparation_provider_test.dart` |
| `bridge.preparation.container-dispose.ignores-late-cleanup-callbacks` | 活动授权的 Provider 容器销毁时清理观察；取消完成后的异步回调及后续事件不得读取已销毁容器或执行归约 | Provider + 可控 Device | ⬜ | 同上 |
| `bridge.preparation.catalog-exit.does-not-release-ended-session` | Catalog 更新尚未通知监听者时同步退出，仍先确认旧 session 终结，不误释放旧 grant | Provider + 可控 Device | ⬜ | 同上 |
| `bridge.preparation.account-switch.isolates-late-old-grant` | 切换账号后旧申请的迟到 grant 留在原身份台账，不能安装到新 visit | Provider + 可控 Device | ⬜ | 同上 |
| `bridge.availability.projection.keeps-latest-and-orders-payloads` | 最新投影、普通停止延后反馈、关闭与开启顺序及匹配入队回执 | Service | ⬜ | `test/bridges/unity_device/unity_device_availability_publisher_test.dart` |
| `bridge.availability.invalid-projection.rejects-open-without-ready` | 没有 ready 时不允许发布播放或开放门槛 | Service | ⬜ | 同上 |
| `bridge.availability.slots.bound-pending-and-preserve-timeout` | 普通与强制关闭槽固定有界，超时不释放底层请求，恢复只发送最新状态 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_availability_send_pump_test.dart` |
| `bridge.availability.failure.waits-for-explicit-recovery` | 传输失败不循环重试，显式恢复后合并发送 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.availability.visit-change.retains-original-slots` | 切换 visit 不释放旧请求槽，旧请求结束后仅发送新 visit 的最新状态 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.relay-before-ack.accepts-current-proof` | relay 完成先于 queued 回执时独立确认关闭同步，不提前释放请求槽 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_communication_coordinator_test.dart` |
| `bridge.communication.device-consumer.stops-legacy-broadcast` | 同步消费者接管三类设备消息，门槛拒绝也不转发旧链路；非设备消息继续广播 | 平台通道 + Service | ⬜ | 同上 |
| `bridge.communication.production-cutover.consumes-device-messages` | 生产默认接线同步消费设备消息，非设备消息继续广播，旧链路收不到设备消息 | 平台通道 + Provider | ⬜ | 同上 |
| `bridge.communication.production-shadow.preserves-legacy-broadcast` | 显式选择旧模式时保留影子观察和旧链路消息广播，供 F5 移除前的兼容测试使用 | 平台通道 + Provider | ⬜ | 同上 |
| `bridge.communication.cold-start.observes-relay-after-ready` | 冷启动期间不启动 relay 限期，就绪后按原期限故障并以新关闭代次恢复 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.handshake-timeout.rejects-late-token` | 启动期限涵盖握手，逾期后拒绝迟到 token | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.early-host-state.waits-for-matching-handshake` | 提前到达的宿主可 relay 事实只在匹配握手后采用；无 token 时不提交状态 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.old-host-events.cannot-affect-new-visit` | 旧宿主失效和 relay 完成事件不能关闭或确认新 visit 的关闭同步 | Service + 可控宿主事件 | ⬜ | 同上 |
| `bridge.communication.late-proof.cannot-beat-absolute-deadline` | 定时器尚未执行时，超出绝对 relay 期限的完成证明仍被拒绝 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.host.handshake-after-exit.cannot-bind-new-visit` | 退出后迟到的旧握手只取消原进入身份，不绑定或关闭新 visit | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_host_visit_lifecycle_test.dart` |
| `bridge.host.handshake.binds-while-show-pending` | Dart 宿主协调器在显示 Future 未完成时绑定握手并保持关闭状态 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.host.handshake-timeout.cancels-original-entry` | 握手挂起至启动期限时立即取消原生原进入身份，不占状态提交槽 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.host.recovery.replaces-unbound-handshake-identity` | 无 token 的恢复重新签发进入身份，迟到旧握手只取消原操作 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.host.late-show.checks-original-startup-deadline` | 显示 Future 迟到时主动检查原启动期限，不确认过期显示 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.host.inactive-account.rejects-handshake-before-session-event` | 账号失效后，即使会话事件尚未归约，迟到握手也不能绑定宿主 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.host.show-after-exit.cancels-only-original-entry` | 显示 Future 迟到时只收尾原宿主进入操作，不确认新 visit 已显示 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.output-stopping.reuses-original-request` | 等待 outputStopping 沿用原 deadline，已有申请时不重复申请 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/device_preparation_coordinator_test.dart` |
| `bridge.preparation.deadline.late-grant-is-released` | 原期限到达后取消申请，迟到 grant 先登记，再在匹配授权事实出现后精确释放 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.timeout.enters-shared-reducer` | 准备超时回调经共享同步归约入口处理原操作 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.facts.rejects-different-session` | 能力事实来自其他物理 session 时不申请输出 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.confirmation.retains-original-deadline` | 授权后等待首包确认仍受原准备期限约束 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.sessions.prepare-independently` | 一台准备挂起不阻止另一台获批并确认，超时只影响原 session | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.foreign-grant.rejects-without-release` | 异常返回其他 owner 的 grant 时拒绝并避免越权释放 | Service | ⬜ | 同上 |
| `bridge.preparation.cancel.late-grant-released-once` | 取消后原结果仍被消费，确认原 grant 当前有效后才精确释放一次 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.cancel-visit.preserves-new-visit` | 旧 visit 取消不影响新 visit 的准备身份 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.request-failure.is-terminal` | 请求异常后不重复申请或再次超时 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.cancel-unconfirmed.releases-original-grant` | 授权后确认前取消，已有匹配授权事实时只释放原 grant 一次 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.late-grant.waits-for-authoritative-state` | 退出后的迟到 grant 面对无首包、transitioning、匹配原 grant、另一 grant 四种事实时分别跟踪或释放 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.preparation.exit.cleans-confirmed-and-pending-grants` | 退出时遍历已确认 grant 并取消未完成申请，迟到 grant 仍按原身份清理且幂等 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.preparation.cleanup-unknown.blocks-same-session-only` | 原 session 清理未知时新 visit 不复用，新物理 session 可独立申请 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.preparation.cancel-timeout.retains-late-grant-responsibility` | 取消超时与 alreadyCompleted 均不丢原 result；迟到 grant 确认后只释放一次 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.preparation.session-replacement.retains-old-release-call` | 原 release 超时后新物理 session 可申请，旧调用仍按原身份跟踪至迟到完成 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.preparation.observation-failure.shares-recovery-across-visits` | 切号与新 visit 共用同 session 的观察恢复与清理隔离，恢复后只释放原 grant 一次 | Service + 可控授权流 | ⬜ | 同上 |
| `bridge.preparation.cancel-race.isolates-old-session-only` | 原取消超时隔离旧 session，新物理 session 可获批；旧 grant 迟到后只按原身份清理 | Service + 可控 Future / 授权流 | ⬜ | 同上 |
| `bridge.ready.grant.waits-for-active-first-state` | 获批本身不发布 ready，须等待匹配授权状态并忽略旧 revision | Service + fake Device | ⬜ | `test/bridges/unity_device/device_ready_coordinator_test.dart` |
| `bridge.ready.foreign-grant.preserves-original-preparation` | 同设备其他 grant 不能确认或取消当前准备，原 grant 首包仍可确认 | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.installation.requires-first-state-and-sequencer` | 授权首包确认后才安装具备 sequencer 的 ready，较新 revision 更新投影，失权精确清理 | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.transitioning.removes-route-and-cleans-reappearing-grant` | transitioning 撤下原路由；原 grant 再次有效时精确释放且不复活 | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.ambiguous-transition.revokes-without-proof` | 无法证明 grant 归属的过渡状态不会被当成自有 idle | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.late-idle.keeps-old-route-closed` | 路由失效后原 idle 期限和 Future 继续跟踪，迟到成功不复活 ready、未知状态不释放 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.ready.install-rejection.cleans-confirmed-grant-once` | 安装失败后的已确认 grant 交台账按最新授权事实清理且不重复释放 | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.stale-session.rejects-before-install` | 首包到达前 session 失效时不安装 ready 并释放原 grant | Service + fake Device | ⬜ | 同上 |
| `bridge.ready.old-grant.cannot-remove-new-watch` | 旧 grant 的失效不移除新 grant 观察与 ready | Service + fake Device | ⬜ | 同上 |
| `bridge.executor.channels.filter-to-idle` | 不支持的通道过滤后全零产生 idle 命令，失效执行器不再投影帧 | Domain | ⬜ | 同上 |
| `bridge.executor.idle.registers-at-receipt-time` | 过滤后全零在接收时刻登记停止，后续帧不清除停止边界 | Domain | ⬜ | 同上 |
| `bridge.executor.binding.rejects-mismatched-identity` | 执行器拒绝其他 session 或 owner 的 grant | Domain | ⬜ | 同上 |
| `bridge.dispatch.scope.never-expands-after-ingress` | 接收时固定目标，后续新增设备不能进入已捕获帧 | Domain | ⬜ | `test/bridges/unity_device/device_output_dispatch_test.dart` |
| `bridge.dispatch.queued-scope.drops-only-invalid-branch` | 队列执行时只剔除旧绑定，健康分支持续，替换设备不进入旧快照且原期限不续期 | Domain | ⬜ | 同上 |
| `bridge.dispatch.frame.rechecks-fixed-binding-and-window` | 原绑定和原时间窗口决定提交资格，重连不能改绑 | Domain | ⬜ | 同上 |
| `bridge.dispatch.idle.registers-per-fixed-executor` | 能力过滤后的停止仅登记在对应执行器 | Domain | ⬜ | 同上 |
| `bridge.dispatch.ingress.rejects-mismatched-time` | 信号与绑定快照的入站时间不一致时拒绝 | Domain | ⬜ | 同上 |
| `bridge.sequencer.pending.retains-only-latest-frame` | 同设备提交在途时只保留最新候选，按序发出 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/device_output_sequencer_test.dart` |
| `bridge.idle.old-timer.cannot-reschedule-new-stop` | 已排队的旧停止计时回调不能续期或改变下一次停止操作 | Service + 可控计时器 | ⬜ | 同上 |
| `bridge.idle.new-playback.waits-for-original-stop` | 新播放代次仍等待同一 grant 的原 idle 结果，再提交新帧 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.idle.earlier-stop.shortens-inflight-observation` | 更早停止边界同时缩短停止意向和在途 idle 的原观察期限 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.unregistered-grant.rejects-executor` | 未登记 grant 不能创建执行器或盲目释放 | Service + fake Device | ⬜ | 同上 |
| `bridge.output.transitioning-idle.retains-deadline-and-cleans-once` | 路由撤下后挂起 idle 保留原期限，未知时不释放，确认原 grant 后只释放一次，健康设备继续 | Service + 可控授权流 / Future | ⬜ | 同上 |
| `bridge.output.pending-stop.preserves-budget-after-route-loss` | idle 尚未发出而前一 submit 挂起时，路由失效后仍按停止原期限记录超时，迟到 submit 不发 idle | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.late-safety-failure.retains-original-session-lock` | 旧路由撤下后的迟到安全失败只锁定原 session，不触发未知授权的释放 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.sequencer.submit-result.enters-shared-reducer` | 设备提交结果在共享同步归约入口内通知原执行器 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.expired-window.never-submits` | 调度延迟导致窗口到期后不提交 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.expiry.registers-stop-before-next-frame` | 有限帧到期登记停止并阻止后续帧越过 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.devices.progress-independently` | 一个设备调用挂起不阻止另一设备提交 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.executor.rejects-duplicate-owner` | 同一执行器不能创建并行提交器 | Service | ⬜ | 同上 |
| `bridge.sequencer.stale-result.does-not-submit-pending` | 旧绑定结果返回时不继续提交待发帧 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.barrier.waits-before-next-submit` | 旧 submit 收敛后执行 idle，idle 接受前不提交新帧 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.repeated-stop.keeps-earliest-deadline` | idle 在途时重复停止合并，保留最早停止期限 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.timeout.includes-prior-submit-wait` | 停止预算包含等待前一 submit 的时间，迟到结果不续播 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.delay.pre-stops-active-frame` | 正延迟新帧在旧帧活动时先完成 idle | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.old-generation.still-stops-original-grant` | 播放代次变化不丢弃原 grant 的停止 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.rejected.never-releases-pending-frame` | idle 被拒后不提交待发帧并使执行器失效 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.rejection.closes-before-callback` | 提交被拒时先关执行器，回调重入不能继续输出 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.wait-expiry.drops-stale-frame` | 等待停止期间超过原始窗口的帧不会被提交 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.idle.late-timer.uses-original-frame-end` | 有限帧到期计时器延迟时停止预算仍从原 endAt 起算 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.submit-timeout.releases-only-hung-grant` | submit 超时立即清理原 grant，另一设备继续运行，迟到结果不续播 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.submit-result.checks-absolute-deadline` | 计时器迟到时返回结果仍主动检查原 submit 期限 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.safety-failure.retains-exact-session-lock` | 安全失败跨 visit 保留精确 session 锁，不隔离新物理 session | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.submit-rejection.retains-safety-failure` | submit 返回安全失败时隔离原 session 并精确清理原 grant | Service + 可控时间 | ⬜ | 同上 |
| `bridge.output.idle-error.releases-original-grant` | idle 抛错后清理原 grant，待发帧不再提交 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.sequencer.replacement.accepted-supersedes-old-expiry` | 新帧在途时旧帧到期，新帧接受后不执行旧到期停止 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.device-manager.idle-barrier.blocks-later-submit` | 真实 Device Manager 下连续帧直接更新，idle 结果未收敛时后帧不能到达 adapter | Service + 真实 Manager | ⬜ | `test/features/device/application/control/device_control_manager_test.dart` |
| `bridge.device-manager.story-window.does-not-create-device-expiry` | Bridge 向未修改真实 Manager 提交无 Device duration 的帧，推进 Manager 时钟不会产生内部自动停止 | Bridge + 真实 Manager + recording adapter | ⬜ | 同上 |
| `bridge.device-manager.stalled-idle.preserves-other-device` | 真实 Manager 的一台设备 idle 挂起时，另一台设备经独立 Bridge sequencer 提交并保持授权 | Bridge + 真实 Manager + 可控 adapter | ⬜ | 同上 |
| `bridge.grant-ledger.manager-stop-failure.preserves-safety-lock` | 真实 Manager 的 release 返回与安全停止失败分别记录，保留该 session 安全锁 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.ready.manager-idle.preserves-matching-authorization` | 真实 Manager 的正常 idle 等待和成功期间原 grant 仍有效，ready 不撤下 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.preparation-manager.ready-idle-takeover.preserves-exact-ownership` | 准备生命周期与未修改真实 Manager 组合，验证授权安装、正常 idle、合法接管和精确旧资源失效 | Bridge + 真实 Manager + 可控 adapter | ⬜ | 同上 |
| `bridge.ready.manager-takeover.invalidates-old-route-without-release` | 真实 Manager 同来源接管的 transitioning 撤下旧路由，不额外释放旧 grant 或影响新持有者 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.grant-ledger.manager-replaced-grant.does-not-release-new-owner` | 真实 Manager 首包确认旧 grant 已终结时不误释放当前持有者 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.grant-ledger.manager-unavailable.ends-binding` | 真实 Manager 返回目标不可用时确认旧绑定终结，不虚构停止成功 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.grant-ledger.manager-exit.releases-all-exact-grants` | 两个真实 Manager 输出 session 的 Story grant 均按原身份释放并收敛 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.grant-ledger.manager-session-end.terminates-old-binding` | 真实 Manager 断连配合精确 session 终结事实，不对旧 grant 追加释放 | Service + 真实 Manager | ⬜ | 同上 |
| `bridge.cleanup.cancel.waits-for-original-result` | 取消返回后仍等待原请求结果，重复取消复用原调用 | Service + 可控时间 | ⬜ | `test/bridges/unity_device/device_cleanup_tracker_test.dart` |
| `bridge.grant-ledger.app-lifetime.survives-view-rebuild` | 页面数据观察重建后应用级 grant 台账仍保持同一实例 | Provider + fake Device | ⬜ | 同上 |
| `bridge.cleanup.late-completion.checks-absolute-deadline` | 定时器延迟执行时，迟到的取消和释放结果仍先记录超期，再收尾原调用 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.provider.survives-data-rebuild` | 用户数据依赖重建不替换应用级清理跟踪器 | Provider | ⬜ | 同上 |
| `bridge.cleanup.release.requires-binding-termination` | release 返回不代表旧绑定终结，旧 revision 不作为证明 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.timeout.isolates-only-exact-session` | 清理超时隔离原 session，迟到明确事实收敛后解除隔离 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.safety-failure.retains-session-lock` | 安全停止失败独立保留，不被 release 正常返回覆盖 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.late-grant.remains-isolated-until-release` | 取消超时后迟到 grant 仍精确释放且隔离直至收敛 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.initial-observation.does-not-infer-termination` | 无已知 revision 时首包仅作基线，不推断本次释放成功 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.initial-safety-failure.retains-lock` | 首次观察即为安全失败时保留原 session 安全锁 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.cleanup.catalog.replacement-ends-exact-session` | Catalog 中 session 替换只终结旧清理绑定，清理变化进入 Bridge 归约 | Service + 可控时间 | ⬜ | 同上 |
| `story.next-entry.accepted.notifies-before-enter` | 无效下一篇请求不通知；有效请求在发送 enterScene 前通知 Bridge | Service | ✅ | `test/features/story/application/story_next_entry_test.dart` |
| `story.exit.stale-after-send.does-not-hide-new-visit` | 旧 exitScene 发送挂起期间出现新 visit 时，旧退出不再调用 Flutter 容器切换 | Service + controllable transport | ⬜ | 同上 |
| `bridge.signal.aliases.preserve-original-window` | 解析强度限幅和 timing 别名，并保留原接收时间窗口 | Service | ✅ | `test/bridges/unity_device/unity_signal_test.dart` |
| `bridge.signal.invalid-timing.is-rejected` | 非法时序或强度输入拒绝，缺省通道为零 | Service | ✅ | 同上 |
| `bridge.signal.deadline-overflow.is-rejected` | 接收时间非法或开始、结束期限溢出时拒绝信号 | Service | ✅ | 同上 |
| `bridge.binding.snapshot.retains-received-scope` | 绑定快照保留接收时间及原 grant，不随原集合修改而变化 | Service | ✅ | `test/bridges/unity_device/unity_output_binding_test.dart` |
| `bridge.binding.stale-revocation.preserves-current` | 旧 grant 撤销不会移除新 grant，已有快照保留原绑定 | Service | ✅ | 同上 |
| `bridge.binding.unconfirmed-grant.is-rejected` | 未获授权状态确认的 grant 不进入绑定集合 | Service | ✅ | 同上 |
| `core.platform.unity-ingress.records-before-broadcast` | 平台消息固定接收时间并同步通知接收器，然后才异步广播 | 平台通道 | ✅ | `test/core/platform/unity_bridge_test.dart` |
| `core.platform.unity-ingress.consumer.routes-before-broadcast` | 同步消费者可消费设备消息，其他消息继续异步广播 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.consumer-failure.does-not-forward` | 同步消费者异常时不将消息送入旧广播链路 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.old-unregister.preserves-current` | 旧注册的注销回调不能清除后来注册的接收器 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.pending-relay.preserves-host` | 未完成 relay 时仍保留宿主身份供停止消息校验 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.envelope.keeps-receipt-time` | 接收入站时只取一次单调时间，封装后的时间不随后续时钟变化 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.evidence.preserves-native-context` | 保留原生入站时固定的身份、门槛和关闭证据 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.bad-evidence.is-unavailable` | 缺失或错误的原生证据不能构造有效证据 | 平台通道 | ✅ | 同上 |
| `core.platform.unity-ingress.failure-preserves-broadcast` | 同步接收器异常不阻断原有消息广播 | 平台通道 | ✅ | 同上 |
| `bridge.capability.session.copies-frozen-facts` | 从同一 runtime source 复制会话与能力，通道快照不可修改 | Provider | ✅ | `test/bridges/unity_device/compat/device_session_capability_adapter_test.dart` |
| `bridge.capability.missing-facts.stays-unavailable` | runtime 缺能力事实时不提供能力快照 | Provider | ✅ | 同上 |
| `bridge.ingress.closed-evidence.stays-rejected` | 接收时门槛关闭及缺失证据均拒绝 | Service | ✅ | `test/bridges/unity_device/unity_ingress_gate_test.dart` |
| `bridge.ingress.old-generation.stays-rejected` | 就绪失效恢复后旧门槛代次不能放行 | Service | ✅ | 同上 |
| `bridge.ingress.stale-relay.is-rejected` | 不满足当前关闭同步最低 revision 的 relay 证明不能放行 | Service | ✅ | 同上 |
| `bridge.handshake.stale-result.cannot-bind` | 旧进入握手或超过启动期限的握手不能绑定 | Service | ✅ | 同上 |
| `core.platform.host-handshake.identity.matches-entry` | 握手返回本次进入身份和宿主 token，取消携带同一进入身份 | 平台通道 | ✅ | `test/core/platform/native_bridge_test.dart` |
| `core.platform.host-handshake.invalid-reply.is-rejected` | 宿主回复的进入身份不匹配时拒绝绑定 | 平台通道 | ✅ | 同上 |
| `core.platform.host-display.preserves-entry-identity` | 显示请求携带原进入身份并拒绝空身份 | 平台通道 | ⬜ | 同上 |
| `core.unity-host.entry.rejects-invalid-identity` | 进入身份为空、握手身份不匹配或 token 非法时拒绝 | Domain | ⬜ | `test/core/platform/unity_host_protocol_test.dart` |
| `core.unity-host.state.preserves-unity-payloads` | 状态 envelope 保留原 Unity 消息结构并拒绝非法版本 | Domain | ⬜ | 同上 |
| `core.unity-host.receipt.checks-submission-identity` | 回执必须匹配提交身份及合法状态 | Domain | ⬜ | 同上 |
| `core.unity-host.event.requires-correlated-fields` | 宿主状态与 relay 事件必须携带对应身份字段 | Domain | ⬜ | 同上 |

本节替换此前“Story 管理授权”“有候选就报可用”“toggle(true) 才申请”的目标规则。设备/session/授权与错误枚举仅存在于应用组合层 Bridge；Story 业务只消费 ready/播放协议。播放采用已确定的 v19 兼容策略：新 Unity visit / Flutter 下一篇可在本次准备与初始化门槛完成后重置开启，普通 false 后合法非零信号可恢复原有效播放范围；不判断用户意图或交互来源。这是已接受的兼容性降级，不作为设计漏洞，也不要求所有 false 后必须 true。连接恢复、失权及通信故障的强制关闭保持，ready 必须已完成授权首包确认。前文已通过项仍记录现有生产实现，不能作为目标架构已完成的证据。

以下均是待实现/待执行的契约。串行回归使用未修改的真实 Device Manager；同产品测试由 Device 合法配置上限，不能注入超限快照伪造端到端可用。Unity 实际消费与硬件动作另做当前包真机验证。

本次实施按 UnityBridge 文档“本次兼容改造的具体接线”验收：从现有 Flutter showUnity / requestNextStory 入口建立进入重置，直接消费原 Unity toggle / signal / signalEnded / storyEntered 消息；Bridge 用原 Device requestOutput / watchOutputState / submit / submitIdle / releaseOutput 及既有内部只读投影完成设备编排。生产变更只涉及 Story 接线和 Bridge，包括 Android / iOS 应用宿主通信桥；不改 Unity C# / 包 / JSON / handler，不增改 Device API / 模型 / 仲裁 / 默认时序，不要求 Resonance / Controller 迁移。缺少源消息信息的限制按已接受降级记录，不通过修改 Unity 补字段、true 或 ACK 来消除。


#### 3.4.1 硬件准备与 ready 承诺（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.prepare.connection-without-grant-is-not-ready` | 只有 Runtime ready、能力完整或可申请 target 均不发布 true；原 request 未完成、outputStopping 和 grant 待首包都为 false/false | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.first-snapshot-confirms-exact-grant` | granted 返回后原子订阅首包确认 target/session/grantID，且执行器可用才安装 ready；先撤销再首包时全程不报 true | Bridge + controllable Device fake | 🟡 |
| `bridge.ready.play-command-does-not-request-authorization` | 已发布 ready 后收到 toggle(true)，直接打开已准备分支，不调用 requestOutput，也不等待新的 grant；请求计数严格不变 | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.initial-visit-acquires-while-playback-off` | 新 visit 准备期间关闭，Bridge 为当前 exact session 准备资源且不提交非零帧；进入意向有效并完成初始化门槛后可发布 true/true，否则 true/false，不要求 Unity 补 true | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.new-session-restores-ready-without-replay` | 无设备进入后连接或 BLE 恢复为新 session，Bridge 一次准备新资源；成功为 true/false，不复用旧 grant，不由就绪事件开启播放、不补已识别旧帧；不据此宣称能拒绝恢复后首次到达的无标识迟到 true | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.one-attempt-per-visit-exact-session` | 同 visit 同 session 准备拒绝或授权撤销后，列表刷新、信号、toggle、unityReady 不循环重申；新 visit/新 physical session 有独立一次准备资格 | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.stop-waiting-remains-internal` | 正常 outputStopping 保留原请求等待；无 ready 输出时仍向外 false/false，不取消、不重申、不伪造就绪 | Bridge + controllable Device fake | 🟡 |
| `bridge.ready.multiple-targets-are-independent` | 一台已准备就可以 true，其他台仍申请不阻塞；最后 ready 失效立即移除/关闸并主动发 false，局部故障不误清另一台 | Bridge + controllable Device fake | 🟡 |


#### 3.4.2 Bridge 内部失败矩阵（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.result.frame-rejections-preserve-prepared-grant` | invalidFrame/unsupportedChannel 只丢本帧，保留确认 grant 与此前合法调度；不输出停机成功、不改判授权撤销 | Bridge + controllable Device fake | 🟡 |
| `bridge.result.real-unavailability-removes-ready` | grantRevoked/targetUnavailable 立即移除捕获 grant 的 ready/活动绑定并清待发；不猜测为正常替换，同 session 不自动抢回 | Bridge + controllable Device fake | 🟡 |
| `bridge.result.safety-failure-locks-exact-session` | 安全失败锁住原 physical session，跨重建/visit 保留；新 session 可准备空闲资源，但不自动非零输出 | Bridge + controllable Device fake | 🟡 |
| `bridge.result.state-and-submit-are-idempotent` | 状态撤销与提交拒绝交错只清理对应操作；输出写失败后的 idle 不复活授权，safetyStopFailed 升级锁定 | Bridge + controllable Device fake | 🟡 |
| `bridge.result.late-ordinary-rejection-cannot-detach-new-grant` | 旧订阅/请求/帧的拒绝不能拆掉新 grant；旧 session 不污染新 session；取消后迟到获批孤立 grant 精确 release | Bridge + controllable Device fake | 🟡 |
| `bridge.result.late-safety-failure-keeps-session-scope` | 旧 visit 的安全失败若仍属同一实际连接，锁定该 session；不同新 session 不被锁住 | Bridge + controllable Device fake | 🟡 |
| `bridge.result.story-does-not-receive-authorization-errors` | Bridge 内部处理所有授权/安全/时序失败，Story 业务模型和回调不包含 target/grant/申请枚举，只收到 ready/播放状态 | 架构边界 + Bridge contract | 🟡 |

#### 3.4.3 Bridge 次级方案：每设备串行调用（待实施）

本节以未修改的 Device Manager 为被测依赖。原先“Bridge 不等 Future、屏障由 Device 完整保证”的验收要求撤销；只修改 Bridge 执行器，不修改 Device 代码/公共接口来让测试通过。串行调用必须与 3.4.12 的 Bridge 托管时序同时实现，不能继续透传有限 duration 触发 Manager 自动停止。

submit accepted 是逻辑接收，不是 BLE 写完成。API 顺序用例不能替代 3.4.16 的 Sender/GATT 链路验证；停止传输顺序依赖既有 submitIdle 停止契约与实际 GATT 队列，不能用即时成功的 fake stop 证明旧物理写排空。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `story.bridge.order.one-in-flight-call-per-exact-device` | 挂起 A 的 submit Future，B/C 仅留 Bridge 最新待发槽，不调用 Device；A 收敛后只提交仍有效的最新帧，避免 Bridge 自己替换排队中未返回 A | Service + controllable output | 🟡 |
| `story.bridge.order.idle-waits-for-current-submit-result` | A→I→B：I 到达立即清除本地旧待发，但 A 返回前不调用 idle；A 收敛后才 idle，等待的是提交结果而非整段 duration | Service + controllable output | 🟡 |
| `story.bridge.order.adapter-stop-start-is-not-stop-completion` | 真实 Manager 已发 adapter.stop 但停止 outcome 仍挂起，B 只能留 Bridge，Device submit 与 adapter.submit 均不能接收 B；idle accepted 后才提交 | Story + 未修改的 Device Manager + recording adapter/transport | 🟡 |
| `story.bridge.order.idle-failure-drops-successor` | idle 返回 targetUnavailable/grantRevoked/safetyStopFailed 时丢弃全部后继帧，按失败矩阵清理并通知 Unity，不借 Future 完成继续队列 | Bridge + 未修改的 Device Manager | 🟡 |
| `story.bridge.order.latest-pending-frame-keeps-original-window` | 等待中只保留最新合法帧，坏输入不覆盖；Bridge 按原 start/end 等开始和触发停止，过期帧不提交，不重新得到完整时长；Device 收到的时序始终 null/0 | Service + fake clock | 🟡 |
| `story.bridge.order.repeated-idle-keeps-local-cancellation-boundary` | A→I→B→J：J 清掉仍在 Bridge 的 B；同 grant、I 后没有 submit 时允许共享 I 的结果，idleEpoch 改变不导致丢失当前停止结果或补播 B | Service + controllable idle | 🟡 |
| `story.bridge.order.real-unavailability-is-never-reclassified` | 真正返回 targetUnavailable 仍终止对应意图，不猜测为替换取消、不改判 accepted；本地 superseded 只用于尚未调用 Device 的待发帧 | Service + recording results/state | 🟡 |
| `story.bridge.order.timeout-quarantines-without-releasing-next-frame` | submit/idle Future 永不完成：有限观察期限后只关闭该设备执行器/活动绑定、清空其后继帧并请求主动清理；不以 timeout 继续该分支 B，不伪造 safetyStopFailed，同 session 未收敛前不重建执行器；其他活动设备的整体播放代次及开启状态不变 | Service + fake clock | 🟡 |
| `story.bridge.order.independent-device-executors` | 同一 Unity 帧对 ONE/MIO 分支同步进入独立执行器，一台 submit 或 idle 挂起不阻止另一台输出；纯 swing 对 MIO 登记停止，不依赖 ONE Future | Service + controllable outputs | 🟡 |
| `story.bridge.order.delayed-replacement-prestops-explicitly` | 新帧有正 delay 且旧帧在输出时先显式 idle 并等待成功；Bridge 不早于原 startAt 提交 null/0 帧，不向 Manager 传正 delay，停止等待不重置窗口、不循环预停 | Bridge + 未修改的 Device Manager + fake clock | 🟡 |
| `story.bridge.order.late-completion-never-reopens-closed-intent` | 退出/超时/新 session 后旧 submit/idle 成功不得补发、恢复旧开关或解除隔离；正常 idle 全程保留有效 grant/ready，accepted 只推进停止屏障，不覆盖最新 enabled；安全失败按原 exact session 处理，不污染另一设备/新 session | Provider + controllable calls/state | 🟡 |



#### 3.4.4 单一信号流、能力与产品无关（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.input.single-unity-signal-fans-out` | 只注入一次无设备字段的双通道信号，各已准备活动分支共享 messageSequence，分别按各自 supportedChannels 构造帧 | Bridge + controllable Device fake | 🟡 |
| `bridge.input.mio-filters-swing-before-manager` | vibration-only 分支不含 swing key，真实 Manager 接受；双通道分支原帧不被修改 | Bridge + 未修改的 Device Manager | 🟡 |
| `bridge.input.filtered-zero-idles-previous-output` | 原先正在 vibration 的单通道设备收到纯 swing，登记停止并等待 idle；双通道设备继续 swing，设备间独立 | Bridge + controllable Device fake | 🟡 |
| `bridge.input.values-and-timing-are-validated` | 强度缺省/限幅，timing 别名；非法 duration/delay 丢弃且不覆盖合法待发，不中断订阅 | Bridge + controllable Device fake | 🟡 |
| `bridge.targets.product-agnostic-capabilities` | 不向 Bridge 提供产品字段，新增产品只要 Device 准入并提供能力即可适配；Bridge 无型号白名单 | Bridge + controllable Device fake | 🟡 |
| `bridge.targets.same-product-devices-and-device-limit` | 合法不同设备即使同产品也各自独立；Device 准入拒绝/冲突按普通不可用处理，Bridge 不合并、不计上限、不挑一台绕过 | Bridge + Device 准入/目标投影 | 🟡 |
| `bridge.targets.confirmed-session-only` | 排除扫描候选、未确认连接、仅 binding 能力及旧 session，不主动连接、不用旧属性推断新能力 | Bridge + controllable Device fake | 🟡 |


#### 3.4.5 停止、播放与授权保留（待实施）

本节按已确定的 v19 兼容规则验收：普通 false 停止当前播放，后续合法非零帧可恢复原仍有效精确绑定，不要求中间出现 true；用户关闭后若 Unity 继续发帧也可能恢复，是已接受的兼容性降级。强制失效后的关闭不适用此例外；同时验证普通停止不立即回灌 false、进入 / 重同步按最新状态反馈 Unity。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.play.off-keeps-confirmed-preparation` | toggle(false) 立即关闸并清待发，正常串行 idle 全程保留有效 grant/ready，停止成功只确认屏障完成；不调用 release 再次等待申请 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.normal-idle-preserves-ready-and-play-command` | 唯一已确认 grant 正常 idle 待确认时仍 ready，signalEnded/全零/章节切换不改播放命令，不发 false/false；只有失败或超时移除资源 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.true-uses-prepared-channels-only` | toggle(true) 按已有 ready 通道建立播放代次，不请求授权；无 ready 时拒绝播放、不缓存等待后自动播放 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.protocol-does-not-prove-user-click` | 不提供交互来源字段，同样将 Unity 内部请求转换为 true 开始/重播、false 停止；重复 true 对当前有效播放幂等，出站回包不能回灌命令 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.ordinary-false-allows-v19-nonzero-resume` | 有效播放后 false→非零 signal，无后续 true：新代次仅恢复原仍有效精确绑定，旧 idle accepted 后输出；准备中、强制关闭或无兼容范围时仍丢弃，不缓存补播、不新增申请 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.partial-recovery-does-not-auto-join` | A 仍输出时 B 恢复可准备，但不自动加入活动集合；普通 false 后非零兼容恢复仍只选原有效绑定，显式 true / 新进入重置才可选择 A/B 当前 ready 通道，不再申请 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.exit-releases-all-prepared-grants` | 退出/账号终止结束准备和播放，解绑全部 ready，取消请求、释放有效 grant；一个设备清理失败不阻止其余及界面收尾 | Bridge + controllable Device fake | 🟡 |


#### 3.4.6 初始状态与 Unity 缓存（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.visit.initial-off-is-distinct-from-preparing-authority` | 准备期间 playbackEnabled=false，Bridge 登记一次本次进入开启意向；准备与初始化门槛完成才消费，不由 Story 初始化持有授权或发起 Device 请求 | Bridge + controllable Device fake | 🟡 |
| `bridge.visit.v19-entry-reset-is-independent-of-unity-cache` | Unity 缓存 false/true 均先同步本 visit 关闭状态；随后只有本次进入意向有效且 ready / 门槛满足才按 v19 同步开启，不依赖缓存或补发入站 true，不重放旧强度 | Flutter/宿主 + 当前 Unity 包 | 🟡 |
| `bridge.visit.bootstrap-signals-and-commands-are-not-replayed` | 当前关闭状态对 relay 完成前在原生入口收到的 signal/true 直接丢弃，不因 Flutter 处理延迟跨过门槛而补执行；ready 前信号也不缓存，设备准备和退出不等待此门槛 | Bridge + controllable Device/native fake | 🟡 |
| `bridge.visit.capability-loading-and-stopping-share-finite-budget` | 能力 loading/停止等待在内部准备预算内处理，事件刷新不延长期限；超时分支不报 ready、不继续提交 | Bridge + controllable Device fake | 🟡 |
| `bridge.visit.old-capability-cannot-prepare-new-session` | 兼容适配器的 session/冻结能力一起捕获，异步准备后重新核验，新 session 不套旧快照；无 session 的 DeviceContext 异步结果不作为归属证明，旧 request 迟到获批须清理 | Bridge + controllable Device projection/actions | 🟡 |
| `bridge.visit.storage-rebuild-keeps-ready-preparation` | 数据 service loading→ready 重建不丢 Bridge 的准备/grant/关闭闸门，不触发重复申请；Story 本身不缓存 Device 状态 | Bridge + controllable Device fake | 🟡 |
| `bridge.visit.old-events-do-not-pollute-next-visit` | 退出/切号关闭 ready 与闸门，旧 granted/首包/消息回执不能使新 visit 就绪或开启 | Bridge + controllable Device fake | 🟡 |

#### 3.4.7 Unity 状态传输挂起与迟到投递（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `story.bridge.availability.hung-true-does-not-block-false` | true(r1) 的传输 Future 永不完成；false(r2) 仍在下一次发布调度提交，不等 r1 完成或超时；断言宿主实际接收 r2，不能只断言本地 pending 已改 | Service + controllable transport/host fake | 🟡 |
| `story.bridge.availability.ack-timeout-is-not-delivery` | 统一有限时限到期将尝试标记 deliveryUnknown，保留最新待发；不标记入队成功、不恢复 connected、不触发授权重申 | Service + fake clock | 🟡 |
| `story.bridge.availability.late-ack-cannot-clear-current-pending` | r1 超时后 r2 已提交；r1 的迟到成功/失败不能清除 r2 pending、改变最新快照或占用新观察器；Unity payload 结构不变 | Service + controllable futures | 🟡 |
| `story.bridge.availability.host-rejects-late-stale-true` | 控制原生调用实际到达顺序为 r2=false 后 r1=true，宿主以 visit/revision 丢弃 r1；待发队列的旧 true 也被合并移除，relay 前再次核验 | Android/iOS 原生宿主测试 | 🟡 |
| `story.bridge.availability.host-ack-independent-of-relay` | 挂起 Unity relay/消费，宿主登记快照并及时给出入队回执；新 false 可继续更新，旧 visit 的状态不得进入新显示周期 | Android/iOS 原生宿主测试 | 🟡 |
| `story.bridge.availability.transport-fault-bounds-attempts` | 持续挂起回执不无限重试，保留 false 的独立提交额度；故障期间阻止新 true，后续 false 合并，宿主明确恢复后一次有界补发最新快照 | Service + fake clock/recording transport | 🟡 |
| `story.bridge.availability.recovered-host-delivers-latest-state` | 平台/Unity 暂时不可达期间硬件已禁用；宿主恢复后旧 true 不再投递，当前 Unity 包最终接收最新 false 并处理不可用，提供实际消费证据 | Android/iOS 当前 Unity 包 | ⏸️ |



#### 3.4.8 Story 隔离与真机验收（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `story.boundary.receives-only-ready-output-contract` | Story 仅 begin/end visit 与协议交互，不读取 Device Provider，不传递 target/grant/请求结果，不因授权状态编排 UI | 静态依赖检查 + Story 假 Bridge 测试 | 🟡 |
| `bridge.ready.true-requires-all-preconditions` | 设备已连接但授权拒绝、待首包、首次授权交接停止挂起或本地隔离时不对外报 ready；已有确认 grant 的正常 idle 不算失权；ready 发布路径统一从已安装输出集合归约 | Bridge + controllable Device fake | 🟡 |
| `bridge.ready.real-loss-after-true-is-handled` | 模拟发布 true 后物理断连：本地输出立即失效、旧 grant 被拦，随后推送 false；区分真实新故障与播放时才申请的设计缺口 | Bridge + controllable Device fake | 🟡 |
| `bridge.hardware.recovery-switch-uses-prepared-output` | 当前 Unity 包不可用→准备完成可用但关闭；重新播放不增加授权请求且真实硬件输出；Timeline 停止、重连与初始缓存均验证 | Android/iOS 当前 Unity 包 + 真机 | ⏸️ |
| `bridge.hardware.dual-device-real-profiles` | 一次信号经已准备的 ONE/MIO 分支写各 transport，MIO 正确保留首字节0；局部断连另一台继续，恢复不补播 | 真实 Device/Router/Profile + 真机 | ⏸️ |

#### 3.4.9 Unity 内部选择与协议转换（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.protocol.v19-playback-does-not-infer-user-intent` | 相同 Unity true/false 请求不因推测交互来源而分流；另按已确定规则处理一次进入重置和普通非零恢复，不读取 UI 判断用户意图、不伪造 Unity 入站 true | Bridge protocol contract | 🟡 |
| `bridge.visit.v19-entry-reset-opens-once-after-preparation` | 新 visit / Flutter 下一篇登记一次明确进入开启意向，初始关闭；准备与初始化门槛完成后建立 G 并同步开启，无新信号则无非零输出；重复通知 / 重建 / unityReady 不重置开关或重复建立 G | Bridge + recording output | 🟡 |
| `bridge.scope.unity-code-and-protocol-remain-unchanged` | v19 兼容和新链路均只改 Bridge，Unity C#、包及既有 JSON / handler 不变；Android / iOS 原生通信桥的改造不进入 Unity 业务代码 | 差异审查 + 当前 Unity 包契约 | 🟡 |
| `bridge.scope.v19-adaptation-uses-existing-device-contract` | 新进入从既有 Flutter 回调建立意向；普通 false→非零续播只调用原 submitIdle / submit 并观察原授权流；准备只读既有同 session 能力，输出分支不依赖新增 Device 字段 / 接口，所有兼容状态仅保存在 Bridge | Bridge + 原 Device 接口 / 实际能力投影 | 🟡 |
| `bridge.scope.resonance-controller-keep-existing-device-behavior` | 在未修改的 Device 上回归 Resonance / Controller 现有连接、申请、正常输出、时序、停止 / 释放、失败及重连用例，使用原调用方式及预期；Story 的占用 / 退出沿用既有交接规则，不把 Story 的 v19 兼容分支推广给其他 owner | 原 Device + Resonance / Controller 现有回归 | 🟡 |

#### 3.4.10 Bridge 同版本重同步与改造范围（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.delivery.same-revision-pending-is-retained` | 宿主未就绪时同 revision 重复提交合并为一份 pending，不能因已经见过 revision 丢弃；就绪后必须实际 relay | Flutter + Android/iOS 通信桥 | 🟡 |
| `bridge.delivery.same-revision-retries-failed-relay` | relay 失败、引用缺失或部分状态对成功时不记整组 relayed、不丢 latest pending；桥恢复后允许同 revision 完整重发 | Android/iOS 通信桥 | 🟡 |
| `bridge.delivery.same-revision-relayed-can-resync` | 当前桥接周期已 relay 时普通重复不重排队；unityReady/重显/桥重挂触发合并后一次重同步，不生成新授权或播放代次 | Flutter + Android/iOS 通信桥 | 🟡 |
| `bridge.delivery.stale-failure-cannot-reinsert-old-state` | 新 revision 已接受后旧 relay 失败/重试不能把旧状态放回队列；同 revision 不同 payload 拒绝并记录 | 原生桥状态机 | 🟡 |
| `bridge.delivery.resync-is-not-a-play-command` | 状态对补发只走原 Unity handlers，重复赋值不会回灌入站 true、申请 grant 或重放信号；不向 Unity 暴露版本字段，不新增 Device 接口 | Bridge contract + 当前 Unity 包集成 | 🟡 |

#### 3.4.11 正常 idle、ready 与播放命令正交（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.idle.only-device-stop-pending-is-not-all-devices-lost` | 唯一设备 signalEnded 发起 idle，挂起 outcome：grant 仍 active，connected=true、enabled 保持 true；不解除 ready、不发 false/false，B 仅留 Bridge | Bridge + 未修改的 Device Manager | 🟡 |
| `bridge.idle.zero-filter-and-chapter-stop-preserve-play-command` | 过滤后全零及章节停止均不改变 Unity 播放请求；所有设备同时正常 idle 也不清空 ready；停止成功后只提交当前有效新帧 | Bridge + controllable outputs | 🟡 |
| `bridge.idle.off-then-on-shares-existing-stop-barrier` | false→idle 待确认→true→B：ready 全程保留，无新授权；enabled 以新 true 为准，旧 idle 成功不能写回 false，B 等停止成功才提交 | Bridge + controllable idle/fake clock | 🟡 |
| `bridge.idle.failure-or-timeout-really-removes-ready` | 同样的等待中注入授权撤销、断连、停止失败或超时只移除对应 ready/活动绑定；尚有活动设备则保留整体播放；活动已空但 ready 非空为 true/false，ready 已空才 false/false，不以本地 idle 标记吞掉终态 | Bridge + Device state stream | 🟡 |
| `bridge.idle.initial-acquire-stopping-does-not-count-as-ready` | 首次申请 outputStopping 尚无确认 grant 时仍 false/false，不能套用已准备通道正常 idle 的保留例外 | Bridge + controllable request/state | 🟡 |

#### 3.4.12 Bridge 托管剧情时序，避免内部自动停止竞态（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.timing.device-only-receives-continuous-immediate-frames` | 对有限/连续 duration、正 delay 和各能力分支捕获全部 Device submit：非零帧一律 durationMs=null、delayMs=0；真实 Manager 不为这些帧建立有限 endTimer 或 delayed replacement stop，物理编码仍由原 Profile 完成 | Bridge + 未修改的 Device Manager + recording adapter/fake clock | 🟡 |
| `bridge.timing.expiry-stop-blocks-next-submit` | A Future 已返回，Bridge 到原 endAt 显式 idle；挂起 adapter.stop outcome 后送 B，Device/adapter 均不能收到 B；只有 idle accepted 且 B 未过期才提交，connected/enabled 不因正常到期关闭 | Bridge + 未修改的 Device Manager + recording transport | 🟡 |
| `bridge.timing.deadline-check-precedes-late-dispatch` | 将到期回调暂挂，单调时钟已超过 A.endAt 时收到 B；执行器提交前主动检查 A 到期，先执行停止屏障，不能因为 timer 尚未运行先写 B | Bridge + controllable scheduler | 🟡 |
| `bridge.timing.delay-and-expiry-use-original-window` | 延迟 B 不早于原 startAt 提交；预停/排队使部分窗口耗尽时仍在原 endAt 停止，完全过期不写；两设备使用共同 receivedAt，单台迟滞不重置另一台窗口 | Bridge + fake clock/independent outputs | 🟡 |
| `bridge.timing.replacement-cancels-only-owned-expiry` | B 在 A 到期前已提交但结果挂起，A 到期只登记；B accepted 作废 A 到期事件，旧 timer 不停 B；B 自身已到期则立刻排 B 的 idle，无并发调用 | Bridge + controllable submit/fake clock | 🟡 |
| `bridge.timing.rejected-candidate-preserves-active-deadline` | 新候选坏输入、本地过期或 Device invalidFrame/unsupportedChannel 不取消 A 的原到期事件；B 在途时 A 到期且 B 被拒绝，随后必须显式停止 A；已成功预停不回滚重放 A | Bridge + typed results/fake clock | 🟡 |
| `bridge.timing.expiry-does-not-drop-successor` | A 到期屏障期间 B 留在最新待发槽，不把 A 的定时事件当作晚到 Unity end 清除 B；后续 J/end 仍能明确清除 B，重复停止可按同 grant 规则合并 | Bridge + controllable idle | 🟡 |
| `bridge.timing.continuous-refresh-does-not-prestop-every-frame` | 未到期 A→即时 B→C 无显式停止时直接串行更新，无多余 idle、不重置 sender tick；连续帧没有 Bridge endTimer，有限帧被成功替换后旧 timer 失效 | Bridge + 未修改的 Manager/sender + fake clock | 🟡 |
| `bridge.timing.late-submit-result-cannot-extend-or-resume` | 有限 A 的 submit 挂起到 endAt 后才成功，立即排停止，不延长 A 时长、不先发 B；观察超时则隔离并清理，迟到成功不能恢复；承认在途不可取消写可能晚停，不以计时到点伪造停止成功 | Bridge + controllable submit/idle | 🟡 |
| `bridge.timing.lifecycle-keeps-or-invalidates-timers-correctly` | Story 数据 Provider 重建不丢 visit 执行器计时；false/退出/撤销/session 更换作废旧开始与到期回调；调度恢复先处理过期和停止，不能补写旧帧或让旧 timer 停新 session | Bridge + Provider lifecycle/fake clock | 🟡 |

#### 3.4.13 Story 最高优先级占用与及时退出释放（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.priority.closed-preparation-preempts-existing-owner` | preset/resonance 已输出时进入 Story，准备期间 enabled=false；关闭态申请触发旧来源停止/撤销，停止未成功前不发布 Story ready。确认及初始化门槛完成后可消费本次进入意向开启，但无新帧不发非零输出；不更改现有 Policy | Bridge + 未修改的 Device Manager + recording adapter | 🟡 |
| `bridge.priority.off-and-idle-keep-story-ownership` | Story grant 有效且播放关闭时 preset/resonance 申请被拒绝；toggle(false)、signalEnded、到期、全零和章节切换均不 release，不因停止成功自动让出控制权 | Bridge + 未修改的 Device Manager | 🟡 |
| `bridge.priority.recovery-prepares-with-same-handoff-policy` | visit 内新物理 session 当时已有其他 owner 输出，Bridge 恢复准备仍按现有最高优先级交接；不绕过安全锁，获批后只 true/false，不恢复正强度 | Bridge + 未修改的 Device Manager | 🟡 |
| `bridge.exit.release-start-does-not-wait-for-output-or-host` | 挂起旧 submit/idle Future、Unity exitScene 回包或宿主隐藏：接受退出即关闭旧路由/计时器并发起全部有效 grant 的 release，不把 release 排在旧输出 Future 后；迟到信号不能再提交 | Bridge + controllable calls/host | 🟡 |
| `bridge.exit.every-exit-path-cleans-prepared-resources` | Unity requestExit、Flutter 返回/路由离开、账号终止和进入失败均清理关闭态及播放态资源；取消待批请求，迟到获批精确释放，重复退出幂等，旧清理不能释放新 visit/session grant | Bridge + Provider lifecycle/controllable grants | 🟡 |
| `bridge.exit.devices-release-independently-and-errors-are-tracked` | A 释放挂起/失败不阻止 B release 或界面退出；界面离开后仍观察清理，超时不伪造释放成功或解锁安全失败；被动撤销不重复干预新 owner | Bridge + controllable Device fake | 🟡 |
| `bridge.exit.other-source-requires-fresh-start-after-release` | 停止释放未完成前其他来源不能写；完成后按来源启动流程可新申请并输出，Bridge 不恢复其旧 grant/强度、不代为自动续播 | Bridge + 未修改的 Device Manager + recording transport | 🟡 |

#### 3.4.14 整体播放代次与单设备失败隔离（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.scope.one-device-timeout-keeps-other-playback-generation` | 同一 toggle(true) 建立 G 下 A/B 两分支，分别挂起 A submit 或 idle 直到超时：只移除 A ready/活动绑定、清理隔离 A；B 保留原 G、grant、计时器、待发及屏障，后续信号照常输出，Unity 不收到全局 toggle(false) | Bridge + controllable outputs/fake clock | 🟡 |
| `bridge.scope.local-terminal-results-only-remove-matching-branch` | 对 A 注入撤销、targetUnavailable 或 safetyStopFailed，均不能清空 B 的活动绑定/计时器或推进 G；B 正常 idle 待确认仍是有效活动分支，不误判集合耗尽 | Bridge + Device state/results | 🟡 |
| `bridge.scope.last-ready-loss-closes-global-playback` | A 已隔离、B 最后失效后 active/ready 同时为空，结束 G 并发布 false/false；后续恢复准备只 true/false，不继续 G 或旧帧 | Bridge + controllable outputs/state | 🟡 |
| `bridge.scope.active-empty-with-recovered-ready-requires-new-play` | G 中仅 A 活动，B 后来恢复并已 ready 但未加入 G；A 超时后结束 G，connected=true、enabled=false，不自动向 B 输出；新的 true 建立 G2 后只处理后续帧 | Bridge + controllable outputs/state | 🟡 |
| `bridge.scope.late-completion-cannot-change-other-device-state` | A 超时后旧 submit/idle 成功、失败或旧定时器迟到，只归约 A 的清理/安全事实；不能结束或重建 B 的 G、停 B、清 B 待发或把已终止 A 加回当前代次 | Bridge + controllable callbacks/fake clock | 🟡 |
| `bridge.scope.global-stop-still-cleans-all-active-branches` | Unity false 或退出主动结束整个 G，对全部活动分支分别停止/释放；不因局部失败隔离规则漏停健康 B；正常 signalEnded/到期只执行 idle，不结束 G 或移除活动绑定 | Bridge + recording outputs | 🟡 |

#### 3.4.15 初始化关闭 relay 的可观察门槛（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.bootstrap.queued-and-unity-ready-do-not-complete-off-sync` | Flutter 调用已返回、原生 queued 或收到 unityReady 时，若关闭对仍未 relay，均不能完成门槛；期间 true/signal 丢弃，false/退出立即处理，不阻塞资源准备或 release | Flutter + Android/iOS 通信桥 fake | 🟡 |
| `bridge.bootstrap.off-pair-relayed-completes-without-unity-ack` | 当前 ready 桥先 relay toggle(false)，再 relay bluetoothState，两次返回后经内部通知完成门槛；不需 Unity 消费 ACK。其后可处理新 true，或在 ready 且另有有效进入意向时按 v19 开启；无意向 / 新请求则保持关闭，不补旧帧 | Flutter + Android/iOS 原生桥 | 🟡 |
| `bridge.bootstrap.newer-closed-state-can-complete-initialization` | 初始 false/false 被 ready 后的 true/false 合并替换，只 relay 最新一对仍可完成门槛，不等待消失的旧 revision；connected=true 不等于 enabled=true | Bridge + versioned host fake | 🟡 |
| `bridge.bootstrap.partial-failure-and-stale-completion-do-not-open-gate` | 只转发 toggle(false)、第二条失败/挂起、版本被拒、旧 visit 或旧关闭同步代次完成均不放行；保留当前待同步，超时不伪造成功 | Flutter + native controllable relay | 🟡 |
| `bridge.bootstrap.ingress-order-is-independent-of-dart-callback-order` | 门槛前原生收到 true、Dart 晚处理仍丢弃；门槛后 true 先于内部完成通知到 Dart 时按同入口证据归约，不能误丢；Unity JSON 不新增标识，不判断请求来源 | Flutter + native ordered ingress fake | 🟡 |
| `bridge.bootstrap.relay-notification-does-not-await-queued-future` | 旧 queued 回执 Future 永不完成而原生实际已完成关闭 relay，独立完成通知仍能推进门槛；反向只有 queued、没有 relay 证据不能放行 | Flutter + controllable receipt/relay events | 🟡 |
| `bridge.bootstrap.duplicate-ready-does-not-reset-active-playback` | 同周期重复 unityReady/同 revision 重同步不重置已完成门槛或停止 G；新 visit/真实桥接失效才建立新关闭同步代次并拒绝旧完成 | Flutter + native lifecycle fake | 🟡 |

#### 3.4.16 逻辑提交与 Sender/GATT 停止链路边界（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.transport.submit-accepted-does-not-mean-ble-write-finished` | 真实 Router 已接收 A、submit 已 accepted，但挂起底层 characteristic.write；确认 API 无在途调用仍可有 BLE 写在途。普通 B 更新只按逻辑顺序处理，不等待每帧物理完成、不保证每帧必达，不为掩盖差异插入逐帧 idle | Bridge + 原 Manager/Router/Sender/GATT 队列 + controllable characteristic | 🟡 |
| `bridge.transport.idle-orders-zero-after-active-gatt-write` | A submit 已 accepted、非零 GATT 写仍挂起时收到 I/B：Bridge 可调用 idle，但 GATT 队列不能先执行零写，B 不提交；放行 A 后执行零写，零写仍挂起时 idle 不 accepted；零写成功后才可能提交 B，并捕获真实操作顺序 | Bridge + 原停止链路/GATT 队列 + recording characteristic | 🟡 |
| `bridge.transport.stop-clears-pending-sender-refresh` | A 刚被 Router 接收但 Sender microtask/下一 tick 尚未写时 idle，作废旧调度并清 Sender 帧；停止后没有旧 A 刷新；已开始写的 A 仅由原 GATT 队列收尾，不能凭 current/frame 标记认为已取消 | Bridge + 原 Manager/Router/Sender + controllable scheduler | 🟡 |
| `bridge.transport.sender-timeout-does-not-drain-gatt-lane` | A 的 Sender 本地写观察超时但实际 GATT action 仍挂起；零写仍等待该 action，不能因 _sendInFlight 复位或 submit 早已 accepted 继续 B；沿 Device 异步失败/停止超时隔离对应设备，其他设备继续 | 原 Sender/ConnectionManager/GATT 队列 + Bridge fake clock | 🟡 |
| `bridge.transport.late-write-failure-still-invalidates-matching-output` | A submit accepted 后更新 B，旧 A 已开始的 BLE 写迟到失败仍由 Device 处理；Bridge 观察匹配 grant/session 状态终止该分支，不把逻辑 accepted 当成物理成功，不误清其他设备或新 session | Bridge + 原 Manager/Router/Sender + controllable characteristic | 🟡 |
| `bridge.transport.write-completion-is-not-motor-stop-ack` | 验收证据区分 API accepted、GATT action 收敛/停止写成功和外设实际停转；writeWithoutResponse 成功不能标记为硬件消费 ACK，真机需另观察效果；不新增 Device 接口、不用固定 sleep 声称排空 | 契约检查 + 当前 Profile 真机回归 | 🟡 |

#### 3.4.17 超时预算、短脉冲与体验（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.timeout.stop-starts-now-budget-is-not-a-delay` | 有限帧 endAt 或收到 end/false 时立即登记停止、API 空闲即发 idle，不等待 200 ms/2 s/5 s/10 s；短于 200 ms 帧仍按原 endAt 尝试停止，正常路径不改变 Device 默认配置 | Bridge + fake clock/recording output | 🟡 |
| `bridge.timeout.stop-has-one-absolute-two-second-budget` | Bridge 初始 stopResolutionTimeout=2 s：旧 submit 已耗去停止预算的一部分，idle 仅剩余时间；重复 end/zero/false 和 false→true 不续期。到点只隔离并 release 该设备、不继续 B；更早明确失败立即处理 | Bridge + controllable submit/idle/fake clock | 🟡 |
| `bridge.timeout.api-observation-is-not-async-write-watchdog` | submitObservationTimeout=2 s 只覆盖 pending API；submit 立即 accepted 而 BLE 写挂起时不伪称 2 s 可发现，依现有 Sender 5 s/Device 异步状态处理；已有更早期限优先，停止 Registry 默认 10 s 未修改 | Bridge + 原 Sender/Registry + controllable transport/fake clock | 🟡 |
| `bridge.timeout.pending-idle-has-no-false-success-or-catchup` | 预算内正常 idle 保留 ready/原播放命令，Unity false 立即关闸；后继帧等停止，窗口耗尽就丢弃不补播。预算耗尽后迟到 accepted 不解除隔离，迟到 safetyStopFailed 仍锁原 exact session；其他设备照常输出 | Bridge + typed results/fake clock | 🟡 |
| `bridge.timeout.suspension-resume-does-not-replay-expired-frames` | Bridge 调度停顿至绝对 deadline 后恢复时先处理超期并清理，不先写旧帧；进程终止时不宣称仍有 Bridge watchdog。duration=null 且没有停止边界时不因 200 ms 无新消息自行停机；全部活动设备失效才关闭播放 | Bridge + controllable scheduler/state | 🟡 |
| `bridge.hardware.firmware-pulse-expiry-and-failure-tail` | 各支持固件分别记录 200 ms 刷新、短帧、丢零包、BLE 延迟/断链、刷新抖动、进程终止后的尾振/断续；区分末条实际非零包与逻辑 endAt/退出时刻，不以编码值或软件超时推出自动停机保证；据实校准 Bridge 2 s 预算 | 当前 ONE/MIO Profile + 真机/固件证据 | ⏸️ |

#### 3.4.18 同 visit 跨重连的无标识命令边界（待实施）

本节区分可实现的旧任务隔离与协议无法识别的源端迟到，不把后者编成“必须识别并拒绝旧命令”的通过项。原始 Unity 消息和 Device 接口保持不变。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.legacy.known-old-input-binding-is-not-rebound-after-recovery` | 同 visit 下消息任务已捕获 S1/旧播放代次后挂起，S1 失效、S2 ready 再恢复任务，必须按旧身份丢弃，不能执行时改绑 S2；仅在 Bridge 已拥有旧身份或阶段证据时作此断言 | Bridge + controllable ingress/tasks | 🟡 |
| `bridge.legacy.closed-phase-input-is-discarded-not-deferred` | 整体播放失效后在无 ready/门槛未完成阶段实际接收 true/signal 并丢弃，S2 准备成功和状态补发不得重放；没有后续可接受 true 或明确新进入操作时始终关闭，普通非零信号不能绕过恢复门控 | Bridge + native ordered ingress/state | 🟡 |
| `bridge.legacy.unmarked-delayed-true-is-indistinguishable-from-fresh-true` | 两条源端历史分别在 S1 断连前、S2 ready 后产生同 payload true，但均在 S2 就绪且门槛有效后首次送入 Bridge；可观察输入相同，当前协议均可能开闸，后续合法 signal 可写 S2。记录此协议限制，不伪造内部 token 来断言源端新鲜性 | Bridge + controllable source/transport fake | 🟡 |
| `bridge.legacy.unmarked-late-signal-and-stop-have-same-limit` | 闸门打开后首次迟到到达的无标识 signal/false/end 同样按当前接收语义处理；与已识别旧帧不补播区分。内部 arrival sequence/关闭 relay/固定等待不能证明生成代次；局部恢复不自动加入与重复 true 幂等规则继续成立 | 协议契约 + Bridge controllable ingress | 🟡 |
| `bridge.legacy.unity-raw-protocol-needs-no-generation-or-ack` | 只使用现有无 visit/session/播放代次的 Unity 原始 JSON 完成关闭态准备、接收 true、输出、失权和恢复；内部 envelope/代次由 Bridge 维护，不向 Unity 添加字段、要求回显或消费 ACK，Story 不承担设备编排 | Bridge contract + 原生/Flutter fake | 🟡 |
| `bridge.legacy.ingress-context-is-frozen-before-deferred-forwarding` | 原生入口捕获已知宿主身份和内部接收顺序后延迟转发，切换 visit 再恢复时仍按原身份过滤，不重新贴 token；组合层队列同样保持已捕获上下文。设备 session/grant 来自 Device，不能由原生接收标签伪造 Unity 生成代次 | 原生/Flutter Bridge ordered ingress + controllable tasks | 🟡 |
| `bridge.architecture.unity-code-and-interface-remain-unchanged` | 使用现有 Unity 包及原消息接口完成集成；修改范围和协议契约检查确认 Unity C#/包、消息类型/字段、接收入口均未改动，不依赖新增 ACK/握手。识别、门控、准备/恢复、逐设备适配、退出释放与状态投递归属 Bridge，Device 公共接口及底层实现不变 | 架构检查 + 现有 Unity 包集成 | 🟡 |

#### 3.4.19 能力与 exact session 的内部兼容读取（待实施）

兼容路径仅按 UnityBridge 接入文档让组合层单点适配器只读 Device 内部投影，不放宽授权/session 约束，不修改 Device API。该依赖由 Bridge 的适配测试覆盖，不将 Unity 的接入、兼容或降级规则写入共享 Device / BLE 契约，也不向普通 Feature 开放内部投影。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.compat.capability-is-captured-with-frozen-exact-session` | 用现有 Runtime reducer/store 与 deviceContextRuntimeSourceProvider 产生 session/冻结能力对，Bridge 适配器同步捕获并复制内部快照；与 Catalog/target/grant 匹配后才 ready，不要求 DeviceContext 新增 session 字段 | Bridge compat + 原 Device runtime/provider/actions | 🟡 |
| `bridge.compat.context-result-cannot-be-stamped-with-current-session` | 旧 S1 DeviceContext 异步结果迟到，当前 Catalog/target 已 S2；不得将旧 context 标成 S2 confirmed。只读取 S2 当前冻结事实，准备/首包等待期间再换 session 时清理旧结果及孤立 grant | Bridge compat + controllable context/runtime/actions | 🟡 |
| `bridge.compat.missing-facts-and-mismatched-session-stay-unready` | Runtime entry 缺 profileFacts、source/session 与 Catalog 不匹配或条目消失时不 ready；不使用 bindingCache、产品枚举、设备名或重新查询静态 Profile catalog 补能力，不借 Manager 将来拒绝冒充准备成功 | Bridge compat + runtime fixtures | 🟡 |
| `bridge.compat.internal-provider-dependency-is-isolated` | 仅 lib/bridges/unity_device/compat 内单点读取内部 source，其他 Bridge 组件只消费私有 session/能力快照；Story/Unity/core 不新增对内部 Device 投影或 profileFacts 的依赖，不读取产品数量作准入、不写 RuntimeStore，控制操作仍走原 actions | 架构契约 + dependency check | 🟡 |
| `bridge.compat.normal-idle-keeps-session-capability-binding` | 正常 idle 时 target 暂投影 outputStopping，但同 session 冻结能力及 grant 仍有效，不误撤 ready；真实 source/session/能力失配仍只终止匹配设备分支，另一设备继续 | Bridge compat + 原 Device state/runtime | 🟡 |

#### 3.4.20 v19 播放兼容及已接受降级的验证（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.timeline.actual-package-stop-play-sequence-is-recorded` | 当前实际 Android/iOS 包及剧情资源记录 StopEvent、普通开关关闭、下一段 PlayBlue 的原始消息及 BlueEnable；区分 false→signal 与 signalEnded→signal。仓库静态 IL 只作证据，不能代替实际版本回归 | 当前 Unity 包 + 真机/消息日志 | ⏸️ |
| `bridge.timeline.false-then-signal-keeps-v19-resume` | 固定验证普通 false→合法非零 signal、无后续 true 时恢复原有效播放范围；用户关闭后仍发帧也可能恢复，作为已接受兼容性降级记录，不以严格锁闭失败报设计漏洞；不改 Unity 制造 true | Bridge + 原始消息序列 fixture | 🟡 |
| `bridge.timeline.feedback-keeps-v19-timing-and-latest-state` | 普通 false 不立即回灌，signalEnded 不发关闭回包；新进入 / 下一篇按 v19 重置开启，unityReady / 显式重同步发送最新 enabled；强制失效立即通知关闭 / 不可用，旧 revision 不覆盖当前状态，不推断交互来源 | Bridge + 当前 Unity 包 | 🟡 |
| `bridge.timeline.compatibility-never-bypasses-recovery-or-stop-barrier` | 普通非零帧不得绕过初始化、授权、恢复 / 失权 / 通信故障强制门控；兼容续播须等原 idle accepted、只用原仍有效绑定，不重新申请或偷偷加入恢复设备。新进入开启是独立一次进入策略，不是信号绕过门控 | Bridge + controllable grants/idle | 🟡 |
| `bridge.timeline.v19-reentry-and-next-story-remain-usable` | 退出 Unity 后重进同一 / 其他 story、新 Unity visit 和 Flutter requestNextStory 均在准备完成后按进入策略开启，不要求 Unity 补 true；内部 story 退出 / 完成后重进不把 signalEnded / storyComplete 转成永久关闭。无新帧则不产生非零输出 | Bridge + 当前 Unity 包 + 真机 | ⏸️ |
| `bridge.timeline.v19-entry-intent-cancels-and-does-not-replay` | 进入意向等待期间收到 false、无设备、准备全部失败、通信故障或退出时取消；后续恢复 ready 不自动续播，重复 unityReady / storyEntered / 状态补发不重建意向，旧进入结果不打开新 visit | Bridge + controllable preparation/ingress | 🟡 |
