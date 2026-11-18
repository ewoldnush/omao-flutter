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
| `device.capability.legacy-mio.remains-readable` | 旧的预发布 MIO Profile ID 必须继续解析为单 vibration 能力，保证已持久化 binding 不会因运行时 ID 更正而变成未知设备。 | Domain + 能力目录 | 无 | ✅ | 同上 |
| `device.status.remaining-time.reports-value-pending-and-read-failure` | 通用 Device 状态快照必须为 `remainingTime` 返回分钟值；缺失设备、未知 Profile、未收到首个遥测值及 BLE 读取失败均返回统一的类型化状态，不让调用方读取原始 telemetry map。 | Provider + Registry snapshot fake | 无 | ✅ | `test/features/device/application/connection/device_connection_store_test.dart` |
| `device.connection-facts.exposes-typed-current-and-ready-devices` | Device 公开连接事实按稳定逻辑 ID 返回可输出设备；未选择时返回类型化不可用原因，显式选择后才公开当前输出设备与可控 target。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.control.current-target.rejects-unavailable` | 控制命令入口在没有可用当前 target 时不访问控制域，并返回包含类型化不可用原因的拒绝结果。 | Application / Domain | 无 | ✅ | 同上 |
| `device.control.current-target.routes-available-target` | 控制命令入口对可用目标必须原样转交该逻辑设备 ID 与连接代次及控制意图，不能退化为全局或首个连接 target。 | Application / Domain fake | 无 | ✅ | 同上 |
| `device.resonance-control.unavailable-target.rejects-commands` | Resonance 面向 Device 的控制门面在当前 target 不可用时拒绝模式和双通道强度命令，不改变共鸣状态、不创建 lease，也不发送输出。 | Provider + Registry/Router fake | 无 | ✅ | `test/features/resonance/application/signal_mode_notifier_test.dart` |
| `device.control-contracts.avoid-resonance-domain-model` | Device 仲裁、控制意图、协调器与 session registry 使用 Device 控制契约，不能重新导入 Resonance domain 的模式模型。 | 静态依赖契约 | 无 | ✅ | `test/features/device/application/device_control_contract_dependency_test.dart` |
| `device.control-providers.avoid-resonance-feature-dependency` | Device 控制 Provider 只能暴露中立意图和 participant 生命周期，不能读取 Resonance 的播放、强度、时间线或同步实现。 | 静态依赖契约 | 无 | ✅ | 同上 |
| `device.control-providers.avoid-controller-feature-dependency` | Device 控制 Provider 只能保留中立 preset 意图与 participant 生命周期，不能读取 Controller 的波形状态、播放器或 provider。 | 静态依赖契约 | 无 | ✅ | 同上 |
| `device.output-participant.attaches-exact-session` | Feature 注册的输出 participant 仅为精确 `logicalDeviceId + connectionSessionId` 创建一次，不能由 UI 选择或其他 session 复用。 | Application | 无 | ✅ | `test/features/device/application/device_output_participant_registry_test.dart` |
| `device.output-participant.late-factory-attaches-active-targets` | Feature 在 Device target 已 ready 后注册 factory 时，必须只补挂当前活跃 target。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.late-factory-receives-active-source-grant` | 已获授权的精确 target/session 在 Feature 延迟注册 factory 后，只有同一 source 的新 participant 获得既有授权；不得从当前选择推断授权。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.duplicate-factory.rejects` | 同一 source 不能注册两个 Feature factory，防止一个模式将授权分派给不确定 producer。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.invalid-target.rejects` | 空逻辑设备 ID 或无效 session 的 target 不得创建 participant。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.unregister-disposes-attached` | Feature 注销 factory 时必须释放已 attach participant，后续控制不能继续访问该 source。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.revokes-and-disposes-exact-session` | 旧 session detach 时仅撤销、停止、清理并释放它自己的 participant，替换 session 保持完整。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.grants-only-owning-source` | 输出授权仅通知当前模式所属的 participant source，不误唤醒其他 Feature producer。 | Application | 无 | ✅ | 同上 |
| `device.output-participant.lifecycle-attaches-and-revokes-session` | Device target 生命周期 ready/disconnected 必须驱动 participant attach 与 revoke/detach，且不暴露 BLE lease。 | Application + lifecycle fake | 无 | ✅ | 同上 |
| `device.output-participant.lifecycle-grants-owning-source` | 真实 Device 控制模式授权必须通知精确 target/session 的所属 participant source，不授权其他 producer。 | Application + lifecycle/Router fake | 无 | ✅ | 同上 |
| `device.output-participant.context-provides-exact-port` | Factory 接收的 context 必须同时携带精确 target/session 与其 Device 输出端口，Feature 无需回查 domain 或当前选择。 | Application | 无 | ✅ | 同上 |
| `device.story-output.binding-selects-exact-session` | Story 输出端口按精确逻辑设备与连接代次选择 binding；替换 session 不可复用旧 binding，未指定 target 才使用兼容 fallback。 | Application + Router fake | 无 | ✅ | `test/features/device/application/device_story_output_access_test.dart` |
| `device.story-output.submits-to-exact-session` | Story lease 提交信号时只能写入该 lease 的精确连接 session，不能回退到全局输出端。 | Application + recording BLE transport | 无 | ✅ | 同上 |
| `device.story-output.stale-session-does-not-fallback` | 旧连接 session 被移除后，携带其 lease 的迟到 Story 信号不得写回旧 transport，也不得回退到兼容全局输出端。 | Application + recording BLE transport | 无 | ✅ | 同上 |
| `device.configuration-scope.products.have-distinct-stable-codes` | ONE 与 MIO 使用不同的稳定配置作用域编码；未知编码不能被解析为已知作用域。 | Domain | 无 | ✅ | `test/features/device/domain/models/configuration_scope_test.dart` |

### 2.2 设备上下文与连接投影

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.context.binding.rejects-unconfirmed-capabilities` | 缺失、停用、legacy、未知 Profile 和未知能力版本的绑定返回明确不可用原因，不暴露能力、作用域或输出可用状态。 | Provider + 绑定 fake | 无 | ✅ | `test/features/device/application/connection/device_connection_store_test.dart` |
| `device.context.mio-binding.restores-vibration-only` | 已确认的 MIO 绑定在离线时恢复 vibration 能力与 MIO 作用域，不能输出。 | Provider + 绑定 fake | 无 | ✅ | 同上 |
| `device.context.persisted-binding.restores-offline-capability` | 从真实仓储写入的绑定读回 ONE 的缓存能力和作用域，离线不可输出。 | Provider + Repository + 内存 Drift | 无 | ✅ | 同上 |
| `device.context.stale-binding.keeps-confirmed-session` | 离线绑定读取尚未完成时设备完成连接，迟到的旧绑定结果不得覆盖当前确认的能力及会话。 | Provider + 可控异步结果 | 无 | ✅ | 同上 |
| `device.context.connection.transitions-between-cache-and-session` | 离线绑定、确认连接和重连之间切换能力来源；只有 ready 且可输出的会话开放输出，旧绑定版本不能恢复能力。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.connection-store.projects-multi-product-state` | ONE 与 MIO 的连接投影及遥测互不干扰；确认的 MIO Profile 投影为 vibration 单通道和独立作用域。 | Provider + Registry snapshot fake | 无 | ✅ | 同上 |
| `device.connection-store.rejects-unknown-target-without-fallback` | 选择未知设备时不回退到其他 ready 设备。 | 同上 | 无 | ✅ | 同上 |
| `device.current-target.reports-availability` | 当前目标以类型化结果区分未选择、设备消失、未知产品、同产品冲突、非 ready、不可输出、无效会话和可输出状态，调用方无需解释裸逻辑设备 ID。 | Domain + 连接投影 | 无 | ✅ | `test/features/device/application/connection/device_current_target_test.dart` |
| `device.current-target.control-target.requires-availability` | 仅类型化结果为可用时才能转换成精确的逻辑设备和会话控制 target；未选择或不可输出时不得构造控制 target。 | 输出契约 / Domain | 无 | ✅ | 同上 |
| `device.selected-context.projects-target-capability-and-scope` | 已选择设备统一投影类型化 target、精确会话、能力和配置作用域；未选择时不伪造 context，MIO 不暴露 swing 能力。 | Provider + Registry snapshot fake | 无 | ✅ | `test/features/device/application/connection/device_connection_store_test.dart` |
| `device.selected-context.session-change.requires-fresh-context` | 连接代次变更后，旧 context 即使暂时保留也不能继续标记为可输出；ready typed target 在 context 刷新中可持续输出，而新 context 必须与新会话精确匹配。 | 同上 | 无 | ✅ | 同上 |
| `device.current-target.output-loss.revokes-control` | 当前目标由可用变不可用时，`SignalModeNotifier` 必须撤销其输出控制并关闭模式；恢复后当前 target 必须切换到新 session，旧 session 的控制 slot 必须移除且不能恢复输出。 | Provider + Registry/Router fake | 无 | ✅ | `test/features/resonance/application/signal_mode_notifier_test.dart` |
| `device.connection-store.blocks-conflicting-product-devices` | 同产品存在冲突连接时，产品入口与设备上下文均不授予能力和输出可用状态。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-store.preserves-other-product-on-reconnect` | 一台设备重连或会话变化时，不改写另一产品的选择与连接投影。 | 同上 | 无 | ✅ | 同上 |
| `device.connection-orchestration.anonymous-session.ignores-discovery` | 未建立账号 session 时，通用 Device 编排不得创建扫描订阅、调用 BLE Registry 或遗留候选/操作状态。 | Provider + SessionLifecycle | 无 | ✅ | `test/features/device/application/connection/device_connection_orchestrator_test.dart` |
| `device.connection-orchestration.multiple-candidates.await-selection` | 扫描同时发现多个候选时，Device 按信号强度排序、停止扫描并进入候选选择状态，不由 Controller 决定连接生命周期。 | Provider + Registry fake | 无 | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |

