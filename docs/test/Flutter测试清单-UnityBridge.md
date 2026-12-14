# Flutter测试清单-UnityBridge

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>


## 备注：flutter通信实现

Flutter 与 Unity 通过 `com.omao/unity` MethodChannel 通信：`UnityBridge` 将 Flutter 发出的 `UnityMessage` 作为 JSON 交给原生 `sendToUnity`，并把原生回调 `onUnityMessage` 解析后广播给订阅者。原生 Android/iOS 层负责 Unity 引擎初始化、显示/隐藏 Unity 窗口和消息转发；Flutter 不直接管理 Unity 场景内容。

`StoryBridgeService` 负责剧情进入、进度同步、数据消息和页面收尾；设备信号、授权与蓝牙状态发布由应用级 Unity Device Bridge 负责。

<br>
<br>


## 二、产品逻辑测试

### 2.1 业务逻辑测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.entry.scene-bootstrap.sends-progress-without-device-state` | 进入剧情按顺序发送进入和进度消息，不由 Story 服务发布设备状态 | Service + fake Repository | ⬜ | `test/features/story/application/story_next_entry_test.dart` |
| `story.signal.protocol.encodes-timing-fields` | 剧情信号的 swing=14、vibration=15、duration=`0x1234`、delay=100 必须编码为 `[14, 15, 0x12, 0x34, 100]`，保持字节级协议兼容 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_protocol_golden_test.dart` |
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
| `story.entry.init-or-show-failure-releases-exclusive-control` | Unity 初始化或显示失败时，向调用方返回可恢复错误；不保留活动剧情会话或剧情蓝牙独占 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.unity-request-releases-exclusive-control` | Unity 发出 `requestExit` 后切回 Flutter、不回发 `exitScene`，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.flutter-return-releases-exclusive-control` | Flutter 主动返回时向 Unity 发送 `exitScene`、切回 Flutter，并释放剧情独占与授权 | Service + fake Unity bridge + fake BLE 仲裁器 | ✅ | 同上 |
| `core.platform.activity-lifecycle.native-owned` | Android/iOS Activity 前后台切换与返回手势分发由原生宿主负责；Flutter 仅消费桥接后的结果 | Patrol + 原生测试/人工真机回归 | ⏸️ | `android/`、`ios/`、Patrol 真机回归 |
| `core.platform.unity-surface-lifecycle.native-owned` | Unity Surface 创建、销毁、恢复和跨 Activity 复用由原生 Unity 宿主负责 | Android/iOS 原生测试 + 人工真机回归 | ⏸️ | `android/`、`ios/`、Unity 工程 |
| `core.platform.native-resource-release.native-owned` | Unity 引擎、Surface、音频及 Android/iOS 原生资源的最终释放由宿主层验证 | Android/iOS 原生测试 + 内存/生命周期真机回归 | ⏸️ | 同上 |
| `story.bridge.startup.defers-user-storage-service` | App 根部创建常驻 Unity 入站监听时，不得提前创建依赖用户数据库的剧情 service；用户存储仍为 `AsyncLoading` 时协调器必须可安全创建 | Provider + mock MethodChannel | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.config-ready.publishes-account-progress` | 活跃账号和有效 visit 收到 `configReady` 后，通过带身份的原生发送链路同步目录进度 | Provider + fake 原生宿主和 Repository | 🟡 | 同上 |
| `story.bridge.account-session.progress-request.suppresses-when-inactive` | 无账号会话时收到进度请求，不得通过原生数据链路发送账号进度 | Provider + fake 原生宿主 | 🟡 | 同上 |
| `story.bridge.account-session.termination.blocks-inflight-publish` | 有效 visit 的服务端同步尚未返回时终止账号，旧 continuation 不得通过原生数据链路发送进度 | Provider + fake 原生宿主 + 可控 Repository | 🟡 | 同上 |
| `story.bridge.app-root.keeps-coordinator-subscribed-before-story-route` | 挂载真实 `OmaoApp` 后、剧情路由尚未创建时，根 Widget 必须创建常驻 Unity 协调器；移除根部 `watch` 时测试失败 | App/Widget + mock Router + fake Unity bridge | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.storage-transition.rebuilds-coordinator-without-ref-lifecycle-error` | 有效 visit 中 UserStorage 由加载转为可用时，常驻协调器安全恢复进度发送 | Provider + 可控 UserStorage + fake 原生宿主 | 🟡 | `test/features/story/application/story_providers_test.dart` |
| `story.bridge.storage-transition.active-session-config-ready-is-not-lost` | 有效账号和 visit 的 storage 加载期间收到 `configReady`，绑定恢复后发送进度及解锁信息 | Provider + 可控 UserStorage + fake 原生宿主 | 🟡 | 同上 |
| `story.bridge.account-switch.old-session-cannot-publish-into-new-session` | A 的同步未返回时切换 B，旧结果不得发送；B 尚无有效 visit 时请求也不发送 | Provider + fake 原生宿主 + 可控 Repository | 🟡 | 同上 |
| `story.bridge.config-ready-is-idempotent-per-unity-visit` | 正常依赖稳定时，同一 Unity visit 重复 configReady 只发起一次完整本地同步流程，不并发交错或重复上传；此 fake sender 用例不证明 Unity 消费原子性、网络/宿主失败后无半套或严格一次消费，异常重绑定目标见 3.5 | Service + fake Unity bridge + fake Repository | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.bridge.service-recreation.does-not-double-subscribe-or-double-publish` | 用户存储状态变化后，有效 visit 的一条入站消息只触发一份目录进度发送 | Provider + 可控 UserStorage + fake 原生宿主 | 🟡 | `test/features/story/application/story_providers_test.dart` |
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

