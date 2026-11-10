# Controller 到 Device 渐进改造计划

> 规划依据：[Controller 控制器实现](./implementation/Controller控制器.md)、[Device 多设备改造方案](./device多设备改造方案.md)及当前代码。目标是先以受控的兼容层支持 MIO，再逐步完成职责分离；本文是目标方案，不代表功能已实现。

## 1. 已确认边界与目标

- 业务上 ONE 和 MIO 各最多一台；两者的波形、常用槽位及同步数据隔离。
- MIO 可复用 ONE 的官方波形模板，按 MIO 已确认的通道过滤；不复制 ONE 的用户配置。
- 设备离线或不可输出时，可查看和编辑该设备的常用配置及波形，“使用”和强度开关不可操作。
- BLE 负责扫描、协议 Profile 确认、硬件身份事实、GATT、编码及发送；Device 提供业务可用的设备身份、绑定、能力和连接上下文；Controller 负责波形与控制业务。
- 快速阶段允许 Controller 内保留双通道状态形状及兼容调用，但必须按目标设备、能力和作用域校验；不能以产品分支或隐藏 UI 替代数据隔离和输出保护。

## 2. 现状与职责归属

| 当前内容 | 当前情况 | 目标归属与处理 |
| --- | --- | --- |
| `DeviceBinding`、绑定仓储方法及 Providers | 模型与接口在 Controller，持久化实现混在 `ControllerRepositoryImpl`；写入包含同产品替换、事务和过期会话补偿 | Device。首期建立 Device 门面复用原实现，后期迁模型、接口和实现，保留事务、用户隔离与写入凭证语义。 |
| `ControllerConnectionFlow` | 混合扫描、连接、Profile/产品核对、绑定、历史记录、目标选择及 Controller 页面状态 | 通用连接、绑定和恢复编排归 Device，BLE 仍拥有连接生命周期；页面交互、提示及控制器状态归 Controller。首期保留流程，抽取最小 Device 上下文。 |
| `WaveformChannel` | Controller domain 定义 `swing` / `vibration`，多个业务与持久化路径依赖其名称 | 提升为 Device 与 Controller 共用的逻辑通道契约，保留已有持久化值；BLE 输出类型通过明确映射衔接。首期可用兼容导出或边界转换，禁止两套定义长期漂移。 |
| 设备连接和输出控制 | `DeviceConnectionStore`、`DeviceSignalControlRegistry` 等已在 Device；Controller 仍直接消费部分 Registry 和兼容连接对象 | 扩展 Device 设备上下文及控制接口，逐步移除 Controller 对 BLE Registry 和 `managedConnection` 的直接依赖。BLE Registry 仍拥有连接生命周期。 |
| 波形、常用槽、初始化、修复、重置、同步 | Controller 负责目录、事务、校验、outbox、远程冲突；多处固定遍历两个通道 | 保留 Controller，增加显式配置作用域与支持通道参数，维护原有事务、账号租约与刷新语义。配置和同步不迁入 Device。 |
| 选中状态、强度、波形播放、播放保护 | `ControllerStateNotifier` 和 `WaveformPlayerService` 固定两个通道；PlaybackRegistry 保护编辑并供共鸣复用 | 保留 Controller。先在输入及输出边界按能力过滤和拒绝，再重建为按设备和通道索引的状态与播放会话。 |
| 产品页、路由及文案 | 按产品历史组织；MIO 为占位，编辑页主要传通道 | 保留 Controller/router，使用 Device 上下文和显式设备标识；产品历史只负责入口展示，不证明能力或在线。 |
| 后台控制及其他信号来源 | 后台开关部分位于 Controller，Device 已有按目标的仲裁和控制状态；共鸣复用控制器预设 | 通用目标、仲裁及输出安全归 Device；控制器专属 UI/偏好留在 Controller。共鸣等调用方也需遵守设备能力和配置作用域。 |

## 3. 第一阶段：轻量兼容，形成 MIO 闭环

### 3.1 最小设备能力和上下文

实施步骤：

