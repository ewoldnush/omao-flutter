# Flutter测试清单-BLE

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、产品逻辑测试

### 2.1 蓝牙仲裁

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `device.output.resonance-to-preset.revokes-previous-grant` | 共鸣已有授权时，预设申请必须按仲裁策略撤销旧 exact-target grant、停止共鸣输出，并只启动预设播放器。 | Device manager + Feature services fake | 🟡 | 待补充 |
| `device.output.preset-to-resonance.revokes-previous-grant` | 预设已有授权时，共鸣申请必须按仲裁策略撤销旧 exact-target grant、停止预设播放器，并保留新的共鸣强度。 | 同上 | 🟡 | 待补充 |
| `device.output.preset-last-strength-off.releases-through-safety-stop` | 预设最后一个非零频道关闭时，必须归还 grant，并经 Device 安全停止写出标准双零帧，不能只停止本地定时器。 | Device manager + fake BLE | ✅ | `test/features/device/application/control/device_control_manager_test.dart` |
| `signal.mode.resonance-last-strength-off-releases-output-through-safety-stop` | 共鸣最后一个非零频道关闭时，必须切换至 off、撤销输出 lease，并经仲裁器写出标准双零安全包，不能只停止同步定时器 | Provider + 仲裁器 + fake BLE | ✅ | 同上 |
| `signal.mode.audio-playback-only-controls-sync-mode` | 音频播放/暂停仅在同步共鸣模式下恢复/暂停同步服务，预设模式不受影响 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.automatic-playback-events-keep-strengths-off` | 初始关闭状态下，音频引擎自动播放/暂停事件不得开启预设或同步共鸣强度、启动预设播放器或恢复同步服务 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.background-keeps-active-output` | App 收到后台生命周期事件时，预设或同步共鸣不因生命周期本身停止；后续发送仍保持当前授权来源与最新强度 | Widget + Provider + fake BLE | ✅ | 同上 |
| `signal.mode.bluetooth-stop.never-restores-preset-strength-automatically` | 蓝牙停止后，预设强度被清零、播放器停止；音频等自动状态变化不得重新开启预设强度或输出 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.bluetooth-stop.never-restores-sync-strength-automatically` | 蓝牙停止后，同步共鸣强度被清零、同步服务停止；后续音频播放状态变化不得恢复同步强度或输出 | Provider / 状态机 | ✅ | 同上 |
| `signal.mode.link-loss-revokes-selected-target-lease-and-publishes-unavailable` | 当前选中设备从 ready 变为不可用时，Notifier 必须先移除显式 Router target，再撤销该精确 `logicalDeviceId + connectionSessionId` 的 lease、停止/解绑生产者、清零强度，并发布 `DeviceControlStatus.unavailable`；不得把旧 lease 留给重连后的新 Session | Provider / 状态机 + target Registry + fake BLE | ✅ | 同上 |
| `signal.mode.reconnect-registers-new-target-without-restoring-old-output` | 自动重连成功后，Notifier 必须移除旧 session target、登记递增 `connectionSessionId` 的新 target；新 target 初始为无 lease、`off + idle`，不得恢复断线前模式、强度、生产者或授权来源 | Provider / 状态机 + target Registry + fake BLE | ✅ | 同上 |
| `signal.mode.story-exclusive.clears-output-and-blocks-user-input` | 进入剧情立即清零并停止既有输出；剧情独占期间拒绝预设和同步共鸣的强度写入；退出后恢复用户原先选择的模式上下文，但绝不恢复旧强度 | Provider + 仲裁器 | ✅ | 同上；`test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.router.unauthorized-source.cannot-start-output-before-authorization` | 未授权来源不得写入任何显式 Router target | 单元 / 仲裁器 + Router fake target | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.router.authorized-source.accepts-only-the-selected-source` | 仅当前授权来源可向已确认 target 输出 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.authorization-change-stops-old-source-before-new-source-writes` | 切换授权必须先向旧显式 target 写出安全停止 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.exclusive-story-control-rejects-other-sources` | 剧情独占期间其他来源不可写入 target | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.session-termination-rejects-stale-producers-until-reactivated` | 会话关闭后拒绝陈旧生产者，重新激活后才可输出 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.lease.handoff-stops-before-granting-next-owner` | lease 交接先安全停止、废弃旧 lease，再向新 owner 授权 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.lease.acquire-rejects-when-no-explicit-ready-target-exists` | 没有显式 ready target 时不得签发 lease | 单元 / 仲裁器 + Router | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.lease.release-sends-a-safety-stop-and-invalidates-the-lease` | 释放 lease 必须对 target 安全停止且旧 lease 无效 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.lease.events-publish-grant-revocation-and-release` | Router 迁移后仍发布 grant/revoke/release 诊断事件 | 单元 / 仲裁器 + Router fake target | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.one-authorized-signal-fans-out-to-all-explicit-targets` | 一个已授权信号可扇出到多个明确 target | 单元 / 仲裁器 + two Router fake targets | ✅ | 同上 |
| `core.bluetooth.arbitrator.router.test-target-fixture-registers-an-independent-router-target` | Feature 测试注入入口必须创建独立 Router 并登记 fake transport target；不得回退为单例 Manager/Sender | 单元 / 仲裁器 + fake target | ✅ | 同上 |
| `signal.policy.preset-stops-and-clears-resonance` | 策略决定进入预设时停止并清零共振，保留预设控制上下文 | 单元 / 纯业务规则 | ✅ | `test/features/resonance/application/signal_arbitration_policy_test.dart` |
| `signal.policy.story-is-exclusive-and-clears-normal-controls` | 策略决定进入剧情时建立独占并要求停止、清零全部普通控制 | 单元 / 纯业务规则 | ✅ | 同上 |
| `signal.policy-rejects-normal-switch-during-story` | 剧情独占期间策略拒绝预设/共振等普通模式切换 | 单元 / 纯业务规则 | ✅ | 同上 |
| `resonance.signal-control-coordinator.handoff.applies-business-stop-before-lease-is-issued` | 模式切换进入 BLE 安全停止屏障前，必须先同步停止/清理旧业务状态，并解除三个生产者的 lease 绑定 | 单元 / 业务协调器 | ✅ | `test/features/resonance/application/signal_control_coordinator_test.dart` |
| `resonance.signal-control-coordinator.handoff.replaces-old-lease-and-only-binds-the-new-producer` | 新模式申请 lease 时，旧 lease 经安全停止后失效；仅新模式生产者取得新 lease | 单元 / 业务协调器 + 仲裁器 fake | ✅ | 同上 |
| `resonance.signal-control-coordinator.off.revokes-current-output-through-safety-stop` | 关闭输出必须解除全部生产者绑定、废弃当前 lease，并经仲裁器写入全零安全停止包 | 单元 / 业务协调器 + 仲裁器 fake | ✅ | 同上 |
| `resonance.signal-control-coordinator.rejects-inactive-session-without-business-side-effects` | 控制会话未开启时，Coordinator 必须拒绝意图且不停止、清零或改写任一生产者绑定 | 单元 / 业务协调器 | ✅ | 同上 |
| `resonance.signal-control-coordinator.maps-unavailable-link-to-connection-failure` | 业务 handoff 已同步执行但 BLE 链路未 ready 时，结果必须映射为 connectionUnavailable，且不得绑定新 owner | 单元 / 业务协调器 + 仲裁器 fake | ✅ | 同上 |
| `resonance.signal-control-coordinator.maps-safety-stop-failure-without-binding-new-owner` | 切换中的安全停止失败必须映射为 safetyStopFailed，目标生产者不得获得 lease | 单元 / 业务协调器 + 仲裁器 fake | ✅ | 同上 |
| `resonance.signal-control-coordinator.story-binds-exclusive-lease-only-to-story-producer` | 剧情意图必须停止/清零普通控制，并仅向剧情生产者绑定独占 lease | 单元 / 业务协调器 + 仲裁器 fake | ✅ | 同上 |
| `resonance.signal-control-coordinator.newer-off-intent-supersedes-pending-mode-handoff` | 安全停止等待中收到更新的关闭意图时，旧模式切换必须返回 superseded，且不得迟到绑定目标生产者 | 单元 / 业务协调器 + 可控 transport fake | ✅ | 同上 |
| `resonance.device-signal-control-registry.handoff.publishes-granted-target-state-after-replacing-old-owner` | 单设备 Registry 处理模式切换时，必须先发布 `transitioning`，成功后仅发布目标设备的 `granted` 状态；颁发 Lease 必须携带该 target 的逻辑 ID 与连接代次，旧 owner 的撤销事件不得覆盖新 owner 状态 | 单元 / 业务状态路由 + 仲裁器 fake | ✅ | `test/features/resonance/application/device_signal_control_registry_test.dart` |
| `resonance.device-signal-control-registry.lease-revocation.stops-old-producer-and-publishes-unavailable` | 已授权设备发生断连撤销时，Registry 必须停止/解绑旧生产者，并将该设备状态更新为 `off + unavailable + disconnected`，供 UI 刷新 | 单元 / 业务状态路由 + 仲裁器 fake | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.rejects-session-mismatch-instead-of-routing-to-old-context` | 同一 `logicalDeviceId` 但 `connectionSessionId` 已替换的控制请求不得路由到旧 Coordinator 或旧 lease | 单元 / 业务状态路由 | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.keeps-different-logical-devices-in-independent-slots` | 不同 `logicalDeviceId` 即使连接代次相同，也必须维护独立控制状态与 Coordinator；设备 A 的控制不得停止或改写设备 B | 单元 / 业务状态路由 + 仲裁器 fake | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.owns-independent-arbitrator-coordinator-and-producers-per-target` | Registry 以 `logicalDeviceId + connectionSessionId` 登记运行时 Domain 时，每台设备必须拥有不同的 Arbitrator、Coordinator、preset 与 resonance 生产者；移除 A 只能释放 A 的 Domain，B 的 Domain 必须继续存在 | 单元 / 双设备控制域 | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.dispatches-to-own-target-and-invalidation-stops-only-that-domain` | 两个运行时 Domain 同时持有 lease 时，A 的 preset 与 B 的共鸣输出必须分别写入各自确认的 Router target；A 断链必须撤销 A 的 lease、停止 A 的生产者并发送 A 的安全停止，而 B 的 lease 与后续输出继续有效 | 输出契约 / 双设备控制域 + recording transports | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.termination-revokes-lease-and-stops-all-producers` | 账户会话终止时，Domain 必须同步关闭 lease gate、停止 preset/resonance 生产者，并向本 target 写安全停止 | Service / 输出生命周期 | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.replacement-revokes-old-lease-before-publishing-new-domain` | 同一 target 注册 replacement domain 时，旧 domain 的 lease 必须先失效、旧生产者停止；随后才可将新 domain 作为该 target 的唯一控制域发布，旧 lease 的 submit 必须被拒绝 | Service / 重连会话替换 | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.lifecycle-registers-ready-target-and-invalidates-exact-session` | Application lifecycle 收到 Core `Ready` 时必须按精确 target 创建并登记 domain、按账户 generation 打开 output gate；收到同一 target 的 `Invalidated(disconnected)` 时只将该 session 发布为 unavailable | Service / Core 生命周期桥接 | ✅ | 同上 |
| `resonance.device-signal-control-registry.lifecycle.link-loss-isolates-sessions` | A 断链时 Router 先变为 unavailable，随后 A 的控制域撤销旧 lease、停止 preset/resonance 生产者并发布 unavailable；A 以新 `connectionSessionId` 重连后为 `off + idle`、无 lease，迟到的旧 target 失效事件不得污染新域，B 的 lease 与 granted 状态保持有效 | 跨层集成 / Router + 控制域生命周期 + dual fake transports | ✅ | 同上 |
| `resonance.device-signal-control-registry.lifecycle.invalidated-unbinds-all-producers` | Core `Invalidated(disconnected)` 经真实 Lifecycle 送达时，目标 Domain 必须撤销 lease、停止 preset/resonance，并使 preset、resonance、story 三类 lease binding 全部为 null 后才发布 unavailable | Application 集成 / Lifecycle + recording producer bindings | ✅ | `test/features/resonance/application/device_signal_control_registry_test.dart` |
| `resonance.device-signal-control-registry.lifecycle.link-loss-preserves-other-device-output` | A 经真实 target lifecycle 断链、重连期间，B 的 target、lease、生产者与后续实际 transport 输出必须保持有效；不得只断言 B 的内存状态 | 跨层集成 / Registry lifecycle + 双设备 recording transports | ✅ | `test/features/resonance/application/device_signal_control_registry_test.dart` |
| `resonance.device-signal-control-registry.lifecycle.reconnect-rejects-legacy-output` | A#1 已实际输出非零信号后断链并恢复 A#2 时，A#2 必须为 `off + idle`、无 lease，且在新的显式控制操作前 replacement transport 不得收到旧非零 payload；A#1 lease submit 必须被拒绝 | 跨层集成 / Router + Lifecycle + replacement recording transport | ✅ | `test/features/resonance/application/device_signal_control_registry_test.dart` |
| `resonance.device-signal-control-registry.domain.lifecycle-reconciles-ready-target-present-before-listening` | Application 生命周期 provider 在目标已 ready 后才创建时，必须先订阅事实流再以 Registry ready-target 快照补建该精确 domain；不得因漏掉历史广播而回退到全局控制域 | Service / Core 生命周期桥接 | ✅ | 同上 |
| `resonance.device-signal-control-registry.domain.lifecycle-termination-removes-all-session-domains` | 账户 session 终止时，Lifecycle 必须关闭每个 Domain 的 output gate，并从自身与 Registry 移除全部 session domain/slot；旧 target 不得继续被查询或控制 | Service / 账户生命周期桥接 | ✅ | 同上 |
| `resonance.device-signal-control-registry.lifecycle.termination-releases-device-resources` | 登出或应用控制生命周期 dispose 后，每个设备 Domain 的 lease、生产者 timer 与可写输出 gate 必须关闭；允许 app 级 Lifecycle 保留对 Core 生命周期流的订阅，直至 Provider dispose | Application 集成 / SessionLifecycle + 多 Domain + controllable producers | ✅ | `test/features/resonance/application/device_signal_control_registry_test.dart` |
| `resonance.device-signal-control-registry.target.rejects-reusing-an-arbitrator-or-coordinator-across-domains` | 同一仲裁器或协调器不得注册到两个逻辑设备 target，避免共享 lease、授权和安全停止状态 | 单元 / 业务状态路由 + 仲裁器 fake | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.invalidation-does-not-cross-logical-devices-with-equal-session-id` | 两台设备的 Manager 即使都有相同数值 `connectionSessionId`，撤销 A 的 target 只能令 A 不可用，B 的 lease、模式和生产者不变 | 单元 / 业务状态路由 + two arbitrator fakes | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.safety-stop-and-revocation-preserve-other-device-strength-lease-and-output` | A 的安全停止与控制权撤销只能清 A 的生产者、Lease 和发送器；B 的预设/共鸣强度、当前 Lease、绑定和后续输出必须保持有效，且不得收到安全停止 | 单元 / 双设备控制域 + recording transports | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.disconnect-and-reconnect-preserve-other-device-domain` | A 断连并以新 `connectionSessionId` 重连时，只移除/新建 A 的控制域；B 的强度、Lease、绑定与输出域不得被清理或停止，且 B 仍可继续写入 | 单元 / 双设备控制域 + recording transports | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.safety-stop-failure-does-not-revoke-or-stop-other-device-domain` | A 的安全停止写入失败必须仅返回 A 的 `safetyStopFailed`；B 的强度、Lease、绑定和后续输出均不得被撤销、停止或清理 | 单元 / 双设备控制域 + failing/recording transports | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.removal-releases-domain-for-a-later-session` | 移除 Entry 后必须释放该 slot 对仲裁器/协调器的所有权；后续 target 可以安全登记新的同一域对象，不遗留所有权冲突 | 单元 / 业务状态路由 | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.rejects-retargeting-a-live-coordinator-outside-the-registry` | 已由 Registry 绑定的 Coordinator 不得被直接改绑到另一逻辑设备；必须先移除旧 target，避免绕过独立控制域约束 | 单元 / 业务状态路由 | ✅ | 同上 |
| `resonance.device-signal-control-registry.target.rejects-empty-logical-id-or-nonpositive-session-id` | 控制域不得登记空逻辑 ID 或非正 session ID，避免无效 key 进入 lease/撤销路由 | 单元 / 业务状态路由 | ✅ | 同上 |
| `device.output.ready-connection.uses-real-device-session-target` | 账户会话激活本身不得构造临时 target；连接 ready 后，Feature 只能使用 Device 发布的 `logicalDeviceId + connectionSessionId` exact target 申请授权。 | Provider + Device actions fake | 🟡 | 待补充 |
| `controller.output.selected-target.projects-direct-ui-changes` | 当前 target 已取得 `preset` grant 后，Controller 直接变更波形/强度必须更新该 grant 的输出，不得改写其他 target。 | Provider + Device output fake | 🟡 | 待补充 |
| `controller.output.initial-idle-does-not-overwrite-preset-intent` | target 的初始 idle 快照异步送达时，不得把已取得 grant 的 Controller 本地意图错误清零。 | Provider + ready target fake | 🟡 | 待补充 |
| `controller.mode.resonance-leaves-controller-defaults-and-intensities-off` | 当前为同步共鸣时进入控制器，两个频道仍显示各自默认选中波形，但摇摆、震动强度均为 0，不启动预设输出 | Provider / 状态机 | ✅ | 同上 |
| `controller.screen.strength-change-activates-preset-mode` | 当前为同步共鸣时，在控制器页打开任一电机强度，必须停止同步、清零同步强度，并切换为预设输出 | Provider / 状态机 | ✅ | 同上 |
| `resonance.player.preset-strength-change-activates-preset-mode` | 当前为同步共鸣时，在共鸣页切到预设并打开任一电机强度，必须停止同步、清零同步强度，并使用全局已选预设输出 | Provider / 状态机 | ✅ | 同上 |
| `controller.waveform.story-lock-exposes-disabled-hint` | 剧情独占时，控制器强度滑杆必须禁用，并向辅助功能暴露不可操作原因 | Widget / Semantics | ✅ | `test/features/controller/presentation/controller_motor_waveform_card_test.dart` |
| `story.entry.interrupts-preset-before-first-story-signal` | 从预设波形进入剧情选择/剧情会话时，路由事件即清零预设、停止预设输出并授予剧情独占；不等待 Unity 首包 | Story service | ✅ | `test/features/story/application/story_bridge_service_test.dart` |
| `story.exit.unity-request-releases-exclusive-control` | Unity 发出 `requestExit` 后，Flutter 切回自身界面但不回发退出消息；剧情仲裁独占与授权必须释放 | Story service + fake BLE 仲裁器 | ✅ | 同上 |
| `story.exit.flutter-return-releases-exclusive-control` | Flutter 主动返回时，向 Unity 发送 `exitScene`、切回 Flutter，并释放剧情仲裁独占与授权 | Story service + fake BLE 仲裁器 | ✅ | 同上 |
| `signal.mode.non-story-navigation-keeps-selected-mode-and-intensity-without-ready-target` | 未存在 Registry ready Entry 时进入任意非剧情页面，必须保留用户已选模式和强度；不得因页面导航回退到旧单例输出路径或伪造 BLE 授权 | Widget + Provider + fake BLE | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |

<br>
<br>


### 2.2 其他测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.resonance.preset-state.controller-to-player-panel` | 未有 Registry ready Entry 时，控制器页已选定摇摆、震动预设及非零强度后，进入共鸣模块及展开其底部设备控制面板，均必须展示相同的名称、选中项和强度档位；不得重置强度、切换为同步共鸣或回退到旧单例 BLE 授权路径 | Widget + Provider + fake BLE | ✅ | `test/features/resonance/presentation/preset_cross_surface_consistency_test.dart` |
| `controller.resonance.preset-state.player-panel-to-controller` | 在共鸣模块的“使用预设”中分别选择摇摆、震动的已配置常用波形并调整强度后，进入控制器页必须选中同一对常用槽位、保持同一强度档位，且输出所用波形不变 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.resonance.preset-candidates.matches-favorite-slots` | 共鸣模块“使用预设”的摇摆、震动候选必须严格等于各频道 `favorite_slots` 所关联的有效波形；未加入常用配置的波形不得展示或被选择 | Widget + Provider | ✅ | 同上 |
| `controller.resonance.preset-state.channels-remain-independent` | 跨模块同步时摇摆与震动必须独立：只修改一个频道的波形或强度，另一频道的波形、强度和当前输出不得被覆盖或清零 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.resonance.preset-state.cross-surface-observation-preserves-state-without-ready-target` | 未有 Registry ready Entry 时，在控制器页与共鸣模块之间往返查看预设设置，模式、强度和选中波形保持不变；不得产生旧单例来源授权或伪造停止包 | Widget + Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.selection-is-shared-between-controller-and-resonance` | 用户当前使用预设时，在控制器页或共鸣页切换选中波形后，另一页面读取同一摇摆/震动选中波形与所在常用页。 | Provider / Controller state | 🟡 | 待补充 |

<br>
<br>

## 三、蓝牙功能测试

### 3.1 组件测试

#### 3.1.1 逻辑信号 `DeviceSignal`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.device-signal.missing-output.defaults-to-idle` | `DeviceSignal` 未声明的逻辑输出必须读取为 0，确保单电机或部分通道 profile 不会因缺失字段发送残留强度 | Domain | ✅ | `test/core/bluetooth/device_signal_test.dart` |
| `core.bluetooth.device-signal.levels.normalizes-to-common-range` | `DeviceSignal` 中任意越界强度在 Profile 读取前统一限制到 0–100，避免设备 encoder 各自重复处理通用输入边界 | Domain | ✅ | `test/core/bluetooth/device_signal_test.dart` |