本节中直接调用旧 `publishStoryProgress` / `publishMenuProgress` 的历史测试使用显式测试专用兼容开关，只记录旧协议回归，不证明生产发送；生产默认拒绝旧入口，按下方新合同测试和场景/目录协调器测试评估。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.data-bridge.unscoped-progress.rejects-direct-send` | 默认拒绝无身份的旧进度发送，仍可只读构造供协调器发送的快照 | Service + fake Repository | 🟡 | `test/features/story/application/story_data_bridge_service_test.dart` |
| `story.data-bridge.progress.revoked-read-produces-no-snapshot` | 进度读取期间绑定失效，迟到检查点不生成可发送快照 | Service + 可控 Repository | 🟡 | 同上 |
| `story.data-bridge.refresh.revoked-binding-skips-invalidation` | 服务端刷新期间绑定失效，迟到结果不触发旧 provider 缓存失效 | Service + 可控 Repository | 🟡 | 同上 |
| `story.data-bridge.progress.publishes-restore-pair` | 历史兼容模式下检查点和进度对的 payload 结构 | Service + fake Repository + recording Unity sender | 🟡 | 同上 |
| `story.data-bridge.session.inactive-suppresses-output` | 历史兼容模式下未激活 session 不发送进度、不构造 bootstrap | Service + fake Repository + recording Unity sender | 🟡 | 同上 |
| `story.data-bridge.progress.sync-failure-publishes-local-restore` | 历史兼容模式下服务端失败使用本地进度 | Service + fake failing Repository + recording Unity sender | 🟡 | 同上 |
| `story.data-bridge.session.termination-blocks-pending-publish` | 历史兼容模式下 session 终止阻止待发进度 | Service + controllable fake Repository + SessionLifecycle | 🟡 | 同上 |
| `story.data-bridge.session.termination-blocks-restore-after-progress` | 历史兼容模式下 session 终止阻止后续 restore | Service + controllable Unity sender + SessionLifecycle | 🟡 | 同上 |
| `story.data-bridge.menu.numeric-id-resolves-catalog-story` | 历史兼容模式下数字剧情 ID 解析 | Service + fake Repository + recording Unity sender | 🟡 | 同上 |
| `story.data-bridge.menu.all-stories-publish-restore-pairs` | 历史兼容模式下每篇剧情的进度对 | Service + fake Repository + recording Unity sender | 🟡 | 同上 |
| `story.data-bridge.entry.builds-session-guarded-bootstrap` | 活跃 session 构造的 `enterScene` 包含角色、场景、权限、Unity storyId 与检查点编码合同 | Service + fake Repository | ✅ | 同上 |
| `story.data-bridge.entry.termination-returns-no-bootstrap` | 读取检查点期间 session 终止时，不得返回可发送的 `enterScene` bootstrap | Service + controllable fake Repository + SessionLifecycle | ✅ | 同上 |
| `story.data-bridge.section-complete.saves-and-invalidates` | 章节完成保存到当前用户 Repository 后，失效正确的角色/剧情进度缓存 | Service + recording fake Repository | ✅ | 同上 |
| `story.data-bridge.section-complete.invalid-input-suppresses-write` | 空章节 ID 不产生任何用户数据写入 | Service + recording fake Repository | ✅ | 同上 |
| `story.data-bridge.section-complete.inactive-session-suppresses-write` | session 未激活时，即使章节 ID 合法也不得写入用户剧情进度 | Service + recording fake Repository + SessionLifecycle | ✅ | 同上 |




<br>
<br>

### 3.3 剧情控制租约 `StoryControlLeaseCoordinator`

目标设计改为所有 ready 设备分别输出，见 [设计 2.3](../implementation/UnityBridge剧情通信.md)。旧 Story 单设备目标用例已移除；设备选择和输出合同由 Bridge 测试覆盖。

`StoryControlLeaseCoordinator` 是 app/session 常驻的蓝牙独占控制所有者；它用 token 与 session generation 隔离 visit 和账号，不依赖可重建的用户存储服务。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `story.device-boundary.excludes-legacy-output-and-state-publishers` | Story Provider 与数据服务不再持有设备输出、授权或蓝牙状态直发入口 | Architecture contract | ⬜ | `test/features/story/application/story_output_access_dependency_test.dart` |
| `story.host-cutover.lease-owns-exact-native-entry` | 切换模式下租约登记发起原身份握手、退出先关 visit 并精确取消；迟到显示不恢复 | Provider + 可控宿主 | ⬜ | `test/features/story/application/story_providers_test.dart` |
| `story.host-cutover.native-exit.rejects-reentrant-entry` | 无数据 service 时拒绝 terminal 在途期间重入取得 lease；旧请求结束后显式进入，旧显示迟到不能取消新 visit | Provider + 可控宿主 + MethodChannel | ⬜ | 同上 |
| `story.entry.legacy-host-methods.reject-unscoped-launch` | 生产服务拒绝旧菜单/场景启动入口，不初始化、不显示宿主或经通用渠道发送场景数据 | Provider + 可控宿主 / MethodChannel | 🟡 | 同上 |
| `story.host-cutover.account-switch.cancels-only-old-entry` | 切号时取消旧宿主身份，迟到旧握手不能绑定或取消新 visit | Provider + 可控宿主 | ⬜ | 同上 |
| `story.control.app-root.creates-lease-coordinator-before-story-route` | 挂载真实 `OmaoApp`、剧情路由尚未创建时，app-root 必须创建控制租约 Provider；移除根部 watch 时测试失败。 | App/Widget + mock Router | ✅ | 同上 |
| `story.control.provider.storage-transition-preserves-active-lease` | 用户存储从 `AsyncLoading` 切换为可用时，已取得的控制租约对象、token 与 Device 授权状态保持不变；不得发生额外 acquire/release 或 coordinator 重建。 | Provider + controllable UserStorage + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-durable-lease-after-service-recreation` | 用户存储重建后，携带宿主身份的 `requestExit` 释放原 app-lifetime 租约 | Provider + controllable UserStorage + fake 原生宿主 | 🟡 | 同上 |
| `story.control.recreated-service.return.restores-ble-arbitration` | 剧情页通过旧 service 显示 Unity 后，`UserStorage` 的 loading→ready 转换使 service 重建；原生 MethodChannel 的 `requestExit` 仍须关闭剧情页、清空常驻剧情 lease，且新 service 完成 Unity surface 收尾 | Feature flow / Widget + ProviderContainer + controllable UserStorage + mock MethodChannel + fake BLE arbitrator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.return.restores-controller-output` | Unity `requestExit` 释放剧情 grant 后，控制器选择波形并调高强度，必须重新取得 `preset` grant，并经真实 `WaveformPlayerService` 与 session-aware transport 写出非零 payload；不得只更新 Flutter UI 状态。 | Feature flow / Widget + ProviderContainer + recording BLE transport + WaveformPlayerService | 🟡 | 待补充 |
| `story.control.request-exit.release-failure-still-cleans-up-and-returns` | BLE 底层 release 抛错时，`requestExit` 仍须完成旧 service 的协议收尾并通知 Flutter 页面返回；租约不得残留 | Sync coordinator + failing fake control port + fake StoryBridgeService dependencies | ✅ | 同上 |
| `story.control.account-switch.old-termination-cannot-release-new-session-lease` | 真实 A→B `SessionLifecycle` 切号后，模拟迟到的 A 终止 continuation；其 generation 不得释放 B 新取得的控制租约。 | Provider + Device actions fake + SessionLifecycle | ✅ | 同上 |
| `story.control.entry.failure-releases-acquired-lease` | 剧情页已 acquire 租约但 Unity 显示失败时，按 token 释放 BLE 控制并调用 Flutter 返回收尾；不得留下 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.exit-paths.release-durable-lease` | Unity `requestExit` 与 Flutter 主动路由返回均释放对应 lease；重复退出及旧 visit 的迟到退出通知不能释放或 pop 新 visit | Widget + fake Unity bridge + fake control port + coordinator | 🟡 | 同上 |
| `story.control.entry.init-failure-releases-acquired-lease` | 已 acquire 租约后 `initUnityEngine` 失败，必须按 token 释放 BLE 控制并返回 Flutter；不得调用 `showUnity` 或遗留 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.request-exit.service-cleanup-failure-still-returns` | `requestExit` 的旧 service 协议收尾抛错时，仍须通知 Flutter 页面返回；不得重新释放 lease 或让异常冒泡中断入站流 | Sync coordinator + fake failing StoryBridgeService dependencies + fake control port | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.control.exit-race.flutter-route-and-unity-request-exit-is-idempotent` | Flutter 主动路由返回与 Unity `requestExit` 交错到达时，BLE 底层 exit 最多一次、页面最多返回一次，且不得重复发送 `exitScene`；使用原 visit 身份通知 | Widget + fake Unity bridge + controllable control port + coordinator | 🟡 | `test/features/story/presentation/story_screen_test.dart` |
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
| `bridge.communication.cold-start.observes-relay-after-ready` | 冷启动期间不启动 relay 限期，就绪后按原期限故障并以新关闭代次恢复 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.handshake-timeout.rejects-late-token` | 启动期限涵盖握手，逾期后拒绝迟到 token | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.early-host-state.waits-for-matching-handshake` | 提前到达的宿主可 relay 事实只在匹配握手后采用；无 token 时不提交状态 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.communication.old-host-events.cannot-affect-new-visit` | 旧宿主失效和 relay 完成事件不能关闭或确认新 visit 的关闭同步 | Service + 可控宿主事件 | ⬜ | 同上 |
| `bridge.communication.late-proof.cannot-beat-absolute-deadline` | 定时器尚未执行时，超出绝对 relay 期限的完成证明仍被拒绝 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.host.handshake-after-exit.cannot-bind-new-visit` | 退出后迟到的旧握手只取消原进入身份，不绑定或关闭新 visit | Service + 可控时间 | ⬜ | `test/bridges/unity_device/unity_host_visit_lifecycle_test.dart` |
| `bridge.host.handshake.binds-while-show-pending` | Dart 宿主协调器在显示 Future 未完成时绑定握手并保持关闭状态 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.host.handshake-timeout.cancels-original-entry` | 握手挂起至启动期限时立即取消原生原进入身份，不占状态提交槽 | Service + 可控时间 | ⬜ | 同上 |
| `bridge.host.handshake-timeout.releases-original-lease-and-keeps-new-visit` | 握手永久挂起时按启动期限结束显示等待并释放原租约；迟到握手不能影响新 visit | Service + 可控时钟 / 宿主 / 租约 | ⬜ | 同上 |
| `bridge.host.display-timeout.releases-wait-after-host-ready` | 宿主已 ready 但显示 Future 挂起时仍按原进入期限结束等待，迟到显示不能确认 | Service + 可控时钟 / 宿主 | ⬜ | 同上 |
| `bridge.host.recovery.replaces-unbound-handshake-identity` | 无 token 的恢复重新签发进入身份，迟到旧握手只取消原操作 | Service + 可控 Future | ⬜ | 同上 |
| `bridge.host.resync.recovers-same-visit-after-closed-relay` | 同 visit 显式重同步及宿主不可 relay 后恢复均建立新关闭代次；重复请求不续期，旧证明不放行，完整新证明后才解除故障 | Service + 可控时钟 / 宿主 | ⬜ | 同上 |
| `bridge.host.resync.ready-host-starts-original-relay-budget` | 宿主仍可 relay 时恢复直接开始 queued 后的原 relay 预算，重复重同步不延长期限 | Service + 可控时钟 / 宿主 | ⬜ | 同上 |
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
| `story.next-entry.superseded-task.never-sends-old-scene` | 进度同步或检查点读取挂起期间接受下一篇，旧任务恢复后不发送旧场景或附带进度 | Service + 可控 Repository | ⬜ | 同上 |
| `story.next-entry.superseded-send.skips-old-progress` | 旧场景已提交但 Future 未返回时接受新场景，旧场景后续不补发进度 | Service + 可控传输 | ⬜ | 同上 |
| `story.next-entry.exit.cancels-unsubmitted-scene` | 等待进度时退出 visit，迟到任务不得发送旧场景 | Service + 可控 Repository | ⬜ | 同上 |
| `story.next-entry.superseded-progress.skips-old-restore` | 旧 userProgress 已提交但未返回时进入新剧情，旧 restoreUnlockProgress 不再发送 | Service + 可控传输 | ⬜ | 同上 |
| `story.entry.same-story.newer-task-suppresses-old` | 同一剧情重复进入也使用不同代次，旧引擎准备完成后不得重复发送场景 | Service + 可控 Future | ⬜ | 同上 |
| `story.next-entry.lifecycle-change.suppresses-stale-scene` | visit 替换、账号切换或服务销毁后，原进度任务完成不得发送旧场景 | Service + 可控 Repository / 账号 | ⬜ | 同上 |
| `bridge.next-entry.deadline.settles-current-phase-before-advancing` | 在启动、ACK、relay 期限前、相等及之后切篇，先按原阶段结算已到期事件 | Service + 可控时钟 / 宿主 | ⬜ | `test/bridges/unity_device/unity_host_visit_lifecycle_test.dart` |
| `bridge.next-entry.expired-ack.late-result-keeps-new-recovery` | 到期 ACK 的迟到回执只释放原槽，不改变下一篇恢复阶段 | Service + 可控 Future / 宿主 | ⬜ | 同上 |
| `bridge.availability.expired-attempt.stale-timer-keeps-recovery` | 提前结算原 ACK 后，已排队的旧 Timer 不影响新恢复阶段及在途槽 | Service + 可控时钟 / 归约队列 | ⬜ | `test/bridges/unity_device/unity_availability_send_pump_test.dart` |
| `bridge.next-entry.recovery-keeps-latest-intent-and-stop-barrier` | 故障后连续切篇只消费最新意向；恢复期间 false 可取消意向，旧 idle 未完成前新帧不提交 | Bridge + 可控宿主 / Device | ⬜ | `test/bridges/unity_device/unity_ready_projection_test.dart` |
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

### 3.5 Story 入口与数据服务重建（目标契约，待实施）

对应 [生产方案 2.4](../implementation/UnityBridge剧情通信.md#24-story-入口检查与数据服务重建2026-12-12-目标方案待实施)。以下合同的实现及验证情况以各行状态和说明为准；未运行的测试不计入已通过覆盖。已有 3.3 的“显示之后 service 重建再退出”用例，不能代替“入口检查期间重建仍成功显示”。实现时源码逻辑 ID 须与下表完整一致；现有账号/租约/场景隔离用例复用原 ID，不在本节重复登记。

下表新增的 `story.scene` 协调器及 `story.data-bridge.scene` 用例仅完成测试代码，尚未执行；🟡 也表示其尚不能证明生产入口接线及完整跨端合同。

测试使用可控 Completer、stream、单调时钟及记录型平台通道，不依赖网络、真实 Unity、真实蓝牙或真实等待。Widget 优先使用 TestAppHarness，teardown 先卸载页面再释放 router/container/数据库及订阅；仅用 overrideWithValue 固定 service 或只调用 invalidate 而没有 disposal 的用例不能作为重建闭环证据。

失效断言以 Story 实际可观察的时刻为准。现有 Storage 在开始关闭旧库时不先发布 loading/epoch，因此测试不能提前触发 service dispose 或伪造切换事件，宣称“切换开始即阻止旧发送”。下表的不可观察窗口用例用于暴露现有合同限制；若验收要求零旧提交，须先补齐生产方案 2.4 记录的 Storage 同步 lifetime lease 合同，再登记相应严格失效测试，不能把此限制写成已通过的安全保证或已接受降级。

数据发送的普通测试只断言已声明的证据等级。void sender 返回不证明入队/relay，原生 relay 不证明 Unity 消费。进度对可能半套，绑定变化后默认停止已开始任务的自动重发；先前拟定的“半套后新绑定自动重发完整对”合同撤回，不能由 mock 成功掩盖重复第一条的风险。端到端重复应用语义另在 3.5.3 登记，尚未验证。

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `story.scene.token-pending.registers-only-latest-generation` | 宿主身份未到达时接受多个场景，只为最新场景登记，旧任务立即失效 | 稳定协调器 + 可控宿主身份 | 🟡 | `test/features/story/application/story_scene_coordinator_test.dart` | 无 |
| `story.scene.registration-busy.does-not-retry-after-late-reply` | 登记槽占用时不并发登记，旧结果迟到后不自动重试 | 稳定协调器 + 可控登记结果 | 🟡 | 同上 | 无 |
| `story.scene.duplicate.conflicting-target-is-rejected` | 同一请求身份复用原任务，目标冲突拒绝，退出使任务失效 | 稳定协调器 | 🟡 | 同上 | 无 |
| `story.scene.relay.duplicate-reuses-original-attempt` | 同一场景同一消息只提交一次；冲突消息不复用原结果 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.scene.bootstrap.registers-before-data-and-ordered-relay` | 登记确认后构造数据并依次尝试三条消息，不调用通用发送接口 | 稳定协调器 + fake Repository/relay | 🟡 | 同上 | 无 |
| `story.entry.direct.requires-host-ready-and-every-bootstrap-relay` | 宿主证据和关闭同步完成前不发送场景数据，三条消息均 relay 后才允许完成入口 | Provider + 可控原生宿主及数据 fake | 🟡 | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.entry.direct.registration-failure-releases-original-visit` | 直达场景登记失败时按原身份释放 visit，不发送场景数据 | Provider + 可控原生宿主 | 🟡 | 同上 | 无 |
| `story.entry.direct-bootstrap.waits-for-current-host-ready` | 发送前等待当前宿主通信门槛 | 稳定协调器 + 可控数据和门槛 | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.entry.direct-bootstrap.cancelled-while-waiting-never-sends` | 等待门槛期间 visit 结束，迟到就绪不能发送 | 稳定协调器 + 可控门槛 | 🟡 | 同上 | 无 |
| `story.entry.direct-bootstrap.partial-relay-is-not-replayed-after-pause` | 首条已 relay 后失去门槛，不补发后续消息或重放首条 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.entry.direct-completion.requires-relay-and-retains-history` | 直达必须取得 bootstrap relay 才能完成，完成后原期限不使历史结果倒退 | 入口协调器 + fake clock | 🟡 | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.next-entry.stable-scene-owner.receives-target-before-async-work` | 下一篇目标在同步阶段交给场景所有者，连续请求使用各自目标，生产回调不走旧通用发送 | Service + recording callback | 🟡 | `test/features/story/application/story_next_entry_test.dart` | 无 |
| `story.entry.unscoped-legacy.rejects-before-host-and-send` | 默认拒绝旧菜单/场景启动、无身份进度与退出发送，未安装场景 dispatcher 时不发起下一篇 | Service + recording host / sender | 🟡 | 同上 | 无 |
| `story.next-entry.production.registers-and-relays-current-scene` | 已完成入口后的生产接线先登记新场景并发送 bootstrap；切篇前检查点保存迟到时以原剧情回传，新进度请求仍使用新目标 | Provider + 可控宿主/relay / Repository | 🟡 | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.catalog.production.menu-relays-each-progress-pair` | 菜单配置就绪时按目录顺序通过内部合同发送每篇完整进度对 | Provider + 可控宿主/relay | 🟡 | 同上 | 无 |
| `story.catalog-progress.production-callback.captures-menu-and-entered-targets` | 菜单和 Unity 内进入的目标交给目录发送协调层，不调用通用发送 | Service + recording callback | 🟡 | `test/features/story/application/story_next_entry_test.dart` | 无 |
| `story.catalog.host.pending-request-waits-for-matching-visit` | 未收到宿主身份时保留原任务等待，匹配 visit 建立后继续 | 稳定协调器 + 可控宿主 | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.dispatch.scene-and-catalog.share-platform-slot` | 场景调用未完成时目录发送等待，槽释放后按顺序发送完整进度对 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.dispatch.cancelled-waiter.cannot-send-after-late-slot-release` | visit 结束后迟到的平台结果释放槽，旧目录任务不得发送 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.dispatch.waiting-catalog-rebinds-before-platform-submission` | 等待平台槽时数据绑定替换，尚未提交的任务用新绑定重建一次 | 稳定协调器 + 可控绑定/relay | 🟡 | 同上 | 无 |
| `story.dispatch.waiter-deadline-rechecked-before-platform-call` | 平台槽等待至原期限后，即使旧调用返回也不能发起新调用 | 稳定协调器 + 可控时钟/relay | 🟡 | 同上 | 无 |
| `story.dispatch.hung-slot.cancelled-visits-detach-waiters` | 原平台调用持续挂起时，多轮 visit 的取消等待者及时移除，槽仍由原调用持有 | 共享发送槽 + 可控 Future | 🟡 | `test/features/story/application/story_scene_coordinator_test.dart` | 无 |
| `story.dispatch.catalog-and-32-checkpoints.serialize-platform-calls` | 菜单与 32 个检查点需求同时等待，只允许一个平台调用在途并分别完成进度对 | 稳定协调器 + 可控共享槽/relay | 🟡 | 同上 | 无 |
| `story.dispatch.binding-replacement-detaches-old-slot-waiter` | 等待平台槽时替换数据绑定，旧等待及时移除，新绑定仍在原期限内等待 | 稳定协调器 + 可控绑定/relay | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.checkpoint-progress.capacity-prunes-deadline-before-timer` | 定时器尚未投递时，以当前时钟同步清除已到期需求并释放额度 | 稳定协调器 + 可控时钟 | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.capacity-rejection-keeps-checkpoint-write` | 检查点回传无额度时仍执行当前有效账号的保存和上传，不发送进度对 | Service + 可控 Repository | 🟡 | `test/features/story/application/story_next_entry_test.dart` | 无 |
| `bridge.runtime-loss.requires-matching-entry-incarnation-and-token` | 仅原 entry、incarnation 和宿主 token 匹配时接受 runtime 丢失，旧事件不能作用于已结束 visit | Bridge + 可控宿主握手 | 🟡 | `test/bridges/unity_device/unity_host_visit_lifecycle_test.dart` | 无 |
| `bridge.runtime-loss.before-handshake.retains-original-host-identity` | 握手前丢失事件按 token 保留，回执确定宿主后才归约匹配事件 | Bridge + 可控宿主握手 | 🟡 | 同上 | 无 |
| `bridge.terminal.timeout.retains-slot-until-original-call-finishes` | terminal 观察超时后原调用仍占槽，新 visit 拒绝启动；原调用结束只释放槽，不自动启动 | Bridge + fake clock / 可控 terminal | 🟡 | 同上 | 无 |
| `bridge.lifecycle.resume.expired-pending-entry-stays-closed` | 原入口期限已到而 Timer 尚未投递时，前台事件先结算超时，不开放播放或确认入口 | Bridge + fake clock / 生命周期事件 | 🟡 | `test/bridges/unity_device/unity_communication_coordinator_test.dart` | 无 |
| `bridge.lifecycle.resume.after-visit-exit-cannot-reopen` | 暂停期间退出后，迟到前台事件不能重建旧 visit、开启播放或发送状态 | Bridge + 生命周期事件 | 🟡 | 同上 | 无 |
| `story.runtime-loss.releases-only-matching-production-visit` | 不匹配的 incarnation 不释放当前 lease，匹配时只结束原 visit 并通知页面 | Provider + 可控原生宿主 | 🟡 | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.runtime-loss.cleanup-error.still-notifies-original-visit` | 原 lease 已清除但收尾回调抛错时，仍按原 visit 通知页面，不使页面停留在失效宿主 | Service + 抛错清理回调 | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.same-visit-cutover-retains-original-target` | 检查点保存挂起期间切篇，上传及回传仍携原剧情目标 | Service + 可控 Repository / 进度发送 fake | 🟡 | `test/features/story/application/story_next_entry_test.dart` | 无 |
| `story.checkpoint-progress.old-visit-cannot-upload-or-publish` | 检查点保存迟到后原 visit 已变，不上传或回传到新 visit | Service + 可控 Repository / visit | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.account-switch-cannot-publish-to-new-account` | 切号后旧检查点写入迟到不上传、不发送给新账号 | Service + 可控 Repository / SessionLifecycle | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.same-account-reentry-rejects-old-work` | 相同账号以新 generation 重新登录后，旧检查点写入迟到不能上传或回传 | Service + 可控 Repository / SessionLifecycle | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.scene-replacement-retains-visit-task` | 同 visit 场景代次变化不取消独立检查点进度任务，不重复服务端刷新 | 稳定协调器 + 可控数据/relay | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.checkpoint-progress.cutover.completes-original-pair` | 同 visit 切篇期间，已开始的检查点回传继续完成原目标进度对 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.binding-change.stops-partial-pair` | 回传首条在途时绑定失效，不重发首条或补发第二条 | 稳定协调器 + 可控绑定/relay | 🟡 | 同上 | 无 |
| `story.entry.pending-cutover.waits-for-old-send-and-relays-latest` | 首次入口旧场景发送在途时接受下一篇，等待旧槽释放后只发送最新场景和进度 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.dispatch.scene-rebind.detaches-old-waiter-and-sends-new-snapshot` | 场景等待发送槽时重绑定，旧等待撤销，之后只发送新快照 | 稳定协调器 + 可控绑定/relay | 🟡 | 同上 | 无 |
| `story.entry.pending-cutover.completes-only-latest-bootstrap` | 首次入口等待期间切篇只发送最新 bootstrap；完成后暂停/恢复保留完成结果，仅同步关闭状态而不重发场景或重启宿主 | Widget + Provider + 模拟宿主/relay | 🟡 | `test/features/story/presentation/story_screen_test.dart` | 无 |
| `story.scene.fault-return.waits-for-host-and-retains-page` | 已完成菜单切篇登记槽占用时先返回原宿主；拒绝错误 incarnation，匹配终结后显示持久错误且槽未释放时禁止重试 | Widget + Provider + 可控宿主/登记 | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.capacity-is-bounded-and-released` | 检查点回传需求最多 32 个，额度耗尽拒绝新任务，任务结束后释放额度 | 稳定协调器 | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.checkpoint-progress.concurrent-demands.keep-independent-targets` | 同 visit 不同剧情的检查点需求互不替换，各自发送原目标进度对，退出时统一失效 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.checkpoint-progress.unsubmitted-binding-replacement-builds-once` | 尚未提交的检查点回传最多重绑定一次，并用新绑定构造，未重复刷新 | 稳定协调器 + 可控绑定/relay | 🟡 | 同上 | 无 |
| `story.next-entry.pending-entry.replaces-scene-with-original-deadline` | 首次入口进行中连续接受下一篇时立即替换场景，沿用原入口期限并使旧任务失效 | Provider + 可控原生宿主 | 🟡 | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.checkpoint-progress.production-switch.rejects-old-continuation` | 生产 Provider 的检查点保存挂起时退出并切号，迟到结果不上传、不回传给新账号 | Provider + 可控 Repository / SessionLifecycle | 🟡 | 同上 | 无 |
| `story.entry.failure.interrupts-binding-and-host-observation` | 入口失败立即结束绑定与启动等待，底层初始化迟到不复活入口 | 入口协调器 + 可控异步任务 | 🟡 | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.platform-failure.explicit-retry-uses-new-attempt` | 初始化抛平台异常不显示宿主，显式重试建立新 attempt 并可重新启动 | 入口协调器 + fake clock / 平台失败替身 | 🟡 | 同上 | 无 |
| `story.scene.dispatch.unknown-progress-stops-and-never-replays` | 进度首条结果未知后保留逐项状态，不补发第二条或重新提交已发消息 | 稳定协调器 + fake Repository/relay | 🟡 | `test/features/story/application/story_scene_coordinator_test.dart` | 无 |
| `story.scene.dispatch.unknown-entry-is-never-replayed` | 进入命令结果未知后不重发，也不提交后续进度消息 | 稳定协调器 + fake Repository/relay | 🟡 | 同上 | 无 |
| `story.scene.dispatch.sequence-survives-scene-change` | 同宿主切换场景后 dispatch 序号不重置 | 稳定协调器 + fake Repository/relay | 🟡 | 同上 | 无 |
| `story.scene.dispatch.sequence-exhaustion-does-not-send` | 序号额度耗尽时拒绝发送，不回绕或调用原生 | 稳定协调器 + fake 序号分配器/relay | 🟡 | 同上 | 无 |
| `story.scene.registration.timeout-keeps-slot-across-visits` | 登记 2 s 超时后槽保留，跨 visit 拒绝并发登记，迟到结果不自动重试 | 稳定协调器 + fake clock / 可控 Future | 🟡 | 同上 | 无 |
| `story.scene.registration.deadline-captures-communication-budget` | 登记时固定较早的通信期限，之后通信期限变化不延长观察 | 稳定协调器 + fake clock / 可控 Future | 🟡 | 同上 | 无 |
| `story.scene.deadline.completed-entry-expires-after-thirty-seconds` | 完成入口后的新场景在接受后 30 s 到期 | 稳定协调器 + fake clock | 🟡 | 同上 | 无 |
| `story.scene.registration.initial-entry-keeps-original-deadline` | 初次进入等待宿主时沿用原入口期限，登记不另加 2 s | 稳定协调器 + fake clock / 可控 Future | 🟡 | 同上 | 无 |
| `story.scene.slot.coordinator-rebuild-preserves-inflight-and-generation` | 协调器重建后旧登记仍占共享槽，代次不重置且迟到结果不自动重试 | 稳定协调器 + 共享槽 / 可控 Future | 🟡 | 同上 | 无 |
| `story.scene.phase.read-binding-replacement-stops-at-platform-submission` | 只读阶段最多更换一次绑定；可能已提交或已提交时不再替换 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.scene.binding.unsubmitted-read-rebuilds-once-with-current-snapshot` | 旧读取挂起时替换绑定，只使用新快照且不重复服务端刷新 | 稳定协调器 + 可控 Repository/relay | 🟡 | `test/features/story/application/story_scene_binding_dispatch_test.dart` | 无 |
| `story.scene.binding.possible-submission-never-replays-or-completes-pair` | 进入命令可能已提交时绑定替换，不重放进入或继续发送进度 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.scene.binding.second-replacement-fails-without-sending` | 只读阶段第二次绑定替换失败收尾，不提交任何消息 | 稳定协调器 + 可控 Repository | 🟡 | 同上 | 无 |
| `story.scene.binding.pending-refresh-is-never-repeated-after-rebind` | 旧绑定刷新挂起时替换，刷新不因重建重复 | 稳定协调器 + 可控 Repository | 🟡 | 同上 | 无 |
| `story.scene.binding.partial-progress-pair-is-never-completed-after-rebind` | 进度首项可能提交后失效，不补发第二项或重发原对 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.catalog.binding.unsubmitted-snapshot-rebinds-once` | 目录进度对尚未提交时最多更换一次绑定并使用新快照 | 稳定协调器 + 可控 Repository/relay | 🟡 | 同上 | 无 |
| `story.catalog.binding.partial-pair-does-not-replay-after-rebind` | 目录进度首项可能提交后失效，不补发或重发 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.scene.binding.account-switch-never-adopts-new-account` | 旧账号读取未结束时切号，不读取新账号或发送旧任务 | 稳定协调器 + SessionLifecycle / 可控 Repository | 🟡 | 同上 | 无 |
| `story.scene.identity.host-replacement-invalidates-original-task` | 同 visit 的宿主 entry 改变时立即失效旧任务，迟到登记结果不能复活 | 稳定协调器 + 可控登记 | 🟡 | 同上 | 无 |
| `story.scene.deadline.pending-requires-original-entry-budget` | 首次未完成入口必须提供原入口期限，不能创建无期限任务 | 稳定协调器 | 🟡 | 同上 | 无 |
| `story.control.admission.query-precedes-lease-and-cancelled-account-cannot-begin` | 原生只读查询完成前无 lease/terminal 预留；切号后迟到查询不能登记 visit | Lease coordinator + 可控查询 | 🟡 | `test/features/story/application/story_control_lease_coordinator_test.dart` | 无 |
| `story.control.admission.busy-rejects-before-query` | 场景登记槽繁忙时不查询、不创建 lease | Lease coordinator + 可控槽 | 🟡 | 同上 | 无 |
| `story.control.admission.preserves-evidence-through-lease-registration` | 先查询再预留和登记，原 incarnation/revision 证据原样交给登记回调 | Lease coordinator + 可控查询 | 🟡 | 同上 | 无 |
| `story.entry.admission.cancelled-query-cannot-complete-attempt` | 入口取消后迟到的只读准入结果不能继续原 attempt | Entry coordinator + 可控查询 | 🟡 | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.admission.original-deadline-rejects-late-evidence` | 原 120 s 期限到期后不接纳迟到的准入证据 | Entry coordinator + fake clock | 🟡 | 同上 | 无 |
| `bridge.admission.prequeried-evidence.is-rechecked-at-native-begin` | 原始查询证据原样传给原生 begin；明确拒绝后不发送不存在宿主的终结请求 | MethodChannel fake | 🟡 | `test/core/platform/unity_host_admission_test.dart` | 无 |
| `bridge.admission.prequery-busy-does-not-submit-begin` | 原只读查询未结束时第二次查询拒绝，不发送 begin | MethodChannel fake + 可控查询 | 🟡 | 同上 | 无 |
| `story.control.entry.registration-slot-blocks-new-visit` | 登记槽繁忙时在预留 terminal 和开始设备工作前拒绝新 visit | Lease coordinator + 可控登记槽 | 🟡 | `test/features/story/application/story_control_lease_coordinator_test.dart` | 无 |
| `core.story-dispatch.identity-and-outcome.distinguishes-unknown` | 核对原宿主与操作身份，分别记录 relay、拒绝、退役或回执丢失/身份不匹配的未知结果 | MethodChannel fake | 🟡 | `test/core/platform/story_data_dispatch_test.dart` | 无 |
| `core.story-dispatch.slot.survives-adapter-replacement` | 平台发送尚未结束时替换适配器实例仍拒绝第二次发送，原请求结束后才释放槽 | MethodChannel fake + 可控 Future | 🟡 | 同上 | 无 |
| `core.story-dispatch.catalog.carries-scope-and-rejects-enter-scene` | 目录消息携带独立作用域与同一序号身份，拒绝以目录作用域发送进入命令 | MethodChannel fake | 🟡 | 同上 | 无 |
| `core.story-dispatch.receipt.rejects-every-mismatched-identity` | 逐项替换原生回执的身份字段，均只能记未知、不能记 relay 成功 | MethodChannel fake | 🟡 | 同上 | 无 |
| `core.story-dispatch.pending-send.does-not-block-terminal` | 数据调用挂起时可独立终结原宿主，旧数据槽仍占用直至实际结束 | MethodChannel fake + 可控 Future | 🟡 | 同上 | 无 |
| `story.catalog.dispatch.partial-unknown-stops-and-never-replays` | 目录进度对首项结果未知时不补发第二项或重发原对 | 稳定协调器 + 可控 relay | 🟡 | `test/features/story/application/story_scene_coordinator_test.dart` | 无 |
| `story.catalog.dispatch.shares-sequence-with-scene` | 场景与目录发送使用同一递增序号分配器 | 稳定协调器 + 可控 relay | 🟡 | 同上 | 无 |
| `story.data-bridge.scene.superseded-build-sends-nothing` | 数据读取期间场景失效时不返回旧数据或发送消息 | 数据服务 + 可控 Repository | 🟡 | `test/features/story/application/story_data_bridge_service_test.dart` | 无 |
| `story.data-bridge.scene.builds-immutable-bootstrap-without-sending` | 构造不可变场景与进度数据，不直接发送消息 | 数据服务 + fake Repository | 🟡 | 同上 | 无 |
| `story.entry.gate-rebuild.reads-current-service` | Gate 的认证刷新期间触发可控 Storage Provider 状态重建，断言入口调用当前 service 一次，lease 仍处于 entering；此测试使用替身，不覆盖真实 Auth/Storage 切换。 | Widget + Provider 重建替身 | ✅ | `test/features/story/presentation/story_screen_test.dart` | 无 |
| `story.entry.gate-account-change.cancels-original-attempt` | Gate 期间账号 generation 改变时，不取得 lease 或调用宿主。 | Widget + SessionLifecycle | ✅ | 同上 | 无 |
| `story.entry.disposed-service.reports-cancellation` | 已销毁 service 的菜单与直达入口均返回 cancelled。 | Service | ✅ | 同上 | 无 |
| `story.entry.in-flight-invalidation.reports-cancellation` | 初始化等待中 service 销毁，完成后返回 cancelled 且不调用 show。 | Service + 可控 Future | ✅ | 同上 | 无 |
| `story.entry.init-failure.reports-failure` | 引擎初始化异常返回 failed 和错误信息。 | Service | ✅ | 同上 | 无 |
| `story.entry.verification-rebuild.shows-current-host` | 已验证真实 Gate→VerificationGuard→AuthNotifier→UserStorageNotifier 链路在同账号强制切换真实可控存储后，旧 service 被销毁、新实例按原身份发起一次宿主显示请求；使用 fake AuthRepository 和 mock MethodChannel。原生前台/桥 ready 证据及最终退出 loading 仍待后续阶段验证。 | Feature flow / Widget + ProviderContainer + fake AuthRepository + mock MethodChannel | 🟡 | `test/features/story/presentation/story_screen_test.dart` | 无 |
| `story.entry.post-gate-rebuild.uses-current-binding` | Gate 放行后、数据解析前再次重建，菜单入口使用最新绑定，直达入口发送当前账号和原目标的 bootstrap；无旧实例调用 | Widget + 可控 Gate/存储 + recording sender | ⬜ | 同上 | 无 |
| `story.entry.direct-route.enforces-current-gate` | 直接访问 Story 路由仍执行强制远端认证和设备历史；拒绝/取消时不初始化、不显示、不取得 lease。路由外已预检查也不能绕过路由内检查 | Widget + fake HTTP / Gate + recording host | ⬜ | 同上 | 无 |
| `story.entry.silent-skip.never-marks-shown` | 旧数据服务失效或显示返回 cancelled/failed 时，即使握手已成功、异步方法正常结束，也不 markUnityShown/confirmShown，不设置页面成功态，并收尾原 lease；show 正常回执仅视为请求接受，不替代生命周期确认 | Widget + 可控服务结果/宿主 | ⬜ | 同上 | 无 |
| `story.entry.launch-accepted.keeps-presentation-pending` | showUnityVisit 正常返回，但尚无匹配生命周期/ready 事件时，仍处启动等待，不 markUnityShown/confirmShown、不更新 Unity 覆盖投影或报告入口完成；120 s 到期按缺失宿主阶段失败 | Widget + mock MethodChannel / controllable lifecycle / fake clock | ⬜ | 同上 | 无 |
| `story.entry.gate-disposal.cancels-before-launch` | 等待远端认证时卸载页面，迟到结果不取得租约或发起宿主请求。 | Widget + 可控认证 Future | ✅ | 同上 | 无 |
| `story.entry.device-history-disposal.cancels-before-launch` | 等待设备历史时卸载页面，迟到异常不读取已销毁页面的 WidgetRef、不发起宿主请求。 | Widget + 可控设备历史 Future | ✅ | 同上 | 无 |
| `story.entry.route-disposal.cancels-before-launch` | 分别挂起 post-frame 启动、实名认证与设备历史，卸载页面后完成旧等待；不得继续读取 WidgetRef、显示 Unity、更新页面或弹 Toast | Widget + 可控 Future | ⬜ | 同上 | 无 |
| `story.entry.background-gate.defers-unity-launch` | 后台 Gate 放行不取得 lease 或启动宿主，恢复前台后启动一次 | Widget + controllable Gate / app lifecycle | 🟡 | 同上 | 无 |
| `story.entry.background-gate.account.cancels-entry` | 后台 Gate 放行后切号，再恢复前台不能取得 lease 或初始化宿主 | Widget + 可控 Gate / SessionLifecycle | 🟡 | 同上 | 无 |
| `story.entry.background-gate.dispose.cancels-entry` | 后台 Gate 放行后卸载页面，恢复前台不能取得 lease 或初始化宿主 | Widget + 可控 Gate / SessionLifecycle | 🟡 | 同上 | 无 |
| `story.scene.failure-return.shows-persistent-flutter-error` | Unity 覆盖阶段发生登记超时/槽忙，保持 faultReturning；只有匹配宿主返回完成且 Flutter 前台可呈现后才在保留的 Story 路由展示持久失败文字及返回/重试，不依赖 Unity 错误消息或后台 Toast。terminal Future 正常结束但宿主 returning/unknown 不能误报错误已展示 | Widget + controllable host visibility/termination / registration | ⬜ | 同上 | 无 |
| `story.scene.fault-return.waits-for-exact-ended-and-free-registration` | 登记槽挂起时独立终结原宿主；匹配 ended 与槽释放后才查询准入，重试期间切号及迟到准入结果不能恢复旧错误 | 稳定协调器 + 可控 terminal / registration / admission | 🟡 | `test/features/story/application/story_scene_fault_coordinator_test.dart` | 无 |
| `story.scene.fault-view.retry-follows-eligibility-and-back-remains-available` | 故障视图持久显示提示；重试随资格禁用，返回始终可用 | Widget | 🟡 | `test/features/story/presentation/story_scene_fault_view_test.dart` | 无 |
| `story.scene.failure-return.disables-retry-until-recovered` | 返回 Flutter 后旧登记请求仍挂起，重试禁用且返回可用；新菜单/直达入口也不得创建宿主。旧请求结束与宿主准入恢复只更新按钮资格，不自动重进；点击后重新 Gate/原子准入再尝试原目标，条件变化时继续留在错误页 | Widget + controllable registration/terminal/probe / recording launch | ⬜ | 同上 | 无 |
| `story.scene.failure-return.preserves-route-on-native-exit` | sceneChangeFailed 与 requestExit、dispose、终结回执交错时，故障返回不立即 pop 掉失败页，不重复返回；用户已移除路由则只保存同账号单份错误、不重建路由，切号或新 attempt 后旧结果不得覆盖当前 UI | Widget + controllable native events / router / SessionLifecycle | ⬜ | 同上 | 无 |
| `story.entry.retry.rechecks-eligibility` | 初始化失败后释放租约并显示重试；重试再次检查认证和设备历史，在原账号代次下只发起一次宿主请求，等待生命周期证据。 | Widget + 可恢复初始化/Gate | ✅ | 同上 | 无 |
| `story.entry.identity.account-reentry-revokes-old-attempt` | 账号 A→B→A 时原入口句柄同步失效，不能因相同 userId 再次变为有效。 | Service + SessionLifecycle | ✅ | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.deadline.accepts-only-original-budget` | Gate 放行时记录一次 120 s 绝对期限，再次接受不续期，时钟到期时句柄校验失效；尚不证明实际宿主/挂起 Future 受该期限约束。 | Service + 可控单调时钟 | ✅ | 同上 | 无 |
| `story.entry.binding.replacement-revokes-original-service` | 登记新绑定时撤销旧绑定，旧绑定迟到撤销不影响新绑定。 | Service + SessionLifecycle | ✅ | 同上 | 无 |
| `story.entry.identity.supersession-cancels-prior-attempt` | 新入口使旧句柄失效，旧句柄迟到取消不影响新句柄。 | Service + SessionLifecycle | ✅ | 同上 | 无 |
| `story.entry.startup-timeout.ignores-late-initialization` | 初始化超过原入口期限后返回失败，迟到结果不得发起 show。 | Service + fake clock / 可控初始化 | ✅ | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.session-change.cancels-pending-startup` | 初始化等待期间切号，原入口取消，迟到完成不发起 show。 | Service + SessionLifecycle | ✅ | 同上 | 无 |
| `story.entry.visit-change.rejects-late-startup` | 原 visit 失效后，迟到初始化不能调用宿主。 | Service + 可控 visit | ✅ | 同上 | 无 |
| `story.entry.launch-accepted.deadline-remains-active` | 缺少宿主证据时，入口期限继续计时并在相等时到期。 | Service + fake clock | ✅ | 同上 | 无 |
| `story.entry.deadline.propagates-to-bridge` | 提供的绝对启动期限被 Bridge 沿用，同 visit 重复登记不续期。 | Bridge + 可控期限 | ✅ | 同上 | 无 |
| `story.entry.direct-scene.waits-for-host-evidence` | 启动请求接受时保留直达意向，不提前提交场景消息。 | Service + recording sender | ✅ | 同上 | 无 |
| `story.entry.binding-ready.starts-single-visit` | 存储 loading 时不创建 lease，绑定就绪后仅启动一次。 | Widget + 可控存储 | ✅ | `test/features/story/presentation/story_screen_test.dart` | 无 |
| `story.entry.show-rebuild.retains-original-visit` | show Future 挂起时替换同账号数据服务，保留原 visit 且只调用一次 show；此替身测试不证明原生前台。 | Widget + 可控 show / 存储 | ✅ | 同上 | 无 |
| `story.entry.init-rebuild.preserves-single-visit` | 初始化等待中重建数据服务，仅执行一次初始化、暂停和 show，保留原 lease；尚未覆盖真实宿主握手及 Bridge 进入意向。 | Widget + 可控初始化 / 存储 | 🟡 | `test/features/story/presentation/story_screen_test.dart` | 无 |
| `story.entry.show-rebuild.accepts-only-host-confirmation` | 分别在握手和显示等待阶段替换数据绑定；保留原 entryOperationId、host token、期限，仅采用身份匹配的生命周期确认，正常 show 回执不代替 presented，service 重建不导致重复 show | Service + controllable host/clock | ⬜ | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.presentation.confirms-lifecycle-only` | 当前 hostPresented=true 才标记 markUnityShown/confirmShown 和宿主覆盖投影；bridgeReady 尚缺失时仍等待通信，不报告菜单/直达完成，不宣称像素或场景已显示 | Service + controllable host lifecycle / recording callbacks | ⬜ | 同上 | 无 |
| `story.entry.bridge-ready.requires-current-host-facts` | 独立组合 presented、unityReady 证据和 relay 可用性，任何一项缺失都不能发布 bridgeReady；原始 unityReady 或乐观 canRelay=true 而无生命周期证据不能放行。设备是否 ready 不作为 Story 桥成功的替代条件 | Service + mock internal host snapshots / ingress | ⬜ | 同上 | 无 |
| `story.entry.lifecycle-events.reject-stale-revisions` | presented/ready 早于握手、accepted 晚到、重复事件、pause 后旧 true 迟到及旧 visit 事件交错；只采纳匹配身份的最新 revision，早到快照经握手校验后使用，迟到 accepted 不降级、旧 presented 不复活 | Service + controllable host snapshots / fake clock | ⬜ | 同上 | 无 |
| `story.entry.business-readiness.remains-unproven` | hostPresented、bridgeReady、初始化关闭同步均成立时菜单可完成；直达还须匹配本次 bootstrap 的全部 relay 证据，调用/queued 回执不足。无 Unity 业务/热更完成合同时不设置 businessReady，不因缺少消费 ACK 无限等待，也不把 storyEntered/relay 当成场景已渲染证明 | Service + recording entry milestones / fake clock | ⬜ | 同上 | 无 |
| `story.entry.concurrent-launch.shares-current-attempt` | 同一入口句柄重复启动复用同一 Future，初始化和 show 各一次；完整 Gate/lease 与跨入口竞态仍待覆盖。 | Service + 可控 Future | 🟡 | `test/features/story/application/story_entry_coordinator_test.dart` | 无 |
| `story.entry.account-change.cancels-original-attempt` | Gate 或初始化等待时 A→B、A→B→A、同 userId 新 generation 均终止原入口；不得拼接旧认证与新设备历史，不沿新账号自动继续，旧清理不影响新 visit | Service + SessionLifecycle + controllable Gate/host | ⬜ | 同上 | 无 |
| `story.entry.binding-wait.is-bounded` | 可控时钟推进到 120 s 前及相等时验证绑定等待和超时；迟到绑定不恢复旧结果。无 lease 时等待及就绪后启动另见 `story.entry.binding-ready.starts-single-visit`。 | Service + fake clock / binding stream | 🟡 | 同上 | 无 |
| `story.entry.rebinding.preserves-original-deadlines` | Gate 放行时建立唯一 120 s entryDeadline；数据等待先消耗预算，后续 Bridge/host startup 使用同一绝对期限，绑定替换、握手/显示/ready 通知均不续期，相等算到期；不改变通信请求槽占用 | Service + fake clock / host / binding stream | ⬜ | 同上 | 无 |
| `story.entry.cold-start.shares-single-entry-budget` | 数据准备先用 8 s，再完成耗时引擎初始化/握手/显示与直达 bootstrap，总计在 120 s 内成功；冷启动/模拟热更超过原 30 s（例如总计 45 s）仍可成功，不在 10 s/30 s 提前失败，到原 120 s 相等及之后即拒绝。断言 host 收到剩余预算而非另开 120 s | Service + shared fake clock / controllable initialization/host/data | ⬜ | 同上 | 无 |
| `story.entry.phase-timeout.classifies-pending-work` | 分别挂起数据、presented、bridgeReady、初始化关闭同步和直达 bootstrap，在原期限结算对应失败；纯数据超时不报设备断连，多个未完成阶段只终结入口一次。hostPresented 不误取消桥 startup 观察，host ready 不误取消直达 bootstrap 观察，不将未知业务/热更进度猜作超时原因 | Service + fake clock / recording phase outcomes | ⬜ | 同上 | 无 |
| `story.entry.stage-observation.never-extends-entry-budget` | 在 entryDeadline 前才取得 token/提交状态时，ACK/relay 的 2 s 观察不能延长未完成的入口；入口已超时仍发起原身份退出清理，并从首次终结调用独立观察 2 s，旧显示/ACK 迟到不能恢复入口 | Service + fake clock / controllable host/state/cleanup | ⬜ | 同上 | 无 |
| `story.entry.rebinding.exhausts-single-retry` | 尚未发送的只读 payload 第一次绑定失效可在原 attempt/visit 下重建一次；第二次失效明确失败，不递归重启、不重复已完成副作用、不重新取得 lease | Service + controllable data bindings | ⬜ | 同上 | 无 |
| `story.entry.platform-failure.cleans-original-visit` | 初始化或显示抛 PlatformException/MissingPluginException、显示明确拒绝时，返回 failed 并结束等待；按原身份释放/取消，后续显式重试可成功 | Service + recording failing/recoverable platform port | ⬜ | 同上 | 无 |
| `story.entry.visible-rebuild.preserves-current-story` | 菜单/直达进入完成后重建数据服务，保留当前剧情、visit、显示事实及进度去重状态，不重跑 show/enterScene、不释放 lease、不重建播放意向；后续数据使用新绑定 | Service + recording host / data adapter | ⬜ | 同上 | 无 |
| `story.entry.late-show.cannot-reopen-after-exit` | 入口取消后显示迟到成功，或旧失败 cleanup 与新进入交错，只收尾原 token/entryOperationId；不设置旧页面可见，不隐藏/释放新 visit | Service + controllable host/cleanup + SessionLifecycle | ⬜ | 同上 | 无 |
| `story.entry.no-storage.exit-still-completes` | 无有效数据 service 时 Flutter 返回仍结束原 visit、释放原 lease、执行适用协议收尾；重复取消幂等。cleanup 抛错结束后只释放请求槽，仍须独立确认旧宿主已终结且通过原生原子准入，不能凭槽空闲启动；本地退出不因原生未知而挂起 | Service + failing cleanup / recording host | ⬜ | 同上 | 无 |
| `story.entry.bootstrap-failure.never-reports-complete` | 直达剧情已显示但数据读取、bootstrap 发送失败/未知时，不报告直达成功；收尾该次进入并返回可重试错误，不能反复自动显示或重发场景 | Service + controllable sender/Repository | ⬜ | 同上 | 无 |
| `story.entry.bootstrap-return.keeps-dispatch-unconfirmed` | 通用 sendToUnity 正常返回、捕获平台异常后返回或原生无 active visit 丢弃后返回，均不设置 bootstrapRelayed；queued 也只记录入队，原 deadline 未见 relay 证据则 dispatchUnknown 并收尾，不自动重发 enterScene | Output contract + controllable void/typed sender / fake clock | ⬜ | 同上 | 无 |
| `story.entry.bootstrap-relay.requires-every-current-message` | 所有必要消息的 relay 证据均匹配当前 entry/host/scene/dispatchOperationId 才完成直达 Bridge 进入；部分成功、失败、旧任务或迟到证据都不足，不据此宣称 Unity 已应用数据 | Output contract + controllable per-message receipts | ⬜ | 同上 | 无 |
| `story.scene.acceptance.registers-generation-before-data-work` | 同步接受 C 即推进稳定层代次、使 B 本地失效，并在等待 C 进度/checkpoints 前发起原宿主代次登记；token 未得时只保留最新待登记代次，获 token 后先登记再发场景数据，原期限不刷新 | Service + recording host registration / controllable data | ⬜ | 同上 | 无 |
| `story.scene.registration.requires-current-ack-before-dispatch` | C 的登记确认未到、失败或身份/代次不匹配时不发 C payload；D 已接受后 C 确认迟到不放行 C。C 失败也不恢复 B，storage/service 重建不清零代次，同 storyId 重新进入也递增 | Service + controllable generation receipts / binding stream | ⬜ | 同上 | 无 |
| `story.scene.registration-timeout.uses-post-entry-ack-budget` | 首次入口早已 completed、原 entryDeadline 已过期且无活跃通信阶段，再接受 C；登记从实际调用起使用独立 2 s 观察，不因旧入口期限立即失败，也不无限等待。分别验证 2 s 前、相等/之后回执，只在有效确认后发 C payload | Service + shared fake clock / controllable registration | ⬜ | 同上 | 无 |
| `story.scene.registration-timeout.caps-active-phase-budget` | 首次入口 pending 时继承原冷启动剩余期限，不新增独立 2 s 限制；入口 completed 后若另有有效通信阶段，登记取其 deadline、实际调用+2 s、sceneDeadline 的最小值，首次固定后不续期。已完成历史阶段不参与求最小值 | Service + fake clock / controllable communication phases | ⬜ | 同上 | 无 |
| `story.scene.change-budget.covers-registration-and-bootstrap` | 已完成入口后接受 C 起算场景任务总预算 30 s，覆盖登记、数据和本次 bootstrap relay；重复通知、重绑定及 pause 不续期。不重开宿主 startup/Gate/show，接受独立 D 只建立 D 的任务预算、不刷新在途请求观察 | Service + fake clock / recording host/data ports | ⬜ | 同上 | 无 |
| `story.scene.registration-timeout.initiates-visible-failure-return` | C 登记超时记 sceneRegistrationUnknown，不发 C/回放 B，取消意向、关闭输出并释放原 visit/lease，通过独立 terminal 路径请求返回 Flutter；只保留历史 completed 记录，不保留活动宿主等待 Unity 内重试。迟到确认不复活原任务，也不谎报已回滚 Unity | Service + controllable registration / recording terminal+visit state | ⬜ | 同上 | 无 |
| `story.scene.registration-slot.rejects-while-original-is-pending` | 旧登记未结束时不发并行登记/积累队列，当前宿主出现 sceneRegistrationBusy 触发一次故障返回；新的 Story 入口也在原生 begin 前拒绝。原调用结束只释放原槽/更新恢复资格，不自动启动已失败场景 | Service + controllable platform Future / fake clock | ⬜ | 同上 | 无 |
| `story.scene.failure-return.bypasses-hung-registration-wait` | 登记 Future 永不完成但 terminal/原生 UI 仍响应时，故障返回立即使用本 visit 预留的独立 terminal 额度，不等待登记结果；exitScene 无法 relay 时仍执行窗口返回，登记槽继续占用、不自动释放或重发 | Service + permanently pending registration / recording terminal host | ⬜ | 同上 | 无 |
| `story.scene.failure-return.keeps-unknown-visibility-honest` | terminal/UI 返回也挂起时，2 s 后只记录 faultReturnUnknown，不宣称 Flutter 错误已可见、不丢在途槽、不循环 finish；原生后来返回且 app 前台才展示一份错误，原登记迟到不能重新发 C 或关闭新 visit | Service + controllable registration/terminal/lifecycle / fake clock | ⬜ | 同上 | 无 |
| `story.scene.supersession.distinguishes-inflight-platform-call` | C 在 Dart 接受后尚未提交平台的 B 被本地拦截；B 已发平台调用但原生尚未知 C 时保留在途事实，不假装已撤回。模拟原生确认 C 后 B 才到达得到 stale，不能仅凭 dispatchOperationId 不同放行 | Service + controllable platform scheduling / native contract fake | ⬜ | 同上 | 无 |
| `story.entry.submitted-scene.never-replays-on-rebuild` | enterScene 已提交且发送 Future 未返回时数据重建，旧任务不补附带进度，不自动重发 enterScene；明确结果未知并按入口失败收尾，不能假设原生已撤回 | Output contract + controllable sender | ⬜ | 同上 | 无 |
| `story.exit.terminal-intent.preserves-notify-before-host-close` | Flutter 主动退出在数据 service 缺失时仍同步关闭本地播放并立即登记 Device 释放；lease 回调与路由退出合并到原身份的一次宿主终结操作，不先触发独立 host.end/cancel 再尝试通用 exitScene。仅验证 Flutter 接线顺序，不冒充原生 relay 证明 | Service + recording terminal host / release ports | ⬜ | 同上 | 无 |
| `story.exit.terminal-result.distinguishes-notification-outcome` | 区分原宿主 relayed、未 ready skipped、relay failed、旧身份 stale 和回执未知；普通 sendToUnity 正常返回不标成通知成功，通知失败仍完成本地清理；原生 requestExit 不请求回发 | Service + controllable terminal host / fake clock | ⬜ | 同上 | 无 |
| `story.exit.terminal-timeout.keeps-old-identity` | 终结回执挂起超过独立 2 s 后结束页面等待并记录未知，原槽保留，不重发无身份 exitScene；新进入立即 hostExitChannelBusy。旧请求真实结束后只释放原槽，不自动启动已拒绝请求；用户重试成功后，旧重复 callback 不能释放/隐藏新 visit | Service + controllable terminal host / fake clock | ⬜ | 同上 | 无 |
| `story.dispatch.identity.preserves-sequence-on-duplicate` | 同一操作重复登记沿用原 dispatchSequence 和不可变 payload，不能在结果未知时换 ID/序号重试；scene/catalog 共用宿主单调序号，service/场景重建不重置，独立新业务请求才取得新序号 | Service + recording host / rebuildable data binding | ⬜ | 同上 | 无 |
| `story.dispatch.retired-result.never-triggers-replay` | 原生返回 stale/previousOutcome=unknown 或摘要不足时，不将其当作从未执行/发送成功，也不自动重建旧任务；旧 terminal 结果丢失同样不重发 exitScene，新 visit 不受旧结果影响 | Service + typed host results / fake clock | ⬜ | 同上 | 无 |
| `story.dispatch.request-slots.remain-bounded-after-timeout` | 分别挂起数据与 terminal 平台请求，跨 service 重建发起大量请求并推进超时；两类未完成平台请求各最多 1 个，场景和菜单各保留有效最新任务，检查点需求最多 32 个；terminal 占槽时不创建新原生 visit，迟到返回只释放原槽 | Service + controllable platform futures / fake clock | ⬜ | 同上 | 无 |
| `story.entry.terminal-busy.rejects-before-native-admission` | 旧 terminal 永不完成、仅 2 s 观察超时；新菜单/直达/路由入口均立即返回 hostExitChannelBusy，不取得新 lease、不 begin/show，不排队等待或增加 terminal 槽。本地已退出结果不冒充原窗口已隐藏 | Service + controllable terminal Future / recording host+lease / fake clock | ⬜ | 同上 | 无 |
| `story.entry.terminal-reservation.excludes-late-old-cleanup` | 同步准入检查并为新 visit 预留退出额度后，迟到旧 dispose/重复 requestExit 不得占用该额度；当前 visit 的首次退出把预留转为唯一 terminal 请求，重复退出不再提交。检查/预留之间不插入异步窗口 | Service + reentrant cleanup / recording admission and terminal ports | ⬜ | 同上 | 无 |
| `story.entry.finished-cleanup-error.permits-explicit-retry` | cleanup 抛错且 Future 已结束只释放原槽；另由匹配原生状态确认旧宿主 ended/可准入后，显式重试重新 Gate 并通过原子 begin 才能进入。保留通知失败/未知事实，不能将槽释放作为窗口关闭证据 | Service + failing terminal host / native state probe / recording Gate | ⬜ | 同上 | 无 |
| `story.entry.cleanup-ended.requires-native-vacancy` | terminal Future 抛错结束，但原生分别为 active、pending、returning、unknown，均不允许启动新宿主；canRelay=false、pause、Registry 无 active 但返回尚未完成也不能冒充 ended，不分配新 token 或发送 show | Service + controllable terminal result / host admission snapshots | ⬜ | 同上 | 无 |
| `story.entry.notification-result.separates-host-termination` | exitScene 通知失败但匹配宿主 ended 且原子准入通过时可进入；通知 relayed 但宿主返回未知时拒绝。断言通知、请求结束与宿主终结三个状态分别保留，不互相推断 | Service + typed terminal/admission results | ⬜ | 同上 | 无 |
| `story.entry.native-probe.bounds-unknown-host-wait` | 通道错误后状态核验使用单个只读槽，实际调用起 2 s 与入口剩余预算先到者结束；挂起不并行追加/轮询，超时不发 begin，不自动重试 terminal，迟到空闲证明不自动启动已拒绝入口 | Service + controllable native state probe / fake clock | ⬜ | 同上 | 无 |
| `story.entry.vacancy-race.compensates-rejected-begin` | 查询显示空闲后原生状态改变，begin 按 admissionRevision/当前成员关系拒绝；本地预留/已登记 lease 精确收尾，无 entering 残留、不发不存在宿主的 exitScene。begin 结果未知时仍保留终结责任，不给后续入口放行 | Service + controllable probe/begin / recording lease+terminal ports | ⬜ | 同上 | 无 |
| `story.entry.late-terminal-result.never-autolaunches-rejected-entry` | terminal 占槽期间拒绝多次新进入；旧 Future 后来成功/失败释放槽，不回放任何被拒绝入口。只有新的用户请求可重新进入，旧身份结果不能影响它的 terminal 预留 | Service + controllable terminal host / recording launch calls | ⬜ | 同上 | 无 |
| `story.entry.pending-host-cancel.retains-exit-responsibility` | 已预留退出额度但尚未发任何原生调用时取消可直接归还；begin/握手已在途时取消必须沿原身份提交一次 terminal，未收敛期间拒绝新宿主，不能借“尚未显示”跳过清理 | Service + controllable begin/handshake/terminal / recording admission | ⬜ | 同上 | 无 |
| `story.entry.pause.preserves-absolute-entry-deadline` | pending 入口在第 8 s pause，多次暂停/恢复均不改变 Gate 放行起的原 120 s；后台到期后只终结一次原 visit/lease。暂停 Timer 投递但推进统一时钟，恢复时先结算超时再处理迟到 presented/ready，不能成功续期 | Service + fake clock / controllable lifecycle | ⬜ | 同上 | 无 |
| `story.entry.resume.continues-only-unsubmitted-steps` | pending 在原预算内恢复同宿主，仅继续从未发起的步骤及未平台提交的有效 bootstrap；不重复 acquire/begin/握手/初始化/show，不自动补发部分或未知 bootstrap，恢复不能重新建立已取消的播放意向 | Service + recording host/data/lease / fake clock | ⬜ | 同上 | 无 |
| `story.entry.completed-pause.preserves-success-and-lease` | 完成菜单/直达进入后 pause，撤销当前 presented/canRelay 但保留 completed、原 visit/lease/token、当前剧情和水位；原 entryDeadline 在后台经过不误报入口失败，不发 exitScene、不 pop 页面、不重复释放 | Service + recording host/lease / fake clock | ⬜ | 同上 | 无 |
| `story.entry.completed-resume.resyncs-without-reentry` | 原 runtime 有效的同宿主恢复，只同步最新关闭状态；不重新 Gate/acquire/show/enterScene/完整进度对，markUnityShown/confirmShown 仍只有首次节点。通信门槛恢复不自动恢复 enabled 或重放 pause 前正值，后续有效 true 仍可按既有协议开启 | Service + lifecycle/availability fake / recording sender | ⬜ | 同上 | 无 |
| `story.entry.resume-recovery.keeps-single-budget` | completed 后首次有效前台恢复启动一次 recovery 预算，重复 pause/resume/ready 不续期；旧在途槽/停止期限不重置。恢复到期仅记录当前通信失败并关闭输出，不覆盖 completed、不自动重开周期；显式恢复请求才可开始后续周期 | Service + shared fake clock / controllable state transport | ⬜ | 同上 | 无 |
| `story.entry.paused-exit.rejects-late-resume` | pause 中发生登出、原生 requestExit、路由退出或原宿主/runtime 明确失效，按原身份终结；随后 presented/ready/新 runtime 回调不复活旧 visit，不把普通 pause/stop 误作 runtime 销毁 | Service + SessionLifecycle / classified host events | ⬜ | 同上 | 无 |
| `bridge.host-presentation.early-event-beats-older-snapshot` | 握手前状态按 token 保存；匹配早到事件不被较旧快照覆盖，pause 后旧 revision 不恢复前台。 | Bridge + 可控握手 / 状态事件 | ✅ | `test/bridges/unity_device/unity_host_presentation_test.dart` | 无 |
| `bridge.host-presentation.relay-does-not-imply-readiness` | 提前到达的 relay 证据不单独建立宿主前台或桥 ready，匹配状态后再归约。 | Bridge + 可控状态 / relay | ✅ | 同上 | 无 |
| `bridge.host-presentation.optimistic-ready-is-not-evidence` | 旧协议乐观 canRelay、错误 token 及无前台的 canRelay 均不能放行。 | Bridge + 可控握手 / 状态事件 | ✅ | 同上 | 无 |
| `bridge.terminal.route-exit.notifies-only-once-after-presentation` | 已显示宿主路由退出只提交一次原身份 terminal，并区分通知与窗口状态。 | Bridge + 可控 terminal | ✅ | `test/bridges/unity_device/unity_terminal_test.dart` | 无 |
| `bridge.terminal.failed-request.releases-only-platform-slot` | terminal 抛错结束后释放请求槽，结果仍为宿主状态未知。 | Bridge + 失败的 terminal | ✅ | 同上 | 无 |
| `bridge.terminal.pending.blocks-next-reservation-until-settled` | terminal 超时及生命周期对象重建后仍占槽，实际结束后才允许新预留。 | Bridge + 可控 terminal / fake clock | ✅ | 同上 | 无 |
| `bridge.terminal.late-failure.never-replays-rejected-entries` | terminal 超时后多次准入均拒绝，迟到失败仅释放原槽并保留未知结果，不自动重放入口。 | Bridge + 可控 terminal / fake clock | ✅ | 同上 | 无 |
| `bridge.terminal.finish.preserves-original-host-identity` | finish 传递原 Registry、entry、token、通知决定及原因，并独立解析窗口状态。 | MethodChannel + 模拟宿主 | ✅ | `test/core/platform/unity_host_admission_test.dart` | 无 |
| `bridge.terminal.pending-begin.finishes-without-token` | 握手在途时以原 entry 终结，迟到握手不能显示旧宿主。 | MethodChannel + 可控握手 | ✅ | 同上 | 无 |
| `bridge.terminal.failed-finish.requires-new-idle-proof` | 终结抛错后原生状态为 occupied、returning 或 unknown 时拒绝新的 begin；只有另行查询到 idle 才继续尝试。 | MethodChannel + 模拟宿主 | ✅ | 同上 | 无 |
| `bridge.admission.stale-snapshot.rejects-native-begin` | 查询后原子 begin 拒绝过期快照，不发起 show。 | MethodChannel + 模拟宿主 | ✅ | 同上 | 无 |
| `story.entry.terminal-busy.rejects-before-lease` | 生产 Provider 接线在 terminal 在途时拒绝新 lease，完成后等待显式重试。 | Provider + 可控 terminal | ✅ | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.entry.host-presentation.projects-only-current-revision` | 使用生产 Provider 接线，show 回执不标记前台；只有当前 token 和 revision 更新 lease 与可见性，旧状态不能恢复。 | Provider + 模拟宿主 | ✅ | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.entry.menu-readiness.requires-closed-relay` | 菜单入口等待匹配 presented、bridgeReady 和初始关闭 relay，任一条件不足不完成。 | Provider + 模拟宿主 / relay | ✅ | 同上 | 无 |
| `story.entry.host-rebuild.preserves-single-visit` | 真实用户存储在握手和 show 挂起时分别强制重建；Dart Provider、Bridge 和模拟宿主保留同一 visit、入口身份和期限，握手与 show 各一次。 | Provider + 可控存储 / 模拟宿主 | ✅ | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.entry.new-attempt.rejects-unreleased-visit` | 旧 lease 尚未释放时新入口不能复用，释放后新入口使用新 visit。 | Provider + 模拟宿主 | ✅ | 同上 | 无 |
| `story.entry.late-show.preserves-new-visit` | 旧 show 迟到成功时，新 visit 不被释放或取消。 | Provider + 可控宿主 Future | ✅ | 同上 | 无 |
| `story.entry.late-show-failure.preserves-new-visit` | 旧 show 迟到失败时，清理仅针对旧入口，不影响新 visit。 | Provider + 可控宿主 Future | ✅ | 同上 | 无 |
| `story.entry.late-handshake.preserves-new-visit` | 旧握手在新 visit 建立后返回时不能发起旧 show 或取消新入口。 | Provider + 可控宿主 Future | ✅ | 同上 | 无 |
| `story.entry.host-budget.covers-storage-handshake-show` | 手动推进单调时钟模拟数据等待 8 s、45 s 握手及 show，沿用原 120 s；不驱动 Timer 回调，不覆盖 2 s ACK 交错。回执只证明启动请求接受，直达数据不提前发送。 | Provider + 可控单调时钟 / 模拟宿主 | ✅ | 同上 | 无 |
| `story.entry.show-deadline.rejects-late-acceptance` | show 回执在原期限前、相等及之后到达时，分别只接受期限前回执。 | Provider + 可控单调时钟 / 模拟宿主 | ✅ | 同上 | 无 |
| `story.entry.handshake-deadline.rejects-late-reservation` | 握手回执在原期限前、相等及之后到达时，过期回执不能发起 show。 | Provider + 可控单调时钟 / 模拟宿主 | ✅ | 同上 | 无 |
| `story.entry.binding-change.preserves-stable-coordinators` | 同账号 force storage 重建真实带动数据库、Repository、数据服务替换；旧绑定失效、常驻入口/入站/lease 协调器实例不变，底层握手与租约次数不增加 | Provider + controllable UserStorage + recording host | ⬜ | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.entry.binding-unavailable.rejects-stale-storage` | 连续覆盖保留旧值的 loading/error、service dispose、旧存储关闭后读取失败及新绑定恢复；观察到失效后旧绑定不发送，不依赖 epoch 单独判定。 | Provider + 可控用户存储 / Repository | ✅ | `test/features/story/application/story_binding_lifecycle_test.dart` | 无 |
| `story.entry.closed-binding.shows-retry-without-host` | 数据 service 创建失败时展示重试，不取得 lease、不发起宿主启动。 | Widget + failing service | ✅ | 同上 | 无 |
| `story.entry.binding-loading.releases-retained-value` | 保留旧 AsyncData 的 loading 撤销旧绑定，数据就绪后发布新绑定。 | Provider + 可控存储 | ✅ | 同上 | 无 |
| `story.entry.retained-loading.does-not-rebuild-ingress-service` | 保留旧值的 loading 不重新创建旧入站 service，存储就绪后恢复。 | Provider + 可控存储 | ✅ | 同上 | 无 |
| `story.entry.binding-error.rejects-retained-value` | 保留旧 AsyncData 的 error 撤销旧绑定、发布错误，新数据就绪后恢复。 | Provider + 可控存储 | ✅ | 同上 | 无 |
| `story.entry.binding-error.wakes-waiting-entry` | 等待绑定的入口收到 storage error 立即失败，不等待期限或发送。 | Provider + 可控 Future | ✅ | 同上 | 无 |
| `story.entry.service-disposal.revokes-active-binding` | 直接销毁 service 同步撤销绑定，新 service 发布后恢复。 | Provider + service | ✅ | 同上 | 无 |
| `story.entry.closed-storage.rejects-pending-read` | 真实测试存储关闭后迟到读取失败，撤销原绑定且不发送。 | Provider + 可控读取 / 测试存储 | ✅ | 同上 | 无 |
| `story.entry.stale-read-failure.preserves-new-binding` | 旧存储迟到读取失败不撤销新存储绑定，新服务仍可发布。 | Provider + 可控读取 / 测试存储 | ✅ | 同上 | 无 |
| `story.entry.binding-revocation.blocks-old-snapshot` | 同一 service 重绑定后，原绑定的迟到快照不发送，新任务可发送。 | Service + 可控读取 | ✅ | 同上 | 无 |
| `story.entry.old-binding-error.preserves-rebound-service` | 同一 service 重绑定后，原绑定迟到读取错误不撤销当前绑定。 | Service + 可控读取 | ✅ | 同上 | 无 |
| `story.entry.read-failure.blocks-concurrent-snapshot` | 一项读取失败撤销绑定，其他并发旧读取完成后不发送。 | Service + 并发可控读取 | ✅ | 同上 | 无 |
| `story.entry.service-disposal.blocks-pending-progress` | service 销毁后，迟到同步不刷新旧 Provider、不发送进度。 | Service + 可控同步 | ✅ | 同上 | 无 |
| `story.entry.unpublished-switch.exposes-observation-gap` | 先让旧库读取成功，再挂起实际 switchUser 的旧库关闭，保持原 epoch/service identity 且不伪造 loading/dispose；在发送边界断言现有公开身份仍相同，记录仅靠这些信号无法阻止同账号快照提交。待新绑定真正发布后，旧 continuation 必须停止；此用例只暴露合同限制，不证明严格失效或产品已接受该窗口 | Provider flow + actual switchUser + controllable storage close / recording sender | ⬜ | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.bridge.binding-swap.keeps-single-ingress-listener` | 存储 loading→ready、连续重建期间入站监听数量始终为一；交界处消息只处理一次，旧异步 continuation 不能向新绑定发送或清除新任务 | Provider + recording message stream / controllable sender | ⬜ | 同上 | 无 |
| `story.sync.binding-rebuild.keeps-single-coordinator-and-story-context` | 数据绑定重建时保持同一个协调器实例和当前剧情，后续进度请求使用当前剧情 | Provider + fake Storage/Repository | 🟡 | `test/features/story/application/story_providers_test.dart` | 无 |
| `story.sync.unbound.coalesces-reads-and-discards-writes` | 无绑定时合并 configReady，拒绝章节写入且恢复绑定不重放写入 | Provider + fake Storage/Repository | 🟡 | 同上 | 无 |
| `story.sync.pending.account-change-does-not-replay-old-demand` | 切号后不向新账号发送旧账号的待同步需求 | Provider + SessionLifecycle | 🟡 | 同上 | 无 |
| `story.sync.pending.visit-end-discards-old-demand` | visit 结束立即清除其待同步需求 | Provider + Lease coordinator | 🟡 | 同上 | 无 |
| `story.sync.unbound.retains-only-latest-progress-target` | 无绑定期间只保存最后一个进度目标 | Provider + fake Storage/Repository | 🟡 | 同上 | 无 |
| `story.sync.unbound.retains-scene-context-without-replaying-event` | 无绑定时记录场景上下文，不重放原进入事件；后续新请求使用该上下文 | Provider + fake Storage/Repository | 🟡 | 同上 | 无 |
| `story.bridge.unavailable-progress.coalesces-current-requests` | 无数据绑定时重复 configReady 合并一条全目录需求，requestUserProgress 只保留最新目标；就绪后按当前剧情上下文同步，队列不随消息数增长 | Provider + binding stream / recording sender | ⬜ | 同上 | 无 |
| `story.bridge.pending-progress.clears-on-account-or-visit-change` | 无存储时积累同步需求，再切号/退出并建立新 visit；旧需求清除，旧等待成功/失败均不发送到新账号，也不覆盖新需求 | Provider + SessionLifecycle + controllable data work | ⬜ | 同上 | 无 |
| `story.bridge.unavailable-mutation.rejects-without-replay` | 无绑定时章节完成、检查点写入等账号变更消息明确拒绝，无数据写入；新绑定就绪不自动重放，后续有效新消息仍可处理 | Provider + recording Repository / Unity ingress | ⬜ | 同上 | 无 |
| `story.bridge.partial-progress.stops-automatic-replay` | 旧 userProgress 可能已提交后绑定失效，未提交 restore 不补发，新绑定不自动重发第一条或整个对；标记 progressSyncUnconfirmed，消费该次自动需求，旧结果不覆盖新状态。覆盖第一条回执正常、未知和半途抛错 | Provider + controllable Repository/sender | ⬜ | 同上 | 无 |
| `story.bridge.unsent-progress.rebuilds-with-current-snapshot` | 两条均未平台提交时绑定失效，允许在原预算和一次重绑定额度内从新绑定构造完整快照；两条必须来自同一不可变快照，不能拼接新旧检查点 | Provider + controllable Repository / recording sender | ⬜ | 同上 | 无 |
| `story.bridge.confirmed-progress.avoids-rebuild-replay` | 两条均有原任务 relay 证据后绑定重建，只保留原发送完成记录，不自动重发；同一任务重复分发/重建回调不重复发送，不据此宣称 Unity 只消费一次 | Provider + typed recording sender | ⬜ | 同上 | 无 |
| `story.bridge.new-progress-request.permits-explicit-resync` | 半套/未知后不会自动重发；后续新接收 requestUserProgress 才按接收语义构造当前完整快照，第一条可能与旧快照相同，测试不把重复等同一次性副作用安全；不能声称辨认了原始 Unity 请求 ID | Provider + controllable Unity ingress / recording sender | ⬜ | 同上 | 无 |
| `story.bridge.no-storage.request-exit-returns-once` | 无 service 时 Unity requestExit、Flutter 返回和迟到重建交错，仍按原 token 完成释放/页面退出；不回发原生退出的 exitScene，最多一次 pop，不误关新 visit | Provider/Widget + mock MethodChannel + controllable cleanup | ⬜ | 同上 | 无 |
| `story.exit.ingress.old-host-cannot-release-current-visit` | 原生接收 token 不匹配当前宿主时不释放 visit、不发页面退出通知；匹配时只释放原 visit | UnityBridge + Lease coordinator + 模拟原生入口 | 🟡 | `test/features/story/application/story_unity_exit_identity_test.dart` | 无 |
| `story.exit.ingress.missing-evidence-cannot-release-current-visit` | 无原生入口身份的退出消息不能释放当前 visit 或通知页面 | UnityBridge + Lease coordinator + 模拟原生入口 | 🟡 | 同上 | 无 |
| `story.exit.late-callback.cannot-pop-after-new-visit-retires` | 旧退出收尾期间新 visit 创建并结束，旧异步回调不能发页面返回通知 | UnityBridge + 可重入 Lease coordinator | 🟡 | 同上 | 无 |
| `story.exit.late-callback.cannot-pop-after-account-switch` | 原 visit 清理期间切号，旧回调不通知新账号的页面返回 | UnityBridge + SessionLifecycle | 🟡 | 同上 | 无 |
| `story.runtime-loss.late-callback.cannot-pop-new-visit` | runtime 丢失后的原 visit 清理与新 visit 创建/结束交错时，旧回调不通知页面退出 | UnityBridge + 可重入 Lease coordinator | 🟡 | 同上 | 无 |
| `story.data-bridge.binding-change.suppresses-old-payload` | 同账号/generation 但 epoch、bindingRevision 或 service identity 变化时，挂起的进度/checkpoints 读取返回不得发送旧 payload；仅 session lease 仍有效不足以放行 | Service + controllable Repository / binding guard | ⬜ | `test/features/story/application/story_data_bridge_service_test.dart` | 无 |
| `story.data-bridge.disposal.blocks-pending-work` | dispose 撤销尚未提交的 payload/缓存失效回调；迟到数据或异常不补旧发送、不写新账号、不复活已失效绑定 | Service + controllable Repository/sender | ⬜ | 同上 | 无 |
| `story.data-bridge.rebind-retry.avoids-repeating-mutations` | 只读 bootstrap 重建不重复已开始的服务端同步上传/进度写入；绑定失效后原操作结果仅结束自身工作，新绑定不重放变更 | Service + recording Repository / binding guard | ⬜ | 同上 | 无 |
| `story.entry.native-display.rebuild-recovers-current-entry` | Android/iOS 当前实际包分别验证菜单和直达剧情：实名刷新触发同账号 force 重建后原握手关联实际显示，退出/快速重入正常；记录平台、App/Unity 版本、入口身份与显示日志。普通 mock 测试不证明 Surface 真正显示 | Android/iOS 真机回归 | ⏸️ | 人工/Patrol 原生显示回归（不计普通测试通过数） | 无 |

