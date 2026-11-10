# Device 设备管理

> `lib/features/device/` 以逻辑设备为中心，向业务提供可信的设备身份、产品归属、能力、连接上下文和设备级控制域。Device 职责不包含 BLE 的扫描/GATT/协议实现，或 Controller、Resonance 的具体业务功能。

<br>
<br>

## 1. 职责边界

| 层级 | 负责内容 | Device 不负责的内容 |
| --- | --- | --- |
| BLE | 扫描、连接生命周期、确认 Profile、硬件身份事实、GATT、帧编码、输出 Router | 不决定产品页、配置归属或业务能力文案 |
| Device | 逻辑设备身份、产品归属、Profile 到业务能力的映射、**产品到 `ConfigurationScope` 的映射**、连接投影、离线能力上下文、当前目标及设备级控制域 | 不重新解析 GATT、不持有可变连接 Manager、不实现波形/共鸣业务 |
| Controller / Resonance 等业务 | 消费 `DeviceContext`，按能力决定能否展示、编辑或发起业务操作 | 不自行根据广播名称、产品历史或 UI 分支猜测能力 |

关键原则：**业务能力只来自已确认的 Profile，或来自已确认 binding 的缓存；产品历史和扫描名称都不是能力事实。**

<br>
<br>

## 2. 核心概念与稳定标识