#### 3.1.2 旧协议编码 `BleDeviceProtocol`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.protocol.encodes-payload` | `BleSignal` 的通道值、时长和延迟编码为正确五字节协议包，并处理边界截断与空包兜底 | Domain | ✅ | `test/core/bluetooth/ble_device_protocol_test.dart` |
| `core.bluetooth.protocol.boundary-payload.matches-baseline` | 边界强度值的双通道 BLE payload 保持字节级基线兼容 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_protocol_golden_test.dart` |

#### 3.1.3 蓝牙设备配置 `BleDeviceProfile` / `BleDeviceProfileConfig`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.device-profile.legacy-dual-motor.preserves-endpoints-and-frame` | 旧双电机 Profile 必须从型号配置暴露当前型号名、精确广播名称 `OMAO-ONE`、运行期 `platformDeviceId` 重连身份策略、无厂商 ID 过滤、主服务/写入/通知特征 UUID，并将既有双通道信号编码为与当前五字节协议完全一致的 payload，防止引入 Profile 抽象后破坏已连接设备 | 输出契约 / Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.legacy-dual-motor.matches-fixed-wire-byte-baselines` | 对普通值、0/100 边界、超范围强度、带时长/延迟、全零及缺失逻辑通道输入，`LegacyDualMotorSignalFrameEncoder.encode(DeviceSignal)` 必须匹配写死的 OMAO-ONE 五字节线上基线；期望值不得调用旧编码器计算 | Golden/Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.resolves-roles-and-signal-endpoints` | 旧双电机 Profile 必须将控制写入、电量、剩余时间与双电机震动类型等关键 GATT 语义角色集中声明；角色可按 service/characteristic UUID 反查，信号端点优先由显式 `signalNotify`、否则由支持 notify 的 `signalWrite` 推导 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.rejects-service-mismatch` | 特征 UUID 即使匹配，若实际 service UUID 与角色定义不符，`roleFor` 必须返回空；防止不同服务中同 UUID 的特征被错误映射为设备状态或控制端点 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.prefers-explicit-signal-notify` | 旧式配置同时声明独立 `signalNotify` 与带 notify 属性的 `signalWrite` 时，兼容视图必须优先返回独立通知特征；未声明独立角色时才回退使用 `signalWrite` | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.rejects-invalid-signal-write-definition` | Profile 未声明可写且带 service UUID 的 `signalWrite` 角色时必须拒绝构造，防止错误配置在未来接线后写向未知特征 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.read-expectation-requires-complete-location` | 非角色化的身份读取期望必须同时声明 service UUID 与 characteristic UUID；只声明其中之一，或与角色混用，均必须拒绝构造 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.identity-strategy.serial-number-requires-readable-serial-role` | 使用 `recoveryIdentityStrategy = serialNumber` 作为重连会话身份凭据的 Profile 必须声明可读且带 service UUID 的 `serialNumber` 角色；缺失时拒绝构造，合法配置必须保留该策略 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.gatt-semantics.isolated-from-input-mutation` | 调用方后续修改原始角色 Map 或操作集合时，Profile 已冻结的 GATT 映射不得变化，也不得通过公开配置修改 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.variant-configuration.exposes-identity-and-endpoints` | 双电机 Profile 使用另一型号配置时，`id`、型号名与三个信号端点必须全部由配置导出，且不得回退到 legacy 常量；证明同一 codec 可安全复用给多个型号 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.match-rule.retains-identification-constraints` | 配置中的名称前缀、厂商 ID、厂商数据前缀、必需/可选服务 UUID 与特征读取期望值必须完整保留并可供 resolver 使用 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.configuration.isolated-from-input-mutation` | 调用方在创建配置后修改原始规则列表或期望字节列表时，已创建 Profile 的型号识别条件不得变化；若配置承诺不可变，必须防止可变集合从构造函数泄漏 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.single-motor.projects-vibration-input` | 单电机 Profile 必须从配置读取型号 ID、型号名、端点与默认 `DeviceSignalOutput.vibration` 输入，完整透传时长和延迟给注入的硬件帧 encoder，并返回该 encoder 生成的 payload | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.device-profile.single-motor.projects-swing-input-and-clamps-level` | 配置为 `swing` 输入时，单电机 Profile 必须取 `DeviceSignalOutput.swing`；通用 0–100 限幅由 `DeviceSignal` 完成后再交给硬件帧 encoder | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |
| `core.bluetooth.mio-single-motor-profile.strength.uses-observed-f320-frame-layout` | MIO 单电机 Profile 必须将震动强度写入 `F320` 帧第 2 字节，首字节固定保留为 `0`，并保持提交 `e6daa6c53bb48a5e3bc739c596b7` 已验证的默认帧 `[0, strength, 0, 200, 0]`；摇摆输入不得影响该单电机帧 | 输出契约 / Domain | ✅ | `test/core/bluetooth/omao_mio_single_motor_ble_device_profile_test.dart` |
| `core.bluetooth.mio-single-motor-profile.strength.clamps-timing-and-keeps-idle-frame-safe` | MIO 帧的持续时长必须限制为协议上限 `60000ms`、延迟限制为 `100`，空输出必须生成强度为零的安全默认帧 | 输出契约 / Domain | ✅ | 同上 |
| `core.bluetooth.mio-single-motor-profile.output.exposes-confirmed-f320-endpoint-with-strength-frame` | Profile 输出边界必须携带 MIO 已确认的 Profile ID、`F004/F320` 写端点和强度帧；Transport 无需自行解释 MIO 的保留字节或强度位置 | 输出契约 / Domain | ✅ | 同上 |
| `core.bluetooth.mio-profile-configuration.maps-documented-services-and-characteristics` | OMAO-MIO 配置必须映射协议表中的关键服务与特征：`F222` 为震动类型、`F320` 为可写控制特征、`F241` 为剩余时间和 `F260` 的读写通知属性；自动恢复必须声明使用 `2A25` 序列号身份策略 | Domain | ✅ | `test/core/bluetooth/omao_mio_ble_profile_configuration_test.dart` |
| `core.bluetooth.mio-profile-configuration.uses-model-number-for-identification-not-legacy-vibration-type` | OMAO-MIO 必须通过 `2A24 = SL261CLWWST` 校验型号，声明协议要求的服务集合；不得把旧型号的 `F221` 误识别为该设备的震动类型；只读 `F220` 不能作为通知端点，控制特征 `F320` 的 notify 属性才可构成信号通知端点 | Domain | ✅ | `test/core/bluetooth/omao_mio_ble_profile_configuration_test.dart` |
| `core.bluetooth.device-session.connect.gatt-discovery-timeout-cleans-up-instead-of-staying-connecting` | 外设连接后若 GATT 发现 Future 悬挂，Profile Session 必须在超时后关闭链路并以结构化失败结束；上层不得永久显示“连接中”。 | Core BLE + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.mio-profile-configuration.covers-complete-documented-gatt-contract` | 必须逐项校验《蓝牙协议260923》定义的 180A、180F、1800、F000、F001、F004、F005、F006 服务下全部角色、特征 UUID 与 read/notify/write 属性，防止未抽查的设备信息、出厂校验、待机设置或重置特征发生漂移 | Domain | ✅ | `test/core/bluetooth/omao_mio_ble_profile_configuration_test.dart` |
| `core.bluetooth.one-profile-configuration.covers-complete-documented-gatt-contract` | 必须逐项校验 OMAO One 协议表定义的全部标准及 F000–F006 自定义特征的角色、服务 UUID 与访问属性；特别确认双电机为 `F221`、而非 MIO 的 `F222` | Domain | ✅ | `test/core/bluetooth/ble_device_profile_test.dart` |