#### 3.5.1 原宿主退出通知与终结（原生前置合同，待实施）

以下不计入普通 Flutter 测试通过数。生产方案 2.4 的内部终结接口尚未实现；Flutter fake host 只能验证调用合同，不能证明 Android/iOS 串行边界内的实际 relay/取消顺序。原生接口改造属于额外实施范围。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.terminal-exit.relays-before-invalidation` | active 且可 relay 的原身份退出时，在同一原生串行步骤先调用 exitScene relay，再清 active/待发队列并返回 Flutter；不能将 exitScene 留在随取消清空的普通队列。断言实际 relay 记录，不只断言 Dart sender 调用 | Android/iOS 原生单测 + 当前包真机日志 | ⏸️ | `android/`、`ios/` 原生宿主测试（待补充） | 无 |
| `core.unity-host.terminal-exit.rejects-stale-and-duplicate` | 原生层直接注入迟到旧 finish 并构造替换宿主，旧 entry/token 不能 relay 到新宿主或将其隐藏；重复 finish、lease 释放和原生 requestExit 交错，原身份至多尝试一次 relay，首次退出原因保持不变。此为原生防御测试，不证明 Flutter 允许在 terminal 槽挂起时启动新宿主 | Android/iOS 原生单测 + 可控串行调度 | ⏸️ | 同上 | 无 |
| `core.unity-host.terminal-exit.unavailable-still-terminates` | pending、无 active、未 ready、relay 引用缺失、relay 抛错分别返回明确的 skipped/stale/failed 结果并终结匹配宿主；不等待 ready、不回灌到后续 visit、不将通道正常返回误报 relayed | Android/iOS 原生单测 + 真机异常回归 | ⏸️ | 同上 | 无 |

#### 3.5.2 启动接受、生命周期与桥就绪（原生前置合同，待实施）

对应生产方案 2.4“四层启动事实”。内部状态模型/事件需要扩展；普通 Flutter 测试只验证给定证据时的状态归约，不能证明原生确实从生命周期取得证据，更不能证明 Unity 业务、热更或首帧完成。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.launch-accepted.excludes-presentation-proof` | Android startActivity 返回与 iOS 显示调用返回分别只产生接受事实；onCreate/bind 或启动时置 unityVisible 不发布生命周期 presented。initUnityEngine 的确认回执不冒充 runtime/业务 ready | Android/iOS 原生单测 + 当前包日志 | ⏸️ | `android/`、`ios/` 宿主生命周期测试（待补充） | 无 |
| `core.unity-host.presentation.tracks-current-lifecycle` | Android 证据判断单测通过；真实 Activity 生命周期、旧回调与新 intent 交错，以及 iOS controller/window/app 生命周期仍需原生/真机验证。 | Android/iOS 原生单测 + 可控生命周期 | ⏸️ | 同上 | 无 |
| `core.unity-host.bridge-ready.requires-runtime-continuity` | 同 runtime 的热重入可复用仍有效 ready 并匹配当前 presented/relay；新 Activity/runtime 不继承旧 ready。可 relay 状态快照携带原身份和最新 revision，不以旧缓存推断新宿主就绪 | Android/iOS 原生单测 + 当前 Unity 包真机回归 | ⏸️ | 同上 | 无 |
| `story.entry.native-milestones.distinguish-rendered-business` | 当前 Android/iOS 包分别记录启动接受、生命周期前台、unityReady/relay、热更/业务画面的实际时序；Flutter 日志不把前三者写成“热更完成/场景已渲染”。真实画面、Surface 首帧和业务可交互由真机/Unity 侧验证 | Android/iOS 真机 + Unity 实际包 | ⏸️ | 人工/Patrol + logcat/Xcode 与画面证据 | 无 |

