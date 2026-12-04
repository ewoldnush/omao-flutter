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
| `device.capability.invalid-definition.rejects` | 空通道、重复通道和非正版本不能构造成能力。 | Domain | 无 | ✅ | 同上 |
| `device.capability.single-channel.excludes-unsupported` | 单通道能力只支持所声明的通道，不推断第二通道。 | Domain | 无 | ✅ | 同上 |
| `device.capability.create.copies-sorts-and-freezes-channels` | 工厂复制输入通道集合，按逻辑通道枚举顺序排序；输入随后改变或调用方修改返回列表均不得改变能力。 | Domain | 无 | ✅ | 同上 |
| `device.profile-facts.confirmed-resolves-current-profile-facts` | 已确认 ONE/MIO Profile 只经统一 Catalog 解析产品、能力与状态字段支持事实。 | Domain + Profile facts catalog | 无 | ✅ | `test/features/device/application/facts/device_profile_fact_catalog_test.dart` |
| `device.profile-facts.confirmed-rejects-legacy-and-unknown-profile` | binding-only 的旧 MIO Profile 与未知 Profile 不能作为当前已确认连接事实。 | 同上 | 无 | ✅ | 同上 |
| `device.profile-facts.binding-requires-exact-capability-version` | 离线 binding 只有携带精确支持的 capability version 时可恢复事实；缺失或不匹配版本不猜测当前能力。 | 同上 | 无 | ✅ | 同上 |
| `device.profile-facts.binding.rejects-unsupported-versions-for-all-profiles` | ONE、MIO 和旧版 MIO binding 仅接受版本 1，缺失、非正或其他版本均不解析。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.maps-valid-zero-values` | 电量和剩余分钟的零值是可用事实，不能误判为 pending。 | Domain + telemetry mapper | 无 | ✅ | `test/features/device/application/facts/device_telemetry_fact_mapper_test.dart` |
| `device.telemetry-facts.rejects-non-positive-source-revision` | Mapper 只接受 BLE 原样携带的正数源序号；零或负数不得生成可写入的遥测补丁。 | Domain + telemetry mapper | 无 | ✅ | 同上 |
| `device.telemetry-facts.limits.accept-maximum-and-reject-outside-range` | 电量 100 和剩余时间 60 分钟可用；小于零或超过各字段上限的值均映射为 outOfRange。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.null-values.report-malformed-input` | 显式 null 与缺失字段不同，两个字段均映射为 malformedValue。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.ignores-missing-supported-fields` | 支持的字段缺失时不产生遥测补丁，不以默认零值伪造状态。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.rejects-malformed-and-out-of-range-values` | Mapper 拒绝字符串数字及越界值，分别记录 malformedValue/outOfRange。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.rejects-non-int-numeric-values` | `double` 等非 `int` 数字不做自动转换，两个状态字段均归约为 malformedValue。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.prioritizes-transport-failure` | remainingTimeFailure 优先于同时存在的数值，归约为 transportReadFailed 并保留脱敏诊断。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.ignores-values-for-unsupported-fields` | Profile 不支持的状态字段不生成补丁，不能读取或解释 Map 中的同名值。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry-facts.ignores-unknown-and-invalid-failure-markers` | 未声明的 Map key 与空/非有效 remainingTimeFailure 标记不生成遥测补丁。 | 同上 | 无 | ✅ | 同上 |
| `device.telemetry.session.merges-and-removes-exact-session` | 合并同一连接的遥测补丁，删除时保留其他连接的事实。 | Provider | 无 | ✅ | `test/features/device/application/status/device_telemetry_store_test.dart` |
| `device.telemetry.store-atomically-copies-facts-with-field-revisions` | Store 的 immutable session record 必须同时持有 Facts 与每个字段 lastRevision；单个 patch 仅以一次 state 替换同时更新通过比较的字段及对应 revision，全部过期时不替换 state。removeExactSession/removeOlderSessions 必须删除整个 record，不能留下 revision 或 Facts 任一半边。 | TelemetryStore | 无 | ✅ | `test/features/device/application/status/device_telemetry_store_test.dart` |
| `device.telemetry.scope-mismatch-cannot-write-or-remove-facts` | 当前 scope 以对象身份隔离；旧或错误 scope 的 patch 与 exact-session 删除均必须 no-op，且不得替换 Store state 或清除当前 scope Facts。 | TelemetryStore | 无 | ✅ | 同上 |
| `device.telemetry.runtime-scope-switch-clears-records-and-rejects-old-callbacks` | 账号切换、Coordinator 销毁或非完整 Registry 替换必须在旧 token 仍有效时先关闭全部旧 subscription、revoke 已有 lease，并调用 scope 级终止以覆盖准入前/尚无 lease 的 journal；随后请求精确断开旧 physical session，之后才使 token 失效、清空 telemetry Facts/revision 并绑定新的 Registry current scope。scope 级终止后的旧 attempt 即使迟到建立 physical session，也必须 delivery-terminal、不得新建 journal 或激活；新连接入口携带旧 token 必须直接拒绝。旧 delta、journal replay、Mapper continuation 和延迟 remove 均携带旧 token/lease，只能 no-op，不能写入或删除新 scope 的同 ID/session record。 | Device composition + Registry/TelemetryStore fake | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart`（准入前 pending attempt 的 scope tombstone、迟到 connect 取消与新 scope 绑定）；`test/features/device/application/connection/device_connection_orchestrator_test.dart`（销毁 revoke/terminate/精确断连、旧 delta 不确认）；`test/features/device/application/status/device_telemetry_store_test.dart`（重绑清空、旧 scope 写删隔离）。Mapper 为同步纯映射，无异步 continuation。 |
| `device.telemetry.scope-tombstone-is-bounded` | scope 终止仅保留当刻 pending 的连接 attempt；每个 attempt 在取消/终态或既有 BLE deadline 到达时恰好移除一次，最后一个移除即释放 tombstone 对旧 token 的引用。仍存活的旧 physical session 只保留 deliveryTerminal 位。切换 current scope 后，旧 token 的新建连接直接拒绝；迟到平台回调只能清理，不能重建 journal。 | Registry fake + controllable deadlines | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `device.telemetry.runtime-scope-token-is-unique-and-composition-issued` | composition internal library 每次签发 scope token 都必须得到不相同的对象（不得使用 `const` 或值规范化）；仅该 library 及其 `part` 可调用私有签发/构造入口。Coordinator、Store 等跨 library 使用方只能接收和以 `identical` 比较 token，不能构造它，也不存在可由 Feature 直接 import 的公开签发 API。 | Device composition boundary | 无 | ✅ | `test/features/device/application/composition/device_runtime_scope_token_test.dart` |
| `device.telemetry.registry-handoff-preserves-scope-and-revision` | 若 Registry 重建要保留存活 physical session，必须移交同一 scope token、sourceRevision 计数器、全部未确认 journal 与 current delivery lease；移交原子使旧 lease 失效并签发新 lease，新 Coordinator 重订阅后重放未确认 revision。旧 subscription 已排队 event/continuation 在写 Store 前必须被 `isCurrentTelemetryDeliveryLease` 拒绝。缺任一移交项时必须终止旧 session 并走 scope 清空，不能从 revision 1 覆盖/被旧 revision 拒绝。 | Registry handoff + Coordinator/TelemetryStore fake | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart`（journal/lease transfer/replay）；`test/features/device/application/connection/device_connection_orchestrator_test.dart`（真实 Coordinator invalidate/rebuild 后同 scope 接管）。缺失 handoff 时的 scope 终止由 `device.telemetry.runtime-scope-disposal-revokes-delivery-and-rejects-late-deltas` 覆盖。 |
| `device.telemetry.session.purges-older-sessions` | Store 清理指定逻辑设备所有较旧 session 的 Facts，保留当前及更新 session、其他设备 Facts；重复清理保持同一状态。 | Provider | 无 | ✅ | 同上 |
| `device.telemetry.session.replacement-purges-older-sessions` | 更大 session 的 confirmed 成功替换同一逻辑设备 Catalog 条目时，Coordinator 必须调用 Store 清理该 ID 所有更小 session 的 Facts，不等待旧 disconnected；Catalog 提交失败不得清理，旧 session 随后的迟到断开必须幂等。 | Coordinator + RuntimeCatalog/TelemetryStore fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart`（成功 replacement 后清理、旧 delta/断开不重建）。RuntimeStore 是同步不可失败的内存状态替换；清理严格位于 replace 后和 committed exact-session 校验后，故不存在可注入的“提交异常后继续清理”执行路径。 |
| `device.telemetry.delivery-lease-preserves-scope-and-source-revision` | Coordinator 只能通过当前 delivery lease 的 `openSubscription(onDelta:)` 消费含相同 scope、exact session、正数 sourceRevision 与不可变 delta Map 的事件；不得从 `watchConnections()` 快照或累计 deviceInfo Map 生成 revision。scope/lease 不匹配、旧 scope 的迟到 confirmed 或已失效 lease 均不得激活、注册回调、确认或写 Store。重放必须保留原 revision；同 session 乱序 delta 交给 Store 按字段序号收敛，旧/未知/已断开 session delta 不得创建 Facts 或影响连接状态。 | Coordinator + Registry lease/TelemetryStore fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart`（scope、lease、乱序、未知与 replacement 后旧 session）；`test/core/bluetooth/ble_connection_registry_test.dart`（不可变 delta 与 replay revision）。 |
| `device.telemetry.delivery-journal-replays-unacknowledged-revisions` | BLE 在 Catalog 提交前只产生一次 telemetry delta 时，Store 可先因无 exact session 丢弃它；Registry 必须按原 session/revision 在成功 activation 后重放，且不得在 admission gate 内重入 Store。`openSubscription(onDelta:)` 必须在返回前注册回调、返回后才允许首个 replay/live delta，不能依赖 broadcast Stream 的后续 `listen`。每个 revision 仅在 Mapper → Store 同步处理后才可确认；subscription 关闭、异常与重建期间产生的未确认 revision 必须由同一 lease 重放，不能因“已激活”释放 journal。重放后可创建 Facts；准入失败、取消或物理终止时不得重放给后续同 logical ID session。 | Coordinator + Registry delivery journal/TelemetryStore fake | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` + `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.telemetry.catalog-removal-revokes-old-lease-and-journal` | Catalog 因精确断开或更大 session 替换而取消旧 session 写入资格时，Coordinator 必须在清理旧 Store Facts 前 revoke 旧 lease；Registry 必须关闭其 subscription、使已排队 callback/continuation 失效并释放该 exact session 全部未确认 journal，即使旧物理连接尚未终止。revoke 不得影响新 session、不得断开物理连接，但必须将旧 exact session 标记为 delivery-terminal：其后 delta 直接丢弃、不再建 journal，activation 返回 `deliveryRevoked`，旧 lease 的 open/ack 均须失败。 | Coordinator + Registry lease/TelemetryStore fake | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` + `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.status.battery.delivers-initial-and-live-readings` | BLE Manager 在 Registry 订阅前完成的首次电量读取，以及会话准入后的通知更新，均可通过同一逻辑设备的公开状态读取。 | Device 状态 + Registry + 可控 Manager | 无 | 🟡（待运行） | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.status.resolver.reports-session-unavailable` | 缺少设备或连接未就绪时返回对应不可用原因。 | Domain | 无 | ✅ | `test/features/device/application/status/device_status_resolver_test.dart` |
| `device.status.resolver.projects-supported-observations` | 投影未观察、不可用、有效值和读取失败状态。 | Domain | 无 | ✅ | 同上 |
| `device.status.resolver.unready-session.hides-observations-for-both-fields` | 缺少设备或处于任一非 ready 状态时，两个字段均返回对应不可用原因，不泄露已有观测。 | Domain | 无 | ✅ | 同上 |
| `device.status.resolver.unsupported-fields.override-existing-observations` | 字段不受支持时，即使存在可用值或读取失败观测，仍返回 unsupported。 | Domain | 无 | ✅ | 同上 |
| `device.status.resolver.read-failures.preserve-reason-for-each-field` | 两个字段的三种读取失败原因均原样投影，内部诊断不进入公开结果。 | Domain | 无 | ✅ | 同上 |
| `device.status.resolver.partial-observation.keeps-other-field-unobserved` | 一个受支持字段尚未观察时保持 notObserved，另一字段的零值仍为 available。 | Domain | 无 | ✅ | 同上 |
| `device.status.session.replacement-isolates-observations` | 状态 Provider 在连接会话替换后只读取新会话事实，旧会话迟到更新不影响结果，断开后返回 deviceMissing。 | Provider + runtime/telemetry store | 无 | ✅ | `test/features/device/application/status/device_status_session_test.dart` |
| `device.status.remaining-time.reports-value-pending-and-read-failure` | 通用 Device 状态快照必须为 `remainingTime` 返回分钟值；缺失设备、未收到首个遥测值及 BLE 读取失败均返回统一的类型化状态，不让调用方读取原始 telemetry map。 | Provider + RuntimeCatalog/TelemetryStore fake | 无 | ✅ | `test/features/device/application/status/device_status_session_test.dart` |
| `device.connection-facts.exposes-explicit-and-ready-devices` | Device 公开连接事实按稳定逻辑 ID 返回精确设备及 ready 输出设备列表；不维护或投影跨 Feature 的全局当前设备。 | Provider + RuntimeCatalog fake | 无 | ✅ | `test/features/device/application/connection/device_runtime_catalog_test.dart` |
| `device.runtime-catalog.exposes-sorted-read-only-snapshots` | 运行时设备目录只投影连接会话、状态、展示名、输出可用性和产品；设备按逻辑 ID 排序，ready 输出列表完成过滤，按 ID 查询不触发额外链路且返回列表不可修改。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.runtime-catalog.availability-projects-runtime-and-terminal` | Catalog 对当前目录项返回 `available(runtime)`；目录移除后在 TTL 内返回最近终态的原因与 exact session；无条目或终态时返回不带 session 的 `unknown`。 | Provider + RuntimeStore/clock fake | 无 | ✅ | `test/features/device/application/connection/device_runtime_catalog_test.dart` |
| `device.control.current-target.rejects-unavailable` | 控制命令入口在没有可用当前 target 时不访问控制域，并返回包含类型化不可用原因的拒绝结果。 | Application / Domain | 无 | ✅ | 同上 |
| `device.control.current-target.routes-available-target` | 控制命令入口对可用目标必须原样转交该逻辑设备 ID 与连接代次及控制意图，不能退化为全局或首个连接 target。 | Application / Domain fake | 无 | ✅ | 同上 |
| `device.resonance-control.unavailable-target.rejects-commands` | Resonance 面向 Device 的控制门面在当前 target 不可用时拒绝同步共鸣及双通道强度命令，不改变共鸣状态、不签发 grant，也不发送输出。 | Provider + Device actions fake | 无 | ✅ | `test/features/resonance/application/resonance_device_control_test.dart` |
| `device.feature-code.does-not-construct-device-control-targets` | Controller、Resonance、Story 只能消费 `DeviceTargetAvailable.target`，不得按逻辑设备 ID 与 session 自行构造 `DeviceSignalControlTarget`。 | 静态依赖契约 | 无 | ✅ | 同上 |
| `device.connection.invalid-session.rejects-before-runtime-publication` | 空逻辑设备 ID 或非正 `connectionSessionId` 必须在 Runtime reducer 准入边界被拒绝；不得发布 RuntimeCatalog、target 或 grant。 | Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.connection-contracts.keep-managed-handles-internal` | Device 面向 Feature 的连接快照和产品运行时集合不得公开 `BleManagedConnection` 或原始连接集合；只可发布逻辑 ID、session、产品和展示标量。 | Static dependency contract | 无 | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |
| `device.runtime-contracts.removes-global-current-selection` | Device Runtime store、reducer 与编排器不得恢复全局当前设备 ID、选择事件或选择动作；Feature 的局部操作目标不能重新成为运行时连接事实。 | Static dependency contract | 无 | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |
| `device.product-id.storage-code.round-trips` | 每个已知产品的稳定存储编码可逆解析，未知产品编码不被伪造为已知产品。 | Domain | 无 | ✅ | `test/features/device/domain/models/omao_product_id_test.dart` |
| `device.configuration-scope.mapping.resolves-one-to-one` | Device 内部唯一映射为 ONE/MIO 分别派生不同的配置 Scope。 | Domain | 无 | ✅ | `test/features/device/domain/models/configuration_scope_test.dart` |
| `device.configuration-scope.storage-code.parses-known-and-rejects-unknown` | 已知 Scope 编码可解析（允许边界空白），未知编码返回空或由严格解析拒绝。 | Domain | 无 | ✅ | 同上 |

### 2.2 设备上下文与连接投影

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.context.binding.rejects-unconfirmed-capabilities` | 缺失、停用、legacy、未知 Profile 和未知能力版本的绑定返回明确不可用原因。 | Provider + 绑定 fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.context.binding.rejects-untrusted-identity-and-capability` | 缺失或停用 binding、未确认身份、未知 Profile、缺失或不支持的能力版本分别返回对应原因。 | Provider + 绑定 fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.context.binding.restores-confirmed-product-scope` | 离线确认的 MIO binding 恢复 MIO 产品、作用域、缓存来源及单 vibration 能力。 | Provider + 绑定 fake | 无 | ✅ | 同上 |
| `device.context.confirmed-connection.overrides-stale-binding` | ready 已确认连接优先于过期 binding，返回当前产品、作用域和在线能力来源。 | Provider + 连接及绑定 fake | 无 | ✅ | 同上 |
| `device.context.conflicting-connections.rejects-product-facts` | 同产品出现多个活跃连接时返回冲突原因，不生成可用上下文。 | Provider + 连接 fake | 无 | ✅ | 同上 |
| `device.context.legacy-entry-without-facts-does-not-grant-context` | 迁移期遗留 RuntimeEntry 若没有冻结 Profile facts，不得从快照或设备名称推断能力；仅按离线 binding 规则投影。 | Provider + Runtime/绑定 fake | 无 | ✅ | 同上 |
| `device.context.available-derives-scope-and-preserves-facts` | 可用上下文保留同一可信来源的产品、能力和来源，并仅从产品派生 Scope。 | Domain | 无 | ✅ | `test/features/device/domain/models/device_context_test.dart` |
| `device.context.available-exposes-confirmed-facts` | 已确认连接来源的可用上下文保留 ONE 产品、双通道能力和 `confirmedConnection` 来源。 | Domain | 无 | ✅ | 同上 |
| `device.context.unavailable-exposes-only-a-typed-reason` | 不可用上下文只公开逻辑设备 ID 和类型化原因，不形成包含能力或 Scope 的半成品分支。 | Domain | 无 | ✅ | 同上 |
| `device.context.mio-binding.restores-vibration-only` | 已确认的 MIO 绑定在离线时恢复 vibration 能力与 MIO 作用域，不能输出。 | Provider + 绑定 fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.context.persisted-binding.restores-offline-capability` | 从真实仓储写入的绑定读回 ONE 的缓存能力和作用域，离线不可输出。 | Provider + Repository + 内存 Drift | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.context.stale-binding.keeps-confirmed-session` | 离线绑定读取尚未完成时设备完成连接，迟到的旧绑定结果不得覆盖当前确认的能力及会话。 | Provider + 可控异步结果 | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.context.connection.transitions-between-cache-and-session` | 离线绑定、确认连接和重连之间切换能力来源；只有 ready 且可输出的会话开放输出，旧绑定版本不能恢复能力。 | Provider + Registry snapshot fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.runtime.projects-multi-product-state` | ONE 与 MIO 的 RuntimeCatalog 条目及遥测互不干扰；确认的 MIO Profile 仅投影 vibration 能力和独立作用域。 | Provider + RuntimeCatalog/TelemetryStore fake | 无 | ✅ | `test/features/device/application/device_configuration_scope_integration_test.dart` |
| `device.runtime.projects-ble-lifecycle` | BLE 生命周期只在 BLE→RuntimeCoordinator 边界归约；Feature 不暴露 BLE enum。 | Coordinator mapper + Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.runtime.confirmed.replaces-newer-session` | 运行时归约器只接受 reconnecting 会话的严格更新代次；迟到旧 session，或 ready/disconnecting 会话上的更大 session confirmed，均不得覆盖当前快照。 | Domain / Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.runtime.confirmed.requires-new-registry-session` | 主动断开后，新的 BLE manager 可以从内部 transport session `1` 重新计数，但 Device 只接受 Registry 签发的更大对外 session；与终态相等或更小的 confirmed 必须保留终态，只有更大 session 才能恢复 ready。 | Domain / Runtime reducer | 无 | ✅ | 同上 |
| `device.runtime.updated.requires-exact-session` | 运行时状态更新必须匹配精确逻辑设备与连接代次，不能由旧 session 改写当前连接事实。 | 同上 | 无 | ✅ | 同上 |
| `device.runtime.updated.ignores-unchanged-connection-facts` | 同一 exact session 的 `connectionState`、展示名与输出可用性均未改变时，Reducer 必须返回同一 state 实例，不通知 RuntimeStore 消费者；Registry 的遥测重发不得形成运行时连接刷新。 | Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.context.runtime-source.ignores-unrelated-device-updates` | Context 内部最小运行时投影只在目标 session/冻结 Profile facts 或同产品已准入数量改变时失效；另一产品设备的 snapshot 更新不得令目标 `deviceContextProvider` 重算或进入 loading。 | Provider projection | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.runtime.catalog-never-stores-offline-or-connecting` | confirmed 必须固定创建 ready 条目；状态更新仅接受 ready/reconnecting/disconnecting。offline 或 connecting 非法状态输入不得进入 Catalog。BLE 的 disconnected/failure 到精确 disconnected 事件的映射另由编排器契约覆盖。 | Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.runtime.disconnected.ignores-stale-session` | 更大 session 已确认后，较旧 session 的迟到 disconnected 不得删除当前 Catalog 条目。 | Domain / Runtime reducer | 无 | ✅ | 同上 |
| `device.runtime.terminal.retains-until-ttl-expiry` | 精确断开记录终态 reason，并在 5 分钟边界前保留、到达边界时过期。 | Domain / Runtime reducer | 无 | ✅ | 同上 |
| `device.runtime.terminal.cap-evicts-oldest-entry` | 终态 fence 最多保留 64 条，超出时按最早终止时间确定性淘汰。 | Domain / Runtime reducer | 无 | ✅ | 同上 |
| `device.detail.aggregates-explicit-device-facts` | 指定逻辑设备的详情聚合 context、轻量 runtime、强类型 status 与精确 target；设备离开目录后 runtime 为空且 target 明确为 deviceMissing，不能回退到其他设备。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.product-conflict-fences-output-before-catalog-publish` | 正常 admission reservation 应阻止同产品冲突；若防御性 Catalog next state 仍出现冲突，Coordinator 必须先对该产品全部冲突 exact session 调用 Manager conflict fence。断言所有旧 grant 先变为 `revoked(productConflict)`、后续 submit 被拒绝且停止已启动，之后才发布使 target 返回 `productConflict` 的 Catalog 快照。冲突解除时必须先发布无冲突快照再**仅调用一次** `active: false`；若 stop pending，Manager 在该次 stop 成功 completion 自动复核并解 fence，不得要求 Coordinator 重试。旧 grant 不得复活；停止失败仍保持 `safetyStopFailed` 锁，重新进入冲突则覆盖待解除期望。 | Coordinator + Reducer + Manager controllable fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart`（冲突前围栏、无冲突发布后一次释放、历史冲突 exact session 不遗留）；`test/features/device/application/control/device_control_manager_test.dart`（grant 撤销、pending stop、失败与重入） |
| `device.target.output-loss.revokes-grant` | 当前 target 由可用变不可用时，Manager 必须撤销该 exact-session grant；恢复后必须使用新 session，旧 grant 与输出句柄不得恢复。 | Provider + Manager/Runtime fake | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.target.uses-current-domain-snapshot-during-stream-attach` | ready 设备首次解析 target 时，输出域 StreamProvider 仍处于 loading 不能被误判为不可用；必须读取 Manager 的当前域快照，使首次强度操作可获得 exact-session target，后续变化仍由流驱动。 | Provider + Manager fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.target.output-domain.projects-stopping-separately-from-failure` | 输出域 `stopPending` 必须投影为短暂的 `outputStopping`；安全停止失败仍为不可恢复的 `outputUnavailable`，Controller 可以据此保留或清理本地选择。 | Pure projection | 无 | ✅ | 同上 |
| `device.runtime.blocks-conflicting-product-devices` | 同产品存在冲突连接时，产品入口与设备上下文均不授予能力和输出可用状态。 | Provider + RuntimeCatalog fake | 无 | ✅ | `test/features/device/application/connection/device_context_boundaries_test.dart` |
| `device.runtime.preserves-other-product-on-reconnect` | 一台设备重连或会话变化时，不改写另一产品的选择与连接投影。 | 同上 | 无 | ✅ | `test/features/device/application/device_configuration_scope_integration_test.dart` |
| `device.product-history.provider.reads-local-history-only` | 产品历史 provider 只读取当前账号本地成功连接记录，不推断在线连接、设备能力或输出 target。 | Provider + Repository fake | 无 | ✅ | `test/features/device/application/providers/device_product_history_providers_test.dart` |
| `device.history.read.accepts-empty-list-only-as-empty-history` | `GET /userDevices/me` 仅在成功码且 `data` 为 `[]` 时返回空历史/`hasEverConnected == false`；成功码配合 `null`、对象、字符串等非 List 必须抛 `DeviceHistoryProtocolException`，Provider 呈现 error，不能误判为空历史。 | DeviceHistoryRepository + HTTP fake | 无 | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.history.read.rejects-malformed-items-without-filtering` | 成功 `data` List 中出现非对象、缺失/非法 `id`、空 `deviceSn`、非法 count 或无法解析的已出现时间字段时，整份读取失败为协议错误；不得 `whereType` 过滤后继续作剧情准入判断。 | DeviceHistoryRepository + HTTP fake | 无 | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.history.write.never-falls-back-on-generic-failure` | 携带 `logicalDeviceId` / `platformDeviceId` 的审计写入遇到任意 HTTP 4xx/5xx、网络/超时、409、429 或任意普通业务失败 code 时只发送一次完整请求；不得删除扩展字段重试。 | DeviceHistoryRepository + HTTP fake | 无 | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.history.write.falls-back-only-on-explicit-unapplied-field-rejection` | 仅当服务端精确返回 `unsupported_request_fields`、非空且仅含本次扩展字段的 `unsupportedFields`、以及 `requestApplied:false` 时，才以同一 `Idempotency-Key` 删除已列字段并重试一次；其余形状或第二次失败均不得再重试。 | DeviceHistoryRepository + HTTP fake | 无 | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.history.write.reuses-idempotency-key-for-compatible-retry` | 每次已确认连接写入生成独立随机 `connectionEventId`；完整请求与允许的一次降级必须使用同一 `Idempotency-Key`，新的确认连接使用新 key。客户端不得发送 `connectionCount`、`firstConnectionAt`、`lastConnectionAt` 或本地时间；服务端重复该 key 的响应不得重复累加连接次数，并以服务端提交时间归约审计时间。 | DeviceHistoryRepository + HTTP fake | 无 | ✅ | `test/features/device/data/device_history_repository_test.dart` |
| `device.connection-orchestration.anonymous-session.ignores-discovery` | 未建立账号 session 时，通用 Device 编排不得创建扫描订阅、调用 BLE Registry 或遗留候选/操作状态。 | Provider + SessionLifecycle | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-actions.anonymous-session-keeps-public-operation-idle` | Feature 经 `deviceConnectionActionsProvider` 发起扫描但没有账号会话时，对外 `deviceConnectionOperationStateProvider` 保持 `DeviceConnectionIdle`。 | Provider + SessionLifecycle | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-restart.stops-previous-and-invalidates-candidates` | 新扫描先停止上一次 Registry 扫描，清空候选并令旧候选引用失效；对外重新发布 discovering。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-publishes-safe-candidate-snapshot` | 启动扫描公开 `DeviceDiscovering`；候选仅投影展示名、RSSI 和当前扫描会话生成的引用。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.discovery.candidate-lists.are-immutable-snapshots` | 扫描和候选选择状态均复制输入列表；原列表修改和调用方增删均不能改变已发布快照。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-completed-without-candidates-publishes-completion` | Registry 正常结束且候选为空时，Coordinator 必须清理扫描中状态并公开 `DeviceDiscoveryCompleted(noCandidates)`，使业务层可观察本次扫描已结束。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-operation-state.forwards-ble-completion-to-business` | BLE 正常结束后，业务订阅的 `deviceConnectionOperationStateProvider` 必须依次观察到初始 Idle、扫描中及 `DeviceDiscoveryCompleted(noCandidates)`，不依赖 BLE stream 的 `onDone`。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-completed-one-candidate-connects-immediately` | Registry 正常结束且仅保留一个候选时，Coordinator 必须跳过自动连接延迟、立即消费该候选并进入 connecting。 | Provider + controllable Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-completed-many-candidates-requires-selection` | Registry 正常结束且有多个候选时，Coordinator 必须保留候选引用并公开候选选择状态，不得自动连接。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.stop-discovery-returns-to-idle` | 业务主动停止扫描时，Coordinator 必须停止 Registry 扫描、清理 transient 候选状态并回到 Idle，不将取消伪造为扫描完成。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.multiple-candidates.require-selection` | 多候选按信号强度稳定排序后，公开 `DeviceCandidateSelectionRequired`，页面只能从该分支候选取得连接引用。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.discovery-error.clears-candidates-and-fails` | 扫描底层报错后停止 Registry 扫描、清空候选和引用，并以 `DeviceConnectionFailed(scanFailed)` 发布失败状态。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.connect.consumes-ref-and-hides-it` | 使用有效候选引用开始连接时立即消费引用、停止候选公开，并只以不含 ref 的 `DeviceConnectionAttempt(displayName)` 发布连接中；重复使用旧引用不再请求 BLE。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.connect.rejects-unsupported-profile-before-admission` | BLE 已确认连接但 Catalog 不支持其 Profile 时，Coordinator 以该连接的 exact session 请求断开并发布 `unsupportedProfile`，不进入连接准入或运行时写入。 | Provider + Registry fake | 无 | ✅ | 同上 |
| `device.connection-admission.reservation.releases-only-exact-session` | 同一 logical device 的两个 pending session 均映射到同一产品占用逻辑设备；释放旧 session 后必须保留新 session reservation，随后释放新 session 才移除该设备占用。 | Application / admission ledger | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.admission.reservation-prevents-same-product-race` | 两个不同 logical device 的同产品连接同时完成 Profile 确认时，Coordinator 的 admission reservation 必须使其中至多一个通过并进入 RuntimeCatalog；另一个收到 `productConnectionLimitReached`，且取消、提交异常或精确断开会释放 reservation。 | Coordinator + Registry fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart`（第二同产品逻辑设备拒绝、首设备保留、候选精确断连）及同文件 `device.connection-admission.reservation.releases-only-exact-session`。Admission gate 从配额检查到 reservation 均为无 `await` 的同步临界区，Dart 单 isolate 不会在其间交错执行，故没有可挂起的竞态窗口。 |
| `device.connection-coordinator.confirmed-runtime.survives-persistence-failure` | 已确认且准入通过的连接先发布 RuntimeStore 与完成状态；binding、产品历史或设备历史的 best-effort 写入失败不得回滚 runtime 或伪造连接失败。 | Provider + Registry/Repository fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.confirmed-emitted-only-by-admission-commit` | 一个 exact session 的 `RuntimeConnectionConfirmed` 只能由准入提交产生一次；`watchConnections()` 的初始或重复快照只能更新已存在条目，不能重建 runtime、重复初始化 telemetry 或再次发布 completed。 | Coordinator + Registry fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.confirmed-conflict-fences-output-and-disconnects-exact-session` | 同一 exact session 再次 confirmed 但冻结 product 冲突时，Catalog 保持原冻结事实；Coordinator 关闭该 session 输出并仅请求该 session 断开。 | Coordinator + Manager/Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.confirmed-telemetry-conflict-fences-output-and-disconnects-exact-session` | 同一 exact session 再次 confirmed 且仅 telemetrySupport 不同时，Catalog 保持原冻结事实；Coordinator 关闭该 session 输出并仅请求该 session 断开。 | Coordinator + 可注入 Profile facts/Manager/Registry fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.recovery-admission-is-independent-from-discovery-operation` | 更大 ready session 的恢复替换必须构造内部 RecoveryAdmission，复用已接受的 productIntent 并走同一 admission gate；不得读取/消费候选 ref 或 `_DiscoverySession`，也不得发布 Connecting、Failed、Completed。 | Coordinator + Registry/Policy fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.recovery-admission-preserves-initial-product-intent` | 初次准入成功时，Catalog 内部 exact-session entry 必须冻结原始 productIntent（包括 null）；恢复替换必须从该 entry 读取并原样带入新 confirmed，继续按同一产品匹配规则准入。不得用当前 UI 参数、已确认 product 或 binding 猜测 intent；同 session 意图冲突不得改写原值。 | Coordinator + Reducer + Registry/Policy fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.recovery-replacement-requires-current-reconnecting` | 同 ID 更大 ready session 只有当前 Catalog session 为 reconnecting 时才可进入 RecoveryAdmission；当前为 ready 时视为漏报 reconnecting，当前为 disconnecting 时视为违背用户断连，二者都必须保留旧条目、精确断开新 session，且不得替换 Catalog、初始化遥测、恢复输出或发布 completed。 | Coordinator + Registry/Manager fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.recovery-admission-rechecks-replacement-fence-in-gate` | RecoveryAdmission 在外层观察后、进入 gate 前使旧 session 变为 disconnecting/终止、accepted key 被移除或 Registry 当前 active 不再匹配候选新 session 时，gate 必须返回 replacementNoLongerAllowed；不得登记 reservation/新 accepted key、发送 confirmed 或清理旧遥测，只能精确清理候选新 session。 | Coordinator + controllable Catalog/Registry fake | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart`（Registry current session、Runtime disconnecting，以及同步终态移除 accepted key 三个 gate 前窗口） |
| `device.connection-coordinator.recovery-exhausted.terminates-reconnecting-session-once` | 已接受 session 在 reconnecting 期间仍保留 runtime；该 session 从 Registry 消失时仅一次移除并记录 `recoveryExhausted`。 | Coordinator + Registry stream fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.maps-registry-terminal-reason-exactly` | Registry 在 exact session 从连接快照移除前发布终态原因；Coordinator 必须按同一 session 将 transportFailed、adapterUnavailable、linkLost、recoveryExhausted 等映射为 Device 终态，而不从缺失快照猜测。 | Coordinator + Registry terminal stream fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.connection-stream-error-safely-terminates-accepted-session` | `watchConnections()` 若违反契约发送 error，Coordinator 必须记录诊断、以 unknown 移除全部已准入 session 并发起 exact-session 断连请求，不能保留旧 ready runtime。 | Coordinator + Registry stream fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.recovery-replacement-keeps-new-session-after-late-old-disconnect` | session 4 reconnecting 被 session 5 准入替换后，迟到的 session 4 断开不得删除 session 5；Catalog 持续投影 session 5 ready。 | Coordinator + Registry stream fake | 无 | ✅ | 同上 |
| `device.runtime.confirmed.same-session-never-refreshes-facts` | 同一 exact session 重复 confirmed 只验证冻结事实；展示名、连接状态、输出可用性、产品、遥测支持和准入意图均不得被刷新或改写。 | Domain / Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.runtime.entry-keeps-snapshot-and-frozen-facts-together` | 更新连接状态时只替换该设备的 RuntimeEntry；快照与冻结的 Profile/准入事实仍由同一条目承载，兼容派生视图与条目一致。 | Domain / Runtime reducer | 无 | ✅ | `test/features/device/application/connection/device_runtime_reducer_test.dart` |
| `device.connection-coordinator.disconnect.terminates-exact-session-first` | 业务调用 disconnect 后，Coordinator 从 RuntimeStore 取得精确 session，先将该 runtime 发布为 `disconnecting` 以反馈用户断开意图，再终止 Manager 输出域并以 `userDisconnect` 请求 Registry 断开；stopFailed 不阻止请求断连，且不新增操作状态。 | Provider + Manager/Registry recording fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.disconnect.confirmed-termination-records-user-disconnected` | 主动断开请求完成前 runtime 仍可读；Registry 确认该 exact session 已终止后，Catalog 仅一次移除并记录原 session 的 `userDisconnected`。 | Coordinator + Manager/Registry stream fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.reconnects-after-user-disconnect-with-new-registry-session` | 主动断开终态已记录后重新扫描同一设备；新 BLE Manager 即使内部 transport session 从 `1` 重新计数，fake Registry 也必须提供更大的对外 session，Coordinator 才能完成 admission、恢复 RuntimeCatalog ready 并发布 `DeviceConnectionCompleted`，不得以 telemetryActivationFailed 主动断连。 | Coordinator + Registry stream fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.disconnect.nonblocking-termination-continues-registry` | `terminateTarget` 返回 stopped 或 alreadyInactive 时，Coordinator 同样继续向 Registry 请求断连；Registry 接受请求本身不得乐观删除 RuntimeStore。 | Provider + Manager/Registry recording fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.disconnect.registry-failure-keeps-runtime` | Registry 拒绝主动断连时，对外以错误完成，不伪造已断开事件，并恢复 RuntimeStore 原 session 的 ready/输出可用状态。 | Provider + Manager/Registry recording fake | 无 | ✅ | 同上 |
| `device.connection-coordinator.disconnect.missing-runtime-completes-without-side-effects` | 断开不存在于 RuntimeStore 的逻辑设备时按幂等 no-op 完成，不能调用 Manager 或 Registry，更不能按同 ID 影响潜在新 session。 | Provider + Manager/Registry recording fake | 无 | ✅ | 同上 |
| `device.connection-orchestration.multiple-candidates.await-selection` | 扫描同时发现多个候选时，Device 按信号强度排序、停止扫描并进入候选选择状态，不由 Controller 决定连接生命周期。 | Provider + Registry fake | 无 | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.connection-policy.empty-candidates.keeps-discovering` | 纯连接规则在空候选时保持扫描，并使用组合根规定的 2 秒默认自动连接延迟。 | Domain | 无 | ✅ | `test/features/device/application/connection/device_connection_policy_test.dart` |
| `device.connection-policy.completed-empty-candidates-completes` | 扫描正常结束且候选为空时，纯规则返回 `CompleteDiscovery(noCandidates)`，不再保持 scanning。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.admission.prioritizes-unconfirmed-identity` | 身份未确认时优先拒绝为 `identityUnconfirmed`，不泄露产品意图或连接配额结果。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.admission.rejects-incomplete-identity` | 即使 isConfirmed 为真，缺少逻辑 ID 或受支持产品仍必须以 `identityUnconfirmed` 拒绝。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.admission.prioritizes-product-mismatch` | 已确认身份但产品意图不匹配时，优先返回 `productMismatch`。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.admission.enforces-other-device-limit` | 同产品其他已提交或 pending 逻辑设备达到配额时拒绝新连接；同一逻辑设备重连不重复计数。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.admission.counts-pending-reservations` | 未提交的 reservation 与已提交逻辑设备使用同一产品配额；pending 设备足额时拒绝新设备。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-policy.single-candidate.schedules-auto-connect` | 对由 Device 创建引用的唯一候选，规则返回该候选与 2 秒延迟的 `ScheduleAutoConnect`。 | Domain + Device candidate fixture | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-policy.multiple-candidates.requires-selection` | 多个规范化候选时规则返回 `RequireCandidateSelection`，不安排自动连接。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.unowned.grants-without-revocation` | target 没有 active owner 时，任意业务来源可直接获得输出授权，不撤销不存在的旧 owner。 | Domain / 仲裁规则 | 无 | ✅ | `test/features/device/application/control/device_output_arbitration_policy_test.dart` |
| `device.output-arbitration.interactive-owners.replace-each-other` | preset 与 resonance 可相互切换，且新授权必须要求撤销旧 grant。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.story.preempts-interactive-owner` | Story 请求可抢占 preset 或 resonance，并要求先撤销原 owner。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.story.rejects-interactive-preemption` | Story 持有输出时，preset 与 resonance 不能在 Story 释放前抢占，返回 policyRejected。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.story.renews-with-revocation` | Story 自身重新取得授权时仍撤销旧 grant，确保 exact target 只有一份有效授权。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.unsafe-states-reject-deterministically` | safety-stop failed、target unavailable 与 cleanup pending 均以对应类型化原因稳定拒绝，不让 owner 规则绕过安全状态。 | 同上 | 无 | ✅ | 同上 |
| `device.output-arbitration.product-conflict.rejects-target-unavailable` | productConflict fence 存在时，Policy 以 targetUnavailable 拒绝请求，不能隐式签发或交接 grant。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.issues-grant-and-release-ends-idle` | ready target 获得 grant 后可提交帧；主动 release 成功后状态直接收敛到 idle，旧 grant 不能再次提交。 | Application + recording adapter | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.output-api.exposes-cancellable-request-only` | 对业务公开的 Device 输出接口只保留 `requestOutput`；不得残留 `acquireOutput` 或 `FutureDeviceOutputRequest`，Manager 签发逻辑必须为私有实现。 | 静态 API 契约 | 无 | ✅ | 同上 |
| `device.output-api.removes-legacy-public-symbols-from-production-and-fakes` | 遍历全部生产 Dart 源码及 Controller、Resonance、Story 的输出 fake，确保不存在旧公开 `acquireOutput` 调用或 `FutureDeviceOutputRequest` 过渡类型。 | 静态 API 契约 | 无 | ✅ | 同上 |
| `device.output-actions.current-session.delegates-request-and-state` | Catalog 当前 exact session 的动作入口必须代理到 Manager 的可取消申请，并将同一 exact session 的初始控制状态回传给业务。 | ProviderContainer + recording adapter | 无 | ✅ | 同上 |
| `device.output-actions.stale-session.completes-rejected` | Catalog 已指向其他 session 时，旧 session 的申请以 `targetUnavailable` 立即完成，取消保持幂等终态。 | ProviderContainer | 无 | ✅ | 同上 |
| `device.output-actions.unavailable-session.completes-rejected` | Catalog 标记不可用且并非 `outputStopping` 时，申请必须立即以 `targetUnavailable` 完成。 | ProviderContainer | 无 | ✅ | 同上 |
| `device.output-actions.output-stopping.delegates-to-manager-request` | `outputStopping` 是可恢复交接态，Catalog adapter 不得提前拒绝；必须将 exact request 委托给 Manager。 | ProviderContainer + recording adapter | 无 | ✅ | 同上 |
| `device.output-session-state.projects-exact-manager-state` | session-addressed 状态 Provider 必须投影同一 exact target 的匹配 grant，不得映射到其他 session。 | ProviderContainer + recording adapter | 无 | ✅ | 同上 |
| `device.request.deduplicates-one-exact-session-and-owner` | 同一 owner、exact target 与 requestId 的重复申请返回同一可取消句柄，并且只产生一次授权结果。 | Application + recording adapter | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.request.story-wins-over-interactive-requests-in-one-batch` | 同一轮等待项中 Story 的优先级高于 preset/resonance；低优先级申请以 `policyRejected` 结束。 | 同上 | 无 | ✅ | 同上 |
| `device.request.latest-interactive-request-wins-in-one-batch` | preset 与 resonance 同优先级时，以到达 Device 的最新请求为唯一赢家。 | 同上 | 无 | ✅ | 同上 |
| `device.request.cancelled-while-stop-pending-never-gets-grant` | 用户取消处于 stop 等待中的申请后，Future 以 `cancelled` 完成；stop 后不得迟到签发 grant。 | 同上 | 可控 stop adapter | ✅ | 同上 |
| `device.request.handoff.late-story-replaces-interactive-before-grant` | 低优先级已开始 owner-preemption stop 时，晚到 Story 必须取代它；stop 完成后只能向 Story 签发 grant。 | 同上 | 可控 stop adapter | ✅ | 同上 |
| `device.request.handoff.latest-owner-request-replaces-waiting-request` | 同一 owner 在交接 stop 期间发起新意图时，仅最新 request 可获 grant；旧 request 以 `policyRejected` 结束。 | 同上 | 可控 stop adapter | ✅ | 同上 |
| `device.request.unavailable-target-completes-terminal-result` | exact target 尚未 ready/已不可用时，申请必须以 `outputDomainUnavailable` 完成；完成后取消返回幂等 `alreadyCompleted`，不得挂起。 | 同上 | 无 | ✅ | 同上 |
| `device.request.handoff.latest-interactive-replaces-waiting-request` | 交接 stop 期间到达的同优先级新请求必须取代旧等待项，旧项以 `policyRejected` 完成且不会短暂获 grant。 | 同上 | 可控 stop adapter | ✅ | 同上 |
| `device.request.handoff.stop-failure-completes-with-terminal-result` | owner-preemption safety stop 失败时，等待请求必须以 `safetyStopFailed` 完成，不得悬挂或继续签发。 | 同上 | failing stop adapter | ✅ | 同上 |
| `device.request.handoff.invalidation-completes-with-target-unavailable` | stop 等待中 exact session 失效时，Registry/Manager 必须使请求以 `targetUnavailable` 完成；迟到 adapter completion 不得复活 grant。 | 同上 | 可控 stop adapter + lifecycle event | ✅ | 同上 |
| `core.bluetooth.discovery.candidate.projects-product-from-matched-profile` | Core discovery 必须将已匹配的官方 BLE Profile 投影为候选产品归属，供 Device 协调器在业务 intent 范围内筛选；不向 Feature 暴露 profile 协议细节。 | Core BLE discovery + recording scanner | 无 | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.devices.profile-product-mapping.maps-supported-and-legacy-profiles` | ONE、MIO 当前 Profile 与 MIO 兼容 Profile 必须稳定映射到产品归属；未知 Profile 不得误归类。 | Core mapping | 无 | ✅ | `test/core/devices/profile_product_mapping_test.dart` |
| `device.connection-coordinator.product-intent-filters-before-discovery-policy` | 产品页发起 discovery 时，Coordinator 必须在交给纯数量 Policy 前，按候选的产品归属筛选；ONE intent 不得把 MIO 纳入“单设备自动连接/多设备选择”的计数。 | Device Coordinator + recording discovery | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-coordinator.product-intent-selects-only-matching-devices` | 同产品的多个候选仍须进入用户选择；其他产品候选不显示、也不影响该产品的候选数。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-coordinator.product-intent-completes-without-mismatched-device` | 目标产品范围内无候选、但扫描到其他产品时，必须以 noCandidates 完成，且不得自动连接其他产品。 | Device Coordinator + recording discovery/registry | 无 | ✅ | 同上 |
| `device.control-manager.story-owner-excludes-interactive-owner` | Story 持有 grant 时，Manager 拒绝 preset 等 interactive owner 的新授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.release-completes-on-stop-failure` | 主动 release 即使停止失败也正常完成，并将 target 保持在 revoked(safetyStopFailed)，禁止再次授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.release-completes-target-unavailable` | 主动 release 的 stop outcome 为 TargetUnavailable 时，Future 仍在 outcome 收敛后正常完成，target 最终投影为 unavailable；旧 grant 不可提交，且不得错误发布 idle 或恢复授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.handoff-projects-target-unavailable` | owner 交接的 stop outcome 为 TargetUnavailable 时，Manager 必须将该 exact target 投影为 unavailable，并以 targetUnavailable 拒绝新 owner；不得误写为 safetyStopFailed。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.rejects-explicit-unsupported-channel` | 已确认能力不包含的显式逻辑通道必须在派发前以 unsupportedChannel 拒绝。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.accepts-zero-placeholder-for-unsupported-channel` | 单马达设备的完整逻辑帧可携带缺失通道的零值占位（如 MIO 的 `swing: 0, vibration: n`）；仅缺失通道的非零值才以 unsupportedChannel 拒绝。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.owns-delay-and-duration-with-injected-clock` | Manager 以可控单调时钟延迟派发，将协议 delay 归零并将有限帧转换为剩余窗口；持续时间结束后停止输出而保留 grant 继续可用。 | Application + controllable clock/recording adapter | 无 | ✅ | 同上 |
| `device.control-manager.replacing-running-frame-stops-before-delayed-frame` | 用延迟新帧替换运行中帧时，旧输出必须先停止；新帧仅在其开始时刻派发。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.immediate-frame-refresh-does-not-safety-stop` | 连续、零延迟的运行中帧刷新直接替换最新输出，不能在每个刷新间插入 safety stop；否则与 200ms 发送节拍竞争会让外设只收到零帧。 | Application + recording adapter | 无 | ✅ | 同上 |
| `device.control-manager.superseded-started-write-failure-revokes-current-grant` | 同一 grant 的旧帧已开始写入、随后被新帧替换时，旧写失败仍必须发布 revoked(outputWriteFailed)、废弃该 grant 并经安全停止收敛；不得因 frame 已替换而继续沿用原 grant。 | Application + recording adapter | 无 | ✅ | 同上 |
| `device.control-manager.terminate.closes-gate-before-stop` | 主动断连先同步关闭 exact session 提交闸门并撤销状态；异步 stop 尚未完成时同 target 不能再次终止或继续使用旧授权。 | Application + 可控 stop adapter | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.terminate-all-sessions.stops-every-active-exact-session` | 会话终止时必须遍历每个 active exact session，通过 Device 控制域各执行一次 disconnectRequested 安全停止；任一设备不得替代或遗漏另一设备。 | Application + multi-target recording adapter | 无 | ✅ | 同上 |
| `device-output-participant.stops-sessions-before-disconnecting` | 会话终止 participant 必须先调用 Device 的全部 exact-session 安全停止；即使安全停止或扫描停止抛错，仍需继续物理断连。 | Session participant + callback fake | 无 | ✅ | `test/features/device/application/control/device_output_session_participant_test.dart` |
| `device.control-manager.dispose-registers-session-stop-before-dropping-slot` | Manager 销毁时必须在丢弃 exact-session 槽位前向 Registry 登记 sessionInvalidated stop；Adapter 完成由 Registry 收敛，不能因 Manager 已销毁而遗漏安全停止。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.stop-ticket.unifies-idle-release-handoff-and-termination` | `submitIdle`、release、owner 交接、主动断连与失效清理均须经 Registry `beginStop → operation/ticket → completeStop`；idle 必须以 `idleRequested` 发起，成功后保留 grant，release 以 `released` 发起且最终释放 grant。Started 与 AlreadyPending 都 await 同一 operation 的唯一最终 outcome；后到路径不得改写已有 operation 的原因或最初调用者的结果，匹配 ticket 的 stopped/targetUnavailable/safetyStopFailed 分别投影一致语义。 | Manager + Registry/Adapter fake | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.stop-ticket.completes-after-manager-disposed` | Manager 销毁后，已开始 stop 的 Adapter 仍通过 Registry 绑定 reporter 完成同一 ticket；重建 Manager 与既有 awaiter 必须观察同一 operation 的最终 outcome，不能重派 stop 或丢失 safetyStopFailed 锁。 | Manager rebuild + Registry/Adapter fake | 无 | ✅ | 同上 |
| `device.control-manager.rebuilt-pending-stop-rejects-grant-and-preserves-failure-lock` | Manager 在同一 exact session 重建后，Registry 仍为 pending stop 时拒绝新 grant；随后 stop 失败必须持续投影为 revoked(safetyStopFailed)，不能因重建重新授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.stop-ticket.physical-termination-finalizes-pending` | stop pending 时物理 exact session 终止，Registry 必须在销毁 Adapter/活动记录并发布终止前完成该 session 所有 operation：若 Adapter completion 尚未获接受，所有 awaiter 立即得到 TargetUnavailable；若 completion 已先获接受则保留原 outcome。终止后迟到 ticket 不得改写结果；已取得 operation 的晚到 awaitOutcome 在 stopOutcomeRetention 内仍返回同一已完成 outcome。 | StopRegistry + Manager/Registry lifecycle fake | 无 | ✅ | `test/core/bluetooth/ble_output_stop_registry_test.dart` |
| `device.control-manager.stop-ticket.output-invalidation-finalizes-pending` | exact target 在物理会话尚未终止前失效时，Registry 必须在移除 Router target 前使 pending stop 以 TargetUnavailable 收敛，同时保留 outputInvalidated 闸门阻止同 session 迟到 ready 复活。 | Core unit / StopRegistry | 无 | ✅ | 同上 |
| `core.bluetooth.output-stop-registry.failure-lock-persists-until-session-termination` | stop 失败后 Registry 必须按 exact session 保持 safetyStopFailed 锁，拒绝重派 stop；仅物理会话终止才能清锁，新 session 才能重新开始 stop。 | Core unit / StopRegistry | 无 | ✅ | 同上 |
| `core.bluetooth.output-stop-registry.timeout-locks-and-retains-terminal-outcome` | 可控 stop timeout 到达时，pending operation 必须收敛为 safetyStopFailed、锁住 exact session，并在 retention 期内保留类型化 outcome 与最初 reason。 | Core unit / StopRegistry + fake clock | 无 | ✅ | 同上 |
| `core.bluetooth.output-stop-registry.expired-outcome-rejects-late-await` | outcome tombstone 超过 retention 后，晚到 await 必须以不变式错误拒绝，不能重新挂起或重派 stop。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.terminate.ignores-unknown-or-old-session` | 未知或旧 session 的主动断连返回 alreadyInactive，不调用 stop，也不能操作同一逻辑设备的新 session。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.terminate.keeps-revoked-after-stop-failure` | stop adapter 失败后仍维持 revoked，并记录 safetyStopFailed，供 Coordinator 继续请求底层断连。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.lifecycle.invalidates-only-exact-session` | BLE 生命周期失效只撤销并停止对应 exact session；同逻辑设备的替换 session 保持可用。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.invalidated-session-rejects-acquire-as-target-unavailable` | 已收到 invalidated 的 exact session 必须以 `targetUnavailable` 拒绝新的授权申请，不能误报为仅缺少输出槽位的 `outputDomainUnavailable`。 | 同上 | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.rebuilt-invalidated-session-remains-unavailable` | Manager 重建后收到同一 exact target 的迟到 ready 时，Registry 持有的 outputInvalidated 闸门仍使其保持 unavailable；不得重新建立槽位或签发 grant。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.lifecycle.invalidated-session-never-revives-on-late-ready` | 同一 exact target 依次收到 ready、invalidated、迟到 ready 时，Registry 的 output-invalidated 闸门必须阻止重建槽位、恢复 `isOutputAvailable` 或签发 grant；只有更大 session 的新连接可再次授权。 | Application + Registry lifecycle fake | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.state.reports-unavailable-for-inactive-session` | `stateOf` 与 `watch` 对未知或已销毁的 exact session 都只返回 unavailable，不复用其他连接会话的控制状态。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.watch.linearizes-first-snapshot-before-change` | `watch` 的订阅注册、首个 idle 快照与随后的 revoked 状态在同一可重入 FIFO 中完成；订阅后立即发生的状态改变不得覆盖或越过首快照。 | Application / Manager serial executor | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.domain-watch.linearizes-first-snapshot-and-deduplicates` | `watchOutputDomain` 的注册、首个 ready 快照和输出域变为 unavailable 的变化使用同一 FIFO；相同 availability 不重复发送。 | Application / Manager serial executor | 无 | ✅ | 同上 |
| `device.control-manager.watch.allows-provider-relisten-after-disconnect` | 控制状态观察流必须支持并发观察以及所有观察者取消后的重新订阅；Provider 在断连/目标切换时不得触发 `Bad state: Stream has already been listened to`。 | Application / Manager observer boundary | 无 | ✅ | 同上 |
| `device.control-manager.watch.provider-rebuilds-after-external-disconnect` | Provider 正在观察时，关闭最后一个输出触发的 safety stop 必须安全发布 `transitioning → idle`；随后外设断连使目标从存在变为缺失、Provider 重新绑定时，StreamProvider 必须安全销毁并重订阅，不得产生 stream 二次监听或依赖图并发修改异常。 | Riverpod ProviderContainer + Manager observer boundary | 无 | ✅ | 同上 |
| `device.control-manager.domain-watch.allows-provider-relisten-after-disconnect` | output domain 观察流在断连导致的 Provider 重建中必须允许并发观察及取消后的重新订阅，且恢复订阅仍收到正确初始 availability。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.watch.delivers-atomic-initial-snapshot-and-revisions` | 新订阅必须先收到同一串行状态队列中的当前快照，再按严格递增 revision 收到 grant/revoke/unavailable；在订阅注册前后分别触发撤销或换 grant，都不得让旧 grant 漏掉失效状态。Provider 不得以 `stateOf()` 后再订阅实现。 | Application + controllable state dispatcher | 无 | ✅ | 同上 |
| `device.control-manager.watch.deduplicates-unchanged-control-state` | 对同一 exact session 重复施加相同控制围栏时，`watch` 只发布首次发生的状态变化，不重复发送相同 revoked 状态或虚增 revision。 | Application / Manager serial executor | 无 | ✅ | 同上 |
| `device.control-manager.product-conflict-clear-waits-for-pending-stop-once` | Catalog 解除冲突只调用一次 `active:false` 时，若 productConflict stop 尚 pending，Manager 必须记录解除期望；同一次 stop 成功 completion 后自动解除 fence 并恢复 idle，不得要求 Coordinator 重试。 | Application + controllable stop adapter | 无 | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `device.control-manager.product-conflict-reentry-keeps-pending-fence` | stop pending 期间已请求解除后又重新进入冲突时，新的 `active:true` 必须覆盖解除期望；该次 stop 成功后仍保留 productConflict fence，不得错误恢复授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.product-conflict-failed-stop-never-auto-unlocks` | stop pending 期间已请求解除但安全停止失败时，Manager 必须保持 revoked(safetyStopFailed) 锁；不得因 Catalog 已无冲突自动恢复 idle 或再次授权。 | 同上 | 无 | ✅ | 同上 |
| `device.control-manager.ready-without-adapter-keeps-target-unavailable` | Factory 未能为 Router 已失效的 target 创建 Adapter 时，Manager 不建立槽位，状态维持 unavailable，终止返回 alreadyInactive。 | Application + Adapter factory fake | 无 | ✅ | 同上 |
| `device.logical-output-adapter.factory-rejects-unready-target` | Router 未持有 exact ready session 时，Factory 不创建 Adapter，Manager 不得建立可控制槽位。 | Adapter + Router fake | 无 | ✅ | `test/features/device/application/control/device_logical_output_adapter_test.dart` |
| `device.logical-output-adapter.derives-capability-from-confirmed-profile` | Factory 仅以 Router 当前 exact target 的已确认 Profile 映射 Device 能力；MIO Profile 只暴露 vibration。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.rejects-unrecognized-confirmed-profile` | Router 虽 ready 但其已确认 Profile 不在 Device 事实目录时，Factory 不创建 Adapter。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.maps-frame-and-owner-to-router` | Adapter 将逻辑帧映射为 Core `DeviceSignal`，并把已决策 owner 映射为审计 `SignalSource` 后提交至 exact target。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.maps-all-owners-to-router-source` | preset、resonance、story 均映射为各自固定的 Core `SignalSource`；Adapter 不保存或仲裁 owner。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.idle-and-stop-use-exact-router-target` | idle 与 stop 均通过 `Router.stop` 停止同一个 exact target，不推断或复用其他会话。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.maps-router-rejection-to-target-unavailable` | Router 拒绝提交/停止时，Adapter 返回 targetUnavailable；停止结果收敛为 adapterFailed。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.skips-stale-dispatch-before-router-write` | 帧代次已失效时 Adapter 在 Router 写入前拒绝派发，不能让迟到任务重启旧输出窗口。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.reports-physical-write-failure-once` | Router 写入抛错时，Adapter 必须调用本次 dispatch 绑定的失败回调一次，使 Manager 关闭旧 grant 并进入安全停止收敛。 | 同上 | 无 | ✅ | 同上 |
| `device.logical-output-adapter.converts-router-exceptions-to-target-unavailable` | Router 停止抛出异常时 Adapter 不向 Manager 泄露异常并收敛为 targetUnavailable；普通帧物理写入异常则经本次 dispatch 的失败回调收敛，不篡改既已确定的 accepted。 | 同上 | 无 | ✅ | 同上 |

