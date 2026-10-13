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
| `story.bridge.request-next-story-transitions-without-dropping-session` | Unity 请求下一剧情时，Flutter 按目录解析下一项、释放上一段剧情信号、同步新进度并发送新 `enterScene`；无下一项或未知当前项时不退出 Unity、不误改会话 | Service + fake Unity bridge + fake Repository + fake BLE 仲裁器 | ✅ | 同上 |
| `story.screen.request-exit-pops-once-via-coordinator` | Unity `requestExit` 由常驻 coordinator 消费并完成剧情/BLE 清理，剧情页只响应 Flutter 退出事件并返回一次；页面销毁后不再重复 pop 或发送 `exitScene` | Widget + fake bridge + coordinator | ✅ | `test/features/story/presentation/story_screen_test.dart` |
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