#### 3.5.3 Story 数据 relay 与重复应用（前置合同及协议限制）

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.story-dispatch.reports-actual-relay` | 原 entry/token 有效、场景代次等于已登记最新值且 dispatchOperationId 不重复才 relay；逐项记录实际调用结果，不以普通队列入队返回冒充全部 relayed。旧身份、旧场景、无 relay、部分失败/结果未知均不得报告整批成功，重复原操作不重新调用 | Android/iOS 原生单测 + 可控 relay | ⏸️ | `android/`、`ios/` Story 数据宿主合同测试（待补充） | 无 |
| `story.progress.actual-package.validates-repeat-application` | 当前 Unity 包在收到 userProgress A 后中断，再收到 A/restore A 或 B/restore B，验证重复第一条与混合版本的进度/解锁表现及奖励/事件是否重复；未确认幂等和可接受的中间态前不得启用半套后自动完整重发。本用例只观察实际包，不修改 Unity | 当前 Unity 包 + Android/iOS 真机回归 | ⏸️ | 人工/Unity 消费端与画面/业务状态验证 | 无 |
| `story.entry.explicit-retry.validates-repeat-side-effects` | 原 enterScene 可能已被 Unity 处理但 Flutter 结果未知时，用户显式重试同一目标属于新业务操作，不承诺严格一次执行。对当前实际包验证奖励、扣费、一次性解锁等副作用是否重复；有风险时须有产品明确接受记录。登记包版本、场景与验证结论/风险依据，不能以新 operation ID 去重或用户点击重试代替验证/接受 | 当前 Unity 包业务验证 / 产品风险验收 | ⏸️ | 人工/Unity 消费端业务结果及产品接受记录（待补充） | 无 |
| `story.progress.atomic-consumption.requires-unity-contract` | 现有 Unity 无批次事务/消费 ACK，无法证明两条消息原子应用或严格一次消费；明确不作为 Flutter mock/原生 relay 测试已覆盖的保证 | 协议限制 | ⏸️ | 不纳入本轮实现与普通测试通过数 | 无 |

#### 3.5.4 原生场景代次登记与迟到请求（待实施）

原生测试验证的是原生已登记最新代次之后的拒旧；Dart 接受与原生登记之间的传播窗口单独列出，不当作已消除。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.scene-generation.rejects-late-old-scene` | B 平台调用先发但延迟执行，C 的代次先登记且 payload 已 relay，再投递 B；即使宿主相同、dispatchOperationId 不同，B 的 enterScene/附带进度仍被判 stale，relay 记录无 C 之后的 B | Android/iOS 原生单测 + 可控串行队列 | ⏸️ | `android/`、`ios/` Story 场景代次合同测试（待补充） | 无 |
| `core.unity-host.scene-generation.advances-monotonically` | 登记 C 后旧 B 登记晚到不能降代；重复 C 幂等，payload 携未登记更高代次不能自行升代，同 storyId 仍比较代次。C 构造/relay 失败不降回 B，重建不清门槛 | Android/iOS 原生单测 + recording relay | ⏸️ | 同上 | 无 |
| `core.unity-host.scene-generation.rechecks-at-each-relay` | B 已入队待 relay 时登记 C，执行 B 闭包前复核并丢弃；B 已 relay 第一条后 C 在下一次调度前登记，B 剩余附带进度被拒绝且不报告整批成功。校验与 relay 之间无异步插队，通用发送不能旁路 | Android/iOS 原生单测 + 可控分批 relay | ⏸️ | 同上 | 无 |
| `core.unity-host.scene-generation.isolates-host-lifetime` | 旧宿主的登记/数据/回执不能修改新 token 的门槛或将已终结身份复活；菜单目录进度不能夹带场景进入或将旧场景附带进度伪装成独立目录数据 | Android/iOS 原生单测 | ⏸️ | 同上 | 无 |
| `story.scene.native-registration.defines-propagation-boundary` | Dart 已接受 C 但登记尚未抵达原生，原生先 relay 已在途 B 属于无新代次证据的窗口；不宣称零旧 relay。原生登记 C 的确认可界定此后拒旧，但不能证明 Unity 已取消此前 B | 跨端因果/协议限制 | ⏸️ | 架构限制；不计入严格零旧 relay 的通过证明 | 无 |

