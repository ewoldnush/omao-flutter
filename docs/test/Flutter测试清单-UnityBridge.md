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
| `story.target-policy.rejects-ambiguous-ready-devices` | Unity 没有设备选择器时，Story 仅在恰有一个 ready/output-capable Device target 时可用；多个 ready 设备必须明确不可用，不能按列表顺序回退选择。 | Provider + RuntimeCatalog fake | ✅ | 同上 |
| `story.target-policy.resolves-the-only-ready-device` | 恰有一个 ready/output-capable Device 时，Story 必须请求并返回该逻辑设备的 exact-session target，不得构造全局或匿名 target。 | Provider + RuntimeCatalog/target fake | ✅ | 同上 |
| `story.output-grant.acquires-the-only-ready-exact-target` | Story 取得控制租约后，必须只为唯一 ready Device 的 exact target 申请 `story` grant，不能使用匿名或全局输出。 | Provider + RuntimeCatalog/target/actions fake + SessionLifecycle | ✅ | 同上 |
| `story.output-grant.same-owner-new-grant-detaches-unity-output` | Device 状态即使仍为 `story` owner，只要 active grant ID 已不匹配当前 Unity 绑定，Story 必须立即解除输出绑定并向 UI 投影未授权；不得继续向旧 grant 发送。 | Provider + controllable Device actions state stream + SessionLifecycle | ✅ | 同上 |
| `story.control-state.projects-requesting-and-target-unavailable` | Story 申请输出时先投影 `requesting`；Device 以 `targetUnavailable` 拒绝后，状态必须转为 `unavailable`、保留拒绝原因且不能让 Unity 输出视为已授权。 | Provider + controllable Device actions + SessionLifecycle | ✅ | 同上 |
| `story.control.app-root.creates-lease-coordinator-before-story-route` | 挂载真实 `OmaoApp`、剧情路由尚未创建时，app-root 必须创建控制租约 Provider；移除根部 watch 时测试失败。 | App/Widget + mock Router | ✅ | 同上 |
| `story.control.provider.storage-transition-preserves-active-lease` | 用户存储从 `AsyncLoading` 切换为可用时，已取得的控制租约对象、token 与 Device 授权状态保持不变；不得发生额外 acquire/release 或 coordinator 重建。 | Provider + controllable UserStorage + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-durable-lease-after-service-recreation` | `UserStorage` 重建出没有私有剧情状态的新 service 后，Unity `requestExit` 仍先释放原 app-lifetime 租约；不得依赖新 service 的 `_storyControlActive`。 | Provider + controllable UserStorage + mock MethodChannel | ✅ | 同上 |
| `story.control.recreated-service.return.restores-ble-arbitration` | 剧情页通过旧 service 显示 Unity 后，`UserStorage` 的 loading→ready 转换使 service 重建；原生 MethodChannel 的 `requestExit` 仍须关闭剧情页、清空常驻剧情 lease，且新 service 完成 Unity surface 收尾 | Feature flow / Widget + ProviderContainer + controllable UserStorage + mock MethodChannel + fake BLE arbitrator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.return.restores-controller-output` | Unity `requestExit` 释放剧情 grant 后，控制器选择波形并调高强度，必须重新取得 `preset` grant，并经真实 `WaveformPlayerService` 与 session-aware transport 写出非零 payload；不得只更新 Flutter UI 状态。 | Feature flow / Widget + ProviderContainer + recording BLE transport + WaveformPlayerService | 🟡 | 待补充 |
| `story.control.request-exit.release-failure-still-cleans-up-and-returns` | BLE 底层 release 抛错时，`requestExit` 仍须完成旧 service 的协议收尾并通知 Flutter 页面返回；租约不得残留 | Sync coordinator + failing fake control port + fake StoryBridgeService dependencies | ✅ | 同上 |
| `story.control.account-switch.old-termination-cannot-release-new-session-lease` | 真实 A→B `SessionLifecycle` 切号后，模拟迟到的 A 终止 continuation；其 generation 不得释放 B 新取得的控制租约。 | Provider + Device actions fake + SessionLifecycle | ✅ | 同上 |
| `story.control.entry.failure-releases-acquired-lease` | 剧情页已 acquire 租约但 Unity 显示失败时，按 token 释放 BLE 控制并调用 Flutter 返回收尾；不得留下 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.exit-paths.release-durable-lease` | Unity `requestExit` 与 Flutter 主动路由返回均释放 durable lease；前者不回发 `exitScene`，后者发送一次 `exitScene`，重复 Unity 退出不再触发额外释放或 pop | Widget + fake Unity bridge + fake control port + coordinator | ✅ | 同上 |
| `story.control.entry.init-failure-releases-acquired-lease` | 已 acquire 租约后 `initUnityEngine` 失败，必须按 token 释放 BLE 控制并返回 Flutter；不得调用 `showUnity` 或遗留 entering 租约 | Widget + fake StoryBridgeService + fake control port + SessionLifecycle | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.request-exit.service-cleanup-failure-still-returns` | `requestExit` 的旧 service 协议收尾抛错时，仍须通知 Flutter 页面返回；不得重新释放 lease 或让异常冒泡中断入站流 | Sync coordinator + fake failing StoryBridgeService dependencies + fake control port | ✅ | `test/features/story/application/story_providers_test.dart` |
| `story.control.exit-race.flutter-route-and-unity-request-exit-is-idempotent` | Flutter 主动路由返回与 Unity `requestExit` 交错到达时，BLE 底层 exit 最多一次、页面最多返回一次，且不得重复发送 `exitScene` | Widget + fake Unity bridge + controllable control port + coordinator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
| `story.control.protocol.late-request-exit-does-not-release-new-account-lease` | 原始 Unity 消息无 visit/token，无法精确区分新 visit 内到达的旧消息；本次不修改 Unity，此项保留为协议限制，不作为本次实施前置条件，也不得以 Flutter 本地 token 测试宣称覆盖 | 协议限制 | ⏸️ | 不在本次实现范围 |
| `story.control.native-lifecycle.background-return-releases-or-preserves-lease-as-specified` | Android/iOS 的 Unity Activity `onPause/onStop`、系统回收与快速重入，验证租约、Unity visit、BLE 仲裁和 Flutter 页面状态符合定义的保留/释放策略 | Android/iOS 真机集成测试 + logcat/Xcode 生命周期证据 | ⏸️ | Android/iOS 原生测试与真机回归 |
| `story.control.acquire.enters-exclusive-story-mode` | 活跃账号进入 Story 时创建带 session generation 的租约并只执行一次 BLE 独占 hand-off；同一 visit 重复 acquire 复用 token | Service + fake control port + SessionLifecycle | ✅ | `test/features/story/application/story_control_lease_coordinator_test.dart` |
| `story.control.acquire.rejects-without-active-session` | 匿名或终止中账号不能取得 Story BLE 控制租约，也不得调用底层 enter 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.acquire.concurrent-reuses-single-lease` | 两个并发的同账号 acquire 只能执行一次底层 enter，并在 enter 尚未完成时最终返回同一 token | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.visible.marking-preserves-current-token` | Unity 显示就绪只能将匹配 token 从 entering 标记为 active；错误 token 不得修改当前租约 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.matching-token-exits-exclusive-story-mode` | Flutter 主动退出以匹配 token 释放租约并执行一次底层 BLE hand-off | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.entering-eventually-releases` | Unity 尚未显示、底层 enter 仍在进行时收到 Flutter 主动退出，请求须在 enter 完成后释放同一租约且只执行一次 exit | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.stale-token-cannot-release-new-visit` | Flutter 持有旧 token 的迟到释放回调不得释放新 visit；不覆盖无 token 的原始 Unity 消息 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-current-lease-idempotently` | 原生/Unity `requestExit` 按当前 durable lease 释放，不依赖可重建的 Story data service；重复消息只释放一次 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.releases-only-old-generation` | 仅被终止的账号 generation 可强制释放其 Story 租约，其他 generation 不受影响 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.auto-releases-active-lease` | `SessionLifecycle` 进入 terminating 时自动关闭当前 Story 租约和 BLE 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination-during-entering-releases-output` | 进入 Story 的异步 hand-off 尚未完成时账号终止，完成后仍须撤销输出且不得留下租约 | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.enter.failure-clears-lease-and-recovers` | 底层 enter 抛错后不得遗留租约；后续新进入可重新取得租约，串行队列不被失败操作阻塞 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.exit.failure-clears-lease-and-recovers` | 底层 exit 抛错时租约须先被清除；后续进入或退出仍可执行，避免 BLE 状态错误与操作队列永久失败 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.dispose.detaches-session-listener` | 常驻协调器销毁后取消对 `SessionLifecycle` 的订阅；后续 session terminating 不再触发已销毁实例的 BLE 回调 | Service + fake control port + SessionLifecycle | ✅ | 同上 |


