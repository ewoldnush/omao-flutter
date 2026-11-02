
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

<br>
<br>

### 2.3 剧情 BLE 信号桥 `StoryBridgeService`

`StoryBridgeService` 负责把 Unity 的剧情蓝牙消息转换为设备无关的
`DeviceSignal`。它不是 BLE 控制权所有者：剧情控制权始终由
`StoryControlLeaseCoordinator → SignalModeNotifier → SignalControlCoordinator`
取得、交接和释放；Bridge 只能使用被绑定的 `BleOutputLease` 提交信号。

#### 目标输出链路

```text
进入剧情
  → StoryControlLeaseCoordinator.acquire()
  → SignalControlCoordinator.acquire(owner: story, exclusive: true)
  → bindStoryLease(lease)
  → StoryBridgeService.bindOutputLease(lease)
  → Unity bluetoothSignal
  → BleSignalArbitrator.submit(lease, DeviceSignal)
```

Bridge 未持有有效 lease 时必须丢弃 Unity 的 `bluetoothSignal` 并记录诊断；
不得以 `submitSignal(BleSignal(source: SignalSource.story))` 回退输出。这样旧
Unity visit、失效 session 或剧情退出后的迟到消息均不能重启外设。

#### Unity 消息与 Flutter 输出语义

| Unity/Flutter 事件 | Flutter 动作 | lease 是否保留 |
|---|---|---|
| `bluetoothSignal(swing, vibration, durationMs?, delayMs?)` | 经当前 lease 提交对应 `DeviceSignal`；数值限制为 0–100。 | 保留 |
| `bluetoothSignalEnded` | 经当前 lease 提交双零空闲 `DeviceSignal`。 | 保留 |
| Unity `bluetoothToggle(false)` | 立即经当前 lease 提交双零空闲 `DeviceSignal`。 | 保留 |
| Flutter `setBluetoothEnabled(false)` | 向 Unity 同步开关后，经当前 lease 提交双零空闲 `DeviceSignal`。 | 保留 |
| 剧情内切换下一章节 | 在发送下一章节 `enterScene` 前，经当前 lease 提交双零空闲 `DeviceSignal`。 | 保留 |
| Flutter 返回、Unity `requestExit`、启动失败、账号终止 | 调用 `StoryControlLeaseCoordinator.release...`，再由 `SignalControlCoordinator` 执行标准安全停机及后续模式交接。 | 释放/撤销 |

“空闲”与“退出”必须区分：前者只停止当前 Unity 信号，剧情仍独占控制权，
后续 Unity 信号可继续使用同一 lease；后者才释放剧情控制权。Bridge 自身不得
直接调用 `BleSignalArbitrator.release(lease)`，也不得调用
`releaseSource(SignalSource.story)`。

#### Provider 接线约束

`signalControlCoordinatorProvider` 的 `bindStoryLease` 必须连接到当前
`StoryBridgeService.bindOutputLease`，不能保持空实现。接线应通过稳定的
剧情输出绑定入口完成，避免由 `signalControlCoordinatorProvider` 直接反向构建
`storyBridgeServiceProvider` 而形成 Provider 依赖环。

剧情退出回调必须可等待：只有 `SignalControlCoordinator` 完成安全停机或新模式
lease 的交接后，`StoryControlLeaseCoordinator.release` 才算完成；原生界面切换和
路由返回不能替代该 BLE 完成边界。

#### Unity 协议兼容性

本迁移不要求修改 Unity 代码或消息字段。Unity 继续使用现有
`bluetoothSignal`、`bluetoothSignalEnded`、`bluetoothToggle` 与 `requestExit`
即可；lease、归零包、迟到消息拦截及控制权交接均由 Flutter 实现。

#### 当前迁移状态

当前 `StoryBridgeService` 虽已具备 `bindOutputLease` 和 lease 提交分支，但
`bindStoryLease` 仍是空实现，因此生产剧情信号仍会落到旧的 source 路径。
在完成本节的接线和消息结束点改造前，不得删除旧路径；迁移完成后应删除
`BleSignal`、`SignalSource.story`、`submitSignal` 和 `releaseSource` 的剧情专用
回退代码，并以 lease-only 测试替换旧 source 测试。

实现位置：`lib/features/story/application/services/story_bridge_service.dart`、
`lib/features/resonance/application/providers/signal_providers.dart`。