#### 3.5.5 操作身份保留、水位与有界回收（待实施）

对应生产方案 2.4“操作身份、水位与有界回收”。原生集合大小、实际 relay 次数和水位需直接断言；普通 Flutter fake 只能验证调用方处理，不代替本表的原生证据。缓存上限为 dispatch/terminal 共用 32 条固定字段摘要，不将全部历史 operation ID 留在另一个隐藏集合。

Android `dispatchCacheIsBoundedAndNeverRepeatsRetiredOperations` 与 iOS `testDispatchCacheIsBoundedAndNeverRepeatsRetiredOperations` 已编写、未运行，覆盖 Registry 层部分水位、冲突和共享 FIFO 行为；尚未覆盖实际 relay 调用及以下合同的完整交错，不能视为下表已通过。

Android `catalogAndSceneShareWatermarkAndEnableProtectedData` 与 iOS `testCatalogAndSceneShareWatermarkAndEnableProtectedData` 已编写、未运行，覆盖目录/场景共享水位、跨作用域冲突和合同启用门槛；通用队列实际 relay 的双端集成测试仍待补充。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.dispatch-history.rejects-after-result-eviction` | 同一 active 宿主执行超过 32 个操作，淘汰最早摘要后再投递原 dispatch ID/sequence；返回 stale/previousOutcome=unknown 且 relay 次数不增加。明确失败、部分 relay、relay 后抛错均不回退水位，未知不能被当作首次执行 | Android/iOS 原生单测 + recording relay | ⏸️ | `android/`、`ios/` 宿主操作台账测试（待补充） | 无 |
| `core.unity-host.dispatch-history.handles-gaps-and-conflicts` | 大序号先处理后，小序号即使从未执行也保守拒绝；同序号同 payload 返回已有结果/inProgress，不追加等待者，同序号异内容能查明时 identityConflict。改变场景或目录标签不能复用旧 sequence 越过宿主水位 | Android/iOS 原生单测 + 可控请求排序 | ⏸️ | 同上 | 无 |
| `core.unity-host.terminal-history.rejects-after-visit-retirement` | visit 结束并清除成员记录/结果缓存后，迟到 finish/cancel/dispatch 不 relay、不隐藏新窗口、不重新 begin 旧 entry；返回 stale/unknown。重复 finish 与 requestExit 重入只能共享首次原因和一次通知尝试，pending 被提前取消后迟到 begin 也被拒绝 | Android/iOS 原生单测 + recording relay/visibility | ⏸️ | 同上 | 无 |
| `core.unity-host.operation-history.bounds-continuous-visits` | 可控循环至少 10000 次 begin/activate/场景发送/finish，穿插旧场景与旧 terminal 重复请求；active/pending 总数不超过 2、结果摘要总数不超过 32、水位数量为常数，无历史 ID/tombstone 集合增长、无历史 payload/Activity 引用保留，旧请求不产生额外副作用 | Android/iOS 原生单测 + 台账大小/字段断言 | ⏸️ | 同上 | 无 |
| `core.unity-host.operation-history.retains-inflight-slots` | 原操作未结束时触发超时、回收和大量新 visit；不能驱逐在途执行记录后创建平行副作用，数据/terminal 槽及最新待发意向有界；已被移除宿主的旧闭包在执行前成员复核失败，迟到完成不写新记录 | Android/iOS 原生单测 + 可控串行调度/平台 adapter | ⏸️ | 同上 | 无 |
| `core.unity-host.operation-history.isolates-registry-incarnations` | clear、账号/Provider 重建和 Unity unload 不降低存活 Registry 的水位；真正重建 Registry 时签发新 nativeIncarnation，旧 begin/advance/dispatch/finish 不能作用于新实例；原生存活而 Dart 重置序号时拒绝旧范围，不静默重置门槛 | Android/iOS 原生单测 + 可控 Registry 生命周期 | ⏸️ | 同上 | 无 |
| `core.unity-host.operation-history.rejects-sequence-overflow` | 两端统一上限附近、非法/负值与溢出序号不得回绕、截断或复用旧身份；显式新 incarnation 建立后才允许新计数域，原 incarnation 请求仍拒绝 | Android/iOS 原生协议单测 | ⏸️ | 同上 | 无 |

#### 3.5.6 pause、后台计时与同宿主恢复（待实施）

本次已编写但未运行 `bridge.lifecycle.pause.completed-preserves-visit-and-recloses`、`bridge.lifecycle.pause.pending-preserves-original-deadline`、`bridge.lifecycle.pause.old-ack-deadline-survives-resume`（`test/bridges/unity_device/unity_communication_coordinator_test.dart`），以及 Android `pauseRequiresFreshClosedRelayBeforeIngressReopens`、iOS `testUnityPauseRequiresFreshClosedRelayBeforeIngressReopens`。这些用例仅覆盖部分本地状态与原生门槛，尚不能代替原生生命周期交错及真机后台验证。

Flutter 状态迁移与计时合同登记于 3.5 主表，以下验证实际平台证据；不以 fake 生命周期事件代替原生 foreground/runtime 分类和系统挂起时钟验证。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.pause.closes-ingress-before-dart-resume` | Android/iOS 在生命周期暂停时同步撤销 presented/canRelay 并关闭原生入站门槛，Dart 后台回调延迟也不能放行 true/非零；恢复后旧缓存快照不能自动重开，须新关闭同步及匹配 relay 证据 | Android/iOS 原生单测 + 可控 Dart 转发 | ⏸️ | `android/`、`ios/` 宿主生命周期/门槛测试（待补充） | 无 |
| `core.unity-host.resume.distinguishes-runtime-loss` | 普通 pause/stop、同 runtime resumed、controller/window 变化、原 runtime 销毁和身份替换分别发布可辨原因；旧 runtime ready 不能作用于新宿主，单一 canRelay=false 不被误解释为一律 terminal | Android/iOS 原生单测 + 可控生命周期 | ⏸️ | 同上 | 无 |
| `story.entry.native-background.validates-deadline-and-resume` | 当前 Android/iOS 包分别在入口 pending/completed 时切后台，覆盖短暂停、后台超过 120 s、系统挂起/恢复及 runtime 回收；核验统一单调时钟是否覆盖目标间隔，记录首次恢复先结算的期限、租约/visit 是否保留与重入次数，不宣称挂起期间定时器硬实时执行 | Android/iOS 真机 + 当前 Unity 包日志 | ⏸️ | 人工/Patrol + logcat/Xcode 生命周期/计时证据 | 无 |

