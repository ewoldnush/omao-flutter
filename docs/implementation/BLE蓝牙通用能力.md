
## 1. 蓝牙协议


## 2. 分层与总流程

Core BLE 按职责分层：业务 Feature 只提交连接意图和逻辑信号，不直接持有 UUID、平台特征或重连状态。

| 类别 | 组件 | 职责 |
|---|---|---|
| 业务控制 | `SignalModeNotifier`、`SignalControlCoordinator`、`StoryControlLeaseCoordinator` | 对接业务层，决定谁可控制外设、切换模式、停止旧输出、清理强度。 |
| 输出仲裁 | `BleSignalArbitrator`、`BleOutputLease` | 签发/撤销控制 lease，拒绝旧回调、未授权信号、断连后信号；负责安全停止边界。 |
| 信号发送 | `BleSignalSender` | 保存最新 DeviceSignal，按约 200 ms 节流发送，全零信号后停止发送器。 |
| 协议及编码 | `BleDeviceProfile`、`BleDeviceOutputEncoder`、`BleSignalFrameEncoder` | 根据已确认设备 Profile，把 DeviceSignal 编码为 payload，并确定 Profile ID 与 GATT 写入端点。 |
| Profile 匹配与校验 | `BleDeviceProfileResolver` | 根据广播、GATT 结构和身份值筛选、确认、校验 Profile；不做 I/O、不编码。 |
| 连接与会话 | `BleConnectionRegistry`、`BleConnectionManager`、`BleDeviceSession`、`BleDeviceDiscoveryService` | 扫描候选、连接、GATT 发现、Profile 确认、重连、连接状态与候选缓存。 |
| 数据模型 | `DeviceSignal`、`BleDeviceOutput`、`BleGattFacts` | 表达不可变事实与协议声明，不做 I/O。 |
| 平台 BLE I/O | `BlePlatformAdapter`、`BleGattSession`、`GattCommandQueue` | 隔离插件，执行扫描及 GATT 操作。 |
| 扫描执行 | `BleScanner` | 调用 Adapter 启停一次平台扫描，把插件 ScanResult 转为无业务语义的广播事实；不筛 Profile、不连接。 |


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

Controller 的生产扫描、建链与输出均已迁移至 Profile 候选路径。Manager 不再提供裸 `requestConnect(BleDevice)`、原始 `writePayload(...)` 或旧 GATT 特征句柄回退；每次输出必须属于已确认的 `BleDeviceSession`。

```text
【当前生产：Controller 扫描与建链】
ControllerConnectionFlow
  │ discoverDevices(BleScanRequest) / connectCandidate(BleDeviceCandidate, request)
  ▼
BleConnectionRegistry
  ├─ 共享 BleDeviceDiscoveryService，缓存完整 BleDiscoveredDevice
  ├─ 连接时保留候选缓存、停止扫描，再按 Profile 名额准入
  ├─ 当前迁移适配：BleConnectionManagerRegistryAdapter
  │    └─ 包装现有单实例 BleConnectionManager
  └─ 确认 Session/Profile 后登记 logicalDeviceId + sessionId 的 Router target
       ▼
BleConnectionManager → BleDeviceSession → BleGattSession
  ├─ 连接、GATT 发现与 Profile 确认
  └─ 保存 confirmedProfile、可写 Session 与设备信息

【当前生产：信号输出】
控制器 / 共鸣 / Story
  │ BleSignal
  ▼
BleSignalArbitrator
  │ 来源授权、独占、停止
  ▼
BleSignalSender.unbound
  │ Manager ready 后绑定 confirmedProfile
  │ BleSignal → DeviceSignal → BleDeviceOutputEncoder
  ▼ BleDeviceOutput(profileId + endpoint + payload)
BleConnectionManager.writeOutput()
  │ 校验 activeProfile 与 endpoint，复用 GATT 队列/会话校验
  ▼
BlePlatformAdapter 的平台特征写入

【Registry 持有候选上下文的确认建链】
BleScanner → BleDeviceDiscoveryService → BleDiscoveredDevice
                                      │
                                      ▼
             BleConnectionRegistry.connectCandidate(...)
                                      │ 从共享发现缓存取回完整候选
                                      ▼
      BleConnectionManagerRegistryAdapter.connectDiscoveredDevice(...)
                                      │
                                      ▼
                           BleDeviceSession → BleGattSession
                                      │ GATT 结构 + 身份确认
                                      ▼
                              confirmedProfile → writeOutput()
```

| 当前调用关系 | 状态 | 说明 |
|---|---|---|
| `ControllerConnectionFlow → BleConnectionRegistry.discoverDevices/connectCandidate` | 生产使用中 | Flow 只消费 `BleDeviceCandidate` 与结构化连接结果；Registry 保留候选发现上下文，确认成功前不保存绑定或开放控制。 |
| `BleSignalArbitrator → BleSignalSender.bindProfile(confirmedProfile) → writeOutput` | 生产使用中 | Sender 初始未绑定；只在 Manager 已确认 Session/Profile 后绑定对应编码器与端点。 |
| `BleConnectionRegistry → BleDeviceDiscoveryService / BleConnectionManager → BleDeviceSession` | 生产使用中（单设备迁移） | Registry 负责共享发现、候选缓存、建链结果与 Router target；现阶段适配到一个既有 Manager，尚未获得多个独立 Manager 的并发能力。 |

多设备目标链路建议这样分层：

  Feature / UI
    │ 选择设备、连接意图、目标 logicalDeviceId、控制意图
    ▼
  BleConnectionRegistry                    ← 多设备总入口
    ├─ DiscoveryCoordinator
    │   └─ 共享 BleScanner + BleDeviceDiscoveryService
    │
    ├─ logicalDeviceId → BleDeviceConnectionManager
    │   ├─ Session / Profile / telemetry / reconnect
    │   └─ 一个连接只管理一台设备
    │
    └─ BleDeviceOutputRouter
        └─ target → 该设备专属 Sender / Transport

  连接流程：

  1. UI 发起扫描
     → Registry.discoverDevices()
     → 共享 Scanner / DiscoveryService
     → 返回候选列表

  2. UI 选择候选并表达连接意图
     → Registry.connectCandidate(candidate, request)
     → 创建或复用该设备的单设备 ConnectionManager
     → Manager 创建 BleDeviceSession
     → Session 确认 Profile、GATT、身份特征

  3. 连接确认成功
     → Manager 产生 connectionSessionId
     → Registry 取得/确定 logicalDeviceId
     → Registry 向 OutputRouter 登记：
        logicalDeviceId + connectionSessionId
        + confirmedProfile
        + 该 Manager 的 session-scoped transport
     → UI 获得“设备已连接”的结构化结果

  控制信号流程：

  业务模块
    │ logicalDeviceId + SignalSource + DeviceSignal
    ▼
  DeviceSignalControlRegistry
    │ 找到该设备的 SignalControlCoordinator
    ▼
  SignalControlCoordinator
    │ 执行业务规则、申请控制权
    ▼
  BleSignalArbitrator（该设备独立一套）
    │ 已授权后提交信号
    ▼
  BleDeviceOutputRouter
    │ logicalDeviceId + connectionSessionId 精确定位输出域
    ▼
  该设备的 BleSignalSender
    │ 节流、安全停止、按 Profile 编码
    ▼
  该设备 Manager 的 BleDeviceOutputTransport
    │ 校验该 Session/Profile/端点/账户代次
    ▼
  BleGattSession → 外设

  断连、替换与重连：

  某设备 Session 断开
    → 该设备 Manager 立即使自己的 transport 不可写
    → Registry 撤销该 logicalDeviceId 的 Router target
    → 该设备的 Arbitrator 失效全部 lease、停止生产者、UI 变 unavailable
    → 若该设备 request 允许恢复：仅该设备 Manager 重连
    → 重连成功：产生新的 connectionSessionId，登记新 target
    → 旧 target 的任何迟到信号都会被拒绝

  关键原则：

  - Scanner/Discovery 是共享资源，不能每台设备各自扫描。
  - ConnectionManager 是单设备对象，不能再保存“全局唯一当前设备”。
  - 每台设备独立拥有 Session、Profile、Sender、Arbitrator、Coordinator、重连状态。
  - logicalDeviceId 用于业务选择与跨重连归并；connectionSessionId 用于拒绝旧连接的迟到输出。
  - BleDeviceOutputRouter 只负责“信号去哪个设备”，不负责扫描、连接、Profile 识别或业务仲裁。