#### 3.1.4 电机信号编码 `BleDeviceOutputEncoder`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.device-output-encoder.legacy-profile.returns-transport-ready-output` | 输出边界组件必须以指定 Profile 编码 `DeviceSignal`，并同时返回 Profile 标识、目标写特征和旧协议基线 payload，供未来 sender 直接写入而无需理解协议细节 | 输出契约 / Domain | ✅ | `test/core/bluetooth/ble_device_output_encoder_test.dart` |
| `core.bluetooth.device-output-encoder.custom-profile.uses-configured-identity-and-write-endpoint` | 为同一编码器替换另一份型号配置后，输出必须使用该配置的 Profile ID 与写特征，同时保持该协议 codec 的 payload 规则；防止配置只停留在元数据而 sender 仍写向旧端点 | 输出契约 / Domain | ✅ | `test/core/bluetooth/ble_device_output_encoder_test.dart` |
| `core.bluetooth.device-output-encoder.configured-profile.delegates-frame-encoding` | 组合式 Profile 必须将 `DeviceSignal` 委托给自身的 `BleSignalFrameEncoder`，同时由 Profile 配置提供输出 ID 与目标写特征；防止 `BleDeviceOutputEncoder` 自行理解或硬编码具体电机帧协议 | 输出契约 / Domain | ✅ | `test/core/bluetooth/ble_device_output_encoder_test.dart` |

#### 3.1.5 型号解析 `BleDeviceProfileResolver`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.device-profile.resolver.matches-and-validates-model` | Profile resolver 必须按名称/厂商/服务筛选候选型号，并在声明读取校验时仅接受期望字节完全匹配的设备；不匹配时不给出可发送 Profile | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.advertisement-candidates-defer-characteristic-validation` | 扫描阶段只按名称、厂商数据和广播服务保留候选 Profile；带 `readExpectations` 的型号在尚未连接读取特征时不得被直接解析成功，避免扫描层伪造型号确认 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.distinguishes-required-and-optional-services` | 必需服务缺失必须拒绝 Profile；可选服务存在与缺失都应确认同一 Profile，但解析详情必须分别报告可用与缺失集合；同一 UUID 不得同时被声明为必需和可选 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.selects-first-fully-matching-profile-in-configuration-order` | 多个 Profile 同时完整匹配同一设备时，resolver 必须稳定选择配置列表中的第一项；注册顺序是当前唯一的歧义消解规则 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.advertisement-ignores-gatt-requirements` | 广告阶段解析只评估名称及声明的广播证据；缺少广播 Service UUID、必需特征或特征读取值时仍可产生候选，不能提前按 GATT 要求拒绝 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.advertisement.omao-one-requires-exact-name-but-not-manufacturer-or-advertised-services` | OMAO-ONE 仅精确匹配名称；`OMAO-ONE-TEST` 与空名称不得成为候选。该 Profile 未声明厂商数据约束且广播可缺少服务 UUID 时，仍须保留候选，待连接后再做 GATT 结构确认 | Domain | ✅ | 同上 |
| `core.bluetooth.device-profile.resolver.advertisement.omao-mio-requires-exact-name` | MIO 广播仅精确匹配 `OMAO-MIO`；型号字符串、带后缀名称及空名称不得成为扫描候选，且不要求厂商数据约束 | Domain | ✅ | 同上 |
| `core.bluetooth.device-profile.resolver.gatt-validation.rejects-missing-required-structure` | 连接后 GATT 校验必须拒绝缺失的必需 Service、必需 Characteristic 或所需 read/write/notify 属性，并以稳定类型报告不兼容原因 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.identity-validation.matches-read-expectations` | 仅在 GATT 结构兼容后才读取并校验型号特征值；读取值必须完整匹配才能确认具体 Profile | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.identity-validation.distinguishes-service-characteristic-pair` | 身份校验必须按 service UUID + characteristic UUID 复合键取值；不同 Service 下同 UUID 的特征值不得误用于型号确认 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.gatt-validation.reports-optional-service-branches` | 可选 Service 的存在与缺失必须在 GATT 校验结果中分别报告，且两者都不影响同一 Profile 的兼容结论 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |
| `core.bluetooth.device-profile.resolver.confirmation.rejects-ambiguous-profiles` | 多个候选 Profile 在 GATT 及型号值校验后仍同时匹配时，resolver 必须报告歧义，不能再依赖配置注册顺序静默选择第一个 | Domain | ✅ | `test/core/bluetooth/ble_device_profile_resolver_test.dart` |

#### 3.1.6 平台适配器 `BlePlatformAdapter`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.platform-adapter.scan.forwards-plugin-options` | 真实 adapter 经 `flutter_blue_plus` 静态 API 发起扫描时，插件平台收到预期的 Android 定位选项及默认扫描设置；停止扫描也只转发一次 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | `test/core/bluetooth/ble_platform_adapter_contract_test.dart` |
| `core.bluetooth.platform-adapter.gatt.forwards-device-characteristic-requests` | 真实 adapter 的连接、服务发现、写入、通知与读取经 `flutter_blue_plus` 到达插件平台时，保留 remoteId、语义等价的 GATT UUID、payload、`withoutResponse` 和通知 enable 参数 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | `test/core/bluetooth/ble_platform_adapter_contract_test.dart` |
| `core.bluetooth.platform-adapter.failure.propagates-plugin-error` | 插件平台扫描调用抛错时，adapter Future 原样以该错误完成，不吞掉或改写异常 | Adapter + recording FlutterBluePlusPlatform fake | ✅ | `test/core/bluetooth/ble_platform_adapter_contract_test.dart` |
| `core.bluetooth.platform-adapter.transient-state.ignores-disconnect` | 平台若异常发出 `connecting` / `disconnecting` 过渡状态，不得被适配器映射为断链；只有明确 `disconnected` 才触发会话清理 | Adapter + mock plugin stream | ✅ | `test/core/bluetooth/ble_platform_adapter_test.dart` |
| `core.bluetooth.platform-device-identity.preserves-mac-addresses-and-system-ble-identifiers` | 平台标识必须原样保留 Android MAC、iOS 可得的广播 MAC；非 MAC 的 iOS CoreBluetooth identifier 必须作为系统 BLE 标识保留，供 OMAO-ONE 平台身份策略使用 | Domain / Adapter boundary | 🟡 | `test/core/bluetooth/ble_platform_device_identity_test.dart` |
| `core.bluetooth.platform-device-identity.rejects-empty-platform-identifier` | 空白平台标识不得进入扫描候选或身份归并路径 | Domain / Adapter boundary | 🟡 | 同上 |