#### 3.5.7 terminal 挂起与新宿主准入（待实施）

普通 Flutter 合同见 3.5 主表：本地退出/Device 清理不等待 terminal；cleanup 请求结束只释放通道额度，还需原生宿主终结/空闲证据和原子 begin 准入；未结束的 terminal 请求则明确阻止新原生进入。这些保证不能合并成“槽空闲即可进入”或“永久挂起也不阻塞新进入”。不通过多开备用槽、超时丢弃在途记录或 Provider 重建绕过准入。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `story.exit.actual-host.hung-channel-remains-unconfirmed` | 当前 Android/iOS 宿主调用/回执故障时，分别观察 Flutter 本地已退出、原生窗口是否返回、旧请求是否实际结束；原生未完成时不得仅因本地路由 pop 或 Unity requestExit 就释放平台请求槽。后续入口应拒绝，不能把重置本地 incarnation 冒充旧原生调用已隔离 | Android/iOS 原生集成故障测试 + 当前包真机证据 | ⏸️ | `android/`、`ios/` 宿主故障测试/真机回归（待补充） | 无 |

#### 3.5.8 已完成入口后的切篇登记期限（待实施）

普通 Flutter 计时/结果合同登记于 3.5 主表。首次入口 pending 使用原 entryDeadline；completed 后的新场景任务有自己的 30 s 总预算，登记回执观察通常为实际调用起 2 s，并受更早的有效通信期限限制；不将旧 entryDeadline 用于新的业务请求，也不重新启动宿主。