<br>
<br>


   组件                           结论          实际情况
  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━  ━━━━━━━━━━━━  ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
   BleScanner                     符合          只做平台扫描、停止扫描和广播事实转换；不筛型号、不连接、不读 GATT。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   BleDeviceDiscoveryService      符合          只订阅 Scanner、调用 Resolver 做广播候选筛选、按 deviceId 合并；当前没有 Feature 直接调用它。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   BleDeviceProfileResolver       新链路符合    matchAdvertisement 仅产生候选；GATT 结构和身份读取后才确认 Profile，无 I/O。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   BleDeviceSession               基本符合      负责连接、服务发现、必需 UUID/权限与身份值校验；失败会关闭 GATT 和物理连接，不产生 ready 会话。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   BleConnectionManager 新入口    基本符合      discoverDevices → BleDeviceCandidate、connectCandidate → BleDeviceSession、连接前停止扫描、返回结构化结果均已实现。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   BleConnectionManager 整体      部分迁移      旧扫描、名称过滤和广播候选缓存已删除；仍保留裸设备连接、旧 GATT 初始化/Profile 解析、设备信息读取与重连逻辑。
  ─────────────────────────────  ────────────  ────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   ControllerConnectionFlow       符合          已调用 discoverDevices() 和 connectCandidate(BleDeviceCandidate, request)，只保留候选展示与 UI/会话协调职责。

  主要不符合点：

  1. Manager 内仍有职责重复。
     它拥有 BleDeviceDiscoveryService + BleDeviceSession；候选连接是唯一建链路径。
     这在迁移期可以接受，但必须明确它是兼容层，不能把它当作 2.2 目标边界已完成。

  2. `BleConnectionRequest` 已在候选连接路径生效。
     Profile Session 成功确认后，Manager 将完整发现上下文和请求交给 `BleConnectionRecoveryCoordinator`；`linkLost` 后仅按仍有效的 `whileRequestIsActive` 请求恢复。

  3. 有一个连接确认细节需后续修正。
     BleDeviceSession 读取身份特征时目前以 characteristic UUID 单独作为 key 去重和保存；若不同服务出现同 UUID，会无法按“service UUID + characteristic UUID”准确定位。这与文档中 GATT 特征必须按 UUID 对读取的约束不完全
     一致。见 lib/core/bluetooth/ble_device_session.dart:197。

  建议状态结论：

  新组件边界：已基本正确
  新连接 API：已实现并接入 Controller
  旧生产链路：仍存在且职责较大，是明确的迁移遗留
  单设备 Profile 会话重连：已完成；多设备 Registry：仍待实现

   _discoverAndSetu    只能部分迁移                                                                        其中“发现 GATT + Profile 确认 + 信号写入端点”已由 BleDeviceSession/BleGattSession/writeOutput 覆盖；但“读取
   pServices()                                                                                             设备信息、订阅电量/档位等通知、解码并发布 deviceInfoStream”尚未迁移。

  另外还有两部分旧 Manager 行为尚无新链路等价承担者：

  - `ensureReadyForSignals()` 只委托新 Profile Session 的 `BleConnectionRecoveryCoordinator`，不会创建或恢复裸连接。
  - 旧的设备元


### 2.2 扫描连接

多设备目标架构中，Feature 只表达“开始发现”“选择这台设备候选”“连接/断开哪个逻辑设备”“向哪个逻辑设备提交控制意图”，并只消费候选、结构化连接结果与按设备划分的连接状态。它不直接依赖 `BleScanner`、`BleDeviceDiscoveryService`、`BleDeviceSession` 或 GATT 数据；`BleConnectionRegistry` 是 Feature 的统一 Core BLE 入口。

> **当前实现状态：单设备。** 当前 `BleConnectionManager` 仍持有唯一活动 Session，已完成 Candidate → Session → Router target 生命周期接线。其 Router target 暂以平台 `device.id` 填充 `logicalDeviceId`，只能用于当前连接生命周期，不能当作多设备阶段稳定的逻辑硬件 ID。以下为多设备目标设计；引入 Registry 后，现有 Manager 将收敛为每台设备一个 `BleDeviceConnectionManager`，并由 Registry 分配/恢复稳定的 `logicalDeviceId`。

```text
【发现：不连接、不读 GATT】
业务层连接流（ControllerConnectionFlow 或未来 Feature 连接协调器）
  │ BleConnectionRegistry.discoverDevices(request)
  ▼
BleConnectionRegistry
  │ 共享扫描资源；缓存发现上下文；协调“停止扫描 → 连接”的切换
  ▼
BleDeviceDiscoveryService
  ├─ BleScanner：平台扫描及不可变广播事实
  └─ BleDeviceProfileResolver.matchAdvertisement(...)：广播候选筛选
  ▼
Stream<List<BleDeviceCandidate>>
  │ 返回业务候选；用户选择一台
  ▼
【连接确认：不依赖广播 Service UUID 完整性】
BleConnectionRegistry.connectCandidate(candidate, request)
  │ 创建候选范围内的待确认单设备 Manager；不因广播直接认定逻辑硬件 ID
  ▼
BleDeviceConnectionManager（每台设备一个）
  │ 管理该设备的连接意图、断连清理与独立重连
  ▼
（Manager 内部）connectDiscoveredDevice(discoveredDevice)
  ▼
BleDeviceSession
  ├─ BlePlatformDevice.connect(...)
  ├─ BleGattSession.discover()：取得实际 BleGattFacts
  ├─ BleDeviceProfileResolver.validateGattStructure(...)：校验必需服务/特征/权限
  ├─ BleGattSession.read(...)：读取 matchRule.readExpectations
  ├─ BleDeviceProfileResolver.confirmUnique(...)：只接受唯一确认的 Profile
  ▼
confirmedProfile + ready BleGattSession
  │ 该设备 Manager 保存 Session 与 Profile；Registry 依据已确认身份确定/恢复 logicalDeviceId，并产生新的 connectionSessionId；尚未对 Feature 发布 ready
  ▼
BleConnectionRegistry 登记 output target
  │ target = logicalDeviceId + connectionSessionId + Profile + session-scoped transport
  ▼
BleDeviceOutputRouter
  │ 为该连接创建/绑定专属 BleSignalSender
  ▼
BleConnectionState.ready
  │ Registry 才向 Feature 发布该 logicalDeviceId 已可用；此后内部业务输出才可使用该 target 的 Sender/transport
```

`BleDeviceCandidate` 是 Feature 可见的**待验证设备候选**，不是“可用设备”或“已确认型号”。Manager 在内部保留与之对应的 `BleDiscoveredDevice`，后者携带完整广告事实和 `candidateProfiles`，仅供 Core BLE 连接确认使用。Feature 只能根据名称、RSSI 等展示信息选择哪一台物理设备，不能选择 Profile，也不能在此阶段保存绑定、显示已连接或开放控制输出。

| 组件 | 新架构中的边界 |
|---|---|
| `ControllerConnectionFlow` | 维护 Controller UI 状态、会话租约和设备绑定；目标是只调用 Registry 的发现、连接、断开 API。当前仍调用单设备 Manager 的同类 API，待迁移。 |
| `BleConnectionRegistry` | Feature 的统一多设备 BLE 门面；唯一持有共享发现资源与“逻辑设备 → 单设备 Manager”映射。首次连接先持有候选范围的待确认 Manager，身份确认后再绑定稳定 logicalDeviceId；在 Session ready/replaced/closed 时登记、更新、撤销 Router target。 |
| `BleDeviceDiscoveryService` | 仅由 Registry 调用；从广播产生带候选 Profile 的 Core 内部 `BleDiscoveredDevice`，候选不等于已确认型号。 |
| `BleScanner` | 只扫描及停止扫描；不筛选型号、不连接、不读服务。 |
| `BleDeviceConnectionManager` | 一台设备的连接生命周期协调器；持有唯一 Session/Profile/重连状态与 session-scoped transport，不持有 Scanner、DiscoveryService 或其他设备状态。当前由单设备 `BleConnectionManager` 承担，待拆分。 |
| `BleDeviceSession` | 一次物理连接的确认事务；任一必需结构或身份校验失败即关闭 GATT/物理连接，不能产生可写会话。 |
| `BleGattSession` | 封装单台已连接设备的 discover/read/write/subscribe 与资源释放。 |
| `BleDeviceProfileResolver` | 纯匹配与校验；扫描阶段仅产生候选，连接后才按 GATT 事实与读取值唯一确认。 |
| `BleDeviceOutputRouter` | 不由 Feature 创建或直接查询；由 Registry 在 Session ready 时登记输出域，在替换、断连、登出时精确撤销。它按 target 找到该 Session 专属 Sender，不仲裁、不编码、不直接写 GATT。 |

目标 Registry API 如下。`discoverDevices(...)`、`stopDiscovery()` 与 `connectCandidate(...)` 的单设备行为已由当前 Manager 验证；Registry 负责将它们提升为多设备入口，并在连接身份确认后建立 `logicalDeviceId → BleDeviceConnectionManager` 的映射。首次建链可先使用候选范围的临时 Manager，但临时标识不能泄漏给 Feature 或作为输出 target。`ControllerConnectionFlow` 仍只使用同类 API；每个 Profile 会话按自身 `BleConnectionRequest` 的自动重连策略执行恢复。

```dart
class BleConnectionRegistry {
  Stream<List<BleDeviceCandidate>> discoverDevices(BleScanRequest request);
  Future<void> stopDiscovery();

  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  );
  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  });
}
```

