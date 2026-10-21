
## 1. 蓝牙协议


## 2. 分层与总流程

Core BLE 按职责分层：业务 Feature 只提交连接意图和逻辑信号，不直接持有 UUID、平台特征或重连状态。

| 类别 | 组件 | 职责 |
|---|---|---|
| 协议契约与数据模型 | `DeviceSignal`、`BleDeviceOutput`、`BleGattFacts`、Profile 配置与角色 | 表达不可变事实与协议声明，不做 I/O。 |
| Profile 与纯转换 | `BleDeviceProfile`、`BleDeviceOutputEncoder`、`BleDeviceProfileResolver` | 编码、匹配、校验；输入确定则输出确定。 |
| 平台 BLE I/O | `BlePlatformAdapter`、`BleScanner`、`BleGattSession`、`GattCommandQueue` | 隔离插件，执行扫描及 GATT 操作。 |
| 发现与连接会话 | `BleDeviceDiscoveryService`、`BleDeviceSession` | 将广播候选建成一台已确认的设备会话。 |
| 连接管理 | `BleConnectionManager`、未来 `BleConnectionRegistry` | 管理连接意图、会话、重连策略与输出路由。 |
| 信号输出控制 | `BleSignalArbitrator`、`BleSignalSender`、transport | 决定何时发送、发送什么、如何安全停止。 |

```text
业务 Feature → BleSignalArbitrator → BleSignalSender → BleDeviceOutput
                                                          │
扫描：BlePlatformAdapter → BleScanner → DiscoveryService │
连接：BleConnectionManager → BleDeviceSession → GattSession
                                                          ▼
                                            已确认 Profile 的 GATT 写入
```

`BleDeviceProtocol` 是旧 OMAO-ONE 的兼容 codec，不是通用 BLE 能力，见第 8 节。

### 2.1 当前组件调用流程

当前实现存在两条并行路径：OMAO-ONE 的扫描/建链仍使用兼容路径；信号发送已经迁移到 Profile 输出边界。新设备的严格发现与建链能力已实现，但尚未替换现有 UI 连接入口。

```text
【当前生产：OMAO-ONE 扫描与建链】
ControllerConnectionFlow
  │ scanDevices() / requestConnect(BleDevice)
  ▼
BleConnectionManager
  ├─ BlePlatformAdapter：检查适配器、扫描、连接、断开
  ├─ BleDeviceProfileResolver：扫描候选、服务/身份识别
  ├─ 旧兼容回退：名称前缀及宽松 GATT 路径
  └─ 保存 activeProfile、写特征、通知及设备信息

【当前生产：信号输出】
控制器 / 共鸣 / Story
  │ BleSignal
  ▼
BleSignalArbitrator
  │ 来源授权、独占、停止
  ▼
BleSignalSender.forProfile(LegacyDualMotorBleDeviceProfile)
  │ BleSignal → DeviceSignal → BleDeviceOutputEncoder
  ▼ BleDeviceOutput(profileId + endpoint + payload)
BleConnectionManager.writeOutput()
  │ 校验 activeProfile 与 endpoint，复用 GATT 队列/会话校验
  ▼
BlePlatformAdapter 的平台特征写入

【已实现、待接入 UI 的新设备建链】
BleScanner → BleDeviceDiscoveryService → BleDiscoveredDevice
                                      │
                                      ▼
                  BleConnectionManager.connectDiscoveredDevice(...)
                                      │
                                      ▼
                           BleDeviceSession → BleGattSession
                                      │ GATT 结构 + 身份确认
                                      ▼
                              confirmedProfile → writeOutput()
```

| 当前调用关系 | 状态 | 说明 |
|---|---|---|
| `ControllerConnectionFlow → BleConnectionManager.scanDevices/requestConnect` | 生产使用中 | 保留 OMAO-ONE 的名称前缀兼容回退与宽松 GATT 行为；这是待迁移的旧实现。 |
| `BleSignalArbitrator → BleSignalSender.forProfile → writeOutput` | 生产使用中 | 已经使用 Legacy Profile 完成编码和端点校验。 |
| `BleConnectionManager → BleDeviceDiscoveryService → BleDeviceSession` | 发现入口已接入，候选连接待接入 | Manager 已委托发现服务并向 Feature 投影候选；严格连接确认仍由已有 `connectDiscoveredDevice` 承担，等待候选连接入口统一。 |
| `BleConnectionRegistry` | 规划中 | 当前仍由单实例 Manager 管理一个活动连接。 |

<br>
<br>

### 2.2 扫描连接

新架构中，Feature 只表达“开始发现”“选择这台设备候选”“断开连接”的意图，并只消费 `BleDeviceCandidate` 与连接状态。它不直接依赖 `BleScanner`、`BleDeviceDiscoveryService`、`BleDeviceSession` 或 GATT 数据；`BleConnectionManager` 是 Feature 的统一 Core BLE 入口。

```text
【发现：不连接、不读 GATT】
业务层连接流 ControllerConnectionFlow（或未来 Feature 连接协调器）
  │ BleConnectionManager.discoverDevices(request)
  ▼
BleConnectionManager
  │ 委托发现并协调“停止扫描 → 连接”的切换
  ▼
BleDeviceDiscoveryService
  ├─ BleScanner：平台扫描及不可变广播事实
  └─ BleDeviceProfileResolver.matchAdvertisement(...)：广播候选筛选
  ▼
Stream<List<BleDeviceCandidate>>
  │ 返回业务候选；用户选择一台
  ▼
【连接确认：不依赖广播 Service UUID 完整性】
BleConnectionManager.connectDiscoveredDevice(discoveredDevice)
  │ 管理连接状态、用户连接意图及断连清理
  ▼
BleDeviceSession
  ├─ BlePlatformDevice.connect(...)
  ├─ BleGattSession.discover()：取得实际 BleGattFacts
  ├─ BleDeviceProfileResolver.validateGattStructure(...)：校验必需服务/特征/权限
  ├─ BleGattSession.read(...)：读取 matchRule.readExpectations
  ├─ BleDeviceProfileResolver.confirmUnique(...)：只接受唯一确认的 Profile
  ▼
confirmedProfile + ready BleGattSession
  │ Manager 保存活动会话与 Profile，开放 writeOutput
  ▼
BleConnectionState.ready
```

`BleDeviceCandidate` 是 Feature 可见的**待验证设备候选**，不是“可用设备”或“已确认型号”。Manager 在内部保留与之对应的 `BleDiscoveredDevice`，后者携带完整广告事实和 `candidateProfiles`，仅供 Core BLE 连接确认使用。Feature 只能根据名称、RSSI 等展示信息选择哪一台物理设备，不能选择 Profile，也不能在此阶段保存绑定、显示已连接或开放控制输出。

| 组件 | 新架构中的边界 |
|---|---|
| `ControllerConnectionFlow` | 维护 Controller UI 状态、会话租约和设备绑定；只调用 Manager 的发现、连接、断开 API。 |
| `BleDeviceDiscoveryService` | 仅由 Manager 调用；从广播产生带候选 Profile 的 Core 内部 `BleDiscoveredDevice`，候选不等于已确认型号。 |
| `BleScanner` | 只扫描及停止扫描；不筛选型号、不连接、不读服务。 |
| `BleConnectionManager` | Feature 的统一 BLE 门面；委托发现，接收完整发现上下文，管理扫描/连接切换、连接生命周期、断连与后续输出路由；不重复实现发现或 GATT 确认规则。 |
| `BleDeviceSession` | 一次物理连接的确认事务；任一必需结构或身份校验失败即关闭 GATT/物理连接，不能产生可写会话。 |
| `BleGattSession` | 封装单台已连接设备的 discover/read/write/subscribe 与资源释放。 |
| `BleDeviceProfileResolver` | 纯匹配与校验；扫描阶段仅产生候选，连接后才按 GATT 事实与读取值唯一确认。 |

目标 Manager API 如下。`discoverDevices(...)`、`stopDiscovery()` 与 `connectCandidate(...)` 已接入：Manager 缓存内部发现记录、仅输出 `BleDeviceCandidate`，并将确认建链结果投影为 `BleConnectionResult`。Controller 仍使用旧 `scanDevices()`；Profile 会话按 `BleConnectionRequest` 的自动重连策略尚待接入。

```dart
class BleConnectionManager {
  Stream<List<BleDeviceCandidate>> discoverDevices(BleScanRequest request);
  Future<void> stopDiscovery();

  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  );
  Future<void> disconnect();
}
```

