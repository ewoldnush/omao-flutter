# Flutter测试清单-Device

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](../Flutter测试规范与清单目录.md)

<br>
<br>


## 二、组件测试

### 2.1 设备能力 DeviceCapability

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.capability.one.exposes-immutable-channels` | ONE 的版本 1 能力声明两个逻辑通道且不可修改；未知 Profile 或版本不解析为已知能力。 | Domain + 能力目录 | 无 | ✅ | `test/features/device/application/connection/device_capability_catalog_test.dart` |
| `device.capability.invalid-definition.rejects` | 空通道、重复通道和非正版本不能构造成能力。 | Domain | 无 | ✅ | 同上 |
| `device.capability.single-channel.excludes-unsupported` | 单通道能力只支持所声明的通道，不推断第二通道。 | Domain | 无 | ✅ | 同上 |
| `device.capability.mio.exposes-vibration-only` | MIO 的业务能力版本 1 只支持 vibration，未知版本不可解析。 | Domain + 能力目录 | 无 | ✅ | 同上 |
| `device.context.constructor.rejects-inconsistent-facts` | 空逻辑设备 ID、能力与来源不成对、能力缺少可信产品/作用域、无 ready 会话仍声明可输出，以及能力与不可用原因并存时，拒绝构造不一致的设备上下文。 | Domain | 无 | ✅ | `test/features/device/domain/models/device_context_test.dart` |
| `device.configuration-scope.products.have-distinct-stable-codes` | ONE 与 MIO 使用不同的稳定配置作用域编码；未知编码不能被解析为已知作用域。 | Domain | 无 | ✅ | `test/features/device/domain/models/configuration_scope_test.dart` |

### 2.2 设备上下文与连接投影

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.context.binding.rejects-unconfirmed-capabilities` | 缺失、停用、legacy、未知 Profile 和未知能力版本的绑定返回明确不可用原因，不暴露能力、作用域或输出可用状态。 | Provider + 绑定 fake | 无 | ✅ | `test/features/device/application/connection/device_connection_store_test.dart` |
| `device.context.mio-binding.restores-vibration-only` | 已确认的 MIO 绑定在离线时恢复 vibration 能力与 MIO 作用域，不能输出。 | Provider + 绑定 fake | 无 | ✅ | 同上 |
| `device.context.persisted-binding.restores-offline-capability` | 从真实仓储写入的绑定读回 ONE 的缓存能力和作用域，离线不可输出。 | Provider + Repository + 内存 Drift | 无 | ✅ | 同上 |
| `device.context.stale-binding.keeps-confirmed-session` | 离线绑定读取尚未完成时设备完成连接，迟到的旧绑定结果不得覆盖当前确认的能力及会话。 | Provider + 可控异步结果 | 无 | ✅ | 同上 |
| `device.context.connection.transitions-between-cache-and-session` | 离线绑定、确认连接和重连之间切换能力来源；只有 ready 且可输出的会话开放输出，旧绑定版本不能恢复能力。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.context.ready-unknown-profile.blocks-binding-fallback` | 当前 ready 连接的 Profile 未知时，不能退回到旧 binding 的能力；必须明确返回未知 Profile 且不可输出。 | Provider + Registry snapshot fake + 绑定 fake | 无 | ✅ | 同上 |
| `device.context.ready-without-output.blocks-control` | Profile 已确认但输出路由不可用的 ready 会话仍可提供产品、作用域、能力和会话代次，但必须禁止控制输出。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.connection-store.projects-multi-product-state` | ONE 与 MIO 的连接投影及遥测互不干扰；确认的 MIO Profile 投影为 vibration 单通道和独立作用域。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.connection-store.rejects-unknown-target-without-fallback` | 选择未知设备时不回退到其他 ready 设备。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-store.blocks-conflicting-product-devices` | 同产品存在冲突连接时，产品入口与设备上下文均不授予能力和输出可用状态。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-store.preserves-other-product-on-reconnect` | 一台设备重连或会话变化时，不改写另一产品的选择与连接投影。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime-product-connections.filters-ready-known-products` | 运行时产品投影仅返回已确认、ready 且可输出的 ONE/MIO，并以稳定产品顺序返回。 | Provider + Registry snapshot fake | 无 | ✅ | `test/features/device/application/connected_omao_product_connections_provider_test.dart` |
| `device.runtime-product-connections.filters-ready-product-without-output` | 已确认产品尚不可输出时，运行时产品投影不得将其作为可控连接返回。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime-product-connections.returns-empty-without-ready-products` | 只有 degraded、reconnecting 或未知 Profile 时，运行时产品投影为空。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime-product-connections.blocks-conflicting-product` | 同一产品存在多条连接快照时，运行时产品投影不挑选任意 session，必须与 Store 一致地阻断该产品。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime-product-connections.removes-disconnected-product` | 产品连接断开后，流式运行时投影移除该产品，不影响另一产品。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime-product-connections.propagates-registry-error` | Registry 快照流失败时，运行时产品 Provider 保留错误，不伪造空的可控设备集合。 | 同上 | 无 | ✅ | 同上 |