#### 3.1.7 扫描服务 `BleScanner`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.scanner.emits-immutable-raw-advertisement-facts` | scanner 必须无筛选地保留设备 ID、名称、RSSI、厂商数据、广播服务与 service data，并冻结嵌套集合，供后续 discovery/profile 解析使用 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.forwards-profile-evidence-unfiltered` | scanner 不得内置 OMAO-ONE 名称、厂商数据或服务 UUID 规则；即使广播名称为 `OMAO-ONE-TEST`、厂商数据无关且不含服务 UUID，也必须原样转交 discovery/profile 层判定 | Core service + fake platform BLE | ✅ | 同上 |
| `core.bluetooth.scanner.rejects-unsupported-or-disabled-adapter-before-starting` | 适配器不支持 BLE 或未开启时，scanner 必须在调用平台 `startScan` 前失败并给出可识别错误 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.closes-when-platform-scan-finishes-and-stop-delegates` | 平台扫描结束必须关闭结果流并更新扫描状态；显式 `stop` 必须只委托给平台停止扫描 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.propagates-scan-errors-and-stops-the-active-scan` | 平台扫描流报错时必须保留原始错误给调用方，并停止活跃扫描、释放任务资源 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.rejects-a-second-active-scan` | 同一 adapter 已有活跃扫描时，不得启动第二个独立平台扫描；调用方必须显式停止或在上层共享结果流 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.forwards-request-options` | 自定义扫描超时与 Android 精确定位选项必须原样传给平台 `startScan`，不得被 scanner 改写为默认值 | Core service + recording fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.waits-for-known-adapter-state` | 适配器初始为 `unknown` 时不得提前启动；状态随后变为 `on` 后才启动，变为非 `on` 则失败且不启动 | Core service + controllable fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.start-failure.propagates-and-releases-resources` | 平台 `startScan` 同步/异步失败时，scanner 必须原样透出错误、取消已建立的结果与状态订阅，且不得留下活跃扫描任务 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.stop-active-scan.closes-stream-and-ignores-late-results` | 调用 `stop` 停止仍在进行的扫描后，结果流必须结束、订阅被释放，平台随后迟到的结果不得再交给调用方 | Core service + controllable fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.rejects-overlapping-start-before-platform-state-updates` | 首次 `startScan` 尚未完成、平台也尚未报告 scanning 时，第二次 `scan` 仍必须被拒绝，确保单扫描约束不依赖平台状态更新时序 | Core service + delayed-start fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |
| `core.bluetooth.scanner.falls-back-to-platform-name-when-advertisement-name-empty` | 广播名称为空时，输出必须采用平台设备名称；非空广播名称仍优先，避免 discovery 因不同外设的命名位置不同而漏识别 | Core service + fake platform BLE | ✅ | `test/core/bluetooth/ble_scanner_test.dart` |

#### 3.1.8 GATT 串行队列 `GattCommandQueue`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.gatt-queue.cancel-pending-preserves-active` | 断开/销毁取消排队命令时，排队命令以 `GattCommandCancelled` 完成、正在执行的命令不被中断，随后队列仍可继续接受新命令 | Service | ✅ | `test/core/bluetooth/gatt_command_queue_test.dart` |
| `core.bluetooth.gatt-queue.failure-releases-next-command` | 单个 GATT 命令异常后，异常正确透出，后续已排队命令仍按顺序执行，不会永久占用队列 | Service | ✅ | `test/core/bluetooth/gatt_command_queue_test.dart` |

#### 3.1.9 GATT 会话 `BleGattSession`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.gatt-session.discover.exposes-immutable-structure` | 已连接设备的服务发现必须转换为不可变的 service / characteristic / access 事实，且不向 resolver 泄漏插件对象 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.discover.treats-write-with-response-as-write-access` | 仅声明普通 `WRITE`（带响应）的特征必须投影为 `BleGattAccess.write`，以便 Profile 必需写特征校验与实际 BLE 协议一致 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.io.routes-by-service-and-characteristic` | 读、写和订阅必须使用 service UUID 与 characteristic UUID 的组合端点；不同 service 下同 UUID 特征不得误路由 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.subscribe.cancel-disables-notifications` | 调用方取消订阅时，仍连接的设备必须关闭该特征通知 | Core service + controllable fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.subscribe.cancel-after-link-loss-skips-notify-disable` | 物理断链先于订阅取消时，不得再调用平台 `setNotifyValue(false)`；清理不得向上抛出“设备未连接” | Core service + controllable fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.disconnect.invalidates-operations` | 底层断链后 session 必须失效，后续 read/write/subscribe 不得继续操作旧 GATT 句柄 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |
| `core.bluetooth.gatt-session.failure.propagates-without-profile-decision` | 服务发现、读写或订阅失败必须原样透出；session 不得自行选择 Profile 或将协议不兼容解释为业务结果 | Core service + failing fake platform device | ✅ | `test/core/bluetooth/ble_gatt_session_test.dart` |

#### 3.1.10 设备发现 `BleDeviceDiscoveryService`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.discovery.advertisement.filters-by-profile-name` | discovery 必须以注册 Profile 的广告阶段名称规则筛选原始广播；scanner 自身不应认识任何产品名称或型号 | Core service + fake scanner + fake Profile resolver | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.advertisement.retains-without-service-uuids` | 广播未携带 Service UUID 时，只要名称及其他广告证据命中 Profile，仍必须保留候选；GATT 必需服务只能在连接后校验 | Core service + fake scanner + Profile resolver | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.advertisement.omao-one-exact-name-filtering-keeps-unconstrained-facts` | discovery 对 OMAO-ONE 必须排除后缀名称和空名称；精确名称即使带无关厂商数据、且广播缺少服务 UUID，仍作为候选保留完整广告事实 | Core service + fake scanner + Profile resolver | ✅ | 同上 |
| `core.bluetooth.discovery.advertisement.enforces-required-manufacturer-evidence` | Profile 明确要求厂商 ID 或厂商数据前缀时，缺失或不匹配的广播不得成为该 Profile 候选；未声明该约束的 OMAO One 不得被厂商数据缺失排除 | Core service + fake scanner + Profile resolver | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.devices.deduplicates-and-updates-observation` | 同一 `deviceId` 多次广播时列表只能保留一个设备，并更新其最新 RSSI、名称与完整广告事实 | Core service + fake scanner | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.candidates.preserves-ambiguous-profiles` | 同一广播同时命中多个 Profile 时必须保留完整候选列表，不能按注册顺序在连接前选定型号 | Core service + fake scanner + Profile resolver | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.candidate.excludes-core-discovery-details` | Core 内部发现记录投影为 Feature 候选时，只能暴露设备展示信息；完整广播事实和候选 Profile 必须保留给 Manager/Session 的连接确认流程 | Core service / Domain | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |
| `core.bluetooth.discovery.lifecycle.releases-scanner-on-cancel-error-and-complete` | 发现订阅取消、scanner 报错或正常完成后，必须停止/释放本次发现任务且不再向调用方发送旧设备列表 | Core service + controllable fake scanner | ✅ | `test/core/bluetooth/ble_device_discovery_service_test.dart` |

#### 3.1.11 设备会话 `BleDeviceSession`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.device-session.connect.confirms-required-gatt-profile` | 连接后必须发现 GATT、校验候选 Profile 的 required 服务与特征，并仅在唯一兼容时进入 ready、保存确认 Profile | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-missing-required-gatt-and-cleans` | 缺少必需 GATT 结构时不得建立会话；必须关闭 GATT、断开物理链路并以 `missingRequiredService` 发布失败状态 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-missing-required-characteristic-and-cleans` | 必需服务存在但必需 characteristic 缺失时，Session 必须以 `missingRequiredCharacteristic` 失败并断开清理，不能误报为服务缺失 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-missing-required-access-and-cleans` | 必需 characteristic 存在但缺少声明的 read/write/notify 权限时，Session 必须以 `missingRequiredAccess` 失败并断开清理，不能建立可写会话 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.accepts-required-write-with-response` | Profile 要求写权限时，设备仅提供普通 `WRITE`（带响应）也必须通过 GATT 结构校验并进入 ready | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.close.disconnects-and-clears-profile` | 主动关闭会话必须断开设备、清空已确认 Profile，并使 Session 进入 closed | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.confirms-identity-read-expectation` | GATT 结构兼容后必须读取 Profile 声明的身份特征值；只有完全匹配时才能确认并进入 ready | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.identity-read-uses-service-characteristic-pair` | 不同 Service 出现相同 characteristic UUID 时，身份读取必须严格命中 Profile 声明的 service UUID + characteristic UUID 对，不得误判为歧义或读取其他 Service 的值 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-ambiguous-profiles-and-cleans` | 多个候选通过相同 GATT/身份校验时必须拒绝歧义并断开清理，不能按候选顺序静默选择 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-after-session-closed` | 已关闭的 Session 不得重新建立连接或复用旧会话资源，必须明确失败 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.state-stream.emits-connection-snapshot` | 建链过程中必须依次发布 connecting、ready 快照；ready 快照携带已确认 Profile，供上层根据结构化状态而非异常文本编排后续动作 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.gatt-discovery-failure-reports-structured-reason` | 服务发现失败时，Session 必须发布 `failed(gattDiscoveryFailed)`，并清理连接资源 | Core service + failing fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.link-failure-reports-structured-reason` | 物理建链失败时，Session 必须发布 `failed(linkFailed)`，且不得遗留已连接状态或 GATT 会话 | Core service + failing fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-identity-mismatch-and-cleans` | GATT 结构兼容但身份读取值与 Profile 期望不符时，Session 必须以 `identityMismatch` 失败并断开清理 | Core service + fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.rejects-identity-read-failure-and-cleans` | 身份特征读取失败时，Session 必须以 `identityReadFailed` 失败并断开清理；不能错误归类为不兼容型号 | Core service + failing fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connection.link-loss-reports-terminal-snapshot` | ready 后底层链路意外断开时，Session 必须清理并发布 failed 快照及 `linkLost`；不在 Session 内自行重连 | Core service + controllable fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |
| `core.bluetooth.device-session.connect.ready-reuses-confirmed-profile` | 已 ready 的 Session 重复 connect 必须直接复用已确认 Profile，不得再次调用底层 connect 或重新发现 GATT | Core service + recording fake platform device | ✅ | `test/core/bluetooth/ble_device_session_test.dart` |

#### 3.1.12 重连意图协调 `BleConnectionRecoveryCoordinator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.connection-recovery.none-policy-never-starts-recovery` | 未允许自动重连的请求在链路未 ready 时必须直接拒绝，不能调用恢复回调 | Core service + fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.no-active-request-never-starts-recovery` | 尚未成功建链、没有有效连接请求时不得自行开始恢复 | Core service + fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.while-active-recovers-retained-device` | `whileRequestIsActive` 必须将完整的已发现设备上下文交给恢复回调，并在成功后返回 ready | Core service + fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.ready-session-skips-recovery` | Session 已 ready 时必须直接成功，不能创建新的恢复尝试 | Core service + fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.retries-failed-attempts-with-configured-delay` | 失败后必须按配置的退避顺序重试，首次成功后立即停止重试 | Core service + fake recovery attempt + controllable delay | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.retries-thrown-attempt-and-reports-exhaustion` | 原生/Session 恢复抛错应视为失败并继续可用重试；耗尽次数后返回失败而不泄漏异常 | Core service + throwing fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.exhausted-recovery-allows-a-fresh-attempt` | 单次恢复耗尽后必须释放单飞状态；同一仍有效请求的后续检查可发起新的恢复 | Core service + fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.concurrent-ensure-shares-one-recovery` | 同一有效请求的并发 ensure 必须复用一个恢复 Future，不重复发起 Session 恢复 | Core service + controllable fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.revoke-during-backoff-prevents-next-attempt` | 退避期间撤销请求后，不得开始下一次恢复尝试 | Core service + controllable delay | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.revoke-during-attempt-rejects-late-result` | 已开始的恢复在请求撤销后即使迟到成功，也不得重新获得 ready 结果 | Core service + controllable fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |
| `core.bluetooth.connection-recovery.replaced-request-rejects-late-result` | 新请求替换旧请求后，旧恢复的迟到成功必须被拒绝，且不能影响新请求的恢复 | Core service + controllable fake recovery attempt | ✅ | `test/core/bluetooth/ble_connection_recovery_coordinator_test.dart` |