### 3.4 UnityDeviceBridge 设备准备与剧情信号适配（目标契约，待实施）

本节替换此前“Story 管理授权”“有候选就报可用”“toggle(true) 才申请”的目标规则。设备/session/授权与错误枚举仅存在于应用组合层 Bridge；Story 业务只消费 ready/播放协议。播放控制全部表述为 Unity 内部选择，Bridge 不判定用户意图或用户操作；Flutter 全新进入不建立首轮播放请求。进入和新 session 可以在播放关闭时准备资源，ready 必须已完成授权首包确认。前文已通过项仍记录现有生产实现，不能作为目标架构已完成的证据。

以下均是待实现/待执行的契约。串行回归使用未修改的真实 Device Manager；同产品测试由 Device 合法配置上限，不能注入超限快照伪造端到端可用。Unity 实际消费与硬件动作另做当前包真机验证。

强制架构验收：识别、门控、剧情侧设备编排和状态同步全部由 Bridge 承担；Unity 代码、既有接口及 payload 保持不变，不得以新增 Unity 字段、handler、ACK/握手或升级 Unity 包让测试通过。Device 代码/接口同样保持现状，原生通信桥属于 Bridge 可改范围；源消息缺失信息的协议限制按文档记录，不伪造通过。


#### 3.4.1 硬件准备与 ready 承诺（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.prepare.connection-without-grant-is-not-ready` | 只有 Runtime ready、能力完整或可申请 target 均不发布 true；原 request 未完成、outputStopping 和 grant 待首包都为 false/false | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.first-snapshot-confirms-exact-grant` | granted 返回后原子订阅首包确认 target/session/grantID，且执行器可用才安装 ready；先撤销再首包时全程不报 true | Bridge + controllable Device fake | 🟡 |
| `bridge.ready.play-command-does-not-request-authorization` | 已发布 ready 后收到 toggle(true)，直接打开已准备分支，不调用 requestOutput，也不等待新的 grant；请求计数严格不变 | Bridge + controllable Device fake | 🟡 |
| `bridge.prepare.initial-visit-acquires-while-playback-off` | 新 visit 初始关闭，Bridge 可为当前 exact session 申请准备资源，准备不提交非零帧，确认后只发布 true/false | Bridge + controllable Device fake | 🟡 |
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