1. **模型**：定义共享逻辑通道和 `DeviceCapability`，保持现有通道持久化值兼容；ONE 使用双通道，MIO 使用 `vibration`。
2. **在线上下文**：按逻辑设备提供能力、独立配置作用域、能力来源、连接和输出状态以及明确的不可用结果，以 BLE 已确认 Profile 为依据。
3. **绑定和产品上限**：通过 Device 门面复用绑定仓储，保存可审计能力版本并支持离线恢复；旧绑定不猜测能力，落实 ONE 和 MIO 各最多一台的产品级限制。
4. **验证**：覆盖 ONE 连接、离线、重连、切换、未知 Profile、旧绑定、产品上限与会话竞态；MIO 的业务单通道契约已确定，真实设备链路待 BLE 接入验证。

首版能力版本采用固定版本；未知版本不按最新定义解释，需重新连接确认。模型、在线上下文、绑定及离线上下文、产品级限制按顺序交付并验证。

当前实现：ONE 已注册版本 1 的双通道能力，MIO 已定义版本 1 的 `vibration` 单通道业务能力。设备上下文按逻辑设备暴露在线或绑定缓存能力及独立作用域；绑定通过数据库 v15 保存能力版本，旧记录保留空版本并在重新确认后更新。Registry 在现有 Profile 限额之外按产品分组预约连接。当前上下文为新增接口，控制器页面及配置业务尚未接入；MIO Profile 已注册到 BLE 运行时，但真实硬件联调尚未完成。

- 引入不可变 `DeviceCapability`：描述受支持的逻辑通道及能力定义版本，供 Controller、共鸣等业务消费；配置作用域、连接状态、在线/离线来源与输出可用性放在设备上下文中。ONE 和 MIO 的能力依据确认的 Profile 解析，MIO 使用 `vibration`。
- 基于现有 `DeviceConnectionStore` 与绑定读取提供按 `logicalDeviceId` 获取上下文的 Device 门面；首期可委托现有 Controller 绑定仓储，不能由产品历史推断为已确认能力。断开时用已确认绑定恢复标记为缓存的能力；未知或不兼容版本明确不可用。
- BLE 的 Profile 确认和编码由 BLE 工作完成；Device 消费其确认结果，业务能力映射必须与 BLE 逻辑输出一致。MIO Profile 未验证前保持不可控制。
- 明确按产品的连接/绑定数量上限：当前 Registry 默认按 Profile 限额，未来同产品多个 Profile 不能绕过产品级一台限制；并发连接、替换和恢复必须符合该规则。

### 3.2 配置隔离是首期必需项

当前进度：已定义 ONE/MIO 稳定作用域标识，v15 中为既有配置及同步记录补充作用域字段并归属 ONE。现有仓储和同步协调器仍只支持 ONE；显式传入 MIO 时立即拒绝，以免读写或同步 ONE 配置。该保护不构成本地隔离：唯一约束、查询、初始化、修复、重置、outbox 及调用方尚未按作用域改造，MIO 暂不可使用这些配置功能。

尚未完成的具体工作：

1. 重建作用域内的波形键、常用槽位及目录/同步状态唯一约束，确保槽位只能引用同作用域波形；将旧 v14 数据和待上传内容安全迁入 ONE，并验证迁移失败回滚及重试。
2. 仓储、DAO、配置快照、初始化与缓存按作用域隔离；MIO 只初始化自身 `vibration` 官方模板，不复制 ONE 用户配置。
3. 修复、删除、重置、编辑提交和读取刷新按作用域及支持通道运行；保持账号租约、用户库事务与并发保护。
4. outbox、远端待处理状态、哈希、冲突提示和重试按作用域隔离；在服务端提供可验证的 MIO 接口前，MIO 远端同步继续禁用。
5. 增加双作用域读写、跨作用域引用拒绝、迁移及重试、初始化/重置隔离、ONE 回归等测试；真实 MIO 协议和后端接口另行联调。

- 以作用域和通道共同定位波形、常用槽位、目录状态、配置快照、outbox、远端待处理状态及冲突；梳理唯一约束、引用、哈希、读取刷新、初始化请求合并和重置边界，避免不同设备族互相覆盖。
- 旧用户现有配置迁入 ONE 作用域；迁移前需验证历史数据和唯一键，事务内保留自定义波形、槽位及待上传状态，明确失败回滚、重试和应用版本兼容策略。MIO 初始化独立配置，不能复制 ONE 用户配置作为隐式默认。
- 初始化、修复、默认槽位、重置和读取只处理当前作用域的受支持通道；保持当前 Authority 校验、用户库事务、`storageEpoch` / SessionLease 和提交后刷新等保证。必须调整现有要求覆盖 `WaveformChannel.values` 的修复前置条件。
- 远端接口必须具备可验证的作用域隔离：确定服务端接口、目录和上传协议后贯通请求、快照、outbox、冲突与重试。若接口暂不支持，MIO 同步应明确禁用并保留本地数据，不得复用 ONE 的 endpoint 造成覆盖；同步闭环不能宣称完成。