#### 3.1.13 多设备注册 `BleConnectionRegistry`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.connection-registry.shares-discovery-and-routes-confirmed-device` | 多个 Feature 发现订阅必须复用一个 Discovery 任务；候选连接确认后，Registry 解析逻辑设备 ID、创建对应 Manager、登记 Router target 并发布 ready | BLE Core service + fake discovery / manager / identity resolver | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.discovery-complete-without-candidates-emits-completed` | 底层扫描在未发现候选时正常结束，Registry 必须先广播候选快照再发出唯一的 `BleDiscoveryCompleted(completed)` 并关闭该 session 流。 | BLE Core service + controllable fake discovery | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-deadline-emits-timed-out` | 本次底层扫描 deadline 先到达时，Registry 必须只发出 `BleDiscoveryCompleted(timedOut)` 并结束该 session。 | BLE Core service + controllable fake discovery | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-candidates-then-deadline-emits-timed-out` | 已发布候选后 deadline 到达时，Registry 必须保留候选事实并以唯一 `BleDiscoveryCompleted(timedOut)` 结束；测试以可控 fake clock 驱动 deadline。 | BLE Core service + controllable fake discovery / clock | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-start-failure-emits-start-failed` | `BleDeviceDiscovery.discover()` 同步抛错时，Registry 必须发出唯一的 `BleDiscoveryFailed(startFailed)` 并关闭本次 session 流。 | BLE Core service + throwing fake discovery | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-stream-error-emits-scan-failed-without-dart-error` | 流创建后的底层异常必须只映射为 `BleDiscoveryFailed(scanFailed)`；订阅方不得同时收到 Dart stream error。 | BLE Core service + erroring fake discovery | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-stop-closes-without-terminal-event` | 调用方主动停止扫描仅关闭本次流并释放底层扫描，不得伪造 `completed`、`timedOut` 或失败终态事件。 | BLE Core service + controllable fake discovery | ✅ | 同上 |
| `core.bluetooth.connection-registry.discovery-completed-session-does-not-receive-next-session-events` | 已终态并关闭的旧订阅不得收到后续扫描 session 的候选或终态；后续扫描必须新建底层任务和事件流。 | BLE Core service + controllable fake discovery / deadline | ✅ | 同上 |
| `core.bluetooth.connection-registry.telemetry-delivery-replays-journal-with-original-revision` | telemetry 在 lease 激活前产生时，激活后的订阅必须回放原 exact session、原 sourceRevision 与不可变 delta，不得补号或复用累计快照；完整移交后新 lease 仍重放未确认 revision。 | BLE Core service + fake manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.telemetry-delivery.revoke-terminally-rejects-late-deltas` | revoke 当前 lease 后，已关闭 exact session 的后续遥测不得交付或建立 journal；旧 lease 不再当前，后续 activation 必须返回 deliveryRevoked。 | BLE Core service + fake manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.concurrent-same-platform-candidate-reuses-pending-manager` | 同一 `platformDeviceId` 的并发连接必须复用首个 pending Future、Manager 和连接请求；后续请求不得创建第二个 Manager、第二条平台连接或改写首个请求的恢复策略 | BLE Core service + controllable fake manager | 🟡 | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.pending-platform-lock-releases-after-failed-connection` | pending 建链失败并清理 Manager 后，同一 `platformDeviceId` 的显式重试必须创建新的 Manager 并能成功；不得因残留锁而复用失败 Future 或永久拒绝 | BLE Core service + failing then healthy fake manager | 🟡 | 同上 |
| `core.bluetooth.connection-registry.profile-identity-resolver-uses-confirmed-platform-or-serial-facts` | OMAO-ONE 的平台身份策略必须保留 Android MAC 及 iOS 系统 BLE identifier；序列号策略必须仅使用已确认的非空 `2A25`，同时保留平台 ID 并输出 `serialNumber` 类型；缺失序列号必须拒绝归并 | Domain / BLE Core service | 🟡 | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.registry-uses-confirmed-manager-serial-for-logical-identity` | 已确认 Profile 声明 `serialNumber` 时，Registry 必须消费 Manager 提供的 `2A25`，登记 `profileId:serialNumber` 逻辑 ID，并在只读快照保留平台 ID 与序列号身份类型 | BLE Core service + serial-aware fake manager | 🟡 | 同上 |
| `core.bluetooth.connection-registry.rejects-second-device-for-occupied-profile` | 当前每 Profile 上限为 1：同 Profile 已 ready 时，第二候选必须在创建 Manager/平台连接前以 `profileConnectionLimitReached` 拒绝 | BLE Core service + fake discovery / manager | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.disconnect-releases-profile-slot` | 用户断开后必须撤销该设备 target、关闭对应 Manager 并释放 Profile 名额，使另一台同 Profile 候选可连接 | BLE Core service + fake manager / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.manual-reconnect-with-new-manager-issues-new-public-session` | 主动断开后新建 Manager 即使内部 transport session 重从 `1` 开始，Registry 也必须为同一 logical device 签发更大的对外 session，并登记可用的新 target。 | BLE Core service + fake discovery / managers / Router | ✅ | 同上 |
| `core.bluetooth.connection-registry.registry-replacement-with-shared-allocator-does-not-reuse-public-session` | 两个依次接管的 Registry 共享 session 分配器时，后者不得复用前者已撤销的对外 session；新 target 必须以更大 session 登记为 ready。 | BLE Core service + shared allocator / Router | ✅ | 同上 |
| `core.bluetooth.connection-registry.user-disconnect-publishes-disconnecting-before-entry-is-removed` | 主动断开已登记设备时，Registry 必须先发布 `disconnecting`、撤销该 target；物理断开完成后才移除连接条目并释放 Profile 名额，避免 UI 从 ready 直接变成缺失状态 | BLE Core service + controllable fake manager / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.disconnect-stale-session-preserves-replacement` | 带预期连接代次的主动断开遇到同一逻辑 ID 的新 session 时按幂等完成，不调用旧/新 Manager，也不移除替换后的连接条目。 | BLE Core service + fake discovery / manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.disconnect-failure-keeps-entry-for-runtime-projection` | Manager 拒绝主动断连时，Registry 必须以错误完成但保留 `disconnecting` Entry、不 dispose Manager；Runtime 继续等待后续真实连接事实。 | BLE Core service + failing manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.disconnect-waits-for-manager-cleanup-before-completing` | Entry 主动断开时，Registry 返回的 Future 必须等待所属 Manager 完成 `requestDisconnect` 与 `dispose`；不得在资源清理尚未结束时报告操作完成 | BLE Core service + controllable fake manager | 🟡 | 同上 |
| `core.bluetooth.connection-registry.isolates-different-profiles` | 不同 Profile 的设备必须独立建链、独立登记状态；连接设备 B 不得取消或改写设备 A | BLE Core service + two fake profiles / managers | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.different-profiles-connect-concurrently` | 不同 Profile 的候选并发建链时必须各自创建 Manager 并同时进入连接；任一 Profile 的 `reserved` slot 不得阻塞另一个 Profile | BLE Core service + controllable fake managers | 🟡 | 同上 |
| `core.bluetooth.connection-registry.profile-policy-can-raise-a-profile-connection-limit` | 提高 `BleProfileConnectionPolicy` 中指定 Profile 的上限后，该 Profile 的两台候选均可连接；不修改 Profile、Session 或 Manager | BLE Core service + injected product policy | 🟡 | 同上 |
| `core.bluetooth.connection-registry.link-loss-keeps-profile-slot-and-replaces-target` | Registry 必须将 `BleConnectionRequest` 交给对应 Manager 以建立恢复意图；有效意图下的断链撤销旧 target 但保留 Profile 名额，恢复后仅以新 `connectionSessionId` 登记 target，旧 target 不可用 | BLE Core service + controllable fake manager / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.output-target-lifecycle.publishes-router-ordered-link-loss-and-recovery-facts` | 连接 ready、意外断链与恢复时，Registry 必须依次发布精确 target 的 `Ready → Invalidated(disconnected) → Ready`；订阅到 invalidated 时 Router 已不可用，恢复 target 必须使用递增 connectionSessionId | Core 集成 / Registry + Router fake | ✅ | 同上 |
| `core.bluetooth.connection-registry.output-target-lifecycle.reports-snapshot-and-every-invalidation-reason` | ready-target 快照必须仅包含当前 Router ready target；degraded、session replacement 与主动终止必须各自发布精确的 `degraded`、`replaced`、`terminated` invalidation reason，并在失效后从快照移除 | Core 集成 / Registry + Router fake | ✅ | 同上 |
| `core.bluetooth.connection-registry.logout.invalidates-each-target` | `requestDisconnectAll` 时，每个仍 ready 的 target 必须在 Router 已 unavailable 后各发布一次 `Invalidated(target, terminated)`；不得遗漏任一设备或重复发布 | Core 集成 / 双 Entry + Router fake + lifecycle recorder | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.dispose.invalidates-targets-before-closing-lifecycle` | Registry dispose 必须对每个仍 ready 的 target 完成 Router invalidation、发布一次 `Invalidated(target, terminated)`，再关闭 target lifecycle stream；订阅方不得漏掉终态事实 | Core 集成 / 双 Entry + Router fake + lifecycle recorder | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.link-loss-manual-retry-for-same-platform-device-reuses-manager` | 外部断链后，同一广播 `device.id` 候选的手动重连必须复用原恢复 Entry/Manager，不申请第二个 Profile slot、不得返回 `profileConnectionLimitReached`；成功后恢复同一逻辑设备的 ready 状态 | BLE Core service + controllable fake manager / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.recovery-scan-manual-same-platform-device-cancels-stale-recovery-ready` | 自动恢复已通过共享 Discovery 找到同一 `platform device.id` 候选、但尚未提交 ready 时，用户选择该候选重连必须复用原 Entry/Manager 并使旧恢复代次失效；旧恢复释放后不得再发布 ready 或覆盖新 Session | BLE Core service + controllable fake manager / shared fake discovery / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.recovery-scan-rejects-different-platform-device-for-occupied-profile` | 自动恢复扫描与 UI 共享 Discovery 期间，用户选择不同 `platform device.id`、同 Profile 候选必须返回 `profileConnectionLimitReached`；不得向 UI 传播扫描异常、不得启动额外 Discovery、不得创建第二个 Manager 或第二条连接 | BLE Core service + controllable fake manager / shared fake discovery / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.user-disconnect-and-logout-during-recovery-scan-cancel-late-candidates` | 用户主动断开及登出（`requestDisconnect` / `requestDisconnectAll`）发生在共享恢复扫描期间时，必须停止 Discovery、撤销恢复授权并移除连接条目；停止后的迟到候选不得创建 Session、发布 ready 或恢复输出 | BLE Core service + controllable fake manager / shared fake discovery / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.recovery-scan-error-fails-recovery-and-only-reaches-active-ui-scan` | 共享 Discovery 真正抛错时，恢复候选必须失败且不得新建连接或发布 ready；仍活跃的 UI 流只收到类型化 `BleDiscoveryFailed(scanFailed)`，不接收 Dart stream error；UI 未订阅时不得产生展示事件。恢复退避/耗尽次数由 Manager 集成用例覆盖 | BLE Core service + controllable fake manager / erroring fake discovery | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.recovery-exhaustion-releases-profile-slot-for-different-device` | 恢复授权结束并发布终态后，Registry 必须移除旧 Entry、释放 Profile slot；不同广播 `device.id` 的同 Profile 候选随后可以正常连接 | BLE Core service + controllable fake manager / Router | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.identity-resolution-failure-cleans-pending-manager` | 已确认 Profile 但稳定逻辑 ID 解析失败时，Registry 必须关闭待确认 Manager、释放 Profile 预留，并返回 `identityResolutionFailed`；不得发布 ready 或 target | BLE Core service + failing identity resolver | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.connects-candidate-after-discovery-cache-clears` | 已签发候选在扫描停止并清空缓存后仍可用于连接，使用原扫描记录建立链路。 | BLE Core service + fake discovery / manager | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.joining-discovery-replays-latest-candidates` | 加入已有共享扫描时立即收到最新候选，无须等待新的广播或启动另一轮扫描。 | BLE Core service + fake discovery / manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.rejects-candidate-from-another-registry` | 不同 Registry 中即使存在相同平台 ID，也不能使用其他 Registry 签发的候选建立连接。 | BLE Core service + fake discovery / manager | ✅ | 同上 |
| `core.bluetooth.connection-registry.rejects-incompatible-session-and-releases-profile-slot` | Session 报告必需 GATT 结构不兼容时，Registry 必须映射为 `incompatibleDevice`、关闭待确认 Manager 并释放已预留的 Profile 名额，使下一候选仍可连接 | BLE Core service + failing fake manager | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.connection-registry.rejects-duplicate-logical-device-and-cleans-new-manager` | 两个不同 Profile 候选被身份解析为同一逻辑设备时，Registry 必须关闭后建 Manager 并以 `logicalDeviceAlreadyManaged` 拒绝重复注册；原 Entry 的 Manager、ready 状态、session 和 Router target 必须保持不变 | BLE Core service + shared identity resolver / fake managers | 🟡 | `test/core/bluetooth/ble_connection_registry_test.dart` |

#### 3.1.14 信号发送 `BleSignalSender`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.sender.idle-stops-timer` | `BleSignalSender` 收到 idle 信号后停止 200ms 定时发送；断连时 skip/stop 行为符合预期 | Service + fake BLE | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.disconnected-sends-latest-after-ready` | 链路未就绪时，非 idle 周期信号不调用底层写入；恢复可写后才在后续 tick 继续发送最新信号 | Service + fake transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.idle-without-link.stops-without-write` | 已无物理链路时收到 idle 信号，不尝试写入且立即停止定时发送，避免后台空转 | Service + fake transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.slow-write.sends-latest-next-tick` | 前一包慢写期间更新强度/波形时不重叠写入；写完成后的下一 tick 必须编码并发送最新信号 | Service + fake transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output-encodes-and-routes-latest-signal` | Profile-aware sender 必须将最新 `DeviceSignal` 交由已确认 Profile 编码，并把携带 Profile ID、端点及 payload 的 `BleDeviceOutput` 路由给 output transport；sender 不得自行识别 UUID 或型号 | Service + fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output.waits-for-ready-and-keeps-latest-signal` | Profile-aware sender 在 transport 未就绪时不得输出；恢复可写后只编码并路由最新一条 `DeviceSignal`，不补发过期强度 | Service + controllable fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output.termination-sends-zero-safety-output` | Profile-aware sender 结束账户会话时，必须经 Profile 编码并路由一次零强度安全输出，随后关闭正常输出门禁 | Service + fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output.slow-write-keeps-latest-signal` | Profile output 写入未完成时不得发生重叠写；期间更新的逻辑强度在前一写完成后的下一 tick 只发送最新值 | Service + controllable fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.dispatch-writes-before-the-periodic-refresh` | Device 调度帧到达时必须在同一事件循环尽快写出非零 `profileWrite`，不得等待同为 200ms 的 Sender 定时器而被下一帧代际替换饿死；写入强度必须保持原样，且不得被标记为安全停止。 | Service + fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.dispatch-write-failure-revokes-once-and-stops-refreshes` | Manager 代际仍有效时，最终 transport 返回 `false` 必须只回报一次物理写失败并停止周期刷新；不得继续写入旧帧 | Service + failing fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.dispatch-write-error-revokes-once` | 最终 transport 异步抛错必须等价于一次物理写失败：回调一次、停止发送器且不遗留未处理异步异常 | Service + throwing fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.stale-dispatch-never-reaches-transport` | dispatch 代际在首个 tick 前失效时，Sender 不得编码或调用 transport，也不得将其误报为写失败 | Service + stale dispatch + fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.started-superseded-write-still-reports-its-failure` | 已实际开始的旧 dispatch 在被新帧替换后才写失败时，Sender 必须仍通知旧 dispatch；只有尚未写入的过期 dispatch 才可静默丢弃 | Service + controllable fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.dispatch-write-timeout-revokes-once` | 最终 transport 写入超过 Sender 截止时间时必须回报一次失败并停止周期刷新；迟到完成不得恢复旧输出 | Service + controllable fake profile output transport | ✅ | 同上 |
| `core.bluetooth.sender.profile-output.requires-active-session` | 未显式激活账户会话时，Profile-aware sender 必须拒绝 `DeviceSignal`，不保存待发信号、不启动定时器且不路由输出 | Service + fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output.adapts-existing-ble-signal-producers` | 既有业务仍提交 `BleSignal` 时，Profile-aware sender 必须在 sender 边界转换为 `DeviceSignal`，并保持强度、时长和延迟的旧五字节编码结果 | Service + fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |
| `core.bluetooth.sender.profile-output.forwards-session-generation` | Profile-aware sender 在 transport 支持会话代数校验时，必须将激活时捕获的 generation 透传到最终输出写入，避免已注销会话的迟到包写入 | Service + session-aware fake profile output transport | ✅ | `test/core/bluetooth/ble_signal_sender_test.dart` |