### 2.3 设备绑定与升级

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.binding.capability-version.persists-and-updates` | 绑定能力版本可写入、按逻辑设备读回并更新，重复写入不创建重复行。 | Repository + 内存 Drift | 无 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `device.product-history.connection.records-confirmed-known-product` | ONE 确认连接后记录产品历史及绑定，并保存能力版本 1。 | Flow + Registry fake + 内存 Drift | 无 | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.product-history.connection.records-confirmed-mio-product` | 模拟确认 MIO Profile 时记录 MIO 产品历史与版本 1 绑定。 | Flow + Registry fake + 内存 Drift | 无 | ✅ | 同上 |
| `device.binding.prerelease-v15.restores-missing-capability-column` | 未发布的旧 v15 开发库缺少能力版本字段时，打开后补列并保留绑定，版本为空。 | 真实 SQLite 文件 | 无 | ✅ | `test/core/database/v15_device_capability_migration_test.dart` |
| `device.binding.prerelease-v15.repairs-duplicate-logical-identities-before-indexing` | 已标记 v15 但在唯一索引创建前写入重复逻辑设备 ID 的开发库，打开时保留最近绑定，将较旧行降级为 legacy，再建立索引；用户库初始化不得失败。 | 真实 SQLite 文件 | 无 | ✅ | 同上 |

### 2.4 产品连接上限

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `core.bluetooth.connection-registry.product-group.rejects-concurrent-profiles` | 同一产品的不同 Profile 并发连接时，第二个预约被拒绝，不创建第二个 Manager。 | Registry + fake discovery / manager | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.product-group.disconnect-releases-other-profile` | 同产品第一台断开后释放配额，另一 Profile 的设备可以连接。 | 同上 | 无 | ✅ | 同上 |

### 2.5 后续接入

当前未分区的仓储与远端同步已拒绝显式的 MIO 作用域；这只是过渡保护，不表示配置隔离已完成。

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `controller.config.mio-storage.rejects-unscoped-repository` | 本地仓储尚未按设备隔离时，拒绝以 MIO 作用域创建，不能读取或修改 ONE 配置。 | Repository + 内存 Drift | 无 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.mio-sync.rejects-unscoped-backend` | 远端接口和 outbox 尚无作用域时拒绝 MIO 同步，不请求网络或修改 ONE 配置。 | Sync coordinator + 内存 Drift | 无 | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.prerelease-v15.assigns-legacy-data-to-one` | 未发布的旧 v15 库补充作用域字段时，波形、常用槽位、目录状态和待上传快照均归属 ONE，原内容和引用保留。 | Migration + 真实 SQLite 文件 | 无 | ✅ | `test/core/database/v15_controller_scope_migration_test.dart` |
| `controller.output.target-switch.stops-previous-intensities` | 操作目标从 ONE 切换到 MIO 时，停止旧波形并清零两通道强度。 | Provider + 设备状态 fake | 无 | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.output.session-change.stops-previous-intensities` | 同一设备连接会话变化时，不延续旧会话播放和强度。 | 同上 | 无 | ✅ | 同上 |
| `controller.output.mio-target.rejects-one-presets` | MIO 配置尚未隔离时，不接受 ONE 的预设和强度，也不启动播放器。 | 同上 | 无 | ✅ | 同上 |
| `controller.output.offline-target.rejects-intensity` | ONE 设备不可输出时仍可选择预设，但不能开启强度或启动播放器。 | 同上 | 无 | ✅ | 同上 |
| `device.mio.confirmed-profile.exposes-single-channel` | 真实 MIO Profile 与输出映射确认后，从连接到能力发布验证单通道；目前 Profile 尚未注册。 | BLE + Device 集成 | 无 | ⬜ | 待新增 |
| `device.context.configuration.isolates-products` | Controller 接入配置作用域后，验证 ONE / MIO 的波形、槽位及同步数据隔离。 | Device + Controller 集成 | 无 | ⬜ | 待新增 |
| `device.context.offline.permits-config-only` | 页面接入上下文后，离线可查看编辑配置，“使用”和强度开关不可操作。 | Widget + Provider | 无 | ⬜ | 待新增 |