`BleConnectionResult` 的字段、失败原因及 Session 映射统一定义在 [6.1 `BleConnectionManager`](#61-bleconnectionmanager)；2.2 只约束业务调用顺序。

调用规则：

1. `discoverDevices()` 委托共享的 `BleDeviceDiscoveryService.discover()`；Registry 缓存每个 `BleDiscoveredDevice`，只向 Feature 返回不含广告/Profile 细节的 `BleDeviceCandidate`。
2. Feature 选择候选后调用 `connectCandidate(candidate, request)`；Registry 从发现缓存取回完整记录、停止共享扫描，并为本次候选创建待确认的单设备 Manager。连接身份确认后，它为该物理设备创建或恢复 `logicalDeviceId`，并把该 Manager 绑定到此 ID。不同逻辑设备的建链可并行；同一逻辑设备的新请求必须替换其旧请求。
3. 只有该设备得到 `BleConnectionSucceeded` 后，Feature 才可更新该 `logicalDeviceId` 的状态、保存绑定并允许其控制输出；`confirmedProfile` 由 Core BLE 保存和消费，Feature 不应据此做协议分支。
4. 得到 `BleConnectionFailed` 时，Feature 只更新该目标设备的失败状态；不得保存该设备绑定、标记已连接或开放其输出。
5. 每个 `BleConnectionRequest` 独立声明重连策略；候选确认成功后，对应单设备 Manager 保存 `BleDiscoveredDevice + request` 作为进程内重连授权。
6. 单设备 Manager 在发布 ready 前通知 Registry；Registry 向 Router 登记 `logicalDeviceId + connectionSessionId`、`confirmedProfile` 与该 Session 的 transport。Router 创建该域专属 Sender。Feature 不得到 target、Profile、payload 或 transport。
7. 用户主动断开、登出或同一逻辑设备的新候选请求到达时，Registry 先撤销该设备的恢复授权与 Router target，再关闭/替换该设备 Session；设备 A 的操作不得停止设备 B。
8. 某设备 Session 意外断链时，Registry 立即撤销该设备 target；仅该设备且 Request 仍有效、策略为 `whileRequestIsActive` 时执行重连。重连成功产生新的 `connectionSessionId` 并重新登记；旧 target 的迟到信号必须被拒绝。

连接失败时，`BleDeviceSession` 必须清理已经建立的物理连接和 GATT 资源，并将结构化失败结果交回对应的单设备 Manager；该 Manager 只转为自身的 `disconnected`，不能把未确认设备留在可写状态。Registry 始终持有共享的 DiscoveryService/Scanner，并为每台设备维护独立的 Manager/Session；Feature 仍只面对同一套发现和连接接口。

当前 Controller UI 已将 `startScan()` 替换为订阅 `BleConnectionManager.discoverDevices(...)`，并将 `connectDevice(BleDevice)` 替换为 `connectCandidate(BleDeviceCandidate, request)`。Manager 的旧扫描与裸设备连接 API 已移除。`BleDeviceOutputRouter` 已接入当前单设备 Session 生命周期；`BleConnectionRegistry`、每设备一个 Manager 的拆分、稳定 `logicalDeviceId` 的分配/恢复，以及业务信号入口迁移到 `Router.submit(...)` 仍待完成。

<br>
<br>

### 2.3 断连与自动重连

断开与重连以一次成功确认后的 `BleConnectionRequest` 为授权边界。业务层只能表达“断开”或在建链时声明本次请求的 `reconnectPolicy`；不得直接保存平台设备对象、重用旧 GATT 特征，或在断线后自行发起连接。

```text
【主动断开 / 登出】
用户点击断开 / SessionLifecycle 终止
  │
  ├─ Session 终止：BleSessionParticipant 先尽力安全停止输出
  ▼
BleConnectionManager.requestDisconnect(userDisconnect)
  ├─ 立即撤销 BleConnectionRecoveryCoordinator 的有效请求
  ├─ 使退避中、连接中或迟到完成的旧恢复结果失效
  ├─ 取消尚未执行的 GATT 命令
  ├─ 关闭 BleDeviceSession / GATT 通知 / 物理连接
  └─ 发布 disconnected

【意外断链】
底层链路丢失
  ▼
BleDeviceSession.failed(linkLost)
  ├─ 关闭本次 GATT Session 资源
  ▼
BleConnectionManager
  ├─ 清空 activeProfile、当前设备与可写 Session，发布 disconnected
  ├─ BleSignalArbitrator 监听该状态：废弃 lease、停止 Sender
  └─ 仅当仍有有效请求且 reconnectPolicy == whileRequestIsActive 时
       ▼
       BleConnectionRecoveryCoordinator.ensureReady(false)
         ├─ 同一请求复用一个恢复任务
         ├─ 立即尝试；失败后按 1s、2s 退避重试
         └─ 每次均由 Manager 新建 BleDeviceSession
              → 重新连接 → GATT 发现 → 必需结构校验 → 身份确认
              → ready
```

| 触发场景 | 处理 | 自动恢复结果 |
|---|---|---|
| 用户点击断开 | 撤销请求后关闭 Session、GATT 与物理链路。 | 不恢复。 |
| 登出或控制会话结束 | 先尽力发送安全停止包；无论停止包成功与否都撤销请求并断开。 | 不恢复。 |
| 新候选设备覆盖旧设备 | 旧请求及其正在执行的恢复结果按代次失效，再处理新候选建链。 | 旧设备不恢复。 |
| Profile Session `linkLost`，策略为 `none` | 清理旧 Session、发布 `disconnected`。 | 不恢复。 |
| Profile Session `linkLost`，策略为 `whileRequestIsActive` | Coordinator 在有效请求范围内串行、受限退避地创建新的 Profile Session。 | 成功后进入 `reconnecting → discovering → ready`；耗尽后保持 `disconnected`。 |
| 退避或原生连接尚未结束时被撤销/替换 | 无法强行中断已开始的原生操作，但 Coordinator 拒绝其迟到结果。 | 不得重新发布 `ready`。 |

恢复成功不等于恢复控制输出：新连接会产生新的连接会话，`BleSignalArbitrator` 已在断开时废弃旧 lease，且在 `ready` 时将 Sender 归零。断线前的非零强度、旧 GATT 特征和旧 Profile 确认结果都不得复用；业务必须产生新的有效控制操作后才可恢复输出。

当前 Controller 在候选建链时显式传入 `BleConnectionRequest(reconnectPolicy: BleReconnectPolicy.whileRequestIsActive)`；因此已确认的 Controller 设备意外断链后会自动恢复。只有确实要求“断开后保持断开”的业务入口才可使用默认策略 `BleReconnectPolicy.none`。无论使用哪种策略，用户主动断开、登出或候选替换都会撤销授权，禁止自动恢复。

`BleConnectionRecoveryCoordinator` 已接入候选/Profile Session 链路，是唯一的自动恢复机制。

### 2.4 控制信号写入（当前生产链路）

业务模块只产生各逻辑通道的强度与时序，写入通过 BLE 层统一校验、管理、编码、发送。
- 控制身份由 `BleSignalArbitrator` 签发的 `BleOutputLease` 表示。
- 一次候选连接只有返回 `BleConnectionSucceeded`、Core 已持有已确认 Profile/Session 后，才允许申请 lease 并进入下列输出链路。

```text
Controller / Resonance / Story
  │ 业务动作：预设强度、音频同步强度、剧情信号
  ▼
SignalModeNotifier / StoryControlLeaseCoordinator
  ├─ 切换业务模式，停止旧生产者并清理旧强度
  └─ SignalControlCoordinator.acquire(BleOutputOwner)
       │ 安全停止旧输出后签发当前 owner 的 BleOutputLease
       ▼
业务生产者持有 lease
  │ BleSignalArbitrator.submit(lease, DeviceSignal)
  ▼
BleSignalArbitrator
  ├─ 校验账户输出门禁、连接 ready、lease 身份与 generation
  ├─ 拒绝已撤销、已替换或不属于当前 owner 的迟到信号
  └─ 将当前 lease 的 DeviceSignal 交给 Sender
  ▼
BleSignalSender（已绑定当前 confirmedProfile）
  ├─ 保留最新一条 DeviceSignal；每 200ms 串行发送，不重叠写入
  └─ release / stop / 全零信号时发送一次安全停止包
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
  ▼
BlePlatformAdapter → FlutterBluePlus BluetoothCharacteristic.write(...)
  └─ 实际 BLE 特征写入
```

业务的生产输出均使用 `submit(lease, DeviceSignal)`；`lease.owner` 既是生产者身份，也是仲裁授权凭据。业务代码不能绕过仲裁器直接调用 Sender 或 Manager。

`BleSignal`、`SignalSource` 与 `submitSignal(BleSignal)` 仍保留在 Core 中，仅用于旧兼容状态、迁移期保护与部分底层测试；它们不是上述三个业务生产者的生产输出入口。若以后新增没有 lease 的旧式生产者，必须先迁移为申请 `BleOutputLease` 后提交 `DeviceSignal`，不得恢复“业务层直接调用 Sender/Manager”或按枚举优先级猜测授权的路径。

关键门禁如下：

- `BleConnectionSucceeded` 前不得发送；Manager 没有 ready 的已确认 Session 时拒绝普通输出。
- 未激活账户输出、连接未 ready、lease 已撤销/替换或 generation 不匹配时，仲裁器拒绝信号。
- lease 交接、释放、全局停止与会话终止均先废弃旧 lease，并通过 Sender 尽力写入全零安全停止包；旧业务的迟到定时器不能恢复输出。
- Sender 在链路未就绪时不写入普通信号；没有活动物理链路时，零强度安全包也只停止 Sender，不做空写。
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

### 2.5 信号仲裁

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
  → UI 使用 ref.watch(...) 重建当前模式
```

业务之间不直接相互调用或订阅 BLE Core；UI 刷新的唯一业务返回通道是 **`DeviceSignalControlRegistry.watch(target)` → `SignalModeNotifier` → Riverpod Provider 状态 → `ref.watch(...)` 的页面**。UI 不订阅 `BleOutputLease` 或 `BleOutputArbitrationEvent`。

正常切换时，Registry 先发布 `transitioning`；Coordinator 在安全停止屏障开始前同步停止旧生产者、清理相应强度；成功授予新 lease 后，Registry 再发布新业务的 `granted`。为避免界面等待 BLE 写入，Notifier 可以立刻更新用户所选的模式上下文；但设备是否真的可输出、是否失权，必须以后续的 `DeviceControlState` 为准。断连、会话终止或来自其他入口的 lease 撤销时，Arbitrator 发布结构化撤销事实，Registry 将其翻译为 `revoked` 或 `unavailable`，调用 Coordinator 停止原生产者，再将新状态推送给 Notifier 和 UI。仲裁器仍会拒绝旧 lease 的迟到信号，这是最后一道安全边界，而不是 UI 刷新的来源。

**业务仲裁规则如下**：

- 用户选择“常用波形”时，只有常用波形的强度变化能够驱动设备；共振同步即使仍在后台计算，也不会改变设备状态。
- 用户选择“共振”时，只有共振同步的强度变化能够驱动设备；常用波形播放器不再影响设备。
- 用户在常用波形、共振和关闭之间切换时，系统先停止上一种控制，再启用下一种控制。用户不会看到上一模式的非零强度被带入新模式。
- 用户进入剧情时，剧情控制独占设备：进入瞬间停止常用波形或共振的现有输出；剧情期间，其他页面或后台任务的强度变化都不会抢走控制权。
- 用户退出剧情后，系统只恢复原本的界面控制上下文，不恢复进入剧情前的非零强度；是否再次输出、输出多大强度，仍由用户后续操作决定。

**arbitrator 保证**：

- 用户进入控制会话后，设备输出才可以开启；退出登录、退出控制会话或控制权限失效后，设备立即停止输出。
- 蓝牙断开、连接降级或设备会话失效时，系统停止当前输出。重新连接后也先保持停止状态，不能自动重放断开前的强度，必须产生新的有效控制操作后才可重新输出。

**UI 刷新回调。**

`SignalModeNotifier` 在连接进入 ready 后，以当前 `platformDeviceId + connectionSessionId` 注册 target，并订阅 `DeviceSignalControlRegistry.watch(target)`。回调收到状态后：

- `granted`：将 `effectiveMode` 写入 `signalModeNotifierProvider`，并同步 `PlayerState.signalMode`；订阅这两个 Provider 的页面重建为当前已授权模式。
- `idle`：将两个模式状态都置为 `off`。
- `revoked` / `unavailable`：清除 `requestedMode`，将两个模式状态都置为 `off`；因此当前 UI 会撤回原模式选中态。
- `transitioning`：不主动将 UI 切回 `off`，保留用户刚选择的模式上下文，避免安全停止屏障等待期间出现闪烁。

该回调已完成“仲裁结果回写模式 UI”的闭环；**尚未完成**把完整的 `DeviceControlStatus` 与 `revocationReason` 暴露给页面以显示加载态、禁用状态和具体失权提示，详见 `docs/implementation/Controller控制器.md` 的 8.1 待办。

**每个已确认的 BLE 连接会话维护独立的 `DeviceControlState`**：

| 字段 | 语义 |
|---|---|
| `requestedMode` | 用户上次选择的普通模式；用于恢复 UI 上下文，不能据此恢复旧的非零输出。 |
| `effectiveMode` | 当前真正持有该设备输出控制权的业务模式；失权后必须变为 `off`。 |
| `status` | `idle`、`transitioning`、`granted`、`revoked`、`unavailable`；当前 Notifier 已据此回写模式，页面完整展示/禁用仍待接入。 |
| `revocationReason` | `replaced`、`released`、`disconnected`、`degraded`、`sessionTerminated`、`safetyStopFailed` 等业务可读原因；当前尚未直接展示给 UI。 |

UI 不得监听 `BleOutputLease` 或 `BleOutputArbitrationEvent`。当前页面通过 `SignalModeNotifier` 间接消费 `DeviceControlState` 的模式结果；后续应提供完整状态的 UI Provider。预设播放器、共振同步和剧情桥接只接收 Coordinator 的绑定/撤销命令；没有有效 lease 时必须静默。

<br>
<br>

### 2.6 待办：连接记录日志

> **设计状态：待实现。** 本节定义连接成功后的设备档案、连接会话与后端同步边界；不改变本次现有的 `DeviceBindings`、`UsageLogs` 或 `/userDevices` 调用。

连接记录不能由 Controller 在 `connect()` 成功后直接拼装，也不能把平台 `deviceId` 当作永久硬件序列号。平台 ID 在 iOS、权限变化或设备重置后可能变化；只有 Profile 已确认且读取到的语义化设备事实才可用于建立稳定档案。BLE Core 负责产生这些中立事实，`features/device` 负责记录、合并和同步策略。

#### 2.6.1 触发与调用链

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

#### 2.6.2 数据模型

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

#### 2.6.3 与现有表、后端接口的关系和迁移

| 现有对象 | 当前问题 | 新设计中的位置 / 迁移策略 |
|---|---|---|
| `device_bindings` | 仅保存 `deviceId/deviceName/boundAt/isActive`，其中 `deviceId` 可能是 Android 地址或 iOS 不透明 UUID；无法表达型号、SN、连接次数或历史。 | 保留为 Controller 的“当前选择/业务绑定”兼容表；新增可空 `device_record_id` 外键。首次命中新设备档案后回填；旧行只能按已知来源创建候选档案，不把旧 `deviceId` 上传为序列号或 MAC。OMAO-ONE 的旧 Android MAC 可关联 MAC 档案；已知 iOS UUID 可关联 `iosPeripheralUuid` 档案。 |
| `usage_logs.device_model/device_serial` | 是一次波形使用时的冗余快照，不能反推设备档案；当前 `deviceSerial` 可能写入平台 ID。 | 暂不删除以保证历史兼容。新的使用日志优先从已确认的 `device_record_id` 取事实；新上传契约必须传 `identityKind + identityValue`。OMAO-ONE 分别使用 `bluetoothMac` 或（iOS 无广播 MAC 时）`iosPeripheralUuid`，不能把它们塞入旧 `deviceSn` 字段。 |
| `DeviceHistoryRepository.recordConnection()` | Controller 直接调用网络，失败丢失、无幂等键、无法同本地记录保持一致；旧接口只表达 `deviceSn`，不能表达 OMAO-ONE 的 MAC 身份。 | 改为由 `DeviceConnectionRecordService` 写 outbox 后消费；Repository 只负责 API 映射。后端应接受 `eventId + identityKind + identityValue` 并按三者幂等，或提供按设备摘要 upsert 接口。 |
| `DeviceHistoryRecord` / `/userDevices/me` | 当前是远端聚合历史，适合剧情“是否曾连接”判断，不是本地审计日志。 | 继续作为远端投影；本地 `device_records` 和 `device_connection_logs` 才是离线真相。远端拉取不得覆盖本地未同步 outbox。 |

迁移顺序：先在一个数据库版本中创建三张新表和 `device_bindings.device_record_id`，不删除旧列；再上线 `DeviceConnectionRecordService` 的本地写入与 outbox；确认数据稳定后迁移 Controller 读取绑定关系，最后才停用 Controller 直接调用 `recordConnection()`。每一步都需要可重复 migration、旧库升级、iOS UUID 与广播 MAC 档案合并、outbox 重试与用户隔离测试。

#### 2.6.4 事实记录、日志量与隐私规则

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

<br>

### 3.2 蓝牙设备配置 `BleDeviceProfile`

路径：`lib/core/bluetooth/ble_device_profile.dart`

Profile 描述一种设备协议：如何识别、信号应写入哪个 GATT 端点，以及使用哪一个控制帧编码器。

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

<br>

### 3.3 GATT 语义与匹配规则

业务层不应感知 GATT UUID、原始字节或平台特征对象，也不应直接进行 GATT 读写。特征必须在 `BleDeviceProfileConfig.characteristics` 中以 `BleCharacteristicRole` 为 key，集中声明 service UUID、characteristic UUID、`read` / `write` / `notify` 权限与必需性。

Core BLE 的会话和连接组件通过角色查询该配置，再执行实际 I/O。

| 对象 | 用途 |
|---|---|
| `BleSignalEndpoints` | 信号服务、写特征与可选通知特征；由 `signalWrite` / `signalNotify` 角色派生。 |
| `BleDeviceMatchRule` | 完整名称、兼容前缀、厂商数据、必需/可选服务和读取期望。 |
| `BleCharacteristicReadExpectation` | 指定角色/特征读取后必须完全匹配的字节。 |

`characteristicFor(role)` 用于从语义正向定位 GATT 特征；`roleFor(serviceUuid, characteristicUuid)` 用于将收到的特征反查为语义角色。Core BLE 的底层定位仍必须使用 **service UUID + characteristic UUID**，不能只用 characteristic UUID；上述 UUID 只封装在 Profile 配置和 I/O 层，不暴露给业务层。

OMAO-ONE 配置唯一来源为 `OmaoOneBleProfileConfiguration.profile`。OMAO-MIO 以 `2A24 = SL261CLWWST` 校验型号，`F222` 为震动类型，`F320` 为控制端点；帧格式确认前不注册为可发送 Profile。

<br>

### 3.4 电机信号编码组件 `BleDeviceOutputEncoder`

路径：`lib/core/bluetooth/ble_device_output_encoder.dart`

`BleDeviceOutputEncoder` 是纯转换组件，它持有一个已选定的 `BleDeviceProfile`，只负责将设备协议无关的 `DeviceSignal` 转换为 `signalWrite` 控制端点可消费的输出对象。

```text
DeviceSignal
  → BleDeviceOutputEncoder.encode(profile)
  → BleDeviceOutput(profileId + signalEndpoints + payload)
  → BleConnectionManager / BleGattSession.write(...)
```

`BleSignalSender` 在初始状态不持有任何 Profile；Manager 发布 `ready` 后，`BleSignalArbitrator` 只消费该 Manager 已确认的 `activeProfile` 并调用 `bindProfile(...)`。断线、降级或 Session 替换时立即 `unbindProfile()` 并清空缓存。Encoder 只能从该 Profile 取得控制端点与帧编码规则，不能自行硬编码 UUID；Manager 在真正写入前仍校验当前会话/活动 Profile 与输出端点是否匹配。

待机时间、控制来源等未来若需要写入，应按各自的语义另建命令编码器或命令对象；不能把它们塞入电机信号 Encoder。

<br>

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

<br>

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

### 6.1 设备连接管理器 `BleConnectionManager`

Manager 是连接生命周期协调器，不是 Scanner、Resolver 或工具类。它管理连接意图、活动会话、状态流、断开/重连策略和输出路由。

- 一个 `logicalDeviceId` 与活动 Manager一一对应：任意时刻只对应，`logicalDeviceId` 仅有一个活动 Manager，一个活动 Manager 只能绑定一个 `logicalDeviceId` 和一台已确认的物理设备。
- Manager 在创建后不得改绑到另一台设备或另一个逻辑 ID。
- 不同逻辑设备可以同时处于 connecting、ready 或 reconnecting。
- 只有身份尚未确认的建链阶段，Manager 才暂存于候选 token 下、尚未拥有 `logicalDeviceId`；确认失败即关闭，确认成功后只能完成一次绑定。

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
6. 连接结果仅描述这一次建链，不能被后续掉线改写。Profile 会话掉线先通过 `connectionStateStream` 投影为 `disconnected`；若本次有效 request 允许恢复，Manager 再进入 `reconnecting → discovering → ready` 的新 Session。

<br>
<br>

#### 6.1.1 GATT 串行队列 `GattCommandQueue`

`GattCommandQueue` 不对 Feature 或其他 BLE 组件开放；它由 `BleConnectionManager` 持有，作为同一活动连接的内部 I/O 串行器。Manager、其 `BleDeviceSession` 和输出路径只通过该队列执行发现、读、写与订阅。

普通周期信号在队列繁忙时可丢弃；零强度安全停止可提高优先级排队。断开、会话替换或 Manager 销毁时取消尚未执行的命令，但不强行中断已经开始的底层操作。

<br>
<br>

#### 6.1.2 重连意图协调器 `BleConnectionRecoveryCoordinator`

`BleConnectionRecoveryCoordinator` 是 `BleConnectionManager` 的内部协作组件，不向 Feature、Controller 或信号业务开放。它只保存一次**已经确认成功**的候选设备及连接请求，并据此回答“当前是否仍被授权尝试恢复连接”；它不是 Scanner、Session、GATT 服务或连接状态机。

组件已注入 Manager 的候选连接生命周期。`connectCandidate(...)` 仅在 Profile 确认成功后调用 `activate(...)`；Session 的 `linkLost` 触发恢复检查，用户断开、登出、候选替换和 Manager 销毁调用 `revokeRequest()`。遗留裸 `requestConnect(...)` 仍使用兼容的旧恢复逻辑，尚未迁移到本组件。

```dart
class BleConnectionRecoveryCoordinator {
  void activate({
    required BleDiscoveredDevice device,
    required BleConnectionRequest request,
  });

  Future<bool> ensureReady({required bool isReady});

  void revokeRequest();
}
```

| 调用 / 输入 | 处理与输出 |
|---|---|
| Manager 在候选设备完成 Profile 确认并进入 ready 后调用 `activate(device, request)` | 保存完整的 `BleDiscoveredDevice + BleConnectionRequest`；新请求会使旧请求及其恢复结果失效。 |
| Manager 发现 Session 非 ready 时调用 `ensureReady(isReady: false)` | 没有有效请求、`reconnectPolicy == none` 时直接返回 `false`；`whileRequestIsActive` 时将保存的发现上下文交给注入的恢复回调，最终返回是否重新 ready。 |
| Manager 已拥有 ready Session 时调用 `ensureReady(isReady: true)` | 直接返回 `true`，不建立新的 Session 或恢复任务。 |
| 用户主动断开、登出、候选替换或新的连接请求覆盖旧请求 | Manager 先调用 `revokeRequest()`；协调器使在退避或执行中的恢复失效，迟到成功只能返回 `false`，不能重新发布 ready。 |

恢复策略只负责授权、受限退避与单飞：同一有效请求最多存在一个恢复 Future；失败或异常按一次失败尝试处理，耗尽配置的退避次数后返回 `false`，随后有效请求仍可发起新的恢复检查。它不能中断已经开始的原生连接，但通过请求代次拒绝其迟到结果。

恢复回调由 Manager 提供，必须重新创建 `BleDeviceSession` 并完整执行连接、GATT 发现、必需结构校验和身份确认；不得复用旧特征句柄、旧 Profile 确认结果或断线前强度。协调器不扫描、不筛选型号、不读写 GATT、不决定重连策略、不维护 `BleConnectionState`，也不重放信号。Manager 负责把结果投影为连接状态、关闭失败 Session；断线后旧输出 lease 的失效与恢复后是否重新授权，仍由信号控制链路负责，不能由协调器自行重放。

组件级测试位于 `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart`：覆盖无请求/禁止策略、ready 短路、退避成功与耗尽、异常、单飞、撤销、替换请求及迟到结果。

### 6.2 多设备 `BleConnectionRegistry`

> **实现状态：扫描和候选建链已接入生产入口。** `ControllerConnectionFlow` 通过 `BleConnectionRegistry` 执行扫描、候选缓存、连接和断开；Registry、Profile 名额策略、身份解析契约和 Router target 生命周期均有 Core 单测。当前是**单设备迁移适配**：Registry 包装一个既有 `BleConnectionManager`，以当前连接周期的 `platform device.id` 作为运行时路由 ID，因此每次只允许一个活动连接，尚未具备多个独立 Manager 的并发能力，也不是设备档案的持久逻辑 ID。后续抽出每设备一个 Manager 并接入持久身份解析器后，才可开启多设备 UI。Registry 不增加 `deviceA/deviceB` 等固定字段，也不改变 Profile、Session 或 GATT 的单设备边界。

`BleConnectionRegistry` 是 **BLE Core 的多设备连接门面与生命周期编排器**。Registry 是业务层操作所有设备的路由入口，共享扫描/发现资源，维护稳定 `logicalDeviceId → BleDeviceConnectionManager` 注册表，并在每个单设备 Manager 的 Session ready、替换、失效和关闭时，原子地更新 `BleDeviceOutputRouter`。Feature 只面对 Registry；Feature 不持有平台设备、Session、Profile、GATT 特征、payload 或 Router target。

```text
                        共享：一个 DiscoveryService / Scanner
Feature ───────► BleConnectionRegistry
                    │
                    ├─ 候选 A → 待确认 Manager A → logicalDeviceId A
                    │                         │
                    │                         ├─ Session A / Profile A / Recovery A
                    │                         └─ Router target A → Sender A
                    │
                    └─ 候选 B → 待确认 Manager B → logicalDeviceId B
                                              │
                                              ├─ Session B / Profile B / Recovery B
                                              └─ Router target B → Sender B
```

是否允许并行发起原生连接是 Registry 的调度策略，不改变每台设备独立拥有 Session、Profile、GATT 队列、通知订阅、失败清理和重连授权的事实。

#### 6.2.1 职责与非职责

| Registry 负责 | Registry 不负责 |
|---|---|
| 共享 `BleDeviceDiscoveryService` 的发现流、缓存内部 `BleDiscoveredDevice`，并在连接前停止或协调共享扫描。 | 直接扫描平台、连接平台设备、discover/read/write GATT；这些均由 Scanner、Session 和单设备 Manager 负责。 |
| 为候选建链创建待确认单设备 Manager；确认硬件身份后建立/恢复稳定 `logicalDeviceId` 映射。 | 用广播名称、Profile ID 或平台 `device.id` 伪造稳定硬件身份。 |
| 串行化同一逻辑设备的 connect / replace / disconnect 操作，隔离不同设备的状态与恢复。 | 解释 Controller、共振、剧情的业务优先级，或签发控制 lease。 |
| 在 Session ready 前登记 Router target；在替换、断链、登出、关闭时先撤销 target，再关闭对应 Manager。 | 编码信号、写控制帧、解析 telemetry，或暴露 UUID、payload、transport。 |
| 将每台 Manager 的结构化状态投影为按 `logicalDeviceId` 查询/订阅的连接状态。 | 自行持久化设备档案、连接日志或账号绑定；只通过注入的身份解析契约取得 ID。 |

稳定 ID 的解析依赖一个窄接口，而不是让 BLE Core 直接依赖数据库：

```dart
abstract interface class BleLogicalDeviceIdentityResolver {
  Future<String> resolveLogicalDeviceId(
    BleConfirmedDeviceConnection connection,
  );
}
```

输入只能是 Profile 已确认后的中立 `BleConfirmedDeviceConnection`（Profile、已解码身份事实与平台临时标识）。实现可由设备档案/记录模块按 Profile 声明的身份策略查找或创建档案，但 Registry 只得到不透明的 `logicalDeviceId`。解析失败时本次连接返回结构化失败并关闭待确认 Manager；不得退回把 Android MAC、iOS peer ID 或广播名称直接当作全局逻辑 ID。

#### 6.2.2 对 Feature 的公开接口

```dart
abstract interface class BleConnectionRegistry {
  Stream<List<BleDeviceCandidate>> discoverDevices(BleScanRequest request);
  Future<void> stopDiscovery({bool clearCandidates = true});

  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  );

  BleManagedConnection? connectionOf(String logicalDeviceId);
  Stream<List<BleManagedConnection>> watchConnections();

  Future<void> requestDisconnect(
    String logicalDeviceId, {
    BleDisconnectReason reason = BleDisconnectReason.userDisconnect,
  });
  Future<void> requestDisconnectAll(BleDisconnectReason reason);
  Future<void> dispose();
}
```

`BleConnectionSucceeded` 必须携带已解析的 `logicalDeviceId`、当前 `connectionSessionId` 和面向 UI 的连接摘要；不得携带 Profile、GATT、Router target 或平台设备对象。`BleConnectionFailed` 只携带候选展示标识、阶段和机器可读失败原因；候选在身份确认前没有 `logicalDeviceId`，因此失败不能污染任何既有设备状态。

`BleManagedConnection` 是 Registry 的只读状态投影，至少包含 `logicalDeviceId`、`connectionSessionId`、`BleConnectionState`、可展示名称、最近失败原因和 `isOutputAvailable`。它不等同于 `BleDeviceSession`，也不暴露 `confirmedProfile`。`watchConnections()` 是多设备 UI 的状态来源；单设备 Controller 可以只选择当前绑定 ID 的一项订阅。

#### 6.2.3 建链、替换与输出登记时序

```text
Feature 选择 BleDeviceCandidate
  │ Registry.connectCandidate(candidate, request)
  ▼