#### 3.1.15 设备输出路由 `BleDeviceOutputRouter`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.output-router.routes-each-target-to-its-own-sender` | 两个 ready 目标提交逻辑信号时，Router 必须只驱动目标设备自己的 Sender/transport，设备 A 不得向设备 B 输出 | BLE Core service + two fake profile transports | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.exposes-profile-only-for-exact-session` | ready 输出域只向当前 exact session 返回已确认 Profile ID；过期 session 或域失效后不得继续暴露该 Profile。 | BLE Core service + fake profile transport | ✅ | 同上 |
| `core.bluetooth.output-router.rejects-stale-or-unregistered-target` | 未登记目标或同一逻辑设备的过期 `connectionSessionId` 必须拒绝，不得启动 Sender 或写入 transport | BLE Core service + fake profile transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.requires-logical-id-and-positive-session-id` | Router 不得登记空 `logicalDeviceId` 或非正 `connectionSessionId` 的 target；无效 target 的提交必须被拒绝 | BLE Core service + fake profile transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.replacement-invalidates-old-generation` | 为同一逻辑设备登记新连接代次时，Router 必须先停止/解绑旧 Sender；旧 target 的提交和安全停止均不得写入新 Session | BLE Core service + two fake profile transports | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.stop-invalidate-and-publish-availability` | 精确目标的停止与失效必须只影响该域、发送安全停止并将 availability 从 ready 发布为 unavailable | BLE Core service + fake profile transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.forwards-session-generation-to-transport` | 目标域带有账户 session generation 且 transport 支持校验时，Router 创建的 Sender 必须将 generation 透传到最终 Profile 输出写入 | BLE Core service + session-aware fake profile transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.stale-invalidate-does-not-remove-replacement` | 同一逻辑设备已被新连接代次替换后，旧 target 的失效回调不得移除或停止新域 | BLE Core service + replacement fake transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.replacement-publishes-old-target-unavailable` | Session 替换时旧 target 的 availability 必须从 ready 变为 unavailable，避免旧页面继续将其显示为可控 | BLE Core service + fake profile transport | ✅ | `test/core/bluetooth/ble_device_output_router_test.dart` |
| `core.bluetooth.output-router.fans-single-arbitrated-signal-to-explicit-targets` | 同一已仲裁信号发往显式多目标时，Router 必须分别驱动每台 ready 外设的独立 Sender/transport | BLE Core service + Router + two fake targets | ✅ | 同上 |
| `core.bluetooth.arbitrator.router-dispatches-authorized-source-to-explicit-targets` | Router 构造的仲裁器只接受已授权来源，并将同一信号分发到显式的多个 ready target | BLE Core integration + Router + two fake targets | ✅ | 同上 |
| `core.bluetooth.output-router.partial-target-failure-preserves-ready-deliveries` | 部分 target 过期或不可用时，Router 必须返回逐目标结果，并继续向其余 ready target 投递 | BLE Core service + Router + ready/unavailable fake targets | ✅ | 同上 |
| `core.bluetooth.output-router.safety-stop-attempts-every-explicit-target` | 多目标安全停止必须尝试每一台显式 target；个别写入失败必须在逐目标结果中可见，不能阻断其他停止 | BLE Core service + Router + failing fake target | ✅ | 同上 |

#### 3.1.16 信号仲裁 `BleSignalArbitrator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.arbitrator.router.*` | 仲裁器仅面向共享 Router 的显式 confirmed target；覆盖授权、独占、会话终止、lease 安全停止与多目标扇出 | Service + Router fake targets | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.lease.rejects-logical-device-mismatch` | 业务提交必须显式携带 `logicalDeviceId`；与 Lease 所属逻辑设备不一致时，仲裁器必须拒绝，且不得写入任何 transport | Service + Router fake target | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.lease.rejects-late-session-output` | Router 将同一逻辑设备替换为新 `connectionSessionId` 后，旧 Lease 的迟到输出必须被拒绝，既不得写到旧连接，也不得误写到新连接 | Service + replacement Router targets | ✅ | `test/core/bluetooth/ble_signal_arbitrator_test.dart` |
| `core.bluetooth.arbitrator.lease.release-after-session-replacement-preserves-new-session` | 旧 Lease 在 Session 替换后释放时只能尝试旧 target 的安全停止；新 Session 不得收到错误停止，且随后可正常取得新 Lease 并输出 | Service + replacement Router targets | ✅ | 同上 |