### 2.3 设备输出契约

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `device.output.frame.preserves-logical-levels` | 输出帧复制逻辑通道强度、缺失通道按零读取且不允许调用方修改已提交帧。 | Domain | 无 | ✅ | `test/features/device/application/control/device_signal_output_port_test.dart` |
| `device.output.frame.rejects-out-of-range-levels` | Device 输出帧拒绝小于 0 或大于 100 的逻辑强度。 | 同上 | 无 | ✅ | 同上 |
| `device.output.frame.empty-levels.is-idle` | 空逻辑输出帧代表空闲，并为未给出的每个逻辑通道返回零。 | 同上 | 无 | ✅ | 同上 |
| `device.output.producer-id.trims-and-rejects-blank` | 生产者标识标准化首尾空白，并拒绝空白标识，避免不同生产者共享不可辨认的授权。 | 同上 | 无 | ✅ | 同上 |
| `device.output.handle.exposes-exact-session` | 输出 handle 必须携带生产者、稳定逻辑设备 ID 与连接代次，供后续 Device 实现阻断旧会话发送。 | 同上 | 无 | ✅ | 同上 |
| `device.output.handle.rejects-invalid-target` | 输出 handle 拒绝空逻辑设备 ID 或非正连接代次，不允许构造不可校验的授权。 | 同上 | 无 | ✅ | 同上 |
| `device.output.submission.preserves-typed-rejection` | 输出端口的拒绝结果保留类型化状态和原因，不退化为裸布尔值或异常文本。 | 同上 | 无 | ✅ | 同上 |
| `device.output.submission.rejects-accepted-as-failure` | 拒绝结果不能伪装为 accepted；成功必须使用独立的 accepted 结果。 | 同上 | 无 | ✅ | 同上 |
| `device.session-output.rejects-unbound-and-stale-handle` | 未绑定 lease 的 handle 必须被拒绝；逻辑设备或连接代次不匹配的 handle 必须标为 stale，不得提交输出。 | Application + fake BLE transport | 无 | ✅ | 同上 |
| `device.session-output.submits-only-bound-exact-session` | 已绑定的 handle 只能通过其精确 session 输出；lease 释放并解绑后，旧 handle 不能继续提交。 | Application + recording BLE transport | 无 | ✅ | 同上 |
| `device.output.port.submits-authorized-frame-and-stops` | 精确 target/session 的有效授权 handle 能提交非零逻辑帧并写出 payload；停止后写出空闲帧。 | 输出契约 + fake BLE transport | 无 | ✅ | `test/features/device/application/control/device_session_signal_output_port_test.dart` |
| `device.output.port.rejects-missing-or-stale-handle` | 未绑定生产者的 handle 返回 `notAuthorized`，不同连接代次的 handle 返回 `staleHandle`，两者均不得写出 payload。 | 同上 | 无 | ✅ | 同上 |
| `device.output.port.revoked-lease-removes-producer-handle` | Device 撤销 producer lease 后不再发放 handle，已发放的 handle 也不能停止或继续输出。 | 同上 | 无 | ✅ | 同上 |
| `device.output.port.rejects-foreign-lease` | 其他逻辑设备或连接代次签发的 BLE lease 不能绑定到当前 Device session 的 producer。 | 同上 | 无 | ✅ | 同上 |
| `device.feature-output.contracts.expose-target-bound-frames` | Controller、Resonance、Story 的对外输出类型统一为 target/session 绑定的逻辑帧契约，Story 额外声明异步 `prepare`，不暴露 BLE 类型。 | Application 契约 | 无 | ✅ | `test/features/device/application/control/device_feature_signal_output_test.dart` |
| `device.connection-catalog.exposes-read-only-projections` | 连接目录只暴露不可变 Device 投影、当前目标和可输出设备；Feature 不需要读取 `BleManagedConnection`。 | Application 契约 | 无 | ✅ | 同上 |
| `device.usage-context.no-selection-returns-typed-unavailable` | 无选中设备时，使用日志上下文返回类型化不可用结果，不伪造逻辑设备身份。 | Application 契约 | 无 | ✅ | 同上 |
| `device.usage-context.captures-selected-device-snapshot` | 使用日志上下文保留选中设备的逻辑 ID、产品、名称、session、平台 ID 和序列号快照。 | Application 契约 | 无 | ✅ | 同上 |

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
| `controller.config.mio-sync.rejects-unscoped-backend` | 远端接口和 outbox 尚无作用域时拒绝 MIO 同步，不请求网络或修改 ONE 配置。 | Sync coordinator + 内存 Drift | 无 | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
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
| `device.mio.confirmed-profile.exposes-single-channel` | 真实 MIO Profile 与输出映射确认后，从连接到能力发布验证单通道；目前 Profile 尚未注册。 | BLE + Device 集成 | 无 | ⬜ | 待新增 |
| `device.context.configuration.isolates-products` | Controller 接入配置作用域后，验证 ONE / MIO 的波形、槽位及同步数据隔离。 | Device + Controller 集成 | 无 | ⬜ | 待新增 |
| `device.context.offline.permits-config-only` | 页面接入上下文后，离线可查看编辑配置，“使用”和强度开关不可操作。 | Widget + Provider | 无 | ⬜ | 待新增 |