本节“false 后仅 true 可恢复”的条目当前为严格目标候选，与生产旧 Timeline 非零恢复行为存在差异。普通 false 的兼容决策未确定前，不能视为已确认的兼容验收，也不能据此删除生产兼容逻辑；需同时检查信号路径及 Flutter 回传是否改变 Unity BlueEnable。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.play.off-keeps-confirmed-preparation` | toggle(false) 立即关闸并清待发，正常串行 idle 全程保留有效 grant/ready，停止成功只确认屏障完成；不调用 release 再次等待申请 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.normal-idle-preserves-ready-and-play-command` | 唯一已确认 grant 正常 idle 待确认时仍 ready，signalEnded/全零/章节切换不改播放命令，不发 false/false；只有失败或超时移除资源 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.true-uses-prepared-channels-only` | toggle(true) 按已有 ready 通道建立播放代次，不请求授权；无 ready 时拒绝播放、不缓存等待后自动播放 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.protocol-does-not-prove-user-click` | 不提供交互来源字段，同样将 Unity 内部请求转换为 true 开始/重播、false 停止；重复 true 对当前有效播放幂等，出站回包不能回灌命令 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.closed-gate-rejects-nonzero-reenable` | 关闭后非零信号不能开闸；准备期间或未 ready 的信号不缓存，播放只处理后续新帧 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.partial-recovery-does-not-auto-join` | A 仍输出时 B 恢复可准备，但不自动加入活动播放集合；停止再播放直接使用 A/B 已准备通道，不再申请 | Bridge + controllable Device fake | 🟡 |
| `bridge.play.exit-releases-all-prepared-grants` | 退出/账号终止结束准备和播放，解绑全部 ready，取消请求、释放有效 grant；一个设备清理失败不阻止其余及界面收尾 | Bridge + controllable Device fake | 🟡 |