### 2.3 设备输出契约

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.output-contract.frame.preserves-logical-levels` | 输出帧复制逻辑通道强度、缺失通道按零读取且不允许调用方修改已提交帧。 | Domain | 无 | ✅ | `test/features/device/application/control/device_output_contract_test.dart` |
| `device.output-contract.frame.empty-levels-is-idle` | 空逻辑输出帧代表空闲，并为未给出的每个逻辑通道返回零。 | 同上 | 无 | ✅ | 同上 |
| `device.output-contract.submission.rejection-preserves-typed-status` | grant/output 的拒绝结果保留类型化状态和原因；accepted 不能构造为拒绝。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-catalog.exposes-read-only-projections` | 连接目录只暴露不可变 Device 投影、当前目标和可输出设备；Feature 不需要读取 `BleManagedConnection`。 | Application 契约 | 无 | ✅ | 同上 |
| `device.usage-context.no-selection-returns-typed-unavailable` | 无选中设备时，使用日志上下文返回类型化不可用结果，不伪造逻辑设备身份。 | Application 契约 | 无 | ✅ | 同上 |
| `device.usage-context.captures-selected-runtime-snapshot` | 使用日志上下文仅从已准入 Runtime 快照保留选中设备的逻辑 ID、产品、名称与 exact session；不再读取旧连接视图的 BLE 平台身份、序列号或遥测 Map。 | Application 契约 | 无 | ✅ | 同上 |
| `device.usage-context.reads-selected-runtime-instead-of-legacy-store` | 旧连接 Store 为空时，只要 RuntimeCatalog 存在当前选中 exact session，使用日志上下文仍必须返回该 Runtime 事实。 | Provider | 无 | ✅ | 同上 |
| `device.runtime-selection.requires-an-explicit-current-session` | Runtime 中即使存在其他已准入设备，未显式选中时只读业务接口不得回退到任一 ready 设备，必须返回 noSelectedDevice。 | Provider | 无 | ✅ | 同上 |
| `device.usage-context.selected-unready-runtime-is-typed` | 当前选中 session 处于 reconnecting 等非 ready 状态时，使用日志上下文必须保留 exact ID/session 并返回 connectionNotReady。 | Provider | 无 | ✅ | 同上 |
| `device.usage-context.selected-output-unavailable-is-typed` | 当前选中 ready session 的输出不可用时，使用日志上下文必须返回 outputUnavailable，不能伪装为可用。 | Provider | 无 | ✅ | 同上 |