Registry 从 Discovery 缓存取得 BleDiscoveredDevice
  │ 创建“候选范围待确认 Manager”（临时 key 仅内部使用）
  ▼
Manager → BleDeviceSession
  │ 连接、discover、必需 GATT 校验、身份读取、唯一确认 Profile
  ▼
BleConfirmedDeviceConnection
  │ Registry → BleLogicalDeviceIdentityResolver
  ▼
确定或恢复 logicalDeviceId
  │ 同一 ID 的旧 Manager：先撤销旧 target/恢复授权并关闭，再绑定新 Manager
  ▼
Registry → Router.registerReadySession(target, profile, transport)
  │ target = logicalDeviceId + 新 connectionSessionId
  ▼
Registry 发布 ready 的 BleManagedConnection 和 BleConnectionSucceeded
```

登记 Router 是 ready 发布的前置条件：若身份解析、旧 Manager 收敛或 `registerReadySession` 失败，Registry 必须让新 Manager 关闭并返回失败，不能出现“UI 已连接但无安全输出域”的状态。Router 注册成功不代表业务已获得控制权；它只说明该 `logicalDeviceId` 已有可供仲裁链路使用的 Session 专属输出路径。

同一 `logicalDeviceId` 的替换按代次串行：后到请求使旧 Manager 的恢复授权失效，先撤销旧 Router target，再关闭旧 Session，最后才允许新 Session 登记 target。不同 ID 的操作互不取消；因此连接设备 B、设备 B 断链或 B 的重连，不得使设备 A 的扫描候选、连接状态、输出域或控制权失效。

#### 6.2.4 断开、失效与恢复

| 事件 | Registry 的处理 | 对其他设备的影响 |
|---|---|---|
| 用户请求断开某个 ID | 使该 Manager 的请求/恢复代次失效，撤销该 ID 的 Router target，再 `requestDisconnect`；完成后从活动注册表移除或投影为 disconnected。 | 无。 |
| 登出 / 控制会话结束 | 依次撤销每个 target、请求各 Manager 断开；不等待某个外设停止包成功才处理下一项。 | 全部目标进入不可用，但清理互相隔离。 |
| Manager 报告 link lost / failed | 立即撤销该 ID 当前 target，发布 reconnecting 或 disconnected；仅该 Manager 可按自己的 request/recovery policy 重新建链。 | 无。 |
| 同 ID 的新候选请求 | 旧 Manager 与其在途恢复结果按操作代次失效；旧 target 先不可用，再接受新候选确认。 | 无。 |
| 新 Session 恢复成功 | 产生新的 `connectionSessionId`，登记新 target，再发布 ready。旧 target 的迟到输出必须被 Router 拒绝。 | 无。 |

Registry 不重放断开前的强度、不恢复 lease，也不把 ready 自动翻译为可输出。输出恢复后仍由 `DeviceSignalControlRegistry` / `SignalControlCoordinator` 按新的有效控制意图重新申请控制权。

#### 6.2.5 内部状态与并发约束

Registry 内部至少维护：共享发现订阅与候选缓存、候选范围待确认操作表、`logicalDeviceId → _ManagedEntry`、每个 Entry 的操作代次，以及 Router target。`_ManagedEntry` 持有单设备 Manager、状态订阅、当前 `connectionSessionId`、当前 target 与本次 request；这些是生命周期资源，不能泄漏给 Feature。

- 同一 `logicalDeviceId` 的所有变更进入同一串行队列或互斥域；旧异步连接、身份解析、重连、关闭完成后必须核对操作代次，迟到结果只做资源清理，不能覆盖新状态。
- 不同 `logicalDeviceId` 不共享连接锁；仅 Scanner/Discovery 的开始、停止与候选缓存共享协调，避免多台设备重复启动平台扫描。
- 待确认 Manager 尚未获得稳定 ID 时，只能由候选 token 管理，并只允许连接创建它时绑定的 `platformDeviceId`；确认失败、取消或超时必须关闭并从待确认表移除，绝不能注册 Router target。确认成功后该 Manager 只可绑定一次 `logicalDeviceId`，不得重新指向其他设备。
- `dispose()` 先停止发现，再使所有操作代次失效、撤销全部 targets、取消状态订阅，最后并发关闭各单设备 Manager；无论某一关闭失败，其他条目仍须继续清理。

#### 6.2.6 Profile 并发连接准入

当前产品规则是：**同一 Profile 同时最多连接一台逻辑设备**。这是一项多设备产品准入策略，不是设备协议能力：它不能写入 `BleDeviceProfile`，因为 Profile 只描述识别、GATT 语义和帧编码；也不能放在 `BleDeviceConnectionManager`，因为单设备 Manager 看不到其他设备。规则由 Registry 持有并可注入：

```dart
abstract interface class BleProfileConnectionPolicy {
  int maxActiveConnections(String profileId);
}
```

当前策略对已注册 Profile 均返回 `1`。将来允许某种设备同时连接两台时，只调整该策略的上限和对应 UI，不修改 Manager、Session 或 Profile。

Registry 按 Profile 维护内部 `ProfileConnectionSlot`。slot 的 owner 是一个候选范围待确认操作或一个已绑定 `logicalDeviceId` 的 Manager；它不向 Feature 暴露：

| slot 状态 | 含义 | 是否占用 Profile 名额 |
|---|---|---|
| `reserved` | 广播候选唯一指向该 Profile，Registry 已允许建链、尚未完成 GATT/身份确认。 | 是。 |
| `ready` | 已确认 Profile、已绑定逻辑设备且 Router target 已登记。 | 是。 |
| `reconnecting` | 该设备暂时断链，但其有效连接请求仍授权自动恢复。 | 是。 |
| `released` | 建链失败、用户断开、登出、请求取消或重连授权结束后已清理。 | 否。 |

准入与释放规则：

1. 候选的 `candidateProfiles` 唯一时，Registry 在创建 Manager **之前**检查该 Profile 的可用 slot。达到上限则直接返回 `BleConnectionFailed(profileConnectionLimitReached)`，不创建第二个 Manager、不连接平台设备。
2. slot 可用时先登记 `reserved`，再开始建链；GATT/Profile/身份任一确认失败、用户取消或超时，都必须关闭 Manager 并释放 slot。
3. 候选可能匹配多个 Profile 时，广播阶段不能可靠预留某一个 slot。允许其进入待确认建链；在 GATT 唯一确认 Profile 后，以原子操作申请该 Profile slot。若已满，立即关闭该 Session，返回 `profileConnectionLimitReached`，不得登记 Router target 或发布 ready。这样最多出现一次短暂的无效物理连接，但不会有两个同 Profile 的 ready 设备。
4. Session 成功确认后，`reserved` 转为 `ready`，并绑定该 `logicalDeviceId` 与 Manager。连接意外中断但 request 仍允许恢复时，slot 转为 `reconnecting`，不能被另一台同 Profile 设备抢占。
5. 只有用户主动断开、登出、候选替换、建链失败、身份解析失败，或重连授权明确结束时，Registry 才撤销 Router target、关闭对应 Manager 并释放 slot。重连成功继续使用原 slot，但产生新的 `connectionSessionId`。
6. 同 Profile 的另一台候选不能通过“替换”抢占 ready/reconnecting 设备；当前产品规则下，调用方必须先断开原设备。对同一逻辑设备的恢复由其既有 Manager/RecoveryCoordinator 完成，不走第二个候选建链。

Profile slot 的检查、预留、确认、释放必须与同一 Profile 的操作代次处于同一串行互斥域，避免两个并发候选都认为名额可用。它与 `logicalDeviceId` 的串行域互补：前者保证跨设备的 Profile 上限，后者保证同一设备的新旧请求不会交错。

#### 6.2.7 实施与测试门槛

实施顺序：先从当前 `BleConnectionManager` 抽出不持有 Discovery 的 `BleDeviceConnectionManager`，再引入 Registry 及身份解析契约，最后让 `ControllerConnectionFlow` 迁移到 Registry。`BleDeviceOutputRouter` 已具备单 target 登记/替换/撤销能力，但业务信号尚未通过 Router 提交，不能将其视为多设备控制已完成。

Registry 至少需要覆盖以下测试后才能替换生产入口：

| 范围 | 必测行为 |
|---|---|
| 发现共享 | 多个 UI 订阅复用一条 Discovery/Scanner；任一订阅取消不提前停止仍被使用的扫描；停止后候选缓存不可用于建链。 |
| 候选与身份 | 过期候选被拒绝；身份确认前不生成逻辑 ID；解析失败关闭 Session 且不登记 target；相同硬件再次连接恢复相同 ID。 |
| 多设备隔离 | A/B 可独立 ready；断开、失败、重连、输出 target 替换均只影响对应 ID。 |
| 同 ID 替换 | 新候选使旧恢复和迟到 ready 失效；旧 target 先不可用，新 target 使用新 `connectionSessionId`。 |
| Profile 准入 | 同 Profile 的唯一候选在 `reserved` / `ready` / `reconnecting` 时均拒绝第二次建链；失败和主动断开释放名额；歧义候选在确认后原子抢占，失败者关闭且不发布 ready；不同 Profile 不互相阻塞。 |
| Router 原子性 | Router 登记失败时不发布 ready；断链/登出/`dispose` 均先撤销 target，且每个 target 恰好撤销一次。 |
| 并发与释放 | 同 ID 操作串行、不同 ID 不互相阻塞；`dispose` 面对关闭异常仍完成全部条目与扫描清理。 |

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

Sender 是已确认设备会话上的输出调度服务：保留一条最新待发送信号、固定周期节流、避免重叠写入，并在断连、会话结束与安全停止时收敛输出。`BleDeviceOutputTransport` 是它依赖的写入契约，不是与 Sender 并列、可由 Feature 接入的组件；当前由 `BleConnectionManager` 实现。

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

### 7.4 设备输出路由器 `BleDeviceOutputRouter`

> **实现状态：部分完成。** Router 已实现，`BleConnectionManager` 已在 Profile Session 确认后登记当前 target，并在主动断开/Session 失败时撤销。当前单设备业务仍由 `BleSignalArbitrator → BleSignalSender` 直接提交；`SignalControlCoordinator` 改为通过 `Router.submit(target, source, signal)` 的业务入口迁移尚待完成。

`BleDeviceOutputRouter` 属于 **BLE Core 的会话路由层**，位于业务协调器和单设备 Sender 之间。它不是 GATT transport：不写 UUID、不编码帧、不仲裁业务来源；它也不是业务 Registry：不解释预设、共振或剧情。它只把“这次获准的逻辑输出应发给哪台已确认设备”变为对正确 Sender 的调用。

```text
SignalControlCoordinator
  │ 已获准的 SignalSource + DeviceSignal
  ▼