#### 3.4.6 初始状态与 Unity 缓存（待实施）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.visit.initial-off-is-distinct-from-preparing-authority` | 初始 playbackEnabled=false，Bridge 可在关闭态准备 Device 资源；Story 初始化不持有授权类型、不发起 Device 请求 | Bridge + controllable Device fake | 🟡 |
| `bridge.visit.cached-blue-enable-cannot-autoplay` | Unity 缓存 false/true 均先接收本 visit toggle(false)，再接收实际 ready；缓存 true 不能打开播放闸门 | Flutter/宿主 + 当前 Unity 包 | 🟡 |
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
| `bridge.protocol.unity-selects-playback-bridge-only-translates` | 相同 Unity true/false 请求在不提供交互来源的情况下转换为相同播放/停止行为；Bridge 不读取 UI 状态、不构造用户意图或用户操作判断 | Bridge protocol contract | 🟡 |
| `bridge.visit.entry-prepares-without-implicit-play-request` | Flutter 全新进入可以启动关闭态设备/授权准备，但始终 enabled=false，无 playbackGeneration、无非零帧；Unity 的有效播放请求到达后才建立播放代次 | Bridge + recording output | 🟡 |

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
| `bridge.priority.closed-preparation-preempts-existing-owner` | preset/resonance 已输出时进入 Story，enabled 保持 false；关闭态申请仍触发旧来源停止/撤销，停止未成功前不发布 Story ready，确认后不发剧情非零帧；不更改现有 Policy | Bridge + 未修改的 Device Manager + recording adapter | 🟡 |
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
| `bridge.bootstrap.off-pair-relayed-completes-without-unity-ack` | 当前 ready 桥先 relay toggle(false)，再 relay bluetoothState，两次返回后经内部通知完成门槛；不需 Unity 消费 ACK，之后新 true 且设备 ready 才打开播放，不补旧帧 | Flutter + Android/iOS 原生桥 | 🟡 |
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
| `bridge.legacy.closed-phase-input-is-discarded-not-deferred` | 整体播放失效后在无 ready/门槛未完成阶段实际接收 true/signal 并丢弃，S2 准备成功和状态补发不得重放；没有后续可接受入站 true 时始终关闭 | Bridge + native ordered ingress/state | 🟡 |
| `bridge.legacy.unmarked-delayed-true-is-indistinguishable-from-fresh-true` | 两条源端历史分别在 S1 断连前、S2 ready 后产生同 payload true，但均在 S2 就绪且门槛有效后首次送入 Bridge；可观察输入相同，当前协议均可能开闸，后续合法 signal 可写 S2。记录此协议限制，不伪造内部 token 来断言源端新鲜性 | Bridge + controllable source/transport fake | 🟡 |
| `bridge.legacy.unmarked-late-signal-and-stop-have-same-limit` | 闸门打开后首次迟到到达的无标识 signal/false/end 同样按当前接收语义处理；与已识别旧帧不补播区分。内部 arrival sequence/关闭 relay/固定等待不能证明生成代次；局部恢复不自动加入与重复 true 幂等规则继续成立 | 协议契约 + Bridge controllable ingress | 🟡 |
| `bridge.legacy.unity-raw-protocol-needs-no-generation-or-ack` | 只使用现有无 visit/session/播放代次的 Unity 原始 JSON 完成关闭态准备、接收 true、输出、失权和恢复；内部 envelope/代次由 Bridge 维护，不向 Unity 添加字段、要求回显或消费 ACK，Story 不承担设备编排 | Bridge contract + 原生/Flutter fake | 🟡 |
| `bridge.legacy.ingress-context-is-frozen-before-deferred-forwarding` | 原生入口捕获已知宿主身份和内部接收顺序后延迟转发，切换 visit 再恢复时仍按原身份过滤，不重新贴 token；组合层队列同样保持已捕获上下文。设备 session/grant 来自 Device，不能由原生接收标签伪造 Unity 生成代次 | 原生/Flutter Bridge ordered ingress + controllable tasks | 🟡 |
| `bridge.architecture.unity-code-and-interface-remain-unchanged` | 使用现有 Unity 包及原消息接口完成集成；修改范围和协议契约检查确认 Unity C#/包、消息类型/字段、接收入口均未改动，不依赖新增 ACK/握手。识别、门控、准备/恢复、逐设备适配、退出释放与状态投递归属 Bridge，Device 公共接口及底层实现不变 | 架构检查 + 现有 Unity 包集成 | 🟡 |