#### 3.1.17 Telemetry 解码 `BleDeviceReadDecoder`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.telemetry.decoder.decodes-registered-values` | 已注册的 serial number、battery level 等语义 role 必须解码为中立 telemetry 值，不向调用方暴露 UUID 或原始 GATT 特征 | Domain / pure decoder | ✅ | `test/core/bluetooth/ble_device_read_decoder_test.dart` |
| `core.bluetooth.telemetry.decoder.ignores-unregistered-role` | 工厂码等未注册 role 必须返回未处理结果，不能作为协议错误或遥测事件发布 | 同上 | ✅ | 同上 |
| `core.bluetooth.telemetry.control-source.remains-unregistered` | 即使 Profile 保留 `F260` 元数据，控制源也不得进入连接时读取、订阅、解码或设备信息发布链路；当前控制仅依赖确认后的连接状态与 `F320` 输出 | 同上 | ✅ | 同上 |
| `core.bluetooth.connection.profile-session.control-source-metadata-is-not-read-or-subscribed` | 已确认连接即使发现 Profile 的 `F260` 读写通知元数据，也不得对其 read、subscribe 或 write；控制必须直接通过连接状态和 `F320` 进行 | Provider / 连接会话 + fake GATT | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.telemetry.decoder.rejects-invalid-length-and-range` | 已注册的单字节 telemetry 在空值、多字节、电量超出 0–100 或剩余待机时间超出协议 0–60 分钟时，必须返回带 role 和原因的结构化 decode failure | 同上 | ✅ | 同上 |
| `core.bluetooth.telemetry.decoder.rejects-invalid-utf8` | 已注册的文本 telemetry 遇到非法 UTF-8 时，必须返回结构化 decode failure，不能以替换字符伪造设备资料 | 同上 | ✅ | 同上 |

### 3.2 流程集成测试

#### 3.2.1 候选 → 会话 → 输出

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.connection.profile-output.rejects-without-confirmed-session` | 没有 ready `BleDeviceSession` 时，Manager 必须拒绝普通输出和全零安全停止输出，不得回退到任何旧特征句柄 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-session.confirms-and-writes-output` | `BleDiscoveredDevice` 经 Candidate → Session 确认 Profile 后，Profile ID 与端点均匹配的 `BleDeviceOutput` 才可写入对应 GATT 特征 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.exposes-confirmed-serial-for-registry-identity` | 声明 `serialNumber` 的 Profile 完成 GATT 确认后，Manager 必须读取并暴露非空 `2A25`，供 Registry 身份归并消费 | Connection manager + fake GATT serial | 🟡 | 同上 |
| `core.bluetooth.connection.profile-output.rejects-profile-endpoint-and-stale-session` | 已确认 Session 仍必须拒绝错误 Profile、错误端点及失效账户 session generation 的输出 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.disconnect-closes-session-and-rejects-output` | 候选建链必须激活传入的恢复意图；主动断开必须先发布 `disconnecting` 并同步撤销恢复授权，随后关闭 Session、断开底层设备并拒绝后续 Profile 输出 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.disconnect-cancels-telemetry-before-link-close-and-allows-first-reconnect` | 已订阅 Profile telemetry 时，主动断开必须先取消通知（关闭 CCCD）、再关闭物理链路；完成后 Session 必须清空，Registry 的单 Manager 适配器须允许首次重新建链 | Connection manager + Registry adapter + controllable fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.registers-and-invalidates-output-router-target` | Session/Profile 确认后，Manager 必须以当前设备与 `connectionSessionId` 登记 Router target；主动断开必须撤销同一 target，不能遗留可用输出域 | Connection manager + fake platform BLE + Router | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.telemetry-reads-and-notifies` | confirmed Session 必须仅通过 Profile 角色从 GATT 读取序列号、电量并订阅后续电量通知，供 Manager 的中立 telemetry 投影使用；不得依赖旧裸连接初始化 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.link-loss-invalidates-output-router-target` | 新 Session ready 后发生底层断链时，Manager 必须立即撤销该 target 的 Router 输出域，避免旧连接仍被视为可控 | Connection manager + controllable fake platform BLE + Router | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.nonrecovering-link-loss-cancels-telemetry-and-ignores-late-notifications` | 不带恢复授权的链路丢失必须取消 telemetry 订阅；旧 characteristic 随后迟到的通知不得再更新设备信息流 | Connection manager + fake platform BLE + telemetry characteristic | ✅ | 同上 |
| `core.bluetooth.connection.profile-session.candidate-replacement-cancels-old-telemetry-before-subscribing-new-session` | 新候选替换当前 Session 时，必须先取消旧 telemetry 订阅、关闭旧链路，再为新 Session 建立订阅，确保生命周期顺序可观察 | Connection manager + fake platform BLE + telemetry characteristic | ✅ | 同上 |
| `core.bluetooth.connection.profile-session.link-loss-cancels-old-telemetry-before-recovery-and-new-session-only-receives-new-notifications` | 带恢复授权的断链必须先取消旧 telemetry；恢复中的旧通知不得污染状态，重新 ready 后只有新 Session 的通知可更新 telemetry | Connection manager + controllable fake platform BLE + telemetry characteristic | ✅ | 同上 |
| `core.bluetooth.connection.profile-session.link-loss-recovers-active-request` | 已确认的 `whileRequestIsActive` request 遇到 `linkLost` 时，Manager 必须新建 Session、递增 `connectionSessionId` 并重新进入 ready；恢复不依赖 Feature 再次点击连接 | Connection manager + controllable fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.unbound-recovery-locator-never-starts-private-scan` | 未由 Registry 或测试夹具显式注入恢复候选定位器时，Manager 必须结束恢复授权且不得启动私有 Discovery/Scanner | Connection manager + fake scan source + no recovery locator | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.link-loss-keeps-reconnecting-during-recovery` | 已授权的意外断连从退避、重新扫描到 GATT/Profile 身份确认结束前必须持续发布 `reconnecting`，不得提前发布 `disconnected` 使 UI 错误显示未连接 | Connection manager + blocked recovery delay + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection-registry.recovery-discovery-is-shared-with-ui-rescan` | 自动恢复已持有 Discovery 时，UI 以不同展示 timeout 重新扫描必须加入同一发现流；恢复与 UI 都收到候选，底层 discovery 不得启动第二次 | Registry + recovery-aware fake manager + shared fake discovery | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `controller-connection.rescan-joins-recovery-discovery-without-scan-error` | Controller 在恢复扫描进行中重新扫描时必须释放旧 UI 订阅并加入共享 Discovery；不得停止恢复扫描、不得启动第三个发现任务，也不得显示“扫描失败” | Controller flow + Registry adapter + recovery-aware fake manager/discovery | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-scans-and-rejects-different-platform-device` | 自动恢复必须重新扫描；仅扫描到不同 `platform device.id` 时不得直连同名/同 Profile 候选，耗尽后必须保持不可用并撤销恢复授权 | Connection manager + fake scanner + fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-rejects-serial-identity-mismatch` | `serialNumber` 身份策略的恢复即使扫描命中相同平台 ID，也必须在连接后读取 `2A25`；序列号变化时必须关闭新 Session、禁止恢复 ready/输出并在耗尽后撤销授权 | Connection manager + fake scanner + fake GATT serial + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-restores-matching-serial-identity` | `serialNumber` 身份策略在扫描命中、Profile 确认且新旧 `2A25` 相同的情况下，必须允许创建新 Session、更新 sessionId 并恢复 ready | Connection manager + fake scanner + fake GATT serial | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-rejects-empty-serial-identity` | 恢复候选的 `2A25` 为空时不能退回平台 ID 或旧序列号；必须关闭 Session、保持输出不可用并在受限尝试后撤销授权 | Connection manager + fake scanner + fake GATT serial + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-rejects-unreadable-serial-identity` | 恢复候选的 `2A25` 读取异常时必须按身份校验失败处理；不得复用旧 Session 或退回平台 ID，受限重试耗尽后撤销授权 | Connection manager + fake scanner + throwing fake GATT serial + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-scan-error-never-connects-cached-device` | 扫描基础设施报错时，恢复不得复用缓存平台对象直接建链；每次扫描错误均视为一次失败，耗尽后进入终态 | Connection manager + throwing fake scanner + fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.manual-retry-supersedes-inflight-link-loss-recovery` | 自动恢复已进入原生建链时，用户对同一候选发起的新连接必须使旧恢复代次失效；旧回调不得迟到发布 ready、不得占用新的 Session，最终仅新请求进入 ready | Connection manager + controllable fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.recovery-exhaustion-revokes-intent-and-publishes-terminal-state` | `whileRequestIsActive` 的有限恢复尝试全部失败后，Manager 必须撤销恢复授权、清空 Session，并发布 Registry 可观察的终态；不能只让 UI 显示未连接而保留 Profile 名额 | Connection manager + failing fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-session.incompatible-device-cleans-manager-state` | 连接后缺少 Profile 所需 GATT 结构时，Manager 必须透出失败、断开底层设备、清空 active session/Profile 并拒绝后续 Profile 输出 | Connection manager + incompatible fake platform BLE + custom Profile | ⏳ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.rejects-unavailable-candidate` | Feature 交回已失效或不属于当前发现轮次的候选时，Manager 必须返回 `candidateUnavailable`，且不得发起平台连接 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.confirms-profile-and-returns-session` | 候选经扫描缓存、GATT 确认后，Manager 必须返回结构化成功结果（候选、设备、sessionId），并在 ready 后公开同一 `connectionSessionId`；保存确认 Profile 并进入 ready | Connection manager + fake discovery source/profile + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-structural-rejection` | 必需 GATT 服务缺失时，Manager 必须将 Session 的结构校验失败映射为 `incompatibleDevice`，并保持不可写、已断开状态 | Connection manager + fake discovery source/profile + incompatible fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-identity-rejection` | 身份特征读取值不匹配时，Manager 必须映射为 `identityVerificationFailed`，不得以 Profile 或 UUID 细节泄漏给 Feature | Connection manager + fake discovery source/profile + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-gatt-discovery-failure` | GATT 服务发现失败时，Manager 必须返回 `gattDiscoveryFailed`，并完成 Session/物理链路清理 | Connection manager + fake discovery source/profile + failing fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-ambiguous-profile` | 多个候选 Profile 均通过确认时，Manager 必须返回 `ambiguousProfile`，不能按注册顺序任选一个 | Connection manager + fake discovery source/two profiles + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-link-failure` | 物理建链失败时，Manager 必须返回 `linkFailed`，不抛出供 Feature 解析的底层异常 | Connection manager + fake discovery source/profile + failing fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.cancellation-returns-cancelled` | Feature 撤销仍在进行的候选建链时，Manager 必须停止该次 Session、清理物理链路并返回 `cancelled`；不得由迟到成功结果重新进入 ready | Connection manager + controllable fake discovery source/platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.maps-operation-failure` | Session 产生未被其他稳定分类覆盖的运行期失败时，Manager 必须返回 `operationFailed` 并清空不可写会话；不得向 Feature 泄漏异常文本 | Connection manager + failing fake session/platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.none-policy-does-not-recover-link-loss` | `BleConnectionRequest.none` 的 Profile Session 意外断链后必须保持 disconnected，不能创建第二次原生连接 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.while-active-recovers-link-loss-with-confirmed-session` | `whileRequestIsActive` 的 Profile Session 链路丢失后必须经 Coordinator 新建 Session、重新确认 Profile，并进入新的 ready 会话 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.user-disconnect-cancels-profile-recovery` | Profile Session 的恢复退避期间用户主动断开时必须撤销请求，后续不得再创建原生连接 | Connection manager + controllable fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.recovery-exhaustion-keeps-output-unavailable` | Profile Session 的恢复尝试耗尽后必须清空 Session/Profile 和可写状态，不能遗留旧 ready 输出路径 | Connection manager + failing fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.replacement-cancels-stale-profile-recovery` | 新候选连接请求必须撤销旧请求退避中的恢复；旧回调释放后不得额外建链或覆盖新 ready Session | Connection manager + controllable fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.candidate-connect.dispose-cancels-profile-recovery` | Manager 销毁时必须撤销 Profile Session 的退避恢复；迟到回调不得再创建平台连接 | Connection manager + controllable fake platform BLE + controllable delay | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-output.normal-write-drops-while-busy-safety-queues` | 已确认 Session 的 `writeOutput` 在 GATT 忙时丢弃普通帧；安全停止可排队等待当前写入完成，且调用方只得到 `false` 而非队列取消异常 | Connection manager + fake platform BLE | ⏳ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-output.disconnect-cancels-queued-safety-stop` | 断开或 dispose 时取消尚未执行的 Profile 安全停止输出；`writeOutput` 以 `false` 返回，不向调用方泄露取消异常 | Connection manager + fake platform BLE | ⏳ | `test/core/bluetooth/ble_connection_manager_test.dart` |

#### 3.2.2 扫描、发现与候选交接

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.connection-registry.shares-discovery-and-routes-confirmed-device` | Registry 必须独占 Discovery、向多个 Feature 订阅者复用同一发现流；最后一个订阅者离开后才停止扫描，并用缓存的完整候选建链 | Registry + fake discovery / fake manager / identity resolver | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `core.bluetooth.composition.registry-owns-independent-discovery-provider` | 生产组合中 Registry 必须直接使用独立 Discovery provider；替换单例 Manager 不得改变扫描来源或重新把 Discovery 绑定回 Manager | Provider composition + fake discovery + real manager | ✅ | `test/core/bluetooth/ble_connection_composition_test.dart` |
| `core.bluetooth.composition.profile-catalog-is-shared-and-immutable` | 共享 Profile catalog 必须是不可变的唯一配置来源，供 Registry Discovery 与各 Manager 使用，避免广播筛选与连接确认的 Profile 集合漂移 | Provider composition | ✅ | 同上 |
| `core.bluetooth.composition.injects-shared-output-router` | Core BLE 组合层必须创建唯一 Router，并把同一实例注入单设备 Manager 与 Registry；Router 不得再由 Manager 创建或拥有生命周期 | Provider composition | ✅ | `test/core/bluetooth/ble_connection_composition_test.dart` |
| `core.bluetooth.composition.production-arbitrator-and-factory-share-router-targets` | 生产仲裁器、Registry Factory 和 Registry 必须使用同一全局 Router；仲裁器向确认的 `logicalDeviceId + connectionSessionId` target 提交后，仅该 target 的 transport 收到输出 | Provider composition + Router + recording transport | ✅ | `test/core/bluetooth/ble_connection_composition_test.dart` |
| `core.bluetooth.composition.shared-router-provider-disposal-cleans-targets` | 应用容器销毁时，共享 Router 必须撤销所有 target 并对仍可用的 transport 尝试安全停止；不得遗留可输出域 | Provider lifecycle + Router + recording transport | ✅ | 同上 |
| `core.bluetooth.composition.registry-uses-manager-factory-not-legacy-manager` | 生产 Registry 初始化必须读取 Manager Factory，且不得实例化迁移期的单例 Manager Provider 或使用其 Adapter | Provider composition | 🟡 | 同上 |
| `core.bluetooth.composition.arbitrator-uses-router-not-legacy-manager` | 生产仲裁器必须只注入共享 OutputRouter；初始化仲裁器不得创建或读取单例 Manager Provider | Provider composition + observer | 🟡 | 同上 |
| `core.bluetooth.composition.manager-disposal-preserves-injected-router` | 注入共享 Router 的 Manager 销毁时不得关闭 Router；其他设备 Entry 仍必须能够登记 ready target 并继续路由输出 | Provider composition + shared Router | ✅ | `test/core/bluetooth/ble_connection_composition_test.dart` |
| `core.bluetooth.composition.manager-factory.creates-independent-managers` | Registry Manager Factory 每次调用必须生成不同的 Manager；每个实例共享同一 Platform Adapter 派生的设备查找器、Profile Resolver 与 OutputRouter，但不得共享连接生命周期状态 | Provider composition | 🟡 | 同上 |
| `core.bluetooth.connection-registry.publishes-entry-scoped-immutable-telemetry-snapshots` | Registry 必须将每个 Entry Manager 的 telemetry 合并为按 `logicalDeviceId` 隔离的不可变快照，并通过 `watchConnections()` 重新发布；设备信息和连接记录不得读取单例 Manager | Registry + fake per-entry manager | 🟡 | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `controller-connection.projects-profile-recovery-lifecycle-to-ui` | Controller 设备信息 UI、本地绑定、连接日志与后端连接记录必须读取当前 `logicalDeviceId` 的 Registry Entry 快照；telemetry 更新只影响该设备，后端保留旧 `deviceSn` 并追加逻辑/平台 ID | Flow + Registry fake manager + recording history repository | 🟡 | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.runtime-catalog.projects-multi-product-state` | RuntimeCatalog 同时存在 ONE 和 MIO 时，必须保留两个独立逻辑设备快照及各自遥测；选择 MIO 后移除 MIO 只能清除当前目标，不能改写仍在线 ONE 的状态。 | Provider + RuntimeCatalog fake | 🟡 | 待补充 |
| `device.connection-store.rejects-unknown-target-without-fallback` | 请求不存在的逻辑设备作为当前目标时，Store 必须保持未选择；即使存在 ready Entry 也不得自动回退到它。 | 同上 | 🟡 | 同上 |
| `controller-connection.selects-current-device-without-changing-registry-lifecycle` | 用户切换 Controller 的当前操作 `logicalDeviceId` 时，页面和控制输出必须投影到所选 Entry；不得发起任何 Registry 连接、断开、替换或销毁操作，其他设备生命周期保持不变 | Provider/Flow + Registry snapshot fake | 🟡 | 同上 |
| `controller-connection.selected-unavailable-device-never-falls-back-to-another-output` | 已选 Entry 处于恢复中、断开或不可输出时，Controller 控制输出必须不可用；不得因另一台设备 ready 而隐式换目标 | Provider/Flow + Registry snapshot fake | 🟡 | 同上 |
| `controller.connection.current-device-selector.invokes-target-picker` | 设备状态卡必须提供可访问的“选择当前操作设备”入口，并把用户操作交给 Controller 页面目标选择器 | Widget + callback fake | 🟡 | `test/features/controller/presentation/controller_device_status_card_test.dart` |
| `controller.connection.current-device-picker.selects-page-target-without-registry-action` | 用户从 Controller 页面设备选择器选中另一台 Entry 后，页面必须更新到该 Entry；选择器本身不得触发 BLE 生命周期操作 | Widget + mutable Flow | 🟡 | `test/features/controller/presentation/controller_product_page_test.dart` |
| `device.history.connection.serializes-contract` | 后端连接记录必须保留旧 `deviceSn`，并在有值时追加 `logicalDeviceId`、`platformDeviceId`；未提供新字段时请求体必须保持旧契约 | Repository + recording HTTP adapter | 🟡 | `test/features/device/data/device_history_repository_test.dart` |
| `core.bluetooth.connection-registry.recovery-discovery-is-shared-with-ui-rescan` | 自动恢复与 UI 重扫必须加入同一 Registry Discovery；不同展示 timeout 不得导致第二个底层扫描 | Registry + recovery-aware fake manager + shared fake discovery | ✅ | `test/core/bluetooth/ble_connection_registry_test.dart` |
| `controller-connection.rescan-joins-recovery-discovery-without-scan-error` | Controller 重新扫描时必须重新订阅 Registry 的共享流，而不是依赖 Manager Discovery；恢复扫描不得被中断或显示为扫描失败 | Controller flow + Registry adapter + fake discovery | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `BLE-participant-closes-output-before-disconnecting` | 会话终止时必须先完成安全停止，再由 Registry 停止共享 Discovery 并断开所有活动连接；扫描清理失败不得阻断断开 | Session participant + callback fake | ✅ | `test/core/bluetooth/ble_session_participant_test.dart` |

#### 3.2.3 连接、断连与自动恢复

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.connection.coalesces-same-device-requests` | 自动单设备选择与用户点击等并发入口请求同一设备时，复用同一个连接 Future，只能发起一次原生 `connect` | Service + fake BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.signal-recovery.requires-user-intent` | 初始未连接且不存在本次进程内的用户连接意图时，信号恢复检查必须返回 `false`，不得调用平台 `connect` 或自行开始重连 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.stale-disconnect.preserves-new-ready-session` | 重连/断开后，旧连接代数残留的平台断开事件不得覆盖新会话状态，也不得把旧特征继续用于写入 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.discovery-failure.cleans-session` | 服务发现或必需写特征缺失时，主动断开物理链路、清空特征和当前设备，并最终发布 `disconnected` | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.user-disconnect.blocks-stale-reconnect` | 用户主动断开后清除内存连接意图；随后旧平台断开事件不得触发自动重连 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.device-info.reads-notifies-and-merges` | 设备信息特征的首次读取和后续通知正确解析电量、名称、档位、模式、剩余时间和控制源，并以增量合并形式发布 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.platform-options.preserve-connect-scan-write` | 管理器经适配器发起连接时固定传 `autoConnect: false` 与 15 秒超时；扫描传入调用方 timeout 与 Android 定位参数；写入按特征 `writeWithoutResponse` 属性选择模式 | Connection manager + recording fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.reconnect.cancels-stale-subscriptions` | 断开或重连后，旧信号通知、设备信息通知和旧特征流不得再更新当前会话数据 | Connection manager + fake platform BLE | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-resolves-gatt-roles-and-model-read` | manager 使用注入 Profile 时，必须读取 `readExpectations` 完成型号确认，再从 Profile 的 service/characteristic → role 映射定位写特征并解析状态；不得依赖旧设备 UUID 才能连接、读取单电机状态或写入 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-rejects-mismatched-model-and-cleans-session` | 候选 Profile 的型号特征读取值不满足 `readExpectations` 时，manager 必须拒绝建立可写会话、主动断开物理链路并清空已选 Profile；不得回退为未知型号继续发送 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.profile-prefers-explicit-signal-notify-and-clears-selection` | Profile 同时声明独立 `signalNotify` 时，manager 必须订阅该状态特征而非写特征；用户断开后必须清空 `activeProfile`，避免下个会话复用旧型号 | Connection manager + fake platform BLE + custom Profile | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `core.bluetooth.connection.operation-timeout.releases-queue-and-degrades` | 服务发现、读、订阅或写入超时后，队列不被永久占用；必需通路失败清理会话，可选设备信息失败不阻断可写连接 | Connection manager + fake platform BLE + fake clock | ✅ | `test/core/bluetooth/ble_connection_manager_test.dart` |
| `controller-connection.projects-profile-recovery-lifecycle-to-ui` | Flow 必须订阅 Registry 快照，并以 `logicalDeviceId` 保存每台已确认设备的状态；验证 `reconnecting → disconnected → ready` 的逐设备投影。成功结果的非空 ID 还必须写入当前目标和本地绑定，后者同时保留平台 ID 与可用序列号 | Feature integration + Registry + fake Manager + ProviderContainer | 🟡 | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller-connection.projects-disconnecting-before-terminal-disconnected` | Registry Entry 发布 `disconnecting` 时，Flow 的对应 `logicalDeviceId` 必须先投影为 `disconnecting`；随后 Entry 移除后的空快照必须保留该 ID 的 `disconnected` 终态，不能继续显示“连接中” | Feature integration + Registry + fake Manager + ProviderContainer | 🟡 | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller-connection.disconnect-without-active-logical-device-does-not-use-legacy-manager` | 尚未选择当前 `logicalDeviceId` 时，断开操作只能停止 Controller 的扫描/选择状态，不得调用全局单例 Manager 的无范围断开 | Feature integration + Registry + fake legacy Manager | 🟡 | 同上 |
| `controller-connection.flow-uses-registry-not-legacy-manager-provider` | 初始化 Controller 连接流必须创建并订阅 Registry；测试容器不需要 legacy Manager override | Provider composition + observer | ✅ | 同上 |

