
# UnityBridge剧情通信

## 1. 功能说明


## 2. 组件说明


### 2.1 通信数据服务 `StoryDataBridgeService`

`StoryDataBridgeService` 是用户数据作用域内的 Unity 剧情数据适配层。它可随当前账号的 `UserStorage`、数据库和 `StoryRepository` 重建；因此只处理可重建的数据读写与协议 payload，绝不持有跨 Unity Story visit 存续的 BLE 控制权。

#### 职责

- 基于当前 `SessionLifecycle.activeLease` 同步单个剧情或全目录的账号进度；服务端刷新失败时保留本地检查点兜底。
- 按固定顺序向 Unity 发送 `userProgress` 和 `restoreUnlockProgress`，并生成兼容的 `payloadJson`、章节完成集合和检查点列表。
- 将 Unity 的数字剧情 ID 或规范 `storyId` 映射到 Flutter 的 `StoryCatalog` 条目。
- 为 Flutter 发起的剧情进入构造 `enterScene` payload（角色、场景、权限、Unity storyId、检查点）；由调用方决定何时发送和显示 Unity。
- 保存章节完成进度，并失效对应的角色/剧情进度缓存。
- 在每个异步边界检查 session lease；账号终止或切换后，不再发送旧账号的进度/解锁数据，也不返回可发送的进入 payload。

#### 不负责

- 不订阅 `UnityBridge.messages`，不分发原始 Unity 入站消息。
- 不管理 Unity Activity/Window 可见性、Unity visit、路由跳转或 `requestExit`。
- 不操作 `SignalModeNotifier`、`BleSignalArbitrator` 或任何 Bluetooth 信号。
- 不持有 Story BLE 独占租约；该职责将由常驻的 `StoryControlLeaseCoordinator` 承担。

#### 当前迁移状态

该 service 已完成独立实现与测试，但尚未接入生产 Provider 或替换旧 `StoryBridgeService` 的数据/payload 职责。常驻 `StoryControlLeaseCoordinator` 已经投入生产调用链，负责 BLE 控制；后续迁移只应逐步替换旧 service 中可重建的用户数据和 payload 工作，不能重新把 BLE 控制权放回数据 service。

实现位置：`lib/features/story/application/services/story_data_bridge_service.dart`。

<br>
<br>

### 2.2 剧情控制租约 `StoryControlLeaseCoordinator`

`StoryControlLeaseCoordinator` 是 app/session 生命周期内常驻的剧情蓝牙独占控制所有者。它不依赖 `UserStorage`、数据库或 `StoryRepository`，因此用户存储刷新、账号数据服务重建和剧情页面销毁都不会遗失当前 Story visit 的控制状态。

#### 职责

- 在活动账号 session 下取得一次 `StoryControlLease`，并通过注入的 `enterStoryControl` / `exitStoryControl` 执行实际的 BLE 仲裁 hand-off。
- 为每次取得分配单调递增的 `token`，并记录 `sessionGeneration`；旧 Unity visit 的迟到退出消息只能匹配旧 token，不能释放新 visit。
- 将租约状态从 `entering` 标记为 `active`，供 Unity 已显示/已就绪节点记录；即使 Unity 尚未就绪，`entering` 租约也可安全释放。
- 串行化 acquire、标记与 release 操作：并发 acquire 复用同一租约，重复 `requestExit` 只触发一次底层 exit，enter/exit 失败后不阻塞后续操作。
- 在 `SessionLifecycle` 进入 `terminating` 时，自动释放被终止账号 generation 所持有的租约；旧账号终止事件不会释放新账号的控制权。
- 暴露 token 精确释放与当前租约释放两条路径：Flutter 主动退出使用 token，原生/Unity `requestExit` 使用 durable 的当前租约，不依赖可重建的数据 service 实例。
- 销毁时取消 `SessionLifecycle` 订阅，避免失效实例继续响应 session 事件；该对象必须由 app 根部的常驻 Provider 持有，而不是随用户存储重建。

#### 不负责

- 不读取、同步或保存账号剧情进度，也不构造 `enterScene`、`userProgress`、`restoreUnlockProgress` payload；这些属于 `StoryDataBridgeService`。
- 不订阅或解析 `UnityBridge.messages`，不管理原生 Unity Activity/Window、路由、Unity visit 或页面显示时机。
- 不直接依赖具体的 `SignalModeNotifier`、`BleSignalArbitrator`；实际控制由构造函数注入的 enter/exit 回调承接，方便替换与测试。
- 不管理 Unity 内部场景、音频、Timeline 或 Unity 引擎 unload。

#### 当前迁移状态

协调器已由 app-root Provider 常驻创建。剧情入口会先取得 lease，成功显示 Unity 后以 token 标记为 active；显示或引擎初始化失败、页面在启动途中销毁时，会按同一 token 释放 lease 并执行 Flutter 收尾。Flutter 主动返回时同样按 token 释放。

`StoryUnitySyncCoordinator` 收到 Unity `requestExit` 时会先尝试释放 durable 的当前 lease；即使底层 BLE release 抛错，仍会继续执行旧 `StoryBridgeService` 的无 BLE 协议收尾，并在收尾成功或失败后通知 Flutter 页面返回。生产环境的 `StoryBridgeService` 已不再直接持有 `SignalModeNotifier` 的 enter/exit 回调。

已完成的非真机回归包括：storage/service 重建后的 `requestExit`、A→B 切号后的新租约保护、显示/初始化失败回收、BLE release 与 service 收尾失败隔离，以及 Flutter 返回与 Unity `requestExit` 交错的幂等性。完整用例见 `docs/test/Flutter测试清单-UnityBridge.md` 的 3.3。

当前仍受协议或原生环境限制：`requestExit` 消息尚未携带 Unity visit/token，Flutter 无法将迟到退出精确归属到旧账号 visit；该情形需 Unity 协议升级后再验证。Android/iOS Unity Activity 的后台、系统回收和快速重入，也仍需原生真机回归。

实现位置：`lib/features/story/application/services/story_control_lease_coordinator.dart`。