`BleConnectionResult` 的字段、失败原因及 Session 映射统一定义在 [6.1 `BleConnectionManager`](#61-bleconnectionmanager)；2.2 只约束业务调用顺序。

调用规则：

1. `discoverDevices()` 委托 `BleDeviceDiscoveryService.discover()`；Manager 在内部缓存每个 `BleDiscoveredDevice`，再只向 Feature 返回不含广告/Profile 细节的 `BleDeviceCandidate`。
2. Feature 选择设备后进入 `connecting`，调用 `connectCandidate(candidate, request)`；Manager 从当前发现缓存取回对应的 `BleDiscoveredDevice`，先停止发现，再开始连接确认，避免同一适配器并发扫描与建链。
3. 只有得到 `BleConnectionSucceeded` 后，Feature 才可更新为 `connected`、保存设备绑定并允许控制输出；`confirmedProfile` 由 Core BLE 保存和消费，Feature 不应据此做协议分支。
4. 得到 `BleConnectionFailed` 时，Feature 保持或重新展示候选列表并显示失败原因；不得保存绑定、标记已连接或开放 `writeOutput`。
5. `BleConnectionRequest` 由 Feature 创建，声明本次连接的重连策略；Manager 持有并执行它，但不推断业务是否仍需要连接。
6. 用户主动断开、登出或 Feature 撤销请求时，Manager 清除 Request，关闭 Session，并禁止后续自动恢复。
7. 链路丢失时，Manager 仅在 Request 仍有效且策略允许时重连；否则转为 `disconnected`。

连接失败时，`BleDeviceSession` 必须清理已经建立的物理连接和 GATT 资源，并将结构化失败结果交回 Manager；Manager 转为 `disconnected`，而不是把未确认设备留在可写状态。未来同时连接多个外设时，应由 `BleConnectionRegistry`（或 `BleConnectionCoordinator`）持有共享的 DiscoveryService/Scanner，并为每台设备维护独立的 Manager/Session；Feature 仍只面对同一套发现和连接接口。

迁移 Controller UI 时，应将 `startScan()` 替换为订阅 `BleConnectionManager.discoverDevices(...)`，并将 `connectDevice(BleDevice)` 替换为 `connectCandidate(BleDeviceCandidate, request)`；完成前必须保留旧路径，避免影响已连接的 OMAO-ONE。

<br>
<br>

### 2.3 待办：控制信号写入

业务模块只产生“谁在控制、各逻辑通道的强度与时序”，不持有 Profile、UUID、特征对象或 payload。一次候选连接只有返回 `BleConnectionSucceeded`、Core 已持有已确认 Profile/Session 后，才允许进入下列输出链路。

```text
Controller / Resonance / Story
  │
  │ 业务动作：预设强度、音频同步强度、剧情信号
  ▼
SignalModeNotifier / StoryBridgeService
  ├─ 切换输出模式、清零旧强度
  └─ 授权 preset / resonance，或建立 story 独占
  │
  ▼
BleSignalArbitrator.submitSignal(BleSignal)
  ├─ 拒绝未授权、非独占来源和已终止账户会话的信号
  └─ 只把当前获准来源的最新逻辑信号交给 Sender
  │
  ▼
BleSignalSender.forProfile(...)
  ├─ 迁移适配：现有 BleSignal → DeviceSignal
  ├─ 保留最新一条；每 200ms 串行发送，不重叠写入
  └─ 零强度/结束会话走安全停止包
  │
  ▼
BleDeviceOutputEncoder.encode(DeviceSignal)
  ├─ BleDeviceProfile.signalFrameEncoder
  │    └─ DeviceSignal → 设备控制帧 payload
  └─ BleDeviceProfile.signalEndpoints + profileId
       └─ BleDeviceOutput
  │
  ▼
BleConnectionManager.writeOutput[ForSession](output)
  ├─ 校验 session generation、已确认 Profile ID 与输出端点
  ├─ 确认 BleDeviceSession 仍为 ready
  └─ 通过 GATT 队列串行调度普通包/安全停止包
  │
  ▼
BleGattSession.write(serviceUuid + characteristicUuid, payload)
  │
  ▼
BlePlatformCharacteristic.write(...)
  └─ 实际 BLE 特征写入
```

当前业务生产者仍提交带来源的 `BleSignal`，以便仲裁器执行授权；Profile-aware Sender 在自身边界把它适配为 `DeviceSignal`。以后若业务入口改为直接表达 `DeviceSignal`，应先扩展 `BleSignalArbitrator` 的带来源输入 API，再由它转交 Sender；业务代码不能绕过仲裁器直接调用 Sender 或 Manager。

关键门禁如下：

- `BleConnectionSucceeded` 前不得发送；Manager 没有 ready 的已确认 Session 时拒绝普通输出。
- 仲裁器未授权、剧情独占不匹配或账户输出已终止时，业务信号在写入前被拒绝。
- Sender 在链路未就绪时只保留最新的普通逻辑信号，不写入；没有活动物理链路时，零强度安全包也只停止 Sender，不做空写。
- Manager 只接受当前已确认 Profile 的 `profileId + signalEndpoints`；业务层无法凭 UUID 向任意特征写入。

```text
  DeviceSignal
    │
    ▼
  BleSignalFrameEncoder
    └─ 按具体设备协议生成 payload 字节
    │
    ▼
  BleDeviceOutputEncoder
    └─ 组合 Profile ID、GATT 写入端点、payload
    │
    ▼
  BleDeviceOutput
    └─ 交给 BleConnectionManager / BleGattSession 实际写入
```

分工：
- BleSignalFrameEncoder
    - 每种控制帧协议一个实现；
    - 只知道 DeviceSignal → Uint8List payload；
    - 不知道 UUID、服务、连接或写入操作。
    - 例如旧双电机的 LegacyDualMotorSignalFrameEncoder，单电机的 SingleMotorSignalFrameEncoder。

- BleDeviceOutputEncoder
    - 不理解任何控制帧格式；
    - 从 BleDeviceProfile 获取：
        - signalFrameEncoder 生成 payload；
        - BleDeviceProfileConfig 派生的 signalEndpoints 确定写入位置；
        - Profile ID 标记输出属于哪个型号协议。
    - 生成 BleDeviceOutput。

<br>
<br>

### 2.4 信号仲裁

仲裁核心组件为 `DeviceSignalControlRegistry`、`SignalControlCoordinator` 和 `BleSignalArbitrator`。每个蓝牙设备（处于 ready 状态、已确认 Profile 的 `BleDeviceSession`）有独立的控制域：业务 UI 通过 `SignalModeNotifier` 将控制意图交给 Registry；Registry 路由到该设备的 Coordinator；Coordinator 作出业务决策并申请 `BleSignalArbitrator` 的输出控制权；Arbitrator 确认设备可用后，调用该设备专属的 `BleSignalSender`。

`SignalControlCoordinator` 负责管理业务层调用仲裁，`SignalControlCoordinator` 通过 `SignalArbitrationPolicy` 判断请求是否有权获取控制，执行停止播放器/同步任务、清强度、解绑旧 lease、请新 lease。

`BleSignalArbitrator` 负责校验是否具有信号控制权和 Session 有效性：
- 当前账户输出门禁是否开启；
- 蓝牙连接是否 ready；
- 是否需要撤销旧 lease；
- 全零安全停止是否成功；
- 是否被更晚的请求取代；
- 成功后签发新 lease。

只有获准信号才由仲裁器交给 BleSignalSender 编码并写入设备。

```text
控制器 / 共振 / 剧情 UI
  │ 调用 SignalModeNotifier，产生控制意图
  ▼
SignalModeNotifier（Feature UI 状态入口）
  │ handle(target, intent)
  ▼
DeviceSignalControlRegistry（业务状态与按设备路由）
  ├─ 先发布 DeviceControlState.transitioning
  ├─ 读取该设备当前控制状态
  ▼
SignalControlCoordinator（该设备业务层）
  ├─ 调用 SignalArbitrationPolicy 得到切换决策
  ├─ 停止应停止的旧生产者、清零应清零的业务状态
  ├─ 向当前已确认设备会话申请/释放输出控制权
  ▼
BleSignalArbitrator
  ├─ 立即废弃旧 lease，拒绝旧业务的迟到信号
  ├─ 通过 Sender 写入全零安全停止包
  ├─ 停止成功后签发新 lease
  ├─ 只接受新 lease 提交的 DeviceSignal
  ▼
新业务生产者持有新 lease
  │ submit(lease, DeviceSignal)
  ▼
BleSignalSender → BleDeviceOutputEncoder → BleConnectionManager / BleGattSession

状态返回（不经 GATT）
BleSignalArbitrator 的 lease 撤销 / Session 失效事实
  → DeviceSignalControlRegistry 转换并发布 DeviceControlState
  → SignalModeNotifier 订阅该 target 的状态流并更新 Provider 状态
  → UI 使用 ref.watch(...) 重建、显示模式/禁用状态/失权原因
```

业务仲裁规则如下：

- 用户选择“常用波形”时，只有常用波形的强度变化能够驱动设备；共振同步即使仍在后台计算，也不会改变设备状态。
- 用户选择“共振”时，只有共振同步的强度变化能够驱动设备；常用波形播放器不再影响设备。
- 用户在常用波形、共振和关闭之间切换时，系统先停止上一种控制，再启用下一种控制。用户不会看到上一模式的非零强度被带入新模式。
- 用户进入剧情时，剧情控制独占设备：进入瞬间停止常用波形或共振的现有输出；剧情期间，其他页面或后台任务的强度变化都不会抢走控制权。
- 用户退出剧情后，系统只恢复原本的界面控制上下文，不恢复进入剧情前的非零强度；是否再次输出、输出多大强度，仍由用户后续操作决定。

arbitrator 保证：

- 用户进入控制会话后，设备输出才可以开启；退出登录、退出控制会话或控制权限失效后，设备立即停止输出。
- 蓝牙断开、连接降级或设备会话失效时，系统停止当前输出。重新连接后也先保持停止状态，不能自动重放断开前的强度，必须产生新的有效控制操作后才可重新输出。

业务之间不直接相互调用或订阅 BLE Core；UI 刷新的唯一业务返回通道是 **`DeviceSignalControlRegistry.watch(target)` → `SignalModeNotifier` → Riverpod Provider 状态 → `ref.watch(...)` 的页面**。UI 不订阅 `BleOutputLease` 或 `BleOutputArbitrationEvent`。

正常切换时，Registry 先发布 `transitioning`；Coordinator 在安全停止屏障开始前同步停止旧生产者、清理相应强度；成功授予新 lease 后，Registry 再发布新业务的 `granted`。为避免界面等待 BLE 写入，Notifier 可以立刻更新用户所选的模式上下文；但设备是否真的可输出、是否失权，必须以后续的 `DeviceControlState` 为准。断连、会话终止或来自其他入口的 lease 撤销时，Arbitrator 发布结构化撤销事实，Registry 将其翻译为 `revoked` 或 `unavailable`，调用 Coordinator 停止原生产者，再将新状态推送给 Notifier 和 UI。仲裁器仍会拒绝旧 lease 的迟到信号，这是最后一道安全边界，而不是 UI 刷新的来源。

每个已确认的 BLE 连接会话维护独立的 `DeviceControlState`：

| 字段 | 语义 |
|---|---|
| `requestedMode` | 用户上次选择的普通模式；用于恢复 UI 上下文，不能据此恢复旧的非零输出。 |
| `effectiveMode` | 当前真正持有该设备输出控制权的业务模式；失权后必须变为 `off`。 |
| `status` | `idle`、`transitioning`、`granted`、`revoked`、`unavailable`；UI 据此显示、禁用或提示。 |
| `revocationReason` | `replaced`、`released`、`disconnected`、`degraded`、`sessionTerminated`、`safetyStopFailed` 等业务可读原因。 |

UI 只监听 `DeviceControlState`，不得监听 `BleOutputLease` 或 `BleOutputArbitrationEvent`。预设播放器、共振同步和剧情桥接只接收 Coordinator 的绑定/撤销命令；没有有效 lease 时必须静默。

<br>
<br>

### 2.5 待办：连接记录日志

> **设计状态：待实现。** 本节定义连接成功后的设备档案、连接会话与后端同步边界；不改变本次现有的 `DeviceBindings`、`UsageLogs` 或 `/userDevices` 调用。

连接记录不能由 Controller 在 `connect()` 成功后直接拼装，也不能把平台 `deviceId` 当作永久硬件序列号。平台 ID 在 iOS、权限变化或设备重置后可能变化；只有 Profile 已确认且读取到的语义化设备事实才可用于建立稳定档案。BLE Core 负责产生这些中立事实，`features/device` 负责记录、合并和同步策略。

#### 2.5.1 触发与调用链

```text
BleDeviceSession
  ├─ 唯一确认 Profile
  ├─ 读取连接确认必需的身份特征
  └─ 对 Profile 声明的“记录用”可读特征执行 best-effort 读取
       │
       ▼
BleConnectionManager
  └─ confirmedConnectionEvents: BleConfirmedDeviceConnection
       │  （只含已解码的中立事实；不含 UUID、GATT 对象或原始字节）
       ▼
features/device: DeviceConnectionRecordService
  ├─ 解析稳定身份、合并/新建设备档案
  ├─ 写入一次本地连接会话和当前设备事实
  ├─ 将待上报的设备摘要放入 outbox
  └─ 订阅后续 BleDeviceFactUpdate，按字段规则更新设备档案
       │
       ├─ DeviceRecordRepository（Drift，本地事务）
       └─ DeviceHistoryRepository（网络；只消费 outbox）
```

`BleConfirmedDeviceConnection` 是新增的 Core 输出对象，建议至少包含：`connectionId`（Manager 的 sessionId）、`connectedAt`、`profileId`、展示名称、扫描时 RSSI、平台临时 ID、以及已解码的 `BleDeviceFacts`。它不是数据库行，也不携带 `BleGattSession`、UUID、特征值原始字节或业务“绑定”状态。

连接确认失败、扫描到候选、仅平台链路建立但未确认 Profile，均不得产生连接记录。连接确认后的可选信息读取（例如固件、电量）失败，只记录为该字段未知或诊断事件，**不能回滚已经成功的连接记录，也不能断开可用设备**。

#### 2.5.2 数据模型

现有表的职责需要拆分，而不是继续向 `device_bindings` 或 `usage_logs` 添加字段：

| 表 / 聚合 | 一行代表什么 | 关键字段 | 约束与用途 |
|---|---|---|---|
| `device_records` | 当前用户认识的一台逻辑硬件设备 | `id`、`identity_kind`、`identity_value`、`profile_id`、`advertised_name`、`gap_device_name`、`display_name`、`model_identity`、`serial_number`、`factory_date`、`factory_code`、`manufacturer_name`、`firmware_revision`、`hardware_revision`、`first_connected_at`、`last_connected_at`、`connection_count` | `identity_kind + identity_value` 在用户库内唯一；保存可变的最新资料和累计摘要，不保存每次连接。身份取值必须遵守 Profile 声明的策略；广播名称与 GAP 名称分列，`display_name` 仅为 UI 派生值。 |
| `device_connection_logs` | 一次已确认 Profile 的连接会话 | `id`（UUID）、`device_record_id`、`manager_session_id`、`client_platform`、`profile_id` 快照、`bluetooth_mac_address`（可空）、`platform_peer_kind`、`platform_peer_identifier`、`rssi_at_discovery`、`connected_at`、`disconnected_at`、`disconnect_reason`、`end_reason` | `manager_session_id` 在同一用户库中唯一；`device_record_id` 非空并外键关联 `device_records.id`；建立时写入，断开时补结束字段。MAC 与平台不透明标识保留各自来源和语义，不互相替代。 |
| `device_sync_outbox` | 一项可重试的后端设备摘要同步任务 | `id`、`device_record_id`、`connection_log_id`、`event_id`、`payload_version`、`status`、`attempt_count`、`next_retry_at`、`last_error` | `event_id` 是幂等键；本地事务完成后再异步发送，网络失败不影响连接体验。 |

`device_records` 的硬件身份不是全局固定优先级，而是由 `BleDeviceProfileConfig` 声明 `deviceIdentityStrategy` 决定。`DeviceConnectionRecordService` 只消费 Profile 已确认后输出的身份候选，不能自行按型号猜测。

| Profile / 身份策略 | 允许建立逻辑设备档案的条件 | `identity_kind` / `identity_value` | 不满足条件时 |
|---|---|---|---|
| 新设备：`serialNumber` | 已解码且非空的标准 `2A25`。 | `serialNumber` / 规范化 SN。 | Profile 可显式声明其他回退身份；未声明时不把平台 ID 伪装为 SN。 |
| **OMAO-ONE：`macThenIosPeerIdentifier`** | Android：平台提供的有效 MAC；iOS：优先从广播数据解析出的有效 MAC，广播未携带时回退系统 `CBPeripheral.identifier`。 | 有 MAC 时为 `bluetoothMac` / 规范化大写 `AA:BB:CC:DD:EE:FF`；iOS 无广播 MAC 时为 `iosPeripheralUuid` / iOS identifier UUID。 | 三种来源都不可用时，才不建立记录并报告记录失败；已确认连接本身仍可使用。 |
| 其他明确允许的平台回退策略 | 无稳定硬件标识但存在非空平台不透明 ID。 | Profile 指定的 `identity_kind` / `profileId + platformPeerIdentifier`。 | 不建立记录；不得伪造成 SN 或 MAC。 |

OMAO-ONE 在 iOS 广播未携带 MAC 时，`iosPeripheralUuid` 是该 iOS 平台上的逻辑硬件标识；以后若某次广播取得同一设备的 MAC，记录服务可将旧 UUID 档案合并到 MAC 档案。合并在同一事务中完成：连接日志改指向目标档案、首次连接时间取最早、最后连接时间取最新、连接次数求和，再删除旧档案。

`profile_id` 是协议档案标识，不是硬件身份；同一硬件的 Profile 配置升级时可以更新 `device_records.profile_id`，但每条 `device_connection_logs` 必须保留当时使用的快照值，方便排查历史兼容问题。

**基础设备信息（连接后读取）**

下列四项是设备档案的标准字段。它们均由 `BleDeviceReadDecoder` 依照已确认 Profile 的语义角色解码，业务层不直接读取 UUID 或原始字节。

| 档案字段 | GATT 语义来源 | 解码结果与更新规则 |
|---|---|---|
| `serial_number` | Device Information `0x2A25`（`serialNumber`） | 对 `deviceIdentityStrategy = serialNumber` 的 Profile，非空值是稳定硬件身份并驱动临时档案合并；对 OMAO-ONE 仅作为设备资料保存，不覆盖其 MAC 身份策略。读取失败或为空时保留空值，绝不以平台 ID 填充。 |
| `model_identity` | Device Information `0x2A24`（`modelIdentity`） | 保存设备实际报告的型号字符串；它用于资料展示、诊断和 Profile 确认证据，不替代 `profile_id`，也不单独作为硬件唯一键。 |
| `factory_date` | 自定义 `0xF201`（`factoryDate`） | 解码为协议定义的生产日期/时区结构；解析失败只记录解码失败，不写入伪造日期或影响连接。 |
| `factory_code` | 自定义 `0xF202`（`factoryCode`） | 保存 UTF-8 出厂编码；用于追溯和诊断，不单独作为跨型号唯一键，是否上报由 outbox 的最小化字段策略决定。 |

首次已确认连接后，对 Profile 声明为“记录用且可读”的上述角色做 best-effort 批量读取；后续再次连接发现值变化时更新 `device_records`。缺少某项特征、可选读取失败或解码失败不影响 Profile 已确认的连接结果。

**设备名称的来源与展示规则**

| 字段 | 来源 | 更新时机 | 用途 |
|---|---|---|---|
| `advertised_name` | `BleScanAdvertisement.name` | 每次扫描观察到同一已知设备时，非空则更新，并可在连接日志保留当次快照。 | 扫描列表、广播诊断、连接前候选匹配证据。 |
| `gap_device_name` | 已确认 Profile 后读取 GAP `0x1800 / 0x2A00`，经 `BleDeviceReadDecoder` 解码。 | 只在读取成功且非空时更新；读取失败不清空历史值，也不影响已确认连接。 | 设备主动报告的名称、设备资料和协议排障。 |
| `display_name` | 本地派生，不是独立外设事实。 | 优先 `gap_device_name`，其次最新非空 `advertised_name`，最后才回退 Profile 的 `modelName`。 | UI 展示与本地搜索；不用于身份确认或 Profile 匹配。 |

`advertised_name` 与 `gap_device_name` 即使相同也应分别保存，因为它们的可信来源和更新节奏不同。Profile 的广告阶段名称规则仍只使用扫描名称；`2A00` 是连接后的设备事实，不能反向让未连接候选通过匹配。

**MAC 与 iOS 平台标识规则**

每条 `device_connection_logs` 都必须写入非空的 `client_platform` 枚举（当前为 `android` 或 `ios`，预留 `other`）。它表示**本次 App 客户端平台**，用于排查平台差异和解释同一硬件在不同系统下的标识变化；同一 `device_record` 可以关联 Android、iOS 的多条连接记录，因此不得把这个字段提升为设备档案的固定属性。需要诊断版本差异时，可额外记录不可参与身份判断的 `app_version`、`os_version` 快照。

| 平台 / 来源 | `bluetooth_mac_address` | `platform_peer_kind` / `platform_peer_identifier` | 记录与上报规则 |
|---|---|---|---|
| Android：平台明确提供规范的蓝牙地址 | 保存规范化大写 `AA:BB:CC:DD:EE:FF`；同时记录来源为 `androidMac`。 | 可另存适配器 ID，用于诊断。 | 对 OMAO-ONE，MAC 是逻辑硬件主键；其他 Profile 是否可用 MAC 由其身份策略决定。随机地址设备仍可能改变地址。 |
| iOS：Core Bluetooth | Core Bluetooth 不暴露外设真实 MAC；但 OMAO-ONE 若在广播厂商/服务数据中携带规范 MAC，则保存该广播 MAC。 | 始终保存 `iosPeripheralUuid` 和 `CBPeripheral.identifier` 对应的 UUID（Flutter 层通常是 device/remote ID）。该 UUID 不是 MAC，也不能反推 MAC。 | OMAO-ONE 优先以广播 MAC 建档；广播无 MAC 时，以 iOS UUID 建立 `iosPeripheralUuid` 档案，并在后续观察到 MAC 时合并。其他 Profile 按自身策略决定是否使用 iOS UUID。 |
| 其他平台或无法确认来源 | 必须为 `null`。 | `unknown` + 平台返回的非空不透明 ID（若有）。 | 仅作临时本地身份；没有 SN 时不得伪造设备唯一性或上传为 MAC。 |

如果后端需要 iOS 平台 UUID 的去重令牌，应使用 `HMAC-SHA-256(iosPeripheralUuid)`，并携带算法版本与 `token_scope = iosAppInstall`；它不能命名为 MAC，也不承诺跨重装、跨手机或跨系统稳定。OMAO-ONE 广播 MAC 可用时，后端身份仍以 `identityKind = bluetoothMac` 为准；无广播 MAC 时按 `identityKind = iosPeripheralUuid` 上报，不能伪装为 `deviceSn` 或 MAC。

#### 2.5.3 与现有表、后端接口的关系和迁移

| 现有对象 | 当前问题 | 新设计中的位置 / 迁移策略 |
|---|---|---|
| `device_bindings` | 仅保存 `deviceId/deviceName/boundAt/isActive`，其中 `deviceId` 可能是 Android 地址或 iOS 不透明 UUID；无法表达型号、SN、连接次数或历史。 | 保留为 Controller 的“当前选择/业务绑定”兼容表；新增可空 `device_record_id` 外键。首次命中新设备档案后回填；旧行只能按已知来源创建候选档案，不把旧 `deviceId` 上传为序列号或 MAC。OMAO-ONE 的旧 Android MAC 可关联 MAC 档案；已知 iOS UUID 可关联 `iosPeripheralUuid` 档案。 |
| `usage_logs.device_model/device_serial` | 是一次波形使用时的冗余快照，不能反推设备档案；当前 `deviceSerial` 可能写入平台 ID。 | 暂不删除以保证历史兼容。新的使用日志优先从已确认的 `device_record_id` 取事实；新上传契约必须传 `identityKind + identityValue`。OMAO-ONE 分别使用 `bluetoothMac` 或（iOS 无广播 MAC 时）`iosPeripheralUuid`，不能把它们塞入旧 `deviceSn` 字段。 |
| `DeviceHistoryRepository.recordConnection()` | Controller 直接调用网络，失败丢失、无幂等键、无法同本地记录保持一致；旧接口只表达 `deviceSn`，不能表达 OMAO-ONE 的 MAC 身份。 | 改为由 `DeviceConnectionRecordService` 写 outbox 后消费；Repository 只负责 API 映射。后端应接受 `eventId + identityKind + identityValue` 并按三者幂等，或提供按设备摘要 upsert 接口。 |
| `DeviceHistoryRecord` / `/userDevices/me` | 当前是远端聚合历史，适合剧情“是否曾连接”判断，不是本地审计日志。 | 继续作为远端投影；本地 `device_records` 和 `device_connection_logs` 才是离线真相。远端拉取不得覆盖本地未同步 outbox。 |

迁移顺序：先在一个数据库版本中创建三张新表和 `device_bindings.device_record_id`，不删除旧列；再上线 `DeviceConnectionRecordService` 的本地写入与 outbox；确认数据稳定后迁移 Controller 读取绑定关系，最后才停用 Controller 直接调用 `recordConnection()`。每一步都需要可重复 migration、旧库升级、iOS UUID 与广播 MAC 档案合并、outbox 重试与用户隔离测试。

#### 2.5.4 事实记录、日志量与隐私规则

- 只有 `BleDeviceReadDecoder` 已注册并成功解码的角色才能更新 `device_records` 的对应资料字段；未知角色、UUID 和原始字节不得以“调试日志”名义落库。
- `serialNumber`、型号、厂商、固件/硬件版本是档案资料。电量、控制来源、剩余时间如未来需要持久化，应新增带保留周期的 telemetry 表，不能无限追加到连接日志。
- 真实 `bluetooth_mac_address` 仅在平台明确提供或从已定义的广播字段解析且格式有效时记录；iOS 的 Core Bluetooth 本身不提供 MAC，但 OMAO-ONE 广播若携带 MAC 则可记录。`platform_peer_identifier` 只保留在连接会话和平台身份中，用于本地故障排查；不得作为产品序列号或 MAC 展示。
- 连接记录按当前用户数据库隔离；登出、切换用户和清理用户数据时随用户库删除。网络上传使用最少字段，并遵循用户授权和服务端保留策略。
- 建链、事实读取、档案更新和 outbox 入队必须在同一 Drift 事务中完成；实际网络发送在事务外执行。失败采用指数退避，成功后标记 outbox 已同步，不重写已经结束的连接会话。


<br>
<br>


## 3. 协议契约、Profile 与纯转换

### 3.1 逻辑信号 `DeviceSignal`

路径：`lib/core/bluetooth/models/device_signal.dart`

`DeviceSignal` 表示一次输出 tick 的逻辑强度与可选时序，不是波形帧或 BLE 实际字节，也不包含页面、UUID 或字节位置。

```dart
DeviceSignal(
  levels: {
    DeviceSignalOutput.swing: 40,
    DeviceSignalOutput.vibration: 70,
  },
  durationMs: 200,
  delayMs: 0,
)
```

缺失输出为 `0`，`levelOf` 统一限制到 `0..100`；构造时冻结输入 Map。单电机 Profile 只读取其配置的一条逻辑输出。

### 3.2 蓝牙设备配置 `BleDeviceProfile`

路径：`lib/core/bluetooth/ble_device_profile.dart`

Profile 描述一种设备协议：如何识别、信号应写入哪个 GATT 端点，以及使用哪一个控制帧编码器。它不连接、不排队、不写 GATT。

```dart
abstract interface class BleDeviceProfile {
  BleDeviceProfileConfig get configuration;
  BleSignalFrameEncoder get signalFrameEncoder;
  String get id;
  BleSignalEndpoints get signalEndpoints;
}
```

| 实现/配置 | 用途 |
|---|---|
| `LegacyDualMotorBleDeviceProfile` | OMAO-ONE 双电机 Profile，复用旧五字节 codec。 |
| `SingleMotorBleDeviceProfile` | 单电机外壳：从配置选取唯一逻辑输入，再交给硬件 encoder。 |
| `OmaoOneBleProfileConfiguration` | OMAO-ONE 的服务、特征、必需/可选能力与识别规则。 |
| `OmaoMioBleProfileConfiguration` | OMAO-MIO 的 GATT 与型号识别配置；控制帧尚未确认。 |

同一控制帧规则的不同型号复用同一个 `BleSignalFrameEncoder`，只增加不同的 `BleDeviceProfileConfig`。只有帧格式不同，才新增编码器。

### 3.3 GATT 语义与匹配规则

业务层不应感知 GATT UUID、原始字节或平台特征对象，也不应直接进行 GATT 读写。特征必须在 `BleDeviceProfileConfig.characteristics` 中以 `BleCharacteristicRole` 为 key，集中声明 service UUID、characteristic UUID、`read` / `write` / `notify` 权限与必需性。Core BLE 的会话和连接组件通过角色查询该配置，再执行实际 I/O。

| 对象 | 用途 |
|---|---|
| `BleSignalEndpoints` | 信号服务、写特征与可选通知特征；由 `signalWrite` / `signalNotify` 角色派生。 |
| `BleDeviceMatchRule` | 完整名称、兼容前缀、厂商数据、必需/可选服务和读取期望。 |
| `BleCharacteristicReadExpectation` | 指定角色/特征读取后必须完全匹配的字节。 |

`characteristicFor(role)` 用于从语义正向定位 GATT 特征；`roleFor(serviceUuid, characteristicUuid)` 用于将收到的特征反查为语义角色。Core BLE 的底层定位仍必须使用 **service UUID + characteristic UUID**，不能只用 characteristic UUID；上述 UUID 只封装在 Profile 配置和 I/O 层，不暴露给业务层。

OMAO-ONE 配置唯一来源为 `OmaoOneBleProfileConfiguration.profile`。OMAO-MIO 以 `2A24 = SL261CLWWST` 校验型号，`F222` 为震动类型，`F320` 为控制端点；帧格式确认前不注册为可发送 Profile。

### 3.4 电机信号编码组件 `BleDeviceOutputEncoder`

路径：`lib/core/bluetooth/ble_device_output_encoder.dart`

`BleDeviceOutputEncoder` 是已实现的纯转换组件。它持有一个已选定的 `BleDeviceProfile`，只将设备协议无关的 `DeviceSignal` 转换为 `signalWrite` 控制端点可消费的输出对象；不连接设备、不排队、不写 GATT，也不处理其他特征的读写。

```text
DeviceSignal
  → BleDeviceOutputEncoder.encode(profile)
  → BleDeviceOutput(profileId + signalEndpoints + payload)
  → BleConnectionManager / BleGattSession.write(...)
```

`BleSignalSender.forProfile(...)` 在当前生产信号路径中创建并使用该组件。Encoder 只能从 Profile 取得控制端点与帧编码规则，不能自行硬编码 UUID；Manager 在真正写入前仍校验当前会话/活动 Profile 与输出端点是否匹配。

待机时间、控制来源等未来若需要写入，应按各自的语义另建命令编码器或命令对象；不能把它们塞入电机信号 Encoder。

### 3.5 控制帧编码器 `BleSignalFrameEncoder`

`BleSignalFrameEncoder` 是 Profile 持有的纯协议组件，统一定义 `DeviceSignal → payload`。它与 `BleDeviceOutputEncoder` 的分工不同：前者理解某一种设备控制帧，后者负责把 Profile、控制端点和该帧组合成 `BleDeviceOutput`。

```dart
abstract interface class BleSignalFrameEncoder {
  Uint8List encode(DeviceSignal signal);
}
```

当前组合关系如下：

```text
ConfiguredBleDeviceProfile
  ├─ BleDeviceProfileConfig
  │    └─ 型号识别、GATT 端点、权限与必需性
  └─ BleSignalFrameEncoder
       └─ DeviceSignal → 该协议的 payload
```

| 编码器实现 | 规则 |
|---|---|
| `LegacyDualMotorSignalFrameEncoder` | 适配旧 `BleDeviceProtocol.encodeSignal(...)`；必须保持 OMAO-ONE 输出逐字节不变。 |
| `SingleMotorSignalFrameEncoder` | 选取配置指定的一路逻辑信号，并按单电机协议生成 payload。 |
| 其他双电机 Encoder | 仅在控制帧规则不同于已有双电机协议时新增。 |

同一帧格式、但型号 UUID 或身份校验不同的设备，不需要新建 Encoder：复用已有 `BleSignalFrameEncoder`，并提供不同的 `BleDeviceProfileConfig` 即可。`LegacyDualMotorBleDeviceProfile` 组合 `LegacyDualMotorSignalFrameEncoder`，后者适配旧 `BleDeviceProtocol`；`SingleMotorBleDeviceProfile` 组合 `SingleMotorSignalFrameEncoder`。两者均通过同一接口被 `BleDeviceOutputEncoder` 调用。

### 3.6 特征值读取解码组件 `BleDeviceReadDecoder`

`BleDeviceReadDecoder` 是按需的纯转换组件。它应持有已确认的 `BleDeviceProfile`，仅为 UI、日志或业务确实需要消费的读取/通知角色注册解码规则；输入为语义角色和原始字节，输出为型号无关的 `BleDeviceEvent` / `DeviceTelemetry`，而非将 UUID 或裸字节交给 UI。

```text
BleGattSession.read / subscribe
  → roleFor(serviceUuid, characteristicUuid)
  → BleDeviceReadDecoder.decode(role, rawBytes)
  → BleDeviceEvent / DeviceTelemetry
  → UI 状态、日志或业务订阅
```

例如，产品需要展示电量时才注册 `batteryLevel` 解码；需要记录控制来源变更时才注册 `controlSource` 解码。未注册的角色返回“未处理”，不应视为协议错误或强行转码。已注册角色出现长度不符或值域非法时，才产生可记录的解码失败结果。它不订阅特征、不更新 UI、不写数据库，也不决定日志策略。

### 3.7 型号解析器 `BleDeviceProfileResolver`

Resolver 是纯组件：不扫描、不连接、不读写。

| 阶段 | 输入 | 结果 |
|---|---|---|
| 广播候选 | 名称、厂商数据及可靠的广播证据 | `matchAdvertisement` 返回一个或多个候选；缺少广播 Service UUID 不能提前排除。 |
| GATT 结构校验 | `BleGattFacts` | 校验必需服务、特征及访问属性；可选服务只形成分支。 |
| 身份确认 | 已读取的期望特征值 | `confirmUnique` 只接受唯一完全匹配的 Profile。 |

旧 `resolve(...)` 为兼容入口，重叠候选按配置顺序选择；新 `BleDeviceSession` 必须使用 `confirmUnique(...)`，歧义即失败。


## 4. 平台 BLE I/O 基础设施

### 4.1 平台适配器 `BlePlatformAdapter`

`BlePlatformAdapter` 是 `flutter_blue_plus` 的窄适配边界，提供适配器状态、扫描、设备、连接和服务发现。Core 上层不能直接调用插件静态 API。

### 4.2 扫描服务 `BleScanner`

`BleScanner` 只管理系统扫描和不可变广播事实，不识别型号、不连接、不读 GATT。

```dart
abstract interface class BleScanner {
  Stream<BleScanAdvertisement> scan(BleScanRequest request);
  Future<void> stop();
  bool get isScanning;
}
```

`BleScanRequest` 只表达 timeout 等平台选项；`BleScanAdvertisement` 包含 deviceId、名称、RSSI、厂商数据、服务 UUID 与 service data。同一适配器默认仅允许一项活动扫描；多页面共享扫描必须在上层多播，不能重复调用平台扫描。

### 4.3 GATT 会话服务 `BleGattSession`

`BleGattSession` 是一台已连接设备、一次连接期间的 I/O 服务：`discover()` 产生 `BleGattFacts`，并提供按 `BleGattCharacteristicRef` 精确定位的 `read` / `write` / `subscribe` / `close`。

它不保存 Profile、不解释业务错误、不决定连接意图或重连。`close()` 与底层断线都会使会话失效并释放通知资源。


## 5. 设备发现与连接会话

### 5.1 ble设备发现服务 `BleDeviceDiscoveryService`

DiscoveryService 是 Manager 的内部发现依赖：它订阅 Scanner 原始广播，调用 Resolver 的广告规则筛选候选，按 `deviceId` 合并重复广播并输出 `Stream<List<BleDiscoveredDevice>>`。Feature 不直接创建或订阅该 Service。

扫描阶段只产生候选，不确认型号：广播缺少 Service UUID 时仍可按名称保留；多个 Profile 命中时保留全部候选；连接后再校验 GATT。`BleDiscoveredDevice` 必须携带展示用 `BleDevice`、完整广告事实和候选 Profile 进入 Manager 的连接入口，不能只传 `deviceId`。Manager 将其投影为仅含展示数据的 `BleDeviceCandidate` 后才返回给 Feature，并保留 `deviceId → BleDiscoveredDevice` 映射以完成后续连接。

```dart
class BleDeviceDiscoveryService {
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request);
  Future<void> stop();
}
```

| 方法 | 输入 | 返回 | 调用方 |
|---|---|---|---|
| `discover` | `BleScanRequest`：扫描超时、平台扫描选项 | `Stream<List<BleDiscoveredDevice>>`：每次广播合并后的 Core 内部发现记录快照 | 仅 `BleConnectionManager`；它缓存完整记录，并向 Feature 投影为 `Stream<List<BleDeviceCandidate>>`。 |
| `stop` | 无 | `Future<void>` | Manager 在开始连接、用户取消发现、登出或释放资源时调用。 |

`BleDiscoveredDevice` 的内容为：

```text
BleDiscoveredDevice
  ├─ device: BleDevice                    // 展示及后续连接所需的 ID、名称、RSSI
  ├─ advertisement: BleScanAdvertisement  // 原始广播事实，仅 Core BLE 使用
  ├─ candidateProfiles                    // 暂定 Profile 列表，仅 Core BLE 使用
  └─ candidate: BleDeviceCandidate        // 不含 GATT/Profile 细节的 Feature 投影
```

<br>
<br>

### 5.2 ble设备会话 `BleDeviceSession`

`BleDeviceSession` 是一台物理设备、一次连接期间的**确认事务**。它不负责扫描、业务选择、后端记录、重连策略或信号仲裁；它持有一次连接所需的 `BleDiscoveredDevice`、平台设备、`BleGattSession` 和 `BleDeviceProfileResolver`，将“广播候选”确认成唯一且可写的 Profile。

**输入、输出与依赖**

| 项目 | 当前内容 | 说明 |
|---|---|---|
| 构造输入 | `BleDiscoveredDevice`、`BlePlatformDevice`、`BleDeviceProfileResolver` | 发现记录提供候选 Profile 和设备 ID；Session 不接收裸 `deviceId` 后再猜测型号。 |
| GATT I/O | `BleGattSession` | Session 创建它执行连接后的 `discover` 与身份特征 `read`；Session 本身不直接按 UUID 操作插件对象。 |
| 成功返回 | `Future<BleDeviceProfile>` | `connect()` 成功时返回唯一确认的 Profile，同时保留 ready 的 GATT Session。 |
| 生命周期输出 | `Stream<BleDeviceSessionSnapshot>` | 发布 `idle / connecting / ready / failed / closed`，ready 快照携带 `confirmedProfile`。 |
| 失败输出（当前） | `failureReason` + `Future` 异常 | 快照按 GATT 结构、身份、链路和操作失败细分原因；`connect()` 保持异常契约，供 Manager 映射为结构化连接结果。 |

**实际调用流程**

```text
BleConnectionManager.connectDiscoveredDevice(discoveredDevice)
  │ 创建 BleDeviceSession(discoveredDevice, platformDevice, resolver)
  ▼
BleDeviceSession.connect()
  ├─ 状态：idle → connecting
  ├─ BlePlatformDevice.connect(autoConnect: false, timeout: 15s)
  ├─ 监听底层连接状态；ready 后意外断链时触发失败清理
  ├─ 创建 BleGattSession
  ├─ BleGattSession.discover() → BleGattFacts
  ├─ 对每个 candidateProfile 调用
  │    BleDeviceProfileResolver.validateGattStructure(profile, facts)
  │    └─ 校验 required service、required characteristic 及 read/write/notify 权限
  ├─ 仅对结构兼容的候选，按其 matchRule.readExpectations
  │    调用 BleGattSession.read(serviceUuid + characteristicUuid)
  ├─ BleDeviceProfileResolver.confirmUnique(...)
  │    └─ 同时校验读取值，并且只接受唯一命中的 Profile
  └─ confirmedProfile → 状态：ready → 返回 BleDeviceProfile
```

广告名称、厂商数据等只用于 5.1 的候选筛选；Session 不会因广播中缺少完整 Service UUID 而拒绝设备。实际 GATT 结构和身份特征值才是连接确认的依据。

**失败与资源清理**

任一步骤失败都不允许产生可写会话：Session 清空 `confirmedProfile`，关闭 `BleGattSession` 及其通知订阅；若物理链路仍连接则主动 `disconnect()`，随后发布 `failed` 快照。主动 `close()` 则发布 `closed`。底层 ready 链路意外断开时发布 `failed(linkLost)`；Session 自身绝不自动重连。

当前失败归类如下：

| 场景 | 当前 Session 结果 |
|---|---|
| 必需服务/特征/权限缺失 | 分别以 `failed(missingRequiredService / missingRequiredCharacteristic / missingRequiredAccess)` 清理。 |
| 身份特征读取失败或读取值不匹配 | 分别以 `failed(identityReadFailed / identityMismatch)` 清理。 |
| 多个 Profile 同时确认 | 以 `failed(ambiguousProfile)` 清理，绝不按候选顺序任选一个。 |
| 物理建链失败、服务发现失败或其他 GATT 操作异常 | 分别以 `failed(linkFailed / gattDiscoveryFailed / operationFailed)` 清理。 |
| ready 后物理链路意外断开 | 清理后 `failed(linkLost)`。 |
| 调用 `close()` | 清理后 `closed`，不视为失败。 |

`BleConnectionManager.connectCandidate(...)` 已将上述 Session 原因映射为 Feature 可消费的 `BleConnectionResult`；旧 `connectDiscoveredDevice(...)` 为保持兼容仍重新抛出异常。后续新增校验事实时，应先扩展 Session 原因，再补充 Manager 映射；Manager 不应重复进行 UUID 或特征值判断。

<br>
<br>


## 6. 连接管理与多设备

### 6.1 `BleConnectionManager`

Manager 是连接生命周期协调器，不是 Scanner、Resolver 或工具类。它管理连接意图、活动会话、状态流、断开/重连策略和输出路由。

| 输入/输出 | 责任 |
|---|---|
| `BleDiscoveredDevice` | 新路径 `connectDiscoveredDevice(...)` 的连接输入。 |
| 生命周期事件 | 根据用户意图决定是否可重试；不能因任意断链无条件重连。 |
| `BleDeviceOutput` | `writeOutput(...)` 校验 Profile ID 与端点，再写入 ready Session 或兼容旧连接。 |
| 状态/设备信息流 | 面向 UI 的状态投影；UI 不依赖平台设备对象。 |

新路径：`DiscoveryService → Manager → DeviceSession → confirmedProfile → writeOutput → GattSession.write`。

**结构化建链结果（已实现；Profile 会话重连策略待接入）**

`BleConnectionState` 是长期状态流，只回答“当前连接处于什么阶段”；它不能可靠表达某一次点击连接为何失败。`connectCandidate(...)` 应为每次明确的连接意图返回一个独立、一次性的 `BleConnectionResult`。业务层据此更新 UI、决定是否保留候选和是否写入设备记录；不得依赖异常文本或自行读取 Session/GATT 状态。

`BleConnectionSucceeded` 不暴露 `BleDeviceProfile`、GATT UUID、原始特征值或 `BleGattSession`。这些仍由 Manager 持有并供输出路径使用；Feature 只需要知道哪台候选设备已连接，以及本次会话标识。设备型号、序列号、固件等中立设备事实应由后续的设备记录事件单独输出，不能借由连接结果泄漏或要求 Controller 解释协议。

`BleConnectionFailed` 只暴露可用于交互和重试策略的稳定原因；“缺少 `Fxxx` 特征”等诊断细节仅记录在 Core 日志或 Session 的内部诊断中，避免 Feature 对某一 Profile 的 UUID 形成依赖。

| Manager 失败原因 | 来源 / 触发条件 | Feature 可执行动作 |
|---|---|---|
| `candidateUnavailable` | 候选已不在当前发现缓存中，或其发现轮次已失效 | 保留/重新开始扫描，不能尝试用裸 deviceId 连接。 |
| `cancelled` | 用户取消、登出、被新的连接请求取代，或 Manager 撤销本次请求 | 清理本次 loading；不显示“设备不兼容”。 |
| `linkFailed` | 连接未建立，或确认完成前物理链路丢失 | 可按用户意图允许重试。 |
| `gattDiscoveryFailed` | 服务发现本身失败、超时或无法取得 GATT 事实 | 提示靠近设备后重试；不得当作型号不兼容。 |
| `incompatibleDevice` | Session 已确认缺少必需 service / characteristic / access | 提示设备不受支持；不保存绑定、不开放输出。 |
| `identityVerificationFailed` | 身份特征读取失败，或读取值与 Profile 期望不匹配 | 提示无法验证设备；不把它降级为可写未知型号。 |
| `ambiguousProfile` | 多个候选经过 GATT 和读取值校验后仍同时成立 | 视为协议配置问题，拒绝连接并保留诊断日志。 |
| `operationFailed` | 其他可预期平台/GATT 操作失败 | 显示通用连接失败，可重试。 |

**Session 到 Manager 的映射**

Manager 不得重新检查 UUID 或特征值。`BleDeviceSession` 已将确认失败归类为细粒度原因；Manager 只做以下映射：

```text
Session：missingRequiredService / missingRequiredCharacteristic / missingRequiredAccess
  → Manager：incompatibleDevice

Session：identityReadFailed / identityMismatch
  → Manager：identityVerificationFailed

Session：ambiguousProfile
  → Manager：ambiguousProfile

Session：linkLost / connectFailed
  → Manager：linkFailed

Session：gattDiscoveryFailed
  → Manager：gattDiscoveryFailed

Session：cancelled
  → Manager：cancelled

Session：其他 operationFailed
  → Manager：operationFailed
```

Manager 自身产生的“候选不在当前缓存”“新请求替换旧请求”等失败不经过 Session，分别映射为 `candidateUnavailable` 与 `cancelled`。

**调用和状态规则**

1. `connectCandidate(candidate, request)` 先按 `candidate.device.id` 取回本轮缓存的 `BleDiscoveredDevice`；找不到时返回 `BleConnectionFailed(candidateUnavailable)`，不建立平台连接。
2. 找到候选后，Manager 停止发现、接收本次 `BleConnectionRequest`、进入 `connecting`，然后调用 Session；不允许扫描与建链并行争用同一适配器。
3. Session 成功时，Manager 保存 Profile/GATT 输出路径、递增 `sessionId`、发布 `ready`，并返回 `BleConnectionSucceeded`。
4. Session 失败时，它必须已完成 GATT 与物理链路清理；Manager 清空活动 Session/Profile/可写端点、发布 `disconnected`，并返回对应的 `BleConnectionFailed`，不再向 Feature 抛出预期的连接异常。
5. 代码错误、违反 Manager API 不变量等非运行期故障仍可抛出，由开发期监控处理；不能把它们伪装为“设备不兼容”。
6. 连接结果仅描述这一次建链，不能被后续掉线改写。当前 Profile 会话掉线仍通过 `connectionStateStream` 通知；按本次 request 执行自动重连尚待接入。

<br>
<br>

#### 6.1.1 GATT 串行队列 `GattCommandQueue`

`GattCommandQueue` 不对 Feature 或其他 BLE 组件开放；它由 `BleConnectionManager` 持有，作为同一活动连接的内部 I/O 串行器。Manager、其 `BleDeviceSession` 和输出路径只通过该队列执行发现、读、写与订阅。

普通周期信号在队列繁忙时可丢弃；零强度安全停止可提高优先级排队。断开、会话替换或 Manager 销毁时取消尚未执行的命令，但不强行中断已经开始的底层操作。

### 6.2 多设备 `BleConnectionRegistry`

当前 Manager 可作为单活动 Session 实现。未来不应增加 `deviceA/deviceB` 字段，而应按 deviceId 或序列号管理多个独立 Session：

```text
Registry
  ├─ device A → Session A → Profile A → Sender A
  └─ device B → Session B → Profile B → Sender B
```

每台设备独立拥有 Profile、GATT 队列、订阅、失败清理和重连策略；初期可串行连接，是否并发只改变 Registry 调度。

<br>
<br>


## 7. 信号输出控制

### 7.1 仲裁器 `BleSignalArbitrator`

`BleSignalArbitrator` 是单个已确认 `BleDeviceSession` 的输出所有权执行器。它不理解控制器、共振、剧情等产品含义，不选择设备协议，也不负责扫描、连接或重连；它只验证谁有权向该 Session 提交 `DeviceSignal`，并保证切换和失效时的安全停止。

| 对象 | 归属 | 含义 |
|---|---|---|
| `BleOutputOwner` | application 创建 | 不透明的所有者标识，仅用于相等性和日志；例如业务协调器可用它代表当前预设控制，但 Core 不知道其业务名称。 |
| `BleOutputLease` | 仲裁器签发 | 某个 owner 在指定 `sessionId + generation` 内提交输出的能力。连接更换、断连、会话结束或所有权切换后立即失效。 |
| `BleSignalArbitrator` | BLE Core | 校验 lease、维护独占、建立安全停止屏障，并将获准信号交给 Sender。 |
| `BleSignalSender` | BLE Core | 按该 Session 已确认的 Profile 编码、限频、串行写入；不判断信号来源。 |

**调用接口与返回**

`BleConnectionManager` 仅在 `BleDeviceSession` 已确认 Profile 并进入 `ready` 后创建仲裁器；业务侧只通过 `SignalControlCoordinator` 使用它，生产者不直接持有仲裁器实例。

| 方法 | 调用方 / 时机 | 返回 | 语义 |
|---|---|---|---|
| `acquire(owner, exclusive)` | `SignalControlCoordinator` 在用户切换到预设、共振或剧情控制前调用。 | `Future<BleOutputAcquireResult>`：`granted(lease)`、`rejected(reason)`。 | 调用开始时同步撤销旧 lease，随后完成全零安全停止屏障。停止成功才返回 `granted`；Session 未 ready、已失效、停止写入失败或被新连接替换时返回 `rejected`，业务不得开始新输出。 |
| `submit(lease, signal)` | 已取得 lease 的生产者在强度或时序变化时调用。 | `BleOutputSubmitResult`：`accepted`、`buffered`、`rejected(reason)`。 | `accepted` 表示当前信号已交给 Sender；`buffered` 表示 Sender 正在等待其固定发送周期或在途写入完成，只保留最新值；两者都**不表示** BLE 已实际写入。安全停止屏障未成功前不会向业务暴露 lease。无效/过期 lease、非独占来源、非 ready Session 等返回 `rejected`。 |
| `release(lease)` | 协调器在用户关闭输出、离开一种普通模式或结束剧情时调用。 | `Future<BleOutputReleaseResult>`：`released`、`alreadyInvalid`、`safetyStopFailed`。 | 先让 lease 立即失效，再为仍活动的输出写入全零安全停止。`alreadyInvalid` 是幂等成功；`safetyStopFailed` 必须触发协调器停止该控制路径，并由 Manager 处理链路降级。 |
| `invalidateSession(reason)` | `BleConnectionManager` 在断连、降级、Session 替换、账户控制会话结束时调用。 | `Future<void>`，只等待本地清理与可执行的停止收尾；不得因为外设无响应无限等待。 | 调用的同步部分立即废弃全部 lease、拒绝后续 `submit` 并停止 Sender。链接已消失时允许无法写入全零，但绝不能保留旧信号以待重连。 |
| `events` | `DeviceSignalControlRegistry`/Coordinator、诊断/日志模块订阅。 | `Stream<BleOutputArbitrationEvent>`。 | 发布 `leaseGranted`、`leaseRevoked`、`leaseReleased`、`sessionInvalidated`、`safetyStopFailed` 等事实；撤销事件必须携带被撤销的 lease 和机器可读原因。Registry/Coordinator 将其翻译为业务状态；事件不能作为授权本身。 |

`BleOutputAcquireResult`、`BleOutputSubmitResult` 与 `BleOutputReleaseResult` 都是 sealed 结果对象，包含机器可读 `reason`（例如 `sessionNotReady`、`leaseInvalid`、`exclusiveConflict`、`safetyStopFailed`）以及用于诊断的 `sessionId/generation`。预期运行期失败通过结果返回，不以异常作为普通控制流；编程错误和违反不变量仍可抛出。

业务调用顺序是：先 `await acquire`，仅在取得 `granted(lease)` 后向生产者暴露 lease；生产者持续 `submit`；关闭或切换时 `await release`。业务不能缓存上一个 Session 的 lease，也不能把 `accepted` 误解为设备已经完成写入。设备实际写入结果仍由 Sender/Manager 的连接状态和诊断事件反映。

`exclusive` 是通用排他能力，而不是 Story 专用概念。剧情、校准、固件升级前的安全控制等都可使用独占 lease。当前预设与共振已经通过 lease 提交；为避免在 StoryBridgeService 完成 lease 回调注入前中断既有剧情输出，Core 暂保留 `SignalSource`、`beginExclusiveControl(...)` 等兼容 API。兼容 API 在 lease 生效时只允许与当前 lease owner 相同的 Story 来源提交，不能抢占其他 owner；待剧情迁移完成后删除。

**安全停止屏障**

“先停止、后切换”不能只靠向 Sender 写入零 latest value：若零信号在定时发送前被新信号覆盖，设备实际不会收到停止包。仲裁器的 handoff 必须使用同一 GATT 串行队列建立有序屏障：

```text
旧 lease 持有输出
  │
  ├─ 撤销旧 lease，拒绝其后续 submit
  ├─ GATT 串行队列写入全零 safety-stop
  ├─ safety-stop 成功：激活新 lease，允许其 submit
  └─ safety-stop 失败或超时：新 lease 不可用；通知 Manager 降级/断开
```

安全停止屏障未完成前，新 lease 不向业务暴露，因此业务无法提前提交新输出。已在途的非零写入通过同一 GATT 队列完成后，必须紧接安全停止；连接已消失时无法补写零包，此时只废弃 lease，且不得在重连后重放旧信号。

**Session、Profile 与多设备**

仲裁域以 `BleDeviceSession` 为边界，而不是应用全局单例：每个已确认且 `ready` 的 Session 创建一套 `BleSignalArbitrator + BleSignalSender`。Sender 从该 Session 的 `confirmedProfile` 创建 `BleDeviceOutputEncoder`，从而使用正确的帧编码和 GATT 端点。
1. 修正现有仲裁器：断连/降级时清空授权与独占状态；结束独占时不保留旧 owner；将模式 handoff 拆为同步步骤与异步后续工作。
2. 为 Sender/Manager 实现并测试安全停止屏障，确保零包实际先写出，而不只是被 latest signal 覆盖。
3. 引入 `BleOutputOwner`、`BleOutputLease` 与 Session 级仲裁器；业务协调器可暂时把现有 `BleSignal` 适配为 `DeviceSignal`。
4. Sender 改为由已确认 Session 的 Profile 构造，迁移 OMAO-ONE 到 `BleDeviceSession`，删除固定 `LegacyDualMotorBleDeviceProfile` 的全局 provider。
5. 移除 `SignalSource` 和 Story 专用仲裁 API，让各生产者只通过业务协调器取得的 lease 输出。

<br>
<br>

### 7.2 UI 信号入口 `SignalModeNotifier`

> **实现状态：部分完成。** `SignalArbitrationPolicy`、`SignalControlCoordinator`、单设备 `DeviceSignalControlRegistry` 与 `SignalModeNotifier` 的模式切换/失权状态委托已经实现；预设播放器与共振同步已通过 lease 提交。Registry 在连接 ready 后以真实 `platformDeviceId + connectionSessionId` 注册当前控制域；尚未接入持久硬件档案的 `logicalDeviceId` 与并行多设备连接管理。`StoryBridgeService` 的 lease 回调注入也尚待迁移，目前只保留受当前 story lease 限制的兼容提交路径。

`SignalModeNotifier` 是当前单设备 UI 对信号控制的稳定入口。它向 UI、音频播放状态和 Story Bridge 暴露 `off / preset / resonance / story`、`requestedMode` 及修改强度、切换模式、进入/退出剧情等动作；它把意图交给 Registry，并订阅该 target 的 `DeviceControlState`。调用方不访问 Coordinator、Policy、Arbitrator、Sender 或 GATT。

调用关系：

```text
UI / 音频播放状态 / Story Bridge
             │
             ▼
      SignalModeNotifier（对外入口）
             │ SignalControlIntent
             ▼
    DeviceSignalControlRegistry（按 target 状态/路由）
             │
             ▼
    SignalControlCoordinator（单设备）
      ├─ SignalArbitrationPolicy.decide(...)
      ├─ 停止/启动 WaveformPlayer、SignalSync、Story forwarding
      └─ BleSignalArbitrator.acquire/release(...)
             │ BleOutputLease
             ▼
各生产者仅以 lease 提交 DeviceSignal
```

`SignalModeNotifier` 保留现有 UI 可调用入口：`setPresetSwingIntensity`、`setPresetVibrationIntensity`、`setResonanceSwingIntensity`、`setResonanceVibrationIntensity`、`setMode`、`enterStoryControl` 与 `exitStoryControl`。这些方法构造业务意图并委托当前 target 的 Registry；因此 UI 不需要理解 lease、Profile 或 GATT。

普通模式切换采用两阶段：Coordinator 在第一个 `await` 前同步停止旧生产者、清理业务状态并撤回生产者绑定；Notifier 随后立刻更新 UI 的模式上下文。Coordinator 异步等待仲裁器写完安全停止包，只有取得新 lease 后才重新绑定目标生产者。因此 UI 不会因为 BLE 写入等待而卡住，且等待期间任何定时器都不能输出。剧情进入等待 lease 成功后才进入独占 UI 状态；退出剧情仍同步恢复 UI 上下文，但不会恢复旧强度。

#### 7.2.1 多设备信号控制路由 `DeviceSignalControlRegistry`

`DeviceSignalControlRegistry` 是业务/application 层的独立路由组件，不属于 BLE Core，也不替代 `BleConnectionManager`。当产品需要同时控制多个已确认设备时，业务模块以目标逻辑设备或当前 `BleDeviceSession` 标识向它提交控制意图；Registry 将请求路由到该设备专属的 Coordinator。

```text
业务模块（指定 targetDevice）
  → DeviceSignalControlRegistry
    ├─ Device A / Session A → SignalControlCoordinator A → Arbitrator A
    └─ Device B / Session B → SignalControlCoordinator B → Arbitrator B
```

它负责：

- 以 `platformDeviceId + connectionSessionId` 作为当前连接控制域，查找或创建该设备的 `SignalControlCoordinator`。`platformDeviceId` 在单次连接内用于区分外设，`connectionSessionId` 用于拒绝断开重连后的旧 lease、旧事件和迟到回调。
- 后续设备档案完成后，可额外关联稳定 `logicalDeviceId`，用于跨重连归并设备记录与恢复 UI 上下文；它不是当前连接期仲裁、状态刷新或写入安全的前提。
- 仅将意图路由给目标设备；设备 A 的模式切换、关闭或剧情独占不得停止设备 B 的生产者或废弃其 lease。
- 订阅连接 Session 的 ready / replacement / invalidation 生命周期：Session 替换时丢弃旧 Coordinator；断开、登出或移除设备时终止并释放对应控制域。
- 向业务返回目标设备对应的 `SignalControlResult`，并提供按设备读取/订阅的 `DeviceControlState`；不返回 GATT、Profile UUID、lease 或平台设备对象。
- 订阅该设备仲裁器的结构化撤销事件：仅当事件中的 lease 与该设备当前控制上下文一致时，停止生产者、解绑 lease，并将 `effectiveMode` 更新为 `off`。设备 A 的撤销事件绝不能影响设备 B。

它不决定预设/共振/剧情规则，不申请 BLE lease，不编码信号，也不扫描、连接或重连；这些分别仍由 Coordinator、Arbitrator/Sender 与 Manager 负责。

建议接口如下：

```dart
abstract interface class DeviceSignalControlRegistry {
  Future<SignalControlResult> handle(
    DeviceSignalControlTarget target,
    SignalControlIntent intent,
  );

  DeviceControlState? stateOf(DeviceSignalControlTarget target);
  Stream<DeviceControlState> watch(DeviceSignalControlTarget target);
  Future<void> invalidateSession(int connectionSessionId);
  Future<void> removeTarget(DeviceSignalControlTarget target);
}
```

单设备阶段 Registry 在 `BleConnectionManager` 进入 ready 后登记当前 `platformDeviceId + connectionSessionId`，因此不会改变既有页面交互；`SignalModeNotifier` 只是当前连接目标的 UI 门面。引入多设备连接注册表后，页面显式传入目标设备，Registry 再路由至各自 Coordinator；Notifier 不再隐式代表全局唯一设备。

#### 7.2.2 模式切换协调器 `SignalControlCoordinator`

`SignalControlCoordinator` 是单台设备的业务编排组件，不作为 UI、Story 或播放器的接入点。Registry/Notifier 将当前 `SignalControlState` 和意图传给它；Coordinator 调用 Policy、停止旧生产者、清理强度、撤回/绑定 lease，并将结构化结果交回 Registry。

它不编码 Profile 帧、不读写 UUID、不自行决定扫描、连接或重连。

Coordinator 的内部接口：

```dart
Future<SignalControlResult> handle({
  required SignalControlState state,
  required SignalControlIntent intent,
});
Future<SignalControlResult> terminateForSession();
```

`SignalControlResult` 至少包含 `applied`、`rejected(reason)`、`connectionUnavailable`、`safetyStopFailed`。只有 Coordinator 成功取得 `BleOutputLease` 后，才把 lease 交给 `WaveformPlayerService`、`SignalSyncService` 或 `StoryBridgeService`；切换/退出时先从生产者撤回 lease，再调用仲裁器的 handoff/stop API 建立安全停止屏障。Coordinator 还必须提供 `revokeOutput()`：Registry 接到当前 lease 的撤销事件后调用它，确保断连或旁路抢占也能停止本地任务；撤销原因仍由 Registry 保存到 `DeviceControlState`。当前 StoryBridgeService 仍处于受限兼容提交阶段，尚未接收该回调。

##### 7.2.2.1 仲裁规则 `SignalArbitrationPolicy`

`SignalArbitrationPolicy` 只隶属于 Coordinator：它不持有 Riverpod、BLE、播放器、数据库、定时器或网络，也不提供 Feature 接入入口。Coordinator 将当前状态、意图与设备能力传给它，消费其纯计算结果 `ArbitrationDecision`。

规则组件保持纯函数形式：

```dart
ArbitrationDecision decide(
  SignalControlState current,
  SignalControlIntent intent,
  DeviceOutputCapability capability,
);
```

`ArbitrationDecision` 包含：是否接受、目标模式、是否独占、需停止的生产者、需清零的业务强度、是否申请新 lease、以及拒绝原因。预设、共振、剧情、关闭等是业务意图，而不是 BLE Core 的枚举。

设备差异优先通过 `DeviceOutputCapability` 声明，例如可用逻辑通道、是否支持定时控制、是否允许剧情控制、强度范围或组合限制。默认策略复用全部产品规则；只有确有型号专属的产品行为时，才由 application 层的 policy resolver 追加或替换规则，不能把型号判断放入 `BleSignalArbitrator`。

**业务规则**

- 初始状态、用户主动关闭输出、账户控制会话未开启、设备未确认可用时，当前模式为关闭。关闭状态下不允许任何普通控制信号驱动设备。
- 用户选择常用波形，或在常用波形控制面修改任一非零强度时，系统进入预设控制。共振同步必须停止，共振强度清零；常用波形保留用户选中的波形和新的强度。
- 用户选择共振，或在共振控制面修改任一非零强度时，系统进入共振控制。常用波形播放必须停止，常用波形强度清零；共振保持用户刚设置的强度，并只在音频播放时产生同步输出。
- 用户把两个当前模式强度都调为零时，设备立即停止输出，但模式选择可以保留为当前 UI 上下文；后续用户再次设置非零强度时，仍由该模式重新申请控制权。
- 用户在预设、共振和关闭之间切换时，先撤销旧控制，再启用新控制；上一模式的非零强度绝不能自动带入下一模式。
- 用户进入剧情时，剧情控制独占设备。系统立即停止预设和共振、清零两者强度；在剧情结束前，其他页面、播放器定时器或后台任务产生的信号均不得改变设备状态。
- 用户退出剧情时，只恢复进入剧情前的模式选择作为 UI 上下文，不恢复剧情前的非零强度；用户必须再次操作强度或由剧情内新的有效信号触发输出。
- 蓝牙断开、连接降级、设备 Session 被替换或账户控制会话结束时，当前控制立即失效，所有强度归零。恢复连接后保持关闭，不能根据旧模式、旧强度或旧定时器自动恢复输出。
- 设备能力不支持某个逻辑通道、时序控制或剧情控制时，策略必须在写入前拒绝相应意图，并给出可展示的拒绝原因；不得通过把不支持的通道强制置零来伪装为已成功执行。
- 当两个意图在同一时刻到达时，以已经进入的剧情独占为最高排他状态；除此以外，后到的明确用户意图替换当前普通控制意图。音频播放/暂停等自动事件只能影响已经处于共振模式的同步任务，不能自行取得控制权。

### 7.3 信号发送器 `BleSignalSender`

Sender 是已确认设备会话上的输出调度服务：保留一条最新待发送信号、固定周期节流、避免重叠写入，并在断连、会话结束与安全停止时收敛输出。`BleSignalTransport` / `BleDeviceOutputTransport` 是它依赖的写入契约，不是与 Sender 并列、可由 Feature 接入的组件；当前由 `BleConnectionManager` 实现。

```text
Feature → Arbitrator → Sender → DeviceSignal → OutputEncoder
                                  → BleDeviceOutput → Manager / GATT Session
```

| 边界 | 含义 |
|---|---|
| `DeviceSignal` | 新的逻辑输入，不含型号、UUID、字节规则。 |
| `BleSignal` | 兼容输入；Sender 在边界转为 `DeviceSignal`。 |
| `BleDeviceOutput` | Profile ID、端点和 payload。 |
| Session-aware transport | 在最终写入前验证账户 session generation，阻止迟到普通包。 |

普通输出仅在可写链路上发送；周期内只保留最新值；零强度停止优先尝试一次，成功后停止定时器；断线不补发、不隐式重连。Sender 不负责扫描、连接、型号确认、重连或来源优先级。

<br>
<br>

## 8. 旧 OMAO-ONE 兼容与当前接线状态

### 8.1 兼容基线

`BleDeviceProtocol` 保留五字节帧 `[swing, vibration, durationHi, durationLo, delay]`。`LegacyDualMotorBleDeviceProfile` 对相同普通值、边界、时序、缺失通道和越界输入，必须与其逐字节相同。

### 8.2 当前生产接线

- `bleSignalArbitrator` 已构造 `BleSignalSender.forProfile(...)`，用 `LegacyDualMotorBleDeviceProfile` 生成 `BleDeviceOutput`。
- 控制器、共鸣、Story 仍提交 `BleSignal`；Sender 在边界转换为 `DeviceSignal`，业务层不知晓 Profile、UUID 或帧格式。
- `BleConnectionManager.writeOutput(...)` 已是生产发送出口。新 Session 只写确认端点；旧 OMAO-ONE 路径要求已解析 Legacy Profile 且端点完全匹配，再复用原 GATT 队列、会话校验、写失败恢复和安全停机。
- UI 扫描/连接仍调用旧 `connect(BleDevice)`，以保留名称兼容回退与宽松 GATT 行为。新设备只能通过 `connectDiscoveredDevice(...)`、Profile-aware Sender 和 `writeOutput(...)` 发送。

### 8.3 后续迁移顺序

1. 真机确认 OMAO-ONE 的完整必需 GATT 结构与写入模式；
2. UI 扫描迁移至 `BleScanner + BleDeviceDiscoveryService`；
3. UI 建链迁移至 `connectDiscoveredDevice(...)` / `BleDeviceSession`；
4. 引入 Registry 后开放多设备 UI 与按设备路由的 Sender。

第 1 步完成前，不能强制旧 OMAO-ONE 走严格 `BleDeviceSession` 校验。

### 待办

```text
BleDeviceSession / BleConnectionManager
  └─ 产生中立的“已确认连接设备事实”
        ↓
features/device 的 DeviceConnectionRecordService
  ├─ 记录连接历史
  ├─ 更新设备基础资料
  └─ 决定是否上报后端、何时合并/去重
        ↓
DeviceHistoryRepository / 本地设备记录 Repository
```


各层职责应当是：

- BLE Core：只负责建立连接、确认 Profile、读取/解码已声明的 GATT 角色，发布中立数据；不调用后端、不理解 Controller 或“绑定”。
- features/device 应用层：负责设备档案与记录策略，例如首次连接、每次连接、固件变化、电量变化是否保存或上报。
- Data 层：负责本地数据库/API。
- Controller：只负责发起连接、展示连接状态；不再直接调用 recordConnection()。

需要新增一个稳定的 Core 输出对象。