#### 3.2.4 Flutter / Unity 状态反馈

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.disconnect-notice.shows-on-flutter-surfaces` | Registry Entry 快照由 `ready` 跃迁至非 ready/移除时，根级监听器必须在当前 Flutter 页面根 Overlay 显示一次“蓝牙已断开”，不依赖控制器页是否已挂载 | Widget + fake Registry Entry | ✅ | `test/shared/widgets/bluetooth_disconnect_notice_listener_test.dart` |
| `core.bluetooth.disconnect-notice.suppresses-while-unity-visible` | Unity 原生界面正在前台时发生同一 Registry Entry 断开跃迁，根级 Flutter 提示不得创建；Unity 内提示由原生/Unity 层负责 | Widget + fake Registry Entry + Unity 可见状态 | ✅ | `test/shared/widgets/bluetooth_disconnect_notice_listener_test.dart` |
| `core.bluetooth.scan-empty-notice.shows-on-flutter-surfaces` | 控制器扫描超时产生“未搜索到设备”信息时，根级监听器必须在当前 Flutter 页面根 Overlay 显示一次，不依赖发起扫描的控制器页是否仍挂载 | Widget + mutable connection flow | ✅ | `test/features/controller/presentation/controller_connection_notice_listener_test.dart` |
| `core.bluetooth.scan-empty-notice.suppresses-while-unity-visible` | Unity 原生界面正在前台时发生同一扫描超时，信息必须被消费但不得创建 Flutter 提示；Unity 内反馈由原生/Unity 层负责 | Widget + mutable connection flow + Unity 可见状态 | ✅ | `test/features/controller/presentation/controller_connection_notice_listener_test.dart` |

#### 3.2.5 硬件在环回归

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.bluetooth.hardware.scan-connect-discover` | 在已开启蓝牙、已授权权限的真机上扫描到目标外设，选择后连接并发现写特征；验证 Android/iOS 系统限制和实际 UUID | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 真机回归清单 |
| `core.bluetooth.hardware.write-and-stop` | 真机连接后改变摇摆/震动强度、切换波形并归零，确认设备实际响应且最终停止包生效；覆盖 `writeWithoutResponse` 的固件兼容性 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 真机回归清单 |
| `core.bluetooth.hardware.link-loss-and-recovery` | 外设关机、离开范围或 App 前后台切换导致链路丢失后，界面归零；仍有用户连接意图时按上限恢复，主动断开时绝不重连 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 真机回归清单 |
| `core.bluetooth.hardware.adapter-off-and-permission-denied` | 蓝牙关闭、权限拒绝/撤销及恢复后，扫描给出可恢复错误，不残留扫描或连接会话 | 硬件在环 / 可选 Patrol UI 驱动 | ⏸️ | 真机回归清单 |