登记失败后的结果策略已收紧：超时/槽忙触发结束原 visit 并返回 Flutter 的可见故障流程，不继续保留 Unity 宿主等待其不存在的错误/重试协议；旧登记槽未收敛时新的 Story 进入也被拒绝，详见 3.5.10。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.scene-registration.acknowledges-without-unity-wait` | 原生 advanceStorySceneGeneration 在身份核验/单调门槛更新完成后即确认，不等待 unityReady、场景 payload、热更或 Unity 消费；确认携原身份与代次。回执被延迟/丢失时不回退门槛，不以 Flutter 超时为理由重执行旧场景 | Android/iOS 原生单测 + 可控回执/relay | ⏸️ | `android/`、`ios/` 场景登记合同测试（待补充） | 无 |

#### 3.5.9 宿主终结证据与原子空闲准入（待实施）

单纯 Future 结束或 Registry 删除 active 不证明原窗口已返回。采用保守拒绝，不由新 begin 隐式替换仍占用的旧宿主；实际原生状态与串行判断须由下列原生测试验证，Flutter mock 不能代替。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `core.unity-host.termination.confirms-window-handoff` | finish 已 relay/抛错或 active 已移除，但返回 Flutter 任务仍未执行/生命周期所有权未转交时，只能 returning/unknown；匹配旧身份的返回完成后才 ended/可准入。runtime 可缓存，不能以 pause/不可 relay 冒充宿主终结 | Android/iOS 原生单测 + 可控窗口/生命周期 | ⏸️ | `android/`、`ios/` 原生宿主准入测试（待补充） | 无 |
| `core.unity-host.admission.rejects-occupied-host` | 旧 active、pending、returning 或 legacy Unity 窗口占用时，新 begin 无副作用拒绝，不隐式覆盖旧宿主、不发新 token/show；terminal 平台回执是否结束不改变该判断 | Android/iOS 原生单测 + recording registry/window | ⏸️ | 同上 | 无 |
| `core.unity-host.admission.rechecks-vacancy-atomically` | 空闲快照发出后旧请求先激活则新 begin 因 occupied/revision 变化拒绝；新 begin 先成功则推进水位并保留唯一 pending，迟到旧 begin/activate/return 不能改变它。检查到建 pending 在同一串行步骤，无旧窗口交接缺口 | Android/iOS 原生单测 + 可控请求顺序 | ⏸️ | 同上 | 无 |
| `core.unity-host.admission.preserves-idempotent-current-entry` | 同一存续 entry 重复 begin 可幂等返回，但 terminalStarted/closed 不因该例外复活；无旧成员/返回任务且 admissionRevision 匹配才允许新 entry，show/activate 只能作用其自身 pending | Android/iOS 原生单测 | ⏸️ | 同上 | 无 |

#### 3.5.10 切篇失败的用户可见回退与恢复（待实施）

生产方案不新增 Unity 错误回包或 C# UI，使用原宿主终结路径返回 Flutter；普通 Widget 测试只验证给定返回证据下的页面状态，实际覆盖关系与用户可见性须验证当前 Android/iOS 包。

| 目标用例名 | 测试内容 | 层级 | 状态 | 验证位置 | 所需数据 |
|---|---|---|---|---|---|
| `story.scene.actual-host.returns-to-visible-error-on-registration-failure` | 使登记确认丢失/挂起但原生 UI/terminal 仍响应，验证独立故障返回真正移走 Unity 窗口、保留 Flutter 失败页；重试受登记槽/terminal/宿主状态共同约束，返回其他 Flutter 页面可用，全程不要求 Unity 新错误消息 | Android/iOS 当前包原生故障注入 + 真机画面/日志 | ⏸️ | `android/`、`ios/` 宿主故障测试及人工/Patrol 回归 | 无 |
| `story.scene.actual-host.records-unresponsive-visibility-limit` | 原生/UI 线程也无响应时，验证本地关闭与窗口实际状态分开记录；不以后台 Flutter Toast/错误 Widget 存在冒充用户看到提示，不循环发送新请求，系统/应用恢复后只显示一份仍有效错误 | Android/iOS 原生集成故障测试 + 真机证据 | ⏸️ | 同上 | 无 |
