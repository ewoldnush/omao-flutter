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
| `story.control.protocol.late-request-exit-does-not-release-new-account-lease` | A 已退出、B 已取得新租约时，携带 A visit/token 的迟到 Unity `requestExit` 不得释放 B；当前协议若未携带 visit/token，应明确标为原生/Unity 协议前置条件 | Flutter + Unity 协议集成测试（需可注入 visit/token） | ⏸️ | Unity 协议升级后：`test/features/story/application/story_providers_test.dart` |
| `story.control.native-lifecycle.background-return-releases-or-preserves-lease-as-specified` | Android/iOS 的 Unity Activity `onPause/onStop`、系统回收与快速重入，验证租约、Unity visit、BLE 仲裁和 Flutter 页面状态符合定义的保留/释放策略 | Android/iOS 真机集成测试 + logcat/Xcode 生命周期证据 | ⏸️ | Android/iOS 原生测试与真机回归 |
| `story.control.acquire.enters-exclusive-story-mode` | 活跃账号进入 Story 时创建带 session generation 的租约并只执行一次 BLE 独占 hand-off；同一 visit 重复 acquire 复用 token | Service + fake control port + SessionLifecycle | ✅ | `test/features/story/application/story_control_lease_coordinator_test.dart` |
| `story.control.acquire.rejects-without-active-session` | 匿名或终止中账号不能取得 Story BLE 控制租约，也不得调用底层 enter 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.acquire.concurrent-reuses-single-lease` | 两个并发的同账号 acquire 只能执行一次底层 enter，并在 enter 尚未完成时最终返回同一 token | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.visible.marking-preserves-current-token` | Unity 显示就绪只能将匹配 token 从 entering 标记为 active；错误 token 不得修改当前租约 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.matching-token-exits-exclusive-story-mode` | Flutter 主动退出以匹配 token 释放租约并执行一次底层 BLE hand-off | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.entering-eventually-releases` | Unity 尚未显示、底层 enter 仍在进行时收到 Flutter 主动退出，请求须在 enter 完成后释放同一租约且只执行一次 exit | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.release.stale-token-cannot-release-new-visit` | 旧 Unity visit 的迟到退出消息不得释放新 Story visit 的租约 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.request-exit.releases-current-lease-idempotently` | 原生/Unity `requestExit` 按当前 durable lease 释放，不依赖可重建的 Story data service；重复消息只释放一次 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.releases-only-old-generation` | 仅被终止的账号 generation 可强制释放其 Story 租约，其他 generation 不受影响 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination.auto-releases-active-lease` | `SessionLifecycle` 进入 terminating 时自动关闭当前 Story 租约和 BLE 控制 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.session-termination-during-entering-releases-output` | 进入 Story 的异步 hand-off 尚未完成时账号终止，完成后仍须撤销输出且不得留下租约 | Service + controllable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.enter.failure-clears-lease-and-recovers` | 底层 enter 抛错后不得遗留租约；后续新进入可重新取得租约，串行队列不被失败操作阻塞 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.exit.failure-clears-lease-and-recovers` | 底层 exit 抛错时租约须先被清除；后续进入或退出仍可执行，避免 BLE 状态错误与操作队列永久失败 | Service + failing/recoverable fake control port + SessionLifecycle | ✅ | 同上 |
| `story.control.dispose.detaches-session-listener` | 常驻协调器销毁后取消对 `SessionLifecycle` 的订阅；后续 session terminating 不再触发已销毁实例的 BLE 回调 | Service + fake control port + SessionLifecycle | ✅ | 同上 |