<br>
<br>

### 2.4 设备绑定与升级

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.binding.save.persists-and-updates-capability-version` | Device binding 写入后可按逻辑设备读回能力版本；同一逻辑设备更新不创建重复有效绑定。 | Repository + 内存 Drift | 无 | ✅ | `test/features/device/data/device_binding_repository_test.dart` |
| `device.binding.save.replaces-same-product-only` | 写入同产品新 binding 时失活旧 binding，但 ONE 与 MIO 的有效 binding 相互保留。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.save.keeps-unknown-profiles-independent` | 未知 Profile 不推断产品归属，不会相互替换有效 binding。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.save.rejects-unconfirmed-identity` | 缺少逻辑设备 ID 或已确认 Profile 的 binding 在事务前被拒绝且不写库。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.write-token.protects-newer-binding` | 迟到 session 只能按自己的 write token 补偿；不得删除后续写入的 binding。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.save.failure-preserves-replaced-product` | 同产品替换写入失败时事务回滚，原有效 binding 保持可恢复。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.save.rejects-expired-write-lease` | 已失效的账号数据库写入租约拒绝 binding 写入，不污染当前用户库。 | 同上 | 无 | ✅ | 同上 |
| `device.binding.capability-version.persists-and-updates` | Controller 兼容仓储在迁移期间仍可写入并按逻辑设备更新 binding 能力版本。 | Repository + 内存 Drift | 无 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `device.product-history.connection.records-confirmed-known-product` | ONE 确认连接后记录产品历史及绑定，并保存能力版本 1。 | Flow + Registry fake + 内存 Drift | 无 | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.product-history.connection.records-confirmed-mio-product` | 模拟确认 MIO Profile 时记录 MIO 产品历史与版本 1 绑定。 | Flow + Registry fake + 内存 Drift | 无 | ✅ | 同上 |
| `device.logical-id.factory.canonicalizes-versioned-identity` | Registry 仅在 Profile 与 identity proof 确认后签发 `ldid:v1`；serial ID 必含 Profile namespace 与 base64url canonical serial，MAC 必规范为大写冒号格式，system identifier 保持字节内容后编码。空/非法 proof 或未知策略必须以 identityUnconfirmed 失败，不得退回名称、候选 ID 或随机 ID。 | BLE identity factory + Registry fake | 无 | ✅ | `test/core/bluetooth/ble_logical_device_id_factory_test.dart` |
| `device.logical-id.factory.applies-profile-declared-case-policy-only` | serial 默认大小写敏感；只有 Profile 明确声明 ASCII case-insensitive 时才转大写。不得进行通用 Unicode case fold，避免不同硬件 serial 合并。 | BLE identity factory | 无 | ✅ | 同上 |
| `device.binding.logical-id.migration-rekeys-only-verifiable-proofs` | 旧 binding 仅在保存 Profile ID 与可重新验证 canonical proof 时才可事务 rekey 并建立本地 alias；无 proof 的未版本化 ID 保留 legacy，不可用于离线回退/控制。映射碰撞且不可变事实不一致时标 migration conflict，不静默按最近时间合并或删除。 | Binding migration + 真实 SQLite | 无 | ✅ | `test/core/database/app_database_migration_test.dart`（canonical rekey、alias、collision audit）；`test/features/device/application/connection/device_context_boundaries_test.dart`（legacy 不授予离线 Context）。 |
| `device.binding.prerelease-v15.restores-missing-capability-column` | 未发布的旧 v15 开发库缺少能力版本字段时，打开后补列并保留绑定，版本为空。 | 真实 SQLite 文件 | 无 | ✅ | `test/core/database/v15_device_capability_migration_test.dart` |

### 2.5 产品连接上限

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `core.bluetooth.connection-registry.product-group.rejects-concurrent-profiles` | 同一产品的不同 Profile 并发连接时，第二个预约被拒绝，不创建第二个 Manager。 | Registry + fake discovery / manager | 无 | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.product-group.disconnect-releases-other-profile` | 同产品第一台断开后释放配额，另一 Profile 的设备可以连接。 | 同上 | 无 | ✅ | 同上 |