### 3.3 最小控制与 UI 接入

依赖说明：MIO 的配置读取、编辑和播放必须依赖 3.2 的本地隔离。隔离尚未完成时不得将 ONE 配置作为 MIO 配置使用；真实设备输出还依赖 BLE Profile 接入。可先实现设备切换、会话变更时的安全停止等独立保护。

当前进度：切换目标或连接会话时停止波形播放并清零强度；在 MIO 的隔离配置可用前，阻止将 ONE 的预设选择和强度用于 MIO。MIO 页面、编辑路由、支持通道驱动的配置读写及后台/共鸣的完整接入仍未完成，不能将此阶段视为完成。

- 控制器入口及编辑/新建路由显式关联目标逻辑设备、作用域和通道，目标页面重新读取上下文并校验；断连后仍可使用已确认的离线能力编辑对应配置。
- 可以暂时保留双字段 `ControllerStateNotifier` 和 `WaveformPlayerService`，但切换设备或会话须停止旧输出并清零强度；所有选择、强度、播放及后台控制入口验证目标和支持通道，不支持通道绝不读写、播放或输出。不得把另一设备残留状态带入当前目标。
- MIO 使用能力驱动的单通道展示，隐藏通道切换；ONE 保持双通道。离线禁用“使用”和强度开关，不影响配置查看编辑。
- 共鸣及后台控制同样验证目标能力和配置作用域；在未完成适配的入口明确禁用 MIO 控制，不能绕过保护直接输出。

### 3.4 第一阶段验收

ONE 完整回归；MIO 在真实 Profile 与协议确认后完成扫描、确认、绑定、单通道配置与控制，验证断连编辑、重连、切换、后台和不支持通道保护。两产品的本地配置、迁移、同步状态和冲突互不影响；同步依赖不可用时清楚标记为未完成。覆盖账号切换、旧异步结果、写入补偿和设备切换的竞态。首期完成不等于职责分离完成。

## 4. 第二阶段：彻底职责分离与重建

1. **绑定所有权迁移**：将模型、仓储接口、Providers 和持久化实现迁入 Device；删除 Controller 兼容门面及旧入口，保持数据库数据、事务与会话保护不变。
2. **连接编排迁移**：将设备发现、确认连接、绑定、恢复、产品上限和目标选择的通用编排收敛到 Device；Controller 只保留页面流程、提示和业务动作。继续由 BLE 管理底层连接及协议。
3. **共享通道和能力契约收敛**：统一通道类型及持久化编码，移除临时转换和产品特判；明确能力版本、离线缓存兼容及迁移规则。Device 对外暴露稳定上下文和操作结果，不暴露 GATT 或可变连接管理器。
4. **控制器状态与播放重建**：以目标设备/作用域和通道为键管理选择、强度与播放会话；以能力集合驱动初始化和播放，替换固定双字段。保持安全停止、播放编辑保护及与共鸣的契约。
5. **配置与同步边界收敛**：统一按作用域的初始化、Authority、修复、重置、读取和同步；删除首期硬编码、旧单作用域 API 和过渡逻辑。继续由 Controller 持有波形及配置业务。
6. **清理和验证**：迁移共鸣、剧情及后台等调用方，删除 Controller 对 BLE Registry/兼容连接句柄与旧绑定接口的直接依赖；补充架构依赖检查及多设备、离线、并发、迁移和 ONE 回归测试。

每一步先引入新接口并迁移调用方，再删除旧接口；数据迁移与接口迁移分开验证，避免同时改变存储、业务语义和生命周期而无法定位回归。

## 5. 依赖及待落实事项

- MIO 业务逻辑输出已确定为 `vibration`；真实 Profile、身份、帧格式及编码器与该输出的联调仍由 BLE 完成。首期复用过滤后的官方模板，后续使用 MIO 独立官方预设；远端作用域接口仍需与服务端确认。缺失时不能宣称完整支持。
- 能力版本的编号、缓存兼容和旧版本无法解析时的恢复策略需先定案；离线能力不可用时应提示重新连接，不能猜测。
- 验证旧数据统一归属 ONE 的迁移前提、远端旧数据的归属、回退版本与未上传 outbox 的兼容方式；迁移和部署顺序需要实际服务端契约支持。

