# Device 设备管理

> `lib/features/device/` 以逻辑设备为中心，向业务提供可信的设备身份、产品归属、能力、连接上下文和设备级控制域。Device 职责不包含 BLE 的扫描/GATT/协议实现，或 Controller、Resonance 的具体业务功能。

外部调用参考 [2 业务调用与对外接口说明]


<br>
<br>

## 1 整体架构

### 1.1 职责边界

| 层级 | 负责内容 | Device 不负责的内容 |
| --- | --- | --- |
| BLE | 纯蓝牙底层，扫描、连接生命周期、确认 Profile、硬件身份事实、GATT、帧编码、输出 Router | 业务、历史配置 |
| Device | 逻辑设备身份、产品归属、Profile 到业务能力的映射、**产品到 `ConfigurationScope` 的映射**、连接投影、离线能力上下文、exact target 及设备级控制域 | 不重新解析 GATT、不持有可变连接 Manager、不实现波形/共鸣业务 |
| Controller / Resonance 等业务 | 消费 `DeviceContext`，按能力决定能否展示、编辑或发起业务操作 | 不自行根据广播名称、产品历史或 UI 分支猜测能力 |

关键原则：**业务能力只来自已确认的 Profile，或来自已确认 binding 的缓存；产品历史和扫描名称都不是能力事实。**

以下类型只能存在于 BLE/Core 或 Device 的内部实现，业务 Feature 不要 import 或保存：

- `BleConnectionManager`、`BleManagedConnection`、BLE Registry；
- GATT 特征、Profile 实现、协议编码器和原始 payload；
- 其他 target/session 的输出 handle 或任何可转交的底层授权对象。


<br>

**Device 职责分工**

```text
core/devices
└─ 跨模块、无业务流程的共享设备基础类型

features/device
└─ App 的设备业务边界、状态、连接投影与控制编排
```

core/devices 负责“谁都可以依赖、且不需要 Riverpod/数据库/BLE 业务流程”的稳定基础概念
- 例如：
    - WaveformChannel：swing / vibration 等逻辑通道；
    - 纯值对象、枚举、通用映射或校验规则；
    - 不应依赖 Feature、Provider、数据库或具体页面。
- 它不应该知道：
    - 当前连接了哪台设备；
    - 用户绑定、产品上限、配置作用域；
    - 输出仲裁、会话、BLE manager；
    - Resonance / Controller / Story。

features/device 是设备领域的应用层：
- 负责把底层 BLE 的确认事实转换为业务可用能力。
    - OmaoProductId、DeviceCapability、ConfigurationScope；
    - RuntimeCatalog、DeviceContext、exact target 与同产品冲突；
    - logicalDeviceId + connectionSessionId 的控制 target；
    - DeviceControlManager、grant 和逻辑输出契约；
    - 面向业务 Feature 的只读设备事实和中立控制协议。
- 它可以依赖 core/devices，也可以适配 core/bluetooth 的连接/Profile/输出能力；但不应反向依赖 Resonance、Story 等 Feature 的具体实现。

依赖方向：

```text
features/resonance / controller / story
                ↓
        features/device
                ↓
core/devices + core/bluetooth
```

<br>
<br>

### 1.2 业务流程 

#### 1.2.1 扫描

本节只描述“发现附近候选并交给业务展示”的过程；候选选择、连接、身份确认和运行时目录写入属于后续链路。

```mermaid
flowchart TD
    A["Feature：startDiscovery(productIntent?)"]
    B["DeviceConnectionCoordinator：创建新的 discoverySession<br/>释放旧操作自己的扫描订阅、倒计时和候选引用"]
    C["BLE：按基础 BLE 过滤规则扫描"]
    D["BLE：候选新增 / 更新 / 消失事件"]
    E["Coordinator：规范化为 DeviceDiscoveryCandidate<br/>生成短期 DeviceDiscoveryCandidateRef"]
    F["DeviceConnectionPolicy：去重、排序并决定当前扫描流程状态"]
    G["Coordinator：发布 DeviceDiscovering<br/>candidates = 当前快照"]
    H["Feature：watch deviceConnectionOperationStateProvider<br/>展示候选和扫描进度"]

    A --> B --> C --> D --> E --> F --> G --> H
    D --> E
```

**业务可见流程与预期**

- Feature 只调用 `deviceConnectionActionsProvider.startDiscovery(productIntent: ...)`，并观察 `deviceConnectionOperationStateProvider`。
- 调用成功启动后，业务先收到 `DeviceDiscovering`。其 `candidates` 是可展示的扫描候选，不是已连接设备。
- 未传 `productIntent` 时，扫描所有满足基础 BLE 过滤规则的候选；传入时扫描范围也不改变。产品意图只在后续连接、Profile 确认后校验，不能据扫描名称或广播直接确认。
- 扫描仍在进行且没有候选时，状态保持 `DeviceDiscovering([])`；当前唯一候选会在 Device 规定的等待窗口内保留为扫描状态，窗口结束且条件仍成立时可自动进入连接；多个候选时进入 `DeviceCandidateSelectionRequired(candidates)`，由业务明确选择。自动连接一旦开始，Coordinator 消费并使该候选 ref 失效；业务随后只看到不含 ref 的连接中状态。
- Feature 只能使用候选携带的 `DeviceDiscoveryCandidateRef` 调用 `connectCandidate(ref)`。ref 是本次扫描会话内的短期、不透明引用；不能由平台 ID、MAC、名称或 RSSI 自行构造。
- 新扫描、Device 主动停止 discovery session、扫描快照移除候选、选择窗口到期或 Coordinator 已开始使用该 ref 建立连接时，旧 ref 失效；迟交或重复选择只向本次调用返回 2.4 的动作结果。底层扫描正常结束不等于 discovery session 结束：若仍有候选，Coordinator 会按结束规则立即连接或进入候选选择；无候选时发布 `DeviceDiscoveryCompleted(noCandidates)`。扫描启动失败或异常结束时，业务收到 `DeviceConnectionFailed(scanFailed)`。

扫描阶段不会写 binding、历史记录或 `DeviceConnectionRuntimeCatalog`。`DeviceDiscoveryCandidate` 不表示设备已连接、已确认产品、支持某能力或可控制；只有后续连接成功发布的 `DeviceConnectionCompleted(logicalDeviceId)` 才能作为读取运行时设备事实的入口。

<br>
<br>

#### 1.2.2 连接

本节描述从扫描候选进入连接，到业务获得已确认逻辑设备 ID 的过程。实际 BLE 建链和 Profile 确认由 BLE Registry 完成；Device 只编排流程、执行准入规则并发布业务事实。

```mermaid
flowchart TD
    A["Feature 选择 candidate.ref<br/>或唯一候选自动连接"]
    B["DeviceConnectionCoordinator：校验并消费 ref<br/>发布 DeviceConnecting(attempt)"]
    C["BLE ：连接、服务发现、确认硬件身份与 Profile"]
    D["DeviceConnectionPolicy：连接准入判断"]
    E{"准入通过？"}
    F["Coordinator：必要时断开本次 BLE 连接，发布 DeviceConnectionFailed(reason)"]
    G["DeviceRuntimeReducer + RuntimeCatalog：发布确认运行时事实"]
    H["发布 DeviceConnectionCompleted(logicalDeviceId)"]
    I["Feature：以 logicalDeviceId 查询 Catalog / runtime / target"]
    J["best-effort：写 binding / 连接历史"]

    A --> B --> C --> D --> E
    E -->|"否"| F
    E -->|"是"| G --> H --> I
    G -.-> J
```

**业务可见流程与预期**

- 业务在 `DeviceCandidateSelectionRequired` 分支中，只能将列表项的 `candidate.ref` 传给 `connectCandidate(ref)`。唯一候选的自动连接由 Device 内部发起，业务仍通过同一个操作状态观察进度。
- 选择未被接受时，按 2.4 返回调用结果，不发起 BLE 连接，也不发布操作失败。
- 请求有效时，Coordinator 先从 ref 取得内部连接候选，再消费该 ref 并释放本操作的扫描订阅；操作状态进入 `DeviceConnecting(attempt)`。attempt 只保留展示连接进度所需的信息（如名称），不含 ref。Feature 可展示连接中状态，但它仍不是已确认设备，不能读取能力、构造 target 或发送输出。
- BLE Registry 成功后提供已确认的硬件身份和 Profile。Coordinator 先用 `DeviceProfileFactCatalog` 确认该 Profile 是 Device 支持的产品事实，之后才调用 `DeviceConnectionPolicy.evaluateAdmission()` 判断产品意图和产品并发连接限制，具体规则见 4.3。
- 建链、服务发现或硬件身份/Profile 确认失败时，业务收到 `DeviceConnectionFailed(connectionFailed)` 或 `DeviceConnectionFailed(identityUnconfirmed)`；BLE 已确认但 Device 不支持该 Profile 时收到 `DeviceConnectionFailed(unsupportedProfile)`。产品不匹配或并发超限时，Device 会断开刚建立的链路，再发布对应失败结果；失败不会写 binding、历史或运行时目录。
- 只有准入通过后，Coordinator 才将确认连接事实交给 `DeviceRuntimeReducer`/`DeviceConnectionRuntimeCatalog`。Catalog 发布后，操作状态进入 `DeviceConnectionCompleted(logicalDeviceId)`；该 ID 是本次成功连接的唯一业务结果。随后 Coordinator 才以 best-effort 异步写入已确认 binding 和连接历史；这些持久化副作用失败不撤销 runtime session，也不把连接改为失败。
- Feature 收到完成状态后，再通过 `deviceRuntimeProvider(logicalDeviceId)`、Catalog 或 `deviceTargetProvider(logicalDeviceId)` 读取当前运行时事实。完成状态不等于已取得输出授权。

`DeviceConnectionCompleted` 只携带稳定逻辑 ID，不重复携带候选字段、BLE 平台 ID、Profile、遥测或控制对象。这样，扫描候选、连接流程状态和已确认运行时设备始终是三类不同可信度的数据。

<br>
<br>

#### 1.2.3 主动断连

主动断连由业务 Feature 显式发起：例如用户在设备页选择“断开”。入口是 `DeviceConnectionActions.disconnect(logicalDeviceId)`，因此“是否在此刻断开”是调用方的产品决策；Coordinator 不自行发起断连。

收到该明确请求后，Coordinator 从当前 `DeviceConnectionRuntimeCatalog` 捕获该逻辑设备的 exact session key（`logicalDeviceId + connectionSessionId`），并执行下述技术性会话清理协议。该协议不属于产品 owner 仲裁：它的职责是无论当前 owner 是谁，都以相同顺序撤销输出并请求 BLE 断开；Coordinator 不创建控制 target。

```mermaid
sequenceDiagram
    participant F as Feature
    participant C as ConnectionCoordinator
    participant M as DeviceControlManager
    participant R as BLE Registry
    participant S as RuntimeCatalog

    F->>C: disconnect(logicalDeviceId)
    C->>M: terminateExactSession(logicalDeviceId, sessionId)
    M->>M: 关闭提交闸门、撤销 grant、尽力 stop
    M-->>C: stopped / alreadyInactive / targetUnavailable / safetyStopFailed
    C->>R: requestDisconnect(expected target, userDisconnect)
    R-->>C: request accepted
    R-->>C: watchConnections() 确认已断开
    C->>S: RuntimeConnectionDisconnected(exact session, reason)
```

- `terminateExactSession` 必须先于 `requestDisconnect` 调用；它先同步关闭该 exact session 的提交闸门并使所有旧 grant 失效，再异步尽力停止已输出信号。停止过程不能继续接受 `submit`。
- `terminateExactSession` 的 `safetyStopFailed` **不阻止** Coordinator 请求 Registry 断开：链路不可靠时无法确认停止命令送达，继续保留连接也不能恢复安全控制。`targetUnavailable` 同样不阻止断连请求；两者都已关闭旧 grant 的提交闸门，其中前者还作为撤销原因锁住该 session。
- 槽位未知、已销毁、已断开或 session 已旧时，`terminateExactSession` 返回 `alreadyInactive`。这是正常的幂等结果；它绝不能操作同一 `logicalDeviceId` 的新 session。
- Coordinator 向 Registry 发起的内部请求必须同时携带捕获的 `logicalDeviceId + connectionSessionId`，并由 Registry 在执行前比对当前 entry。已换成新 session 时请求按 `alreadyInactive` 完成，绝不能按同一 `logicalDeviceId` 误断新 session。
- Registry 接受断开请求后，`disconnect()` 的 `Future` 可以完成；这不等于链路已实际断开。只有 `watchConnections()` 观察到确认断开后，Coordinator 才归约 `RuntimeConnectionDisconnected` 并从运行时目录移除该 exact session。
- 若 `requestDisconnect` 本身失败或被拒绝，Coordinator 不得伪造已断开事件，也不得移除 RuntimeCatalog 条目；`disconnect()` 以错误完成。由于 Manager 已撤销旧 grant，该 session 保持关闸，允许重试断开。若发生安全停止失败，按 5.1 只允许新物理连接的 session 重新申请输出。
- 意外断连不经过本入口：BLE 输出 target 的 invalidated 事件交给 Manager 使用相同的撤销/尽力停止语义处理，Coordinator 再通过 `watchConnections()` 更新 RuntimeCatalog。连接准入失败后的清理同样是 Coordinator 的内部处理，不是对 Feature 暴露的主动断连动作。

这里的 owner 仲裁只在仍可控制的 target 上申请/交接输出时由 5.3 执行；已发起的主动断连不询问仲裁 Policy，也不因某个 owner 而改变清理顺序。

当前设计未定义“因页面退出、最后一个 grant 释放或产品冲突而自动断开”的规则；若需要这类能力，应由相应业务 Feature 或单独的连接保活 Policy 明确发起同一个 `disconnect(logicalDeviceId)` 动作。

<br>
<br>

#### 1.2.4 设备控制

设备控制从已确认的运行时连接开始，不以“当前设备”、历史 binding 或扫描候选直接发送数据。每个业务 Feature 必须明确选择一个 `logicalDeviceId`，先取得该设备当前会话的 exact target，再针对自己的稳定 owner 申请输出授权。

```mermaid
flowchart TD
    A["Feature：决定要控制的 logicalDeviceId"]
    B["deviceTargetProvider(logicalDeviceId)"]
    C{"DeviceTargetAvailable？"}
    D["展示不可用原因；不发送输出"]
    E["Feature：requestOutput(target, owner, requestId)"]
    F["DeviceControlManager：校验 exact session 与输出槽位"]
    G["DeviceOutputArbitrationPolicy：决定授权 / 拒绝 / 交接"]
    H{"获得 grant？"}
    I["DeviceOutputRejected(reason)"]
    J["DeviceOutputGrant：提交 DeviceSignalFrame"]
    K["Manager：校验 grant、能力和帧，再映射至已确认 Profile"]
    L["Feature：结束时 releaseOutput(grant)"]
    M["会话失效 / 被接管：撤销旧 grant"]

    A --> B --> C
    C -->|否| D
    C -->|是| E --> F --> G --> H
    H -->|否| I
    H -->|是| J --> K --> L
    J -.生命周期变化.-> M
```

**业务可见流程与预期**

- Feature 通过 `deviceTargetProvider(logicalDeviceId)` 获取 `DeviceTargetAvailable.target`。找不到设备、session 已变化、连接异常或设备不可用等都会返回 `DeviceTargetUnavailable`。
- Feature 调用 `deviceControlActionsProvider.requestOutput(target: target, owner: ..., requestId: ...)`。owner 是稳定的业务来源 `DeviceOutputOwner`；返回的申请句柄可在交接等待期间取消。
- Device 仅在 target 仍是当前 ready 会话、输出控制槽位已建立且仲裁允许时，返回 `DeviceOutputGranted(grant)`。同一次仍有效的请求遇到可恢复的停止交接时等待收敛，重新验证后获批或返回明确拒绝；断连、冲突和停止失败按具体原因处理。业务立即显示申请中，获批后才显示控制已开启。
- 获得 grant 后，Feature 只能经 `grant.output.submit(DeviceSignalFrame)` 或 `submitIdle()` 提交逻辑控制帧。每次提交仍会校验授权代次、会话、能力和帧值域；一次授权不保证后续连接仍有效。
- Feature 自己的控制结束、页面销毁或业务主动停止时必须调用 `releaseOutput(grant)`。释放输出不等于断开设备；是否调用 1.2.3 的 `disconnect(logicalDeviceId)` 仍由业务 Feature 单独决定。
- owner 被仲裁接管、设备断开、输出能力降级或同一逻辑设备重连时，旧 grant 会被撤销。**持有 grant 的来源协调器**内部订阅该 exact target 的 raw 状态并核验自己的 grant；收到 `transitioning` / `revoked` / `unavailable` 或 grant 标识失配后，立即停止本地生产者、丢弃旧 grant，并将结果转换为本来源的 `preempted` / `unavailable` 状态。旧 grant 不会自动转移到新 target；只有业务仍需要输出时，才重新读取 `deviceTargetProvider(logicalDeviceId)` 并重新申请输出。

`deviceOutputControlStateProvider(target)` 是 Device composition 与来源协调器内部的 raw 撤销通知通道，不能用作设备选择器，也不表示设备已经输出成功。页面、Controller notifier 和其他业务层不得 `ref.watch` / `ref.listen` 它；它们只消费自己的来源状态。`grant.output.submit(...)` 返回的类型化拒绝只是漏订阅、竞态或已撤销后的最后安全闸门，不是正常撤销通知机制。2.5 定义具体的 Provider、grant 与提交结果；5.1、5.2、5.3 分别定义 Manager 的安全清理、Profile 输出适配与 owner 仲裁实现。Device 不实现 Story 的进入条件、页面路由或“恢复之前模式”等 Feature 私有产品流程，只提供统一的目标、授权和撤销契约。

**Manager 内部的等待申请选择**

以下是 `DeviceControlManager` 的内部队列与仲裁实现，不属于 Feature 调用契约。业务不得根据队列顺序、来源优先级、同优先级的比较方式或预估获批时机编排操作；这些规则变更时，业务仍只消费自己申请的最终结果和 exact-session 状态流。

- 每个 exact target 独立维护等待申请；同一输出来源只保留该 target 上最新仍有效的 request，后到 request 使同来源较早的等待 request 失效。
- 来源优先级当前为 `story > preset = resonance`；相同优先级的不同来源按 request 到达 Device 的先后比较，后到 request 优先。
- 一次停止或交接收敛后，Manager 只选择当前最高优先级且仍有效的一个 request，以当时最新 target 状态重新执行 Policy；该 request 获批、明确拒绝或再次进入必要交接后，才继续处理其余仍有效 request。
- 已取消、已被同来源新 request 替代、session 不匹配或来源已销毁的 request 不参与选择，也不得获得迟到 grant。

<br>
<br>

### 1.3 状态同步

Device 的状态是由 Coordinator 将 BLE 事实规范化后的业务状态，业务能知道一次扫描/连接操作的结论、已确认设备当前是否仍可用；但不接触 GATT、平台异常对象或 Registry 内部状态。

状态分为四个彼此独立的平面，不能相互替代：

| 平面 | 唯一写入者 | 对外读取 | 生命周期 | 表达什么 |
| --- | --- | --- | --- | --- |
| 操作状态 | `DeviceConnectionCoordinator` | `deviceConnectionOperationStateProvider` | 一次扫描或连接操作 | 候选、连接进度、操作成功/失败、扫描正常完成。 |
| 运行时目录 | Coordinator → `DeviceRuntimeReducer` → `DeviceConnectionRuntimeCatalog` | Catalog、`deviceRuntimeProvider(id)`、`deviceTargetProvider(id)` | 已准入的 exact session | 当前仍存在的连接事实和是否可输出。目录不保留已断开的设备。 |
| 生命周期结论 | Coordinator → 同一 Runtime Reducer/Catalog 的有界终态投影 | `deviceConnectionAvailabilityProvider(id)` | 最近一次已知 exact session，直至下一次确认连接、5 分钟到期或被容量淘汰（见 4.2） | 已断开/不可用的业务原因。 |
| 输出控制状态 | `DeviceControlManager` | `deviceOutputControlStateProvider(exact target)` | 一个 exact target 上的授权代次 | 某个 owner 是否持有当前输出权、正在交接、已撤销或已不可用。 |

<br>
<br>

#### 1.3.1 统一事实流与单写入规则

```mermaid
flowchart LR
    B1["BLE discovery events\n候选 / completed / failed"]
    B2["BLE watchConnections()\nexact session snapshot"]
    B4["BLE telemetry delivery lease\nscope + exact session + revision + delta"]
    B3["BLE target invalidated\n或 adapter unavailable"]
    C["DeviceConnectionCoordinator\n校验 lease、discoverySession、\nlogicalDeviceId + connectionSessionId"]
    P["DeviceConnectionPolicy\n纯决策"]
    O["操作状态 Provider\nDiscovering / Connecting / Failed / Completed"]
    R["Runtime event\nReducer"]
    S["DeviceConnectionRuntimeCatalog\n在线目录 + 有界终态投影"]
    T["DeviceTelemetryStore\n按字段序号合并"]
    M["DeviceControlManager\nexact target 授权 / 撤销"]
    F["Feature\n显式 logicalDeviceId 读取"]

    B1 --> C --> P --> O --> F
    B2 --> C --> R --> S --> F
    B4 --> C --> T
    B3 --> C
    C --> R
    S --> M --> F
    B3 --> M
```

- Coordinator 是 BLE 到 Device 的唯一订阅和规范化位置；Feature、Reducer、RuntimeCatalog、Repository 都不得直接订阅 BLE 流。
- Policy 只从候选、已确认 Profile、运行时摘要和 `scanEnded` 得出决定，不写 Catalog、不停止 BLE、不发布 Provider。
- Coordinator 只把已通过准入、且 Registry 当前仍报告为 active 的 `logicalDeviceId + connectionSessionId` 加入 `acceptedSessionKeys`；同时由本次 `RuntimeConnectionConfirmed` 将初次的 `productIntent` 冻结在 Catalog 的内部 exact-session entry 中。会话被终止或被更大 session 替换时同步移除旧 key；未准入、已取消或旧 discovery session 产生的连接/断开事实只做清理，不能进入 RuntimeCatalog。
- 所有运行时写入经 `DeviceRuntimeReducer` 完成；Reducer 必须按 exact session 幂等。旧 session 的 ready、断开、遥测或失败事件都不得覆盖/删除新 session。
- BLE stream 不应向 Device 泄漏 `addError`。Registry 必须把可预期扫描终态转换为 `BleDiscoveryEvent`；Coordinator 的订阅仍应设置兜底 `onError`，将违反契约的异常记录诊断并归约为安全失败，不能让业务永久停在旧状态。

<br>
<br>

#### 1.3.2 扫描操作状态机

```mermaid
stateDiagram-v2
    [*] --> ScanIdle
    ScanIdle --> Discovering: startDiscovery
    Discovering --> Discovering: candidates 更新 / KeepDiscovering
    Discovering --> CandidateSelection: RequireCandidateSelection
    CandidateSelection --> DiscoveryCompleted: 选择窗口到期 selectionExpired
    CandidateSelection --> ScanIdle: 当前句柄取消
    CandidateSelection --> Discovering: 新扫描替换
    Discovering --> DiscoveryCompleted: 正常结束且无候选
    Discovering --> ScanFailed: discovery failure
    Discovering --> ConnectionHandoff: 自动连接（有效 ref）
    CandidateSelection --> ConnectionHandoff: connectCandidate(有效 ref)
    ConnectionHandoff --> ScanIdle: 消费 ref、释放本操作的扫描订阅
    DiscoveryCompleted --> ScanIdle: reset / 新扫描
    ScanFailed --> ScanIdle: reset / 新扫描
```

扫描子状态机只消费 discovery session 的 BLE 事实，并且只负责产生候选/ref 或向连接子状态机交接：

| BLE 事实 | Coordinator 规范化 | 业务可见结果 |
| --- | --- | --- |
| `BleDiscoveryCandidates` | 更新当前候选快照和 session-bound ref，再执行 Policy | `DeviceDiscovering`、候选选择或内部自动连接。 |
| `BleDiscoveryCompleted(completed/timedOut)` | 用最后候选快照执行 `evaluateDiscovery(scanEnded: true)` | 无候选为 `DeviceDiscoveryCompleted(noCandidates)`；一个候选立即连接；多个候选进入选择。 |
| `BleDiscoveryFailed(...)` | 取消 timer、作废 ref、结束扫描子状态机 | `DeviceConnectionFailed(...)`。 |
| 当前操作主动停止或取消选择 | 作废本次扫描会话 | 发布 `Idle`。新扫描替换旧操作时直接发布新操作的 `DeviceDiscovering([])`。只读观察者取消订阅不影响操作。 |

`ConnectionHandoff` 不是业务可见的连接成功状态：Coordinator 在交接中消费 ref、释放本操作的扫描订阅，并将内部候选交给下列连接子状态机。无效 ref 按 2.4 返回给本次调用，当前流程继续。`completed` 只能代表底层扫描自然结束；适配器关闭、权限撤销、系统强制停止等导致扫描终止，必须由 BLE 显式报告为失败/不可用，不能伪装为 `completed`。该 BLE 契约与第 8.1 节同步实现。

<br>
<br>

#### 1.3.3 连接操作状态机

```mermaid
stateDiagram-v2
    [*] --> ConnectIdle
    ConnectIdle --> Connecting: ConnectionHandoff(有效内部候选)
    Connecting --> ConnectionCompleted: 身份/Profile 确认 + 准入 + Catalog 已发布
    Connecting --> ConnectionFailed: 建链 / 身份 / Profile / Policy failure
    Connecting --> ConnectIdle: session 取消；迟到成功链路仅清理
    ConnectionCompleted --> ConnectIdle: reset / 下一次操作
    ConnectionFailed --> ConnectIdle: reset / 下一次操作
```

连接子状态机只消费一次连接尝试的 Registry 结果。它不再读取扫描候选列表，也不能重新使用已经消费的 ref：

- 开始时发布 `DeviceConnecting(attempt)`；attempt 只含展示信息。
- 身份/Profile 未确认、Profile 不支持、产品意图不匹配、并发准入拒绝或建链失败时，清理本次新链路并发布相应 `DeviceConnectionFailed(reason)`。
- 只有 `RuntimeConnectionConfirmed` 经 Reducer 发布到 RuntimeCatalog 后，才发布 `DeviceConnectionCompleted(logicalDeviceId)`；binding/历史写入在此之后 best-effort 执行。
- 连接操作的 `Completed` / `Failed` 是一次动作的结论；已准入设备后续的重连、断开不回写此状态机，而由 1.3.4 的运行时连接生命周期处理。

<br>
<br>

#### 1.3.4 已准入连接的生命周期与可用性投影

运行时目录只从 BLE 已确认连接进入，初始状态必须是 `ready`。意外断链后的自动恢复保留的是同一**逻辑连接意图**（相同 `logicalDeviceId` 和已确认产品事实），不是同一 exact session：每次重新建立物理/GATT 连接，BLE Registry 都签发新的对外 `connectionSessionId`，旧 target 与旧 grant 一律失效。

Device 所见的 `connectionSessionId` 是 BLE Registry 签发的、同一 `logicalDeviceId` 下严格递增的对外 session 身份，不是 `BleConnectionManager` 的局部 transport 计数。即使手动断开后创建新 Manager，或 Registry 重建后移交/重新连接同一逻辑设备，新 Manager 内部计数从 `1` 重启也不得导致 Device 收到旧的 session 值。Registry 重建若仍保留 Device、Router 或输出停止状态，必须移交 session 分配进度；不能完整移交时，必须先终止旧 physical session，随后新连接签发更大的新 session。故 `(logicalDeviceId, connectionSessionId)` 在当前 Device runtime scope 内始终唯一地表示一次 exact physical session。

target、grant 及其会话引用仅在进程内使用，不得持久化或从 binding 恢复。完整进程重启后这些引用均已消失。Catalog 中尚保留的终态项仍是 reducer 的防乱序 fence：没有当前目录项时，`RuntimeConnectionConfirmed` 的 session 小于或等于终态 session 均视为陈旧；只有更大的 session 才能清除旧终态并进入目录。终态被 TTL 或容量淘汰后，Coordinator 同样只能在 Registry 当前 active exact session 与 `acceptedSessionKeys` 都匹配时发送新的 confirmed 事件，不能以历史 binding 或迟到回调重建目录。

验收场景：保留旧 target 和 grant，断开并清空 Catalog 后以新 Manager 重连同一设备；即使两个 Manager 的内部 transport session 都是 `1`，Registry 对外 session 也必须递增。新连接必须成功准入并创建新输出槽位；旧 target 申请授权、旧 grant 提交帧或停止输出仍须被拒绝，迟到的旧断开或 ready 事件也不得移除、锁住或复活新 session。另覆盖同一 Manager 的恢复替换：新对外 session 必须更大，并使旧 target/grant 失效。

```mermaid
stateDiagram-v2
    [*] --> NotInRuntime
    NotInRuntime --> Ready: RuntimeConnectionConfirmed(exact session)
    Ready --> Reconnecting: link lost / output invalidated，且 BLE 授权恢复
    Reconnecting --> Ready: 恢复成功，确认新的 connectionSessionId
    Ready --> Disconnecting: Feature 明确 disconnect
    Reconnecting --> Disconnecting: Feature 明确 disconnect
    Ready --> NotInRuntime: 确认终止
    Reconnecting --> NotInRuntime: 恢复耗尽 / 确认终止
    Disconnecting --> NotInRuntime: watchConnections 确认断开
    NotInRuntime --> Ready: 初次连接或恢复后的新 session 准入
```

同步规则如下：

- Registry 的 `watchConnections()` 是连接真相源；`requestDisconnect()` 完成、Manager 回调、输出停止结果都不是“已断开”的依据。
- Coordinator 为每个已准入 `logicalDeviceId` 保留当前 accepted session 及其已确认产品事实；Catalog 的对应内部 entry 还冻结该连接意图的 `admissionProductIntent`（可以为 `null`，表示初次连接未限制产品）。它是恢复准入的唯一来源，不在 `DeviceRuntimeSnapshot`、binding 或对外 Provider 中暴露。`ready`、`reconnecting`、`disconnecting` 仅在快照仍匹配当前 exact session 时发送 `RuntimeConnectionStateUpdated`；输出 target invalidated 时必须同步将 `isOutputAvailable` 置为 `false`，并以该 exact session 的不可逆输出失效闸门钳制后续快照：同一 session 的迟到 ready / output-available 不能再将它改回 `true`。
- 若该逻辑连接意图处于 `reconnecting`，Registry 随后出现同一 `logicalDeviceId` 的更大 ready session，`watchConnections()` 只触发 Coordinator 启动该 session 的内部重新准入；它本身绝不写 Catalog。
  - Coordinator 先令 `DeviceControlManager` 关闭旧 target 的提交闸门，并向 `deviceOutputControlStateProvider(oldTarget)` 发布 `revoked(sessionReplaced)` / `unavailable`；持有旧 grant 的 Feature 据此暂停本地信号灯、播放或其他生产者。
  - 随后 Coordinator 取得该新 session 已确认的 identity/Profile，重新校验支持性和准入（同一逻辑设备替换自身不重复占用产品名额），并仅在 4.1.3 的准入提交中发送一次新的 `RuntimeConnectionConfirmed` 原子替换 Catalog 条目。
  - 提交成功后立即清理该 logicalDeviceId 的全部旧 session 遥测（6.3），不等待旧 session 的 disconnected。Catalog 与 `deviceTargetProvider(logicalDeviceId)` 随之提供新 target；业务若仍需要输出，必须显式重新申请新 grant。它不是新的业务扫描/连接操作，不重新发布 `DeviceConnectionCompleted`。
- 若当前条目仍为 `ready` 却收到同一 ID 的更大 ready session，则视为 Registry 漏报“旧 session 已进入 reconnecting”的顺序冲突：保留旧 ready 条目，记录诊断，并以新 session 的 exact key 请求 Registry 断开；不得构造 `_RecoveryReplacementAdmission` 或替换 Catalog。
- 若当前条目为 `disconnecting` 却收到同一 ID 的更大 ready session，则视为主动断连与恢复竞争：保留旧 disconnecting 条目，记录诊断，并以新 session 的 exact key 请求 Registry 断开；不得复活连接、重开输出、构造 `_RecoveryReplacementAdmission` 或发布新的操作完成状态。
- Registry 明确报告当前 exact session 终止，或完整快照中已无该 session 且没有上述恢复替换时，Coordinator 按 4.1.4 发送带终止原因的 `RuntimeConnectionDisconnected`。Reducer 必须在同一次归约中删除目录项，并写入该 session 的有界终态投影；该终态在保留期内同时是拒绝旧 confirmed 的 session fence，旧 session 的终止不得删除或覆盖新 session。
- 下一次相同逻辑设备成功 `RuntimeConnectionConfirmed` 时，没有当前目录项的 Reducer 拒绝小于或等于仍保留终态 session 的 confirmed；Registry 签发的更大值才能原子写入目录并清除旧终态投影。仍有目录项时，替换规则保持不变：仅 `reconnecting` 中严格更大的 session 可以替换，等值 confirmed 仅是同一 exact session 的幂等重复。这样 `deviceConnectionAvailabilityProvider(logicalDeviceId)` 会从旧 session 的 `Unavailable` 直接切换为新连接的 `Available`，不会短暂把新连接解释成旧断链。

`DeviceConnectionAvailability` 是对上述状态机的只读业务投影，不是第二套连接状态，也不保留离线 binding 或自动重连依据。

<br>
<br>

#### 1.3.5 输出控制状态机与撤销同步

输出控制是连接生命周期之上的独立状态机。`DeviceConnectionRuntimeCatalog` 只回答当前 session 是否具备构造 target 的条件；它不记录 owner、grant 或仲裁交接。`DeviceControlManager` 是每个 exact target 输出控制状态的唯一写入者，Feature 只能订阅其只读投影并通过 `requestOutput` / `releaseOutput` 请求变更。

```mermaid
stateDiagram-v2
    [*] --> Unavailable
    Unavailable --> Idle: target 成为当前 ready + outputAvailable
    Idle --> Transitioning: requestOutput(owner, requestId)
    Transitioning --> Granted: 仲裁允许，创建 grant(generation)
    Transitioning --> Idle: 首次授权取消或主动释放停止成功
    Granted --> Transitioning: 允许接管或同一 owner 重新申请
    Transitioning --> Revoked: 旧 grant 已关闭提交闸门
    Revoked --> Granted: 签发新 grant 并发布其标识
    Granted --> Transitioning: releaseOutput(当前 grant)
    Transitioning --> Unavailable: release stop targetUnavailable
    Granted --> Revoked: target invalidated / 连接降级 / session 替换
    Revoked --> Unavailable: exact target 不再是当前可用 session
    Idle --> Unavailable: target invalidated / 连接降级 / session 替换
```

同步与责任边界：

**目标设计：控制事实回传。** `transitioning` 表示该 exact target 的交接正在进行，区别于断连、输出失效和安全停止失败。持有 grant 的业务即使暂时无法通过 target 可用性投影重新取得 target，也须继续订阅原 grant 的 exact target 状态；不得以投影暂时缺失推断 grant 已撤销或已获批。Device 发布递增 revision 和当前 grant 标识；业务依据匹配结果停止自身生产者并更新 UI，不向其他业务发停止或接管命令。`granted` 是授权事实，不证明外设已实际动作。

**新旧 owner 的接管职责：**新 owner 发起申请后，由 Device Policy 决定是否允许接管。允许时，Device 先关闭旧 grant 提交闸门并发布交接状态，再负责安全停止；停止成功并重新核对申请、session 和 Policy 后，由 Device 签发新 grant。旧 owner 从 Device 状态流发现自己的 grant 进入交接、被撤销、不可用或标识不再匹配时，只停止本地计时器、帧生产和输出绑定并丢弃旧 grant；不得为了给新 owner 让位主动 `releaseOutput` 或再次向外设发送停止。其中 grantRevoked / targetUnavailable 的提交拒绝是漏通知或竞态下的最后防线，同样要求停止旧生产者；invalidFrame / unsupportedChannel 仅拒绝当前帧，不表示授权撤销，见共同控制约束。

这是接管场景的约束：旧 owner 因自身用户操作或业务结束而主动停止时，仍须释放自己有效的 grant，Device 负责释放所需的安全停止；当前有效 owner 暂停输出但保留授权时，可按契约提交 idle。idle 已在途时 Device 必须将其与接管停止排序，确保旧停止不能影响新 grant。业务可以请求释放或 idle，实际安全停止及新 grant 的签发均由 Device 统一负责。

- Feature 先读取 `deviceTargetProvider(logicalDeviceId)`，只有可用 target 才能以该 exact session 调用 `requestOutput` 并订阅同一身份的状态；该身份不授予输出权限，也不替代 grant。
- `DeviceControlManager` 在仲裁、释放、target invalidated、Coordinator 主动终止或 Coordinator 下达产品冲突互锁时，先同步关闭旧 grant 的提交闸门，再发布 `DeviceOutputControlState`。其中 target invalidated 会将该 exact target 锁为本 session 的不可逆 `unavailable`；产品冲突则以可解除的 `revoked(productConflict)` fence 保留槽位。同一 session 的迟到 ready 不得重建槽位或恢复授权。故状态通知与后续 `submit` 都不会允许已撤销 grant 继续输出。
- `deviceControlActionsProvider.requestOutput` 不信任先前一次 target 查询：在把请求交给 Manager 前，Device composition 重新核对 target 仍是 Catalog 当前的 ready、`isOutputAvailable == true` exact session；Manager 随后在自己的串行槽位中重新核对输出域仍 ready、提交闸门未关闭。连接或输出失效固定为 Manager 先关闸、Coordinator 后更新 Catalog，因此两次校验之间发生失效也不会签发可提交的 grant。
- 持有 grant 的**来源协调器**必须通过内部 `watchOutputState(grant.target)` 订阅 raw 状态。首个值是原子订阅得到的当前快照，不得先 `stateOf()` 再订阅；协调器从首个快照开始检查 `state.isActive(grant)`，以后每个递增 revision 都重新检查。只有匹配才可启动或继续该 grant 的生产者；失配时停止该 grant 绑定的生产者、丢弃它，并向业务发布本来源的失权状态。旧订阅的迟到清理只能作用于它捕获的 grant。
- 周期性生产者（例如波形播放器）收到 `revoked`、`unavailable`，或一次 `submit` 返回 `grantRevoked` / `targetUnavailable` 时，必须立即停止定时任务、清除输出绑定和播放登记，并丢弃 held grant；不得继续按 tick 重试旧 grant。后续仍需输出时，只能重新读取 `deviceTargetProvider(logicalDeviceId)` 并申请新 grant。
- `DeviceOutputControlState` 是 target 级投影，不自动把旧 grant 转给同一 owner 或新 session。Feature 若仍需输出，必须重新读取 `deviceTargetProvider(logicalDeviceId)`，取得新 target 后重新 `requestOutput`。
- `grant.output.submit()` 的类型化拒绝是最后一道竞态防线：即使 Feature 漏掉、晚于或尚未来得及处理订阅通知，也绝不能让旧 grant 写入 BLE。