本节只定义各概念间的关系；每个组件的字段、输入输出与实现边界统一见[第 4 节](#4-组件与服务目录)，避免重复说明。

```text
已确认 BLE Profile
        │
        ▼
业务产品 OmaoProductId
        ├────────► ConfigurationScope（业务配置归属）
        └────────► DeviceCapability（业务支持能力）
                         │
logicalDeviceId + connectionSessionId ─────────► DeviceContext / 控制 target
```

- `OmaoProductId`：稳定产品标识，目前为 ONE、MIO；与可变化的 BLE Profile ID 分离。
- `ConfigurationScope`：产品配置的稳定归属。它的定义和“产品 → scope”映射属于 Device；scope 不是 BLE Profile、物理设备能力或连接会话。
- `logicalDeviceId`：业务选择、binding 和控制域的主身份；平台设备 ID 不可替代它。
- `connectionSessionId`：一次连接代次；输出与控制域必须同时使用逻辑 ID 和该代次，重连不能复用旧 target。

当前业务规则：ONE 与 MIO 可以同时各连接一台；同一产品出现多条活动连接时属于异常快照，Device 不得任选一条进入控制。未来同一产品更换或新增 BLE Profile 时，配置仍归属同一个稳定 scope；配置数据如何持久化与同步不属于 Device。

## 3. 当前结构与数据流

```text
已确认的 BLE 连接事实
        │ logicalDeviceId / Profile / session / output state
        ▼
DeviceConnectionStore ──► DeviceContextProvider ──► 业务调用方
        │                         ▲
        │                         │ 离线时读取已确认 binding（过渡依赖）
        ▼                         │
当前目标选择 / 同产品冲突检测      │
        │
        ▼
DeviceControlDomainLifecycle ──► DeviceSignalControlRegistry
        │
        ▼
每个 logicalDeviceId + sessionId 的独立控制域
```

连接投影、离线 binding 缓存、当前目标选择和控制域生命周期在该数据流中依次协作；各组件的实现细节统一见[第 4 节](#4-组件与服务目录)。Device 只投影和编排业务设备事实，不接管 BLE 的扫描、连接、断开或恢复生命周期。

<br>
<br>

## 4. 组件与服务目录

### 4.1 分类总览

| 分类 | 组件 |
| --- | --- |
| 领域身份与能力 | `DeviceCapability`、`DeviceContext`、`BleProfileProductResolver` |
| 连接上下文 | `DeviceCapabilityCatalog`、`DeviceConnectionViewState`、`DeviceConnectionStore`、`deviceContextProvider`、产品连接投影 Providers |
| 设备级控制 | target、Registry、Domain、Lifecycle、Coordinator、仲裁策略及控制 Providers |
| 设备历史 | 后端连接历史与本地产品历史的模型、Repository、实现和 Providers |

### 4.2 领域身份与能力

#### 4.2.1 设备能力 `DeviceCapability`

位置：`domain/models/device_capability.dart`。

**职责。** 描述一台已确认产品所支持的稳定业务通道及其能力定义版本。它是业务决定“是否展示/接受某个通道”的唯一能力事实，不是 BLE 协议对象，也不承载某次连接的动态状态。

**数据不变式。** `supportedChannels` 必须非空且无重复；`version >= 1`。`version` 是 Device 能力契约版本，不能解释为蓝牙协议版本、固件版本或 App 版本。

**构造与所有权。** 生产代码应仅由 `DeviceCapabilityCatalog` 根据已确认的 Profile（以及 binding 中保存的能力版本）解析和创建；测试可以直接构造。调用方不得依据设备名称、产品文案或页面类型自行拼出能力集。

**对外接口。**

| 接口 | 含义与调用约束 |
| --- | --- |
| `supportedChannels: List<WaveformChannel>` | 只读的、稳定排序的业务通道集合；用于按能力渲染 UI 或校验配置。不得把缺失通道当作默认支持。 |
| `version: int` | 该能力定义的版本；读取 binding 缓存时必须与 Catalog 支持的版本匹配。 |
| `supportsChannel(WaveformChannel)` | 判断一个业务操作或配置通道是否允许。所有单/双通道分支应通过此接口判断。 |

它不包含 `logicalDeviceId`、产品、`ConfigurationScope`、连接状态、连接代次、BLE UUID、信号强度或当前输出强度；这些属于 `DeviceContext`、BLE 或具体控制域。

#### 4.2.2 设备上下文 `DeviceContext`

位置：`domain/models/device_context.dart`。

**职责。** 按 `logicalDeviceId` 汇总一个业务对象所需的设备事实：产品、产品配置作用域、能力及其来源、连接代次、连接状态、输出可用性与无法确认时的原因。调用方不应自行组合 binding、连接快照、产品历史或 Profile 解析结果。

**创建与读取入口。** `deviceContextProvider(logicalDeviceId)` 是业务读取它的唯一入口，类型为 `FutureProvider.autoDispose.family<DeviceContext, String>`。调用方通过 `ref.watch(deviceContextProvider(logicalDeviceId))` 处理加载/错误/数据状态；需要一次性结果时可读取其 `.future`。Provider 在设备 ready 时优先使用本次已确认连接，在非 ready 时才使用已确认的 binding 缓存；当前缓存仍由 Controller 存储，是明确的迁移期依赖。

**字段接口与语义。**

| 字段 | 语义与使用条件 |
| --- | --- |
| `logicalDeviceId` | 业务设备的稳定标识，始终存在；不能用平台设备 ID 或 session 替代。 |
| `product` | 已解析的 `OmaoProductId`；仅在身份与 Profile 均可信时使用。 |
| `configurationScope` | 由可信产品映射出的业务配置隔离键；配置读取、常用槽位和同步数据必须用它隔离，不能从 UI 文案或 BLE 配置名推导。 |
| `capability` / `capabilitySource` | 已验证的能力及来源：`confirmedConnection` 表示来自当前已确认连接，`bindingCache` 表示来自已确认的离线绑定缓存。`capability == null` 时不得访问通道或配置能力。 |
| `connectionSessionId` | 当前连接代次，只能用于建立精确控制 target，不能用作持久设备身份。 |
| `connectionState` | 连接投影状态（offline、connecting、ready、reconnecting、disconnecting）；它只表达链路阶段。 |
| `isOutputAvailable` | 比 `ready` 更严格：仅当前已确认、ready 且输出路由可用时为 `true`。缓存能力、重连中或仅有 `ready` 都不能据此发控制指令。 |
| `unavailableReason` | 无法产出可信身份/能力时的明确原因：binding 缺失、身份未确认、未知 Profile、能力版本不支持或同产品连接冲突。它不用于描述临时输出忙碌等动态控制错误。 |

**业务调用契约。**

- 配置和页面布局必须先取得非空 `capability`，再通过 `capability.supportsChannel(channel)` 决定是否展示、保存或执行该通道；单电机不是由页面名称或“另一个通道为空”推断。
- 发送控制指令除能力校验外，还必须同时要求 `connectionState == ready`、`isOutputAvailable == true` 和有效的 `connectionSessionId`，再构造 `DeviceSignalControlTarget`。
- `configurationScope` 仅在能力可信时用于配置隔离；`unavailableReason` 非空时应展示/记录不可用状态，不得降级为双通道或任意产品默认值。

#### 4.2.3 `BleProfileProductResolver`

位置：`domain/services/ble_profile_product_resolver.dart`。

将已确认的 BLE Profile ID 映射为稳定 `OmaoProductId`。这是 Profile → 产品 → `ConfigurationScope` 链路的第一步；未知 Profile 返回空，绝不从广告名称或页面文案推断。

#### 4.2.4 `DeviceCapabilityCatalog`

位置：`application/connection/device_capability_catalog.dart`。

集中维护 Profile ID 与能力版本到 `DeviceCapability` 的映射。当前登记 ONE/MIO 的 v1 能力；未知 Profile 或非支持版本返回空，使上层输出明确不可用而不是默认双通道。

### 4.3 连接上下文与当前目标

#### `DeviceConnectionViewState`

位置：`application/connection/device_connection_store.dart`。

将一条 Registry 连接快照投影为逻辑 ID、平台 ID、Profile、产品、序列号、显示名、电量、连接状态、连接代次及输出可用性。当前仍带有 `managedConnection` 和 `legacyDevice` 两个兼容出口；它们不应出现在新业务代码中。

#### `DeviceConnectionStoreState`

位置：`application/connection/device_connection_store.dart`。

不可变状态容器，以 `logicalDeviceId` 索引设备视图，保存当前选择，并提供按产品查询、ready 查询与同产品冲突判断。选择不存在的设备不会改变状态。

#### `DeviceConnectionStore` 与 `deviceConnectionStoreProvider`

位置：`application/connection/device_connection_store.dart`。

订阅 Registry 连接流，更新 Store 状态，并通过 `selectCurrent(logicalDeviceId)` 显式选择当前业务目标。它在连接消失时清除选择，但不启动扫描、连接、断开或恢复。

#### `deviceContextProvider(logicalDeviceId)`

位置：`application/connection/device_context_provider.dart`。

Device 对业务暴露单设备事实的主入口。设备 ready 时依据确认 Profile 构造上下文；非 ready 时读取已确认 binding 缓存。结果始终包含能力或具体不可用原因。当前 binding 来源仍为 Controller Provider，是受控的迁移期依赖。

#### `managedBleConnectionsProvider`

位置：`application/providers/connected_omao_product_connections_provider.dart`。

将 Registry 的连接快照作为流式 Provider 暴露给 Device 投影组件；它不改变连接生命周期。

#### `ConnectedOmaoProductConnection`、`connectedOmaoProductConnectionsProvider` 与 `resolveConnectedOmaoProductConnections`

位置：`application/providers/connected_omao_product_connections_provider.dart`。

把 ready 且可输出的连接按产品投影为集合，供需要“当前可用产品”的调用方消费。异常的同产品重复连接目前采用最新 session 的兼容选择，后续必须与 `DeviceConnectionStore` 的冲突阻断语义统一。

### 4.4 设备级控制域

这些组件管理“某一连接代次的业务输出控制域”，而不实现特定业务页面。它们以精确 target 隔离状态，确保断开/替换一台设备不会撤销另一台设备的控制。

#### `DeviceSignalControlTarget`

位置：`application/control/device_signal_control_registry.dart`。

控制域的不可变键，由 `logicalDeviceId + connectionSessionId` 组成；拒绝空逻辑 ID 或非正连接代次。

#### `DeviceControlState`、`DeviceControlStatus` 与 `ControlRevocationReason`

位置：`application/control/device_signal_control_registry.dart`。

向业务发布一个 target 的请求模式、实际模式、控制状态及撤销原因，避免把 BLE transport 细节暴露到 UI。

#### `DeviceSignalControlRegistry`

位置：`application/control/device_signal_control_registry.dart`。

注册、查询、撤销和删除 target 的控制 slot/domain，并禁止同一 arbitrator 或 coordinator 跨 target 共享。它是按设备隔离 lease 与安全停止的状态所有者。

#### `DeviceControlDomain`

位置：`application/control/device_control_domain.dart`。

一个 target 的运行时对象，创建 target-scoped arbitrator、业务生产者、故事 lease binding 和 `SignalControlCoordinator`。会话终止或 target 移除时，关闭 gate、停止输出并释放资源。

#### `DeviceControlDomainLifecycle`

位置：`application/control/device_control_domain_lifecycle.dart`。

订阅输出 target 生命周期，在 ready 时创建 Domain，在断开、降级、替换、终止时撤销精确 Domain；也随账号 session 统一打开或关闭所有 Domain 的输出 gate。

#### `SignalControlCoordinator`

位置：`application/control/signal_control_coordinator.dart`。

根据策略执行模式切换，获取/释放 target-scoped lease、停止已有生产者，并返回 `SignalControlApplied` 或 `SignalControlRejected`。它不依赖 Riverpod 或 UI，因此可独立测试。

#### `SignalArbitrationPolicy`、`SignalControlIntent`、`SignalControlState` 与 `DeviceOutputCapability`

位置：`application/control/signal_arbitration_policy.dart`。

纯策略组件：由当前控制状态、用户/业务意图和输出能力产生接收或拒绝决定、排他性及要停止的来源；不直接写蓝牙、不修改 Provider。

#### `SignalModeNotifier` 与 `requestedSignalModeProvider`

位置：`application/control/device_control_providers.dart`。

应用级请求模式状态。它表达当前 UI 意图，不能替代每个 target 的 `DeviceControlDomain` 状态。

#### 控制兼容 Providers

位置：`application/control/device_control_providers.dart`。

- `activeSignalDeviceConnectionProvider`：当前选中设备的兼容连接读取入口；新代码应改用 `DeviceContext` 与精确 target。
- `signalControlCoordinatorProvider`：旧单目标协调器兼容入口；生产链路应使用 Lifecycle 创建的 target-scoped coordinator。
- `deviceSignalControlRegistryProvider`、`deviceControlDomainLifecycleProvider`：应用级 Registry 与生命周期桥接的组合入口。

### 4.5 设备历史

#### `DeviceHistoryRecord`、`DeviceHistoryRepository` 与 `DeviceHistoryRepositoryImpl`

位置：`domain/models/device_history_record.dart`、`domain/repositories/device_history_repository.dart`、`data/device_history_repository_impl.dart`。

维护后端 `/userDevices` 成功连接历史：查询当前账户是否曾连接设备，并在成功连接后最佳努力上报。上报失败仅记录告警，不能破坏本地连接体验。

#### `DeviceProductHistory`、`DeviceProductHistoryRepository` 与 `DeviceProductHistoryRepositoryImpl`

位置：`domain/models/device_product_history.dart`、`domain/repositories/device_product_history_repository.dart`、`data/device_product_history_repository_impl.dart`。

维护用户数据库中的产品历史，记录产品首次/最后连接时间及可选设备元数据；未知产品码会被过滤。它仅服务入口展示，不能证明设备在线或能力已确认。

#### 历史 Providers

位置：`application/providers/device_history_providers.dart` 与 `application/providers/device_product_history_providers.dart`。

- `deviceHistoryRepositoryProvider`：提供后端历史 Repository。
- `hasEverConnectedDeviceProvider`：提供账户是否曾成功连接设备的异步事实；网络错误由调用方显式处理。
- `deviceProductHistoryRepositoryProvider`：提供本地产品历史 Repository。

### 4.6 组件依赖规则

1. Domain 模型、Resolver、Capability Catalog 和策略组件不可反向依赖页面或具体业务状态。
2. `DeviceConnectionStore` 只投影 BLE 连接事实；它不发起扫描、连接、断开或恢复。
3. `DeviceContext` 是业务判断设备能力和 scope 的入口；控制 target 必须同时携带逻辑 ID 与连接代次。
4. `DeviceControlDomainLifecycle` 是生产 target 域的入口；不得把一个 arbitrator、coordinator 或 lease 复用于多个 target。
5. 历史组件只记录“曾连接”，不得作为当前连接、已确认 Profile 或能力的替代来源。
6. 当前 `deviceContextProvider` 对 Controller binding Provider 的依赖，以及控制 Providers 的兼容入口，均为迁移期边界，不得在新代码中扩大使用。

## 5. 当前已实现

| 能力 | 实现状态 | 说明 |
| --- | --- | --- |
| 产品与作用域标识 | 已完成 | ONE/MIO 的稳定产品和配置 scope 已定义，并有映射测试。 |
| Profile → 产品解析 | 已完成 | `BleProfileProductResolver` 复用集中映射；未知 Profile 返回空。 |
| Profile → 能力解析 | 已完成 | `DeviceCapabilityCatalog` 覆盖 ONE/MIO v1；未知 Profile 或非 v1 返回不可用。 |
| 在线设备上下文 | 已完成 | 从确认连接构造能力、产品、scope、连接状态和输出可用性。 |
| 离线能力上下文 | 已完成（过渡存储来源） | 从已确认 binding + 受支持能力版本恢复；legacy 或不支持版本被拒绝。 |
| 多设备连接投影 | 已完成 | 按逻辑设备保留独立视图，ONE/MIO 可同时存在。 |
| 当前目标选择 | 已完成 | 仅允许显式选择已存在的逻辑设备，没有隐式首项回退。 |
| 同产品冲突保护 | 已完成 | Store 和 `DeviceContext` 对异常重复产品连接进行阻断。 |
| 产品历史 | 已完成 | `DeviceProductHistoryRepository` 归 Device；历史仅供入口展示。 |
| 设备级控制域生命周期 | 已完成 | 按 target 注册、替换、失效、终止，避免跨设备撤销或安全停止。 |
| 核心测试 | 已完成 | 覆盖 capability/context、离线缓存、未知版本、目标选择、产品冲突、ONE/MIO 并存重连，以及控制域隔离。 |

## 6. 受控兼容层与未完成项

### 6.1 binding 尚未迁入 Device

`DeviceBinding` 模型、持久化 DAO 调用、Repository 方法和 `deviceBindingByLogicalDeviceProvider` 仍位于 Controller。`DeviceContextProvider` 因而反向导入 Controller 的模型和 Provider。

这保证了现有用户隔离、事务、同产品替换及过期写入补偿不被破坏，但不符合最终依赖方向。目标应为：**Controller → Device**，而非 Device → Controller。

### 6.2 连接/绑定编排仍在 Controller

当前 Store 只读取连接快照并选择目标；扫描、候选连接、确认后的 binding 写入、断开、恢复和 UI 提示仍由 Controller 的连接流程编排。Device 尚未提供完整的类型化连接/绑定操作门面。

BLE 仍应拥有物理连接生命周期；要迁入 Device 的是“面向业务的连接确认、binding、目标选择和恢复编排”，不是把 BLE Manager 移进 Feature。

### 6.3 仍泄漏兼容 BLE 对象

`DeviceConnectionViewState` 暂时保留：

- `BleManagedConnection managedConnection`；
- `legacyDevice`。

它们用于旧调用方迁移，但会让 Device 消费者继续依赖 BLE 细节。新代码应使用标量连接事实、`DeviceContext` 或 `DeviceSignalControlTarget`；迁移完成后删除这两个出口。

### 6.4 能力版本策略尚未定义

目前只有静态 v1 目录。仍需确定：

- 同一产品新增 Profile 或固件变体时的注册规则；
- 旧 binding capability version 的兼容、废弃与重新确认规则；
- 无法解析版本时的用户提示与恢复动作。

当前保守行为正确：未知/未来版本不按“最新能力”猜测，直接返回不可用上下文。

### 6.5 产品冲突投影尚未统一

`DeviceConnectionStore` 在同产品重复连接时阻断控制；而 `connectedOmaoProductConnectionsProvider` 仍会按最新 session 选择一条。两者对异常快照的语义不同，后续应统一为同一份“冲突即不可控”的 Device 事实。

### 6.6 当前目标会话契约不完整

当前选择只保存在运行时 Store。尚未定义并验证以下规则：产品切换、注销、binding 被停用、设备消失、应用恢复、迟到异步结果，以及调用方得到“目标不可用”后的类型化处理结果。

## 7. 不属于 Device 的工作

以下事项依赖 Device 提供的事实，但不应迁入 Device：

- BLE 的 Profile 匹配、GATT/协议读取、帧编码、发送和连接恢复；
- Controller 的波形、常用配置、配置 scope 存储、初始化、同步和工厂重置；
- Resonance、剧情或后台控制的业务状态与交互；
- 页面路由、文案和 UI 布局。

其中配置 scope 的“标识定义”在 Device；配置数据真正按 scope 隔离则是 Controller/数据库改造。Device 只应将可信 scope 随 `DeviceContext` 交给调用方。

## 8. 后续实施顺序

1. 在 Device 创建 binding domain model、Repository 抽象和 Provider 门面，先代理旧实现并保持写入补偿语义。
2. 将 binding 持久化和确认后的业务编排迁入 Device；Controller 改为消费 Device 的类型化结果。
3. 统一产品冲突策略、当前目标选择与不可用结果，补齐注销、断链、恢复和异步竞态测试。
4. 迁移所有调用方，删除 `managedConnection`、`legacyDevice` 及 Device 对 Controller 的反向依赖。
5. 建立 capability version 注册/兼容策略，再支持更多 Profile、固件版本或产品。

## 9. 验收标准

- 给定 `logicalDeviceId`，Device 能独立回答：身份是否已确认、所属产品、配置 scope、能力与版本、连接/输出状态及不可用原因。
- ONE 与 MIO 可同时存在；同产品异常重复连接不会被任一 Device API 静默选中。
- 离线能力仅从已确认 binding 缓存恢复，未知 Profile、legacy binding 与不支持版本不会被推断为可控设备。
- 每个连接代次拥有独立控制域；断开、替换和安全停止绝不影响其他逻辑设备。
- Device 不再依赖 Controller 的模型或 Provider；调用方不再依赖 `BleManagedConnection` 来完成业务判断。

## 10. 代码与测试索引

- 能力与上下文：`lib/features/device/domain/models/`、`lib/features/device/application/connection/`。
- 连接投影与产品连接视图：`lib/features/device/application/connection/device_connection_store.dart`、`lib/features/device/application/providers/connected_omao_product_connections_provider.dart`。
- 设备级控制域：`lib/features/device/application/control/`。
- 产品历史：`lib/features/device/domain/`、`lib/features/device/data/device_product_history_repository_impl.dart`。
- 核心测试：`test/features/device/application/connection/device_connection_store_test.dart`、`test/features/device/application/control/`、`test/features/device/domain/`。