## 6. Device 职责实施现状（2026-11-09）

本节以当前代码为准，只记录 **Device 层** 的设备身份、产品归属、能力、连接视图、当前目标和设备历史职责；不把 BLE 协议实现、Controller 配置业务或 Resonance 业务完成度计入结论。

### 6.1 已实现

| Device 职责 | 当前实现 | 状态 |
| --- | --- | --- |
| 稳定产品与配置作用域标识 | `OmaoProductId` 区分 ONE/MIO，`ConfigurationScope` 稳定映射为 `omao_one` / `omao_mio`。作用域是产品配置归属，不是物理设备能力。 | 已完成 |
| Profile → 产品解析 | `BleProfileProductResolver` 通过共享映射将已确认 Profile 解析为稳定产品；未知 Profile 明确返回空，避免由名称或历史记录猜测。 | 已完成 |
| 业务能力模型 | `DeviceCapability` 表达版本和受支持逻辑通道；`DeviceCapabilityCatalog` 已登记 v1：ONE 为 `swing + vibration`，MIO 为 `vibration`。 | 已完成 |
| 单逻辑设备上下文 | `DeviceContext` 已提供逻辑设备 ID、产品、配置作用域、能力来源、连接代次、连接状态、输出可用性和明确不可用原因。 | 已完成 |
| 在线与离线能力来源 | 在线时从确认连接的 Profile 解析能力；离线时仅从身份已确认、能力版本受支持的 binding 缓存恢复能力。旧 binding、未知 Profile、未来能力版本都会返回明确不可用结果，不猜测能力。 | 已完成 |
| 多设备运行时视图和当前目标 | `DeviceConnectionStore` 按 `logicalDeviceId` 保存连接视图并支持显式 `selectCurrent`；没有“取第一台 ready 设备”的隐式回退。ONE/MIO 可同时存在。 | 已完成 |
| 同产品冲突防护 | Store 检测同产品多条活动连接时，将该产品标记为冲突；`DeviceContext` 对该产品返回 `conflictingDevices`，不允许页面任选一台控制。 | 已完成 |
| 运行时产品连接冲突投影 | `connectedOmaoProductConnectionsProvider` 与 Store 一致：同产品有多条连接快照时不挑选最新 session，而是阻断该产品；ONE/MIO 各一台仍可同时投影。 | 已完成 |
| 设备产品历史 | Device 已拥有独立的产品历史模型、Repository 和 Provider；历史只说明账户曾连接过某产品，不作为在线或能力事实。 | 已完成 |
| Device 层契约测试 | 已覆盖产品解析、作用域映射、ONE/MIO 在线能力、离线 binding 缓存、未知/旧/未来版本拒绝、选中设备、同产品冲突及 ONE/MIO 并存与重连。 | 已完成 |

### 6.2 尚未完成

1. **绑定所有权仍在 Controller。** `DeviceBinding` 模型、DAO 调用、Repository 方法和 `deviceBindingByLogicalDeviceProvider` 仍位于 Controller；`deviceContextProvider` 目前通过该 Provider 读取 binding。这是受控兼容依赖，不是职责迁移完成。下一步应在 Device 定义 binding Repository/Provider 门面，迁移实现和调用方后再删除 Controller 入口。

2. **连接、绑定和当前目标的编排仍未收敛。** `DeviceConnectionStore` 仅投影连接快照并保存显式选择；建立连接、确认后写 binding、恢复、断开和选择流程仍由 Controller 的连接流程编排。Device 应提供面向业务的连接/绑定操作结果与目标选择接口，但不得接管底层连接生命周期。

3. **连接视图仍泄漏过渡兼容对象。** `DeviceConnectionViewState` 仍公开 `BleManagedConnection`，且保留 `legacyDevice`。新调用方应只使用其标量事实或 `DeviceContext`；待调用方迁移后应移除这两个兼容出口，确保 Device 不暴露可变连接管理语义。

4. **能力目录仍是静态 v1 映射。** 目前只能识别 ONE/MIO 的固定 v1 能力。需要定义能力版本演进、弃用版本与缓存失效策略，并为同产品新增 Profile/固件变体补充显式映射与测试；未知版本继续保持不可用，而非回退到最新定义。