#### 3.4.19 能力与 exact session 的内部兼容读取（待实施）

兼容路径仅放宽组合层 Bridge 对 Device 内部投影的依赖，不放宽授权/session 约束，不修改 Device API。Device 文档 4.5 的普通 Feature 禁止访问规则继续有效，单个 Bridge 适配器为明确例外。

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.compat.capability-is-captured-with-frozen-exact-session` | 用现有 Runtime reducer/store 与 deviceContextRuntimeSourceProvider 产生 session/冻结能力对，Bridge 适配器同步捕获并复制内部快照；与 Catalog/target/grant 匹配后才 ready，不要求 DeviceContext 新增 session 字段 | Bridge compat + 原 Device runtime/provider/actions | 🟡 |
| `bridge.compat.context-result-cannot-be-stamped-with-current-session` | 旧 S1 DeviceContext 异步结果迟到，当前 Catalog/target 已 S2；不得将旧 context 标成 S2 confirmed。只读取 S2 当前冻结事实，准备/首包等待期间再换 session 时清理旧结果及孤立 grant | Bridge compat + controllable context/runtime/actions | 🟡 |
| `bridge.compat.missing-facts-and-mismatched-session-stay-unready` | Runtime entry 缺 profileFacts、source/session 与 Catalog 不匹配或条目消失时不 ready；不使用 bindingCache、产品枚举、设备名或重新查询静态 Profile catalog 补能力，不借 Manager 将来拒绝冒充准备成功 | Bridge compat + runtime fixtures | 🟡 |
| `bridge.compat.internal-provider-dependency-is-isolated` | 仅 lib/bridges/unity_device/compat 内单点读取内部 source，其他 Bridge 组件只消费私有 session/能力快照；Story/Unity/core 不新增对内部 Device 投影或 profileFacts 的依赖，不读取产品数量作准入、不写 RuntimeStore，控制操作仍走原 actions | 架构契约 + dependency check | 🟡 |
| `bridge.compat.normal-idle-keeps-session-capability-binding` | 正常 idle 时 target 暂投影 outputStopping，但同 session 冻结能力及 grant 仍有效，不误撤 ready；真实 source/session/能力失配仍只终止匹配设备分支，另一设备继续 | Bridge compat + 原 Device state/runtime | 🟡 |

#### 3.4.20 普通 false 与旧 Timeline 的兼容验证（决策待确定）

| 目标用例名 | 测试内容 | 层级 | 状态 |
|---|---|---|---|
| `bridge.timeline.actual-package-stop-play-sequence-is-recorded` | 当前实际 Android/iOS 包及剧情资源记录 StopEvent、普通开关关闭、下一段 PlayBlue 的原始消息及 BlueEnable；区分 false→signal 与 signalEnded→signal。仓库静态 IL 只作证据，不能代替实际版本回归 | 当前 Unity 包 + 真机/消息日志 | ⏸️ |
| `bridge.timeline.false-then-signal-has-explicit-selected-contract` | 明确选择兼容恢复或严格锁闭后验证 false→非零 signal、缺少后续 true 的结果及体验；不得只测 signalEnded 序列就宣称所有旧 Timeline 兼容，也不改 Unity 来制造 true | Bridge + 原始消息序列 fixture；预期待决策 | 🟡 |
| `bridge.timeline.feedback-does-not-invent-unity-switch-semantics` | 按最终规则覆盖普通 false 回包、下一段 PlayBlue、unityReady/重显补发，验证没有因回灌 false 关闭原本开启的 BlueEnable，也不因补发旧 true 重开 Unity 已关闭的开关；不推断交互来源 | Bridge + 当前 Unity 包；预期待决策 | 🟡 |
| `bridge.timeline.compatibility-never-bypasses-recovery-or-stop-barrier` | 任一普通 false 规则下，Bridge 初始/恢复/失权强制关闭不被普通非零帧解除；如选择兼容续播也须等原 idle accepted、使用原有效绑定，不重新申请或偷偷加入恢复设备 | Bridge + controllable grants/idle | 🟡 |