时序与链路：

- 与连接状态的顺序固定为：连接进入 `reconnecting` / `disconnecting`、输出能力降级、target invalidated、exact session 终止或新出现的产品冲突 → Manager 关闭提交闸门并发布撤销/不可用 → Feature 停止生产 → Coordinator 更新 RuntimeCatalog 的输出可用性或删除 session。这样，控制状态从不比连接事实滞后到仍可提交输出。
- `productConflict` 在正常路径应被 4.3 的 admission reservation 消除；它仍是 Catalog 的防御性安全状态，而非仅供页面展示。
- Coordinator 是 Catalog 的唯一发布者：每次准备发布 reducer 的 next state 时，必须按 6.4 的产品上限规则比较前后 Catalog 的同产品冲突 exact-session 集合。同一快照下，该产品所有条目的 target 与 Context 使用同一冲突判定。
  - 若有 session **进入** 冲突集合，Coordinator 先调用 Manager 的内部 `setProductConflictFence(keys, active: true)` 覆盖该产品所有冲突 session；Manager 在任何异步停止前同步关闭每个闸门、撤销 grant、发布 `revoked(productConflict)`，随后尽力停止输出。仅完成这一步后才发布使 `deviceTargetProvider` 返回 `productConflict` 的 Catalog 快照。
  - 当 session **离开** 冲突集合时顺序相反：Coordinator 先发布已无冲突的 Catalog 快照，再**只调用一次** `setProductConflictFence(keys, active: false)`。这不是“仅当已停止成功才尝试解锁”的命令，而是记录“Catalog 已不再要求该 fence”的期望：若对应 stop 已成功收敛、session/槽位仍精确匹配且不存在 `targetInvalidated` 或 `safetyStopFailed` 锁，Manager 立即解除 fence，恢复为可申请的 `idle`；若 stop 仍 pending，Manager 必须保留 fence，并在**同一次** stop 成功 completion 中自动复核这个已记录的期望并解除，无需也不得要求 Coordinator 再次调用 `active: false`。若期间冲突重新进入，新的 `active: true` 覆盖该解除期望；若安全停止失败，则保留 `revoked(safetyStopFailed)`，即使 Catalog 的产品冲突已经解除也不得重新授权。它绝不恢复旧 grant，也不自动签发新 grant。

<br>
<br>

#### 1.3.6 原因映射与异常隔离

Device 只传播业务可行动的稳定原因，不传播 `PlatformException`、插件消息、GATT 状态码或堆栈。BLE 保留原始异常用于日志和诊断；Coordinator 负责做如下映射：

| BLE / Registry 事实 | Device 操作或生命周期原因 | 业务动作 |
| --- | --- | --- |
| `BleDiscoveryFailed(startFailed)` 或 `BleDiscoveryFailed(scanFailed)` | `DeviceConnectionFailed(scanFailed)` | 展示“扫描失败，请重试”并提供重新扫描入口。 |
| 扫描自然结束、deadline | 非失败终态 | 按 Policy 连接、选择或显示无候选。 |
| 连接、服务发现、身份确认失败 | `identityUnconfirmed` 或 `connectionFailed` | 停止连接中 UI；允许重新扫描/重试。 |
| 已准入链路丢失且将恢复 | `DeviceConnectionAvailable(runtime: reconnecting)` | 立即停止输出生产；等待 ready 或终止。 |
| 恢复耗尽、适配器不可用、连接已确认终止 | `DeviceConnectionUnavailable(reason)` | 停止本地业务、隐藏/禁用 target，并按需要提示重新连接。 |
| 主动断开确认 | `DeviceConnectionUnavailable(userDisconnected)` | 作为正常用户动作收尾，不提示“连接异常”。 |

原始异常、重复事件、未知事件和清理失败均必须被记录，但不能阻塞状态收敛：最坏情况下应将当前操作归约为失败，或将已准入 session 归约为 `Unavailable(unknown)`；绝不继续保留 `ready` target。

<br>
<br>

#### 1.3.7 顺序、竞态与恢复不变式

- **终态优先且仅一次**：一个 discovery session 只能产生一个正常完成或失败终态；终态后关闭其流。timer、底层 `onDone` 和 `onError` 通过 BLE 的单一终态闸门竞争。
- **先撤销输出，后更新可用性**：收到 `reconnecting`、`disconnecting`、终止或 target invalidated 时，DeviceControlManager 必须先关闭旧 target 的提交闸门、撤销 grant；target invalidated 还必须同步落下该 exact session 的不可逆输出失效闸门，再允许 RuntimeCatalog 将 `isOutputAvailable` 变为 false 或删除条目。
- **不乐观删除**：主动断连或 stop 请求成功仅说明请求被接受；RuntimeCatalog 只能在 `watchConnections()` 确认 exact session 已终止后删除。
- **exact session 围栏**：所有异步回调携带 discovery session 或 `logicalDeviceId + connectionSessionId`，并在 Registry 当前 entry、Coordinator 的 accepted key 与 Catalog 当前条目处逐层核对。当前目录项存在时，较小 session 不能覆盖它，恢复替换只接受 `reconnecting` 中严格更大的 session；只有终态而无当前条目时，小于或等于终态的 confirmed 都是陈旧。已终止或不匹配 session 的完成、错误、断开、timer、binding/history 写入都只能被忽略或做自身资源清理。
- **持久化不参与状态提交**：binding、历史、诊断写入均在 Runtime 已发布后 best-effort 执行；失败不得回滚连接、终态或输出撤销。
- **无全局当前设备**：业务始终以显式 `logicalDeviceId` 订阅 availability/runtime 和取得 target。页面选择态由 Feature 自己持有，不能由任一 BLE 状态回调改变。


<br>
<br>

## 2 接口说明-业务调用

| 目的 | Device 接口 | 调用规则 |
| --- | --- | --- |
| 读取离线绑定 | `activeDeviceBindingsProvider`、`deviceBindingByLogicalDeviceProvider(logicalDeviceId)` | 用于离线能力恢复或剧情准入的本地兜底；binding 不等于当前在线连接。 |

---

<br>

### 2.1 运行时设备目录查询

`deviceConnectionRuntimeCatalogProvider` 是业务 Feature 查询当前连接设备目录的只读入口。它返回轻量的 `DeviceConnectionRuntimeCatalog`，用于设备列表展示，以及在发起业务操作前确认指定设备是否存在可用输出目标。

> 运行时查询为只读查询，并且只支持获取当前运行时可用目录，不承担控制/写入前校验的职责，业务控制/写入前必须经过对应的校验动作。 `readyOutputDevices` 仅可用于获取设备候选，是否实际可用必须通过对应的组件检验与申请。


```dart
final DeviceConnectionRuntimeCatalog catalog = ref.watch(deviceConnectionRuntimeCatalogProvider);
```

| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `devices` | 所有当前连接设备的有序 `List<DeviceRuntimeSnapshot>` | 用于设备列表或诊断展示；每项按 `logicalDeviceId` 稳定排序。列表存在不代表其中任一设备可控制。 |
| `readyOutputDevices` | 所有 ready 且输出可用的有序 `List<DeviceRuntimeSnapshot>` | 用于明确支持多设备的业务；调用方必须自行声明其多设备策略，不能将列表第一项当作当前目标。 |
| `deviceOf(logicalDeviceId)` | 指定逻辑设备的 `DeviceRuntimeSnapshot?` | 页面已持有稳定 `logicalDeviceId` 时使用；`null` 表示该设备当前不在目录中。 |
| `availabilityOf(logicalDeviceId)` | `DeviceConnectionAvailability` | 返回当前在线快照，或最近一次有界终态原因；仅用于展示、停止本地业务或引导重连。 |


```dart
abstract interface class DeviceConnectionRuntimeCatalog {
  List<DeviceRuntimeSnapshot> get devices;
  List<DeviceRuntimeSnapshot> get readyOutputDevices;
  DeviceRuntimeSnapshot? deviceOf(String logicalDeviceId);
  DeviceConnectionAvailability availabilityOf(String logicalDeviceId);
}
```