5. **当前目标未形成完整的 Device 会话契约。** 选择仅保存在运行时 Store，尚未定义产品切换、注销、binding 失效、设备消失和应用恢复时的清理/恢复规则，也没有面向调用方的类型化“当前目标不可用”操作结果。

6. **Device 与 Controller 的依赖方向仍需清理。** `device_context_provider.dart` 直接导入 Controller 的 Provider 和 `DeviceBinding` 模型。迁移后依赖应变为 Controller → Device；Device 不应反向依赖 Controller。

### 6.3 后续顺序（仅 Device）

1. 在 Device 建立 binding 领域模型、Repository 抽象和 Provider 门面，先代理旧实现并保持现有事务、用户隔离和过期写入补偿语义。
2. 将 binding 持久化实现和连接确认后的 binding 写入编排迁入 Device；Controller 只消费类型化结果和 `DeviceContext`。
3. 收敛当前目标策略，补注销、断连、恢复和异步竞态测试。
4. 移除 `BleManagedConnection` / `legacyDevice` 兼容出口，以及 Device 对 Controller 的反向 import。
5. 建立能力版本注册与兼容策略，再扩展新 Profile 或产品；任何无法确认的 Profile/版本都继续返回不可用上下文。

### 6.4 验收标准

- Device 能独立回答：某个 `logicalDeviceId` 是否已确认、属于哪个产品、使用哪个配置作用域、支持哪些逻辑通道、是否在线可输出、不可用的准确原因是什么。
- Device 对同产品重复活动连接、未知 Profile、旧/未来能力版本、过期 binding 和目标切换均不会猜测、任选或跨产品污染状态。
- Controller、Resonance 等业务调用方只依赖 Device 的稳定模型和类型化操作结果；Device 不再导入 Controller 的模型或 Provider。
- 设备身份、绑定与当前目标的生命周期测试不需要依赖具体 BLE 协议编码或任何控制器配置/播放业务。

## 7. Device 职责迁移执行清单（不含数据库与 Controller 配置业务）

本清单只推进 Device 的稳定模型、连接事实投影、目标选择和依赖方向；绑定持久化实现、Controller 页面/配置业务与数据库迁移不在本轮范围。每步完成后必须补充可索引用例并更新本节状态。

1. ✅ **统一同产品冲突投影。** `DeviceConnectionStore` 与 `connectedOmaoProductConnectionsProvider` 对同产品多条连接均采用“阻断而非挑选最新 session”的语义；保留 ONE/MIO 可各有一台的正常并存。已补运行时产品投影的冲突契约测试。
2. ⬜ **定义当前目标的类型化读取结果。** 在 Device 增加只读 target/context 查询接口，明确 selected、设备消失、连接非 ready、输出不可用、同产品冲突和未选择时的结果；调用方不再从裸 `selectedLogicalDeviceId` 自行推断可控性。
3. ⬜ **收敛 Device 对外连接视图。** 为标量连接事实与控制 target 提供稳定接口；逐个迁移消费方后删除 `DeviceConnectionViewState.managedConnection`、`legacyDevice` 和 `managedConnections` 的兼容出口。此步需要调用方迁移，不能仅删除字段。
4. ⬜ **建立 Device binding 门面。** 在 Device 定义 binding 模型、Repository 抽象和 Provider 契约；首期允许适配既有实现，但 Device Context 只能依赖 Device 门面。持久化实现和数据库迁移待单独授权后处理。
5. ⬜ **迁移连接/绑定/恢复编排。** 将确认后 binding 写入、恢复、产品上限检查和当前目标更新收敛为 Device 应用服务及类型化结果；BLE 继续拥有扫描、连接、断开和协议生命周期，Controller 仅发起业务动作并展示结果。
6. ⬜ **移除 Device → Controller 反向依赖。** binding 门面和编排迁移完成后，删除 `device_context_provider.dart`、控制 Providers 等对 Controller 模型/Provider/Service 的 import，并增加依赖方向检查。
7. ⬜ **建立能力版本演进策略。** 将 v1 静态目录扩展为带支持范围、弃用/失效规则和 Profile 变体映射的注册契约；旧/未来/未知版本保持明确不可用，并补缓存兼容测试。
8. ⬜ **补 Device 生命周期验收。** 覆盖注销、binding 失效、设备消失、应用恢复、连接异步迟到、同产品冲突恢复及 ONE/MIO 并存，确保任何 Device API 均不猜测或跨产品选择设备。