### 2.6 后续接入

Controller 配置已按 scope 隔离；MIO 仍仅开放 vibration，未适配的 swing 入口必须在 Repository 边界拒绝。

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `controller.config.mio-storage.starts-with-isolated-configuration` | MIO 仓库可创建且初始不读取 ONE 的波形或槽位；MIO 不返回 swing 数据。 | Repository + 内存 Drift | 无 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `device.storage.scope.dao.rejects-cross-scope-keyframes` | scope-bound DAO 不允许使用另一 scope 的 waveform ID 写入 keyframe。 | DAO + 内存 Drift | 无 | ✅ | `test/core/database/controller_dao_test.dart` |
| `controller.config.mio-sync.accepts-scope-bound-repository` | MIO 同步协调器只接受 MIO scope Repository，不再把 MIO 误判为未支持后访问 ONE。 | Repository + sync coordinator | 无 | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.repository.scope.is-exposed-to-callers` | Repository 对外暴露其绑定的 `ConfigurationScope`，ONE/MIO 实例不会混淆。 | Repository contract | 无 | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.config.mio-remote-swing.rejects-without-write` | MIO 收到 swing 远端快照时，在事务写入前拒绝，且不创建波形或同步状态。 | Repository + 内存 Drift | 无 | ✅ | 同上 |
| `controller.config.scope.isolates-writes-and-reset` | ONE 与 MIO 可分别写入 vibration；MIO 删除或 reset 不影响 ONE，且 reset 后 MIO 仅保存 vibration。 | Repository + 内存 Drift | 无 | ✅ | 同上 |
| `controller.config.mio-swing.rejects-local-write` | MIO 拒绝本地创建 swing 自定义波形，数据库不产生写入。 | Repository + 内存 Drift | 无 | ✅ | 同上 |
| `controller.config.mio-swing.rejects-catalog-write` | MIO 拒绝写入 swing 官方目录变更，数据库不产生写入。 | Repository + 内存 Drift | 无 | ✅ | 同上 |
| `controller.config.mio-sync.requests-scoped-vibration-only` | MIO 同步只请求 vibration，并在请求中携带 `scope=omao_mio`。 | Sync coordinator + fake API | 无 | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `device.storage.scope.prerelease-schema-repair.is-idempotent` | 未发布的旧 v15 库补充作用域字段后，波形、常用槽位、目录状态和待上传快照均归属 ONE；重复打开不重复迁移或丢失数据。 | Migration + 真实 SQLite 文件 | 无 | ✅ | `test/core/database/v15_controller_scope_migration_test.dart` |
| `device.storage.scope.migration.rebuilds-composite-constraints` | 从线上 v14 升级到 v15 时，重建 scope-aware 同步状态主键和目录主键；历史配置、槽位、keyframe 与同步状态归属 ONE，且无外键错误。 | Migration + 真实 SQLite 文件 | 无 | ✅ | 同上 |
| `device.storage.scope.isolates-schema-records` | 新 v15 数据库中 ONE 与 MIO 可使用相同 waveform key、相同 vibration 槽位坐标，并保存各自同步状态与目录状态。 | SQLite schema contract | 无 | ✅ | 同上 |
| `device.storage.scope.rejects-conflicts` | 同一 scope 的重复 key、槽位、同步状态或目录状态被拒绝；槽位不能跨 scope 引用波形。 | SQLite schema contract | 无 | ✅ | 同上 |
| `device.storage.scope.dao.isolates-custom-waveform-names` | 安装自定义波形名称索引后，ONE 与 MIO 同通道可保留同名波形；同一 scope 内重复名称仍被拒绝。 | DAO + 内存 Drift | 无 | ✅ | `test/core/database/controller_dao_test.dart` |
| `device.storage.scope.dao.isolates-catalog-and-sync-state` | ONE 与 MIO 的官方目录状态、revision、hash 及同步远端状态/待上传 hash 分别读写，互不覆盖。 | DAO + 内存 Drift | 无 | ✅ | 同上 |
| `device.storage.scope.repository.rejects-mio-swing-configuration` | MIO 不返回已存在的 swing 波形或槽位，并拒绝 swing 槽位写入、初始化和远端应用。 | Repository + 内存 Drift | 无 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.output.target-switch.stops-previous-intensities` | 操作目标从 ONE 切换到 MIO 时，停止旧波形并清零两通道强度。 | Provider + 设备状态 fake | 无 | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.output.session-change.stops-previous-intensities` | 同一设备连接会话变化时，不延续旧会话播放和强度。 | 同上 | 无 | ✅ | 同上 |
| `controller.output.mio-target.rejects-one-presets` | MIO 配置尚未隔离时，不接受 ONE 的预设和强度，也不启动播放器。 | 同上 | 无 | ✅ | 同上 |
| `controller.output.offline-target.rejects-intensity` | ONE 设备不可输出时仍可选择预设，但不能开启强度或启动播放器。 | 同上 | 无 | ✅ | 同上 |
| `controller.background.mio-target.blocks-overlay` | MIO 不能开启未适配的后台悬浮控制；从 ONE 切换到 MIO 时关闭悬浮窗。 | Provider + bridge fake | 无 | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.editor.offline-one.allows-supported-channel` | 已确认 ONE 的离线缓存允许进入受支持通道的编辑页面。 | Widget + Provider | 无 | ✅ | `test/features/controller/presentation/controller_editor_context_gate_test.dart` |
| `controller.editor.invalid-capability.blocks-access` | 设备能力不支持路由通道时拒绝进入编辑页。 | 同上 | 无 | ✅ | 同上 |
| `device.mio.output.grant-supports-single-channel` | 已确认 MIO Profile 的 grant 只接受 vibration；实际输出写向 `F320` 并按 MIO 强度帧编码，Story 抢占同一 session 时先写零强度安全帧。 | BLE + Device 集成 | Registry/Router/Transport fake | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` + `test/features/device/application/control/device_control_manager_test.dart` |
| `device.mio.output.replacement-rejects-stale-grant` | ONE 与 MIO 同时 ready 时各自写向所属 transport；MIO session 替换后旧 grant 的迟到帧必须拒绝，新 session 继续按 F320 编码，且不影响 ONE。 | BLE + Device 集成 | Router/Transport fake | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `device.context.configuration.isolates-products` | 已确认 ONE/MIO 连接分别驱动各自 scope；同名 vibration 波形、同坐标槽位可独立保存，MIO reset 不得改写 ONE。 | Device + Controller 集成 | Registry snapshot fake + 内存 Drift | ✅ | `test/features/device/application/device_configuration_scope_integration_test.dart` |
| `device.context.offline.permits-config-only` | 已确认 binding 缓存的离线 MIO 可进入其 vibration 编辑页，但上下文仍标记为不可输出；“使用”与非零强度继续由不可输出 target 门禁。 | Widget + Provider | 无 | ✅ | `test/features/controller/presentation/controller_editor_context_gate_test.dart` |