BleDeviceOutputRouter.submit(target, source, signal)
  │ logicalDeviceId / 当前 connectionSessionId
  ▼
BleDeviceSession（ready + confirmedProfile）
  ▼
该 Session 专属 BleSignalSender
  ▼
BleDeviceOutputTransport.writeOutput[ForSession](BleDeviceOutput)
```

它维护的每个输出域至少包含：`logicalDeviceId`、当前 `connectionSessionId`、ready `BleDeviceSession`、该 Session 的 `confirmedProfile`、绑定该 Profile 的 `BleSignalSender`，以及可选的账户 `sessionGeneration`。`logicalDeviceId` 是多设备选择和跨重连 UI 上下文的稳定目标；`connectionSessionId` 是当前物理连接代次，必须拒绝旧连接的迟到控制。

建议对业务/Coordinator 暴露的接口如下：

```dart
abstract interface class BleDeviceOutputRouter {
  bool submit(
    BleDeviceOutputTarget target, {
    required SignalSource source,
    required DeviceSignal signal,
  });

  Future<bool> stop(BleDeviceOutputTarget target);
  DeviceOutputAvailability availabilityOf(BleDeviceOutputTarget target);
  Stream<DeviceOutputAvailability> watchAvailability(
    BleDeviceOutputTarget target,
  );
}
```

- `submit` 仅表示“该目标域接受并交给 Sender 调度”，不等待 200ms 节流后的物理写结果；Router 不自行申请或抢占 lease。`source` 仅用于诊断、代次核对与审计，不参与 GATT 编码。
- 目标没有 ready Session、Profile 未确认、目标的 `connectionSessionId` 已过期、或 Sender 未绑定对应 Profile 时，返回 `false` / `unavailable`，绝不回退到其他活动设备。
- Session ready 时，Router 创建或绑定该 Session 专属 Sender，并以 `confirmedProfile` 绑定 encoder；Session 断开、替换、注销或移除时，先令 Sender 停止并解绑，再移除该输出域。
- `stop` 只对目标设备发送安全停止；设备 A 的停止、断连或失权不得影响设备 B。
- Router 最终始终经 `BleDeviceOutputTransport.writeOutput[ForSession]` 输出。它不向业务暴露 `BleDeviceOutput`、Profile、UUID、payload、`BleGattSession` 或平台设备对象。

单设备阶段 Manager 已将当前活动连接登记为唯一 target，从而为现有 UI 保留连接生命周期安全边界；多设备注册表接入后，由 `BleConnectionRegistry` 在 Session ready/replaced/closed 时登记、更新和撤销多个 Router 输出域。Coordinator 改为使用 Router 后，删除 `BleSignalSender.updateSignal(BleSignal)` 的兼容入口，业务统一提交 `target + source + DeviceSignal`。

<br>
<br>

## 8. 旧 OMAO-ONE 兼容与当前接线状态

### 8.1 兼容基线

OMAO-ONE 的五字节线上基线为 `[swing, vibration, durationHi, durationLo, delay]`。`LegacyDualMotorSignalFrameEncoder` 直接实现该协议；普通值、边界、时序、缺失通道和越界输入必须与写死的字节基线逐字节一致，测试期望不得调用旧编码器计算。

### 8.2 当前生产接线

- `bleSignalArbitrator` 构造未绑定的 Sender；Manager 进入 `ready` 后才将已确认的 `activeProfile` 绑定给 Sender。Profile 不再在 Provider 中写死为 OMAO-ONE。
- 控制器、共鸣、Story 仍提交 `BleSignal`；Sender 在边界转换为 `DeviceSignal`，业务层不知晓 Profile、UUID 或帧格式。
- `BleConnectionManager.writeOutput(...)` 已是唯一生产发送出口，且只写 ready `BleDeviceSession` 已确认的端点。没有 Session 时一律拒绝输出；不再复用旧裸连接保留的特征句柄。
- Controller UI 已通过 `discoverDevices(...)` 取得候选并以 `connectCandidate(...)` 建链；OMAO-ONE 与新设备都必须经 `BleDeviceSession` 确认 Profile 后，才可通过 Profile-aware Sender 和 `writeOutput(...)` 输出。

### 8.3 后续迁移顺序

1. 将 Session 内 telemetry 的临时 Manager 投影抽离为 `BleDeviceTelemetryMonitor`；
2. 让 `BleConnectionRequest` 驱动 Session 级重连；
3. 删除旧裸连接和原始 payload 输出分支（输出 fallback 已删除；Telemetry 迁移后删除剩余建链代码）；
4. 引入 Registry 后开放多设备 UI 与按设备路由的 Sender。

详细组件边界、删除门槛与测试清单见本文最后的第 9 节。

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

## 9. 旧裸连接链路的收敛迁移清单

本节记录已完成的旧裸设备收敛：`requestConnect(BleDevice)`、`_discoverAndSetupServices()`、`_resolveProfileForServices()`、`_ConnectionIntent/_recoverLocked()` 与原始 `writePayload(...)` 均已删除；后续设备能力只能接入 Profile Session 路径。

已完成的扫描迁移不在本节重复：`scanDevices()`、`stopScan()`、`_isTargetDevice()` 与 OMAO-ONE 名称前缀兼容回退已经删除。OMAO-ONE 的广播候选以 Profile 配置中的精确名称 `OMAO-ONE` 匹配，不再以厂商 ID `511` 或名称前缀放宽。

### 9.1 旧职责到目标组件的映射

| 旧职责 / 代码 | 目标组件与设计职责 | 当前实现状态 | 删除旧代码的前置条件 |
|---|---|---|---|
| 裸 `requestConnect(BleDevice)` / `connect(BleDevice)` | `BleConnectionManager.connectCandidate(candidate, request)` 是唯一公开建链入口；它只能使用 Discovery 缓存中完整的 `BleDiscoveredDevice`。 | 已删除裸入口；候选建链已被 Controller 使用。 | Device 信息与重连均不得依赖裸 `BleDevice`。 |
| `_discoverAndSetupServices()` 中的连接、服务发现、必需结构与型号读取 | `BleDeviceSession` + `BleGattSession` + `BleDeviceProfileResolver`：Session 建链、发现 GATT、校验必需 service/characteristic/access、读取身份值并唯一确认 Profile。 | 已删除旧实现；候选连接使用新组件。 | 新能力只扩展 Profile/Session。 |
| `_resolveProfileForServices()` 中按扫描缓存/候选顺序解析 Profile | `BleDeviceProfileResolver.matchAdvertisement` 产生候选；`validateGattStructure`、`validateIdentity`、`confirmUnique` 在连接后确认唯一 Profile。 | 已完成；新路径已使用。 | 删除裸入口；不得再保留“单 Profile 即默认接受”或按候选顺序兜底。 |
| `_readDeviceInfo()`、`_handleCharacteristicValue()`、`_deviceInfoSubs`、`_deviceSerialNumber` | **`BleDeviceTelemetryMonitor`** 的目标边界：绑定一个 ready `BleDeviceSession`，按已确认 Profile 中注册的语义角色 read/subscribe，调用 `BleDeviceReadDecoder`，发布中立 `DeviceTelemetry` / `BleDeviceEvent`。 | 已先接入新 Session：Manager 在 Profile 确认后按 role 读/订阅 serial number、battery level、device name、current gear、vibration type、remaining time、control source，并投影既有 `deviceInfoStream`。旧裸连接实现仍待删除。 | 抽离 Monitor/Decoder 后删除旧 `_readDeviceInfo` 与平台特征订阅代码。 |
| `_ConnectionIntent`、`ensureReadyForSignals()`、`_recoverLocked()` 及写失败后旧 GATT 重新发现 | **`BleConnectionRecoveryCoordinator`**：Manager 内部持有，不向 Feature 公开。它保存本次成功候选的 `BleDiscoveredDevice + BleConnectionRequest`，只在 `request.reconnectPolicy == whileRequestIsActive` 时调度新的 `BleDeviceSession`；负责取消、退避、单飞和状态投影。 | 已接入 Manager；`ensureReadyForSignals()` 只查询/委托 Coordinator，旧 intent/recovery 代码已删除。 | 仅保留 Candidate → Session 的恢复测试。 |
| `BleSignalTransport.writePayload(...)`、`writePayloadForSession(...)` 与 Sender 的旧 payload 分支 | `BleDeviceOutputTransport.writeOutput[ForSession](BleDeviceOutput)` 是唯一 Profile 输出契约。`BleSignalSender` 保留 `BleSignal → DeviceSignal` 兼容输入，但始终经 `BleDeviceOutputEncoder` 生成带 Profile/端点的输出。 | 已删除原始 payload API、Sender legacy constructor 与裸连接输出回退。 | 新增 Profile 时只增加 Profile encoder 与 Candidate → Session → Output 回归测试。 |



### 9.2 新增组件边界

#### 9.2.1 `BleDeviceTelemetryMonitor`

它是**会话绑定的 Core 服务**，不是 Feature Provider、数据库服务或协议配置对象。一个 ready `BleDeviceSession` 最多拥有一个 Monitor；Session 关闭、替换或进入 failed 时，Monitor 必须取消全部通知订阅并结束自己的流。

```dart
abstract interface class BleDeviceTelemetryMonitor {
  Stream<DeviceTelemetry> get events;
  Future<void> start(BleDeviceSession session);
  Future<void> close();
}
```

- 输入：ready Session、confirmed Profile、`BleGattSession`，以及由 Manager 提供的同一连接 `GattCommandQueue`。
- read/notify 定位：只使用 `profile.configuration.characteristicFor(role)` 得到的 **service UUID + characteristic UUID**；不按裸 characteristic UUID 查找。
- 解码：每个原始值都必须调用 `BleDeviceReadDecoder.decode(role, rawBytes)`；Monitor 不包含字节长度、字符串编码或数值范围规则。
- 输出：只发布模型无关的 telemetry，例如 serial number、battery level、device name 与控制状态；未知/未注册 role 静默忽略，已注册但非法的值发布结构化 decode failure，不能中断连接。
- Manager：创建、关闭并转发 Monitor 流为既有 `deviceInfoStream`；Controller 仍可先消费该兼容投影，后续设备记录服务直接消费中立 telemetry。

#### 9.2.2 `BleDeviceReadDecoder`

它是纯组件，输入 `BleCharacteristicRole + bytes`，输出 `DeviceTelemetry`、`BleDeviceEvent` 或结构化解码失败。它不持有 GATT、订阅、计时器、数据库、日志策略或 UI 状态。该组件的详细语义见 3.6；当前需要从“设计”落地为真实实现，作为 Monitor 的唯一解码依赖。

#### 9.2.3 重连意图协调 `BleConnectionRecoveryCoordinator`

组件的正式职责、接口、输入输出及测试范围见 [6.1.2 重连意图协调器 `BleConnectionRecoveryCoordinator`](#612-重连意图协调器-bleconnectionrecoverycoordinator)。它已接入候选/Profile Session 路径；本迁移项只约束后续删除旧 `_ConnectionIntent/_recoverLocked` 兼容逻辑的工作，不重复定义组件边界。

### 9.3 迁移实施顺序与删除门槛

1. 实现 `BleDeviceReadDecoder` 与 `BleDeviceTelemetryMonitor`，使新候选连接恢复当前 Controller 所需设备信息流。
2. 将 Manager 的 `deviceInfoStream` 改为 Monitor 的兼容投影，并把设备记录入口改为消费 telemetry；删除旧 `_readDeviceInfo`、`_handleCharacteristicValue` 和平台特征订阅字段。
3. 将遗留裸 `requestConnect(...)` 迁移到候选/Profile Session 路径，再删除 `_ConnectionIntent`、`_recoverLocked`、旧 generation/重连专用字段。
4. 将 `BleSignalSender` 收敛到 `BleDeviceOutputTransport`；删除 `BleSignalTransport` 的生产实现及 Manager 的 `writePayload` 分支。
5. 删除 `requestConnect/connect`、`_discoverAndSetupServices`、`_resolveProfileForServices` 与旧平台特征句柄；将所有剩余单测改为 Candidate → Session → Output 路径。

任一步未完成时，不得以“兼容”为由让新设备回到裸 `BleDevice`、UUID 或原始 payload 接口。

### 9.4 测试迁移清单

表中“迁移前”是旧路径需要继续保护的外部行为；“迁移后”是新组件必须新增或替代的测试。只有迁移后测试通过且旧实现无生产调用时，才能删除旧测试和代码。

| 能力 | 迁移前保留/基线测试 | 迁移后必须完成的测试 | 状态 |
|---|---|---|---|
| 候选建链与严格确认 | OMAO-ONE 帧输出逐字节回归、连接失败会断开清理 | `connectCandidate` 成功/候选过期/必需结构缺失/身份读取失败/身份不匹配/多 Profile 歧义/链接丢失均返回正确 `BleConnectionResult` | 已有主体覆盖；继续维护 |
| 精确广播过滤 | 名称 `OMAO-ONE` 可成为候选 | `OMAO-ONE-TEST`、空名称、厂商数据无关、广播缺服务 UUID 的处理均遵循 `BleDeviceMatchRule`；Scanner、DiscoveryService、Resolver 分层各自覆盖 | 需核对并补足为独立清单项 |
| Telemetry 初读 | 旧路径 serial/battery/deviceName 等 read/notify 行为 | Monitor 只处理注册 role；service+characteristic UUID 成对定位；初读值正确解码；可选特征缺失不失败；未知 role 忽略；非法长度/值域产生 decode failure | 未实现 |
| Telemetry 通知与释放 | 旧 `deviceInfoStream` 合并更新、断开后不再更新 | notify 更新事件顺序；Session close/linkLost/candidate 替换时取消每个订阅一次；旧 Session 的迟到通知不得污染新 Session；Manager 兼容投影保持 UI 所需字段 | 未实现 |
| 自动重连授权 | 旧 `ensureReadyForSignals`、用户断开取消恢复、恢复单飞 | `none` 不重连；`whileRequestIsActive` 按退避完整重连；登出/主动断开/候选替换取消；并发 ensure 复用一个恢复；恢复失败不泄漏旧 ready；恢复后不重放旧强度 | Coordinator 已接入候选/Profile Session 路径；组件级与 Manager 集成测试已覆盖。遗留裸连接尚待收敛。 |
| 输出边界收敛 | Legacy 双电机 `BleDeviceProtocol.encodeSignal` 字节基线 | Sender 对 Legacy、Single Motor 均只调用 `writeOutput[ForSession]`；端点/Profile 不匹配被拒绝；普通包与安全停止包队列语义保持；不存在 `writePayload` 生产调用 | 部分完成，待删除旧分支 |
| 删除旧裸入口 | 旧 `requestConnect` 的外部效果在候选链路中等价 | 静态检索无 `requestConnect/connect(BleDevice)`、`_discoverAndSetupServices`、`_resolveProfileForServices`、`BleSignalTransport.writePayload` 的生产调用；全量 BLE 回归通过 | 未开始 |