字段所依赖的标识、枚举类型与业务语义见 [第 3 节](#3-接口说明-对外数据和基础组件)。

---

目录只承载轻量、随连接生命周期变化的事实。需要能力、配置 Scope 或设备身份资料时读取 `deviceContextProvider(logicalDeviceId)`；需要电量、剩余时间等遥测状态时读取 `deviceStatusProvider(logicalDeviceId)`；需要连接生命周期动作时使用连接操作接口，而不是修改目录返回值。

<br>

**devices 所有设备**

`devices` 返回所有当前连接设备的轻量运行时快照，不保证其中任一设备可控制。业务要控制某台设备时，应取用户/业务自己决定的 `logicalDeviceId`，再读取 `deviceTargetProvider(logicalDeviceId)`。

```dart
final List<DeviceRuntimeSnapshot> devices = catalog.devices;
```

`DeviceRuntimeSnapshot` 是目录条目和单设备 runtime 查询共用的轻量模型。它不含 BLE 原始身份字段或遥测状态，避免遥测刷新导致所有订阅目录的页面重建。

<br>

**readyOutputDevices 连接就绪设备**

`readyOutputDevices` 返回当前已连接就绪且允许输出的设备。

```dart
final List<DeviceRuntimeSnapshot> readyDevices =
    catalog.readyOutputDevices;
```

返回值为有序、只读的 `List<DeviceRuntimeSnapshot>`；每个条目均满足：

- `connectionState == DeviceRuntimeConnectionState.ready`；
- `isOutputAvailable == true`。

该接口用于业务明确需要处理多个可输出设备时，获取候选目标集合。例如 Resonance 可以根据自身产品规则决定控制全部、仅控制某种产品，或让用户逐台选择。

`readyOutputDevices` 不代表默认输出设备，业务必须自行决定目标，并使用目标条目的 `logicalDeviceId` 与 `connectionSessionId` 建立精确控制 target。设备虽然在该列表中，也不表示它一定支持某个业务通道，或已经获得当前业务的输出授权。

<br>

**deviceOf 单设备目录项**

`deviceOf(logicalDeviceId)` 从当前 `DeviceConnectionRuntimeCatalog` 中按稳定逻辑 ID 查找一台设备的轻量运行时快照。

```dart
final DeviceRuntimeSnapshot? runtime = catalog.deviceOf(logicalDeviceId);
```

它不发起额外 BLE、GATT 或遥测读取；只是对当前目录快照的同步选择：

- 返回 `DeviceRuntimeSnapshot`：该逻辑设备当前仍在运行时目录中；调用方可展示名称、连接状态和输出可用性。
- 返回 `null`：该设备当前不在目录中，可能尚未连接、已断开，或只存在于历史 binding；不能将 `null` 替换为历史数据。

`deviceOf` 适合已持有 `logicalDeviceId` 的连接卡片或局部 UI。它不读取离线能力、遥测状态或控制资格；需要这些事实时分别使用 `deviceContextProvider(logicalDeviceId)`、`deviceStatusProvider(logicalDeviceId)` 和 `deviceTargetProvider(logicalDeviceId)`。

<br>
<br>

### 2.2 单设备查询

业务 Feature 从设备目录获得、路由携带或自行维护 `logicalDeviceId` 后，通过单设备查询路径读取该设备的业务事实，每个业务必须显式传入要查询的 `logicalDeviceId`。

```dart
final AsyncValue<DeviceDetail> detail = ref.watch(
  deviceDetailProvider(logicalDeviceId),
);
```

| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `deviceDetailProvider(logicalDeviceId)` | `AsyncValue<DeviceDetail>` | 单设备页面的完整查询入口，聚合 `context`、`runtime`、`status`、`target`。适合需要同时展示设备资料、连接信息与可用性的页面。 |
| `deviceContextProvider(logicalDeviceId)` | `AsyncValue<DeviceContext>` | 查询设备身份、产品、能力、配置 Scope 和能力来源；离线时可使用已确认 binding 缓存。用于配置、通道展示和编辑前校验。 |
| `deviceRuntimeProvider(logicalDeviceId)` | `DeviceRuntimeSnapshot?` | 从 `deviceConnectionRuntimeCatalogProvider.deviceOf(logicalDeviceId)` 选择指定设备的轻量运行时快照；不触发额外 BLE 查询。`null` 表示设备当前不在运行时连接目录中。 |
| `deviceConnectionAvailabilityProvider(logicalDeviceId)` | `DeviceConnectionAvailability` | 从 Catalog 的 `availabilityOf(id)` 读取当前可用性或最近一次终态原因；不能用于构造 target。 |
| `deviceStatusProvider(logicalDeviceId)` | `DeviceStatusSnapshot` | 查询电量、剩余时间等强类型设备状态；每个字段独立区分 notObserved、unsupported、readFailed、connectionNotReady。 |
| `deviceTargetProvider(logicalDeviceId)` | `DeviceTargetAvailability` | 将 Catalog 的当前连接事实与 Manager 的内部输出域事实取交集，判断业务指定的设备当前能否建立精确输出 target；可用结果必须带当前 `connectionSessionId`。 |

返回：

```dart
class DeviceDetail {
  const DeviceDetail({
    required this.context,
    required this.runtime,
    required this.status,
    required this.target,
  });

  final DeviceContext context;
  final DeviceRuntimeSnapshot? runtime;
  final DeviceStatusSnapshot status;
  final DeviceTargetAvailability target;
}

sealed class DeviceTargetAvailability {
  const DeviceTargetAvailability();
}
```

上述字段依赖的能力、状态值、target 分支、枚举与值对象见 [第 3 节](#3-接口说明-对外数据和基础组件)。

---

<br>

**调用示例。**

```dart
// 单设备详情页：一次读取完整展示所需的信息。
final AsyncValue<DeviceDetail> detail = ref.watch(
  deviceDetailProvider(logicalDeviceId),
);

// 配置或通道页面：只读取稳定业务上下文。
final AsyncValue<DeviceContext> context = ref.watch(
  deviceContextProvider(logicalDeviceId),
);

// 连接卡片：只读取指定设备的轻量连接快照。
final DeviceRuntimeSnapshot? runtime = ref.watch(
  deviceRuntimeProvider(logicalDeviceId),
);

// 连接引导或故障提示：读取当前可用性或最近一次终态原因。
final DeviceConnectionAvailability availability = ref.watch(
  deviceConnectionAvailabilityProvider(logicalDeviceId),
);

// 状态组件：读取电量、剩余时间等强类型设备状态。
final DeviceStatusSnapshot status = ref.watch(
  deviceStatusProvider(logicalDeviceId),
);

// 控制操作前：验证业务指定设备能否建立精确输出 target。
final DeviceTargetAvailability target = ref.watch(
  deviceTargetProvider(logicalDeviceId),
);
```

<br>
<br>

#### 2.2.1 DeviceDetail 设备完整信息

`detail` 是单设备详情页、控制页的聚合读取结果。它通过 `deviceDetailProvider(logicalDeviceId)` 一次提供同一逻辑设备的 `context`、`runtime`、`status` 与 `target`，避免页面自行拼接多份设备事实。

`detail` 返回 `AsyncValue<DeviceDetail>`。当 Device 正在恢复离线 binding 或无法形成可信上下文时，调用方必须处理 loading/error/unavailable 状态，不能以产品历史或设备名称补造结果。

```dart
final AsyncValue<DeviceDetail> detail = ref.watch(
  deviceDetailProvider(logicalDeviceId),
);

return detail.when(
    loading: () => const CircularProgressIndicator(),
    error: (error, stackTrace) => const Text('设备信息读取失败'),
    data: (device) {
        return switch (device.context) {
          DeviceContextAvailable(:final product) => Text(product.name),
          DeviceContextUnavailable(:final reason) =>
            Text('设备信息不可用：$reason'),
        };
    },
);
```

```dart
class DeviceDetail {
  const DeviceDetail({
    required this.context,
    required this.runtime,
    required this.status,
    required this.target,
  });

  final DeviceContext context;
  final DeviceRuntimeSnapshot? runtime;
  final DeviceStatusSnapshot status;
  final DeviceTargetAvailability target;
}
```

`DeviceDetail` 是展示用的聚合值，不是万能可变设备对象。它包含：

| 字段 | 含义 |
| --- | --- |
| `context` | 设备是什么、支持什么、配置 Scope 是什么，以及能力来自已确认连接还是 binding 缓存。 |
| `runtime` | 当前连接会话、连接状态、设备名、产品和输出可用性等轻量运行时事实；离线时可为空。 |
| `status` | 电量、剩余时间等强类型状态字段及各自的可用性。 |
| `target` | 业务指定该设备后，当前能否对其建立输出 target 的类型化结论。 |
---

`detail` 适合需要同时展示设备资料、连接信息、状态和可用性的页面。业务只关心其中一类事实时，应使用对应的 `context`、`runtime`、`status` 或 `target` 接口。

**控制操作必须使用 `target` 可用结果中由 Device 解析出的精确 `DeviceSignalControlTarget`。该 target 同时携带 `logicalDeviceId + connectionSessionId`；业务只传递它，不得自行拼装，且不能仅凭 `runtime` 存在或 `connectionState == ready` 发起输出。**

<br>
<br>

#### 2.2.2 DeviceContext 设备上下文

context 返回一台设备稳定的业务事实：它是什么产品、支持哪些能力、配置应归属到哪个 Scope，以及这些能力是否来自当前已确认连接或离线 binding 缓存。

`context` 用于决定页面能否展示某个通道、读取或编辑哪个 Scope 的配置。它不代表设备当前已连接或可输出；业务不能仅因取得 `DeviceContextAvailable` 就发送控制信号。


```dart
sealed class DeviceContext {
  const DeviceContext({required this.logicalDeviceId});
  final String logicalDeviceId;
}

final class DeviceContextAvailable extends DeviceContext {
  const DeviceContextAvailable({
    required super.logicalDeviceId,
    required this.product,
    required this.capability,
    required this.capabilitySource,
  });

  final OmaoProductId product;
  final DeviceCapability capability;
  final DeviceCapabilitySource capabilitySource;

  ConfigurationScope get configurationScope =>
      ConfigurationScopeForProduct.resolve(product);
}

final class DeviceContextUnavailable extends DeviceContext {
  const DeviceContextUnavailable({
    required super.logicalDeviceId,
    required this.reason,
  });

  final DeviceContextUnavailableReason reason;
}
```

`DeviceContextAvailable` 的 `product`、`capability` 与 `capabilitySource` 必须来自同一份 confirmed Profile 事实或同一条有效 binding；`configurationScope` 是从 `product` 派生的 getter，不能由构造器、Profile 或 binding 单独携带。它们永远同时存在。`DeviceContextUnavailable` 只携带 `logicalDeviceId + reason`，不得夹带产品、能力、Scope 或来源等半成品字段。Feature 必须先按 sealed 分支处理，再读取可用上下文。

<br>
<br>

#### 2.2.3 DeviceRuntimeSnapshot 运行时信息

runtime 返回该设备本次运行时连接的快照；设备离线或尚未进入连接目录时返回 `null`。`DeviceRuntimeSnapshot` 也是 `DeviceConnectionRuntimeCatalog.devices` 与 `readyOutputDevices` 的条目类型。`deviceRuntimeProvider(logicalDeviceId)` 只是在同一目录快照上按 ID 选择一个条目，不发起额外连接、GATT 或遥测读取。

`runtime` 适合连接卡片、设备详情和诊断展示。它是当前连接事实，不提供离线缓存、身份原始字段或遥测状态，也不负责判断设备是否支持某个业务通道；业务不能只根据 `connectionState == ready` 建立输出。

`DeviceRuntimeSnapshot` 是对外的轻量投影，故意不携带 `profileId`、完整 `DeviceProfileFacts` 或遥测支持集合。Catalog 内部冻结每个已准入 session 的完整 `DeviceProfileFacts`，供 6.4 读取在线能力、6.5 判断字段支持；遥测刷新不改变这些事实。

```dart
class DeviceRuntimeSnapshot {
    const DeviceRuntimeSnapshot({
        required this.logicalDeviceId,
        required this.connectionSessionId,
        required this.connectionState,
        required this.displayName,
        required this.isOutputAvailable,
        required this.product,
    });

    final String logicalDeviceId;
    final int connectionSessionId;
    final DeviceRuntimeConnectionState connectionState;
    final String displayName;
    final bool isOutputAvailable;
    final OmaoProductId product;
}
```

<br>
<br>

#### 2.2.4 DeviceConnectionAvailability 连接可用性

`deviceConnectionAvailabilityProvider(logicalDeviceId)` 是 `DeviceConnectionRuntimeCatalog.availabilityOf(logicalDeviceId)` 的只读 Provider 包装；不新增 Store、Repository 或 Resolver。它回答“该逻辑设备当前是否有可用连接；若没有，最近一次已知为何不可用”。

```dart
final DeviceConnectionAvailability availability = ref.watch(
  deviceConnectionAvailabilityProvider(logicalDeviceId),
);

switch (availability) {
  case DeviceConnectionAvailable(:final runtime):
    // 展示当前连接事实；runtime 不能自行转换为输出 target。
  case DeviceConnectionUnavailable(:final reason):
    // 展示连接引导或停止本地业务，例如 linkLost / adapterUnavailable。
}
```

| Catalog 与终态投影 | `deviceConnectionAvailabilityProvider(id)` 返回 | 业务含义 |
| --- | --- | --- |
| 当前 exact session 仍在 Catalog | `DeviceConnectionAvailable(runtime)` | 已连接；`runtime` 可为 ready、reconnecting 或 disconnecting，但不能据此构造输出 target。 |
| Catalog 无该 session，且已有确认终态 | `DeviceConnectionUnavailable(reason, connectionSessionId)` | 已不可用；可展示原因、停止本地业务或引导重连。 |
| Catalog 无该 session，且没有终态 | `DeviceConnectionUnavailable(unknown)` | 从未连接、终态到期或被容量淘汰；此时 `connectionSessionId == null`。 |

控制业务仍只能使用 `deviceTargetProvider(logicalDeviceId)`；availability 不授予输出资格，也不能构造 target。


Catalog 中仍有该设备的当前 exact session 时，返回 `DeviceConnectionAvailable(runtime)`；Catalog 已移除该设备时，返回最近一次有界终态的 `DeviceConnectionUnavailable(reason, connectionSessionId)`；从未连接且没有终态记录时，返回 `DeviceConnectionUnavailable(unknown)`。

它适用于设备列表和详情页的连接提示、重连引导、诊断埋点，以及输出 grant 被撤销后决定本地生产者应如何停下。它**不能**说明设备支持输出，需要提交输出时，始终重新读取 `deviceTargetProvider(logicalDeviceId)`。

<br>
<br>

#### 2.2.5 DeviceStatusSnapshot 设备状态

`status` 返回按逻辑设备读取的强类型状态快照。电量、剩余时间等观测值，每个对外状态字段都有固定类型，调用方不会因请求错误的泛型而在运行时转换失败。

业务应按 sealed 分支决定展示 loading、不可用或错误。`DeviceStatusAvailable(0)` 表示真实观测到 0% 电量或 0 分钟剩余时间；它与尚未观测或读取失败不同。`DeviceStatusNotObserved` 是直接返回给 Feature 的被动遥测事实：当前 exact session 已 ready 且字段受支持，但 TelemetryStore 尚未观察到该 session 的首个字段事实；它不表示 Device 已主动发起读取，也不承诺请求级超时或最终一定变为可用。不得用 `0`、空字符串等默认值伪造设备状态。

```dart
class DeviceStatusSnapshot {
    const DeviceStatusSnapshot({
        required this.batteryLevel,
        required this.remainingTime,
    });

    final DeviceStatusValue<int> batteryLevel;
    final DeviceStatusValue<int> remainingTime;
}
```

```dart
switch (status.batteryLevel) {
  case DeviceStatusAvailable(:final value):
    return BatteryView(value: value);
  case DeviceStatusNotObserved():
    return const StatusPlaceholder(); // 可显示“状态同步中”，但不触发 BLE 读取。
  case DeviceStatusReadFailed(:final reason):
    return StatusErrorView(reason: reason);
  case DeviceStatusUnsupported():
    return const SizedBox.shrink();
  case DeviceStatusUnavailable(:final reason):
    return ConnectionRequiredView(reason: reason);
}
```

<br>
<br>

#### 2.2.6 DeviceTargetAvailability 目标可用性

`target` 判断业务指定的设备能否在当前时刻建立精确输出目标。它不替业务选择设备，只校验传入的 `logicalDeviceId` 对应的当前连接、会话、产品冲突和输出条件。实现归 `deviceTargetProvider` 的 Device composition resolver：它读取 Catalog 的连接事实，并读取 Manager 的**内部**输出域事实；Catalog 本身不构造 target，也不判断输出 owner/grant，Manager 也不读取或维护 Catalog。

target 只能是两个事实源的交集，职责固定如下：

| 事实源 | 负责判断 | 不负责判断 |
| --- | --- | --- |
| `DeviceConnectionRuntimeCatalog` | 指定 ID 是否仍有当前 exact session、该 session 是否 `ready`、`isOutputAvailable` 是否为 `true`，以及产品冲突。 | 输出槽位是否已建立、是否正在安全停止、是否已被 invalidated。 |
| `DeviceControlManager` 的内部输出域查询 | 同一 exact session 是否存在可授权槽位，及其是否处于 `ready`、`stopPending`、`safetyStopFailed` 或 `outputInvalidated`。 | 设备是否仍在 Catalog、连接/产品准入或业务选择。 |

Provider 先按 3.4.1 的 Catalog 优先级判断；仅当 Catalog 给出当前 ready 且可输出的 exact session 时，才以该 session 查询 Manager 输出域。内部 `stopPending` 对外归约为 `DeviceTargetUnavailable(outputStopping)`，表示安全停止中的短暂不可用；`slotMissing`、`safetyStopFailed` 和 `outputInvalidated` 仍归约为 `DeviceTargetUnavailable(outputUnavailable)`。两者均为 ready 时才由内部签发器创建 target。Provider 必须同时订阅 Catalog 和该 exact session 的内部输出域变化，任一事实变化都重新解析；这个内部查询不导出给 Feature，也不是第二个对外 Provider。

```dart
switch (availability) {
  case DeviceTargetAvailable(:final target):
    final actions = ref.read(deviceControlActionsProvider);
    final request = actions.requestOutput(
      target: target,
      owner: owner,
      requestId: requestId,
    );
    final result = await request.result;
    switch (result) {
      case DeviceOutputGranted(:final grant):
        final submission = await grant.output.submit(frame);
        // 业务按 submission 处理本次提交结果，控制结束时释放 grant。
        break;
      case DeviceOutputRejected(:final reason):
        return OutputUnavailableView(reason: reason);
    }

  case DeviceTargetUnavailable(:final reason):
    // 不发起输出；由页面按原因展示或引导用户重连/重新选择设备。
    return TargetUnavailableView(reason: reason);
}
```

业务仅在 `DeviceTargetAvailable` 分支用 target 申请授权，取得 grant 后通过 `grant.output` 提交逻辑帧。目标不可用或授权被拒绝时，本次请求到此结束。设备重连后若仍需输出，业务必须重新查询 target 并申请新 grant。授权、撤销通知与释放流程见 2.6。

<br>
<br>

### 2.3 历史设备查询

历史记录只查询记录，不表示设备在线、连接就绪、支持某能力或可输出。历史数据分为两类：

- **binding（本地、离线可读取）**：已确认身份的逻辑设备绑定。设备不在身边时，它只可作为 `DeviceContext` 的已确认缓存来源；不恢复外设连接，也不表示设备在线、可输出或可控制。
- **connection history（远端、审计/准入）**：曾成功完成 GATT 连接的记录。当前只用于剧情准入等“是否曾连接过”的判断，不用于恢复能力或构造控制目标。

**禁止的跨界推断：**

- 不得因为历史列表包含某设备，就认为它存在于 `DeviceConnectionRuntimeCatalog`。
- 不得因为 `hasEverConnectedDeviceProvider == true`，就跳过当前 target/session 校验。
- 不得因为历史产品记录包含 ONE 或 MIO，就渲染当前可控制的电机；当前电机只能来自运行时目录的 `readyOutputDevices`。
- 不得用历史的 `platformDeviceId`、序列号或旧 session 自行构造 `DeviceSignalControlTarget`。

```dart
final AsyncValue<List<DeviceBinding>> bindings = ref.watch(
  activeDeviceBindingsProvider,
);
```

| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `activeDeviceBindingsProvider` | `AsyncValue<List<DeviceBinding>>` | 查询当前账号所有仍有效的本地 binding，用于离线设备列表、离线恢复入口和诊断。只返回已保存记录，不代表在线。 |
| `deviceBindingByLogicalDeviceProvider(logicalDeviceId)` | `AsyncValue<DeviceBinding?>` | 查询指定逻辑设备的 binding；供 `deviceContextProvider` 恢复已确认的产品与能力。`null` 表示没有可用 binding。 |
| `deviceProductHistoryProvider` | `AsyncValue<List<DeviceProductHistory>>` | 查询当前账号曾成功连接过的产品集合，用于历史展示或推荐；不代表当前在线设备、active binding 或输出 target。 |
| `hasEverConnectedDeviceProvider` | `AsyncValue<bool>` | 查询当前账号是否曾成功建立 GATT 连接；仅用于剧情等准入判断。`true` 不代表存在当前设备、当前 binding 或可输出 target。 |

返回：

```dart
class DeviceBinding {
  const DeviceBinding({
    required this.deviceName,
    required this.boundAt,
    required this.isActive,
    required this.identityStatus,
    this.logicalDeviceId,
  });

  final String? logicalDeviceId;
  final String deviceName;
  final DateTime boundAt;
  final bool isActive;
  final DeviceBindingIdentityStatus identityStatus;
}

class DeviceProductHistory {
  const DeviceProductHistory({
    required this.product,
    required this.firstConnectedAt,
    required this.lastConnectedAt,
    this.lastDeviceName,
  });

  final OmaoProductId product;
  final DateTime firstConnectedAt;
  final DateTime lastConnectedAt;
  final String? lastDeviceName;
}
```

`DeviceBindingIdentityStatus` 及 binding 内部校验元数据的边界见 [第 3 节](#3-接口说明-对外数据和基础组件)。

---

<br>

**binding 历史设备目录**

`activeDeviceBindingsProvider` 返回当前账号已确认、仍有效的本地 binding。页面可据此展示离线设备入口，但每一项必须明确标识为“未验证在线状态”；不能与 `DeviceConnectionRuntimeCatalog.devices` 合并后当作当前连接设备。

```dart
return bindings.when(
  loading: () => const CircularProgressIndicator(),
  error: (error, stackTrace) => const Text('历史设备读取失败'),
  data: (items) => OfflineDeviceList(bindings: items),
);
```

binding 失效、账号切换或身份不一致时，调用方必须将其视为不可恢复，而不是按名称或产品历史猜测替代设备。

<br>

**远端连接历史与产品历史**

远端 `DeviceHistoryRecord` 是审计记录，当前不作为业务 Feature 的通用设备详情模型对外暴露。若业务只需要剧情准入，应只调用 `hasEverConnectedDeviceProvider`，不要下载、缓存或展示历史条目后再推断设备能力。

本地 `DeviceProductHistory` 只记录某产品曾成功连接过，适合产品入口的历史展示或推荐；它不等于 active binding，也不等于 2.1 的在线产品集合。Feature 通过只读 `deviceProductHistoryProvider` 获取 `AsyncValue<List<DeviceProductHistory>>`；不得将其复用为运行时目录或输出 target 的候选来源。

<br>
<br>

### 2.4 扫描连接

扫描和连接是短生命周期的操作流程。Feature 通过“动作入口”发起意图，通过“操作状态”展示扫描候选、连接进度和失败原因；连接成功后，设备才会出现在 `deviceConnectionRuntimeCatalogProvider` 中。

```dart
final DeviceConnectionOperationState operation = ref.watch(
    deviceConnectionOperationStateProvider,
);

final DeviceConnectionActions actions = ref.read(
    deviceConnectionActionsProvider,
);
```

| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `deviceConnectionActionsProvider` | `DeviceConnectionActions` | 提供 `startDiscovery` 和显式 `disconnect`。发起方用 `startDiscovery` 返回的句柄选择候选、停止扫描、取消选择或重置本次操作。 |
| `deviceConnectionOperationStateProvider` | `DeviceConnectionOperationState` | 当前扫描/连接流程的只读密封状态。页面使用 `ref.watch` 并按具体分支渲染候选、连接中、完成或失败；候选分支不代表已确认连接。 |

接口定义：

```dart
abstract interface class DeviceConnectionActions {
  DeviceDiscoveryOperation startDiscovery({OmaoProductId? productIntent});
  Future<void> disconnect(String logicalDeviceId);
}

// 每次 startDiscovery 只把本次操作的句柄交给发起方。
abstract interface class DeviceDiscoveryOperation {
  bool get isCurrent; // 当前账号下最近一次操作，含其尚未重置的终态。
  DeviceCandidateSelectionResult connectCandidate(DeviceDiscoveryCandidateRef ref);
  Future<void> stopDiscovery();
  Future<void> cancelCandidateSelection();
  void resetOperation();
}

enum DeviceCandidateSelectionResult {
  accepted, // 已消费 ref，连接结果通过状态发布。
  candidateUnavailable, // 本次扫描仍在接受选择，但该候选已移出。
  staleOperation, // 操作或 ref 属于旧会话，或当前阶段已不接受选择。
}

sealed class DeviceConnectionOperationState {
  const DeviceConnectionOperationState();
}

class DeviceConnectionIdle extends DeviceConnectionOperationState {
  const DeviceConnectionIdle();
}

class DeviceDiscovering extends DeviceConnectionOperationState {
  DeviceDiscovering(List<DeviceDiscoveryCandidate> candidates)
      : candidates = List.unmodifiable(candidates);
  final List<DeviceDiscoveryCandidate> candidates;
}

class DeviceDiscoveryCompleted extends DeviceConnectionOperationState {
  const DeviceDiscoveryCompleted(this.reason);
  final DeviceDiscoveryCompletionReason reason;
}

class DeviceCandidateSelectionRequired
    extends DeviceConnectionOperationState {
  DeviceCandidateSelectionRequired(List<DeviceDiscoveryCandidate> candidates)
      : candidates = List.unmodifiable(candidates);
  final List<DeviceDiscoveryCandidate> candidates;
}

class DeviceConnecting extends DeviceConnectionOperationState {
  const DeviceConnecting(this.attempt);
  final DeviceConnectionAttempt attempt;
}

class DeviceConnectionCompleted extends DeviceConnectionOperationState {
  const DeviceConnectionCompleted(this.logicalDeviceId);
  final String logicalDeviceId;
}

class DeviceConnectionFailed extends DeviceConnectionOperationState {
  const DeviceConnectionFailed(this.reason);
  final DeviceConnectionOperationFailure reason;
}
```

`DeviceDiscoveryCandidate`、`DeviceDiscoveryCandidateRef`、`DeviceConnectionAttempt` 与 `DeviceConnectionOperationFailure` 的类型定义见第 3 节。扫描候选不是已确认 Device，不能从候选推断产品能力、建立 target 或写入历史；只有 `DeviceConnectionCompleted.logicalDeviceId` 是已确认连接的稳定业务标识。

`DeviceDiscovering` 和 `DeviceCandidateSelectionRequired` 在构造时复制候选列表并对外暴露不可变快照；后续候选更新发布新状态，不修改已经发布的列表。验收应验证输入列表随后被修改或调用方尝试增删、排序时，已发布快照和其他观察者均不受影响。

**`startDiscovery` 开始扫描**

```dart
DeviceDiscoveryOperation startDiscovery({OmaoProductId? productIntent});
```

`startDiscovery()` 同步返回本次操作的句柄，由发起页面或后台流程持有。全局状态 Provider 只供观察，不提供句柄。启动 BLE、连接和准入的异步结果由当前操作发布。

- **并发开始。** 按 Coordinator 收到调用的顺序，后一次显式开始替换前一次。Coordinator 在第一次异步等待前安装新操作、作废旧句柄与候选表，并发布新操作的 `DeviceDiscovering([])`。Coordinator 串行释放旧操作的扫描订阅、为新操作订阅 Registry；若 recovery 仍持有共享 session，新操作加入该 session，每次等待后再检查操作身份。已被替换的启动请求跳过。所有异步结果（含异常和 finally 中的清理）只可为仍属当前的操作发布状态。已被替换的操作只能清理自己的订阅、计时器或迟到建立的确切链路。
- **取消与页面释放。** `stopDiscovery()` 仅作用于该句柄仍拥有的扫描或候选选择，`cancelCandidateSelection()` 仅作用于其候选选择阶段，`resetOperation()` 仅清除其终态。旧句柄或阶段不匹配的调用幂等返回。页面释放时仅用自己保存的句柄停止扫描；只读观察者释放订阅即可。进入连接阶段后，页面释放不取消连接，也不清除完成状态。
- **选择结果。** Coordinator 同步校验句柄、ref 所属扫描及操作阶段。旧句柄、跨扫描 ref、连接已开始或操作已结束，返回 `staleOperation`。仍在接受选择且此前的扫描快照已移除该候选，返回 `candidateUnavailable`，保留最新候选供继续选择。两种拒绝均只返回给调用者。只有接受选择并消费 ref 后才发布 `DeviceConnecting`；已开始的当前操作发生实际连接失败时才发布对应的连接失败状态。
- `productIntent == null` 时扫描所有满足基础 BLE 过滤规则的候选；非空时也不缩小扫描范围，仅作为后续 BLE 确认产品后的准入约束。
- 底层扫描启动失败或异常结束时，操作状态进入 `DeviceConnectionFailed(scanFailed)`；正常结束但没有候选时进入 `DeviceDiscoveryCompleted(noCandidates)`。业务应观察该状态处理重试，不从 `Future` 获得候选或连接结果。

调用后的业务可见状态取决于当前候选数：

| 当前候选数 | 发布的操作状态 | 业务可执行动作 |
| --- | --- | --- |
| `0` | `DeviceDiscovering([])` | 展示扫描中并继续观察。 |
| `1`，仍在自动连接等待期 | `DeviceDiscovering([candidate])` | 可展示唯一候选；如业务要立即连接，可使用该候选的 ref 调用 `connectCandidate`。 |
| `1`，自动连接已开始 | `DeviceConnecting(attempt)` | 只展示连接中；`attempt` 不含 ref，不能再次连接。 |
| `>= 2` | `DeviceCandidateSelectionRequired(candidates)` | 展示候选列表，并将用户所选项的 ref 原样传给 `connectCandidate`。 |

后续连接成功时发布 `DeviceConnectionCompleted(logicalDeviceId)`；连接或扫描异常时发布 `DeviceConnectionFailed(reason)`。这些状态都不是 `startDiscovery()` 的返回值。

扫描正常结束时，Coordinator 用最后候选快照重新执行 Policy：`0` 个候选发布 `DeviceDiscoveryCompleted(noCandidates)`；`1` 个候选立即进入连接；`>= 2` 个候选进入 `DeviceCandidateSelectionRequired`。多候选列表展示停扫前最后观察到的候选。用户可在 3.5.1 的选择期限内尝试连接，也可立即重新扫描以刷新列表。到期时页面退出选择状态，展示重新扫描入口。


<br>

**调用示例**

```dart
// 页面字段；后台流程同样只保管自己启动的操作。
DeviceDiscoveryOperation? discovery;

void onScanPressed() {
  discovery = ref.read(deviceConnectionActionsProvider).startDiscovery(
    productIntent: OmaoProductId.omaoOne,
  );
}

void onPageDisposed() {
  discovery?.stopDiscovery();
}
```

```dart
// 页面渲染时观察状态；其他流程接管后，本页不处理对方的候选或完成事件。
final operation = ref.watch(deviceConnectionOperationStateProvider);
final owned = discovery;
if (owned == null || !owned.isCurrent) return const IdleConnectionView();

switch (operation) {
  case DeviceDiscovering(:final candidates):
    return ScanningView(candidates: candidates);

  case DeviceDiscoveryCompleted(:final reason):
    return DiscoveryCompletedView(reason: reason);

  case DeviceCandidateSelectionRequired(:final candidates):
    return CandidatePicker(
      candidates: candidates,
      onSelect: (candidate) {
        final result = owned.connectCandidate(candidate.ref);
        if (result == DeviceCandidateSelectionResult.candidateUnavailable) {
          // 在本页提示重新选择，继续展示最新候选。
        }
      },
    );

  case DeviceConnecting(:final attempt):
    return ConnectingView(displayName: attempt.displayName);

  case DeviceConnectionCompleted(:final logicalDeviceId):
    return ConnectedView(logicalDeviceId: logicalDeviceId);

  case DeviceConnectionFailed(:final reason):
    return ConnectionFailureView(reason: reason);

  case DeviceConnectionIdle():
    return const IdleConnectionView();
}
```

<br>

**扫描候选与连接约束**

- 开始扫描。
    - 未传入 `productIntent` 时，`startDiscovery()` 扫描所有满足 Device 基础 BLE 过滤规则的候选设备；基础规则仅用于排除不属于本应用设备协议范围的广播，不确认具体产品。
    - 传入 `productIntent` 时，扫描范围仍以基础规则为准，并在连接后以已确认 Profile 校验产品是否符合该意图。`productIntent` 不是广播阶段确认的产品事实。连接操作成功后发布 `DeviceConnectionCompleted(logicalDeviceId)`；页面再用该 ID 等待 runtime catalog 出现对应设备，控制时仍须查询 `deviceTargetProvider(logicalDeviceId)`。
- 请求连接。
    - `DeviceDiscoveryCandidateRef` 是 Device 为一次扫描会话发出的短期、不透明 token。Feature 只能从 `DeviceDiscovering.candidates` 或 `DeviceCandidateSelectionRequired.candidates` 取得并原样传回 `connectCandidate`，不得以平台 ID、MAC、广播名称或 RSSI 自行构造。
    - 新扫描、Device 主动停止 discovery session、扫描快照移除候选、选择窗口到期，或 Device 已开始使用该 ref 建立连接后，该 ref 自动失效。底层扫描正常结束本身不会使 ref 失效；若 Policy 进入候选选择，ref 最长保留至本轮前台选择时间耗尽，取消、重新扫描或开始连接都会提前使其失效。迟交 ref 按本节的选择结果规则返回给调用方。
- 断开连接。
    - `disconnect` 只接受 `logicalDeviceId`，不接受平台 ID。设备页的列表选中态属于调用方 UI 状态；Device 不维护全局“当前设备”。

<br>
<br>

### 2.5 断开连接

断开连接是业务 Feature 明确放弃一台当前逻辑设备的连接请求。它是 2.4 `DeviceConnectionActions` 的一个动作，不另设断开操作状态；断开过程中的连接事实继续由 2.1、2.2 的运行时查询提供。

```dart
Future<void> disconnect(String logicalDeviceId);
```

| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `DeviceConnectionActions.disconnect(logicalDeviceId)` | `Future<void>` | 请求终止该逻辑设备的当前连接意图，并对当前 exact session 执行安全清理。只接受 `logicalDeviceId`，不接受平台 ID、候选 ref 或 control target。 |

调用该方法表示调用方的明确产品决定，例如用户点击“断开设备”，或某个业务流程不再需要维持该连接。它不应由页面销毁、释放最后一个输出 grant 或 owner 仲裁隐式触发；这些场景是否断开，必须由相应 Feature 显式决定。

**业务可见语义**

- Device 先从当前 RuntimeCatalog 捕获 `logicalDeviceId + connectionSessionId`，按该 exact session 撤销输出授权并尽力停止输出，再以同一 session 作为前置条件请求 BLE Registry 断开。详细清理顺序见 1.2.3。
- 请求 BLE 时使用 `BleDisconnectReason.userDisconnect`。BLE 因而撤销该连接请求的恢复授权；随后即使收到链路关闭事件，也**不得**自动重连。
- `Future<void>` 完成表示断开请求已被 Device/BLE 接受或该设备本就已不在当前运行时目录中；它不表示物理链路一定已经关闭。业务应继续观察 `deviceRuntimeProvider(logicalDeviceId)` 或 `deviceConnectionRuntimeCatalogProvider`：条目先可呈现 `disconnecting`，在 Registry 确认断开后才移除。
- 若 BLE 拒绝或断开请求本身失败，`Future` 以错误完成；Device 不伪造已断开状态，也不提前移除运行时条目。旧输出 grant 已在断开开始时失效，不能继续提交。
- 对不存在、已经断开，或在处理期间已被替换的 session，动作按幂等方式完成；它绝不能影响同一逻辑 ID 的新 session。为满足这一点，Registry 的内部 `requestDisconnect` 不能只以 `logicalDeviceId` 定位，而必须校验 Coordinator 捕获的预期 session。

意外断连不是调用方使用本接口的场景。BLE 只在建立连接时收到 `BleConnectionRequest(reconnectPolicy: BleReconnectPolicy.whileRequestIsActive)`，才会在 `linkLost` 后由 `BleConnectionRecoveryCoordinator` 按恢复策略尝试重连；Device 只把 BLE 的 `reconnecting` / `ready` / `disconnected` 事实投影到运行时目录。若建立的是临时连接，Device 可传 `BleReconnectPolicy.none`，意外断开也不会触发恢复。


<br>
<br>

### 2.6 设备控制

业务以目录中的 exact session 身份提交申请和订阅状态；该身份不能直接用于发送数据。Device 独立完成仲裁并向 BLE 发送经过能力映射后的逻辑帧。业务只根据自身申请的最终结果与该 exact session 的状态流决定是否控制，不能依赖或推断内部等待队列、owner 优先级和获批时机。


| 接口 | 返回内容 | 适用场景与约束 |
| --- | --- | --- |
| `deviceControlActionsProvider` | `DeviceControlActions` | 唯一的设备输出授权与释放入口。事件回调中使用 `ref.read`；不暴露 BLE lease、arbitrator、GATT 或输出 port。 |
| `deviceOutputControlStateProvider(target)` | `DeviceOutputControlState` | Device composition / 来源协调器内部观察指定 `logicalDeviceId + connectionSessionId` 上的 raw 输出仲裁状态。业务/UI 不得订阅；重连后旧 target 的状态必定不可用。 |

`releaseOutput()` 的 `Future<void>` 在调用所属 grant 已同步失效且本次停止处理已收敛后正常完成；即使 target 消失、安全停止失败或超时，也不以底层异常完成。来源协调器继续观察自己的 raw 状态，并将 `Stopped` / `AlreadyInactive` 收敛为来源 `idle`、`TargetUnavailable` 收敛为来源 `unavailable`、`SafetyStopFailed` 收敛为来源 `preempted`；后两者都不得在当前 target 上重新授权，其中安全停止失败要求断开并在新 session 上重新申请授权。


**共同控制约束**

- 授权是 **target 会话级** 的：相同 `logicalDeviceId` 重连后产生新的 `connectionSessionId`，旧 target 和旧 grant 一律失效，必须重新查询 target 并申请授权。
- 授权是 **业务来源级** 的：`preset`、`resonance`、`story` 等来源由 `DeviceOutputOwner` 明确标识。Device 按统一策略完成停止、清空和交接；Feature 不能自行抢占、静默复用其他来源的 grant。
- `DeviceSignalOutput` 只接收 `DeviceSignalFrame` 这一逻辑模型。Device 校验通道能力、0..100 的值域与当前授权，再映射为 Profile 对应协议；不支持的通道或失效授权以类型化结果返回。
- 多设备场景下，业务对作用域内每个 exact session 分别调用 `requestOutput`，不得把一个设备的 grant 用于另一个 target。底层授权粒度是 exact session，业务作用域由各来源的产品规则决定；例如 Story 的目标选择不必与多设备同步共鸣相同。
- Device 不把多个 target 合成为一个全局 grant，也不提供批量仲裁或新的全局输出器。每个申请独立经过 `DeviceOutputArbitrationPolicy`；业务只清理受影响 target 的生产者和 grant。ready 集合变化不能凭旧意图自动恢复正强度，新 target 的申请须遵守各来源的显式业务启动/准备协议。
- 对全局 `preset`，用户在某产品/频道显式开启的强度只投影为该产品相应通道的正值；同一业务作用域内其余设备（或未开启通道）必须在获得自己的 grant 后显式保持全部支持通道为 `0`，不得因先前 owner、缓存帧或另一产品的强度而继续输出。ONE 与 MIO 的 Profile 编码可以不同，但不改变这一作用域和零值约束。
- **授权/目标终态与安全失败**：授权撤销、释放、target 失效，或 submit / submitIdle 返回 grantRevoked、targetUnavailable、safetyStopFailed，是该 grant 所绑定生产者的终态事件。Feature 必须立刻解除对应 target 的输出绑定、停止定时器/播放器登记并丢弃 grant，**不得**在页面返回、Provider 重建、模式对账、连接恢复或读取缓存强度时自动重新申请或重放正值。重新开始输出须遵守来源定义的显式业务启动/准备协议，并重新按当前业务作用域处理授权；safetyStopFailed 还须满足新物理连接 session 的恢复条件。
- **上层启动命令的责任边界**：来源自己的 UI/协议层定义业务启动命令。对 Unity 集成，播放/停止/重播属于 Unity 内部选择，Bridge 只转换 Unity 请求，不识别用户意图或用户操作；Device 不验证交互来源。Story 业务不读取或申请授权；应用组合层 UnityDeviceBridge 在有效 visit 内执行下述关闭态资源准备，bluetoothToggle(true) 只打开已准备的播放闸门，false 停止信号但可保留仍有效授权。协议状态同步、缓存强度和普通信号不能当成新播放命令。
- **UnityDeviceBridge 的关闭态准备作用域**：为了保证对 Story/Unity 发布 ready 时已有设备与授权，Bridge 在新 visit 或 Device 确认的新物理连接 session 上可按现有 requestOutput 申请一次空闲输出资源；初始播放始终关闭，准备获批并完成首包确认前不发布 ready，也不发送非零帧。这是该集成来源的显式准备操作，允许在连接恢复后准备新 session，不能解释为恢复旧 grant/生产者或自动续播。准备申请仍受相同 Device Policy、停止交接与安全锁约束；同 visit 同 session 被拒绝或撤销后不靠刷新、开关或信号循环重申。此为上一条终态后禁止旧意图自动重申规则的明确来源限定，其他 Feature 的启动/恢复规则与 Device 代码、公共接口均不改变。
- **Story 占用与退出释放的产品语义**：story 高于 preset/resonance；关闭态准备也会通过现有 Policy 停止并交接其他来源，Story grant 有效期间其他来源不能取得同设备控制权。Unity 关闭播放只 idle，继续保留 grant；退出 Story 或进入失败回滚时，Bridge 同步关闭旧路由、取消准备，并立即对各设备独立发起 releaseOutput，不等待 Unity 回包或旧输出 Future 才开始释放。物理停止/交接仍须由 Device 确认，安全锁不因 Story 优先级或退出而解除；其他来源按各自启动流程重新申请，不恢复旧 grant/旧波形。此处仅明确 Bridge 产品和生命周期责任，不改变 Device 仲裁、停止逻辑或接口。
- **单帧拒绝不等于授权撤销**：invalidFrame / unsupportedChannel 在当前 target 与 grant 校验通过后拒绝当前帧，不撤销 grant，不取消此前已接受的帧、延迟任务及截止时间；Feature 丢弃错误帧并记录原因，下一条合法帧可沿用仍有效的 grant，无需重新申请。不得自动把错误帧修改后循环重发，也不得将本次拒绝当成设备已停机。需要停止当前输出时须独立调用 submitIdle 并处理其结果。若同时收到状态撤销，则仍按前一条终态规则清理；单帧拒绝不能覆盖授权失效事实。

<br>
<br>

#### 2.6.1 输出授权与释放 `deviceControlActionsProvider`

`deviceControlActionsProvider` 返回 `DeviceControlActions`，是唯一的设备输出授权与释放入口。事件回调中使用 `ref.read`；它不暴露 BLE lease、arbitrator、GATT 或输出 port。


```dart
abstract interface class DeviceControlActions {
  DeviceOutputRequest requestOutput({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputOwner owner,
    required String requestId,
  });
  Future<void> releaseOutput(DeviceOutputGrant grant);
}
```

`DeviceOutputRequest`、申请结果和取消结果的类型定义见 3.6.8。

- `requestOutput` 同步返回唯一请求句柄，`result` 恰好完成一次；拒绝也通过该 Future 返回类型化原因。
- 调用方从当前 RuntimeCatalog 捕获 exact session，即使 `deviceTargetProvider` 因 `outputStopping` 暂不可用仍可提交该身份；Device 必须自行重新核对 Catalog、session、输出资格和槽位，不信任调用方传入的 ID。
- 缺失、失效或被替换的 session 返回拒绝，绝不回退或自动绑定新 session。`requestOutput` 不是输出许可，只有 `result` 返回的匹配 grant 可用于提交。

<br>

**调用示例**

```dart
// 由来源协调器持有句柄，并在意图终止时调用 request.cancel()。
final request = actions.requestOutput(
  logicalDeviceId: runtime.logicalDeviceId,
  connectionSessionId: runtime.connectionSessionId,
  owner: DeviceOutputOwner.resonance,
  requestId: requestId,
);
final result = await request.result;
// 协调器先核对请求代次及 session；过期获批须释放，不得启动输出。
// 有效获批后结合最新状态确认 grant 仍有效，再绑定生产者。
```

来源在用户停止或业务生命周期结束时必须释放自己的有效 grant；页面销毁不等于共享来源结束。Device 先关闭 grant 闸门，再安全停止输出；业务不应只停止本地计时器或动画。其 Future 正常完成不表示安全停止一定成功，最终结果以对应 exact session 状态流为准：
- `unavailable` 表示本次停止期间 target 已消失，`revoked(safetyStopFailed)` 表示停止未获确认。
- 断开连接、会话替换、产品冲突或其他来源获得同一设备的输出权时，Feature 先经该 Provider 收到撤销/不可用状态并停止生产者；旧 `grant.output.submit(...)` 返回类型化拒绝仅作为竞态兜底，不能回退到其他设备或旧 session。

<br>

**可取消的交接等待**

同一次明确用户操作建立的申请在 `outputStopping` / `transitioning` 期间保持可取消，并在停止完成后重新检查 exact session、请求有效性和 Policy，再返回 grant 或明确拒绝。业务只使用 `requestOutput` 返回的申请句柄；不得把暂时不可用等同于永久失败。该机制不自动恢复已被抢占或断连的旧业务意图。

`cancel()` 与 grant 签发在 Device 内按请求身份原子决议：取消先生效时返回 `cancelled`，`result` 完成 `DeviceOutputCancelled`，保证不会再签发该请求的 grant；重复取消返回 `alreadyCancelled`。

- 签发或拒绝先完成时返回 `alreadyCompleted`，`result` 保持原结果；如果是 grant，调用方必须取回并释放它。
- 调用方持有自己的意图代次，防止已获批但尚未被消费的结果启动生产者。
- `cancel` 不等同于 `releaseOutput`：前者处理未完成申请，后者仅释放已签发的特定 grant。调用方不得丢弃尚未完成的 `result`，即使已发起取消也要消费最终结果。

**同 owner、同 target 的重复请求**

业务为一次持续的启动意图生成进程内唯一的非空 `requestId` 并保持稳定；该身份与 owner、exact session 一起标识同一请求。Device 按此身份去重，不能只按 owner 或 target 判断是否为同一请求。

| 情况 | 契约 |
| --- | --- |
| 同一来源、同一有效请求身份、同一 exact target 再次调用 | 等待中返回指向同一申请及结果的句柄；已获批且 grant 仍有效时返回同一 grant，不重新仲裁、不停止或重签。多个句柄的取消作用于同一申请；grant 只有一份，释放后不能再通过旧请求身份复活。 |
| 同一次启动中调整强度、波形或其他生产参数 | 仅更新业务侧参数并通过当前有效 grant 输出，不创建新请求或重新授权；等待期间更新后的参数只在该请求获批且仍有效后使用。 |
| 用户明确结束旧意图并建立新的启动意图，或业务明确以新请求替代旧请求 | 分配新请求身份，取消旧等待并释放仍有效的旧 grant；新请求重新提交 Device，按当时 Policy 仲裁。不能借用旧 grant 绕过仲裁；旧清理须按 5.1 的交接屏障完成，不能影响新 grant。 |
| 旧 grant 被撤销、释放或 session 替换后再次启动 | 旧请求身份及 grant 不可复用；新的明确用户操作使用新请求身份并以当前 exact session 重新申请。 |

因此“新用户操作”不必然是“新请求”：滑动强度和切换波形通常属于当前意图的参数更新；停止后再次启动才是新意图。业务不得因页面切换、重建或重复监听生成替代请求。

Device 按请求身份提供幂等取消，不推断页面所有权。

**取消条件和结果**

申请身份属于一次明确的业务启动意图，并对每个 exact target 分别跟踪。以下情况必须终止相应等待：

| 触发条件 | 取消范围与处理 |
| --- | --- |
| 用户关闭该输出来源，或业务收到等价的明确停止操作 | 取消该来源本次启动意图尚在等待的全部 target 申请；已经获批的 grant 由该来源释放。 |
| 同一来源的新用户操作替代了旧启动意图 | 使被替代的旧请求代次失效并取消其尚在等待的 target；新操作按自身意图重新申请。仅修改仍属于同一启动意图的参数时可更新参数，不必无条件取消重申。 |
| 用户移除目标或业务明确缩小目标集合 | 仅取消被移除 target 的等待；其他 target 的请求和 grant 不受影响。 |
| exact session 断开、被替换或失去输出资格 | Device 终止该 session 的等待并返回对应不可用原因；旧请求不自动转移到重连后的新 session。 |
| 业务生命周期结束、账号会话终止或来源被销毁 | 来源撤销其尚在等待的请求并释放已获批 grant；页面切换或普通页面重建不等于共享来源生命周期结束。 |

- 取消须幂等，且只影响指定请求及 target：取消成功后 Device 不得签发该请求的 grant，不得撤销其他请求或新 owner。
- 若取消与获批并发，按上述原子决议处理；若 grant 已先签发，业务以请求代次识别过期结果，立即释放该 grant 且不得绑定或启动生产者。
- 取消等待不撤销已经开始的必要安全停止；停止仍须收敛，失败继续按安全停止失败处理。
- 仅收到其他 owner 的申请、临时 `transitioning`、UI 重建或等待时间经过，不自动视为用户取消；并发请求由 Device Policy 在交接完成后重新裁决。超时或不可恢复故障以明确失败结果结束，而不是伪装成用户取消。

<br>
<br>

#### 2.6.2 精确会话状态订阅 `deviceOutputSessionStateProvider`

`deviceOutputSessionStateProvider(logicalDeviceId, connectionSessionId)` 返回 `DeviceOutputControlState`。它按与 `requestOutput` 相同的 exact session 身份观察同一状态流，包括尚未获得 target 或 grant 的交接等待。

`deviceOutputSessionStateProvider`，以申请时相同的 `logicalDeviceId` 和 `connectionSessionId` 订阅该 exact session，无需先取得 `DeviceTargetAvailable.target`：

```dart
final state = ref.watch(deviceOutputSessionStateProvider(
  logicalDeviceId: logicalDeviceId,
  connectionSessionId: connectionSessionId,
));
```

该 Provider 是现有 Manager 状态流的只读投影，不产生第二个状态源，也不创建授权。它对当前 session 的停止交接发布 `transitioning`，对未知、已失效或被替换 session 返回 `unavailable`；绝不自动切换到新 session。

- 调用方先用同一目录快照捕获两个 ID，再用它们申请和订阅；获批后以 `grant.target` 的身份与订阅身份核对，并以 grant ID 检查当前状态。
- 若读取目录和订阅之间发生重连，旧 session 收到 unavailable 或申请拒绝，业务须由新的明确操作决定是否针对新 session 请求。
- 首个快照和后续 revision 的原子订阅要求与现有状态 Provider 相同。

<br>
<br>

#### 2.6.3 内部 Target 输出状态订阅 `deviceOutputControlStateProvider`

`deviceOutputControlStateProvider(target)` 返回 `DeviceOutputControlState`，供 Device composition 与来源协调器内部持续观察已持有的 `grant.target`；即使 target 可用性投影暂时变为 unavailable，仍可观察其停止、撤销或不可用的最终事实。重连后旧 target 状态不可用。业务/UI 不得直接订阅该 Provider。

**输出状态与申请结果的关联**

`DeviceOutputGrantResult` 只表示一次 `requestOutput` 的最终结果；`deviceOutputControlStateProvider(exactTarget)` 则持续发布该 target 的 raw 控制事实。来源协调器以两者关联确认自己的申请是否仍可控制，再投影为来源状态；业务/UI 不直接消费 raw 流，也不新增重复的来源变化模型。

- 状态快照的 `status`、`activeOwner`、`activeGrantId`、`revision` 和 `revocationReason` 按 3.6.2.1 / 3.6.4 表达已知事实；`transitioning` 不预告最终 owner。
  - 若日后有明确消费需求，可扩展该状态的原因字段，但不能把强度、波形或页面模式放入 Device。
- 状态流的 `granted` 可能先于申请 Future 完成。
  - 来源协调器以自己的 requestId 和意图代次关联该 Future，再用返回的 grant 的 exact target、owner、grant ID 与最新状态快照匹配；仅 owner 相同不足以确认自己的申请成功。
  - 关联后持续观察 revision 和 `isActive(grant)`，失配即停止旧生产者；UI 只消费协调器投影的来源状态和非仲裁 Device 事实。

<br>

**持续订阅保证**

`DeviceOutputControlState` 的数据模型、字段组合与 `revision` 语义见 3.6.2.1；申请句柄、结果和 grant 类型见 3.6.8。以下只定义状态流的订阅保证。

- `DeviceControlManager.watch(target)` 是**状态流**而非仅推送后续变化的事件流。
  - 新订阅必须在与状态变更相同的串行队列中原子注册，并先收到一次当前完整快照 `revision = r`；此后只收到严格大于 `r` 的状态，按 revision 顺序且不重复。
  - revoke、grant、unavailable 等变更若发生在订阅注册前，必须体现在首个快照；若发生在注册后，必须作为后续状态交付。因此 `deviceOutputControlStateProvider(target)` 只能直接投影 `watch(target)`，不得先调用 `stateOf()` 再附加 stream。
- `stateOf(target)` 只保留为同步、瞬时的便利查询，可在返回后立即过时；它不能与后续 `watch()` 组合来建立控制安全性。持有 grant 的来源协调器必须以 Provider/watch 的**首个快照**开始检查 `state.isActive(grant)`，以后每个 revision 也重新检查；首个或任一后续快照失配时立即停止生产者并更新本来源状态。即使协调器处理状态时发生竞态，`grant.output.submit()` 的 exact-session 与 grant 校验仍是最后防线。
- `DeviceOutputOwner`、控制状态、拒绝/撤销原因、逻辑帧和 `DeviceSignalOutput` 的类型定义见第 3 节。

<br>
<br>


## 3 接口说明-对外数据和基础组件

本节补充接口对象依赖的枚举、二级值对象、密封分支与内部 DTO。以下为目标 API；BLE、数据库与网络层可有各自的内部 DTO，但不得直接作为 Feature 接口返回。本节按业务边界阅读，便于按类型查找。

| 分类 | 回答的问题 | 对象 |
| --- | --- | --- |
| 设备身份与产品上下文 | 这是什么设备、属于什么产品、能力与离线 binding 是否可信？ | 基础标识、产品与配置域、能力与能力来源、上下文不可用原因、绑定身份状态。 |
| 扫描、连接与运行时 | 发现了什么、连接进行到哪里、状态字段能否读取、断开后为何不可用？ | 连接状态、扫描候选与引用、连接尝试/失败、状态值、连接可用性。 |
| 输出控制 | 此刻能否输出、谁拥有输出权、提交如何收敛？ | target 与其分支、逻辑通道、owner、grant 状态与原因、控制帧、输出接口、提交结果。 |

<br>

### 3.1 基础标识

所有字符串标识（如 `logicalDeviceId`、`candidateId`、`profileId`）在有值时必须满足 `id.trim().isNotEmpty`。只有声明为可空的字段可以用 `null` 表示缺失。这里的 `trim()` 只用于判空，标识的存储和比较沿用其来源约定。各标识仍须满足自己的领域约束，例如 `profileId` 用于确认产品时必须匹配已知 Profile。整数 ID 与枚举按各自类型的约束校验。

| 名称 | Dart 类型 | 语义与约束 |
| --- | --- | --- |
| `logicalDeviceId` | `String` | Device 生成/确认的稳定业务标识；不得以 `platformDeviceId`、序列号或展示名替代。 |
| `connectionSessionId` | `int` | BLE Registry 为同一 `logicalDeviceId` 签发的正整数对外连接代次；每次确认新的物理/GATT 连接严格递增（见 1.3.4）。它是 Device 的 exact-session key；Manager 内部 transport 计数不对外暴露。 |

<br>
<br>

### 3.2 设备身份与产品上下文

#### 3.2.1 产品标识 `OmaoProductId`

```dart
enum OmaoProductId {
  omaoOne, // OMAO-ONE：双通道波形控制产品。
  omaoMio, // OMAO-MIO：MIO 吮吸控制产品。
}
```

已确认 Profile 映射的稳定产品身份。运行时快照的 `product` 类型为 `OmaoProductId`，由准入时确认的 Profile 决定。扫描请求的 `productIntent` 可以为 `null`，表示业务没有指定目标产品。

<br>

#### 3.2.2 产品配置域 `ConfigurationScope`

```dart
enum ConfigurationScope {
  omaoOne, // ONE 配置的独立持久化 Scope。
  omaoMio, // MIO 配置的独立持久化 Scope。
}

final class ConfigurationScopeForProduct {
  const ConfigurationScopeForProduct._();

  static ConfigurationScope resolve(OmaoProductId product) => switch (product) {
    OmaoProductId.omaoOne => ConfigurationScope.omaoOne,
    OmaoProductId.omaoMio => ConfigurationScope.omaoMio,
  };
}
```

`ConfigurationScopeForProduct` 是 Device 内部唯一的产品→配置域映射；当前映射是全函数且一对一。Scope 仅通过 `DeviceContextAvailable.configurationScope` 的非空 getter 对外暴露，并由非空 `product` 推导；`DeviceContextUnavailable` 没有 Scope 字段。Profile facts、binding 或 Feature 都不能自行填写 Scope。仅在 Repository 持久化边界转换成 `storageCode` 字符串。

<br>

#### 3.2.3 产品连接状态 `DeviceConnectionState`

```dart
// Device 对 Feature 暴露的生命周期；不直接暴露 BleConnectionState。
enum DeviceConnectionState {
  offline, // 当前不在运行时目录中，或底层连接已断开/失效。
  connecting, // 正在建立链路或发现 GATT 服务，尚不可输出。
  ready, // 已确认 Profile 的就绪连接；仍需 target 校验才能控制。
  reconnecting, // 链路恢复中，旧 session 不得继续用于输出。
  disconnecting, // 正在主动或被动断开，不能建立新的输出。
}
```

Device 将 BLE 的 `discovering` 映射为 `connecting`，将 `degraded`、`disconnected` 等底层失败/断开状态映射为 `offline`。Feature 不得依赖 BLE 状态枚举；`ready` 也不等于已获得控制权。

`DeviceConnectionState` 用于操作/业务生命周期的宽泛表达；运行时目录不能使用它，因为目录中不存在 `offline` 或 `connecting` 条目。Catalog、`DeviceRuntimeSnapshot` 与 Runtime event 使用以下更窄的类型：

```dart
// 已准入且尚未终止的 Catalog 条目唯一允许的状态。
enum DeviceRuntimeConnectionState {
  ready,
  reconnecting,
  disconnecting,
}
```

`RuntimeConnectionConfirmed` 固定创建 `ready` 条目，不接受任意状态；`RuntimeConnectionStateUpdated` 只接受上述三种活动状态。底层 `disconnected`、`offline` 或其他终态事实必须由 Coordinator 映射为 `RuntimeConnectionDisconnected`，而不是状态更新。这样目录、产品配额摘要和终态投影不会出现 `offline` 条目。

Catalog 的内部 exact-session entry 还保存不可变的 `OmaoProductId? admissionProductIntent`。它是初次连接通过准入时使用的原始产品约束，`null` 也必须原样保存，不能以已确认的 `product` 代替；它不属于对外 `DeviceRuntimeSnapshot`，不写入 binding、历史或终态表。恢复替换只能读取当前被替换 entry 的该字段，作为新 session 的同名 confirmed 字段；因此恢复仍执行与初次连接完全相同的产品匹配规则，而不依赖已变化的 UI 参数或猜测当前产品。

<br>

#### 3.2.4 设备能力 `DeviceCapability`

位置：`lib/features/device/domain/models/device_capability.dart`。

获取入口唯一位于 6.1 的 `DeviceProfileFactCatalog`。

Catalog 集中维护 Profile ID 与能力版本到 `DeviceCapability` 的映射。当前登记 ONE/MIO 的 v1 能力；未知 Profile 或非支持版本返回空。

**数据不变式** `supportedChannels` 必须非空、无重复、不可变，并按 `WaveformChannel.values` 的枚举顺序（`index` 升序）排列；`version >= 1`。`version` 是 Device 能力契约版本，不能解释为蓝牙协议版本、固件版本或 App 版本。`const` 不能验证或复制传入的 `List`，因此不是该对象的对外构造契约。

```dart
final class DeviceCapability {
  DeviceCapability._({
    required this.supportedChannels,
    required this.version,
  });

  factory DeviceCapability.create({
    required Iterable<WaveformChannel> supportedChannels,
    required int version,
  }) {
    final channels = supportedChannels.toList(growable: false);
    if (channels.isEmpty || channels.toSet().length != channels.length) {
      throw ArgumentError('supportedChannels must be non-empty and distinct');
    }
    if (version < 1) {
      throw ArgumentError.value(version, 'version', 'must be >= 1');
    }
    final sorted = [...channels]..sort((a, b) => a.index.compareTo(b.index));
    return DeviceCapability._(
      supportedChannels: List.unmodifiable(sorted),
      version: version,
    );
  }

  final List<WaveformChannel> supportedChannels;
  final int version; // >= 1

  bool supportsChannel(WaveformChannel channel) =>
      supportedChannels.contains(channel);
}
```

**字段说明**

| 接口 | 含义与调用约束 |
| --- | --- |
| `supportedChannels: List<WaveformChannel>` | 工厂复制为不可变列表，并按 `WaveformChannel.values` 的枚举顺序稳定排序；用于按能力渲染 UI 或校验配置。不得把缺失通道当作默认支持。 |
| `version: int` | 该能力定义的版本；读取 binding 缓存时必须与 Catalog 支持的版本匹配。 |
| `supportsChannel(WaveformChannel)` | 判断一个业务操作或配置通道是否允许。所有单/双通道分支应通过此接口判断。 |

`DeviceCapability.create` 的空通道、重复通道或非法版本表示 Catalog/内部构造错误，必须立即失败，不能静默去重或修复。Profile Catalog 查询本身仍可返回 `null`；调用方需处理未知 Profile 或不支持版本。处理示例：
```dart
if (capability == null) {
    // 未知 Profile 或不支持的 capability version
    return;
}

final channels = capability.supportedChannels;
```


<br>

#### 3.2.5 产品能力来源 `DeviceCapabilitySource`

```dart
enum DeviceCapabilitySource {
  confirmedConnection, // 来自本次已确认 Profile 的在线连接。
  bindingCache, // 来自已确认 binding 的离线本地缓存。
}
```

`bindingCache` 仅说明能力来自已确认本地缓存，不表示外设在线。

<br>

#### 3.2.6 上下文不可用原因 `DeviceContextUnavailableReason`

```dart
enum DeviceContextUnavailableReason {
  bindingNotFound, // 当前不在线，且没有可用于恢复的 binding。
  identityUnconfirmed, // binding 为 legacy 或身份信息未完成确认。
  unknownProfile, // 已确认 Profile 未映射到受支持业务产品/能力。
  unsupportedCapabilityVersion, // 产品已知，但缓存的能力版本不受当前应用支持。
  conflictingDevices, // 查询 ID 在线，且同产品已准入的不同逻辑设备数超过配置上限（见 6.4）。
}
```

`DeviceContextUnavailable` 只能携带此原因；调用方必须处理该分支，不能按名称或历史产品补造可用字段。

<br>

### 3.3 运行时状态值

#### 3.3.1 当前会话不可用原因 `DeviceStatusUnavailableReason`

```dart
enum DeviceStatusUnavailableReason {
  deviceMissing, // 逻辑设备不在当前运行时目录。
  connectionNotReady, // 设备存在，但连接尚未 ready。
}
```

该枚举只用于 `DeviceStatusUnavailable`，表达“当前没有可评估此字段的 exact session”。`unsupported`、`notObserved` 与 `readFailed` 不属于这个维度：它们是已进入可评估 session 后的字段读取结论。

<br>

#### 3.3.2 字段读取失败原因 `DeviceStatusReadFailureReason`

```dart
enum DeviceStatusReadFailureReason {
  transportReadFailed, // Core 已明确报告本次读取失败。
  malformedValue, // 输入类型或格式不符合字段合同。
  outOfRange, // 输入数值超出字段允许范围。
}
```

这是 Feature 可消费的稳定、类型化失败原因，用于展示、埋点或决定重试引导；不携带平台异常、原始 payload、字段 key 或堆栈。Telemetry Mapper 直接使用该枚举，不保留同义的内部失败枚举。

<br>

#### 3.3.3 状态值 `DeviceStatusValue<T>`

```dart
sealed class DeviceStatusValue<T extends Object> {
  const DeviceStatusValue();
}

final class DeviceStatusUnavailable<T extends Object>
    extends DeviceStatusValue<T> {
  const DeviceStatusUnavailable(this.reason);
  final DeviceStatusUnavailableReason reason;
}

sealed class DeviceStatusReadResult<T extends Object>
    extends DeviceStatusValue<T> {
  const DeviceStatusReadResult();
}

final class DeviceStatusAvailable<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusAvailable(this.value);
  final T value;
}

final class DeviceStatusNotObserved<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusNotObserved();
}

final class DeviceStatusUnsupported<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusUnsupported();
}

final class DeviceStatusReadFailed<T extends Object>
    extends DeviceStatusReadResult<T> {
  const DeviceStatusReadFailed(this.reason);
  final DeviceStatusReadFailureReason reason;
}
```

sealed 分支同时封死字段组合与状态维度：`DeviceStatusUnavailable` 只表示设备/连接前置条件不成立；`DeviceStatusReadResult` 表示当前已有可评估的 exact session，其分支只能是 `available`、`notObserved`、`unsupported` 或 `readFailed`。`DeviceStatusNotObserved` 表示尚未观察到本 session 的首个字段事实，不表示已经发起读取。只有 `DeviceStatusAvailable` 持有非空 `value`；只有 `DeviceStatusReadFailed` 持有类型化 `reason`；其他分支都不可能携带值或失败原因。Feature 应按 sealed 分支处理。新增可公开状态字段时，应将其作为 `DeviceStatusSnapshot` 的固定强类型字段，而不是让 Feature 使用任意字符串 key 读取遥测。

<br>

### 3.4 控制目标与 binding

#### 3.4.1 目标不可用原因 `DeviceTargetUnavailableReason`

```dart
enum DeviceTargetUnavailableReason {
  deviceMissing, // 指定 logicalDeviceId 不在运行时目录。
  productConflict, // 同产品已准入的不同逻辑设备数超过配置上限，与 6.4 的冲突判定一致。
  connectionNotReady, // 指定设备未完成连接/确认。
  outputUnavailable, // 连接就绪但当前没有输出资格。
}
```

Catalog 只接收已确认产品的会话。已确认的 Profile 若无法映射到受支持产品，Coordinator 在 4.1.2 的连接准入阶段返回 `DeviceConnectionFailed(unsupportedProfile)` 并断开该新会话。2.2.6 的 target resolver 先在同一份 Catalog 快照上按下表从上到下判断，返回首个命中的原因；前四项全部通过后，再检查同一 exact session 的 Manager 输出域。输出域没有 ready 槽位、正在停止、已安全停止失败或已 invalidated 时同样返回 `outputUnavailable`。两侧都通过才签发 target 并返回 `DeviceTargetAvailable`。

| 优先级 | 命中条件 | 返回原因 |
| --- | --- | --- |
| 1 | `deviceOf(logicalDeviceId) == null` | `deviceMissing` |
| 2 | 该产品按连接策略存在同产品设备冲突 | `productConflict` |
| 3 | 指定设备的 `connectionState != ready` | `connectionNotReady` |
| 4 | 指定设备的 `isOutputAvailable == false` | `outputUnavailable` |

例如，设备同时存在同产品冲突、正在重连且输出不可用时，返回 `productConflict`。冲突解除后若仍在重连，返回 `connectionNotReady`。连接恢复 ready 后若仍无输出资格，才返回 `outputUnavailable`。

<br>

#### 3.4.2 控制目标 `DeviceSignalControlTarget`

```dart
sealed class DeviceSignalControlTarget {
  const DeviceSignalControlTarget._();

  String get logicalDeviceId;
  int get connectionSessionId;

  @override
  bool operator ==(Object other) =>
      other is DeviceSignalControlTarget &&
      logicalDeviceId == other.logicalDeviceId &&
      connectionSessionId == other.connectionSessionId;

  @override
  int get hashCode => Object.hash(logicalDeviceId, connectionSessionId);
}

final class _DeviceSignalControlTarget extends DeviceSignalControlTarget {
  _DeviceSignalControlTarget.fromRuntime(DeviceRuntimeSnapshot runtime)
      : logicalDeviceId = runtime.logicalDeviceId,
        connectionSessionId = runtime.connectionSessionId,
        super._() {
    if (logicalDeviceId.trim().isEmpty || connectionSessionId <= 0) {
      throw StateError('invalid Device runtime session');
    }
  }

  @override
  final String logicalDeviceId;
  @override
  final int connectionSessionId;
}
```

`DeviceSignalControlTarget` 是唯一可传入控制接口的 target，是对外可持有、可传递但不可构造/实现的 opaque 值。Feature 只从 `DeviceTargetAvailable.target` 获得它，并传回 Device 的控制接口；不得 import 内部签发入口。

target 按 `(logicalDeviceId, connectionSessionId)` 判等。同一设备、同一 session 重复签发的两个 target 相等，同一设备重连后签发的 target 与旧 target 不相等。`deviceOutputControlStateProvider(target)` 直接以公开 target 为 family 参数，同一会话重复查询命中同一份控制状态。Manager 按这两个字段查找 5.1 的内部 BLE 槽位。`hashCode` 仅用于散列查找，相等性由两个字段共同决定。

这里的 `connectionSessionId` 必须是 BLE Registry 的对外 session 身份；公开 target、Catalog、telemetry key、输出槽位、grant、停止记录与断连 fence 使用同一值。`BleConnectionManager` 的局部 transport session 只能留在 BLE 内部验证其回调归属，不能参与 target 判等或作为 Device key。

私有构造限定了 target 的签发来源。Feature 可以保留该对象，其 `(logicalDeviceId, connectionSessionId)` 始终指向签发时的连接会话。Device 在以下时点负责校验：

- `requestOutput` 驱动的私有签发逻辑在签发 grant 前，必须确认 target 匹配当前 exact session，且该会话仍为 ready 并具备输出资格。若 owner 交接期间异步等待旧输出停止，等待结束后必须重新确认这些条件，再签发新 grant。
- 每次执行 `grant.output.submit(frame)` 或 `grant.output.submitIdle()` 时，必须核对同一组会话与输出条件，并确认 grant 的 owner 和授权代次仍匹配当前槽位。校验失败时返回类型化拒绝，禁止向 BLE 提交帧或停止命令。
- 会话断开、被替换或失去输出资格时，Manager 必须先同步关闭该会话的提交闸门并撤销旧 grant，再通知 Feature、执行异步停止。即使 Feature 仍持有旧引用或尚未收到通知，后续提交也必须被拒绝。对关闸前已通过校验的 `submit` 和 `submitIdle`，按 5.1 的交接顺序处理；旧 grant 的写入必须在交接的安全停止之前结束或取消。

2.2.6 的 target resolver 与私有实现位于同一 Dart library。resolver 从当前 Catalog 取得 current exact session，并用该键查询 Manager 的内部输出域；只有两侧均可用的分支才调用 `_DeviceSignalControlTarget.fromRuntime`。该构造函数是唯一签发入口，在 release 模式也执行 ID 和 session 校验。即使其他库直接 import 该文件，也只能经 resolver 取得 target。若已准入的数据仍违反标识约束，按内部不变式错误记录诊断。

<br>

#### 3.4.3 可控制目标返回结果 `DeviceTargetAvailable`

```dart
class DeviceTargetAvailable extends DeviceTargetAvailability {
  const DeviceTargetAvailable({required this.target, required this.product});
  final DeviceSignalControlTarget target;
  final OmaoProductId product;
}
```

<br>

#### 3.4.4 不可控制目标返回结果 `DeviceTargetUnavailable`

```dart
class DeviceTargetUnavailable extends DeviceTargetAvailability {
  const DeviceTargetUnavailable(this.reason);
  final DeviceTargetUnavailableReason reason;
}
```

`DeviceTargetAvailable` 与 `DeviceTargetUnavailable` 是 2.2 的 `DeviceTargetAvailability` 密封分支。

`DeviceTargetUnavailableReason` 只表达合法运行时事实下的业务不可用，例如设备已不存在、尚未 ready 或输出能力暂不可用。BLE → Device 输入出现空串、全空白的逻辑 ID 或非正 session 时，Coordinator 记录诊断并拒绝准入。若该次尝试已经建链，Coordinator 用 Registry 返回的本次连接引用请求清理；仅收到迟到状态或断开事件时，忽略该事件，避免按逻辑 ID 误断新会话。Reducer 的防御性校验仅返回原 state（见 4.4）。Registry 在分配边界按 1.3.4 保证新 session 严格递增，并在分配失败时终止连接。Device 不保存离线 watermark：它只拒绝与当前 accepted/Catalog exact session 不匹配的迟到事件。上述情况均不得构造 `DeviceTargetUnavailable(sessionInvalid)`，也不得创建 RuntimeCatalog 条目、target、participant 或 grant。

<br>

#### 3.4.5 绑定身份状态 `DeviceBindingIdentityStatus`

```dart
enum DeviceBindingIdentityStatus {
  resolved, // 身份、Profile 与能力版本已确认，可作为离线上下文候选。
  legacy, // 旧记录或缺少确认字段；仅可展示，不能恢复能力。
}
```

`DeviceBinding` 的持久化内部还可保存 `profileId`、能力版本、序列号或平台 ID，以供 Device 校验 binding；这些不是 Feature 的运行时事实，不能用于构造 target。

Repository 在读取记录时统一计算公开的 `identityStatus`。只有存储标记为 `resolved`、`logicalDeviceId` 和 `profileId` 均为非空白字符串、且 `capabilityVersion >= 1` 时，才投影为 `resolved`。任一条件不满足即投影为 `legacy`，包括标记为 `resolved` 但字段缺失的旧记录。此规则同时适用于 binding 列表和按逻辑 ID 查询；读取投影无需回写。字段齐全表示曾完成确认，当前应用能否恢复该 Profile 与能力版本由 6.4 单独判定。

<br>

#### 3.4.6 逻辑输出通道 `WaveformChannel`

位置：`lib/core/devices/models/device_channel.dart`。

```dart
enum WaveformChannel {
  swing, // 摇摆输出通道；当前由 OMAO-ONE 支持。
  vibration, // 震动输出通道；当前由 OMAO-ONE 与 OMAO-MIO 支持。
}
```

该组件是 Core 的共享领域契约，目前只有 `swing`、`vibration` 两个稳定业务通道。Controller 的 `domain/models/waveform.dart` 只作 re-export 以兼容既有导入；它不再定义另一套枚举，也不存在 Device ↔ Controller 的通道转换层。

**职责。** 为 Device 能力、Controller 波形/常用槽位/持久化，以及业务侧的通道选择提供同一个类型。`WaveformChannel` 为所有通道集合，不代表设备支持，Device 由 `DeviceCapability.supportedChannels` 声明该产品实际支持的子集：ONE 为 `swing` + `vibration`，MIO 为 `vibration`。

<br>

### 3.5 扫描与连接操作

#### 3.5.1 扫描候选引用 `DeviceDiscoveryCandidateRef`

```dart
final class DeviceDiscoveryCandidateRef {
  DeviceDiscoveryCandidateRef._(this._sessionIdentity, {
    required this.discoverySessionId,
    required this.candidateId,
  });

  final Object _sessionIdentity;
  final int discoverySessionId;
  final String candidateId;
}
```

每次签发都创建一个新的 ref 实例。Feature 从 `DeviceDiscoveryCandidate.ref` 取得原对象并传回。两个字段仅用于标识本轮扫描与候选，允许在不同 Coordinator 或账号中重复。ref 按对象身份校验：当前账号的活动 `_DiscoverySession` 用 `Map.identity()` 保存已签发 ref 到最新 BLE 候选的映射。只有表中的原对象才可用于连接，禁止按字段重建引用或回退查找。

- 同一轮扫描中，持续存在的候选沿用原 ref，快照刷新只更新其 BLE 候选。只有收到该 session 的新候选快照且其中已无该项时，才因候选消失移除映射；再次出现时签发新对象。
- 首次进入多候选选择时，Coordinator 先为每个有效 ref 保存该次快照中 Registry 签发的 BLE 候选原对象，再释放本操作的扫描订阅（候选载荷的生存期见 8.1）；自然停扫后进入选择也走同一规则。此后忽略本轮迟到的扫描快照。列表中的名称和 RSSI 表示最后观测值，停扫后无法据此判断设备是否已离开。
- 选择窗口默认 30 秒，由 Device 组合根配置。此处“前台”按 Flutter 应用生命周期判定：只有 `AppLifecycleState.resumed` 累计自然时间。`inactive`（包括系统弹窗引起的暂时失焦）、`hidden`、`paused`、`detached` 及尚未取得生命周期状态时均暂停计时。普通应用内弹窗若未改变 `resumed` 状态，继续计时。
- 首次进入选择阶段时按当前状态启动或暂停计时。离开 `resumed` 时，Coordinator 用可注入的自然时间时钟（如 `DateTime.now`）结算本段并取消计时器；重新进入 `resumed` 时从剩余时长继续。同类状态间切换和重复通知不重复结算或启动计时器。后台停留和设备休眠不计入，页面重建或再次订阅不改变剩余时间。设备自然时间调整时按读取到的时间计算，单段经过时间不得为负。
- 定时回调、生命周期切换及消费 ref 前均核对当前操作与剩余时间。若累计时间已耗尽（含离开 `resumed` 时恰好到点），同步撤销全部 ref、释放本轮候选并一次性发布 `DeviceDiscoveryCompleted(selectionExpired)`；迟交选择返回 `staleOperation`，不发起 BLE。若耗尽前已消费 ref，取消选择计时器，后续连接结果由 Registry 给出。旧计时器不得清理后续扫描。
- 开始新扫描、主动终止、切换账号或销毁持有会话的 Coordinator/Provider 时，同步使旧 session 失效并清空映射，再异步取消订阅和 timer。新实例使用新表。旧实例的动作、扫描回调和 timer 必须先确认其账号作用域与 session 对象仍为当前活动实例，失效实例不能继续连接或向新作用域发布状态。
- 手动选择和自动连接共用同一消费入口，在首次异步等待前按 ref 对象查表并同步完成扫描到连接的交接：取出候选，关闭该 session 的候选选择，撤销其余 ref。每个 ref 私有保存所属扫描的身份标记（每轮新建一个 `Object()`，按 `identical` 比较）；先核对句柄、阶段和标记，再查活动表。标记匹配但查表未命中时返回 `candidateUnavailable`，跨轮或阶段失效返回 `staleOperation`。连接中的 `DeviceConnectionAttempt` 不携带 ref。

验收时令新旧实例生成完全相同的两个字段值，再分别传入旧 ref 和新 ref。覆盖 Coordinator/Provider 重建、账号切换，以及同轮候选消失后重新出现；旧 ref 必须被拒绝，新 ref 只能成功消费一次。

<br>

#### 3.5.2 扫描候选 `DeviceDiscoveryCandidate`

```dart
class DeviceDiscoveryCandidate {
  const DeviceDiscoveryCandidate({
    required this.ref,
    required this.displayName,
    this.rssi,
  });

  final DeviceDiscoveryCandidateRef ref;
  final String displayName;
  final int? rssi;
}
```

用于候选选择页面的最小展示模型。`rssi` 是可选的信号强度提示，不是距离或身份依据；该对象不暴露平台设备 ID、MAC、广播 payload、产品、能力或控制 target。

- **名称**：Coordinator 对广播名称做 `trim()`，缺失或全空白时将 `displayName` 置为 `''`。选择页和连接中页面都将空名称显示为本地化的“未命名设备”。不同 ref 即使同名也各占一行；冻结的选择列表中若展示名重复（包括多个未命名设备），按该列表内的出现顺序显示“名称（1）”“名称（2）”。序号只用于显示，点击始终传回该行的 ref。
- **信号强度**：本方案将 `-127..20` dBm（含端点）作为候选展示的取值范围。缺测、平台明确标为无效的读数或超出范围的值统一映射为 `null`，候选仍保留。有值时可显示原始 dBm；为 `null` 时省略信号提示，不以零值或满格代替。页面沿用 4.3 的列表顺序。

<br>

#### 3.5.3 连接操作失败原因 `DeviceConnectionOperationFailure`

```dart
enum DeviceConnectionOperationFailure {
  scanFailed, // 扫描失败的统一公开原因，含 BLE 的 startFailed 与 scanFailed。
  candidateUnavailable, // 当前操作已接受选择并进入连接后，Registry 报告候选已不可连接。
  identityUnconfirmed, // 已建立链路，但无法确认硬件身份或 Profile。
  unsupportedProfile, // BLE 已确认 Profile，但 Device Catalog 没有对应的受支持产品事实。
  productMismatch, // 已确认产品不符合本次 productIntent。
  productConnectionLimitReached, // 该产品已达到 Device 允许的同时连接数量。
  connectionFailed, // 连接、服务发现或确认流程失败，且不属于以上更具体原因。
}
```

`scanFailed` 只足以提示重试。只有另有明确的蓝牙开关或权限状态时，页面才提示开启蓝牙或授权。`adapterUnavailable` 属于 3.7 的连接可用性原因。

**扫描正常完成原因**

```dart
enum DeviceDiscoveryCompletionReason {
  noCandidates, // 扫描正常结束，且没有可连接候选。
  selectionExpired, // 已停扫的候选选择窗口到期，可重新扫描。
}
```

`DeviceDiscoveryCompletionReason` 表示正常流程的终态，只出现于 `DeviceDiscoveryCompleted`；不能与 `DeviceConnectionOperationFailure` 混用。后者只出现于 `DeviceConnectionFailed`，用于页面提示或重试策略，不能据此推断任何候选设备的产品能力或在线状态。

<br>

### 3.6 输出控制

#### 3.6.1 输出业务来源 `DeviceOutputOwner`

```dart
enum DeviceOutputOwner {
  preset, // 用户手动/预设控制产生的输出。
  resonance, // 共鸣等同步播放业务产生的输出。
  story, // 剧情等需要独占控制流程产生的输出。
}
```

这是 Device 仲裁所需的稳定业务来源标识，不是 BLE lease、页面实例或用户 ID。新增会竞争设备输出的 Feature 时，必须先扩展此枚举及仲裁策略，不能自行伪造字符串来源。

<br>

#### 3.6.2 输出控制状态 `DeviceOutputControlStatus`

```dart
enum DeviceOutputControlStatus {
  idle, // 该 target 当前没有业务来源持有输出授权。
  transitioning, // 正在安全停止旧来源并切换至新的仲裁结果。
  granted, // activeOwner 已获得该 target 当前会话的输出授权。
  revoked, // 先前授权已被撤销；应停止业务播放并重新查询 target。
  unavailable, // 当前无法为该 target 建立或维持输出控制域。
}
```

`granted` 表示当前 grant 持有该 target 的输出授权，不代表其他来源也可写入；`idle` 也不表示设备离线。完整状态快照模型见下节。

<br>

#### 3.6.2.1 输出控制状态快照 `DeviceOutputControlState`

```dart
final class DeviceOutputControlState {
  const DeviceOutputControlState.idle(
    DeviceSignalControlTarget target, {
    required int revision,
  }) : this._(target, DeviceOutputControlStatus.idle, revision: revision);

  const DeviceOutputControlState.transitioning(
    DeviceSignalControlTarget target, {
    required int revision,
  }) : this._(target, DeviceOutputControlStatus.transitioning, revision: revision);

  DeviceOutputControlState.granted(
    DeviceOutputGrant grant, {
    required int revision,
  })
      : this._(grant.target, DeviceOutputControlStatus.granted,
            revision: revision,
            activeOwner: grant.owner, activeGrantId: grant.id);

  const DeviceOutputControlState.revoked(
    DeviceSignalControlTarget target,
    DeviceOutputRevocationReason reason, {
    required int revision,
  }) : this._(
          target,
          DeviceOutputControlStatus.revoked,
          revision: revision,
          revocationReason: reason,
        );

  const DeviceOutputControlState.unavailable(
    DeviceSignalControlTarget target, {
    required int revision,
  }) : this._(
          target,
          DeviceOutputControlStatus.unavailable,
          revision: revision,
        );

  const DeviceOutputControlState._(this.target, this.status, {
    required this.revision,
    this.activeOwner,
    this.activeGrantId,
    this.revocationReason,
  });

  final DeviceSignalControlTarget target;
  final DeviceOutputControlStatus status;
  final int revision;
  final DeviceOutputOwner? activeOwner;
  final DeviceOutputGrantId? activeGrantId;
  final DeviceOutputRevocationReason? revocationReason;

  bool isActive(DeviceOutputGrant grant) =>
      status == DeviceOutputControlStatus.granted &&
      target == grant.target &&
      activeOwner == grant.owner &&
      identical(activeGrantId, grant.id);
}
```

Manager 和状态投影都经对应公开构造函数创建快照；私有构造函数只供这些入口转调。

| 状态 | activeOwner / activeGrantId | revocationReason |
| --- | --- | --- |
| `idle`、`transitioning`、`unavailable` | 均为 `null` | `null` |
| `granted` | 从同一份已签发 grant 取得，两者均有值 | `null` |
| `revoked` | 均为 `null` | 必填的撤销原因 |

- `granted` 状态的 `activeGrantId` 与当前 grant 的 `id` 是同一个对象，其余状态的 `activeGrantId` 均为 `null`。新请求重新获批时分配新标识；同一有效请求的重复调用复用原 grant。状态相等判断和 Provider 通知须包含该标识，晚订阅者读取最新快照即可判定手里的 grant 是否有效。标识只供比对，提交与释放仍须通过 grant。
- `revision` 是同一 exact target 控制状态的单调序号；每次可观察状态变更都必须递增。它不是 grant ID，也不跨 session 比较。Feature 仍应使用 `isActive(grant)` 判断自己持有的 grant 是否有效，不能只比较 revision。

<br>

#### 3.6.3 输出授权拒绝原因 `DeviceOutputRejectionReason`

```dart
enum DeviceOutputRejectionReason {
  targetUnavailable, // target 已失效、连接未 ready，或不再允许输出。
  outputDomainUnavailable, // 连接存在，但该会话的 Device 输出控制域尚未建立。
  policyRejected, // 当前产品或安全仲裁策略明确拒绝本次来源切换。
  safetyStopFailed, // 切换前未能确认停止旧输出，因安全原因拒绝继续。
}
```

拒绝结果不携带 BLE 异常、底层设备 ID 或其他来源的内部状态。页面按原因提示：控制域尚未就绪时可在就绪后重试；收到 `safetyStopFailed` 时立即停止本地生产者，提示断开并重新连接。只有取得新 session 的 target 后才能重新申请授权。

<br>

#### 3.6.4 输出授权撤销原因 `DeviceOutputRevocationReason`

```dart
enum DeviceOutputRevocationReason {
  replaced, // 按仲裁策略，另一业务来源已接管同一 target。
  productConflict, // Catalog 检测到同产品连接冲突，Coordinator 已施加安全互锁。
  connectionLost, // 当前连接断开或降级，无法继续输出。
  sessionReplaced, // 同一逻辑设备重连，旧 connectionSessionId 已失效。
  targetUnavailable, // target 不再满足输出前置条件。
  outputWriteFailed, // 已接受的普通帧在首次写或周期重发时写失败或超时。
  safetyStopFailed, // 旧写未能排空或安全停止写失败，该 exact session 禁止再次授权。
}
```

撤销是 Device 的最终事实；Feature 收到 `revoked` 状态，或 submit / submitIdle 返回 `grantRevoked` / `targetUnavailable` / `safetyStopFailed` 后，必须停止对应生产者，不能等待旧 grant 恢复。`invalidFrame` / `unsupportedChannel` 只拒绝当前帧，不属于授权撤销，按共同控制约束保留仍有效的 grant 与此前合法调度。

<br>

#### 3.6.5 逻辑控制帧 `DeviceSignalFrame`

```dart
class DeviceSignalFrame {
  DeviceSignalFrame({
    required Map<WaveformChannel, int> levels,
    this.durationMs,
    this.delayMs,
  }) : levels = Map.unmodifiable(levels);

  final Map<WaveformChannel, int> levels;
  final int? durationMs;
  final int? delayMs;
}
```

`DeviceSignalFrame` 是不可变的提交请求，不在构造函数中抛出参数校验异常。`submit()` 统一校验：`levels` 必须非空、每个强度必须为 `0..100`、`durationMs`（如提供）必须大于 `0`、`delayMs`（如提供）必须大于等于 `0`；在 target 与 grant 校验均通过后，任一帧条件不满足即返回 `DeviceOutputSubmissionStatus.invalidFrame`（完整优先级见 3.6.7）。缺失的 `WaveformChannel` 按 `0` 处理。这是跨 Profile 的逻辑帧，不是 BLE payload；Device 在参数校验后确认可行后编码。要停止当前 grant 的输出使用 `submitIdle()`，不以空 `levels` 表示停止；它走该 exact target 的 `Router.stop(target)`，不构造普通 signal。

**生效时间与替换规则**

同一 exact target 的当前 grant 同时只保留一帧。`t` 取成功入队时的单调时间。Manager 在首次异步等待前按 3.6.7 完成校验，在同一同步步骤中读取 `t`、安装新帧代次、替换待派发帧并登记写入或定时任务。此时 `submit` 的结果即确定为 `accepted`。开始时刻固定为 `start = t + (delayMs ?? 0)`；有持续时间时截止于 `end = start + durationMs`。队列拥塞和 BLE 等待均计入这个窗口，出队和重试沿用原起止时刻。

Manager 通过内部 `DeviceOutputClock` 读取单调 `now` 并登记定时回调；生产实现使用单调计时器，组件测试注入可推进的时钟。时钟不属于 Feature API，也不得改由 Adapter、Profile 或协议编码器解释 `delayMs` / `durationMs`。

| 字段 | 值 | 输出行为 |
| --- | --- | --- |
| `delayMs` | `null` 或 `0` | 立即具备派发资格。 |
| `delayMs` | 正数 | 到 `start` 才可派发；等待期间保持空闲。若上一帧已在输出，先按该槽位的写入顺序停止上一帧。 |
| `durationMs` | `null` | 从 `start` 起持续维持该帧，直到被后续帧替换、显式停止或授权失效。 |
| `durationMs` | 正数 | 有效窗口为 `[start, start + durationMs)`。到期时取消重发并自动执行一次该帧的停止，成功后 grant 仍可提交下一帧。首次派发已错过窗口时跳过整帧，部分错过只输出剩余时长。 |

- **新帧**：只有通过校验且被接受的新帧才替换上一帧。若 A 尚在队列中，B 成功入队就替换 A，无需等待 A 出队；A 已返回的 `accepted` 保持有效，其尚未派发的输出、重发和帧专属定时停止全部跳过。已发起的不可取消写以及为停止实际在途或正在输出的旧信号所需的安全停止，仍按 5.1 完成。延迟新帧等待的是空闲时段；若旧输出的停止仍在途，新帧须等待停止成功，并再次核对自己的有效窗口。被拒绝的提交保留原帧及其截止时间。
- **显式停止与会话结束**：有效 grant 的 `submitIdle()` 立即使该 grant 的帧及定时任务失效，并对该会话执行停止。释放、接管、断连或会话替换先同步关闸并作废帧，再按 5.1 处理在途写入和安全停止。旧任务不能在重连后重放。自动停止或交接所需的停止失败，沿用 `safetyStopFailed` 撤销路径。
- **同一 grant 内的竞态**：槽位为每个被接受的帧分配独立代次。延迟开始、重发、到期停止在实际派发前都核对 exact session、grant 和帧代次，并走同一槽位的串行写入路径。若旧停止已进入不可取消的写入，必须等它结束才能写新帧；若新帧已先完成替换，迟到的旧停止直接丢弃。

**同一 grant 的显式 idle 与新帧**

顺序取 Manager 对两个有效调用完成同步登记的先后，调用方无需先等待前一个 Future。被拒绝的调用不占队列位置，也不影响另一个调用。

| 登记顺序 | 对 transport 和调用结果的约束 |
| --- | --- |
| `submit(A) → submitIdle()` | idle 同步作废 A 及其定时任务。A 尚未派发时跳过；已进入不可取消的写时，先等该写结束，再执行停止。A 的入队结果仍为 `accepted`。 |
| `submitIdle() → submit(B)` | B 可按原入队时间取得 `accepted`。显式 idle 无论仍在队列还是已发起写入，都必须先完成；后来的帧代次不能取消它。停止成功后才允许 B 写入，并复核授权及 B 的原时间窗口。若此时已到期，跳过 B。 |

- `submitIdle()` 等待同一 stop ticket 的最终 outcome：`Stopped` 或 `AlreadyInactive` 返回 `accepted`，`TargetUnavailable` 返回 `targetUnavailable`，`SafetyStopFailed` 返回 `safetyStopFailed`。后两者都不允许后续帧越过本次 idle。
- `SafetyStopFailed` 还使 Manager 关闸、撤销 grant 并丢弃其后所有待派发帧。撤销先于 idle 派发时按 5.1 的撤销流程收尾。验收分别挂起队列和停止写，验证 B 在停止成功前零写入，停止失败后也零写入；反向顺序验证 A 不会在停止后重启。
- 验收使用可控时钟并检查 transport 写入顺序。
  - 例如在 0 ms 接受 A（延迟 100 ms，持续 50 ms），则 100 ms 前没有 A 的输出，150 ms 起自动停止。
  - 若 80 ms 接受立即生效的 B，则 100 ms 不启动 A，150 ms 也不停止 B。
  - 另覆盖 A 已启动时被 B 替换、延迟期间 idle/释放/断连、旧停止已在途，以及过期回调晚到的情况。
- **队列拥塞验收**：挂起前一笔 transport 写入，A 在 0 ms 入队，B 在 20 ms 入队并替换 A。B 的延迟为 30 ms、持续 40 ms，有效窗口固定为 [50, 90) ms。分别在 40、70、90 ms 解除阻塞：
  - A 在三种情况下均无写入。
  - B 分别等到 50 ms 才可派发、最多输出剩余 20 ms、完全跳过正强度写入。
  - 断言 A 与 B 的提交结果均为 `accepted`。

<br>

#### 3.6.6 逻辑设备输出 `DeviceSignalOutput`

```dart
abstract interface class DeviceSignalOutput {
    Future<DeviceOutputSubmissionResult> submit(DeviceSignalFrame frame);
    Future<DeviceOutputSubmissionResult> submitIdle();
}
```

`DeviceSignalOutput` 仅由 `DeviceOutputGrant` 持有，封装精确 target、会话和来源的授权。它不暴露或返回 BLE connection、GATT、lease、端口或底层协议对象。

<br>

#### 3.6.7 输出提交结果 `DeviceOutputSubmissionResult`

```dart
enum DeviceOutputSubmissionStatus {
  accepted, // 已接受逻辑帧，Device 将其提交给当前已授权会话。
  targetUnavailable, // target 已失效、断开或不再 ready。
  grantRevoked, // exact target 仍可输出，但本 grant 已失效。
  unsupportedChannel, // 帧包含当前产品能力不支持的逻辑通道。
  invalidFrame, // 帧为空、违反通道值域或时序约束。
  safetyStopFailed, // 停止旧输出失败，Device 拒绝继续提交。
}

class DeviceOutputSubmissionResult {
  const DeviceOutputSubmissionResult({
    required this.status,
    this.reason,
  });

  final DeviceOutputSubmissionStatus status;
  final String? reason;

  bool get isAccepted => status == DeviceOutputSubmissionStatus.accepted;
}
```

Manager 对同一次 `submit` 按下表顺序判定，首个命中即返回。判定使用当前 exact session 和槽位事实；前置校验被拒绝时不替换原帧、不调度 BLE 写入。

| 顺序 | 条件 | 结果 |
| --- | --- | --- |
| 1 | exact session 已替换或不存在、连接非 ready、已失去输出资格或槽位已销毁 | `targetUnavailable` |
| 2 | target 仍可输出，但 grant 闸门已关闭，或 owner、授权代次与当前授权不匹配 | `grantRevoked` |
| 3 | levels 或时间参数违反 3.6.5 的值域和结构约束 | `invalidFrame` |
| 4 | 帧结构合法，但显式指定了当前产品不支持的通道 | `unsupportedChannel` |
| 5 | 校验通过，槽位已安装本帧并登记其任务（3.6.5 的入队时刻） | `accepted` |

`submitIdle()` 同样先检查第 1、2 项，再执行停止。`safetyStopFailed` 是等待停止的调用结果：例如 `submitIdle()` 等待实际停止失败或超时时返回；同时按 5.1 关闭闸门并发布撤销原因。已返回 `accepted` 的异步任务随后停止失败，通过状态投影通知持有者。排队期间 target 或 grant 失效时，派发前仍按第 1、2 项复核。

例如，同一个空帧用已断连设备的旧 grant 提交，返回 `targetUnavailable`；设备仍 ready 但 grant 已被替换，返回 `grantRevoked`；当前有效 grant 提交该帧，才返回 `invalidFrame`。

`reason` 仅用于可展示或诊断的补充信息，不能包含 BLE payload、平台 ID 或可用于重新建立授权的内部 token。`accepted` 表示 Device 接受本次逻辑帧，不承诺外设已经完成物理动作。

<br>

#### 3.6.8 输出申请句柄与结果 `DeviceOutputRequest`

```dart
abstract interface class DeviceOutputRequest {
  Future<DeviceOutputGrantResult> get result;
  Future<DeviceOutputCancelResult> cancel();
}

enum DeviceOutputCancelResult { cancelled, alreadyCancelled, alreadyCompleted }
```

```dart
sealed class DeviceOutputGrantResult {
  const DeviceOutputGrantResult();
}

class DeviceOutputGranted extends DeviceOutputGrantResult {
  const DeviceOutputGranted(this.grant);
  final DeviceOutputGrant grant;
}

class DeviceOutputRejected extends DeviceOutputGrantResult {
  const DeviceOutputRejected(this.reason);
  final DeviceOutputRejectionReason reason;
}

final class DeviceOutputCancelled extends DeviceOutputGrantResult {
  const DeviceOutputCancelled();
}

// 每次成功签发时创建一个新实例，按对象身份比较。
final class DeviceOutputGrantId {
  DeviceOutputGrantId._();
}

class DeviceOutputGrant {
  const DeviceOutputGrant._({
    required this.id,
    required this.target,
    required this.owner,
    required this.output,
  });

  final DeviceSignalControlTarget target;
  final DeviceOutputOwner owner;
  final DeviceOutputGrantId id;
  final DeviceSignalOutput output;
}
```

`DeviceOutputRequest` 只代表一个 exact session 的一次申请，不能提交输出。`DeviceOutputGrantResult` 只表示该申请的唯一终态，不能代替持续状态订阅；`DeviceOutputGrant` 只能由 Device 创建，业务协调器可跨页面生命周期持有有效 grant，但不得跨连接会话使用。结果、取消与 grant 签发的竞争语义及调用方义务见 2.6.1；申请结果与状态流的关联、以及状态流订阅保证见 2.6.3。

<br>
<br>

### 3.7 连接可用性与展示

#### 3.7.1 连接尝试 `DeviceConnectionAttempt`

```dart
class DeviceConnectionAttempt {
  const DeviceConnectionAttempt({required this.displayName});
  final String displayName;
}
```

`DeviceConnectionAttempt` 只用于 `DeviceConnecting` 分支展示“正在连接哪台设备”。它在 Coordinator 消费候选 ref 时创建，不含 `DeviceDiscoveryCandidateRef`、候选 ID、平台 ID、MAC、RSSI、Profile、产品或能力；不能用于重新发起连接或构造任何业务目标。

<br>

#### 3.7.2 连接可用性 `DeviceConnectionAvailability`


```dart
enum DeviceConnectionUnavailableReason {
  userDisconnected,
  linkLost,
  recoveryExhausted,
  adapterUnavailable,
  transportFailed,
  unknown,
}

sealed class DeviceConnectionAvailability {
  const DeviceConnectionAvailability();
}

final class DeviceConnectionAvailable extends DeviceConnectionAvailability {
  const DeviceConnectionAvailable(this.runtime);
  final DeviceRuntimeSnapshot runtime; // ready / reconnecting / disconnecting
}

final class DeviceConnectionUnavailable extends DeviceConnectionAvailability {
  const DeviceConnectionUnavailable({
    required this.reason,
    this.connectionSessionId,
  });

  final DeviceConnectionUnavailableReason reason;
  final int? connectionSessionId;
}
```

<br>
<br>

## 4 运行时

```text
Feature 操作 / BLE Registry 事件
              ↓
DeviceConnectionCoordinator ← DeviceConnectionPolicy
              ↓ Runtime 事件
DeviceRuntimeReducer
              ↓ 写入内部状态
DeviceConnectionRuntimeCatalog
```

<br>

### 4.1 设备连接协调器 `DeviceConnectionCoordinator`

`DeviceConnectionCoordinator` 是 device 层对业务层提供明确设备连接的内部协调器。负责：

- 接收扫描、连接、断开等命令；
- 调用 BLE Registry，订阅其的连接事件；
- 维护短生命周期的扫描/连接操作状态；
- 在 runtime session 已发布后，以 best-effort 写 binding/历史；
- 把 Registry 的事实提交给 `DeviceConnectionRuntimeCatalog`。

**Coordinator 内部模块分工**

下表是一个 Coordinator 内部的职责切分，不要求每行都成为独立的有状态对象；可以是私有类或同一串行 Coordinator 中的私有方法组。它们不导出给 Feature，不创建额外 Provider，也不允许绕过 Coordinator 直接互调 BLE 或 Catalog。

| 内部模块 | 唯一负责的状态/动作 | 输入 | 输出与禁止事项 |
| --- | --- | --- | --- |
| 扫描操作编排 | `_DiscoverySession`、扫描订阅、候选 ref、自动连接 timer 与选择期限。 | `startDiscovery` / operation 句柄、BLE discovery 事件。 | 发布扫描/候选操作状态，按 Policy 发起内部连接；不做 Profile 准入或写 runtime。见 4.1.1。 |
| 初次连接 wrapper | 消费候选后的一次用户连接尝试及其操作状态映射。 | 当前 `_DiscoverySession`、已消费候选、BLE confirmed/failure。 | 调用内部准入并映射 `Connecting` / `Failed` / `Completed`；不自行写 Catalog，也不供恢复路径复用。见 4.1.2。 |
| 准入提交 | admission gate、pending reservation、`acceptedSessionKeys`、已接受连接意图，以及 Profile 冻结事实的提交。 | `_InitialConnectionAdmission` 或 `_RecoveryReplacementAdmission`。 | 解析 Profile、执行 Policy、提交 Reducer/Catalog、替换时清理旧遥测，返回内部准入结果；不读取 ref 或发布操作状态。见 4.1.3。 |
| runtime 生命周期投影 | 已准入 session 的状态更新、终止、恢复替换触发与迟到事件过滤。 | `watchConnections()` 的 Registry 事实。 | 仅投递 exact-session runtime event 或构造恢复准入；不得补发 confirmed、创建扫描操作或直接删除新 session。见 4.1.5。 |
| 遥测增量投影 | 消费 scope 绑定的 telemetry delivery lease，将一次源操作的 delta 以 exact session 写入 Store。 | `openSubscription(onDelta:)` 回调的 `BleScopedTelemetryDelta`。 | 原样传递 BLE 分配的 sourceRevision，校验 scope/lease 后使用冻结 Profile facts 映射、提交并确认；不得从连接快照或累计 Map 补号。见 4.1.5、6.2、6.3。 |
| 主动断连编排 | 一次业务主动断连所捕获的 exact session fence。 | `disconnect(logicalDeviceId)`、Catalog 当前 snapshot。 | 先让 Manager 终止输出，再调用 Registry 精确断开；不乐观删除 runtime、不参与 owner 仲裁。见 4.1.4。 |
| 提交后持久化副作用 | confirmed binding 与连接/产品历史的 best-effort 写入。 | 已成功提交的初次或恢复准入事实。 | 仅记录诊断和重试机会；失败不回滚 runtime、grant 或操作结论。见 4.1.2、7.1。 |

`DeviceConnectionPolicy`、`DeviceRuntimeReducer`、`DeviceConnectionRuntimeCatalog`、`DeviceTelemetryStore`、`DeviceControlManager` 和 BLE Registry 都是 Coordinator 调用或驱动的相邻组件，不属于 Coordinator 的内部模块；各自仍按第 4、5、6 节维护自己的状态与不变式。

<br>

#### 4.1.1 扫描编排

Coordinator 负责扫描会话和所有副作用，不负责候选数量、自动连接窗口或产品准入等规则判断。其扫描处理顺序固定为：

```mermaid
flowchart TD
    A["Feature：startDiscovery(productIntent?)"]
    B["同步安装新操作，作废旧句柄、timer 和 ref"]
    C["发布 DeviceDiscovering([])<br/>释放旧操作的订阅，再订阅当前操作"]
    D["BLE 候选快照<br/>或正常扫描结束事实"]
    E{"仍属于当前<br/>DiscoverySession？"}
    F["规范化候选并标记 scanEnded<br/>删除 BLE 原始字段，创建 session-bound ref"]
    G["DeviceConnectionPolicy<br/>evaluateDiscovery"]
    H{"DeviceDiscoveryDecision"}
    I["KeepDiscovering<br/>保持扫描，发布 DeviceDiscovering([])"]
    J["ScheduleAutoConnect<br/>发布 DeviceDiscovering([candidate])<br/>创建/保留 timer"]
    K["RequireCandidateSelection<br/>冻结候选、释放本操作的订阅，发布候选选择状态"]
    L["timer 到期：重新读取当前快照<br/>再次 evaluateDiscovery"]
    M{"session / ref / 最新决策<br/>仍匹配？"}
    N["内部 _connectCandidate()<br/>进入 4.1.2"]
    Q["CompleteDiscovery(noCandidates)<br/>发布 DeviceDiscoveryCompleted"]
    O["忽略迟到快照"]
    P["仅处理当前操作<br/>持有者取消 → Idle；扫描异常 → scanFailed"]

    A --> B --> C --> D --> E
    E -->|否| O
    E -->|是| F --> G --> H
    H -->|KeepDiscovering| I
    I --> D
    H -->|ScheduleAutoConnect| J --> L --> M
    H -->|RequireCandidateSelection| K
    K -->|期限内选择有效 ref| N
    K -->|选择期限到达| T["释放本轮候选和 ref<br/>DeviceDiscoveryCompleted(selectionExpired)"]
    H -->|ConnectCandidateNow| N
    H -->|CompleteDiscovery| Q
    M -->|是| N
    M -->|否| O
    C -.当前句柄停止或取消.-> P
    C -.新扫描替换.-> B
    D -.扫描异常.-> P
```

- `startDiscovery()` 创建新的内部 `_DiscoverySession`，取消旧 session 的 BLE 扫描订阅、自动连接 timer 和候选 ref；保存本次 `productIntent`，发布 `DeviceDiscovering([])`，然后订阅 Registry 的 discovery 事件流。
- 页面或后台流程通过句柄请求停止或取消时，Coordinator 在首次异步等待前核对句柄身份和操作阶段。校验通过即同步结束该句柄的扫描或选择，并取消该操作保存的 StreamSubscription。若随后 B 开始扫描，则先完成 A 的订阅释放再建立 B 的订阅；若 B 已先接管，A 的请求直接返回，不调用 Registry，也不发布 `Idle`。同一规则适用于页面释放回调。
- 每次 Registry 产生候选快照时，Coordinator 先确认该事件仍属于当前 session，再将底层候选转换为 `DeviceDiscoveryCandidate`；转换过程删除平台 ID/MAC/payload，并按 3.5.1 为持续存在的候选复用 ref、为新出现的候选签发 ref。
- Coordinator 将规范化候选与 `scanEnded` 包装为 `DeviceDiscoveryPolicyInput`，调用 `_policy.evaluateDiscovery(input)`；它不根据候选数量或底层扫描是否结束自行分支。
- Coordinator 只执行 `DeviceDiscoveryDecision`：管理 BLE 扫描的开始/停止、创建或取消 timer，并发布 `DeviceDiscovering`、`DeviceCandidateSelectionRequired` 或 `DeviceDiscoveryCompleted`。
- timer 到期时，Coordinator 重新读取当前候选并再次调用 Policy；只有当前 session、候选 ref 和最新决策仍匹配，才调用内部 `_connectCandidate()`。它绝不直接使用过期 timer 缓存的候选发起连接。

简化的调用骨架：

```dart
void _onDiscoveryCandidates(
  _DiscoverySession session,
  List<BleDiscoveryCandidate> bleCandidates,
) {
  if (!_isCurrent(session)) return;

  final decision = _policy.evaluateDiscovery(
    DeviceDiscoveryPolicyInput(
      discoverySessionId: session.id,
      candidates: _normalizeCandidates(session, bleCandidates),
      scanEnded: false,
    ),
  );
  _applyDiscoveryDecision(session, decision);
}
```

Coordinator 按 2.4 的操作归属和阶段规则清理订阅、timer 和 ref。仅当前扫描的异常发布 `DeviceConnectionFailed(scanFailed)`，仅当前句柄成功停止或取消选择才发布 `DeviceConnectionIdle`。验收时让 A、B 连续启动且 A 的 BLE 启动延迟完成；分别在 B 扫描中、连接中、已完成时迟交 A 的 ref，并执行 A 的停止、取消、重置和页面释放。B 的状态与 BLE 操作均不受影响。另用可控自然时间与生命周期覆盖停扫后的选择：期限内设备离开且 Registry 报告候选不可连接时，当前连接以 `candidateUnavailable` 失败；前台累计时间恰好到点时结束本轮选择，不调用 BLE；进入后台前结算已用时间，后台停留和休眠不消耗剩余时间，恢复后继续计时；重复前后台切换不重置期限，旧计时器迟到不得覆盖新操作。 以 30 秒窗口验收：在 `resumed` 使用 8 秒后进入 `inactive`，系统弹窗停留 45 秒，再回到 `resumed` 时仍剩 22 秒。若中途经过 `inactive → hidden → paused → hidden → inactive`，剩余时间同样保持 22 秒，直至首次恢复 `resumed`。

<br>
<br>

#### 4.1.2 连接编排

Coordinator 负责连接的会话、顺序和副作用编排；硬件身份/Profile 确认则完全属于 BLE Registry。内部处理顺序如下：

```mermaid
flowchart TD
    A["连接"]
    B{"ref / discovery session 仍有效？"}
    C["发布 DeviceConnecting<br/>消费 ref、释放本操作的扫描订阅"]
    D["BLE：建链并确认硬件身份"]
    E{"原扫描 session<br/>仍为当前 session？"}
    F["DeviceProfileFactCatalog<br/>解析确认 Profile"]
    G{"Profile 受支持？"}
    H["Coordinator admission gate<br/>evaluateAdmission + reserve"]
    I{"AcceptConnection？"}
    J["加入 acceptedSessionKeys<br/>冻结 admissionProductIntent<br/>RuntimeConnectionConfirmed"]
    K["DeviceRuntimeReducer → RuntimeCatalog<br/>reservation 转为 committed"]
    L["发布 DeviceConnectionCompleted<br/>(logicalDeviceId)"]
    M["Feature 以显式 logicalDeviceId<br/>查询 runtime / target"]
    N["best-effort：upsert confirmed binding<br/>并独立写历史记录"]
    X["仅向调用者返回选择拒绝<br/>保留当前操作状态"]
    Y["断开并忽略迟到建立的<br/>新会话"]
    Z["断开本次新会话<br/>发布 DeviceConnectionFailed(reason)"]

    A --> B
    B -->|否| X
    B -->|是| C --> D --> E
    E -->|否| Y
    E -->|是| F --> G
    G -->|否：unsupportedProfile| Z
    G -->|是| H --> I
    I -->|否：Policy failure| Z
    I -->|是| J --> K --> L --> M
    L -.不阻塞连接成功.-> N
```

上图和下列 `DeviceConnecting` / `DeviceConnectionFailed` / `DeviceConnectionCompleted` 处理只描述**用户发起的初次扫描连接**；它们不是恢复会话的状态机。两类入口共用的是下述内部准入提交模型，而不是 `_DiscoverySession` 本身。


- 连接时 Coordinator 按 3.5.1 校验账号作用域与活动 session，并按 ref 对象身份查找最新候选。
- 校验通过后，Coordinator 先在内部保留本次连接所需的底层候选，消费并使该 ref 失效，释放本操作的扫描订阅、取消自动连接 timer，保留本次 session 的 `productIntent`，发布不含 ref 的 `DeviceConnecting(DeviceConnectionAttempt(displayName: ...))`，将已选 BLE 候选原对象和当前 `DeviceRuntimeScopeToken` 一并交给签发它的 Registry 发起连接。Registry 必须在此刻把 token 绑定到连接 attempt；若该 scope 已被终止，即使底层稍后建链成功也只能精确清理，不能创建 telemetry journal、进入准入或发布成功。该连接尝试持有自己的候选载荷直至结束，释放选择表或扫描缓存不影响它。
- BLE 负责连接、服务发现和身份/Profile 确认阶段的超时、取消与资源清理，保证挂起的底层操作不会让 Registry 的连接尝试无限等待。BLE 将超时作为连接失败返回；Device 对当前操作发布 `DeviceConnectionFailed(connectionFailed)`，不写入 runtime、binding 或历史。超时后迟到的底层结果不能重新报告成功或发布连接事实；如仍需清理已建立的迟到链路，使用其 `logicalDeviceId + connectionSessionId` 精确清理，不影响替换后的会话。各阶段的具体超时参数由 BLE 定义和测试，不由 Feature 设置。
- Registry 返回已确认身份与 Profile 后，Coordinator 先确认原扫描 session 未变：
  - 若已被替换或取消，则请求断开这个迟到建立的链路。
  - 仍有效时，Coordinator 调用 `DeviceProfileFactCatalog.resolveConfirmed(profileId)`：BLE 确认失败已在 Registry 返回失败结果；Catalog 返回 `null` 时发布 `unsupportedProfile` 并断开该新会话。
  - 只有获得 Device 支持的 `ConfirmedDeviceIdentity` 后，才继续。
- Registry 必须只返回满足 `logicalDeviceId.trim().isNotEmpty`、`connectionSessionId > 0` 的当前 Manager 连接事实。Coordinator 与 Reducer 不保存跨终态过期窗口的离线 watermark：
  - 它们复核逻辑 ID 非空白、session 为正数、Registry 当前完整快照/entry、`acceptedSessionKeys` 与当前目录的 exact-session 是否匹配。无当前目录项时，保留终态仅拒绝数值更小的 confirmed；相等值还须通过当前 entry 与 accepted key 复核，不能仅凭数值拒绝。
  - Coordinator 对非法或不匹配的输入记录内部诊断，按 3.4.4 清理本次未准入链路或忽略迟到事件；连接尝试未能准入时以 `DeviceConnectionFailed(connectionFailed)` 结束，且不得进入 Policy、Catalog、target 或输出 participant/grant 流程。
- `RejectConnection` 时，Coordinator 对这次新建立的 Registry 会话请求断开，等待或忽略随后的旧会话事件，并发布携带该 failure 的 `DeviceConnectionFailed`。
- `AcceptConnection` 不是立即在闸门外异步提交：Coordinator 必须先在 admission gate 内为 `(logicalDeviceId, connectionSessionId, product)` 同步登记 pending reservation。进入 gate 后、登记 reservation 前，以及在构造 `RuntimeConnectionConfirmed` 并写 Catalog 前，都必须验证捕获的 `DeviceRuntimeScopeToken` 仍与 composition 当前 token `identical`；任一失败即释放 reservation/accepted key 并精确清理 BLE，绝不写 Catalog 或激活遥测。从最后一次验证到 Catalog 同步赋值、`activateTelemetryDelivery` 返回之间处于同一 composition 串行边界，禁止 `await`、Provider 通知可重入或 scope 切换。验证通过后才加入 `acceptedSessionKeys`，将当次完整且不可变的 `DeviceProfileFacts` 与 request 原样携带的 `productIntent` 构造为 `RuntimeConnectionConfirmed` 交给 `DeviceRuntimeReducer`，并同步发布 reducer 结果到 `DeviceConnectionRuntimeCatalog`。Reducer 仅把该 intent 保存为内部 `admissionProductIntent`，不向 Feature 投影。
  - 发布成功后 reservation 原子转为 Catalog 中的 committed 占用；任何一步失败、当前操作作废或连接在提交前失效时必须同时释放 reservation 和 accepted key。
  - **遥测写入资格的切换点**是 Coordinator 将 Reducer 算出的、含新 session 条目的不可变状态赋给当前账号 RuntimeCatalog 的那一次同步赋值。首次准入时从无条目变为 B；替换时在一次赋值内从 A 变为 B。赋值前即使 B 已登记到 `acceptedSessionKeys`、confirmed 已送达 Reducer 或 nextState 已算出，写入仍按旧目录判定。赋值生效后，订阅者即使在发布回调中同步提交 patch，也按新目录判定。被忽略的 confirmed 和提交前失败的准入均保留原写入资格。
  - Catalog 赋值成功后、任何 `DeviceConnectionCompleted` 或其他 Feature 可见成功状态之前，Coordinator 以已验证的 scope 调用 Registry 的 `activateTelemetryDelivery` 并保存 `BleTelemetryActivated.lease`。Registry 仅登记激活和安排 journal replay，不得在该 admission gate 内重入调用 Mapper/Store；gate 返回后，所有此前因未准入而被 Store 丢弃的 delta 必须以相同 `sourceRevision` 至少再交付一次。若 activation 因 scope/lease 不匹配或 session 已终止而被拒绝，Coordinator 必须在同一串行边界撤销 reservation/accepted key，并以该 exact session 归约 `RuntimeConnectionDisconnected`（或在 Catalog 尚未可见前取消本次 state 赋值）；不得订阅、映射或发布成功状态，更不得留下无 delivery lease 的 ready 条目。
  - `telemetrySupport` 作为内部 session 事实保存，不进入对外 `DeviceRuntimeSnapshot`。若本次成功提交以更大 session 替换了同一逻辑设备的旧 Catalog 条目，Coordinator 必须在完成这次准入提交前调用 TelemetryStore 的 `removeOlderSessions(logicalDeviceId: logicalDeviceId, beforeConnectionSessionId: newSessionId)`，删除该 ID 的全部旧 session 遥测；这不等待旧 session 的 disconnected 事实。
  - Catalog 未成功发布时不得执行这项清理。用户发起的首次连接仅在 Catalog 与旧遥测清理完成后才发布 `DeviceConnectionCompleted(logicalDeviceId)`；恢复替换不发布该操作完成状态。
- 若 admission gate 发现 Catalog 已有相同 exact session，则它只能把这次 confirmed 当作重复事实校验：完整 Profile 事实必须按 4.4 的字段规则与冻结值相等。
  - 相等时不重复写 Catalog、初始化 TelemetryStore、发布 completed 或写 binding/历史。
  - 不相等时这是 Profile/能力事实冲突，Coordinator 记录诊断、令 Manager 关闭该 exact session 的输出闸门并请求 Registry 精确断开。
  - 冲突期间 Catalog 保持原冻结事实，直至 `watchConnections()` 确认终止；不得用后来的 confirmed 覆盖它。
- 完成状态发布后，Coordinator 以 best-effort 调用 `DeviceBindingRepository.upsertConfirmed()` 写入 binding，并独立触发历史记录。binding/历史写入不属于准入提交：任一持久化副作用失败只记录诊断并可在后续确认连接时重试，绝不移除已发布的 runtime session、伪造连接失败或影响输出 target。

验收分别挂起建链、服务发现和身份/Profile 确认，验证 BLE 超时后连接尝试以失败收敛、当前 Device 操作发布 `connectionFailed` 且不产生已准入设备；再触发超时后的迟到回调，验证不重复完成或覆盖新操作，必要的断连只针对原 exact session。

初次连接 wrapper 的简化调用骨架（共用准入逻辑见 4.1.3）：

```dart
void _onInitialConnectionConfirmed(
  _DiscoverySession session,
  BleConfirmedConnection confirmed,
) {
  if (!_isCurrent(session)) {
    unawaited(_registry.disconnect(confirmed.connection));
    return;
  }

  switch (_admit(_InitialConnectionAdmission(
    confirmedConnection: confirmed,
    productIntent: session.productIntent,
  ))) {
    case _DeviceAdmissionCommitted():
      _publishInitialConnectionCompleted(session, confirmed.logicalDeviceId);
    case _DeviceAdmissionRejected(:final reason):
      _publishInitialConnectionFailedAndDisconnect(session, confirmed, reason);
  }
}
```

`disconnect(logicalDeviceId)` 也由 Coordinator 调用 Registry，但不乐观地自行删除运行时条目：只有 Registry 的实际断开/会话替换事件到达后，Coordinator 才将事实交给 `DeviceRuntimeReducer`。这样控制域撤销、runtime Catalog 和 target 查询都以同一条底层会话事实为准。

<br>
<br>

#### 4.1.3 内部准入输入模型

`DeviceAdmissionRequest`、各分支和 `DeviceAdmissionResult` 都只存在于 `DeviceConnectionCoordinator` 的内部 library：不导出给 Feature、Provider、Catalog、Repository 或 BLE。它们不携带候选 ref、扫描订阅、页面状态或 `DeviceConnectionOperationState`。

```dart
sealed class _DeviceAdmissionRequest {
  const _DeviceAdmissionRequest({
    required this.confirmedConnection,
    required this.productIntent,
  });

  final BleConfirmedConnection confirmedConnection;
  final OmaoProductId? productIntent;
}

final class _InitialConnectionAdmission extends _DeviceAdmissionRequest {
  const _InitialConnectionAdmission({
    required super.confirmedConnection,
    required super.productIntent,
  });
}

final class _RecoveryReplacementAdmission extends _DeviceAdmissionRequest {
  const _RecoveryReplacementAdmission({
    required super.confirmedConnection,
    required super.productIntent,
    required this.replacingSession,
  });

  final DeviceExactSessionKey replacingSession;
}

sealed class _DeviceAdmissionResult {
  const _DeviceAdmissionResult();
}

final class _DeviceAdmissionCommitted extends _DeviceAdmissionResult {
  const _DeviceAdmissionCommitted({required this.replacedSession});
  final DeviceExactSessionKey? replacedSession;
}

final class _DeviceAdmissionRejected extends _DeviceAdmissionResult {
  const _DeviceAdmissionRejected(this.reason);
  final _DeviceAdmissionFailure reason;
}

enum _DeviceAdmissionFailure {
  identityUnconfirmed,
  unsupportedProfile,
  productMismatch,
  productConnectionLimitReached,
  inconsistentFrozenFacts,
  replacementNoLongerAllowed,
}
```

- 共用 `_admit(request)` 只负责确认 Profile、执行 admission gate/reservation、提交同时冻结 `admissionProductIntent` 的 `RuntimeConnectionConfirmed`、维护 `acceptedSessionKeys`、在替换时清理旧遥测，以及返回上述类型化结果；它不读取 `_DiscoverySession`、不消费 ref，也不发布任何操作状态。
- Profile/身份的异步确认必须在进入 admission gate 前完成；gate 临界区内不得有异步等待。
  - 对 `_RecoveryReplacementAdmission`，gate 在 Policy/reservation 前再次读取 Catalog 与 Registry，要求： `replacingSession` 仍精确等于当前 Catalog key、该条目仍为 `reconnecting`、旧 key 仍在 `acceptedSessionKeys`、Catalog 内部 `admissionProductIntent` 与 request 的 `productIntent` 相等，且 `confirmedConnection` 仍是 Registry 当前 active 的 exact session。
  - 只有全部满足，才在同一临界区执行 Policy、登记 reservation、加入新 accepted key 并提交 confirmed 替换；这段没有异步间隙，提交前不需要再以旧快照复核。
  - 任一条件失败返回 `replacementNoLongerAllowed`，不得登记 reservation、加入新 accepted key、发送 confirmed 或清理旧遥测；Coordinator 仅精确清理本次候选新 session，当前 Catalog 条目不受影响。
- `_DeviceAdmissionFailure` 是内部准入结论，不等同于 `DeviceConnectionOperationFailure`：
  - 只有初次连接 wrapper 才将它映射为对外 `DeviceConnectionFailed`。初次连接 wrapper 在调用前自行验证当前 `_DiscoverySession` 与 ref，结果为 committed 时发布 `DeviceConnectionCompleted`，拒绝时发布 `DeviceConnectionFailed`。
  - 恢复 wrapper 仅由 4.1.5 发现更大 ready session 时创建：它从被替换的当前 Catalog 内部 entry 读取冻结的 `admissionProductIntent`（包括 `null`），据此构造 `_RecoveryReplacementAdmission`；成功时新 entry 原样继承该值，拒绝时精确清理新 session、记录诊断并继续等待 Registry 生命周期结论；它绝不发布 `DeviceConnecting`、`DeviceConnectionFailed` 或 `DeviceConnectionCompleted`。
  - 因此恢复不会重新使用候选、扫描操作或 UI intent；原始 `productIntent` 在初次准入成功后作为运行时连接意图保留到该逻辑连接意图终止或被新 session 成功替换。进程重启会同时失去 Catalog 和底层连接；Device 不从 binding 恢复该意图或伪造恢复准入。

<br>
<br>

#### 4.1.4 主动断连：exact session 终止

主动断连只调用两个内部组件：

- `DeviceControlManager`：按 exact session key 关闭提交闸门、撤销 grant，并尽力停止当前输出；
- BLE Registry：提供带预期 session 的断连请求接口。Device 只依赖该接口的输入/输出契约，不依赖 BLE 的连接管理、恢复或平台断开实现。

```dart
// 正常完成：请求已接受，或 expected session 已不再活跃。
// 异常完成：请求未被接受。
// 两者都不表示 RuntimeCatalog 可立即删除条目。
Future<void> requestDisconnect({
  required String logicalDeviceId,
  required int expectedConnectionSessionId,
  required BleDisconnectReason reason,
});
```

```mermaid
flowchart TD
    A["Feature：disconnect(logicalDeviceId)"]
    B["RuntimeCatalog 读取当前 snapshot"]
    C{"该 logicalDeviceId<br/>仍有 runtime session？"}
    D["捕获 exact session key<br/>logicalDeviceId + connectionSessionId"]
    E["DeviceControlManager.terminateExactSession(key)<br/>关闭提交闸门、撤销 grant、尽力 stop"]
    H["Coordinator 调用 BLE requestDisconnect<br/>(expected session, userDisconnect)"]
    I{"BLE 请求是否<br/>正常完成？"}
    J["请求已接受或 expected session 已失效<br/>绝不影响新 session"]
    L["disconnect() Future 正常完成<br/>RuntimeCatalog 条目仍保留"]
    M["watchConnections 确认<br/>该 exact session 已断开"]
    N["RuntimeConnectionDisconnected<br/>→ Reducer 移除 runtime 条目"]
    O["请求失败：Future 以错误完成<br/>runtime 不删除，grant 保持 revoked"]
    P["runtime 不存在：幂等 no-op 完成"]

    A --> B --> C
    C -->|否| P
    C -->|是| D --> E
    E -->|stopped / alreadyInactive / targetUnavailable / safetyStopFailed| H --> I
    I -->|是| J --> L --> M --> N
    H -.请求抛错 / 被拒绝.-> O
```

处理顺序如下：

- 业务调用 `DeviceConnectionActions.disconnect(logicalDeviceId)` ， Coordinator 从 `DeviceConnectionRuntimeCatalog` 读取该 ID 的当前 `DeviceRuntimeSnapshot`；不存在时按幂等 no-op 完成，不调用 Manager 或 Registry。
- Coordinator 从快照捕获 `logicalDeviceId + connectionSessionId` 作为整次断连的 session fence；后续不得重新按同一逻辑 ID 查询并替换成新 session，也不得创建 `DeviceSignalControlTarget`。
- Coordinator 调用 `DeviceControlManager.terminateExactSession(key)`。无论返回 `stopped`、`alreadyInactive`、`targetUnavailable` 还是 `safetyStopFailed`，都不再允许旧 grant 提交；其中 `safetyStopFailed` 只记录诊断并维持失败锁，不能阻止下一步的断连请求。
- Coordinator 调用 Registry 的内部精确断连接口，传入捕获的 `logicalDeviceId`、`connectionSessionId` 与 `BleDisconnectReason.userDisconnect`。expected session 已失效时 Registry 按正常完成处理，由 BLE 层实现保护同一 `logicalDeviceId` 的新 session 不受影响。
- Registry 的正常完成只表示请求已被处理，或目标会话已经不活跃；它不等于 Coordinator 可以自行删除 RuntimeCatalog 条目。
- Coordinator 不乐观删除 `RuntimeCatalog` 条目，也不新增 `DeviceConnectionOperationState` 分支。它继续等待 4.1.5 的 `watchConnections()` 投影：期间 runtime 可为 `disconnecting`，收到该 exact session 已断开的事实后才归约 `RuntimeConnectionDisconnected` 并移除条目。
- 若 Registry 请求以错误完成，Coordinator 使 `disconnect()` 的 `Future` 以错误完成，但不伪造 disconnected 事件；第 3 步已失效的旧 grant 保持不可用。

`expectedTarget` 是内部契约，不能由 Feature 构造或直接传入：

```dart
Future<void> disconnect(String logicalDeviceId) async {
  final runtime = _runtimeCatalog.deviceOf(logicalDeviceId);
  if (runtime == null) return;

  await _controlManager.terminateExactSession(
    logicalDeviceId: runtime.logicalDeviceId,
    expectedConnectionSessionId: runtime.connectionSessionId,
  );
  await _registry.requestDisconnect(
    logicalDeviceId: runtime.logicalDeviceId,
    expectedConnectionSessionId: runtime.connectionSessionId,
    reason: BleDisconnectReason.userDisconnect,
  );
  // 不能在这里删除 RuntimeCatalog；等待 watchConnections() 确认。
}
```

意外断连不调用此路径。是否恢复连接是 BLE 内部策略；Coordinator 只通过 4.1.5 的连接流接收并投影 `reconnecting`、重新 ready 或最终断开的连接事实。

<br>
<br>

#### 4.1.5 Registry 连接流与遥测增量流的转换

Coordinator 是唯一订阅 `BleConnectionRegistry.watchConnections()`、并持有 Registry 返回的 telemetry delivery lease 的 Device 组件。两者都是 Registry 仅供 Device 内部使用的接口；Feature、Catalog、Store、Mapper 和 Manager 均不得直接订阅 BLE。职责严格分离：`watchConnections()` 只传递连接快照、状态与终止事实，绝不携带或重放遥测；delivery lease 只传递一次源操作的、带 scope 的不可变遥测增量，绝不创建、更新或终止 RuntimeCatalog 条目。

```dart
abstract interface class BleConnectionRegistry {
  Stream<BleConnectionSnapshot> watchConnections();

  // 仅 composition 切换运行时作用域时调用；Registry 只接受与此对象 identical 的新建连接尝试。
  // 旧 scope 必须先 terminateTelemetryDeliveryScope，才可绑定 newScope。
  void bindRuntimeScope(DeviceRuntimeScopeToken newScope);

  // 仅由当前 scope 的 Coordinator 在 RuntimeConnectionConfirmed 已成功发布后调用。
  // 成功时签发该 scope/exact session 的唯一当前 lease；不能由旧 scope 或旧 lease 重新激活。
  BleTelemetryActivation activateTelemetryDelivery({
    required DeviceRuntimeScopeToken scope,
    required String logicalDeviceId,
    required int connectionSessionId,
  });

  // 仅完整 Coordinator/Registry 移交使用：原子使 from 失效并签发同 scope 的新 lease。
  BleTelemetryActivation transferTelemetryDelivery({
    required DeviceRuntimeScopeToken scope,
    required BleTelemetryDeliveryLease from,
  });

  // 无 await 的精确 lease fence；每次异步 continuation 写 Store 前复核。
  bool isCurrentTelemetryDeliveryLease({
    required DeviceRuntimeScopeToken scope,
    required BleTelemetryDeliveryLease lease,
  });

  // Catalog 已移除或替换此 exact session、且不做完整移交时调用。
  // 原子使 lease/其 subscription 失效、释放 journal，并将该 exact session 标记为
  // delivery-terminal；不影响物理连接本身。
  bool revokeTelemetryDelivery({
    required DeviceRuntimeScopeToken scope,
    required BleTelemetryDeliveryLease lease,
  });

  // 仅 composition 销毁旧运行时作用域时调用。覆盖该 scope 从连接尝试开始
  // 绑定的所有 physical session（含尚未准入、尚无 lease 的 session），并建立有界 scope tombstone。
  // 返回前必须同步释放已有 journal；之后该 scope 的迟到建链/遥测也只能 delivery-terminal。
  void terminateTelemetryDeliveryScope({
    required DeviceRuntimeScopeToken scope,
  });
}

sealed class BleTelemetryActivation {
  const BleTelemetryActivation();
}

final class BleTelemetryActivated extends BleTelemetryActivation {
  const BleTelemetryActivated(this.lease);
  final BleTelemetryDeliveryLease lease;
}

final class BleTelemetryActivationRejected extends BleTelemetryActivation {
  const BleTelemetryActivationRejected(this.reason);
  final BleTelemetryActivationRejectedReason reason;
}

enum BleTelemetryActivationRejectedReason {
  scopeInactive,
  sessionTerminated,
  deliveryRevoked,
  alreadyActivated,
  staleLease,
}

abstract interface class BleTelemetryDeliveryLease {
  // 在 Registry 串行边界内注册回调、接入 live delivery 并安排所有未确认 revision 的 replay。
  // 在方法返回前不得调用 onDelta；返回后 Registry 才可投递，因而没有 Stream.listen 空窗。
  // 每次移交/revoke/终止后旧 lease 失效。
  BleTelemetrySubscriptionOpenResult openSubscription({
    required DeviceRuntimeScopeToken scope,
    required void Function(BleScopedTelemetryDelta delta) onDelta,
  });
}

sealed class BleTelemetrySubscriptionOpenResult {
  const BleTelemetrySubscriptionOpenResult();
}

final class BleTelemetrySubscriptionOpened
    extends BleTelemetrySubscriptionOpenResult {
  const BleTelemetrySubscriptionOpened(this.subscription);
  final BleTelemetryDeliverySubscription subscription;
}

final class BleTelemetrySubscriptionRejected
    extends BleTelemetrySubscriptionOpenResult {
  const BleTelemetrySubscriptionRejected();
}

abstract interface class BleTelemetryDeliverySubscription {
  // 仅在 Mapper → Store 已按同一 scope 同步处理该 revision 后调用；可乱序确认。
  bool acknowledge({
    required DeviceRuntimeScopeToken scope,
    required int sourceRevision,
  });

  // 只注销本次回调；不释放 lease，也不释放任何未确认 revision。
  bool close({required DeviceRuntimeScopeToken scope});
}

class BleScopedTelemetryDelta {
  const BleScopedTelemetryDelta({
    required this.scope,
    required this.delta,
  });
  final DeviceRuntimeScopeToken scope;
  final BleTelemetryDelta delta;
}

class BleTelemetryDelta {
  const BleTelemetryDelta({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.sourceRevision,
    required this.deviceInfoDelta,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final int sourceRevision;
  final Map<String, Object?> deviceInfoDelta; // 不可变 Map；仅本次变化字段。
}
```

`BleTelemetryDelta` 的 session 必须为正数，`sourceRevision` 必须为正数；Registry 在读取发起或通知首次到达时分配该序号，异步解析、重试、重放、订阅重建与完整移交都只能携带原值，不能由 Coordinator、Mapper 或 Store 补号。Registry 在发射前必须复制/冻结 `deviceInfoDelta`，后续不得修改同一 Map 实例。`BleScopedTelemetryDelta.scope` 必须就是签发该 lease 的对象；各 exact session 的 delta 可以乱序到达，Store 按 6.3 的字段序号规则收敛。若 session 已被 `revokeTelemetryDelivery` 标记为 **delivery-terminal**，Registry 对它之后产生的遥测直接丢弃：不得分配可交付 revision、不得新建/重建 journal、不得回调，也不得允许 `activateTelemetryDelivery` 再次激活；该调用必须返回 `BleTelemetryActivationRejected(deliveryRevoked)`。只有不经 revoke 的完整移交路径才保留 delivery/journal。

Registry 为每个 physical exact session 保留一个私有、有限的 **telemetry delivery journal**：每产生一个 delta 就按其原始 `sourceRevision` 追加，直到当前 lease 对该 revision 明确 `acknowledge`；因此它同时覆盖准入前和已激活后的订阅间隙。**scope 在发起建链尝试时就必须传给 Registry，并绑定到该 attempt；** Registry 另持有唯一的 `currentRuntimeScope`，只接受与其 `identical` 的新建连接尝试；后续才得到的 physical/exact session 继承 attempt 的 scope。这使 Registry 即使在 Profile 确认、lease 签发或 Catalog 准入之前已收到遥测，也能归属和终止 journal。准入前它可先投递到旧/不存在的订阅，Store 会因 Catalog 尚无该 session 而丢弃，但 Registry 不得删除 journal。4.1.3 的 `RuntimeConnectionConfirmed` 已同步归约并发布到 Catalog 后，Coordinator 必须在同一准入提交尾部、发布 `DeviceConnectionCompleted` 或任何 Feature 可见成功状态之前先验证 scope 未失效，再以该 scope 调用 `activateTelemetryDelivery(key)` 并持有 `BleTelemetryActivated.lease`。Registry 在 session 串行边界内原子地绑定 scope、签发唯一当前 lease，并安排所有未确认 revision 的交付；gate 返回后 lease 才可发事件，绝不在 gate 内同步回调 Mapper/Store。激活期间新到 delta 也必须交付；重复交付允许且由 Store 去重，绝不能漏掉任何未确认 revision。

**scope tombstone 的有界回收。** `terminateTelemetryDeliveryScope(scope)` 只为调用当刻仍未静止的、绑定该 scope 的连接 attempt 保存 tombstone；它同步将每个已有 physical session 的 `deliveryTerminal` 标志写入 session 自身，然后立刻释放该 session 对旧 scope 的引用及其 journal。每个 pending attempt 在收到取消/失败/成功终态时，或达到既有 BLE 建链/Profile deadline 时，恰好一次从 tombstone 的 pending 集合移除；集合为空即同步删除 tombstone。没有回调的底层连接也必须受该 deadline 收敛，不能无限保留 attempt。此后即使旧 attempt 的平台回调迟到，它捕获的 attempt context 已是 terminal，只能精确清理，不能重建 journal。新连接入口不依赖历史 tombstone：`currentRuntimeScope` 已切换后，携带旧 token 的迟到调用直接拒绝。因此 Registry 不得按已登出账号或历史 token 永久索引任何 scope；仍存活的旧 physical session 只保留无 scope 引用的 `deliveryTerminal` 位。

journal 在准入前受 BLE 身份/Profile 确认 deadline 约束；激活后持续保留所有尚未确认的 revision，不能因 replay 已排入、subscription 暂时关闭、回调异常或 Coordinator/Registry 完整移交而释放。`openSubscription(onDelta:)` 必须在 Registry 的 session 串行边界内原子地注册回调、接入 live delivery、安排当前未确认 journal 的 replay；它在**方法返回前绝不得调用** `onDelta`，返回后才可投递 replay 或 live delta，故不存在以 broadcast `Stream` 返回后、Coordinator 尚未来得及 `listen` 的丢失窗口。subscription `close`、回调异常重建期间产生的 delta 留在 journal，下一次 `openSubscription` 必定重放，不能出现订阅间隙丢失。scope 或 lease 不匹配时返回 `BleTelemetrySubscriptionRejected`，不注册回调。`acknowledge` 允许乱序，但仅释放对应 revision；它只能在 Mapper → Store 对该 scope 的同步处理完成后调用，成功返回 `true`，失效 scope/lease 或未知 revision 返回 `false` 且绝不释放数据。若 Registry 无法在资源限制内保存任何未确认 revision，必须以类型化连接失败终止该 exact session，而不能静默丢弃 delta 后继续允许准入，从而把永久 `notObserved` 伪装成正常状态。准入拒绝/取消、物理终止，或 Coordinator 在 Catalog 取消该 exact session 写入资格时调用 `revokeTelemetryDelivery`，才释放其 journal；后者同时进入 delivery-terminal，后续物理 delta 不得重新积压。

Coordinator 在 composition 初始化时建立连接订阅；每个成功激活的 lease 以 `openSubscription(onDelta:)` 注册一个遥测回调，只有得到 `BleTelemetrySubscriptionOpened` 后才保留 subscription。每次回调、Mapper continuation、Store 写入和 `acknowledge` 前都必须验证 `identical(event.scope, currentScope)`，并调用 Registry 的无 await fence `isCurrentTelemetryDeliveryLease(scope, lease)`；任一不匹配即 no-op，且不得确认该 revision。这样完整移交、精确 revoke 后旧 subscription 已排队的 event/continuation 也会因旧 lease 失效而不能写 Store。验证通过后，Coordinator 保留完整 key/revision，以 Catalog 当前 exact session 取冻结的 `DeviceProfileFacts`，再调用 Mapper → Store，Store 同步返回后才确认 revision。订阅异常时，Coordinator 先验证 scope/lease，随后以同一 lease 重新 `openSubscription(onDelta:)`；不得另造 revision 或以新 lease 覆盖旧 lease。Catalog 已因 session 替换或确认终止而取消旧 session 写入资格时，Coordinator 必须在该 Catalog 赋值后、清理 Store Facts 前同步调用 `revokeTelemetryDelivery(scope, oldLease)`；它使旧 lease/回调失效并释放未确认 journal，即使该物理连接仍未真正终止。准入前、断开后、替换后的旧 session 或未知 session delta 一律由 6.3 的写入资格校验丢弃，不能缓存为待激活数据，也不能影响连接流。若准入拒绝、提交失败或物理 session 在激活前终止，Registry 随该 exact session 使 lease 失效、清除 journal，绝不向后续同 logical ID 的 session 重放。

`RuntimeConnectionConfirmed` 的唯一写入者是 4.1.3 的准入提交；`watchConnections()` 不能补发、重放或首次创建该事件。Coordinator 为已准入会话维护内部的 `acceptedSessionKeys`（`logicalDeviceId + connectionSessionId`）；其配套的恢复产品意图只从匹配的 Catalog 内部 entry 的 `admissionProductIntent` 读取，只把 Registry 快照转换为已存在 exact session 的更新或终止事件：

| Registry 事实 | 前提 | 发送给 Reducer 的事件 |
| --- | --- | --- |
| 同一已准入 session 的连接状态、展示名或输出可用性变化 | Catalog 中仍是相同 `connectionSessionId` | `RuntimeConnectionStateUpdated` |
| 已准入 session 明确终止，或从完整快照中消失且不属于恢复替换 | Catalog 中仍是该 exact session | `RuntimeConnectionDisconnected(logicalDeviceId: id, connectionSessionId: sessionId, reason: reason)` |

- Coordinator 只将 BLE 的 active 事实规范化为 `DeviceRuntimeConnectionState.ready`、`reconnecting` 或 `disconnecting` 后发送状态更新。BLE 的 `disconnected`、`offline`、`failed` 或任何终态/未知状态不能塞入 `RuntimeConnectionStateUpdated`：有 exact session 时必须转为 `RuntimeConnectionDisconnected`，没有 exact session 时只记录诊断或清理底层链路。
- 同一 `logicalDeviceId` 的更大 ready session 不是无条件的替换信号：只有 Catalog 当前 exact session 已处于 `reconnecting`，才按 4.1.3 创建 `_RecoveryReplacementAdmission`。
  - 当前为 `ready` 时，Coordinator 必须认为 Registry 漏报了旧 session 的 reconnecting 过渡。
  - 当前为 `disconnecting` 时，必须认为它违背了用户已经发起的断连意图。两种情况均记录诊断、精确断开这个更大的新 session，并保留当前 Catalog 条目，绝不发布 confirmed、初始化遥测、替换 target 或恢复输出。
- Registry 通过同一有序的 `watchConnections()` 订阅交付终止事实：有已知原因时，在发布移除条目的快照前，必须先按 5.2 对该 exact session 执行 `finalizeTerminatedSession`，再发布包含该 session 和 BLE 类型化终止原因的终态快照。这样 Coordinator、Manager 销毁或 Adapter 消失都不能让 pending stop 的 awaiter 永久挂起。
  - Coordinator 在此边界将已确认的主动断开、恢复耗尽、适配器不可用、传输失败、最终链路丢失分别映射为 `userDisconnected`、`recoveryExhausted`、`adapterUnavailable`、`transportFailed`、`linkLost`。
  - BLE 使用自己的原因类型，Device 的枚举只出现在转换后的事件中。
  - 若只观察到会话消失且无对应终止事实，显式传 `unknown`。断开请求被接受或连接进入 `reconnecting` 时均不发送断开事件；后续确认恢复耗尽时才使用 `recoveryExhausted`。
- 连接尚在准入中、已被 `RejectConnection` 拒绝，或属于已取消扫描 session 的 Registry 事实不得进入 Catalog；Coordinator 对迟到成功链路请求断开。
  - 对于同一 `logicalDeviceId`，状态更新和断开事件必须精确匹配 Catalog 当前 session。无当前条目时，保留终态将小于或等于它的 confirmed 视为陈旧；只有更大 session 才可能是新物理连接。即使事件漏过 Coordinator，Reducer 也必须再次做相同的目录/终态防御，保证旧 session 的断开不会移除新 session。
  - Catalog 中不存在该 exact session 时，`watchConnections()` 不得创建 runtime 条目、补发 `RuntimeConnectionConfirmed` 或初始化 TelemetryStore；只有当前 Catalog 条目为 `reconnecting` 且该事实代表更大 session 的恢复，才可按 4.1.3 构造 `_RecoveryReplacementAdmission` 进入内部准入。
  - Catalog 与终态均已无该逻辑设备时，Device 不以历史 session 推断新旧：只有 Registry 当前完整快照仍含的有效连接流程确认结果才可发起新的准入，其余迟到事件一律忽略或清理。跨终态保留窗口的安全性由 Registry 当前 entry、accepted key 与这一当前快照复核共同保证。

<br>
<br>

### 4.2 运行时设备目录 `DeviceConnectionRuntimeCatalog`

`DeviceConnectionRuntimeCatalog` 是 Device 已确认连接的运行时事实唯一持有者，同时也是第 2.1 的只读查询入口；不再另设 `DeviceRuntimeStore`。其内部保存不可变的 `DeviceRuntimeState`，但 Feature 只能读取 Catalog 的查询方法，不能取得或替换内部 state。它不保存扫描候选、操作状态、binding 历史或 BLE 对象。

```dart
class DeviceRuntimeState {
  const DeviceRuntimeState({
    required this.devicesByLogicalDeviceId,
    required this.lastUnavailableByLogicalDeviceId,
  });

  final Map<String, DeviceRuntimeEntry> devicesByLogicalDeviceId;
  final Map<String, DeviceTerminalEntry> lastUnavailableByLogicalDeviceId;

  // Device 内部只读查询。key 的类型见 6.3。
  DeviceTelemetrySupport? telemetrySupportOf(DeviceTelemetrySessionKey key) {
    final entry = devicesByLogicalDeviceId[key.logicalDeviceId];
    if (entry == null ||
        entry.snapshot.connectionSessionId != key.connectionSessionId) {
      return null;
    }
    return entry.profileFacts.telemetrySupport;
  }
}

// terminatedAt 使用与 Catalog 共享的单调时钟刻度。
typedef DeviceTerminalEntry = ({
  int connectionSessionId,
  DeviceConnectionUnavailableReason reason,
  Duration terminatedAt,
});

// Catalog / Reducer 内部模型，不从 Feature API 导出。
class DeviceRuntimeEntry {
  const DeviceRuntimeEntry({
    required this.snapshot,
    required this.profileFacts,
    required this.admissionProductIntent,
  });

  final DeviceRuntimeSnapshot snapshot;
  final DeviceProfileFacts profileFacts;
  final OmaoProductId? admissionProductIntent;
}
```

Catalog 的内部只读接口提供 `DeviceRuntimeEntry? entryOf(String logicalDeviceId)`，从一次不可变 state 返回当前已准入条目，缺失返回 `null`。需要 exact session 的调用者还须匹配 `entry.snapshot.connectionSessionId`。该接口供 Device 内部 Provider、Coordinator 和 Store 使用，保留 2.1 的公开 Catalog 接口。Reducer 从 `profileFacts.product` 构造公开的 `snapshot.product`。

读取遥测支持集合统一调用内部状态上的 `telemetrySupportOf(key)`。该方法在同一份状态中按逻辑 ID 定位条目并校验预期 session。命中时返回准入时冻结的支持集合，即使全部字段均为 `false`；条目缺失或 session 不匹配时返回 `null`。此查询只判定会话身份，就绪条件由 6.5 单独判定。该方法和返回类型仅供 Device 内部组装使用，不从第 2.1 节的公开 Catalog 接口导出。

Catalog 的内部写入面只对 Coordinator 开放：Coordinator 将标准化事件交给 Reducer，以结果替换 Catalog 的内部 state；`summary()` 也由 Catalog 从同一 state 派生并提供给 Policy。上述写入面不是第 2 节的 Feature API。

**持有的数据**

- `devicesByLogicalDeviceId`：仅包含身份和 Profile 已确认、且仍处于当前运行时连接目录中的设备。每项是内部 `DeviceRuntimeEntry`：其中 `snapshot` 为对外轻量投影，`profileFacts` 是该 exact session 在准入时冻结的完整 Profile 事实；首次写入后不可改写。
- `lastUnavailableByLogicalDeviceId`：有界终态投影。每个保留的逻辑 ID 只存最近一次确认终止的 session、原因及记录时刻；它除供 availability 展示外，在保留期内还是该 ID 的防乱序 fence。没有当前目录项时，小于或等于该值的 confirmed 必须忽略；只有更大值可重新准入并移除终态。无记录时按 2.2 返回不带 session 的 `unknown`。
- `summary()`：从当前 state 派生 `DeviceRuntimeSummary.activeLogicalDeviceIdsByProduct`。4.3 将其与待提交的准入占位合并后判断能否接入新设备；6.4 直接使用该摘要判断当前条目所属产品是否已超限。

**终态保留期限与容量**

- 每个当前账号的 Catalog 最多保留 **64 个逻辑设备**的终态，每条 **TTL 为 5 分钟**。两者仅约束终态表。Coordinator 在处理匹配的确认断开时采样 `now`，作为记录的 `terminatedAt`。有效区间为 `[terminatedAt, terminatedAt + 5 分钟)`；查询、订阅、重复或迟到的断开事件均不续期。保留期内，小于或等于终态 session 的 confirmed 不能清除终态或复活目录；只有更大 session 才能作为新连接清除终态。
- Coordinator 和 Catalog 共享可注入的单调经过时间时钟，后台和休眠时间计入 TTL，系统日期或时区调整不影响截止时间。记录仅在本次账号运行时内有效，账号切换时销毁旧投影和计时器；同一作用域切换必须按 6.3 先以旧 token revoke 所有旧 telemetry lease/journal，再作废 scope token 并清空其 Facts 与字段 revision。
- 写入终态时，Reducer 在同一次归约中先清除已到期项，再写入新项；若超过 64 项，按 `terminatedAt` 从早到晚淘汰。同一时刻按记录写入顺序淘汰先写入者，内部 Map 保持该顺序。读取不改变顺序。所有对外发布的 state 均满足容量上限。
- Coordinator 只为最早截止项维护一个计时器，到期或恢复前台时用当前时钟触发 `RuntimeTerminalExpiryChecked`，一次清除所有到期项并更新订阅，再安排下一次截止。回调只检查当前 state，不能按旧计时器捕获的 ID 删除重连后的记录。同步查询 `availabilityOf(id)` 先查在线条目，再按同一时钟检查终态：即使定时回调延迟，到点也返回 `DeviceConnectionUnavailable(reason: unknown, connectionSessionId: null)`。容量淘汰同样触发该 ID 的订阅更新，查询本身无写入副作用。

验收用假时钟：断开后 4 分 59 秒仍返回原原因和 session，到 5 分钟即返回无 session 的 `unknown`；分别验证无 BLE 新事件的订阅和计时器尚未执行的直接查询。在同一时刻依次记录 65 个不同 ID，第 1 个应被淘汰，第 2 至 65 个保留，即使刚读过第 1 个也一样。断开 session 4 后投递迟到的 session 3 confirmed，目录必须保持为空且仍保留 session 4 终态；投递 session 5 confirmed 才可进入目录并清除终态。到期前重连，再运行旧计时回调，仍应返回新会话的 `available`。

**写入方式与不变式**

Coordinator 不直接修改 map。它把“已确认连接、连接状态更新、断开、会话替换”等标准化事件交给 `DeviceRuntimeReducer`；Reducer 计算 `nextState` 后，Coordinator 将其发布给 Catalog 的内部写入面。

- key 必须等于条目的 `logicalDeviceId`，且同一逻辑设备在 state 中最多一项。
- 同一逻辑设备重连时，新 `connectionSessionId` 替换旧条目；迟到的旧 session 事件不得覆盖新 session。
- Registry 已确认断开或会话终止时，Reducer 移除该条目；Catalog 不保留 `offline` 占位项，也不用 binding/历史伪造在线设备。
- state、map 和对外列表均为不可变快照。遥测电量、剩余时间等高频状态不写入 Catalog，仍由独立 `deviceStatusProvider` 提供；内部条目持有准入时冻结的 Profile 事实，其中包含字段支持集合。

**对外投影关系**

```text
DeviceConnectionRuntimeCatalog 内部 state
        ↓
devices / readyOutputDevices / deviceOf / availabilityOf
        ↓
deviceRuntimeProvider(logicalDeviceId)
deviceTargetProvider(logicalDeviceId) + 输出控制域校验
```

Catalog 的查询不能反向修改内部 state。`deviceTargetProvider` 在 `deviceOf(logicalDeviceId)` 的 Catalog 事实之上解析 target，并校验当前 session 和输出控制域；因此 Catalog 中存在 ready 设备不等于业务已经获得输出权限。


<br>
<br>

### 4.3 设备连接规则 `DeviceConnectionPolicy`

`DeviceConnectionPolicy` 是运行时模块的无状态纯规则组件。Coordinator 每次收到规范化候选或已确认连接事实时，将所需上下文作为参数传入，并执行 Policy 返回的决策。

Policy 负责：

- 处理当前的扫描结果下一步：继续等待候选/自动连接/返回给业务层选择。
- 处理连接意图与约束：确认是否可连接/拒绝连接。


**接口、输入与输出类型**

```dart
class DeviceConnectionPolicy {
  const DeviceConnectionPolicy({
    this.autoConnectDelay = const Duration(seconds: 2),
    required this.maxActiveConnectionsByProduct,
  });

  // Device composition 注入；业务 Feature 不能自行指定。
  final Duration autoConnectDelay;

  // 当前规则：每个产品最多一台已确认的活跃逻辑设备。
  final Map<OmaoProductId, int> maxActiveConnectionsByProduct;

  DeviceDiscoveryDecision evaluateDiscovery(
    DeviceDiscoveryPolicyInput input,
  );

  DeviceConnectionAdmissionDecision evaluateAdmission(
    DeviceConnectionAdmissionInput input,
  );
}

class DeviceDiscoveryPolicyInput {
  const DeviceDiscoveryPolicyInput({
    required this.discoverySessionId,
    required this.candidates,
    required this.scanEnded,
  });

  final int discoverySessionId;
  final List<DeviceDiscoveryCandidate> candidates;
  final bool scanEnded;
}

sealed class DeviceDiscoveryDecision {
  const DeviceDiscoveryDecision();
}

class KeepDiscovering extends DeviceDiscoveryDecision {
  const KeepDiscovering(this.candidates);
  final List<DeviceDiscoveryCandidate> candidates;
}

class ScheduleAutoConnect extends DeviceDiscoveryDecision {
  const ScheduleAutoConnect({required this.candidate, required this.delay});
  final DeviceDiscoveryCandidate candidate;
  final Duration delay;
}

class ConnectCandidateNow extends DeviceDiscoveryDecision {
  const ConnectCandidateNow(this.candidate);
  final DeviceDiscoveryCandidate candidate;
}

class RequireCandidateSelection extends DeviceDiscoveryDecision {
  const RequireCandidateSelection(this.candidates);
  final List<DeviceDiscoveryCandidate> candidates;
}

class CompleteDiscovery extends DeviceDiscoveryDecision {
  const CompleteDiscovery(this.reason);
  final DeviceDiscoveryCompletionReason reason;
}

class DeviceConnectionAdmissionInput {
  const DeviceConnectionAdmissionInput({
    required this.productIntent,
    required this.identity,
    required this.occupancy,
  });

  final OmaoProductId? productIntent;
  final ConfirmedDeviceIdentity identity;
  final DeviceConnectionAdmissionOccupancy occupancy;
}

class ConfirmedDeviceIdentity {
  const ConfirmedDeviceIdentity({
    required this.logicalDeviceId,
    required this.product,
  });

  // 仅由 BLE 成功确认身份且 Device Catalog 成功映射 Profile 后创建。
  final String logicalDeviceId;
  final OmaoProductId product;
}

class DeviceRuntimeSummary {
  const DeviceRuntimeSummary({
    required this.activeLogicalDeviceIdsByProduct,
  });

  // 仅包含已确认且尚未 offline 的运行时连接。
  final Map<OmaoProductId, Set<String>> activeLogicalDeviceIdsByProduct;
}

class DeviceConnectionAdmissionOccupancy {
  const DeviceConnectionAdmissionOccupancy({
    required this.committedLogicalDeviceIdsByProduct,
    required this.pendingLogicalDeviceIdsByProduct,
  });

  // 来自 RuntimeCatalog.summary() 的已提交连接。
  final Map<OmaoProductId, Set<String>> committedLogicalDeviceIdsByProduct;

  // Coordinator admission gate 内尚未写入 Catalog 的 reservation。
  final Map<OmaoProductId, Set<String>> pendingLogicalDeviceIdsByProduct;
}

sealed class DeviceConnectionAdmissionDecision {
  const DeviceConnectionAdmissionDecision();
}

class AcceptConnection extends DeviceConnectionAdmissionDecision {
  const AcceptConnection();
}

class RejectConnection extends DeviceConnectionAdmissionDecision {
  const RejectConnection(this.failure);
  final DeviceConnectionOperationFailure failure;
}
```

`DeviceDiscoveryPolicyInput.candidates` 已由 Coordinator 规范化（去除 BLE 原始字段）；`scanEnded` 表示底层扫描已正常结束，但不表示 Device discovery session 已结束。Policy 不读取 Registry。`DeviceRuntimeSummary` 是 RuntimeCatalog 导出的只读值对象，而不是 Provider 或 Catalog 本身；Coordinator 以它和 gate 内 pending reservation 组装 `DeviceConnectionAdmissionOccupancy`，Policy 只读取该不可变输入。

**扫描规则：候选数量决策与自动连接等待时长**

`evaluateDiscovery()` 先按本轮唯一且稳定的 `ref.candidateId` 去重，再按 3.5.2 规范化后的 RSSI 排序。有读数的候选在前，按 dBm 数值降序（例如 `-45` 在 `-80` 前）；`null` 全部排在末尾。两个读数相等或均为 `null` 时，按 `candidateId.compareTo` 升序。名称不参与去重或排序。Policy 按去重后的候选数作出下列决策。

| `scanEnded` | 当前候选数 | `evaluateDiscovery()` 返回 | Coordinator 后续动作 |
| --- | --- | --- | --- |
| `false` | `0` | `KeepDiscovering([])` | 保持 BLE 扫描，发布 `DeviceDiscovering([])`，取消已有自动连接计时器。 |
| `false` | `1` | `ScheduleAutoConnect(candidate, delay: autoConnectDelay)` | 发布 `DeviceDiscovering([candidate])`，为该 ref 创建自动连接计时器。 |
| `false` | `>= 2` | `RequireCandidateSelection(candidates)` | 取消自动连接计时器，冻结候选并释放本操作的扫描订阅，按 3.5.1 开始限时选择。 |
| `true` | `0` | `CompleteDiscovery(noCandidates)` | 结束 discovery session，发布 `DeviceDiscoveryCompleted(noCandidates)` 并使本 session 的 ref 失效。 |
| `true` | `1` | `ConnectCandidateNow(candidate)` | 消费该 ref，立即进入内部连接；不再等待自动连接 timer。 |
| `true` | `>= 2` | `RequireCandidateSelection(candidates)` | 用最后候选快照发布 `DeviceCandidateSelectionRequired(candidates)`，按 3.5.1 开始相同的限时选择。 |

`autoConnectDelay` 由 Device 组合根创建 `DeviceConnectionPolicy` 时注入，默认 `const Duration(seconds: 2)`；它不是 `startDiscovery()` 的参数，业务 Feature 不能为某次扫描改变该规则。

候选更新仍是同一个 ref 时，Coordinator 不重置其已启动的计时器；候选变为 `0`、`>= 2` 或唯一 ref 改变时才取消/重建。计时器到期后，Coordinator 必须以最新候选快照再次调用 `evaluateDiscovery(scanEnded: false)`：只有结果仍为同一 candidate 的 `ScheduleAutoConnect`，才发起内部连接。正常扫描结束则以 `scanEnded: true` 再次调用 Policy，并执行上表对应的终态决策。

**连接规则：产品并发连接限制与准入优先级**

当前默认规则是 Device 组合根传入 `const {OmaoProductId.omaoOne: 1, OmaoProductId.omaoMio: 1}`，即 `maxActiveConnectionsByProduct` 对每个产取 `1`。`DeviceRuntimeSummary.activeLogicalDeviceIdsByProduct` 只统计已确认、且连接状态尚未为 `offline` 的逻辑设备；`DeviceConnectionAdmissionOccupancy` 在此基础上再并入 Coordinator 尚未提交的 pending reservation。Policy 按同一产品的 `committed ∪ pending` 去重后统计；若集合已包含本次相同的 `logicalDeviceId`，它是同一设备会话更新/重连，不重复计数。

`evaluateAdmission()` 的输入已经是 BLE 确认、且被 Device Catalog 支持的连接事实；它按以下固定优先级返回决策：

1. `productMismatch`：`productIntent != null && productIntent != identity.product`。
2. `productConnectionLimitReached`：产品匹配后，排除同一 `logicalDeviceId`，该产品的其他已提交或 pending 逻辑设备数量已达到 `maxActiveConnectionsByProduct[product]`。
3. 以上均不满足时返回 `AcceptConnection()`。

`maxActiveConnectionsByProduct` 只接受 1..10 整数，默认策略为 1 。身份/Profile 未确认和 Device 不支持的 Profile 不进入 Policy：前者由 BLE Registry 返回连接失败，后者由 Coordinator 在调用 Policy 前映射为 `unsupportedProfile`。该顺序保证 Policy 只处理真正可由业务规则决定的准入问题。

**原子准入占位**

`DeviceConnectionPolicy` 保持无状态；并发限制由 Coordinator 的私有 admission gate 保证。gate 串行执行“组装 `committed + pending` 占用 → `evaluateAdmission()` → 对 Accept 同步登记 reservation”这一段，期间不得有异步等待或发布可重入回调。因此两个不同 `logicalDeviceId` 的同产品连接即使同时完成 Profile 确认，先获得 reservation 的连接占用名额，后者必然看到 pending 占用并得到 `productConnectionLimitReached`。

reservation 的键为 `logicalDeviceId + connectionSessionId`，值包含 product；同一逻辑设备的替换 session 不额外占用名额。reservation 只在以下两种方式结束：

- 在 gate 内先加入 `acceptedSessionKeys`，同步 `RuntimeConnectionConfirmed` 已归约并发布后，原子转为 Catalog committed 占用；
- 准入拒绝、连接/身份失效、操作取消、提交异常或精确断开时立即释放 reservation；尚未发布成功时还必须移除对应 accepted key，且不得留下可被后续 Policy 误计数的 reservation。

不得仅在 Policy 返回 `AcceptConnection` 后、Catalog 发布前依赖“当前目录为空”的判断；这段未提交窗口必须由 admission gate 覆盖。

<br>
<br>

### 4.4 设备运行时归约器 `DeviceRuntimeReducer`

`DeviceRuntimeReducer` 是无状态纯函数：输入当前 `DeviceRuntimeState` 和一个标准化运行时事件，输出新的不可变 state。它不订阅 Registry、不调用 BLE、不写记录，也不发布 Provider。

```dart
class DeviceRuntimeReducer {
  const DeviceRuntimeReducer();

  DeviceRuntimeState reduce({
    required DeviceRuntimeState current,
    required DeviceRuntimeEvent event,
    required Duration now, // Coordinator 从共享时钟采样，Reducer 不自行读钟。
  });
}

sealed class DeviceRuntimeEvent {
  const DeviceRuntimeEvent();
}

final class RuntimeTerminalExpiryChecked extends DeviceRuntimeEvent {
  const RuntimeTerminalExpiryChecked();
}

class RuntimeConnectionConfirmed extends DeviceRuntimeEvent {
  const RuntimeConnectionConfirmed({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.displayName,
    required this.isOutputAvailable,
    required this.profileFacts,
    required this.admissionProductIntent,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final String displayName;
  final bool isOutputAvailable;
  final DeviceProfileFacts profileFacts;
  // 仅 Reducer 的内部 entry 使用；不投影到 DeviceRuntimeSnapshot。
  final OmaoProductId? admissionProductIntent;
}

class RuntimeConnectionStateUpdated extends DeviceRuntimeEvent {
  const RuntimeConnectionStateUpdated({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.connectionState,
    required this.displayName,
    required this.isOutputAvailable,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceRuntimeConnectionState connectionState;
  final String displayName;
  final bool isOutputAvailable;
}

class RuntimeConnectionDisconnected extends DeviceRuntimeEvent {
  const RuntimeConnectionDisconnected({
    required this.logicalDeviceId,
    required this.connectionSessionId,
    required this.reason,
  });

  final String logicalDeviceId;
  final int connectionSessionId;
  final DeviceConnectionUnavailableReason reason;
}

```

**事件归约规则**

对逻辑 ID 为空白或 session 非正的事件，Reducer 直接返回传入的 `current`。对合法 ID 的迟到事件，按下列分支比对 session，命中忽略条件也返回 `current`。诊断、准入失败通知和 BLE 清理均由 Coordinator 在事件入口处理。

- `RuntimeConnectionConfirmed`：先按下列顺序决定：
  1. 当前目录有同 ID 条目时，`connectionSessionId < current` 忽略；`== current` 时比较冻结事实：比较 `profileFacts` 的 profileId、产品、能力版本、有序通道列表内容，并用 `sameValueAs` 比较全部字段支持事实，`admissionProductIntent` 必须等于内部 entry 保存的值。全部相等才是严格幂等，直接返回 `current`，不得刷新 `displayName`、`connectionState`、`isOutputAvailable`、产品、字段支持或连接意图；任一不等同样返回 `current`，绝不改写内部 entry。Coordinator 必须在投递前检测这一冲突并按 4.1.2 精确清理该会话；Reducer 的此分支只是防御性兜底。
     `> current` 时才原子替换为新 session。
  2. 当前目录无条目、但终态表有同 ID 条目时，`connectionSessionId <= terminal.connectionSessionId` 忽略并保留终态；只有 `> terminal.connectionSessionId` 才加入新快照，并在同一次归约中清除旧终态。
  3. 当前目录不存在该 ID、且终态不存在或 confirmed session 严格大于终态 session 时，Reducer 可加入新快照；Coordinator 必须先复核 Registry 当前完整快照仍含该 exact session，并在同一准入提交内登记该 key 到 `acceptedSessionKeys`，同时提供要冻结的 `admissionProductIntent`。`watchConnections()` 不得发送这一事件。否则不得投递 confirmed，只记录迟到事件诊断或清理底层链路。

  Reducer 仅在首次接受某 exact session、终态后的已验证更大 session 重连，或以更大 session 替换时，以固定 `DeviceRuntimeConnectionState.ready` 创建 Catalog 条目并冻结完整的 `profileFacts` 与 `admissionProductIntent`；同一当前目录 session 不存在“确认事实刷新”。对外仍只投影轻量 `DeviceRuntimeSnapshot`。
- `RuntimeConnectionStateUpdated`：仅当 state 中存在相同 `logicalDeviceId + connectionSessionId` 时更新 `connectionState`、`displayName` 和 `isOutputAvailable`；其 `connectionState` 在类型上只能是 `ready`、`reconnecting` 或 `disconnecting`。若三项可变事实与现有 snapshot 完全相同，Reducer 必须直接返回同一个 `current`，不发布 RuntimeStore 更新；Registry 可能因遥测重发连接快照，而遥测不是 runtime 连接事实。未知或旧 session 的更新一律忽略，不能创建新设备条目。Coordinator 若收到 BLE `disconnected`、`offline` 或其他终态事实，必须发送 `RuntimeConnectionDisconnected`；若发生绕过类型边界的非法状态输入，Coordinator 记录诊断，Reducer 防御性返回 `current`。
- `RuntimeConnectionDisconnected`：仅在当前目录条目匹配事件的完整 session 键时，在同一个 nextState 内移除该条目，并将 `(connectionSessionId: event.connectionSessionId, reason: event.reason, terminatedAt: now)` 按 4.2 的期限与容量规则写入终态表。重复事件或旧 session 迟到时返回原 state，保留已有原因。下一次已验证且 session 更大的确认新连接写入条目时清除旧终态。

- `RuntimeTerminalExpiryChecked`：仅移除在 `now` 已到期的终态项，在线目录保持原样；没有到期项时返回 `current`。

验收：主动断开请求返回后仍可查到 runtime，确认终止后一次切换到带原 session 的 `userDisconnected`；恢复中的 session 保持 available，恢复耗尽后一次切换到 `recoveryExhausted`。session 4 终止后再投递 session 3 confirmed，Reducer 必须返回原 state；session 5 confirmed 才可替换终态。向仍在线的 session 5 重复投递相同冻结事实的 confirmed，state 必须保持对象/内容不变；投递相同 session 但不同 product 或任一 telemetrySupport 字段的 confirmed，也必须保持原冻结事实，Coordinator 关闭该 session 输出并只请求精确断开。新 session 已准入后再投递旧断开事件，仍应读到新 session 的 available。

`RuntimeConnectionConfirmed.profileFacts` 是已完成 Profile 映射后的稳定结果；同一 exact session 的重复 confirmed 只能验证一致性，不能改写它们，其余状态更新也不允许改写它们。`offline` 和 `connecting` 不作为 Catalog 内条目状态写入：Coordinator 应将已确认断开规范化为 `RuntimeConnectionDisconnected`，保持“目录只含当前连接”的约束。

<br>
<br>


### 4.5 在线上下文最小投影 `DeviceContextRuntimeSource`

`deviceContextRuntimeSourceProvider(logicalDeviceId)` 是 `deviceContextProvider` 的内部 Catalog 投影，不是 Feature API。它从 RuntimeCatalog 只选择解析该 ID 上下文所需的三个事实：目标 exact session 的 `connectionSessionId`、该 session 冻结的 `profileFacts`，以及该 facts 所属产品的已准入逻辑设备数。它不暴露可变连接展示状态、输出可用性、遥测，且不同产品的其他设备变化不会使其失效。

该投影按语义相等比较。只有目标 session/Profile facts 改变，或同产品已准入设备数改变时，才重新计算 `deviceContextProvider`；Registry 因遥测重发同一连接快照、目标设备的名称/输出状态变化，均不得使 `FutureProvider` 重新进入 loading 或替换页面路由。产品数仍必须保留，因为它是 `conflictingDevices` 判定的输入。Feature 既不得订阅此内部组件，也不得从中取得 `profileFacts`；它只能消费 `DeviceContext`。

**UnityDeviceBridge 的受限只读兼容例外（目标设计，待实施）**：现有公开 DeviceContext 不携带 connectionSessionId，不能直接证明异步能力结果的 exact-session 归属；在 Unity、Device 代码和接口均不改造的约束下，允许应用组合层 `lib/bridges/unity_device/compat/` 内单个适配器只读此现有投影，同时捕获 session 与其冻结 profileFacts.capability，再与公开 Catalog/target 和获批 grant 校验。该例外不向 Story、普通 Feature 或 Unity 开放内部组件，不读取产品数量进行准入、不重解析产品/Profile、不写 RuntimeStore、不绕过原控制接口；输出只保留 Bridge 私有的 session/能力快照。代价是这一适配器依赖 Device 内部投影、须随内部调整验证兼容性，不将其宣称为稳定公共 API；能力缺失/归属失配不得回退历史 binding。Device 事实生产、授权与停止逻辑及公共接口均不改变，完整流程见 [UnityBridge 能力兼容路径](./UnityBridge剧情通信.md#能力与-exact-sessionbridge-内部只读兼容路径)。


<br>
<br>

## 5 设备控制

### 5.1 设备控制管理器 `DeviceControlManager`

**契约：每个 exact session 的交接屏障。** Manager 在现有槽位、stop registry 和传输队列上落实以下保证，不将所有普通帧或不同设备放入全局串行队列：

- 关闭旧 grant 的提交闸门并取消尚可取消的旧帧后，等待可能影响同一 target 的在途停止及旧写收敛；成功后才可签发新 grant。普通输出帧不能无限阻塞安全停止；断连和失效必须立即关闸并取消等待请求。
- 停止和交接绑定 exact session、grant 身份及操作代次。异步完成前后均校验当前槽位及操作归属，旧 release、stop 回调或订阅清理不得撤销、停止或覆盖新 grant。仅忽略迟到回调不足以阻止旧停止命令影响新输出，实际停止写也必须在新输出之前收敛。
- 临时停止期间保持当前有效申请的可取消等待；停止完成后重新核对连接、槽位、请求和 5.3 Policy。取消、替代、session 失效或失败时结束等待；多个并发请求须重新仲裁并仅产生一个有效 grant，不得依次执行已过期请求。
- 安全停止失败或超时继续锁住该 session，不为改善响应而跳过停止；不同 target 独立推进。旧 session 的迟到完成及传输写不能影响重连后的新 session。

验收应以可控异步测试覆盖旧 stop 挂起时的新申请、用户取消、连续请求、stop 失败及迟到完成、多 target 部分失败和重连；断言旧写或停止完成后才出现新 grant 的首次输出，并验证 UI 只消费 Device 的状态结果。

`DeviceControlManager` 是 2.6 设备控制域的唯一有状态内部实现。它按精确的 `logicalDeviceId + connectionSessionId` 管理输出控制槽位，统一完成输出授权、来源仲裁、逻辑帧提交和会话失效后的安全撤销。`deviceControlActionsProvider` 的 Device composition adapter 才实现对外的 `DeviceControlActions`：它在委托 Manager 前完成 Catalog 的 current/ready/output-available 复核；Feature 只通过该动作、状态和 grant 契约交互，不能取得 Manager。

输出槽位直接由 BLE output-target 生命周期创建、失效和销毁；不存在额外的 Domain、Registry 或 Participant 生命周期层。

Manager 通过 BLE 层获得真实设备数据状态，不依赖 RuntimeCatalog 获得设备信息。

<br>

**内部入口与职责**

```dart
class DeviceControlManager {
  DeviceOutputRequest requestOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
    required String requestId,
  });

  // Manager implementation detail, never exported to Feature.
  Future<DeviceOutputGrantResult> _acquireOutput({
    required DeviceSignalControlTarget target,
    required DeviceOutputOwner owner,
  });

  Future<void> releaseOutput(DeviceOutputGrant grant);

  // 供 deviceOutputControlStateProvider(target) 投影只读状态。
  DeviceOutputControlState stateOf(DeviceSignalControlTarget target);
  Stream<DeviceOutputControlState> watch(DeviceSignalControlTarget target);

  // 仅供 deviceTargetProvider 的 Device composition resolver；
  // 不对 Feature 导出，且不要求先构造公开 target。
  DeviceOutputDomainAvailability outputDomainOf({
    required String logicalDeviceId,
    required int connectionSessionId,
  });
  Stream<DeviceOutputDomainAvailability> watchOutputDomain({
    required String logicalDeviceId,
    required int connectionSessionId,
  });

  // 仅供 Coordinator 的主动断连流程调用；不是对外 Feature API。
  Future<DeviceOutputStopOutcome> terminateExactSession({
    required String logicalDeviceId,
    required int expectedConnectionSessionId,
  });

  // 仅供 Coordinator 在 Catalog 产品冲突边界调用；Manager 不读取 Catalog。
  // active=true 在返回前已关闭 gate、撤销 grant 并启动安全停止；
  // active=false 表示 Catalog 已不再要求该 fence：若 stop pending，Manager 记录
  // 解除期望并在同一次 stop 成功时自动复核/解除；Coordinator 不得重试调用。
  // active=false 绝不绕过 targetInvalidated 或 safetyStopFailed 锁。
  void setProductConflictFence({
    required Iterable<DeviceExactSessionKey> keys,
    required bool active,
  });

  // 仅供 Device composition 订阅 BLE 输出 target 生命周期后调用。
  Future<void> handleTargetLifecycle(BleOutputTargetLifecycleEvent event);
}
```

```dart
// Device 内部类型；不属于 2.2 / 2.6 的对外模型。
sealed class DeviceOutputDomainAvailability {
  const DeviceOutputDomainAvailability();
}

final class DeviceOutputDomainReady
    extends DeviceOutputDomainAvailability {
  const DeviceOutputDomainReady();
}

final class DeviceOutputDomainUnavailable
    extends DeviceOutputDomainAvailability {
  const DeviceOutputDomainUnavailable(this.reason);
  final DeviceOutputDomainUnavailableReason reason;
}

enum DeviceOutputDomainUnavailableReason {
  slotMissing,
  stopPending,
  safetyStopFailed,
  outputInvalidated,
}
```

- `stateOf` / `watch`：提供单个 exact target 的只读 `DeviceOutputControlState`；`deviceOutputControlStateProvider(target)` 直接投影 `watch` 的首个快照和后续更新，不能以 `stateOf` 后接 stream 实现。`watch` 的注册、首个快照和后续 revision 与所有状态修改在同一串行队列中线性化，契约见 2.6。当前物理会话先按下文读取 Registry 的待确认或失败锁；其余未知、旧 session 或已销毁槽位返回/发布 `unavailable` 状态，而不是复用其他 target 的状态。
- `outputDomainOf` / `watchOutputDomain`：仅向 2.2.6 的 composition resolver 提供 exact-session 槽位是否可授权的内部事实；不接受公开 target、不能签发 grant，也不暴露 owner、grant 或 BLE 细节。新订阅与状态改变在同一 Manager 串行队列中线性化，先给当前快照，后给不重复的变化；Provider 用它与 Catalog 的订阅重新计算 `DeviceTargetAvailability`。所有 `DeviceOutputDomainUnavailable` 在对外 target 层统一折叠为 `outputUnavailable`。
- `handleTargetLifecycle`：消费仅限内部的 `BleOutputTargetLifecycleEvent`。ready 时只有该 exact session 尚未被标记为 output-invalidated，才以事件携带的 `BleDeviceOutputTarget` 建立私有槽位和逻辑输出适配；invalidated 时必须先按同类型键把 Registry 的该 session 记录锁为 `outputInvalidated`，再撤销、停止并丢弃该会话的槽位。该锁在同一 exact session 内不可逆：后续迟到 ready 只记录诊断，不创建槽位、不恢复 Provider 的可授权状态，**也不得因收到 Ready 清除失效 key**。新的物理连接只能凭 Registry 签发的更大 session 建立不同键的槽位。此流程可以先于 Catalog 准入和 Feature 查询。该 BLE 类型不会穿过 2.6 的对外接口。
- `requestOutput`：为 Feature 创建可取消的申请句柄；驱动该申请的私有 `_acquireOutput` 在验证 target 仍对应 ready 槽位后调用 5.3 的 `DeviceOutputArbitrationPolicy`，仅执行“拒绝”或“先安全停止/撤销旧 grant、再创建新 grant”的决策。
- `releaseOutput` 与 `terminateExactSession`：先关闭提交闸门并撤销授权，再尽力停止该 grant/exact session 的逻辑输出；两者都经 5.2 的 stop operation 等待最终 outcome。`releaseOutput` 在 outcome 收敛后始终正常完成，停止结果通过控制状态投影；`terminateExactSession` 则将该 outcome 返回给 Coordinator，后者无需等待 Registry 的物理断开即可继续请求断连。

`isOutputAvailable == false` 本身仍可表示同一 session 的临时能力降级，后续有效状态更新可以恢复为 `true`；只有 BLE 明确的 `target invalidated` 才写入不可逆闸门。BLE 若希望同一物理会话重新可输出，必须不要发送 invalidated，而应使用临时可用性变化；一旦发送 invalidated，Device 要求取得 Registry 签发的更大 `connectionSessionId` 后才重新授权。

| Manager 方法 | 调用方 | 用途 |
| --- | --- | --- |
| `requestOutput` / `releaseOutput` | `deviceControlActionsProvider` 的 composition adapter | adapter 先复核 Catalog，再委托 Manager 完成 2.6 对外的可取消申请和释放动作。 |
| `stateOf` / `watch` | `deviceOutputControlStateProvider(target)` 适配层 | 对外控制状态查询。 |
| `outputDomainOf` / `watchOutputDomain` | `deviceTargetProvider` 的 Device composition resolver | 仅合成 target 可用性；不对 Feature 导出，不能替代 2.6 的控制状态订阅。 |
| `terminateExactSession` | `DeviceConnectionCoordinator` | 主动断连前撤销并尽力停止 exact session；接收 `logicalDeviceId + expectedConnectionSessionId`，返回内部终止结果，但不会因 stop 失败阻止请求断连。 |
| `setProductConflictFence` | `DeviceConnectionCoordinator` | Catalog 同产品冲突进入/解除边界的内部安全互锁；`active: false` 是持久的解除期望，停止 pending 时由 Manager completion 自动复核，不要求 Coordinator 重试。只接受 exact session keys，不读取或缓存 Catalog，不对 Feature 导出。 |
| `handleTargetLifecycle` | Device composition 中的 BLE output target 订阅 | 意外断连、连接降级或 session 替换时立即阻止旧 grant、完成安全停止并销毁槽位。 |

<br>

**Manager 内部完成的控制职责**

`DeviceControlManager` 以 `Map<BleDeviceOutputTarget, _TargetControlSlot>` 维护私有槽位。ready 事件直接提供键；`requestOutput` 驱动的私有授权、`stateOf` 和 `watch` 从公开 target 取出 `logicalDeviceId` 与 `connectionSessionId` 构造同类型的 BLE 键，再查找槽位。主动终止同样使用捕获的 exact session 两字段查找。两类 target 各自在本类型内按这两个字段判等。

- **槽位与状态**：每个 ready 的 BLE target 最多一个槽位，持有控制状态字段、当前 owner、授权代次和内部逻辑输出适配。建槽时无需公开 target，也不产生 grant。`stateOf/watch` 使用调用方传入的公开 target 和槽位状态字段构造 `DeviceOutputControlState`；会话仍有失败锁时优先投影 `revoked(safetyStopFailed)`，正在交接清理时投影 `transitioning`；其余槽位缺失时投影 `unavailable`。
- **授权与仲裁**：`requestOutput` 驱动私有授权检查 target/session/槽位就绪性，依据 owner 仲裁规则决定拒绝或交接。交接时按下述顺序撤销旧 grant 并完成安全停止，再同步安装新 grant 与标识、发布匹配的 `granted` 快照，最后向申请方返回该 grant；不会同时给同一 target 发出两个有效 grant。
- **grant 有效性**：每个 grant 绑定 target、owner 与内部授权代次。`releaseOutput`、`submit` 和 `submitIdle` 都校验该代次仍是当前授权；旧 session、被替换、已释放或已失效的 grant 只能得到类型化拒绝，不能影响新 owner。
- **逻辑帧提交**：grant 暴露的 `DeviceSignalOutput` 回调 Manager。Manager 校验 `DeviceSignalFrame` 的值域、当前产品支持的通道、授权和 target 就绪性后，才通过槽位内的内部输出适配提交到已确认 Profile；BLE payload、GATT、Router、lease 和端口始终不离开 Manager。
- **安全停止与撤销**：释放、owner 切换、主动断连、意外失效都会先关闭该槽位的提交闸门、使 grant 失效，再停止已输出的逻辑帧。关闭闸门必须先于任何异步停止，避免停止尚未完成时继续提交。当前 grant 主动 `releaseOutput` 时，`Stopped` / `AlreadyInactive` 直接发布 `idle`，不发布 `revoked` 中间快照；`TargetUnavailable` 直接发布 `unavailable`；`SafetyStopFailed` 保持 `revoked(safetyStopFailed)`，绝不恢复 `granted`。owner 切换、连接失效或普通写失败时，按对应原因保持/发布 `revoked`。连接确认断开后，该 target 的读取状态转为 `unavailable`。

**安全停止失败后的恢复条件**

物理连接由 BLE Registry 持有，停止结果与输出失效闸门也由 Registry 在该物理会话的内部记录中保存，以完整的 `(logicalDeviceId, connectionSessionId)` 为键。新物理会话创建时初始化一次。记录分别维护“无待确认停止 / 停止待确认 / 停止失败已锁定”以及不可逆的 `outputInvalidated` 标记。Device composition 向 Manager 和 Adapter 注入对同一记录的读写入口。Manager 继续负责 grant、仲裁和公开控制状态；槽位及 Provider 的销毁不释放 Registry 的会话记录。

- **登记和完成**：在需要确认的停止开始时（包括 Manager 销毁时对其活动输出的清理），在首次异步等待、移除槽位或让新 Manager 接管前，同步向 Registry 登记停止操作，取得绑定该 exact session 的操作凭据。Registry 持有完成回调及有限超时；即使发起方已销毁，也会处理结果。只接受匹配该凭据的完成通知。全部已登记的停止成功且在途写已排空才解除待确认；任一次失败、超时或无法确认排空即锁定。重复回调、迟到的成功或重试停止均不能清除失败锁。
- **重建和授权**：Manager 接手 ready 会话、签发 grant 前均读取 Registry 的当前记录；最终核对与安装 grant 同步完成。停止待确认时，Manager 保持仍有效申请的可取消等待；停止 outcome 收敛后重新核对 exact session、请求有效性和 Policy，再签发 grant 或返回明确拒绝。停止失败锁定时返回 `safetyStopFailed`，`outputInvalidated` 时返回 `targetUnavailable`。新 Manager 没有继承旧 grant，`stateOf/watch` 据此将待确认的接管清理投影为 `transitioning`，将失败锁投影为 `revoked(safetyStopFailed)`，将 output-invalidated 投影为 `unavailable`，并订阅后续变化。原 Manager 内仍有效 grant 的普通 `submitIdle()` 等待期间沿用 3.6.5 的帧排队规则。重复 ready 只复用尚未 output-invalidated 的现有记录；查不到当前会话记录或记录已 output-invalidated 时保持不可用，不能按首次 ready 重建一条可授权槽位。
- **清理**：只有 Registry 确认该物理会话已经终止才释放其记录及 `outputInvalidated` 标记。终止路径必须先按 5.2 调用 `finalizeTerminatedSession`，将该 session 的全部 pending stop 收敛为 `TargetUnavailable` 或保留已先完成的 outcome，再销毁 Adapter/槽位和活动记录；已完成 outcome 的 tombstone 继续保留到 `stopOutcomeRetention`。重建 Registry 若需销毁记录，必须先终止对应物理会话；若移交仍存活的连接，必须连同记录、输出失效闸门与未决停止一起移交。断开请求失败可重试断开；新的物理连接在 Registry 当前 entry 与 Coordinator 准入均确认、且输出就绪后才创建不带该标记的新记录并可重新申请授权。旧 session 的失败或 ready 通知只作用于旧记录。

验收覆盖两种重建顺序：先令停止失败再重建 Manager，以及挂起停止、重建 Manager、再让停止超时。两者都在同一连接上重放 ready，验证新 Manager 在待确认期间无法授权，失败后持续拒绝，迟到成功也不能解锁。另覆盖 ready → invalidated → 同 exact target 迟到 ready：不得重建槽位或恢复授权，Catalog 的 `isOutputAvailable` 持续为 false；确认断开并由已验证的新物理连接重新准入后，新 session 才可获授权，旧回调不能锁住或复活它。

**同一 exact session 上的在途写入与 owner 交接**

- 每次 `submit` 或 `submitIdle` 在首次异步等待前，同步校验并登记到该槽位的当前授权代次。普通帧按 3.6.5 同步入队并确定提交结果；每个槽位的 BLE 副作用串行执行。出队时复核 exact session、闸门、grant 和帧代次：
  - 已替换的帧直接跳过；当前帧在 start 前登记唤醒并让出队列，在 end 及以后跳过输出并按需停止仍在运行的旧输出，在窗口内只派发剩余时长。
  - 显式 idle 按 3.6.5 的登记顺序阻止后续帧越过停止写；派发 idle 时检查会话与 grant，不用新帧代次将它丢弃。
  - 不同槽位可以独立推进。
- 撤销时同步关闸、使旧代次失效，取消尚未派发的普通帧和 idle。
  - 普通帧已确定的入队结果保持有效。
  - 尚未派发且正在等待结果的 idle 调用按 3.6.7 判定：exact target 已不可用返回 `targetUnavailable`，target 仍可用而 grant 失效返回 `grantRevoked`。
  - 已经交给 Adapter 的操作由槽位跟踪，交接须等待它们结束或确认已取消。
  - 等待期间，同一槽位的其他授权请求也必须受此次交接约束。
- 交接的安全停止是 Manager 发起的独立操作。
  - Adapter 的 `stop` 必须清除旧输出的延时、定时重发和仍可取消的底层待写命令，并等待已开始且不可取消的写按该 session 的传输顺序完成，再写入安全停止。该顺序同样覆盖旧 `submitIdle` 的停止写。
  - 只有能保证旧操作及其回调均不能再写入或改变 Sender 状态、且安全停止写成功，才可返回停止成功。`Router.submit` 接受请求、Adapter 返回 `accepted` 或停止命令获得 GATT 队列优先级，都不足以证明旧写已结束。
- 停止成功后，Manager 重新确认槽位、会话、输出资格及本次交接仍有效，再签发新 grant。等待超时、无法确认旧写结束或安全停止失败时，保持关闸，以 `safetyStopFailed` 拒绝交接；超时后的迟到完成不得重新打开槽位。主动断连仍按 4.1.3 继续请求断开。

验收时用可控的 Adapter 和 transport 分别挂起旧 `submit`、旧 `submitIdle`，覆盖等候派发、Router 已接受但尚未写入、BLE 写已开始三种时点。在各时点切换 owner，再恢复旧操作，断言实际写入顺序为“旧写完成或取消 → 安全停止成功 → 新 owner 首次写入”。另覆盖超时后旧操作才完成，确认未签发新 grant。

Profile 输出映射由 5.2 的内部适配器承担，owner 仲裁规则由 5.3 的无状态 `DeviceOutputArbitrationPolicy` 独立承担；不存在额外的控制域、注册中心或生命周期层。

<br>

**边界**

- 不发起扫描、连接或断开；`DeviceConnectionCoordinator` 在主动断连前调用 `terminateExactSession(logicalDeviceId, expectedConnectionSessionId)`，随后才请求 BLE Registry 断开。
- 不维护 `DeviceConnectionRuntimeCatalog`、页面/业务的设备选择状态或产品连接规则；Catalog 决定 current/ready/output-available 的业务连接事实，Manager 只按 exact session 回答自己的输出域是否 ready。`deviceTargetProvider` 在 Device composition 中取两者交集，`deviceControlActionsProvider.requestOutput` 再次复核 Catalog 后才调用 Manager；Manager 绝不反向读取或缓存 Catalog。
- 可以订阅 BLE 输出 target 生命周期，原因是安全撤销必须紧贴底层会话失效；这不是第二份业务运行时状态，也不向 Feature 暴露 BLE 事件。

```text
主动断连：Coordinator → DeviceControlManager.terminateExactSession(exact session key)
                         → BLE Registry.requestDisconnect(logicalDeviceId)

意外断连：BLE output target invalidated → DeviceControlManager.handleTargetLifecycle(event)
```

<br>
<br>

### 5.2 逻辑输出适配器 `DeviceLogicalOutputAdapter`

`DeviceLogicalOutputAdapter` 是每个 ready exact target 私有持有的 Profile 输出适配边界。它将已经通过 Manager 校验的 `DeviceSignalFrame` 编码并提交给已确认 Profile 的底层输出能力，也负责空闲帧和停止命令；它不管理 owner、grant、仲裁、target 选择或运行时状态。

它不是 Provider，不由 Feature 创建或取得，也不暴露 BLE connection、GATT、lease、平台设备 ID 或 BLE payload。不同产品/Profile 可以提供不同实现，但对 Manager 保持相同的逻辑帧接口。

```dart
abstract interface class DeviceLogicalOutputAdapterFactory {
  // 只在收到已由 Registry 注册到 Router 的 ready target 后调用。
  DeviceLogicalOutputAdapter? create(BleDeviceOutputTarget target);
}

abstract interface class DeviceLogicalOutputAdapter {
  // 仅接收已通过 target、grant、能力和值域校验的逻辑帧，owner 已由
  // Manager 决定；Adapter 仅将它映射为 Core 的 SignalSource。
  Future<DeviceOutputAdapterSubmissionResult> submit({
    // 包含已归零 delay、剩余 duration、代次与失败回调的内部派发请求。
    required DeviceOutputDispatch dispatch,
    required DeviceOutputOwner owner,
  });

  // 停止该 exact target 的当前输出；实现调用 Router.stop(target)，无需 source。
  Future<DeviceOutputAdapterSubmissionResult> submitIdle();

  // 用于 idle、释放、接管、主动断连或会话失效的停止执行。
  // request 携带 Registry 签发的 ticket 与完成 reporter；Adapter 必须最终报告一次。
  void stop(DeviceOutputStopRequest request);
}

sealed class DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSubmissionResult();
}

class DeviceOutputAdapterSubmitted
    extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSubmitted();
}

class DeviceOutputAdapterTargetUnavailable
    extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterTargetUnavailable();
}

class DeviceOutputAdapterSafetyStopFailed
    extends DeviceOutputAdapterSubmissionResult {
  const DeviceOutputAdapterSafetyStopFailed();
}
```

<br>

**创建、调用与销毁边界**

- `BleOutputTargetReady` 故意只携带 exact target，不携带 Profile。Registry 在发布该事件**之前**，已调用 Core `BleDeviceOutputRouter.registerReadySession(target, profile, transport)`；Router 因此已持有该 target 的已确认 Profile、编码器与 transport。Manager 将 ready 事件的 `BleDeviceOutputTarget` 原样传入 `DeviceLogicalOutputAdapterFactory.create(event.target)` 创建 Adapter；Factory 使用同一个 Router 构造 target 绑定的 Adapter，不再按 target 查询或复制 Profile。若 Router 已不再持有该 BLE target，Factory 返回 `null`，Manager 不建槽；对应公开 target 的状态查询得到 `unavailable`。
- `DeviceOutputGrant.output.submit/submitIdle` 都先回到 Manager。两者按 3.6.7 先校验 exact target，再校验 grant 代次；`submit` 额外校验逻辑通道能力和值域后，以当前已授权 `owner` 调用适配器。适配器无需也不得再次做 owner 仲裁或 grant 校验。
- 3.6.5 的起止时间由槽位统一调度。Adapter 只派发已到开始时刻的输出，协议延迟取零。Sender 周期重发时沿用原帧截止时间，每次写入前复核代次；限时帧的单包持续时间不得超过剩余窗口和 Profile 可表达的时长。协议默认的单包时长可用于持续帧的周期刷新，不能将逻辑帧截短为单包时长，也不能通过重发延长限时帧。BLE 停止写的送达情况按实际传输结果处理。
- Adapter 将 `DeviceSignalFrame` 的 `WaveformChannel` 映射为 Core `DeviceSignalOutput`，构造 `DeviceSignal`；同时将传入的已决策 `DeviceOutputOwner` 映射为 Core `SignalSource`，最后调用 `BleDeviceOutputRouter.submit(target, source: ..., signal: ...)`。owner 只作为本次 Core 提交的审计来源，不被 Adapter 保存、比较或仲裁。
- `submitIdle` 不属于普通 signal 提交：Manager 已确认调用者仍持有该 target 的唯一有效 grant 后，以 `DeviceOutputStopReason.idleRequested` 走 5.1 的 Registry `beginStop → ticket → completeStop` 协议；成功只停止当前输出，不释放该 grant。Adapter 以 request 内的 ticket 调用 `BleDeviceOutputRouter.stop(target)`。Router 的 stop 是 exact-target 安全停止，不要求 `SignalSource`；因此 Adapter 接口不接收、保存或推断 owner。
- `Router.submit(...) == true` 时，Adapter 返回 `DeviceOutputAdapterSubmitted`；因 exact target 不可用而拒绝普通帧提交时，返回 `DeviceOutputAdapterTargetUnavailable`。普通帧的 Adapter 结果仅用于后续派发处理，不能改写入队时的 `accepted`；派发时发现 target 失效，Manager 作废其任务并通过控制状态反映失效。所有停止（包括 `submitIdle`）的 Router 结果、传输失败和超时都必须通过 ticket 的 completion reporter 交给 Registry，由 Registry 归约为统一的 `DeviceOutputStopOutcome`；不能让 Adapter 以 `Succeeded / AdapterFailed` 之类的二值结果让不同调用路径各自解释。
- **普通帧已接受后的失败**：Sender 对首次写和每一次周期重发使用相同规则。当前 exact session 上的写返回失败、抛错或超过 transport 的有限写入时限时，首次失败即停止该输出的重发，并经 Router/Adapter 调用提交时绑定的 `onOutputWriteFailed`。Manager 同步关闭对应 grant 的闸门，清除其待发帧及定时器，发布 `revoked(outputWriteFailed)`，再执行 5.1 的排空和安全停止。Feature 由该状态停止生产；原 `submit` 仍为 `accepted`。不得等到下一次 `submit` 才报告故障，或在后台无限重试。
- **归属与恢复**：预期的未派发取消（帧被替换、过期或 grant 已释放）不算写失败。已派发的写即使所属帧刚被替换，失败仍归属该 grant；每个 grant 只触发一次故障清理。旧 grant 正在交接时将失败并入它的清理，旧 session 或已完成交接的回调不能撤销新 grant。若已确认链路失效，按会话生命周期收敛。若链路仍 ready，只有旧写已确定结束且安全停止成功后，才允许在同一 session 显式申请**新** grant。写超时本身不能证明平台写已取消；若在清理时限内无法排空，或停止写也失败，升级为 `revoked(safetyStopFailed)` 并执行 5.1 的重连规则。
- target invalidated、session 替换或 Manager 终止 target 时，Manager 按 5.1 关闭提交闸门，取消或等候已登记的旧操作，再调用具备上述写入顺序保证的 `stop`，随后丢弃适配器。target invalidated 必须先写入 Registry 的 `outputInvalidated` 闸门；stop 失败或同 exact target 的迟到 ready 都不会令旧实例重新可用。

验收覆盖首次写返回失败、首写成功而周期重发失败，以及写超时后才收到平台完成回调。断言首个故障后停止重发、旧 grant 失效且只执行一次清理。分别验证停止成功后同 session 可重新申请、停止失败后同 session 重复 ready 和再次申请仍被拒绝，以及新 session 可以取得新 grant。

`DeviceLogicalOutputAdapterFactory` 与 Router 仅在 Device composition 中装配；它们不是 Feature 可读取的 Provider。该创建关系可表达为：

```text
Registry 确认 Profile
  → Router.registerReadySession(target, profile, transport)
  → 发布 BleOutputTargetReady(target)
  → Manager 调用 AdapterFactory.create(event.target)
  → Adapter 可用时，以 event.target 为键建槽并持有 Adapter
```

<br>

**内部停止契约与失败处理**

`DeviceLogicalOutputAdapter` 不作为第 2 节或第 3 节的对外对象。Manager 对其停止结果使用如下内部技术契约：

```dart
enum DeviceOutputStopReason {
  idleRequested, // 当前 grant 只请求停止当前输出，授权与仲裁资格仍保留。
  released, // 当前 owner 主动释放 grant。
  ownerPreempted, // 新 owner 按仲裁规则接管。
  disconnectRequested, // Coordinator 正在主动断连。
  sessionInvalidated, // BLE 会话已失效、降级或被替换。
  productConflict, // Catalog 同产品冲突的安全互锁。
  outputWriteFailed, // 普通帧写失败，排空在途写并尝试安全停止。
}

// Registry 以 exact session 签发；不可由 Manager、Adapter 或 Feature 构造。
final class DeviceOutputStopTicket {
  const DeviceOutputStopTicket._();
}

// Registry 为一次正在收敛的 exact-session stop 签发；
// Manager、Adapter 或 Feature 均不可构造或伪造。
final class DeviceOutputStopOperation {
  const DeviceOutputStopOperation._();
}

sealed class DeviceOutputStopExecutionResult {
  const DeviceOutputStopExecutionResult();
}

final class DeviceOutputStopExecutionStopped
    extends DeviceOutputStopExecutionResult {
  const DeviceOutputStopExecutionStopped();
}

final class DeviceOutputStopExecutionTargetUnavailable
    extends DeviceOutputStopExecutionResult {
  const DeviceOutputStopExecutionTargetUnavailable();
}

final class DeviceOutputStopExecutionFailed
    extends DeviceOutputStopExecutionResult {
  const DeviceOutputStopExecutionFailed();
}

final class DeviceOutputStopExecutionTimedOut
    extends DeviceOutputStopExecutionResult {
  const DeviceOutputStopExecutionTimedOut();
}

sealed class DeviceOutputStopOutcome {
  const DeviceOutputStopOutcome();
}

class DeviceOutputStopped extends DeviceOutputStopOutcome {
  const DeviceOutputStopped();
}

class DeviceOutputAlreadyInactive extends DeviceOutputStopOutcome {
  const DeviceOutputAlreadyInactive();
}

class DeviceOutputTargetUnavailable extends DeviceOutputStopOutcome {
  const DeviceOutputTargetUnavailable();
}

class DeviceOutputSafetyStopFailed extends DeviceOutputStopOutcome {
  const DeviceOutputSafetyStopFailed();
}

sealed class DeviceOutputStopBeginResult {
  const DeviceOutputStopBeginResult();
}

class DeviceOutputStopStarted extends DeviceOutputStopBeginResult {
  const DeviceOutputStopStarted(this.operation, this.ticket);
  final DeviceOutputStopOperation operation;
  final DeviceOutputStopTicket ticket;
}

class DeviceOutputStopAlreadyPending extends DeviceOutputStopBeginResult {
  const DeviceOutputStopAlreadyPending(this.operation);
  final DeviceOutputStopOperation operation;
}

class DeviceOutputStopImmediatelyFinished extends DeviceOutputStopBeginResult {
  const DeviceOutputStopImmediatelyFinished(this.outcome);
  final DeviceOutputStopOutcome outcome;
}

class DeviceOutputStopRequest {
  const DeviceOutputStopRequest({
    required this.reason,
    required this.ticket,
    required this.reportCompletion,
  });

  final DeviceOutputStopReason reason;
  final DeviceOutputStopTicket ticket;

  // 由 Registry 绑定，不捕获任何 Manager 实例状态。
  final void Function(DeviceOutputStopExecutionResult result) reportCompletion;
}

abstract interface class DeviceOutputStopRegistry {
  DeviceOutputStopBeginResult beginStop({
    required String logicalDeviceId,
    required int connectionSessionId,
    required DeviceOutputStopReason reason,
  });

  // 同一 operation 的多个 awaiter 获得同一个且只完成一次的最终 outcome。
  Future<DeviceOutputStopOutcome> awaitOutcome(
    DeviceOutputStopOperation operation,
  );

  void completeStop({
    required DeviceOutputStopTicket ticket,
    required DeviceOutputStopExecutionResult result,
  });

  // 仅由 Registry 自己的 exact-session 物理终止路径调用。
  // 在丢弃该 session 的输出/停止记录前，完成所有仍 pending 的 operation。
  void finalizeTerminatedSession({
    required String logicalDeviceId,
    required int connectionSessionId,
  });
}
```

`DeviceOutputStopReason` 记录 **发起该 stop operation 的原因**，不是对所有等待该 operation 的调用方施加相同的后续状态。
- `submitIdle()` 必须以 `idleRequested` 调用 `beginStop`：在 `Stopped` / `AlreadyInactive` 时，它保留当前 grant 与 owner，仅清空当前输出，后续帧仍可在同一 grant 下按 3.6.5 的队列规则提交。
- `releaseOutput()` 以 `released` 发起或加入同一 pending operation，但无论该 operation 最初是否由 idle 发起，release 都必须在 outcome 收敛后释放 grant。owner 交接、断连等后到路径同理各自执行其撤销/终止语义；它们不得通过重写已存在 operation 的 reason 影响最初调用者的结果。

所有停止路径都使用同一协议：Manager 在首次异步等待前对 exact session 调用 `beginStop`。`Started(operation, ticket)` 时，Manager 将由 Registry 绑定的 completion reporter 连同 ticket 交给 Adapter，随后 `awaitOutcome(operation)`；
- Adapter 无论 Manager 是否已销毁，都必须在底层停止成功、target 消失、失败或超时后报告一次执行结果。  
  - `AlreadyPending(operation)` 不得再次派发 Adapter.stop，调用方同样必须 `awaitOutcome(operation)`。
  - `ImmediatelyFinished(outcome)` 则直接复用 Registry 已知 outcome。
- Registry 只接受匹配 ticket 的首次 `completeStop`，将技术结果归约为统一 outcome：`ExecutionStopped → Stopped`，`ExecutionTargetUnavailable → TargetUnavailable`，`ExecutionFailed / TimedOut → SafetyStopFailed`。
- 同一 operation 的任意多个 awaiter 都取得同一个、且只完成一次的 outcome；重复、迟到、旧 session 或伪造 ticket 的完成通知一律忽略。

输出 target 的失效与物理会话终止分别是 StopRegistry 的收敛边界，不能依赖已销毁 Adapter 的 completion。Registry 在移除某个 exact session 的输出 target **之前**，必须同步将该 key 的 pending operation 收敛为 `TargetUnavailable`，但保留 `outputInvalidated` 闸门；只有物理会话确认终止时，才调用 `finalizeTerminatedSession(key)` 清理该会话的活动记录和闸门，且该调用必须先于向 Device 发布终止事实或移除连接记录。
- 它对该 key 的每个 pending operation 竞争写入 `TargetUnavailable`，取消其超时；与 `completeStop(ticket, ...)` 在同一 Registry 串行边界线性化，首个终态获胜。也就是说，Adapter 的 `Stopped` / `SafetyStopFailed` 已先被接受时保留该结果；否则物理终止使所有 awaiter 立即以 `TargetUnavailable` 完成。
- 终止后的迟到 ticket completion 只记录诊断，不得改写 outcome、影响更大 session 或重新创建 Adapter。

`finalizeTerminatedSession` 完成 pending operation 后，Registry 可以释放该物理会话的活动记录和 `outputInvalidated` 标记，但不得立即丢弃 operation 的最终 outcome：
- 须以私有、有限的 outcome tombstone 按 operation/ticket 保留至 `stopOutcomeRetention` 到期，使已经取得 operation、但稍后才调用 `awaitOutcome()` 的调用方仍得到同一已完成结果。
- 到期后该 operation 不再是合法的等待输入，内部调用视为不变式违反并记录诊断，绝不能重新挂起或重新派发 stop 。
- tombstone 只保存类型化 outcome 和过期时间，不保存 Adapter、Manager 或 BLE target 引用。

因此 `submitIdle`、owner 交接、`releaseOutput`、`terminateExactSession`、target invalidated 清理与自动停止不再各自解释 Adapter 的二值结果：它们在继续自己的流程前都必须取得同一 operation 的最终 outcome。`Stopped` / `AlreadyInactive` 按各自流程继续，`TargetUnavailable` 投影为 `unavailable`，`SafetyStopFailed` 保持 `revoked(safetyStopFailed)` 并锁住该 session。`submitIdle()` 将前两者映射为 `accepted`，将后两者分别映射为 `targetUnavailable`、`safetyStopFailed`；`releaseOutput()` 必须等待 outcome 已收敛后才正常完成。主动断连收到 `SafetyStopFailed` 仍继续请求 Registry 断开，不能因停止失败保留可提交输出。对于 owner 切换，`SafetyStopFailed` 则返回既有的 `DeviceOutputRejected(safetyStopFailed)`，不产生新 grant，避免未确认停止的旧输出与新输出并存。

<br>
<br>

### 5.3 输出仲裁规则 `DeviceOutputArbitrationPolicy`

owner 仲裁是指：同一 exact target 已有输出 owner 时，新的 `DeviceOutputOwner` 请求能否获得输出权；若能，是否必须先撤销现有 owner。它是纯业务规则，不应混在 `DeviceControlManager` 的槽位、grant、停止输出或 BLE 生命周期代码中。

该组件直接针对 2.5 的 owner/grant 模型作决策，并承载 Story 独占、preset 与 resonance 互斥切换等业务规则。

```dart
class DeviceOutputArbitrationPolicy {
  const DeviceOutputArbitrationPolicy();
  DeviceOutputArbitrationDecision decide(
    DeviceOutputArbitrationInput input,
  );
}

class DeviceOutputArbitrationInput {
  const DeviceOutputArbitrationInput({
    required this.controlState,
    required this.cleanupPending,
    required this.requestedOwner,
  });

  final DeviceOutputControlState controlState; // 2.6 的合法状态快照。
  final bool cleanupPending; // 旧输出的排空、停止或已获准的交接仍在进行。
  final DeviceOutputOwner requestedOwner;
}

sealed class DeviceOutputArbitrationDecision {
  const DeviceOutputArbitrationDecision();
}

class GrantOutput extends DeviceOutputArbitrationDecision {
  const GrantOutput({required this.revokeActiveOwner});
  final bool revokeActiveOwner;
}

class RejectOutput extends DeviceOutputArbitrationDecision {
  const RejectOutput(this.reason);
  final DeviceOutputRejectionReason reason;
}
```
<br>

**当前规则**

Manager 先核对 exact session：旧会话或已断开返回 `targetUnavailable`；对当前会话读取 5.1 的 Registry 记录，已锁定优先返回 `safetyStopFailed`；停止待确认时由 Manager 保持仍有效申请的可取消等待，待收敛后以最新状态重新执行 Policy；未 ready 或无输出资格返回 `targetUnavailable`；具备输出资格但尚未建槽返回 `outputDomainUnavailable`。有槽位时用同一时刻的状态快照和清理标记执行下表，从上往下取首个匹配项。

| 当前状态 / 条件 | 请求 owner | 决策 |
| --- | --- | --- |
| `revoked(safetyStopFailed)` | 任意 | 拒绝 `safetyStopFailed`，按 5.1 等待新 session。 |
| `unavailable` | 任意 | 拒绝 `targetUnavailable`。 |
| `transitioning`，或仍有撤销清理 / 授权交接在途（`cleanupPending`） | 任意 | Manager 保持当前有效申请可取消等待，不启动第二次交接；清理收敛后以最新状态重新执行 Policy。该中间状态不直接向 Feature 返回 `policyRejected`。 |
| `idle`，或 `revoked(replaced / outputWriteFailed)` 且清理已成功完成 | 任意 | `GrantOutput(revokeActiveOwner: false)`，重新签发 grant。 |
| `revoked(connectionLost / sessionReplaced / targetUnavailable)` | 任意 | 拒绝 `targetUnavailable`。等生命周期重新建立可授权槽位后，再按其新状态判定。 |
| `granted`，当前为 `preset` 或 `resonance` | 任意 | `GrantOutput(revokeActiveOwner: true)`，含同来源重新申请。 |
| `granted`，当前为 `story` | `preset` 或 `resonance` | 拒绝 `policyRejected`，保留原授权。 |
| `granted`，当前为 `story` | `story` | `GrantOutput(revokeActiveOwner: true)`，撤销旧 grant 后签发新 grant。 |

Manager 在首次异步等待前同步登记已获准的交接，并在整个排空、停止和签发期间保持交接标记。即使订阅者暂时看到 `revoked`，后到的申请也不能插队。Policy 的拒绝只返回给申请者，既有操作和状态继续按原顺序推进。单独的同 grant 显式 idle 属于写入队列；申请交接若获准，按 5.1 排空该队列。

当交接期间存在多个有效等待申请时，Manager 按 2.6 的选择规则在调用本 Policy 前先选定唯一 request：同一 owner 仅保留最新 request，`story` 高于 `preset` 与 `resonance`，`preset` 和 `resonance` 同优先级时以后到 request 优先。Policy 保持纯函数，不承担队列、取消或排序职责。

验收覆盖同一 target 上 `story → story` 连续获批两次：让旧持有者只观察第二次的最终 `granted` 快照，断言 `state.isActive(oldGrant)` 为假、`state.isActive(newGrant)` 为真。旧生产者须停止，旧 grant 的提交、idle 或迟到释放均不能干扰新 grant。若仲裁拒绝申请，原有 grant 标识与提交资格保持有效。

Policy 是纯函数，只使用 Manager 传入的状态快照、清理标记及请求 owner。验收覆盖五种状态，以及普通写失败清理中、清理完成和安全停止失败三种撤销情形；并发两次申请只能有一个交接在途。Policy 返回 `GrantOutput` 后，Manager 按 5.1 完成交接并签发 grant；返回 `RejectOutput` 时，Manager 不修改当前 owner。

<br>
<br>

## 6 设备事实解析

本节负责把 BLE 已确认连接、Profile 与遥测原始数据转换为 Device 的可信业务事实。它不创建连接、不做输出授权、不写 binding/历史，也不让 Feature 读取 Profile、GATT 或任意 `Map<String, dynamic>`。

```mermaid
flowchart LR
    P["BLE 确认 Profile"] --> C["DeviceProfileFactCatalog"]
    C --> F["DeviceProfileFacts<br/>产品 / 能力 / telemetrySupport"]
    F --> RC["RuntimeConnectionConfirmed"]
    RC --> R["DeviceConnectionRuntimeCatalog<br/>exact session + 冻结 DeviceProfileFacts"]

    U["BLE 原始遥测增量"] --> M["DeviceTelemetryFactMapper<br/>DeviceTelemetryPatch"]
    R -. "entry.profileFacts" .-> M
    M --> T["DeviceTelemetryStore<br/>按 exact session 增量合并 Facts"]

    R --> S["DeviceStatusResolver"]
    T --> S
    S --> SS["DeviceStatusSnapshot"]

    B["已确认 binding"] --> X["DeviceContextResolver"]
    R -->|"冻结 Profile 事实、同产品已准入 ID 集合"| X
    X -->|"已解析产品"| CS["ConfigurationScopeForProduct"]
    X --> DC["DeviceContext"]
    CS -->|"配置 Scope"| DC
```

解析层仍只有下列五个有状态/解析组件；`ConfigurationScopeForProduct` 是第 3.2.2 定义的无状态纯映射，不引入额外 Store、Repository 或 Resolver。Provider 只负责组装输入并投影结果，`deviceDetailProvider` 只聚合，不再各自解释 Profile、binding 或遥测。

<br>

### 6.1 Profile 事实目录 `DeviceProfileFactCatalog`

`DeviceProfileFactCatalog` 是无状态、版本化的静态目录。它输出如下内部值对象；该对象不向 Feature 暴露：

```dart
class DeviceProfileFacts {
  const DeviceProfileFacts({
    required this.profileId,
    required this.product,
    required this.capability,
    required this.telemetrySupport,
  });

  final String profileId;
  final OmaoProductId product;
  final DeviceCapability capability; // 内含 capability version。
  final DeviceTelemetrySupport telemetrySupport;
}

class DeviceTelemetrySupport {
  const DeviceTelemetrySupport({
    required this.batteryLevel,
    required this.remainingTime,
  });

  final bool batteryLevel;
  final bool remainingTime;

  // 用于 exact-session 冻结事实校验；不得按对象身份比较。
  bool sameValueAs(DeviceTelemetrySupport other) =>
      batteryLevel == other.batteryLevel &&
      remainingTime == other.remainingTime;
}
```

`DeviceTelemetrySupport` 是 Profile 映射产生的内部不可变能力事实。Coordinator 在准入时将完整的 `DeviceProfileFacts` 带入 `RuntimeConnectionConfirmed`，Reducer 在该 exact session 的内部条目中冻结这份事实，供后续读取 `entry.profileFacts.telemetrySupport`；重连成功的新 session 必须重新由当次确认的 Profile 产生新的支持事实。其同值判定必须使用 `sameValueAs` 的全部固定字段，而不能比较对象身份。它不能仅由 `product` 推导：同一产品的不同 Profile、固件或配置可支持不同字段；也不能由 `DeviceStatusResolver` 在读取时重新解析静态 DeviceProfileFactCatalog，否则目录更新会篡改已建立 session 的状态解释。

Catalog 不使用含义模糊的 nullable version，而提供两个入口：

- `resolveConfirmed(profileId)`：当前已确认连接总是按该 Profile 的**当前**能力版本解析；当前可连接登记项为 ONE 与 MIO 的正式 Profile，均为 v1。`omao.mio.single-motor.v5.3` 在此入口固定返回 `null`。
- `resolveBinding(profileId, capabilityVersion)`：离线 binding 必须携带非空版本，且与目录项完全一致才返回事实；缺失版本或版本不匹配均不能按“当前版本”猜测。

当前目录如下：

| Profile ID | 产品 | capability | batteryLevel | remainingTime |
| --- | --- | --- | --- | --- |
| `omao.dual-motor.legacy-v1` | `omaoOne` | v1：`swing`、`vibration` | 支持 | 支持，单位分钟，`0..60` |
| `omao.single-motor.v1` | `omaoMio` | v1：`vibration` | 支持 | 支持，单位分钟，`0..60` |
| `omao.mio.single-motor.v5.3`（仅 `resolveBinding` 兼容旧 binding；`resolveConfirmed` 固定返回 `null`） | `omaoMio` | v1：`vibration` | 支持 | 支持，单位分钟，`0..60` |

未知 Profile、版本不支持或目录项不完整时返回 `null`，不得根据蓝牙名称、序列号格式或历史产品猜测。Catalog 只映射 Profile→产品/能力/遥测事实；配置 Scope 一律由 `ConfigurationScopeForProduct.resolve(product)` 推导。这一入口取代产品解析器、能力目录与配置 Scope 分支的重复映射。

<br>
<br>

### 6.2 遥测事实映射器 `DeviceTelemetryFactMapper`

`DeviceTelemetryFactMapper` 将 BLE Registry/连接 Manager 提供的原始设备信息转换为仅限 Device 内部的强类型 `DeviceTelemetryPatch`。它按已确认 `DeviceProfileFacts` 解释字段，不直接产出对外 `DeviceStatusSnapshot`，也不判断设备是否处于 ready。

```dart
class DeviceTelemetryFailure {
  const DeviceTelemetryFailure(this.kind, {this.diagnostic});
  final DeviceStatusReadFailureReason kind;
  final String? diagnostic; // 仅内部已脱敏诊断；不得投影给 Feature 或包含 payload。
}

sealed class DeviceTelemetryObservation<T extends Object> {
  const DeviceTelemetryObservation();
}

final class DeviceTelemetryAvailable<T extends Object>
    extends DeviceTelemetryObservation<T> {
  const DeviceTelemetryAvailable(this.value);
  final T value;
}

final class DeviceTelemetryReadFailed<T extends Object>
    extends DeviceTelemetryObservation<T> {
  const DeviceTelemetryReadFailed(this.failure);
  final DeviceTelemetryFailure failure;
}

class DeviceTelemetryPatch {
  const DeviceTelemetryPatch({
    required this.sourceRevision,
    this.batteryLevel,
    this.remainingTimeMinutes,
  });

  final int sourceRevision; // 本次源操作的序号。

  // null 严格表示“本次更新未涉及此字段”，而非 notObserved 或清除。
  final DeviceTelemetryObservation<int>? batteryLevel;
  final DeviceTelemetryObservation<int>? remainingTimeMinutes;
}

class DeviceTelemetryFacts {
  const DeviceTelemetryFacts({
    this.batteryLevel,
    this.remainingTimeMinutes,
  });

  // null 严格表示本 exact session 尚未观察到该字段。
  final DeviceTelemetryObservation<int>? batteryLevel;
  final DeviceTelemetryObservation<int>? remainingTimeMinutes;
}
```

内部遥测观测值同样不使用“枚举 + nullable `value` / `failure`”的可任意组合模型：只有 `DeviceTelemetryAvailable` 持有非空值，只有 `DeviceTelemetryReadFailed` 持有失败详情。`notObserved` 与 `unsupported` 不属于 Store 的值模型，绝不能由 Mapper 写入；前者由“支持但 Facts 无该字段观测”推导，后者只由冻结的 `telemetrySupport` 推导。`DeviceTelemetryPatch` 的 nullable 字段仅是增量协议的“本次未更新”，`DeviceTelemetryFacts` 的 nullable 字段仅是“本 session 尚未观测”，都不是可随意组合的状态位。Mapper 与 `DeviceStatusResolver` 必须对 sealed 观测分支穷尽匹配，不能凭 nullable 值猜测可用或失败状态。

<br>

**原始 Map 输入合同（迁移期唯一入口）**

每个 exact session 的 BLE 遥测生产端共用一个从 1 开始、严格递增的 `sourceRevision` 计数器。主动读取在发起异步操作前同步取号；推送通知在 BLE 首次收到通知、交给异步解析前同步取号。回调捕获该 session 键和序号。一次读取的成功、失败或超时只产生一个终态增量；重试另取新号。计数器随 BLE session 存续，Device 重新订阅时继续使用原序号。

Registry 仅通过 4.1.5 已激活 lease 的 `openSubscription(onDelta:)` 回调向 Coordinator 交付每次源操作的不可变 `BleScopedTelemetryDelta`；其 `scope`、exact session 键、`sourceRevision` 和本次变化的 `deviceInfoDelta` 均不可改写，`watchConnections()` 不承载遥测。replay、订阅重建和移交时保留原序号；不同源操作的字段分别交付，不能为累计 Map 整体赋予新序号。Mapper 将序号原样写入 `DeviceTelemetryPatch`，使用该 session 冻结的 `DeviceProfileFacts` 解释字段。key 缺失只表示本次未更新该字段，绝不覆盖或清除 Store 中的历史观测。正式 key 与规则如下；未知 key（例如 `deviceName`、`currentGear`）由本组件忽略，不能经由 Map 透传给 Feature。

| key | 允许值 / 单位 | 缺失时 | 无效时 |
| --- | --- | --- | --- |
| `batteryLevel` | `int`，百分比 `0..100` | Patch 不含该字段，不改变既有观测 | 非 `int` 写入 `readFailed(malformedValue)`；小于 0 或大于 100 写入 `readFailed(outOfRange)`。 |
| `remainingTime` | `int`，分钟 `0..60` | Patch 不含该字段，不改变既有观测 | 非 `int` 写入 `readFailed(malformedValue)`；小于 0 或大于 60 写入 `readFailed(outOfRange)`。 |
| `remainingTimeFailure` | 非空 `String`，Core 的已脱敏读取失败说明 | 忽略 | 若 `remainingTime` 同时存在，失败 key 优先，输出 `readFailed(transportReadFailed)`。非字符串/空字符串不构成失败。 |

Profile 不支持某字段时，Mapper 无条件忽略该 key，不写入 Patch；`unsupported` 只由 Resolver 的 `telemetrySupport` 判断，不能进入 RuntimeCatalog。Mapper 不接受 `num`、字符串数字或自动 `clamp`，无效值不得伪造成 `0` 或其他默认值。`DeviceTelemetryFailure.kind` 无损映射为 `DeviceStatusReadFailed.reason`：`transportReadFailed`、`malformedValue`、`outOfRange` 保持同名；内部 `diagnostic`、原始 `deviceInfo` Map、GATT 读取异常和平台字段名只停留在 Mapper 的输入边界，不能进入 RuntimeCatalog、binding 或 Feature Provider。

<br>
<br>

### 6.3 遥测事实中心 `DeviceTelemetryStore`

`DeviceTelemetryStore` 是解析层唯一保存**可变遥测值**的组件，按 `logicalDeviceId + connectionSessionId` 保存字段增量合并后的 `DeviceTelemetryFacts`。它与 4.2 的 `DeviceConnectionRuntimeCatalog` 分离，避免电量/剩余时间刷新导致整个连接目录重建；字段支持集合不保存在 Store，而保存在 Catalog 的同一 exact-session 内部记录中。

```dart
typedef DeviceTelemetrySessionKey =
    ({String logicalDeviceId, int connectionSessionId});

// 从 device_runtime_composition_internal.dart 导入的不透明类型。
// 本 Store library 只能接收和以 identical 比较，不能构造或签发它。

// 仅 Store library 内部使用；Facts 与各字段序号不可拆开保存或分别通知。
final class _DeviceTelemetrySessionRecord {
  const _DeviceTelemetrySessionRecord({
    required this.facts,
    required this.batteryLevelRevision,
    required this.remainingTimeMinutesRevision,
  });

  final DeviceTelemetryFacts facts;
  final int batteryLevelRevision;
  final int remainingTimeMinutesRevision;
}

final class _DeviceTelemetryStoreState {
  _DeviceTelemetryStoreState(
    Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord> records,
  ) : recordsBySession = Map.unmodifiable(records);

  // 每次替换时复制并以不可变 Map 保存；key 缺失表示该 session 无 Facts/序号。
  final Map<DeviceTelemetrySessionKey, _DeviceTelemetrySessionRecord>
      recordsBySession;
}

// Store 的唯一可变引用；Feature 和其他 Device 组件不能读取 _state 或 record。
_DeviceTelemetryStoreState _state =
    _DeviceTelemetryStoreState({});
DeviceRuntimeScopeToken? _boundScope;

DeviceTelemetryFacts? factsOf(DeviceTelemetrySessionKey key);
void bindRuntimeScope(DeviceRuntimeScopeToken scope);
void clearRuntimeScope(DeviceRuntimeScopeToken scope);
void applyPatch({
  required DeviceRuntimeScopeToken scope,
  required DeviceTelemetrySessionKey key,
  required DeviceTelemetryPatch patch,
});
void removeExactSession({
  required DeviceRuntimeScopeToken scope,
  required DeviceTelemetrySessionKey key,
});
void removeOlderSessions({
  required DeviceRuntimeScopeToken scope,
  required String logicalDeviceId,
  required int beforeConnectionSessionId,
});
```

`factsOf(key)` 只返回 `_state.recordsBySession[key]?.facts`；revision 永不通过 Store API、Provider 或 `DeviceStatusSnapshot` 暴露。首个有效 patch 建立 record 时两个 revision 均为 `0`，再在同一次替换中写入本 patch 实际涉及且通过比较的字段。新增遥测字段必须同时扩展 `DeviceTelemetryFacts`、`DeviceTelemetryPatch`、`_DeviceTelemetrySessionRecord` 与其 revision 字段，不能另设平行可变 Map。

**运行时 scope token 的签发边界。** `DeviceRuntimeScopeToken` 不是 `const` 值；它由 composition 专用的 Dart library 声明，并只在同一 library 的 composition `part` 中私有签发：

```dart
// device_runtime_composition_internal.dart
library device_runtime_composition_internal;

part 'device_runtime_scope.part.dart';
part 'device_runtime_composition.part.dart';

// 仅此 library 及其 part 可见；每次调用均分配一个全新对象。
DeviceRuntimeScopeToken _issueRuntimeScopeToken() =>
    DeviceRuntimeScopeToken._();

// device_runtime_scope.part.dart
part of 'device_runtime_composition_internal.dart';

final class DeviceRuntimeScopeToken {
  DeviceRuntimeScopeToken._() : _identityNonce = Object();

  // 不参与业务比较；保证构造不是 const/规范化值。
  final Object _identityNonce;
}
```

composition 根在同一 library 的 `part` 中调用 `_issueRuntimeScopeToken()`，每个账号运行时作用域恰好调用一次；它不得提供公开 factory、公开顶层签发函数，也不得从任何 Feature barrel 导出 token。Coordinator、TelemetryStore、Registry 和其异步回调可以位于普通的独立 Dart library：composition 通过构造参数或内部方法将 token 交给它们，它们只能传递并用 `identical(capturedScope, currentScope)` 比较，因私有构造器不可见而不能自行创建。以未导出的公开 API 作为边界并不充分，因为调用方仍可直接 import；这里以同一 `library` + `part` 作为唯一可执行的签发边界。

**账号与运行时作用域生命周期。** Device composition 为当前账号和当前 Coordinator/Registry 组合按上述规则签发一个不透明且对象身份唯一的 `DeviceRuntimeScopeToken`。Store 的 `_state` 只属于当前绑定 token；`bindRuntimeScope(newScope)` 仅可在 Store 为空时绑定，`clearRuntimeScope(scope)` 仅在对象身份匹配时同步解绑并以空 `_DeviceTelemetryStoreState` 替换旧 state。`applyPatch`、`removeExactSession` 与 `removeOlderSessions` 都必须先按对象身份验证 token，再读取 Catalog 或修改 state；不匹配时无条件 no-op，不通知，也不得删除新 scope 的同 ID/session Facts。首次校验先于任何 Map 查找或 revision 比较；Coordinator 的异步 Mapper/排队 continuation 则在实际写入前再次校验捕获的 token。

账号登出/切换、Coordinator 销毁或未完整移交的 Registry 替换必须在同一 Device composition 串行边界按以下顺序执行：先以**仍有效的旧 token**关闭每个旧 telemetry subscription、对已有 lease 调用 `revokeTelemetryDelivery(oldScope, lease)`，并调用一次 `terminateTelemetryDeliveryScope(oldScope)`；随后取消旧 Coordinator 的连接订阅和 timer，并对仍存活的旧 exact physical session 发起 `requestDisconnect`（请求可异步完成，不等待实际断开）；然后才使旧 token 失效，清空 TelemetryStore 与 RuntimeCatalog 的旧投影，最后绑定新 token/新实例，并以 `bindRuntimeScope(newScope)` 切换 Registry 的唯一 current scope。`terminateTelemetryDeliveryScope` 覆盖已有 lease、尚在准入前且尚无 lease 的 journal，以及调用后才由旧 attempt 迟到建立的 physical session；其 tombstone 按 4.1.5 的 pending-attempt deadline 有界回收，不能永久持有旧 token。它先于 token 失效，保证未确认 journal 不会只能等待物理断开而积压；旧 Registry delta、journal replay、Mapper continuation、Catalog 终止回调及延迟清理均携带旧 token/lease，因此只能 no-op，不能污染或清除新账号的 Facts/revision。Store 的 scope 清空不等待 BLE 或 Adapter 回调。

若 Registry 重建需要保留仍存活的物理 exact session，则这不是“替换旧运行时”：必须显式移交相同的 scope token、每个 session 的 telemetry `sourceRevision` 计数器、全部**未确认**的 delivery journal、连接记录及当前 delivery lease。移交时旧 Coordinator 先取消 subscription；Registry 在同一 session 串行边界以 `transferTelemetryDelivery(scope, from: oldLease)` 使旧 lease 立即失效并签发新 lease，新 Coordinator 只能使用新 lease 重新订阅，未确认 revision 必须重放。旧 Coordinator 即使保留旧 token 也不能用失效 lease 打开订阅、确认 revision 或再次激活。无法完成这份完整移交时，必须终止旧 session 并按前述 scope 清空流程处理，禁止新 Registry 从 revision 1 继续向旧 Facts 写入。

- Coordinator 从当前 lease 的 `openSubscription(onDelta:)` 收到 `BleScopedTelemetryDelta` 时，绝不从连接快照或累计 `deviceInfo` Map 推导/生成 revision；它必须先验证 event scope、当前 scope 和 lease 身份都一致，再原样保留 delta 的 exact session key、`sourceRevision` 与 `deviceInfoDelta`，以该 session 已确认且冻结的 `DeviceProfileFacts` 调用 Mapper，得到 `DeviceTelemetryPatch` 后再以相同 scope/key 提交给 Store。Store 同步处理后才以同一 scope/lease `acknowledge(sourceRevision)`。准入前首先到达的 delta 允许被 Store 丢弃；它们及订阅中断期间的 delta 的可靠补送责任属于 Registry 的未确认 delivery journal 与 `activateTelemetryDelivery`/`openSubscription`，Coordinator/Store 不得为此缓存 patch 或自造 revision。Catalog 替换/移除旧 session 后 Coordinator 必须 revoke 其 lease；遥测订阅异常只记录诊断，scope/lease 仍有效时重开同一 lease 的 subscription，失效时 no-op，不能伪造连接状态、终止或新的 telemetry revision。
- Device 组合根给 Store 注入同账号 RuntimeCatalog 的实时只读查询。每次 `applyPatch` 执行到写入点，Store 重新读取当前 Catalog 状态的 `entryOf(key.logicalDeviceId)`，仅在条目存在且 `entry.snapshot.connectionSessionId == key.connectionSessionId` 时按下述字段规则合并。Catalog 状态赋值与 Store 写入都在同一 Dart isolate 执行。从读取当前条目、比较 key 到写回 Store 状态，全段同步执行，中间没有 await 或可重入的外部回调；通知发生在各自的状态赋值之后。异步 Mapper 或排队回调必须保留源 key，实际执行时再校验。未命中或空 patch 直接丢弃，不创建 Facts、不推进字段序号、不通知、不缓存待激活的 patch。
- Store 的 `_DeviceTelemetrySessionRecord` 为每个 exact session 保存 Facts 及每个字段最后接受的序号，初值均为 0。仅当字段出现在 patch 中且 `patch.sourceRevision > record.<field>Revision` 时，才在同一个新 record 中同时写入该字段观测与序号；新观测值即使与旧值相同，也要推进序号。每个字段的成功与失败共用一个序号，包括映射到 `remainingTimeMinutesRevision` 的 `remainingTime` 和 `remainingTimeFailure`。一次 `applyPatch` 只构造一个新的 record 和一个新的 `_DeviceTelemetryStoreState` 后再同步替换 `_state`；若全部字段过期、重复或缺失，则保留原 `_state` 并跳过通知。不得先写 Facts、后写 revision，或以两个独立 state/Provider 通知观察者。
- Store 的写入资格直接取自 4.1.3 已提交的 Catalog 条目，无需单独激活 Store。替换后 Coordinator 在同一提交路径清理旧 Facts；即使清理尚未执行，旧 key 的写入已经关闭，状态读取也只取新 key。断开时，Coordinator 将移除该 session 的状态赋给 Catalog 即关闭写入，再同步调用 `removeExactSession(key)`。重复或迟到删除按完整 key 幂等。
- `removeExactSession` 与 `removeOlderSessions` 都从 `recordsBySession` 删除整个 `_DeviceTelemetrySessionRecord`，因此 Facts 与全部字段 revision 必定一起清理；两者均幂等。`removeOlderSessions` 只删除同一 `logicalDeviceId` 下 `connectionSessionId < beforeConnectionSessionId` 的 record，用于恢复成功的新 session 直接替换旧 Catalog 条目、因而未必会先收到旧 session `RuntimeConnectionDisconnected` 的场景；新 session 不继承旧值，旧 session 后续迟到的断开按 exact key 删除为空即可。该方法不删除相等或更大的 session，不能由 Mapper、Resolver、Feature 或普通状态更新调用。
- Store 可在首个非空 patch 时才创建该 session 的 Facts；即使已有 Facts，某个字段仍可能尚无观测。若未来底层需要表达“明确清除已观测字段”，必须新增显式 patch 操作，不能用 Map 缺 key 代表清除。
- Store 不保存原始 Map，不计算产品/能力或字段支持，也不向 Feature 暴露独立 Provider；`deviceStatusProvider` 通过 `DeviceStatusResolver` 组合其事实与 RuntimeCatalog 中冻结的支持集合。

验收 A 替换为 B 及 B 断开时，用同一逻辑 ID 和各字段的新序号，在下列时刻分别执行 `applyPatch`：

| 实际写入时刻 | A 的 patch | B 的 patch |
| --- | --- | --- |
| B 的 nextState 已算出，Catalog 仍为 A | 写入 A | Store 丢弃；Registry 保留 B 的 pre-admission journal |
| Catalog 已赋值为 B，A 的 Facts 尚待清理 | 丢弃，即使回调在替换前已启动 | 写入 B，后续清理 A 时保留 |
| B 已确认断开，Catalog 条目已移除 | 丢弃 | 丢弃，即使 B 的 Facts 尚待清理 |

若 B 的准入在赋值前取消，继续按第一行处理，Registry 随 B 的物理 session 终止清除 journal。首次准入前目录为空，此时提交 B 的 patch 仍由 Store 直接丢弃；B 准入提交成功后 Registry 必须重放 journal 中每个原 revision，重放到达的首个有效 patch 可创建 Facts。不得把“Catalog 提交后才出现新的 BLE 读取/通知”作为弥补该窗口的前提。

验收同一 session 的乱序回调：先发起读取 10（电量与剩余时间），再发起读取 11（仅剩余时间）。让 11 先返回失败，随后 10 成功；电量取 10 的值，剩余时间保留 11 的失败。再让读取 13 成功、读取 12 的失败迟到，并重放 11，剩余时间须保持 13 的值。另测电量连续接受两次相同值后，序号介于两者之间的迟到回调不能回滚电量。

<br>
<br>

### 6.4 设备上下文解析器 `DeviceContextResolver`

`deviceContextProvider(id)` 通过 4.5 的内部 `deviceContextRuntimeSourceProvider(id)` 从 RuntimeCatalog 取得该 ID 的冻结 `profileFacts`、exact session 和同产品已准入数量，再将这些事实与查询 ID、4.3 的产品上限配置传给纯函数 `DeviceContextResolver`。其中 `profileFacts` 是 Coordinator 在准入时按 BLE 已确认的 `profileId` 调用 6.1 的 `resolveConfirmed(profileId)` 得到、经 `RuntimeConnectionConfirmed` 冻结到该 session 的完整结果，包含 Profile ID、产品、带版本的能力和遥测支持集合。只有条目缺失时在线事实才为 `null`，Provider 才组装离线分支所需的 binding 和 `DeviceProfileFactCatalog`。

Provider 只观察上述最小投影：同产品其他设备加入或离开时，即使查询条目未变也要重新求值；其他产品、连接展示字段、输出可用性和遥测变化不触发 Context 重算。等待 binding 期间若出现在线条目，丢弃旧求值结果。

按以下顺序返回第一个匹配的结果：

1. **在线且产品冲突。** 取当前条目冻结的产品 `p`。若 `summary.activeLogicalDeviceIdsByProduct[p]` 中不同逻辑 ID 的数量 **大于** `maxActiveConnectionsByProduct[p]`，该产品每个在线 ID 均返回 `DeviceContextUnavailable(conflictingDevices)`，即使有有效 binding。计数包含 Catalog 中的 ready、reconnecting、disconnecting 条目，排除 pending reservation 和离线 binding。同一 ID 替换 session 仍只计一次。该条件与 3.4.1 的 `productConflict` 使用同一产品上限和已提交集合。
2. **在线且未超限。** 以当前条目冻结的 Profile 事实返回 `DeviceContextAvailable`，来源为 `confirmedConnection`，Scope 由 `ConfigurationScopeForProduct.resolve(facts.product)` 派生。
3. **查询 ID 离线。** 仅按该 ID 的 binding 解析。同产品的在线数量不影响此分支。没有 active binding 时返回 `bindingNotFound`；按 3.4.5 投影为 `legacy` 时返回 `identityUnconfirmed`；对 `resolved` 记录，Profile 未识别时返回 `unknownProfile`，已识别但版本不匹配时返回 `unsupportedCapabilityVersion`。匹配成功则返回 `DeviceContextAvailable`，来源为 `bindingCache`。

验收时将产品上限设为 2。两个不同在线 ID 均可取得在线 Context；注入第三个同产品已准入条目后，三个 ID 均投影为 `conflictingDevices`，移除第三个后前两个恢复。另一产品的在线 ID 以及仅有 binding 的离线 ID 在以上变化中保持各自的解析结果。

按默认上限 1 再覆盖两个边界：A 重连并替换为同一逻辑 ID 的新 session 时，集合仍为 `{A}`，返回新 session 的在线 Context。若另一逻辑 ID B 申请同产品连接并被 4.3 拒绝，Catalog 中也仍只有 A，A 的 Context 继续可用，B 的连接操作返回 `productConnectionLimitReached`。

<br>
<br>

### 6.5 设备状态解析器 `DeviceStatusResolver`

`DeviceStatusResolver` 是无状态解析器，负责把 RuntimeCatalog 的连接就绪事实、该 exact session 冻结的 `DeviceTelemetrySupport` 与 `DeviceTelemetryFacts` 投影为 `DeviceStatusSnapshot`。它先判定是否存在当前可评估 session，再给出字段读取结论：

`deviceStatusProvider(id)` 的 Device 内部实现观察当前账号的 RuntimeCatalog。每次求值从同一份不可变状态取出该 ID 的 snapshot。有 ready 条目时，以 `(logicalDeviceId: id, connectionSessionId: snapshot.connectionSessionId)` 为 key，调用该状态的 `telemetrySupportOf(key)`，并观察 TelemetryStore 的 `factsOf(key)`。Provider 将 snapshot、匹配的支持集合和可空的 Facts 同步传给纯 Resolver，Feature 通过此 Provider 只取得 `DeviceStatusSnapshot`。

会话替换时，Provider 切换到新 key。旧订阅的迟到回调若触发求值，必须按当前 Catalog 状态重新组装输入；旧 key 查询返回 `null` 时丢弃该 key 的结果。只有命中当前 ready 会话的支持集合后，Resolver 才能产生字段级的 `unsupported` 或 `notObserved`。

- 不在运行时目录时返回 `DeviceStatusUnavailable(deviceMissing)`；连接非 ready 时返回 `DeviceStatusUnavailable(connectionNotReady)`。这两个分支不读取或推断字段能力。
- ready 后先按当前 exact session 的 `telemetrySupport` 判断字段：不受支持时无条件返回 `DeviceStatusUnsupported`，即使 TelemetryStore 尚无条目；受支持且 Store 无 Facts、或 Facts 中该字段尚无观测时返回 `DeviceStatusNotObserved`；受支持且存在 `DeviceTelemetryAvailable` / `DeviceTelemetryReadFailed` 观测时，分别映射为 `DeviceStatusAvailable` / `DeviceStatusReadFailed`。因此 Store 不可能保存与冻结支持事实相反的 `unsupported` 分支。它只表示尚未观察到首个事实，不发起 BLE 读取，也没有请求级 timeout。数值 `0` 仍是 `DeviceStatusAvailable(0)`。
- 它不触发 BLE 读取、不缓存遥测、不判断能力/输出授权；新增状态字段必须先扩展 `DeviceTelemetryFacts` 与 `DeviceStatusSnapshot` 的固定强类型字段，不能让 Feature 读取任意 key。

当前 `resolveDeviceStatus` 可迁移为该 Resolver 的实现；`deviceStatusProvider` 只从运行时事实与 TelemetryStore 组装输入。`DeviceRuntimeReducer` 仍只处理连接目录事实，不承担遥测解析。

验收覆盖同一逻辑 ID 的 session A 被 B 直接替换：在替换后的 Catalog 状态上查 A 的 key 返回 `null`，查 B 的 key 返回 B 冻结的支持集合；B 确认断开后查 B 也返回 `null`。使用同产品但字段支持不同的 Profile 事实，触发 A 的迟到遥测回调，验证在线 Context 与 Status 仍采用 B 的冻结值。B 支持但尚无观测的字段返回 `notObserved`，不支持字段返回 `unsupported`。准入前、替换后及断开后的旧 patch 均不能创建 Facts；B 准入后的首个有效 patch 可写入，迟到删除 A 的 key 不影响 B。

**本次接入与迁移范围**

本次与解析层一并迁移，不能先新增未使用组件：

- `DeviceConnectionCoordinator` 在确认连接、状态/遥测更新和确认断开时，同时驱动 `DeviceConnectionRuntimeCatalog` 与 `DeviceTelemetryStore`；确认连接以更大 session 替换旧条目时还必须清理该逻辑设备的旧 session 遥测。Profile、产品和能力只经 `DeviceProfileFactCatalog` 解析。
- `deviceContextProvider` 通过内部 `DeviceContextRuntimeSource` 组装在线确认 Profile 事实、同产品已准入数量、binding 与产品上限配置后调用 `DeviceContextResolver`；移除 Provider 对整个 RuntimeCatalog 快照的订阅及内联的 Profile/能力/binding 分支。
- `deviceStatusProvider` 读取 RuntimeCatalog（含仅内部使用的 exact-session 遥测支持事实）与 TelemetryStore 后调用 `DeviceStatusResolver`；不读取原始 Map。
- RuntimeCatalog、TelemetryStore 与 ContextResolver 是唯一连接、遥测和上下文事实源；Feature 不得从 BLE 连接对象或原始 Map 重新解析投影。

**不新增的组件**

- 不新增 `DeviceDetailResolver`：`deviceDetailProvider` 只是聚合 context、runtime、status、target。
- 不新增 `DeviceTargetResolver`：target 是运行时连接与控制槽位的可用性投影，属于第 4、5 节，不是 Profile/遥测事实解析。
- 不新增独立 identity/Profile 解析器：硬件身份确认和 Profile 识别属于 BLE；Device 只消费已确认的 `profileId` 并通过 6.1 映射业务事实。

<br>
<br>

## 7 设备身份与记录

### 7.1 身份绑定缓存 `DeviceBindingRepository`

`DeviceBindingRepository` 是 Device 内部的身份绑定缓存组件。它保存“某个稳定 `logicalDeviceId` 曾被本 App 可信确认为什么设备”的离线事实；不是当前连接目录、控制 target，也不是连接历史/审计记录。

**逻辑设备 ID 规范。** `logicalDeviceId` 不是扫描名称、显示名、数据库主键或任意调用方拼出的字符串；它是 BLE Registry 在 Profile、身份策略和所需身份事实均已确认后，唯一有权签发的版本化不透明 ID。Device、Feature、Repository 只能保存、比较和回传该值，绝不能自行生成、大小写折叠或由历史记录补造。其“稳定”仅指在同一已声明身份策略的可见范围内，同一规范化身份事实得到相同 ID；平台标识策略在 iOS 等平台可能只在该平台/本 App 可见范围内稳定，不能被承诺为跨平台硬件全球 ID。

当前算法版本为 `ldid:v1`，格式固定为以下 ASCII 字符串（`base64url` 无 padding，输入为 UTF-8 字节）：

| 已确认身份策略 | `logicalDeviceId` 格式 | 规范化输入与来源 |
| --- | --- | --- |
| Profile `serialNumber` | `ldid:v1:sn:<profile-id>:<base64url(serial)>` | 仅使用该 Profile 已确认的 `2A25` serial；去首尾 Unicode 空白后必须非空。serial 默认大小写敏感、不得做通用 Unicode case fold；若某 Profile 明确声明 ASCII 不区分大小写，才在该 Profile 的 identity policy 中先转 ASCII upper-case。`profile-id` 必须是 Profile catalog 声明的规范 ASCII token。 |
| Profile `platformDeviceId` + MAC 来源 | `ldid:v1:pid:mac:<MAC>` | 仅使用 BLE adapter 已确认的 48-bit MAC；以大写十六进制和冒号规范化，例如 `AA:BB:CC:DD:EE:FF`。 |
| Profile `platformDeviceId` + system BLE identifier 来源 | `ldid:v1:pid:system:<base64url(platform-id)>` | 仅使用 adapter 已确认的非空平台系统标识；只去首尾 Unicode 空白，其他字节保持原样。 |

分隔符、版本、identity kind 与 Profile namespace 都属于算法的一部分，不能省略；每个成分必须由 `BleLogicalDeviceIdFactory` 在 BLE internal library 中一次性产生。Factory 必须拒绝空值、格式不匹配的 MAC、未声明的 Profile identity policy 和无法编码的输入；Registry 将此类情况作为 `identityUnconfirmed` 终止连接，不能改用候选 ID、名称、RSSI、`deviceSn` 历史字段或随机 UUID 兜底。`platformDeviceId` 本身仍原样作为 adapter 操作/诊断事实保存，不能代替 versioned logical ID。

**版本演进与旧 ID 迁移。** 算法变更必须新增 `ldid:v2` 等新版本，绝不改变既有 `ldid:v1` 的解释。用户库保存 resolved binding 时同时保存 `logicalDeviceId`、`logicalIdVersion`、identity kind、产生该 ID 的 canonical identity proof（serial 或平台标识）与 Profile ID；这些是未来迁移唯一允许使用的输入。数据库迁移按以下规则执行：

- 旧 binding 若保存了足够的、可重新验证的 Profile ID 和 identity proof，才可离线按目标算法重算并在同一事务中 rekey；同时保存 `oldLogicalDeviceId → newLogicalDeviceId` 的内部 alias，仅用于读取/迁移，Feature、Catalog、target 和新写入一律只用新 ID。
- 旧行若只有未版本化 ID、名称、产品、数据库 `deviceId` 或不可信 history，不能猜测其 canonical proof；必须保留为 `legacy` / 不可恢复记录，不能作为离线 capability 回退、自动连接候选或控制目标。下次真实连接取得确认 identity 后，才创建新的 resolved binding。
- 多个旧 binding 重算到同一新 ID 时，不得按“最近”静默合并。若其 Profile/identity proof/能力版本存在任何冲突，整组标为 migration conflict 并停留 legacy；只有所有不可变事实相同才可确定性保留最新确认时间的一条、归档其余 alias。迁移失败或冲突绝不删除旧行。
- 远端 history 只作审计，不能提供 migration proof；历史中的旧 ID 也不能反向改写 binding。任何 alias 仅在当前账号本地库有效，不跨账号、不上传、不用于 BLE session/watermark。

```dart
abstract interface class DeviceBindingRepository {
  Future<DeviceBinding?> getByLogicalDeviceId(String logicalDeviceId);
  Future<List<DeviceBinding>> getActiveBindings();
  Future<void> upsertConfirmed(DeviceBinding binding);
}
```

新确认的持久化记录至少包含 `logicalDeviceId`、`logicalIdVersion`、identity kind、canonical identity proof、已确认的 `profileId`、`capabilityVersion`、身份状态与最近确认时间。Repository 读取历史记录时，按 3.4.5 校验字段并投影公开身份状态。只有 `identityStatus == resolved`、ID/version/proof 三者完整且可按本节重新验证、Profile 能被 `DeviceProfileFactCatalog.resolveBinding()` 解析、且能力版本仍受支持的 binding，才能由 `DeviceContextResolver` 用作离线能力回退。

<br>

**写入与读取边界**

- Coordinator 只在本次 BLE 已确认身份/Profile 且通过 `DeviceConnectionPolicy` 准入后，调用 `upsertConfirmed()`；扫描候选、连接尝试、准入失败或仅有历史名称时不得写 binding。
- binding 写入按 `logicalDeviceId` 幂等 upsert；同一 ID 的重复确认可更新 Profile、能力版本与最近确认时间。binding 以上层产品处理，逻辑设备不参与产品相关逻辑。
- binding 写入失败不撤销已经发布的 RuntimeCatalog session，也不把连接改为失败；仅记录诊断，之后的确认连接可重试。应用在写入前退出时，最多失去下一次离线能力回退，不能否定已确认的在线连接。
- `DeviceContextResolver` 仅在设备不在线时读取 binding；在线时始终以本次已确认 Profile 事实为准。binding 不能生成 `DeviceSignalControlTarget`、不能证明设备在线、不能参与产品并发准入或自动断开其他设备。
- Feature 不直接依赖 Repository；它只通过 `activeDeviceBindingsProvider`、`deviceBindingByLogicalDeviceProvider(logicalDeviceId)` 或 `deviceContextProvider(logicalDeviceId)` 获得受限的只读结果。


<br>
<br>

### 7.2 远端设备审计记录 `DeviceHistoryRecord`

```dart
// 仅限 Device 内部的远端审计 DTO，不作为 Feature 通用详情返回。
class DeviceHistoryRecord {
  const DeviceHistoryRecord({
    required this.id,
    required this.deviceSn,
    required this.connectionCount,
    this.logicalDeviceId,
    this.firstConnectionAt,
    this.lastConnectionAt,
  });

  final int id;
  final String deviceSn;
  final String? logicalDeviceId;
  final DateTime? firstConnectionAt;
  final DateTime? lastConnectionAt;
  final int connectionCount;
}
```

保持为 Device 内部审计 DTO；Feature 仅通过 `AsyncValue<bool>` 的 `hasEverConnectedDeviceProvider` 读取剧情准入结论。

**读取协议与空历史。** `GET /userDevices/me` 只有在业务成功码为 `0` 或 `200`，且 `data` **存在并且是 List** 时才是有效成功响应；`data: []` 是唯一表示“当前账号没有连接历史”的结果。成功码配合 `data: null`、对象、字符串或其他非 List 值均是协议不兼容，Repository 必须抛出不携带原始 body 的 `DeviceHistoryProtocolException`，由 `hasEverConnectedDeviceProvider` 等读取方呈现 error；绝不能把它归约为空列表或 `false`。

List 中每项必须是对象，且至少含可解析的正整数 `id` 与非空 `deviceSn`（可兼容 snake_case）；已出现的 `connectionCount` 必须为非负整数，已出现的时间字段必须能解析为后端约定时间或 ISO-8601。任一项不满足即为整份响应的协议错误，不能用 `whereType` 丢弃坏项后继续作出“从未连接”的业务判断。未知新增字段可忽略。网络、鉴权、业务失败码和协议错误都不是空历史，均由调用方按 error 处理；读取错误不得触发写入或兼容性降级。

**写入、扩展字段与兼容性降级。** 连接历史在 Catalog 已确认后 best-effort 写入，失败不回滚 Runtime；但它是远端审计记录，绝不能以“兼容旧服务端”为由把任意失败重试成另一条写入。每次确认连接先由 Device 生成一个不透明、随机且只属于本次写入的 `connectionEventId`（作为请求 `Idempotency-Key`，同一次请求的任何网络重试或兼容降级必须复用该值）。请求表达的是“一次已确认连接事件”，而不是客户端对聚合记录的覆盖：**客户端不得提交** `connectionCount`、`firstConnectionAt` 或 `lastConnectionAt`，也不得以本地 `DateTime.now()` 作为审计时间。服务端必须以“当前账号 + `connectionEventId`”幂等接收事件，并在成功提交时自行原子归约 `connectionCount`、`firstConnectionAt`、`lastConnectionAt`（时间以服务端提交时间为准）；重复请求返回同一已处理结果，不能再次累加或插入新记录。

所有时间取北京时间。

请求至少含 `deviceSn`、`Idempotency-Key: connectionEventId` 及可选的已确认身份字段；例如：

```json
{
  "deviceSn": "SN-9",
  "logicalDeviceId": "omao.one:SN-9",
  "platformDeviceId": "AA:BB:CC:DD:EE:FF"
}
```

`deviceSn`: OMAO-MIO 取蓝牙协议中序列号 0x2A25 字段；OMAO-ONE 则 Android 取 MAC 地址，IOS 取系统 UUID。


`logicalDeviceId`、`platformDeviceId` 是 additive 的扩展身份字段。客户端默认发送完整请求；HTTP status 是传输状态，业务 `code` 是业务结果，二者都**不能**单独代表“旧服务端不认识字段”。因此 401/403、409、422、429、任意 5xx、网络/超时，以及任意普通业务失败码一律不降级、不改请求体、不自动重试，只记录诊断后结束本次 best-effort 写入。尤其 409 或响应不确定时，服务端可能已经成功落库；再次以旧 body 写入会导致重复审计或静默丢失扩展身份。

只有服务端返回以下**机器可判定且声明未执行写入**的兼容拒绝时，客户端才允许以完全相同的 `connectionEventId` 降级一次：

```json
{
  "code": "unsupported_request_fields",
  "unsupportedFields": ["logicalDeviceId", "platformDeviceId"],
  "requestApplied": false
}
```

- `code` 必须精确为 `unsupported_request_fields`，`requestApplied` 必须为 boolean `false`；缺任一字段一律不降级。
- `unsupportedFields` 必须非空，且每项都属于本次实际发送的 `logicalDeviceId`、`platformDeviceId`；出现其他字段、未知字段或空列表时一律不降级。
- 降级只删除服务端明确列出的扩展字段，保留其余 body 和相同 idempotency key；最多一次。降级响应仍失败时结束本次写入，不能再尝试另一种字段组合。
- 服务端尚未提供以上契约时，客户端必须关闭扩展字段 fallback，而不是用“任何 4xx / 任意非成功 code”猜测兼容性。旧部署因此未写入历史记录是可接受的 best-effort 失败；不能以重复记录或错误降级交换兼容性。

诊断只能记录是否完整请求、是否发生受限降级及服务端类型化错误码，不得记录 idempotency key、完整设备身份或请求 body。

<br>
<br>

## 备注

1. Registry → Coordinator 的终态原因未闭合

Coordinator 从 watchConnections() 发现会话消失时，除主动断开和 reconnecting 耗尽外，基本归为 unknown。见 device_connection_orchestrator.dart。

设计要求的 adapterUnavailable、transportFailed、linkLost 尚没有由 Registry 携带并映射到 RuntimeConnectionDisconnected。

2. watchConnections() 缺少 onError 安全收敛

Coordinator 目前仅 .listen(_onRegistryConnections)，没有 onError。见 device_connection_orchestrator.dart。

设计要求即使 BLE 违反“不发送 stream error”的契约，也要记录诊断并将受影响 runtime 安全收敛，不能静默保留旧 ready 状态。

3. Adapter 的真实异步写失败、周期重发闭环已接通

`DeviceOutputDispatch` 由 Adapter 映射为 Core 的 `BleOutputDispatch` 并经 Router 传给该 exact target 的 Sender。Sender 在每个 200ms tick 写入前检查代际/有效期；最终 transport 返回 `false`、异步抛错或超过写入截止时间时，只要该 dispatch 仍是当前代际，就停止周期刷新并回调 `onWriteFailed`。Manager 再按当前槽位、grant、帧代次及 `endAt` 复核该回调，完成 `onOutputWriteFailed → revoke → stop`。

已覆盖：首包前过期、返回 `false`、异步异常、超时及失败后不再周期重发。`GattCommandQueue` 不中断已经开始的底层 GATT 操作；发生超时后的安全停止仍以 safety priority 排在后续操作之前，并在当前物理写返回后执行，因此不能把已开始的单个写入“撤回”。

4. 远端设备历史仍是旧的客户端聚合写入

当前 `DeviceHistoryRepositoryImpl.fetchMyDevices()` 对成功码但 `data` 非 List 直接返回空列表、并以 `whereType` 静默跳过坏项；`recordConnection()` 每次请求直接提交 `connectionCount: 1` 与客户端 `firstConnectionAt` / `lastConnectionAt`，且未发送 `connectionEventId` 或 `Idempotency-Key`。它还保留了宽泛的扩展字段 fallback。见 `device_history_repository_impl.dart`。

这不符合 7.2：读取侧需将非 List/坏项变为类型化协议错误；写入侧需要后端先支持以账号 + `connectionEventId` 幂等接收事件、服务端原子归约计数/时间和类型化 `unsupported_request_fields` 拒绝；客户端随后移除本地计数/时间字段与通用失败降级，才可安全发送扩展身份字段。

5. Registry 当前仍签发未版本化 logical ID

当前 `BleProfileConfirmedDeviceIdentityResolver` 对 platform 策略直接使用原始平台 ID，对 serial 策略仅拼接 `${profile.id}:$serialNumber`；没有 `ldid:v1` 格式、统一大小写/编码、identity proof 持久化或旧 binding rekey/alias 迁移。见 `ble_connection_registry.dart`。

这不符合 7.1：需将 ID 生成收敛到 versioned `BleLogicalDeviceIdFactory`，扩展 binding schema 保存版本和 canonical proof，并按 7.1 的无猜测迁移规则处理旧数据。

另外两项较小但建议一起处理：

- admission reservation 当前按 product → logicalDeviceId Set 保存，而设计要求 reservation 使用 exact (logicalDeviceId, sessionId) 键；会话替换与清理诊断会不够精确。
