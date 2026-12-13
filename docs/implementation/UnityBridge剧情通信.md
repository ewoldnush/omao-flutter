# UnityBridge剧情通信

## 1. 功能说明

Unity 负责剧情表现并输出既有的逻辑信号；Flutter Story Bridge 通过 Device 获取实际连接设备及其输出能力，负责能力适配、设备目标集合及逐设备信号分发，不识别具体产品。Unity 代码和消息结构保持现状，不承担型号识别、设备选择、BLE 连接或协议编码。

2026-12-08 确定并于 2026-12-09 修订的目标设计见 2.3：Bridge 按 Device 提供的 supportedChannels 过滤信号（MIO 因仅支持 vibration 而过滤 swing）；预先完成设备、能力及授权准备，准备好后才向 Story/Unity 发布可用。播放采用已确定的 v19 兼容策略：新进入 / Flutter 下一篇重置开启，普通 false 后合法非零信号可恢复原有效播放范围；这是已接受的兼容性降级，不作为设计漏洞。连接恢复本身只恢复可用性，强制关闭后仍需有效 true 或明确的新进入操作，无需退出重进。命令按 Bridge 接收语义判断，不能证明它产生于恢复之后，跨 visit 和同 visit 跨重连的无标识迟到消息均存在协议限制。ONE 与 MIO 各自按能力接收信号。该节为待实施设计，不能视为已经实现；数据与 visit 生命周期沿用 2.1、2.2 的现有机制。


2026-12-12 补充的入口生命周期方案见 2.4：实名认证检查可能重建同账号的用户存储，页面不得长期持有可重建的数据 service；入口、显示结果和退出由稳定协调器管理。本节为待实施方案，不代表当前工作区的修复已完成或通过验收。

## 2. 组件说明


### 2.1 通信数据服务 `StoryDataBridgeService`

`StoryDataBridgeService` 是用户数据作用域内的 Unity 剧情数据适配层。它可随当前账号的 `UserStorage`、数据库和 `StoryRepository` 重建；因此只处理可重建的数据读写与协议 payload，绝不持有跨 Unity Story visit 存续的 BLE 控制权。

#### 职责

- 基于当前 `SessionLifecycle.activeLease` 同步单个剧情或全目录的账号进度；服务端刷新失败时保留本地检查点兜底。
- 按固定顺序向 Unity 发送 `userProgress` 和 `restoreUnlockProgress`，并生成兼容的 `payloadJson`、章节完成集合和检查点列表。
- 上述“发送”只描述数据和调用顺序，不表示两条消息是 Unity 消费侧的原子事务；部分发送、重复和发送结果的证据等级按 2.4 处理，现有 void sender 返回不能证明送达。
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
- 为每次取得分配单调递增的 `token`，并记录 `sessionGeneration`；Flutter 持有 token 的迟到退出回调只能匹配旧 token，不能释放新 visit；不带 token 的原始 Unity 消息存在下述协议限制。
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

当前仍受协议或原生环境限制：`requestExit` 消息尚未携带 Unity visit/token，Flutter 无法将迟到退出精确归属到旧账号 visit；本次不修改 Unity，因而该限制继续存在，不能宣称 Flutter 本地 token 已解决无标识消息的跨 visit 归属。Android/iOS Unity Activity 的后台、系统回收和快速重入，也仍需原生真机回归。

实现位置：`lib/features/story/application/services/story_control_lease_coordinator.dart`。

<br>
<br>

### 2.3 Unity Device Bridge：设备准备与剧情信号适配

#### 强制架构约束：Unity 保持不变，Bridge 统一承担适配

**Unity 代码和对外通信接口不做任何修改，这是本架构的强制要求。**实现、修复和验收均须在该边界内完成，不以升级 Unity 包、修改 C#、增加消息类型/字段、改变既有收发接口，或要求 Unity 实现代次回显、ACK/恢复握手作为前置条件。

- **Bridge 负责识别与门控**：统一解析、校验原始消息，识别当前可观察的 visit/接收阶段、设备就绪与失效状态；维护内部代次、播放闸门、旧任务隔离、超时和失败处理。不识别人类操作来源，也不把接收时补出的身份冒充 Unity 生成时的证据。
- **Bridge 负责剧情侧设备管理与编排**：通过现有 Device 接口获取实际设备、确认能力与授权，管理逐设备绑定、连接恢复、能力过滤、多设备分发、计时与执行顺序，以及退出时及时释放。Unity 不感知产品型号、BLE、设备数量、target、session 或 grant。
- **Bridge 负责兼容与状态同步**：Android/iOS 原生消息桥、Flutter UnityBridge 和组合层 UnityDeviceBridge 共同完成入站上下文、内部版本、状态投递及重同步；Unity 仍只收发原有消息与 payload，所有新增身份/代次均留在 Bridge 内部。
- **Device 保留既有底层职责**：真实产品/Profile 识别、连接准入/上限、授权仲裁、BLE 编码及停止由现有 Device/BLE 完成；本轮 Bridge 直接复用现有控制接口与只读能力投影，不增加 Device 改造项，不按具体产品硬编码。

协议本身缺少源端信息时，由 Bridge 文档明确可实现保证及已知限制，不能转化为 Unity 的新增职责，也不能为了满足验收伪造已解决的保证。后续所有设计、实施位置与验收条目均须遵守本节。

#### Story 与 Bridge 的责任边界

Story 业务只处理剧情、进度、visit 和播放协议，不读取 Device Runtime、target、grant、申请/撤销状态，不等待或重试授权，不根据授权结果编排 UI。Unity 同样只发送一条 swing/vibration 双通道信号流并消费现有状态回包。

设备与输出的准备全部属于应用组合层的 `UnityDeviceBridge` 集成边界：它消费现有 Device 接口，管理确认连接、能力、精确 session、授权、撤销、多设备分发、串行输出和可用状态发布。现有位于 features/story 的 StoryDeviceSignalOutput、StoryControlState 及 Provider 中的设备编排需要迁入这个边界；不能仅改类名后继续把 grant 状态暴露给 Story。可在 `lib/bridges/unity_device/` 落地，避免让 core/platform 反向依赖 Feature。

| 边界 | 职责 |
|---|---|
| Story / StoryDataBridgeService | 剧情数据与进度；发起/结束 visit，处理与设备无关的剧情消息；不持有授权类型 |
| core/platform UnityBridge、原生宿主 | 传输原有消息；状态快照入队、版本闸门和就绪投递，不做业务仲裁 |
| UnityDeviceBridge 集成 | 设备就绪准备、确认授权、失权清理、能力适配、每设备执行器及汇总 ready 发布 |
| Device / BLE | 直接复用现有连接准入、连接上限、授权仲裁、Profile 编码与物理停止；本轮不改代码或接口，Resonance / Controller 没有接线迁移项 |

上文 2.1、2.2 的“当前迁移状态”记录现有生产实现；目标设计中 StoryControlLeaseCoordinator 的 visit token/session 生命周期可保留，但进入/退出回调交给组合层 Bridge，不再把设备租约当成 Story 的业务状态。

#### 对外可用必须已经准备好输出

`ready` 不是“看到了连接”或“将来可以申请”，而是 Bridge 当前已经完成以下检查并安装了可用输出通道：

1. Device 确认该 logicalDeviceId + connectionSessionId 仍是当前连接；在线能力取自该 session 在准入时冻结的 confirmed Profile 事实。通过下述 Bridge 内部兼容读取路径匹配 exact session，不仅凭 DeviceContext.capabilitySource=confirmedConnection 就证明归属，不从历史 binding 推断。
2. Bridge 已通过现有 requestOutput(owner: story) 取得该 exact session 的 grant；原子状态订阅首包及最新 revision 仍通过 state.isActive(grant)。granted 返回本身不是确认。
3. 对应执行器没有安全锁、本地隔离或不可恢复清理，能直接接收本次播放命令和逻辑帧；不需要播放时再申请授权。已确认通道执行自身正常 idle 且最新有效授权状态仍通过 state.isActive(grant) 时，Bridge 停止屏障暂时阻止后继帧提交 Device，不撤销通道就绪资格，也不能取消此前已在途的 BLE 写入；后续合法帧可由 Bridge 执行器接收并等待屏障。

只有满足以上条件的设备进入 Bridge 的 readyOutputs。首次授权准备中、owner 交接中尚无确认 grant、能力 loading、待首包或安全失败都不是 ready。最新授权仍匹配原 grant 时，不能仅因本地 idle pending 或 target 临时投影为 outputStopping 就移除已确认绑定；但收到有效的新 transitioning 即失去发布 ready 的授权证据，立即撤下该分支，不适用正常 idle 保留规则。这些内部阶段不向 Story/Unity 暴露授权字段。

`connected = activeVisit && readyOutputs.isNotEmpty`。一个设备已准备好就可报 true；其他设备仍在准备不影响它。最后一个 ready 输出失效或因 transitioning 无法继续确认授权时，Bridge 先同步解除本地绑定并关闭播放，再主动通知 connected=false、enabled=false，不等停止/释放 Future。只有最新授权仍匹配原 grant 的正常 idle 等待不触发这种失效处理；撤下 ready 不等于断言物理断连、已停止或安全停止失败。

这里保证的是“发布可用时输出条件已经成立”，而不是无线连接未来永不失效。真实断连、撤销或异步写失败仍可能发生在消息送达后；Bridge 负责逐次校验、即时失效与状态通知，不能承诺跨异步时刻绝无故障。Story 不处理这些内部失败。

#### 能力与 exact session：Bridge 内部只读兼容路径

现有公开投影存在信息缺口：DeviceContextAvailable 有 logicalDeviceId、capability 和 capabilitySource，但没有 connectionSessionId；RuntimeCatalog/DeviceTarget 有 exact session，但没有完整能力。把异步 DeviceContext 结果与“此刻的 target”拼在一起，即使前后各读一次 session，也不能仅凭公开模型证明该能力结果属于此 session。不能在 Bridge 给旧 context 补一个当前 session 就声称完成严格匹配。

本轮采用明确的兼容路径：**不修改 Device 代码/接口，允许组合层 Bridge 的单个内部适配器只读现有 deviceContextRuntimeSourceProvider(logicalDeviceId)**。其 DeviceContextRuntimeSource 已把 connectionSessionId 和对应准入条目冻结的 profileFacts 从同一 Runtime 状态一起投影；该路径不经过历史 binding，不依赖给 DeviceContext 新增字段。适配器可落在 `lib/bridges/unity_device/compat/`，不放进 Story，也不放进 core/platform。

1. 按实际 Catalog 设备 ID 读取同一份 source 值，从中同时取得 session 与 profileFacts；缺任一项就不为该分支发布 ready，不从 product、设备名、bindingCache 或静态 Profile catalog 猜测/补齐。
2. 将 profileFacts.capability 的版本及 supportedChannels 复制为 Bridge 私有不可变快照 `(logicalDeviceId, connectionSessionId, capabilityVersion, supportedChannels)`；不把完整 profileFacts、product 或内部 Provider 暴露给 Story/Unity，Bridge 不订阅或使用其中的产品数量来做准入。
3. 准备时匹配当前 Catalog 的 exact session、连接/输出可用状态及现有 DeviceTarget，仍通过原 DeviceControlActions 申请并首包确认 grant；不绕过 target 准入/仲裁。每次异步等待后、安装 ready 前和提交帧前，复核捕获的 session/能力快照及授权仍有效；session 已换或事实缺失就丢弃旧结果并清理匹配绑定，不将旧能力改绑新 session。已确认 grant 的本 Bridge 正常 idle 在最新授权仍匹配时，不因仅有 target=outputStopping 的投影失去 ready；授权流的 transitioning 不属于这一例外。
4. source 的 session/能力变化或条目消失由同一 Bridge 归约入口处理。异常变更不能靠重复 request 抢回同 session；新 session 的准备遵守既有一次准备与关闭播放规则。

该兼容路径牺牲的是 **Bridge 与 Device 内部投影之间的封装稳定性**：它不是新增的 Device 公共能力 API，也不是普通 Feature 的开放入口。本接入方案仅让组合层的单点适配器依赖内部 Provider，Device 内部实现变动时由 Bridge 同步检查这处适配及契约测试；该接入依赖及其代价在本文记录，不扩展 Device 对所有调用方的公共契约。真实产品识别、能力事实生产、session 与授权校验仍归 Device，Bridge 只读并适配；不牺牲 exact-session 隔离、授权确认或 supportedChannels 过滤。

因此本轮选定此现有投影的只读路径，不新增 DeviceContext 字段或 Device 能力 API；放宽的是 Bridge 对内部投影的封装依赖，没有 Device 代码改造前置项。缺少同 session 的能力证据时该分支不能发布 ready，不得用旧 context、历史能力或“提交时由 Manager 拒绝即可”冒充确认可用。Resonance / Controller 继续使用原投影和接口，无需迁移。

#### 正常 idle 不等于输出资源失效

Bridge 内部分开维护“资源就绪”和“后继提交屏障”两个维度：

- `resourceReady`：设备/session 与能力仍确认，grant 最新状态仍匹配，本地执行器无终态或安全锁。readyOutputs 只按该资源事实维护。
- `writeBlockedByIdle`：该同 grant 执行器已登记正常停止，正等待已有 submit 收敛或 idle outcome；它只阻止后续帧进入 Device，不是资源/授权失效，也不修改 Unity 当前播放请求。

只有已确认 ready 的设备、由本 Bridge 在同 exact session/grant 上发起正常 idle，且最新有效授权状态仍通过 state.isActive(grant)，才可保留资源就绪。正常 submitIdle 的等待本身不要求 Device 发布 transitioning；本地停止屏障和 target 的 outputStopping 投影也不是授权状态。不能把首次申请等待、其他 owner 的交接、未知停止、已撤销授权或安全失败当成这种例外。

**transitioning 不做自有 idle 归因，一律撤下匹配分支。**现有公开状态没有在 transitioning 中携带 grant ID 或停止操作身份，Bridge 无法仅凭同 session、有一次本地 idle 在途、revision 更新或 BLE 停止原因，证明原 grant 仍可用。收到同 exact session 的有效新 revision 且 state.isActive(grant) 已不成立时，按 ready 条件不再满足处理；不等待 idle Future，不尝试通过 classifier 将 transitioning 解释为自己的正常停止，也不新增 Device 字段或读取 Manager 私有授权来绕过公开状态。

撤下该 grant 的 ready / activeOutputs 及普通停止兼容绑定，清空该分支待发帧，只取消帧开始 / 到期调度计时器，终结其旧活动绑定；其他健康活动分支继续。全部活动分支失效时按集合规则结束 G、关闭 enabled，connected 仍只按剩余 ready 计算；最后 ready 撤下时才同步为 false/false，并推进既定入站门槛。原 grant 仍保留在下述独立资源台账，保留在途 submit / idle 的完成跟踪及原操作观察 deadline；归属仍未知时不通过另发 idle / release 干预可能正在进行的接管。这是授权可用性证据不足的保守失效，不是 Device 已确认授权撤销，不伪造 safetyStopFailed。

idle 后续返回 accepted 只收尾原 `(exact session, grantId, idleOperationId)` 停止屏障，不恢复已撤下的 ready、兼容范围或 G，也不提交旧后继帧。后续即使再次观察到原 grant 的 granted，也不能自动复活已终结绑定；沿用同 visit 同 session 不重申 / 不自动恢复规则。若某条正常停止路径确实发布 transitioning，该分支同样保守撤下，可能表现为可用状态关闭；只有新 visit 或新物理 session 才按既有准备和清理隔离规则重新评估，同 visit 内进入下一篇也不恢复已终结的授权绑定。这是本轮不改 Device 的明确体验取舍，不承诺所有停止路径都无可用性变化。

| 事件/阶段 | readyOutputs | playbackEnabled / Unity 回包 | 后续帧 |
|---|---|---|---|
| bluetoothSignalEnded、过滤后全零、章节切换发起正常 idle | 保留匹配 grant 的资源 | 保持原值，不发送自动 toggle(false)；原为 true/true 时保持 | Bridge 可接收最新合法帧，但 idle accepted 前不提交 Device |
| Unity toggle(false) 发起正常 idle | 保留匹配 grant 的资源及原有效播放范围 | 本地 enabled=false，connected 保持 true；本条普通停止不立即回灌 false | 合法非零帧可按 v19 兼容规则建立新代次，仍须等 idle accepted 才提交 |
| 关闭 idle 尚未完成时 Unity 再发 toggle(true) | 仍使用已准备资源，不申请 | enabled=true 反映新的 Unity 播放请求，connected 仍 true | 新代次帧等已有 idle accepted 后才可提交 |
| 正常 idle accepted，最新授权仍匹配且绑定未终结 | 资源保持 ready | 不覆盖最新播放命令，不自动重开也不自动关闭 | 仅处理当前有效代次、未过期的最新帧 |
| idle 在途时收到匹配 session 的有效新 transitioning | 立即撤下该 grant 的 ready / 活动绑定；不能凭本地 idle 在途保留 | 按剩余 ready / 活动分支计算，健康分支不受影响；最后 ready 失效则 false/false | 丢弃该分支后继帧，迟到 idle accepted 不恢复绑定，不额外停止新持有者 |
| idle targetUnavailable/grantRevoked/safetyStopFailed 或超时 | 仅移除失败/隔离分支 | 其他活动分支仍有效则保持播放；活动分支全失效则关闭 enabled，connected 按剩余 ready 计算 | 丢弃失败分支后继帧，不越过失败屏障，不清理其他设备 |

上述表格中保留 ready、接受后继请求的各项，均以最新授权持续匹配原 grant、绑定未终结为前提。所有设备仅在正常 idle 等待且授权仍匹配时，readyOutputs 不会因此变空；收到 transitioning 时则执行保守失效规则。“就绪”不承诺立即物理写入，Bridge 正常调度屏障可等待，不能把仍有授权的等待报告成没有设备。下文“活动输出/已接受帧”均指逻辑绑定或接收状态，不证明 BLE 已写入或当前电机正在动作。

验收按事实来源分开，不能为了构造状态修改 Device：

| 验收层次 | 必须覆盖的场景与证据 |
|---|---|
| 未修改真实 Manager 的合同测试 | 经现有合法申请取得 grant；正常 submitIdle 的 outcome 等待中，授权仍 granted 时保留 ready，后继写入被屏障阻止；经现有仲裁允许的申请触发接管，覆盖 Manager 实际可产生的 transitioning、授权替换与停止顺序，Bridge 撤下旧分支且健康设备继续；原 grant 的精确 release 不影响已替换的新 grant。可通过既有测试依赖控制 transport / 停止完成时机，状态必须由 Manager 自己发布，不改 Policy、不增加生产测试钩子、不手改私有 slot |
| 可控 DeviceControlActions / 授权流的 Bridge 单元测试 | 明确模拟 idle 在途时 transitioning、旧 grant 再次 granted、通知延迟 / 乱序 / 重复、idle / release Future 永久挂起、退出后迟到状态；断言路由不复活、台账不丢、操作期限不续期、未知归属不盲发 release、确认原 grant 仍有效时只释放一次，以及同 visit 切篇不恢复旧绑定 |

可控授权流用于防御性状态序列，不证明未修改 Manager 会实际产生原 grant 再次 granted，也不要求真实 Manager 稳定重现任意乱序。真实合同测试验证可实际发生的并发和接管路径，模拟测试补足极端序列；报告须分别标明来源，不能用后者替代前者。仅将 classifier 测试输入设为 true、匹配同 session 或读取 BLE stop reason 不算授权证据，不能以虚构“可证明自有 transitioning”的实现前置条件替代这组规则。

#### 进入、关闭态准备与连接恢复

进入剧情建立 visit 并启动关闭态资源准备，准备期间播放关闭，同时登记一次 v19 进入开启意向；这不等同启动电机。Bridge 为 Device 实际提供的设备按 exact session 申请、订阅首包并核验授权，确认前不发送非零帧。Story 是现有业务输出来源中的最高优先级，准备阶段即可触发 Device 对其他 owner 的停止与交接；此行为是明确的产品规则，按下节执行。

- 首次进入：playbackEnabled=false，readyOutputs 初始为空，登记绑定本次进入的开启意向；先在发布器登记 toggle(false)、connected=false 的关闭快照，再开始内部准备，不等待传输 Future 或 Unity 消费。是否允许开启按下述“初始化关闭 relay 完成”判据及授权确认控制；Unity 缓存 true 本身不能启动本 visit。
- 无设备进入、能力加载或设备尚未准备好：保持 false/false；既有剧情准入允许时可继续纯剧情。Bridge 监听设备事实，Story 不承担初始化授权任务。
- 初始资源就绪：grant 首包确认、执行器可用后才发布 connected=true；初始化门槛已完成且本次进入开启意向仍有效时，消费意向、建立播放代次并同步 enabled=true，不依赖 Unity 再发 true。门槛未完成或意向已取消时仍为 enabled=false；仅处理开闸后新收到的合法帧，不补播准备期间丢弃的信号。
- 进入时已连接设备的首次准备异步完成：不等待全部设备才开始播放；先准备成功的设备启动后，同次进入集合内其余精确会话首次准备成功可补入同一播放代次，只接收补入后的新信号。进入意向已被首台消费，不会撤销其余设备的本次首次补入资格；具体步骤见“首次准备设备补入当前播放”。
- 连接恢复/新设备就绪：Bridge 在关闭的目标分支上完成新 exact session 的准备；成功后才将它加入 readyOutputs，仍不继承旧帧或恢复正强度。
- 全部输出曾失效：恢复成功只发布 true/false，需恢复可用后新接收到、符合当前门槛的 bluetoothToggle(true) 打开闸门；就绪事件自身不续播。“新接收”不证明“新产生”，同 visit 跨重连迟到命令的限制见下文。
- 其他设备仍在播放时局部恢复：其余设备继续；恢复分支可准备并成为 ready，但不偷偷加入当前播放代次。后续停止再播放时，按当时 readyOutputs 建立活动输出集合。
- outputStopping 期间在原 prepareDeadline 剩余时间内保留原 request，不因 target 投影暂时消失而取消 / 重申或重置总预算；确认前不计 ready。到期立即终结准备及首次补入资格并取消原请求，等待、拒绝和撤销均由 Bridge 内部归约。

同一 visit + exact session 的自动准备只做一次；拒绝、已获授权后被抢占或写失败后，不因 ready 刷新、普通信号、toggle 或同 session 恢复循环重申。新 visit 或 Device 确认的新物理 session 是新的准备作用域。安全停止失败继续锁住旧 session；新 session 可准备，但播放闸门仍关闭。连接恢复只是允许准备空闲资源，不恢复旧生产者、旧授权或非零帧。

准备/观察使用有限期限与身份校验，超时结束该准备操作，迟到结果不能安装到当前路由。旧请求取消后若迟到获批，Bridge 立即登记孤立 grant 的清理责任，按最新有效授权事实决定释放或保留未知跟踪，不仅凭 granted 返回直接释放。任意异步步骤复核账号 generation、visit、target/session、准备代次和 grant ID；旧 session 回调不能作用于新连接。

#### 设备准备总期限、首次补入终结与迟到授权清理

**每设备每次准备只使用一个绝对总 deadline，outputStopping 不另开或重置预算。**本轮 Bridge 配置初值为 `preparationTimeout=10 s`，覆盖能力等待、申请结果及授权状态首包，待真机校准；这只是 Bridge 的等待上限，不修改 Device 既有请求、停止或安全锁期限。所有起点和检查均使用本文同一 Dart 常驻单调时钟。

| 阶段 | 起算点与可用期限 | 到期 / 失败处理 |
|---|---|---|
| 建立准备操作 | Bridge 接受一个当前精确 session 并登记本次准备时，立即记录 prepareStartedAtMs 和 prepareDeadline=prepareStartedAtMs+preparationTimeout；在能力读取 / 监听和 requestOutput 之前完成 | 无连接时没有候选，不预挂等待将来连接的准备操作；后续新 session 独立登记 |
| 能力 / 精确目标等待 | 从上述总起点计时，包括能力加载、同 session 事实尚未齐全及可恢复的 target 等待；只使用总 deadline 剩余时间 | 没有能力证据或仍不可申请时终结本次准备，不猜能力、不重新计时 |
| requestOutput.result | 调用现有 requestOutput 后继续使用同一个 prepareDeadline；不从调用时重新给 10 s | 结果拒绝 / 取消立即终结；到期使操作失效并调用原 request.cancel，不等 Future 自己完成 |
| outputStopping / owner 交接 | 保留原申请等待 Device 收敛，但等待包含在本次准备剩余时间内；target 刷新、状态变化和重复 ready 都不续期 | deadline 到达仍未获确认即终结并取消原申请；不重新申请，不改变 Device 正在执行的停止 |
| 已返回 grant、等待状态首包确认 | granted 返回不重置起点；首包须在 prepareDeadline 前确认同一 session / grant 当前 active，并满足能力和执行器要求 | 首包失配立即终结准备并登记清理责任，按台账规则处理；首包未到或确认晚于 deadline 均不能安装 ready，不因失配就盲发 release |

例如总预算 10 s，能力等待已用 3 s、申请 / 交接又用 5 s，则首包确认只剩 2 s；不能变成三个阶段各等 10 s。每个异步结果归约、安装 ready 或首次补入前都先检查当前时间是否已到 prepareDeadline，不能因定时回调较晚执行而接受过期成功。首次准备全部完成时结束其观察计时；已 ready 后的正常 idle 改用停止预算，不再使用准备 deadline。

**超时立即终结资格。**到期在同一次同步归约中将准备标为终态、移除该精确会话的 pendingInitialTargets / 首次补入资格、断开它的待安装路由，再异步发起取消和清理。取消返回、迟到 grant 或迟到首包均不能恢复本次资格；不等取消 / 释放确认才将其移除。其他已播放设备继续；若本次进入尚未开启且所有候选均已终结，则取消未消费进入意向。单个失败不影响仍有效的其他候选。新的下一篇进入即使捕获到相同 session，也不能把此前已超时的申请重新解释为尚在首次准备；同 visit 同 session 不循环重申。

**清理单独观察，不延长准备。**使用 `preparationCleanupObservationTimeout=2 s` 的 Bridge 配置初值，分别观察原取消操作和精确 grant 的释放；它不属于新的播放准备预算，也不表示底层必定在 2 s 内停止。

| 清理对象 | 起算点与上限 | 结果规则 |
|---|---|---|
| 取消未结束申请 | 第一次调用该 request.cancel 时记录 Dart 单调时间，观察最多 2 s；重复终止事件共享这次取消，不延长 | cancelled / alreadyCancelled 只按原请求结果收尾；alreadyCompleted 必须结合原 result 判断是否有 grant，不能当作已释放。取消失败 / 超时记 cancelUnknown，保留原 result 的精确收尾回调，不重新申请 |
| 已获批或迟到 grant | 立即登记原身份的台账与清理意向，保留或建立现有 watchOutputState 观察；最新状态确认原 grant 仍有效时才首次调用 releaseOutput，从真实调用起单独观察最多 2 s | 首包未到、transitioning 或归属未知时记 cleanupUnknown，不调用 release、不启动虚假释放期限；已有明确替换 / 撤销 / session 终结事实则仅收尾。同一 grantId 的实际释放只发起一次；正常返回不记停止成功，到期 / 异常保留相应未知，不伪造 safetyStopFailed |

迟到 grant 可以在准备 deadline、取消观察期限或 visit 结束之后才出现；Bridge 仍按它原账号 / visit / exact session / grantId 登记清理，不把 result 监听随准备 timeout 一并丢弃。DeviceOutputGranted 只证明曾签发该 grant，不证明 Dart 收到结果时它仍有效；不能把结果对象转换为一条虚构的 granted 状态。失效准备的“立即清理”统一指立即接管清理责任和状态观察：已有有效匹配状态才立即释放，首包未到或已是 transitioning 则先记 cleanupUnknown、保留台账，后续确认同一原 grant 仍有效才精确释放。该清理观察不受“当前 visit 仍有效”的播放安装条件限制，但绝不能把旧 grant 绑定到新 visit 或恢复准备。

准备期限已经终结时，不再为等待迟到 grant 的首包重开准备预算，也不恢复首次补入资格。首包长期缺失则保持被动未知跟踪，不轮询申请、不定时补发 release；真正调用 release 后才起算原 2 s 清理观察。清理观察到期只结束本地等待，不删除仍在途的清理记录或将其标成成功；后续真实完成仅收尾原对象，不修改新 visit / 新 grant。结果回调和清理由应用级 Bridge 持有，不依赖 Story 页面或数据 Provider 存活。清理未知期间不为该 exact session 重建并行执行器或自动再申请；确认的新物理 session 可按自身作用域处理，旧清理不能释放新绑定。

验收分别挂起能力、requestOutput.result、outputStopping 和状态首包，验证全部共享原 prepareDeadline，刷新 / 切篇沿用未结束申请不续期，到期立即取消首次补入资格。另用可控授权流覆盖退出后迟到 granted 且首包未到 / 首包为 transitioning / 首包匹配原 grant / 首包为另一 grant：前两者仅登记未知，第三者只精确释放一次，第四者确认旧授权终结且不调用 release；均不能安装 ready 或恢复准备。再覆盖取消 / 首包乱序、grant 在取消超时后迟到、release 挂起及旧清理晚于新 visit 完成；一台超时不阻断另一台。仅在 Bridge 使用现有接口实现，Device 与其他 Feature 不改。

#### 授权资源台账与待确认释放

**readyOutputs 只是可用授权的投影，不是已获授权的完整清单。**应用级 Bridge 维护独立的 trackedGrants 台账；每个 DeviceOutputGranted 在授权首包确认或安装 ready 之前就登记原账号 generation / visit / exact session / grantId 与原 grant 对象。未安装 ready、因 transitioning 撤下、清理未知及退出后迟到获批的 grant 都由台账承担清理责任。退出不能只遍历 readyOutputs、activeOutputs 或已安装执行器。

台账区分“旧播放路由终结”与“Device 授权绑定已终结”。transitioning 只终结前者、标记授权归属待确认，不能仅因 !state.isActive(grant) 就删除台账、确认原授权已撤销或取消必要的状态观察。已撤下的路由保持终态；后续状态观察仅用于清理和安全归约，不是重新安装 ready 的入口。

| 台账中的最新有效事实 | 清理责任与动作 |
|---|---|
| grant 正常可用，尚未要求清理 | 留在台账，可按既定规则投影 ready |
| 路由已终结或准备已失效，最新同 exact session 状态明确 granted 且匹配原 grantId | 不恢复准备 / ready / G，立即登记并发起一次 releaseOutput(原 grant)，即使 Story 尚未退出或已经退出也相同；不等待旧 idle 返回，不另发 idle |
| 首包未到、transitioning / 归属待确认，包括退出后迟到获批 | 保留原 grant、待清理意向和必要状态观察，不新增 idle / release；准备已失效、退出或停止观察到期仍无明确归属时记 cleanupUnknown，不把意向当成已经调用了 release |
| 满足下节每 grant 时序门槛的不同 grant / revoked / unavailable / idle，或独立确认原 session 已终结 | 按该事实确认原 Device 授权绑定终结；登记时已有缓存及未经时序证明的后到负面通知不能作为终结证据。不再干预已确认交接，不等待后续 idle；已有在途调用和安全锁仍独立跟踪 |

一旦原授权已明确终结，不把后续其他操作的状态归因于它；如果实际观察到本已终结的原 grantId 又有效，按 Device 契约异常保留精确清理责任，不把它恢复成 ready。普通 transitioning 后原 grant 再次 granted 不属于自动恢复，而是第二行的一次释放触发。相同 grant 的释放意向、退出、超时和重复状态通知共用去重记录；已经发起的 release 不因回调重复或 Future 挂起再次调用。

退出在同步关闸时从台账登记完整清理清单，再独立取消未完成申请。最新仍明确匹配原 grant 的项立即释放；归属未知的项保留为 cleanupUnknown 并继续被动观察，不能假装已经释放，也不阻塞页面退出。未知项后来确认原 grant 仍有效时，应用级 Bridge 精确释放；确认旧授权终结时仅收尾。原准备 result 的迟到 granted 也必须先登记、再按原身份清理，不能因 visit 已结束丢弃结果。

未实际调用 release 时不启动虚假的 release 2 s 预算；未知状态直接进入清理跟踪，不新建 release 重试计时器或定期重发。真正首次调用 release 后，仍从该调用起使用原 preparationCleanupObservationTimeout=2 s；不延长原 submit / 停止观察期限。台账未知项或原调用未收敛时隔离同 exact session，不因新 visit 创建并行执行器。台账和必要观察由应用级 Bridge 持有，不随 ready 删除、页面退出或数据 Provider 重建丢失；观察流关闭 / 报错时按下节有界恢复，不能把“持续被动观察”解释为无限重订阅。终结且无未决调用后可移除活动记录，安全锁仍按原 session 保留。

台账验收沿用上述分层：真实 Manager 覆盖完整已获授权清单的退出释放、合法接管后的精确旧 grant 清理及实际 session 终结；可控授权流覆盖 transitioning 撤下后 ready 为空、退出前 / 后原 grant 再次 granted、未知期间重复退出及旧 idle / release 永久挂起。共同断言全部已获 grant 均有台账归属，未知期间不新增停止 / 释放；后续只释放原仍有效 grant 一次，不影响新 grant、不复活 ready、不漏掉退出清理。模拟序列不升级为 Device 真实行为结论。

#### 每个 grant 的授权事实时序门槛

**共享观察的最新状态不一定晚于新 grant 的签发。**DeviceOutputGranted 不含签发 revision，Bridge 不能把登记时缓存的 idle / 其他 grant 状态直接用作新 grant 的终结证据；即使某条通知在 granted result 之后才进入 Dart，也可能是签发前已产生的排队通知。不能用“revision 比登记时缓存大”或 Dart 接收时间先后替代该证明。

台账为每个 exact session / grantId 单独记录是否已观察到匹配的 granted 及其 grantObservedRevision；该 revision 只能来自有效观察中 state.isActive(原 grant) 的事实，不从 result、当前 session revision 或另一个 grant 推算。已有观察的最新匹配状态也可提供此正向身份事实；其他 grant 的确认 revision 不转用于新 grant。

| 状态事实 | 能否用于终结该 grant 的清理责任 |
|---|---|
| 已观察到该 grant 的 granted(r)，随后有效观察收到同 session 更高 revision 的不同 grant / revoked / unavailable / idle | 可以确认原授权绑定终结；transitioning 仍只表示当前不可用 / 归属未知，不因超过 r 就确认终结 |
| 在该 grant 登记后新建观察，当前权威首包表明不同 grant / revoked / unavailable / idle | 可以作为登记后的当前事实，不要求一定先看到该 grant 曾为 granted；首包仍须通过 observationGeneration 和 revision 一致性校验。transitioning 首包仍保留未知 |
| 该 grant 尚无正向 granted 证据，且没有覆盖它的登记后当前首包 | 缓存 idle、缓存其他 grant 或后送达的负面通知均不能终结它；保留台账与未知清理，不发 release、不恢复 ready、不靠等待超时删除责任 |
| 独立权威连接事实确认原 exact session 已终结 | 可以结束该 session 的授权观察责任，不依赖 grant 的 revision 门槛；原未决调用仍精确跟踪 |

“登记后当前首包”按观察建立边界确认：Bridge 在调用新的 watchOutputState 并 listen 时，固定该次观察已登记的 grantId 集合；现有 Manager 在 onListen 同步读取 stateOf 后投递的当前首包，只对集合内的 grant 提供这类时序证据。观察建立之后才登记的 grant 不因首包晚到就自动被覆盖，复用的共享流更不能把普通后续事件标成新首包。首次观察或已获准的故障重订阅均沿用此规则；不增加 Device 字段 / API，也不为每个迟到 grant 新建订阅、刷新恢复额度或重复查询。

例如共享观察缓存 idle(r5)，随后先收到 DeviceOutputGranted(B)，而 B 的 granted(r7) 通知尚在途：登记 B 只记录待清理意向，不能用 idle(r5) 终结它。此后即使先收到旧的 idle(r6)，也不能仅因 6>5 或在结果之后送达就丢弃 B。收到有效 granted(B,r7) 后，才可确认 B 的身份并按清理意向首次 release；随后 r8 的有效终态可终结原授权。若合法故障恢复在 B 登记后建立新观察，其当前首包直接为其他 grant / idle，也可证明 B 当前已不再持有授权；没有以上证据时接受保守未知，直到后续有效事实或原 session 终结。

验收用可控流固定 idle(r5) → B 的 result → 旧 idle(r6) → granted(B,r7)，验证前三步台账不丢、不 release，第四步只首次释放一次；再覆盖两个 grant 分别确认、观察建立后新 grant 的结果先于旧首包到达、登记后新观察首包为另一 grant，以及始终没有 B 的时序证据。真实 Manager 合同测试验证 granted result 与异步状态投递的真实顺序、onListen 当前首包语义；任意人为乱序仍只作为 Bridge 防御测试，不改 Device 造状态。

#### 授权观察流异常与有界重订阅

**onDone / onError 只说明观察不可用，不证明 grant 已撤销、session 已结束或停止成功。**未知清理项保留原台账及身份，记 cleanupUnknown；如该观察还承担可用性确认，撤下对应 ready / 活动 / 兼容路由，但不依据旧缓存 granted 立即 release。观察失效本身不发 idle、不重新 requestOutput，也不改变其他 session 的健康分支。

| 观察事件 / 阶段 | Bridge 处理 |
|---|---|
| 首次需要恢复的 onDone / onError，原 exact session 仍存在未决台账 | 同步失效原 observationGeneration、保留最后有效 revision，并消费该 session 唯一一次恢复额度；合并重复故障与各 grant 的恢复需求，在 Bridge 持有的旧外层订阅已收到 onDone 或其 cancel Future 完成后，最多调用一次现有 watchOutputState 重订阅；不等待不可观察的 Device 内层取消完成 |
| 正在恢复时重复 error / done、退出重进、切号或 Provider 重建 | 共享原恢复记录，不再次订阅、不增加额度、不重置期限；旧 generation 的排队数据 / 错误回调不作用于新观察 |
| 新订阅在期限内收到有效当前首包 | 按原 exact session、revision 及 grant 身份归约，确认观察恢复；若仍为 transitioning，继续被动观察、保留未知；若原待清理 grant 已明确有效，仅释放一次；若明确授权终结，仅收尾。不恢复旧 ready / G 或准备资格 |
| 旧外层订阅既未结束且 cancel 挂起 / 失败、重订阅调用抛错、新流再次 error / done、首包缺失 / 无效 / 超期 | 恢复失败，保留 cleanupUnknown 和同 session 隔离，不再自动订阅或重试 release；Bridge 可见的未完成 cancel / Device Future 仍按自身身份跟踪，不能靠丢弃记录再建立有效观察 |

**取消完成的保证仅限 Bridge 外层。**现有 DeviceControlManager.watch 返回的流在 onCancel 中使用 unawaited 取消内部状态订阅，外层 cancel Future 不构成 Device 内层已经取消、回调已排空或资源已回收的证明。本轮不修改 Device，也不把内层取消确认设为恢复前提；允许在内层取消结果尚不可观察时建立一次新订阅，不承诺内层订阅无重叠、重叠时长或在 2 s 内回收。

Bridge 保证同一 exact session 最多一代有效观察：开始取消之前先同步失效旧 observationGeneration，所有数据、error、done 和已进入归约队列的回调都携带其原代次，执行时再次检查；失效代次只可记录自身外层取消结果，不能更新台账授权事实、触发 release、恢复 ready 或消费新恢复额度。每次恢复通过新的 watchOutputState 调用取得新的外层流和当前首包，不复用旧外层流重新 listen。新增恢复调用有固定上限；Device 内部尾部数量、取消完成及资源释放仍由其现有实现负责，不能将这些事实写成 Bridge 已确认。

**额度属于应用级 exact session，不属于某个 grant、visit 或故障周期。**同 logicalDeviceId / connectionSessionId 的清理项共享必要状态观察和最多一次故障重订阅机会；首次故障归约就消费额度，即使旧外层尚未结束 / cancel 未完成而尚未真正重订阅，也不另开恢复。恢复成功不补回额度，第二次故障不再自动恢复。没有未决资源、准备或可用性观察需求时无需为一个已结束的流重订阅；新的 visit、账号切换、普通开关、unityReady 或台账对象重建均不能绕过原 session 已耗尽的恢复额度。

使用 `authorizationObservationRecoveryTimeout=2 s` 的 Bridge 配置初值，待真机校准；从 Dart 首次接受该观察故障时记录原 recoveryDeadline，覆盖等待旧外层结束 / cancel 完成、重订阅及等待新流有效首包，不是每步各 2 s，也不是 Device 内层取消预算。重订阅本身不重新授予准备 / 停止 / release 的期限；原操作计时继续，未真正调用 release 也不启动其 2 s 观察。恢复一旦失败或到期即关闭该恢复入口，失效新观察 generation 并发起外层取消；迟到数据不解除隔离或触发释放，Bridge 可见的未完成取消仍保留跟踪，不创建额外恢复观察。

新观察首包必须是现有 watchOutputState 的当前权威快照，不从最后缓存或 granted result 构造。revision 不回退；与已知 revision 相同且内容一致的当前首包可以确认观察恢复，但不是新的授权变化。它能否证明某个 grant 已终结，还须通过上节该 grant 是否已在观察建立前登记的门槛，不能仅因是恢复首包就覆盖后来登记的 grant。相同 revision 内容冲突或更旧的首包不能解除未知。有效 transitioning 首包只证明观察恢复，不证明授权归属；若新流再次失败，先前恢复过首包也不能获得第二次恢复机会。

**授权事实去重与清理动作去重分开。**接纳有效恢复首包后，即使 revision / 内容均未变化，也必须按当前台账重新检查待清理意向；不能因“已处理过该 revision”直接跳过清理调度。只有同时存在清理意向、当前有效状态匹配原 grant、且该 grant 尚未实际发起 release 时，才同步登记首次释放调用并执行 releaseOutput；已经调用过的项只跟踪原结果，不因重复首包、恢复或意向重报再调用。调用去重按原 exact session / grantId 的实际发起记录，不能仅凭 revision 或已有清理意向认定已释放。

例如故障前最后状态是原 grant 的 granted(r)，观察故障后登记清理意向但未调用 release；恢复首包仍为相同 granted(r) 时，授权事实未变化，但清理前提已满足，必须发起第一次 release，从这次真实调用起算原 2 s 清理观察。随后重复 granted(r) 不产生第二次 release。该首包不恢复 ready / G、不补回观察恢复额度、不延长原恢复或停止期限。

**恢复额度耗尽且始终无法确认清理时，隔离持续到原物理 session 被独立权威连接事实确认终结。**未知本身没有“等够时间即放行”的出口；不能因 stream done、页面退出、账号切换、没有新信号或旧 Future 正常返回，就认作 session 终结。Bridge 继续使用既有 Catalog / 精确连接生命周期事实确认真实断连或 session 替换，不为解除隔离主动修改 Device 或强制重连。原 session 终结可结束其授权观察责任；仍挂起的原调用继续精确收尾，安全失败也不被改写为成功。新物理 session 使用独立记录及一次恢复额度，旧记录不能释放新 grant。恢复成功后若授权及原调用确已收敛，可按已有清理规则结束隔离，但已撤下的播放路由不复活。

验收用可控授权流 / cancel Future 覆盖 error / done 连发、同步抛错、外层取消永久挂起、新首包永久缺失、恢复首包 transitioning、同 revision 相同快照、revision 回退、恢复后再次故障以及旧 generation 迟到。另明确模拟外层 cancel 已完成而内层取消尾部尚未完成：允许唯一一次新 watch 调用，旧 generation 即使已有排队回调也不能改授权事实或触发清理；验证的不是内层订阅数量或其回收期限。特别覆盖 granted(r) → 观察故障 → 新清理意向且尚未 release → 恢复首包仍 granted(r)：调用数从 0 变为 1，重复首包仍为 1；另覆盖故障前已经发起 release，恢复后不得再次调用。断言一个 exact session 最多一次故障重订阅、最多一代有效 Bridge 观察且不循环恢复，2 s 总预算不续期，未知期间不盲发 release、退出重进不重置额度、最终无观察时仍隔离；再以独立连接事实终结旧 session 并建立新 session，确认只解除旧观察责任且旧调用仍被跟踪。模拟错误序列只验证 Bridge，不要求真实 Manager 制造流故障或修改 Device 取消实现。

#### releaseOutput 返回与清理结果判定

**releaseOutput 的 Future<void> 正常返回只表示本次调用结束，不是停止成功回执。revision 只说明同 exact session 的状态新旧，不证明状态变化由本次 release 导致。**现有 watchOutputState 没有 release 操作 ID 或变化原因；Bridge 不从较新 idle 反推“本次 release 停止成功”，也不通过增加 Device 字段弥补这种归因能力。Story 不接收这些清理分类，不新增 Device 返回类型、接口或停止实现。

Bridge 按原 logicalDeviceId / connectionSessionId / grantId 分别记录三项事实：调用是否结束及异常、旧授权绑定是否已终结、该 exact session 最近的输出域状态及安全失败。旧绑定终结只表示它已不再拥有输出权，不等于停止已由本次 release 完成，也不授予任何后续来源输出资格。

| 调用与授权状态证据 | Bridge 内部处理 |
|---|---|
| 同 exact session 发布较新的 idle | 仅记录 Device 当前输出域为空闲；有效状态可同时证明原 grant 已不再 active，但不能将 idle 归因于本次 release，不记录“本次 release 停止已确认”，不宣称外设已反馈实际停转 |
| 同 exact session 发布 transitioning | 只确认原 grant 当前不能投影 ready，不能单凭此确认 Device 授权绑定已终结；保留台账与必要观察，按待确认释放规则处理 |
| 目标失效、连接断开或 session 已被替换 | 记为旧目标终结，撤下旧绑定并结束其资源观察；不记停止成功，不对旧 grant 再发 idle / release，不干预新 session |
| 同 exact session 明确发布 revoked(safetyStopFailed) | 记录该 session 的安全停止失败，保留其安全锁；不要求证明失败来自本次 release，不恢复 ready、不自动重新申请，不因 release 正常返回覆盖失败 |
| 旧 grant 已被另一 grant 替代，释放调用直接返回 | 确认旧绑定已终结，只收尾旧授权记录，交接及停止结果仍由 Device 处理；不要求当前状态变成 idle，不对新持有者发停止。随后其他操作产生的 idle 不改写旧记录为 release 停止成功 |
| 调用正常返回，但仍无有效证据确认旧绑定终结 | 仅记调用结束，在第一次 release 调用起算的原 2 s 清理期限内继续观察；不从 Future 返回或每次状态通知重新计时，不提前记绑定已终结 |
| 原期限内仍无法确认旧绑定终结，或调用异常 | 对未确认事项记 cleanupUnknown，继续精确跟踪原调用及状态；已有旧绑定终态和 session 安全失败独立保留，不被调用完成、超时或后来的 idle 覆盖 |

在发起释放前保留或建立同 exact session 的授权状态观察，并记录已知 revision；旧快照不能确认调用之后的当前状态，较新 revision 也不提供 release 因果证据。原授权绑定终结须有通过“每个 grant 的授权事实时序门槛”的不同 grant / revoked / unavailable / idle，或独立确认的精确 session 终结；不能把缓存负面状态或任意 !state.isActive(grant)，尤其 transitioning，直接当成授权终结。其他 session 的状态不能用作证据。一旦确认旧 grant 已被替换 / 撤销或 session 已终结，该旧绑定保持终态，不等待后续 idle，不因其他操作改变其清理分类。后续同 session 的安全失败仍按 session 安全规则处理，不解释为旧 release 的结果。

状态通知和 Future 可以乱序到达，均按原身份归约，不能只看 owner 相同或 revision 增大。Future 返回后不能立即取消尚需确认旧绑定终结的监听；已有当前授权 / session 观察可复用，不为每个历史 grant 永久保留独立监听。Story 退出取消的是播放和准备监听，必要的清理状态观察由应用级 Bridge 持有，沿用原观察期限，不依赖页面存活。

观察到期只结束有期限的等待，仍保留必要的原调用 / 状态收尾跟踪。迟到明确状态可补记旧绑定终结或 session 安全失败，不能恢复已终结的首次补入资格和播放，也不能修改新 visit / grant。旧绑定终结可结束针对它的资源观察；原 Future 仍挂起时须继续跟踪调用，不因状态已到就丢弃、重复 release 或提前解除在途调用的隔离。清理未知期间的同 session 隔离规则保持不变，后续来源的输出资格仍由 Device 判定，Bridge 不用 cleanup 记录宣布硬件已可输出。

验收覆盖正常返回但安全停止失败、目标已失效直接返回、旧 grant 被替代使 release 空操作后由其他操作发布较新 idle、正常返回先于状态通知、状态先于调用返回、调用前旧 idle 以及结果在观察到期后迟到。断言 void 返回与较新 idle 均不能证明本次 release 停止成功；已替换的旧绑定分类不被后续 idle 改写，不要求等待 idle、不续期、不重复停止新持有者。退出不等待清理阻塞页面，单设备失败不影响其他设备。

其中 release 正常返回但安全失败、目标失效返回和已替换 grant 的空操作语义须由未修改真实 Manager 验证；授权通知相对 Future 的任意乱序、无界延迟及永久挂起可以由可控流 / Future 模拟，仅验证 Bridge 的去重、期限和归约，不要求修改 Device 来制造这些时序。

#### Story 最高优先级占用与退出释放

Story 的业务优先级高于 preset（控制器）与 resonance（共鸣），由现有 Device Policy 执行，不新增 Bridge 仲裁策略。进入 Story 后，即使 Unity 播放开关关闭、尚未发送任何非零信号，Bridge 的关闭态准备申请也会请求交接：Device 先停止原来源、撤销其 grant，停止成功后才签发 Story grant，Bridge 确认后再发布 ready。最高优先级不绕过连接可用性、能力确认或安全锁。

产品后果是：**进入 Story 就开始占用准备成功设备的输出控制权，开启播放仅决定是否发出剧情信号。**持有 Story grant 期间，控制器/共鸣不能取得同设备的输出权；toggle(false)、signalEnded、有限帧到期、过滤后全零及章节切换只停信号，不让出控制权。准备中的部分设备各自完成交接，不形成跨设备原子抢占。连接恢复后新 session 的关闭态准备遵循同一规则，也可能停止该设备当时的其他来源；不得将“尚未播放”解释为不占用设备。

**退出 Story 必须及时释放全部准备资源，不能只关闭播放或隐藏 Unity。**Unity requestExit、Flutter 返回/路由离开、账号终止，以及进入失败的回滚均走 Bridge 的统一幂等退出收尾：

1. 退出事件被接受时，同步关闭 visit/播放闸门、解绑 ready 与活动路由，取消帧开始/到期计时器并清空待发，使旧信号不能继续提交；从完整 trackedGrants 台账和未完成申请登记原身份清理清单，不从 ready 集合推导全部资源，也不删除在途操作观察期限。
2. 在同一次退出处理内取消未完成准备申请，并对最新授权仍明确匹配的 grant 发起现有 releaseOutput。各设备独立发起和跟踪，不等 Unity exitScene 回包、宿主隐藏完成、已有 submit/idle Future 返回，或另一台设备停止成功后才释放；不在普通帧执行器中先排一个 idle 再等待 release。transitioning 等归属未知项登记待确认清理，按台账规则后续确认原 grant 有效时释放；已明确撤销或被替换的 grant 不重复干预交接。立即登记全部清理责任，不等于对归属未知项立即调用 release。
3. Bridge 在界面离开后仍跟踪释放结果、必要的清理状态观察和迟到获批；旧准备迟到获批须立即登记清理责任，确认原 grant 当前仍有效后才精确释放，首包未到或 transitioning 时保留未知跟踪，不能安装 ready。按“releaseOutput 返回与清理结果判定”分别记录调用结束、旧绑定终结与当前输出域 / 安全状态，不把正常返回或较新 idle 归因为本次 release 停止成功。清理异常、超时或一台失败不跳过其他设备；重复退出共享同一清理，不重复申请，不误释放新 visit/session 的 grant。有限观察超时不等于已释放成功，不对外宣称硬件已可重新输出。

其他来源只有在 Device 确认停止、释放与安全条件满足后，才可按各自启动流程重新申请；退出 Story 不恢复其旧 grant、不重放先前强度，也不由 Bridge 自动代为启动。这一规则区分“立即发起释放”和“物理停止/交接已经完成”，不要求修改 Device 代码或接口。

#### 播放协议只控制已准备的通道

剧情信号及普通开关由 Unity 发送：入站 bluetoothToggle(true) 表示“开始/重新播放当前剧情信号”，false 表示“停止当前播放”。Bridge 按已确定的 v19 兼容规则处理进入开启及普通非零恢复，不判断请求来源或交互方式；Flutter 出站同名消息只是状态同步，不得回灌为入站命令。

**已确定的兼容规则**：普通 false 不构成永久锁闭，合法非零信号可在原有效播放范围内恢复；新 Unity visit / Flutter 下一篇进入可在准备与初始化门槛满足后重置开启。该规则是已接受的兼容性降级，完整作用域和 UI 回包见后文“v19 播放兼容策略与已接受的兼容性降级”。

本文“新播放请求”“后续信号”按 Bridge 可观察的接收阶段定义，不代表 Unity 生成时间已被验证。原始 Unity 消息没有 visit、设备 session、播放代次或可回显的恢复标识；内部代次只能隔离已进入 Bridge 且已捕获旧身份的任务，不能为第一次迟到到达的原始消息证明来源。可恢复连接开关保留此接收语义，具体边界如下。

| 协议/事件 | Bridge 行为 |
|---|---|
| 收到 toggle(true)，原生入站门槛允许且代次仍有效，当前初始化关闭 relay 已完成并有 ready | 从 readyOutputs 取得已准备通道，打开本次播放闸门，建立新的播放代次；不调用 requestOutput、不再等待授权，不能仅凭处理时已 ready 接受旧命令 |
| 新进入开启意向仍有效，初始化关闭 relay 及本次准备均完成 | 消费一次进入意向，按 v19 重置开启并建立播放代次，回传 true/true；不伪造 Unity 入站 true，不提交缓存非零帧 |
| 本次进入时已连接的另一精确会话首次准备成功 | 满足首次补入资格时直接加入当前 G，无需额外 true，不重启已有分支、不补发旧帧；与播放期间新增 / 恢复的连接区别处理 |
| 初始化关闭 relay 未完成时收到 true 或 signal | 直接丢弃，不创建播放代次、不缓存、不在 relay 完成后补执行；false/退出仍立即生效 |
| 当前播放已有效时重复 true | 按本次播放协议幂等处理，不制造新准备申请 |
| 原生接收 true 时门槛未开放，或 Flutter 处理时无 ready / 门槛代次已失效 | 丢弃该开启命令，保持/按当前状态回包，不缓存到就绪后补执行；因本次进入意向独立开启时，不将丢弃的 true 记为开始原因 |
| toggle(false) | 立即关闭本地播放、取消待消费进入意向并清除待发帧；保留原有效绑定作为普通停止兼容范围，串行 idle 并等待停止结果。不释放有效 grant、不立即回灌 false；后续 true 或兼容非零恢复均不重新申请 |
| bluetoothSignalEnded / 过滤后全零 / 章节切换 | 对相关通道执行停止屏障，保留仍有效准备资源；不自动修改播放命令 |
| 普通 false 后收到合法非零 signal | 仅在原兼容范围仍有效的分支上建立新播放代次并接收此帧；等原 idle accepted 后才提交，不加入恢复 / 新增设备 |
| 准备中、无兼容恢复资格的关闭态、强制关闭或 grant 未确认时收到 signal | 丢弃，不缓存、不补播；普通非零信号不能绕过准备和强制门控 |
| 真实失权、session 更换或安全失败 | 立即移除对应 ready/活动分支，停止本地生产，Bridge 内部收尾并更新汇总；Story 不看失败类型 |
| 退出/账号终止 | 关闭 visit、播放、准备及路由，释放仍有效授权；取消未完成申请及播放 / 准备监听，保留原请求结果和必要的清理状态跟踪，后续恢复不能污染新 visit |

#### 入站协议统一收敛到 Bridge

**Unity 代码及原始 JSON 保持不变，Unity 不生成、不理解、不回显任何 visit、设备 session、grant、播放代次或恢复 token。**这些字段全部是 Bridge 内部状态；不把 Unity 增加字段、实现 ACK 或恢复握手作为本轮前置条件。本文 Bridge 包含 Android/iOS 原生消息入口、Flutter UnityBridge 与组合层 UnityDeviceBridge，Story 业务不承担这套设备状态机。

| 边界 | 固定责任 |
|---|---|
| Unity 原始协议 | 继续发 bluetoothToggle(true/false)、bluetoothSignal、bluetoothSignalEnded；true 表示请求播放当前信号，不指定任何设备或授权代次 |
| 原生 Bridge 最早可控入口 | 在统一串行边界登记 Flutter 的入站门槛及接收 Unity 消息，分配内部 ingressSequence，捕获 hostVisitToken、关闭 relay 阶段、gateGeneration 和 allowedAtIngress；可记录 nativeReceivedAt 供诊断，但不参与 Dart 调度。无有效 visit 时不保留设备播放请求；字段在接收时固定，不到延后转发时补填最新状态；内部 envelope 不发给 Unity |
| Flutter/组合层 Bridge | 原生消息回调进入 Dart 时先固定 dartReceivedAtMs，再同步解析、校验原生门槛及当前状态，并捕获不可变设备绑定列表；完成这些步骤后才异步广播或排队。Device 变化、准备结果、超时与退出也在同一同步归约入口处理；排队任务保留时间和绑定，执行时只能剔除失效分支，不重新选择设备 |
| Bridge 到现有 Device | 获批且确认后才安装 ready；有效 true、一次有效进入重置或普通停止后的兼容非零恢复可创建内部 playbackGeneration，分别按约定捕获活动分支的 exact target/session/grant；不要求 Unity 提供这些信息 |
| Bridge 回传 Unity | 仍只有原有 bluetoothState/bluetoothToggle 状态及现有 payload；重连准备成功只报告可用且播放关闭，收到当前状态下可接受的 true 才打开闸门 |

```text
Unity 原消息 { bluetoothToggle, enabled:true }
  → 原生 Bridge：固定接收顺序、宿主身份及 gateGeneration / allowedAtIngress
  → Dart 平台回调：固定接收时间，同步交给 UnityDeviceBridge 校验门槛及当前状态
  → 接受：同步创建 / 归约播放代次并捕获设备绑定，再排入异步执行；不在出队时扩充范围
  → 拒绝：当前阶段丢弃，不缓存到重连后重试
```

内部设备 session 取自 Device；原生 Bridge 不凭原始 Unity 消息推断它。ingressSequence 用于接收顺序，nativeReceivedAt 仅用于原生日志，dartReceivedAtMs 是 Dart 入站时以本地单调时钟取得的毫秒值，hostVisitToken 是接收时已知宿主身份；它们都不是 Unity 生成时的证据。两端时间不做偏移换算或同步，原生到 Dart 的传输耗时不计入 Dart 播放窗口。所有后续任务沿用已捕获的 Bridge 上下文，不到执行时再给旧任务贴上当前身份或接收时间；具体计算见“Dart 单调时钟与接收时间契约”。

#### 原生入站门槛与就绪竞态处理

**本次采用 Flutter 维护就绪真值、原生记录接收门槛、Flutter 处理前复核的方案。**原生不读取 Device、不维护 readyOutputs 或授权，只保存现有状态发布器同步的入站门槛。更新门槛与接收 Unity 消息在同一原生串行入口执行，使一条 true / 非零 signal 的接收资格不会随 Dart 后续就绪而改变。实现只涉及 UnityDeviceBridge、Flutter UnityBridge 和 Android / iOS 应用宿主通信桥，不修改 Unity JSON、Unity 包或 Device。

| 内部字段 | 来源、同步与语义 |
|---|---|
| `gateGeneration` | Flutter Bridge 在当前账号 / visit 内管理的门槛代次，随门槛失效或重建递增；与 hostVisitToken 一起使用，不等于 availabilityRevision 或 playbackGeneration |
| `canAcceptStart` | Flutter 根据活动 visit、已确认 readyOutputs 和通信可用性派生的 boolean；随现有版本化状态快照同步给原生。它表示能否接受新的开启请求，不是 playbackEnabled；ready 且播放关闭时仍可为 true |
| `allowedAtIngress` | 原生接收该条 Unity 消息时，依据已登记的 canAcceptStart、当前宿主身份及初始化关闭 relay 完成事实计算并固定；不能在发送给 Dart 时重新读取 |
| 入站 `gateGeneration` | 同条消息接收时固定的原生门槛代次，随内部 envelope 传给 Flutter；禁止收到后改填 Flutter 当前代次 |

**门槛更新与状态发送**

1. 新 visit / 宿主重新建立时原生默认关闭，没有有效状态快照时 `allowedAtIngress=false`。Flutter 先完成当前关闭状态同步和设备准备；ready 从空变为非空时建立新 gateGeneration，并通过现有状态发布器发送该代次与 canAcceptStart。原生先按 hostVisitToken / availabilityRevision 接受并登记整份快照，再调度原有 Unity 状态 relay；门槛登记不等待 Unity 消费或排队回执 Future。
2. ready 从非空变空、账号 / visit 终止、通信故障或整体播放因真实失效被强制关闭时，Flutter 同步作废旧代次，再按当前事实发布新门槛；本地拒绝立即生效，不等原生收到关闭。无 ready 或通信不可用时 canAcceptStart=false；若整体播放已关闭但仍有其他完整 ready，可在新代次允许新的 true，enabled 仍为 false，不自动续播。
3. 以后恢复到可接受开启请求时使用新的有效代次；即使原生未曾收到中间关闭快照，也不能复用旧代次。较新快照可能合并掉中间状态，但旧消息始终携带旧 gateGeneration，Flutter 仍可拒绝。旧状态调用迟到时由既有 availabilityRevision 闸门拒绝，不能覆盖最新原生门槛。
4. 普通 Unity false、正常 idle、档位 / enabled 更新、重复 true，以及整体仍有 ready 时另一台首次准备成功并补入，均不单独更换 gateGeneration；分别执行原有播放及首次补入规则。门槛代次只用于隔离就绪和强制失效边界，不能让普通状态更新误杀当前有效消息。

**接收与分发**

- 原生把门槛登记和 Unity 消息接收放在同一串行入口。接收时没有已登记的开放门槛，或初始化关闭 relay 尚未完成，true / 非零 signal 被标记不允许；可在原生直接丢弃，或随固定的拒绝证据传给 Dart 记录，后续就绪不能重新接纳。
- Flutter 处理开启 / 非零输出前，必须同时满足：接收时 allowedAtIngress=true；账号 / hostVisitToken 有效；消息 gateGeneration 与 Flutter 当前有效代次一致；当前仍有符合要求的精确 ready / grant；初始化及通信门槛仍有效。既有初始化关闭同步代次及 relay 完成证据仍随 envelope 捕获并校验；匹配的接收证据可先于独立完成通知生效，不能只看 Dart 回调是否已到达。signal 还须满足当前播放开启或 v19 普通停止兼容恢复范围，不能仅凭 canAcceptStart 发出非零帧。
- 缺失门槛字段、接收时不允许、代次过期或 Dart 同步入站时资源失效均拒绝，不排队到准备完成后重试。通过后立即捕获该消息的不可变 G / session / grant 绑定列表，再开始异步执行；提交前只复核和剔除失效项，不能从此时的 readyOutputs / activeOutputs 补进设备。
- 原生已登记新门槛，但状态回执或内部通知尚未到 Dart 时，新入站消息自带登记代次和接收证据；Flutter 已有对应本地代次 / ready 即可处理，不依赖回执先到，也不为等回执阻塞入站。反之，Flutter 已 ready 而原生尚未登记开放门槛时，消息保守拒绝，不以事后当前 ready 补证据。
- false、signalEnded 和退出不被“允许开启”的门槛拦截，继续按有效账号 / visit 及其现有停止、失效规则处理。v19 的一次进入开启意向是 Bridge 已登记的独立进入操作，仍按其初始化 / 准备条件消费，不把此前被拒绝的 true 当成进入开启来源。

**必须成立的时序**

| 事件顺序 | 结果 |
|---|---|
| 原生接收 true 时未开放 → 消息延迟 → Flutter ready → Dart 处理旧 true | 旧消息 allowedAtIngress=false，丢弃；不得因当前 ready 接受 |
| 原生在 E1 接收 true → Flutter 失效并恢复为 E2 → Dart 才处理旧 true | 即使两次均有 ready，E1 与 E2 不匹配，丢弃；单个 ready 布尔值不足以完成此校验 |
| 原生登记 E2 开放 → 接收 true → Dart 先收到消息、后收到状态回执 | 按消息固定证据及本地 E2 当前事实正常判定，不因回执晚到误拒绝 |
| ONE 已播放、MIO 在本次进入范围内首次准备成功 | 按首次补入规则加入同一 G，整体门槛保持，已有消息不因普通 ready 集合扩展被判过期 |

验收覆盖以上四种时序、原生尚未登记就绪时的保守拒绝、中间关闭快照被合并、旧门槛快照迟到、缺字段拒绝，以及 false / signalEnded / 退出不被开启门槛阻塞。门槛判断只使用固定字段、代次和串行接收顺序，不比较原生时间戳与 Dart 计时值。它保证原生已接收消息的资格不因后续 ready 而升级，不证明 Unity 生成时刻的新鲜性，也不解决尚未进入 Bridge 的无标识迟到消息归属。

#### Dart 入站时固定设备范围

**原生接收固定开启资格，Dart 同步入站固定本条消息的设备范围。**“补入前已接收的帧不投递给后加入者”中的接收，统一指进入 Dart 平台消息回调并同步完成入站归约，不是原生收到消息的时刻，也不是以后异步队列执行的时刻。设备范围与 dartReceivedAtMs 使用同一次 Dart 入站边界；原生 envelope 不携带设备列表，gateGeneration 不因单个设备首次补入而变化。

Flutter UnityBridge 的接收适配器在回调入口取时后，通过组合层注入的同步接收回调把设备协议交给 UnityDeviceBridge；解析、门槛检查、状态归约与绑定捕获之间不 await，不先异步广播给 Story 业务服务再由晚到监听读取设备集合。准备成功、失效及首次补入事件也通过同一 Dart 同步归约入口处理，因而设备补入和消息接收有明确的先后顺序；耗时的 submit / idle、状态传输等副作用在归约后异步执行。其他剧情数据仍沿用原传输 / 分发，不让 core/platform 直接依赖 Feature 或 Device 类型。

| 消息 / 事件 | 在 Dart 同步入站固定的设备范围 |
|---|---|
| 播放关闭时有效 toggle(true) | 从此刻已确认的 readyOutputs 选择精确绑定，建立 G 并初始化 activeOutputs；无有效绑定则拒绝，不在异步执行时补选新 ready |
| 播放中重复 true | 维持当前 G，不重新扫描 ready 或扩大活动集合；同次进入设备的首次补入由其准备成功事件独立处理 |
| 播放开启时合法 signal | 捕获此刻 activeOutputs 中仍有效的绑定，不把仅 ready、尚未加入当前播放的设备纳入 |
| 普通 false 后符合 v19 恢复规则的非零 signal | 从原兼容范围与当前仍有效精确绑定的交集中建立新 G，并立即固定本帧列表；不能扩展为全部 ready |
| 本次进入设备首次准备成功 | 按首次补入规则独立扩展当前 G 的 activeOutputs；不修改任何此前消息已捕获的列表 |

绑定列表不可变，每项固定 `(playbackGeneration, logicalDeviceId, connectionSessionId, grantId)`。设备队列、延迟定时器和停止后继任务只沿用本条消息的列表；提交前发现账号 / visit / G、session 或 grant 失效就剔除 / 丢弃对应分支，不能换成同 logicalDeviceId 的新 session / grant，也不能换成另一产品。后续另有合法 signal 时才捕获新的活动集合。G 可以被首次补入事件独立扩展，但不会扩大旧帧的投递范围。

在原生门槛证据有效的前提下，按以下时序验收：

| 事件顺序 | 设备范围与结果 |
|---|---|
| 原生收到 signal 时仅 ONE 活动 → MIO 完成首次准备并在 Dart 补入 → signal 进入 Dart | 本帧可包含 MIO，因为其补入先于 Dart 入站；不承诺使用原生接收时的设备集合 |
| signal 进入 Dart并捕获仅 ONE → MIO 首次补入 → 原帧稍后异步执行 | 本帧仍只属于 ONE，MIO 只接收后续 Dart 入站的新 signal |
| 有效新 true 在 Dart 固定仅 ONE 并建立 G → MIO 首次准备完成 | MIO 可由独立首次补入事件加入 G，无需重复 true；不能借此补发旧帧 |
| Dart 入站已捕获旧 session / grant → 设备重连或授权被替换 → 旧帧执行 | 丢弃旧绑定，不改投新 session / grant，不根据当前 ready 重新路由 |

同样验证平台回调到异步广播 / 输出队列之间不留 await，及队列等待期间不能延后选择目标。该方案只在 Story 接线和 Bridge 内建立消息绑定快照，不向原生同步设备清单，不增加 Unity / Device 字段或接口；原生固定门槛继续拒绝接收时未开放的消息，Dart 新设备可用也不能挽救这种拒绝。

#### 同 visit 跨重连的无标识迟到命令限制

跨 visit 的归属限制同样存在于一次 visit 内的断连/重连。典型反例是：Unity 在旧设备 session S1 时产生 true、消息尚未进入 Bridge → S1 断开，Bridge 关闭播放 → S2 准备完成、当前可用且播放仍关 → 旧 true 才首次到达 Bridge。其 payload 与 S2 恢复后产生的新 true 完全相同，Bridge 无法区分；按当前协议会将其作为此时接收到的有效开始请求。true 本身不含输出强度，但可能打开闸门，使之后接收到的合法 signal 输出到 S2；不能承诺绝不会出现感受上的非预期恢复。

| Bridge 实际拥有的证据 | 能保证的处理 |
|---|---|
| 消息已在 Bridge 内捕获旧 visit/播放代次/目标绑定，随后资源失效才执行其异步任务 | 保留原身份校验并丢弃旧任务，不能在执行时重新绑定到 S2 |
| 原生已固定 allowedAtIngress=false，或已捕获的 gateGeneration 后来失效 | 丢弃，不缓存到恢复后补执行；Dart 当前已 ready 也不能升级旧消息资格 |
| 恢复可用后首次进入 Bridge 的无标识 true | 只能按当前门槛和就绪事实接收，无法证明其产生时间；不能把“来自旧 S1”作为可实现的拒绝条件 |
| 恢复就绪事件、状态补发或旧 Device Future 完成，没有收到任何可接受的入站 true | 保持关闭，不恢复已结束的活动绑定或正强度 |

原生入口时间、Bridge messageSequence、hostVisitToken、Device 新 session、availabilityRevision 和本地播放代次，都不是 Unity 生成时携带的标识。它们可以界定已观察到的入站顺序/输出状态，不能给尚未进入 Bridge 的消息补出真实生成代次；原生已接收但未捕获旧身份/关闭阶段的消息，也不能仅凭 Dart 后来看到的新状态反推其来源。发送 false 或完成关闭 relay 也不会清除 Unity/平台内未知的在途入站消息，更不构成“后续 true 必定新产生”的因果证明。

该限制也适用于无标识的迟到 false、signalEnded 和 signal：它们可能停止当前播放，或在闸门已打开时被作为当前接收到的信号处理。本文“不补播旧帧”指 Bridge 不缓存、重放已识别为旧代次/无效阶段的帧；不等于能识别所有尚未到达的旧 Unity 信号。partial recovery 不加入已有播放代次、重复 true 幂等和设备失败隔离规则仍有效，不因这个限制自动扩大活动设备集合。

因此本轮承诺是“恢复就绪本身不续播、Bridge 已知旧任务不复活、恢复后按当前接收协议启动”，**不承诺拒绝所有跨重连迟到的开始命令**。等待固定静默时间、丢掉第一个 true、要求 false→true 或由 Bridge 在接收时补 session，都不能在无消息延迟上界和源消息关联证据的条件下证明新鲜性，不作为解决方案。本轮统一采用 Bridge 接收语义，不要求 Unity 增加任何代次或握手，也不因此取消可恢复开关。所有处理责任在 Bridge，但“Bridge 无法观察源端生成代次”的限制不会因责任收敛而消失；不把这项无法证明的能力写成已经解决或 Unity 必须完成的改造项。

关闭命令不是释放准备资源：若每次关闭就释放 grant、却仍对外报可用，下次播放仍需重新申请，会再次违反 ready 的承诺。grant 只在退出、资源失效/撤销或明确回收准备资源时释放；一旦释放就必须先撤下对应 ready 状态。普通停止按 v19 允许非零兼容恢复，Bridge 强制关闭及无兼容范围的关闭不能被普通信号解除。

Unity 初始缓存与状态回包仍通过单一版本快照控制。初始化关闭 relay 完成前收到的信号与开始命令直接丢弃；Flutter 全新进入另行登记一次明确的 v19 进入开启意向，不把被丢弃消息缓存成开始请求。connected 表示设备与授权已准备好输出；enabled 表示 Bridge 当前播放闸门状态，可由有效 true、进入重置及普通停止后的兼容非零恢复改变，不证明用户意图或交互来源。授权细节留在 Bridge。

#### v19 播放兼容策略与已接受的兼容性降级

**2026-12-09 已确定保留线上 v19 的播放策略。普通 false 后允许合法非零信号恢复转发，进入 / 切换剧情保留 v19 的开启重置。两者属于产品已接受的兼容性降级，不作为本轮设计漏洞或待决策项，不再以“所有 false 后必须收到 true”作为验收目标。**本次采用下述既有事件和既有 Device 接口的 Bridge 适配方案，Unity 包 / C# / JSON 不变，Device 代码 / 接口不变，Resonance、Controller 无改造项。

基线为 `v1.1.19-release-2610031` / `origin/release/v1.1.19`，提交 `2db19013`。该版本 Flutter 在显示新的 Unity visit 时将转发重置为开启，`requestNextStory` 也重置开启；普通 false 只停止当前输出，后续非零帧可重新开启转发。v19 引用的 Android AAR 与 iOS BigBoom.dll.bytes 已按 LFS 哈希核对并做静态 IL 检查：进入 story 的主调用链不自动发送 true，蓝牙按钮经 `SettingData.BlueEnable` 发出开关消息；`ExitStoryGame → StopEvent → StopSequence` 走 signalEnded，后续 PlayBlue 直接发送信号。Unity 接收 Flutter toggle 会更新并保存 BlueEnable，不反向产生入站 true。静态检查不替代实际安装包、剧情资源和真机消息时序回归。

**本次兼容改造的具体接线**

| 场景与现有入口 | Story / Bridge 中的实际改造 | 直接复用的现有能力 |
|---|---|---|
| Flutter 发起新 visit 的 `showUnity`，随后收到 `onUnitySurfaceShown()` | 原 `resetBluetoothForwardingForUnity()` 的进入重置迁入 UnityDeviceBridge；调用宿主前登记本次进入作用域、开启意向及启动期限，显示回调只确认原进入，不重复新建。取得 hostVisitToken 后才提交状态；显示成功、初始准备及关闭 relay 完成后由 Bridge 打开闸门并同步 Unity。Unity 无需新增进入通知或补 true | 既有进入 / 容器显示流程、原生 token 握手、授权准备及 bluetoothToggle 状态同步 |
| 现有 `_handleRequestNextStory` 接受 requestNextStory | 在发送原 enterScene 引导前通知 Bridge 切换剧情，清旧帧、停止原输出并登记本次进入重置；已有有效 grant 继续使用 | `grant.output.submitIdle()` 等待现有停止结果；原 `enterScene` 消息及 payload 不变 |
| 现有 `_handleBluetoothToggle(false)` | 将停止处理迁入 Bridge，关闭本地播放、保存原有效精确绑定并清待发；不立即回灌 false，不释放仍有效准备资源 | `grant.output.submitIdle()`；其现有 accepted 结果已等待正常停止完成，无需新增 Device 停止确认接口 |
| 现有 `_handleBluetoothSignal` 接收到后续合法非零帧 | 把 v19 自动恢复判断迁到 Bridge，仅在记录范围内核验 session / grant 后建立新代次；等旧 idle 完成再提交，信号本身不触发授权申请 | `watchOutputState(logicalDeviceId, connectionSessionId)`、`state.isActive(grant)` 及 `grant.output.submit(frame)` |
| Unity 已有 signalEnded、storyComplete、storyEntered | signalEnded 停当前信号；storyComplete 继续保存进度；storyEntered 继续关联剧情、补同步状态。均不要求 Unity 新增退出 / 重新开启消息，不将这些消息解释为永久锁闭 | 原有 Unity 消息与当前 Story 数据流程；设备正常停止仍用 submitIdle |
| 已有蓝牙 UI 状态同步 | 由唯一发布器接管原 syncBluetoothState / publishBluetoothUiStateToUnity 的发送时机，使用既有 bluetoothState、bluetoothToggle 及 Unity 当前 handlers | Android / iOS 应用宿主通信桥负责内部 relay / 版本顺序；内部字段不发给 Unity，也不修改 Unity 包 |
| 设备、能力与授权准备 | Bridge 从现有 Catalog / target 获取精确目标，单点只读 deviceContextRuntimeSourceProvider 取得同 session 的 profileFacts，再调用现有申请及订阅接口 | `requestOutput(owner: story)`、`watchOutputState`；不新增 DeviceContext 字段、Device API、owner 或仲裁策略 |
| 退出 visit / 账号终止 | 取消 Bridge 请求和计时器，解绑本次路由并逐设备释放；旧结果仅清理原绑定 | 现有 request.cancel / releaseOutput；Resonance、Controller 按现有交接与启动规则工作 |

本表中的新意向、兼容范围、播放代次和停止队列都属于 Bridge 内存状态，不进入 Unity、Device 或其他 Feature 的数据模型。剧情 delay / duration 继续由 Bridge 托管，向原 Device 提交 `durationMs=null、delayMs=0` 的帧并在到期时调用 submitIdle；不为本次兼容改动共享 Manager / Sender 的定时器、默认超时、仲裁优先级或普通来源开关语义。后续涉及同类兼容和恢复细化时，直接沿用这些接线与作用域，不把要求 Unity 补消息、补 ACK 或重做共享 Device 行为作为默认方案。

| 事件 | 本轮确定的兼容行为 |
|---|---|
| 新 Unity visit，包括退出到 Flutter 后重进相同或其他 story | Bridge 登记一次绑定本次进入的开启意向；初始化关闭 relay 完成且进入时当前设备准备成功后，建立播放代次并同步 connected=true、enabled=true，不等待 Unity 补 true；没有新信号时不发送非零帧 |
| Flutter 接受 requestNextStory，发起进入下一篇 | 先停止前一篇信号，结束旧播放代次并清除旧待发；按新的进入操作重置开启。通信故障后新接受的下一篇保留新的开启意向，并触发 / 合并一次有界恢复，关闭 relay 完成前不开启。已有有效资源直接使用，新信号仍须等同 grant 的旧停止屏障成功，不恢复旧强度；完整交错时序见后文 |
| Unity 内部退出当前 story 回菜单，再进入相同或其他 story | 普通退出 / 结束只停信号，不把 signalEnded、storyComplete 或 storyEntered 转换为永久关闭；保持当前播放开关语义。单独收到 storyEntered、unityReady 或重复显示通知不重复重置用户开关 |
| 普通 Unity toggle(false)，此前有有效播放绑定 | 立即停止本次播放并清除待发，保留有效准备资源及原播放范围的精确绑定；后续合法非零帧可在这些仍有效绑定上恢复，不要求中间再发 true |
| 普通信号段结束、过滤后全零、章节结束 / 切换 | 停止当前信号并等待正常 idle，不自动关闭播放开关；下一段合法信号可继续 |
| 断连、失权、执行器隔离、通信故障、退出 visit 或账号终止 | 走强制门控与既定清理；清除匹配的进入意向和兼容恢复资格，普通非零信号不能解除该门控。恢复准备成功只报告可用且关闭，等待新的有效 true 或一次明确的新进入操作 |

**进入重置的作用域。**开启意向由 Bridge 消费既有进入流程建立，不伪造 Unity 入站 true，不让 Story 读取授权。每次真实的新 visit / Flutter 下一篇进入只建立一次；同次进入的通知归并，Provider 重建、unityReady、storyEntered 和状态补发不重复建立。准备期间仍关闭且不缓存信号；仅在该进入意向、初始化门槛和进入时的精确设备准备均有效时消费一次。进入时无设备、准备全部失败、收到普通 false、当前有效通信阶段发生故障、资源全部失效或退出时取消当时意向；故障后新接受的明确下一篇意向按后文等待恢复，不因已有 fault 标志仍存在而立即取消。后续新连接本身不重放进入开启。首台就绪可先开始播放，同次进入时已连接的其余精确会话首次准备成功后可按下节补入当前 G；播放期间新增 / 恢复的连接不自动加入。

**普通停止的作用域。**false 结束旧播放代次并取消其帧及计时器，只保留兼容恢复所需的 `(exact target/session, grantId)` 集合，不保留非零帧。后续合法非零信号仅可在该集合中仍有效的分支建立新代次，并作为新代次的首帧；旧 idle 未完成时先等屏障，失败则丢弃该分支。不得重新申请 grant、将旧绑定改为新 session，或自动加入原范围外已恢复 / 新增的 ready 分支。显式 true 或新的进入重置才可从当前 readyOutputs 重新选择活动集合；没有兼容范围的关闭状态不因普通信号打开。

**Unity UI 回包沿用 v19 语义。**普通 Unity false 及后续非零恢复先更新 Bridge 当前 enabled / 最新快照，不因本条普通停止立即回灌 toggle(false)；否则可能把 Timeline 尚未关闭的 BlueEnable 持久化为 false，阻止下一段 PlayBlue。Unity 主动点击关闭已由自身 UI 展示，Bridge 不识别其来源。进入重置、unityReady / 显式重同步按最新状态同步 bluetoothState 与 bluetoothToggle；普通 signalEnded 不发关闭回包。强制不可用仍立即发 enabled=false，最后 ready 丢失时同时发 connected=false；恢复准备后发 true/false。所有发送均走同一发布器及版本闸门，不能用旧缓存覆盖最新状态；状态补发本身不重新开启 Bridge 播放或重新申请授权。

**明确接受的体验代价。**Bridge 无法区分同一 false 来自 Timeline 还是用户点击；若 Unity 在用户关闭后仍发送合法非零信号，普通停止可被覆盖，后续状态重同步也可能再次显示开启。用户关闭能否持续生效依赖 Unity 停止发送普通非零信号；重新进入 Unity / Flutter 下一篇重置也可能覆盖此前关闭。该限制与 v19 一致，是本轮已接受的兼容性降级，不承诺普通 false 是不可被信号解除的锁闭。初始授权未确认、断连 / 失权恢复及通信故障的强制门控、真实停止失败和跨会话隔离仍须满足，不能归入这项降级而绕过。

#### 初始化关闭 relay 完成的精确定义

原“初始化关闭同步完成”统一指 **Bridge 可观察的关闭状态对 relay 完成**，不表示 Unity 已消费，也不表示只完成了 Dart 提交或原生排队。按当前 `(账号 generation, visitToken, hostVisitToken, 关闭同步代次)` 维护初始化门槛，初始未完成；它与设备准备独立，不能以等待初始化 relay 为由阻塞 grant 准备或退出释放。

| 阶段 | 能否完成初始化门槛 |
|---|---|
| Flutter 登记快照、调用传输，或现有 sendToUnity Future 正常返回 | 不能；当前实现会捕获发送错误，不能据此确认 relay |
| 原生确认 queued，状态仍 pending | 不能；仅证明原生登记了状态 |
| 收到 unityReady / 宿主报告可 relay | 不能；只是允许原生开始或重试转发，不是状态同步结果 |
| 当前桥接周期已就绪且实际执行关闭状态对：先 relay bluetoothToggle(false)，再 relay 当前 bluetoothState；两次调用均正常返回且 visit/关闭同步代次仍有效 | 可以；原生提交 relayed 记录并发出 Bridge 内部完成通知 |
| Unity handler 已更新缓存和界面 | 既有协议无法确认；不新增 Unity ACK，也不作为门槛 |

关闭状态对只要求 enabled=false，connected 按已准备资源计算。首次 false/false 尚未 relay 就被较新 true/false 合并替换时，转发最新 true/false 也能完成初始化；不执着等待已被替换的首次 revision。不得让旧 visit、旧关闭同步代次、被版本闸门拒绝的 revision、只转发了一半的状态对或一次失败/超时来完成门槛。relay 只表示原生已调用现有 Unity 投递 API 并返回，不表示 Unity 游戏线程已执行 handler。

完成结果通过 Flutter↔原生 Bridge 的内部事件/等价可观察状态返回，携带 visit/关闭同步代次和实际 relayed revision；它独立于 queued 回执 Future，不能等待一个挂起的旧发送 Future 才生效。原生将 relay 完成与播放类入站接收按同一顺序边界归约，入站在原生接收时捕获该门槛证据：门槛前已收到的 true/signal 不能因 Flutter 延迟处理而变为有效；门槛后收到的 true 也不能仅因内部完成通知较晚到 Dart 被误丢。可用内部 envelope 保留这一顺序与身份，Unity 的 JSON 和代码不变，不推断请求是否来自点击。

门槛完成后只处理之后新接收的请求，不补执行此前丢弃的 true/signal；“之后”以可观察的原生接收边界为准，不证明 Unity 产生时间。若另有仍有效的本次进入开启意向且资源已准备，则归约器可按 v19 消费该意向并打开播放；这是明确的进入策略，不是重放门槛前消息。否则门槛完成本身不打开播放。接受 true 或消费进入意向时均复核当前 visit、readyOutputs 及通信可用性。relay 失败 / 未知按下节有限观察期限进入通信故障，不无限停留初始化等待，超时不算成功。门槛在同一有效桥接周期只完成一次，重复 unityReady/普通同 revision 补发不重置它、重复消费进入意向或关闭正在播放的代次；新 visit 或真实桥接失效后重新建立关闭同步代次，旧完成不能开启新的门槛。

这是可观测传输边界，不是端到端因果确认：既有协议没有 Unity 消费 ACK/入站消息版本，无法证明门槛后收到的 true 必然是在 Unity 已应用关闭状态后产生，也不能据此识别交互来源。本轮不新增这些 Unity 职责，当前包验证关闭 relay 与后续开关的实际时序，保留已说明的信息边界。

#### 首次显示握手与 hostVisitToken 取得前的时序

**启动计时可以先于 hostVisitToken，状态提交必须晚于 token 绑定。**启动操作先以 Flutter 已知的本地进入作用域关联；只有宿主签发并确认身份之后，才能构造带 hostVisitToken 的状态 envelope。显示握手与状态提交是两项不同的 Bridge 操作，前者不要求预先拥有宿主 token，也不等待 Unity 冷启动完成才签发 token。

1. Flutter 接受一次新进入时，在调用宿主之前记录本地账号 generation、visitToken 和进入代次，作为 entryOperationId，建立一次进入意向并捕获 entryTargets。路由首次进入的 120 s 期限按 2.4 从 Gate 放行后自动进入开始计时，此处沿用同一绝对 entryDeadline 作为 startupDeadline，不重新开 120 s；既有同 visit 下一篇仍遵守原期限与阶段归约规则。此时 hostVisitToken 尚未绑定，播放和初始化门槛均关闭。设备准备可按本地作用域独立进行，仍使用各自原 10 s 准备期限。
2. 显示 / 建立宿主周期的内部请求携带 entryOperationId，不携带虚构或上一 visit 的 hostVisitToken。Android / iOS 消息桥在统一串行边界接受该进入，签发与本次显示周期绑定的 hostVisitToken，并以默认关闭的入站门槛登记它；随后启动 / 显示 Unity。签发 token 不等于容器已显示、Unity 已 ready 或实际可 relay。
3. 原生通过显示握手的独立回执 / 等价内部事件，返回 entryOperationId、hostVisitToken 及当前宿主状态；该回执不能被等待 Unity ready 的显示 Future 阻塞。相同进入操作复用同一身份，不因回执重复、状态查询或 onUnitySurfaceShown 再分配 token；真正的新 visit 才取得新身份。这些关联字段只在 Flutter↔原生 Bridge 内使用，不改变 Unity 收发 JSON。
4. Flutter 收到握手后，同步校验账号、本地 visit 及该握手捕获的宿主建立标识仍有效、未退出且原 startupDeadline 未到，再绑定 hostVisitToken。同 visit 的下一篇可以推进剧情进入代次，但不会单独作废仍有效的宿主建立操作；不能据此丢弃同宿主的有效握手，也不能给旧握手补贴另一宿主身份，身份分工见后文。绑定 token 不重新起算 120 s，也不重建进入意向或设备准备。显示确认与宿主可 relay 证据仍各按其事实记录；消费进入意向前须确认本次显示成功。
5. **token 未取得期间，状态只在 Dart 合并为最新本地投影，不发状态提交。**它不占用普通 / 关闭请求槽，不分配发送 attempt，不启动 availabilityAckTimeout 或 availabilityRelayTimeout；握手本身使用原启动期限兜底。token 取得后且有关闭请求槽额度时，发送时读取最新投影，构造第一份完整关闭状态 envelope：携带本次 token、有效 revision / gateGeneration / 关闭同步代次，enabled=false，connected 按此时实际 ready 计算。不回放 token 取得前的状态历史，也不绕过全局槽额度。
6. 第一份状态实际提交后才开始原 2 s availabilityAckTimeout；宿主可在 Unity 尚未 ready 时先返回 queued。queued 与当前宿主可 relay 两项证据都满足后，再起算独立 2 s relay 观察。显示、准备和关闭 relay 全部满足且进入意向仍有效时，才按既定 v19 进入策略开启。
7. 握手期间失败、退出 / 切号或启动到期时，立即作废本地进入作用域及意向、清理原设备准备；没有 token 时也不尝试发送无身份的关闭状态。原生按 entryOperationId 精确取消 / 作废对应待进入周期；迟到签发或显示回调只收尾原操作，不能绑定到新 visit、重新打开已作废周期或关闭另一有效周期。有 token 后的状态提交仍走原版本闸门，不能给旧 envelope 补贴新 token。

早到宿主状态事件须携带 entryOperationId 和原生已签发的 token；Dart 可合并保留当前待进入操作的一份最新宿主状态及其 Dart 接收时间，握手校验同一 token 后再采用，不无限保存事件历史。token 绑定前收到的播放 true / signal 不进入延后重放队列；原生默认门槛为关闭，Dart 也不能在后续绑定 token 后把旧请求变为有效。握手未返回、宿主就绪事件也缺失时，原 120 s 启动期限仍能终结等待。

验收覆盖 token 到达晚于设备 ready、握手超过 2 s 但在启动期限内返回、Unity ready / 显示事件早于握手、握手永久挂起、旧进入握手晚于退出 / 切号 / 新 visit、重复显示回调及请求槽已满。断言无 token 不提交状态、不计提交回执超时；绑定后只发送最新关闭投影，所有后续阶段沿用原进入身份及 deadline，不自动放行早到播放消息，不影响新 visit。

#### Unity 启动等待、queued 后的 relay 观察与通信故障

**提交回执、Unity 启动等待与实际 relay 分别计时。**Bridge 配置初值为 `availabilityAckTimeout=2 s`、首次进入 `unityStartupTimeout=120 s`、已有 visit 通信恢复 `unityRecoveryStartupTimeout=30 s`、`availabilityRelayTimeout=2 s`，均待当前 Unity 包真机校准。queued 只证明宿主登记了状态；宿主尚不可 relay 时不启动 2 s relay 观察，也不能把正常冷启动等待记为 relayUnknown。全部使用 Dart 常驻单调时钟，不读取原生时间作换算，不新增 Unity 消费 ACK。

| 观察 | 起算点 | 成功或到期处理 |
|---|---|---|
| availabilityAckTimeout | 2 s，从 Dart 实际发起该 attempt 的状态提交调用时记录 ackStartedAtMs，ackDeadline=ackStartedAtMs+timeout；仅登记 pending 尚未调用时不起算 | 期限内收到有效回执即按其 queued / stale / dropped / failed 语义处理；无有效回执则记 deliveryUnknown 并进入通信故障，不靠 relay 观察补救，不释放仍未结束的底层请求槽 |
| unityStartupTimeout | 120 s；首次进入沿用 2.4 在 Gate 放行时建立的 entryStartedAt/startupDeadline，数据准备及 token 握手共用预算，不在调用宿主、queued 或 unityReady 时重新计时 | 期限内绑定有效 token 并确认匹配宿主的可 relay 证据才结束启动等待；握手/就绪到期未完成记 startupUnknown。明确失败立即处理，不等满 120 s |
| unityRecoveryStartupTimeout | 30 s；仅用于已完成入口的同 visit 通信恢复，从首次接受该恢复操作起算；首次入口未完成时的恢复仍受原 120 s entryDeadline，不额外增加预算 | 恢复就绪未知按原通信故障合同处理，不覆盖历史 completed，不自动建立新 visit，也不因重复恢复事件续期 |
| availabilityRelayTimeout | 2 s；Dart 分别记录当前同步阶段首次 queued 的 queuedObservedAtMs 和宿主可 relay 的 hostRelayReadyObservedAtMs。两项均满足且尚无完成证据时，relayStartedAtMs=max(queuedObservedAtMs, hostRelayReadyObservedAtMs)，relayDeadline=relayStartedAtMs+timeout | 期限内收到匹配的完整 relay 证据才完成；到期仍无证据记 relayUnknown 并进入通信故障。宿主本已就绪则由 queued 起算，queued 先到则等待就绪后才起算 |

**可 relay 证据由原生消息桥提供。**Android / iOS 应用宿主按当前 hostVisitToken / 桥接周期确认既有 Unity ready、当前容器的生命周期前台事实以及实际 relay 引用已挂接，再以 Flutter↔原生内部状态事件 / 握手快照通知 Dart；queued 回执可附带当前可 relay 状态以覆盖先后乱序。生命周期事实及当前实现的缺口见 2.4“四层启动事实”：startActivity 返回、onCreate 挂接或现有乐观 unityVisible 不能替代 hostPresented；unityReady/canRelay 不表示业务或热更完成。仅收到原始 unityReady 或显示 Future 返回，不能跳过这些宿主条件。Dart 在平台回调同步接收时取自身单调时间；若宿主早已就绪则在本次握手读取其当前事实，不比较原生时间。早到事件按上节 entryOperationId 与 token 绑定规则验证；token 绑定前不能解除启动等待，绑定时也必须复核原 startupDeadline，旧 visit 证据不能解除新启动等待。这些字段不进入 Unity JSON，不修改 Unity 包或 Device；所需 Flutter/原生内部事件改造仍须实施。

**正常冷启动期间保留有效进入意向。**等待宿主就绪时初始化门槛和播放仍关闭，原生只保留最新待同步状态，不缓存剧情信号、不按计时器重复提交。只要本次进入意向及设备准备仍有效，Unity 在启动期限内就绪、关闭状态对在随后 relay 期限内完成后，即可按 v19 进入策略消费原意向；无需用户额外 toggle(true)。设备准备仍独立使用原 10 s 总期限，成功设备可保留 ready 等待宿主；冷启动等待不延长设备准备，不恢复已经超时 / 取消的准备或意向。无设备、准备全部失败、普通 false、退出及其他真实失效仍按既定规则取消意向。

例如状态在第 0 秒 queued、设备第 1 秒 ready、Unity 第 6 秒才可 relay：前 6 秒属于正常启动等待，第 6 秒开始 2 s relay 观察，关闭状态对按期完成后可自动开启本次进入。若第 120 秒仍不可 relay，则是启动未知；若第 6 秒已可 relay、至第 8 秒仍无完整转发证据，才是 relay 未知。路由首次进入还受 2.4 的统一 entryDeadline 约束：需要的初始化关闭 relay 若到该期限仍未完成，不因第 119 秒才 ready 再延长到第 121 秒；已完成进入后的独立重同步仍按原阶段期限处理。

queued 回执若已结束底层状态提交 Future，对应请求槽按原规则释放；relay 观察只是另一个有界状态记录，不重新占用发送槽，也不以槽已空闲推断转发已完成。原生明确上报 relayFailed 时立即进入通信故障，不等观察期限到达。

**每个阶段只保留一个绝对 deadline。**Bridge 仅保留当前宿主周期的启动观察和当前待确认状态同步的合并 relay 观察，绑定账号、visit、hostVisitToken、关闭同步代次和待确认 revision；后续 revision、queued 回包、最新状态替换、普通重显或重复 unityReady 只更新 / 合并待确认目标，不重新起算或增加计时器。relay 计时一旦启动，不因可 relay 状态变化而暂停或重置，也不退回重新领取 120 s 启动预算；真实桥接失效按故障处理，明确恢复才建立新周期。初始化可由同一关闭同步代次下较新的完整关闭状态对完成，不要求已被合并替换的旧 revision 再次 relay；旧的 / 不满足当前目标的完成不能清除观察。关闭同步代次及其内部关联只在 Flutter 与原生 Bridge 间传递，不加入 Unity payload。

**乱序与通知丢失**

- 若匹配的 relay 完成事件已先于 queued 到达，Bridge 先登记完整证据；queued 后到时直接收尾，不再启动计时或覆盖已完成状态。底层提交 Future 未结束时，其请求槽仍按原规则保留，不因 relay 完成而擅自释放。
- 完成通知丢失，但期限内某条入站 envelope 已携带匹配 hostVisitToken / 关闭同步代次 / relayed revision 的完整证明，可通过同一归约入口完成该观察；不能仅凭收到 true、Unity ready、readyOutputs 非空或本地 enabled 值推断已 relay。
- queued 已到但宿主尚未就绪时使用 startupDeadline，不使用 relayDeadline；两项条件均满足后，原生任务未执行、只 relay 了状态对的一半、relay 已执行却没有任何完成证据，均在 relayDeadline 归约为未知。每次就绪证据、完成事件或定时回调先检查对应 Dart deadline，不能因超时回调晚执行接受过期证明。完整 relay 证据自身也证明该宿主曾可 relay，可在同一入口结束仍有效的启动等待；不能绕过已经到期的启动阶段。若 queued 也一直不到，则原 availabilityAckTimeout 独立兜底。

**启动或 relay 到期才进入相应通信故障。**startupUnknown / relayUnknown 均同步保持 / 关闭初始化门槛、推进 gateGeneration 使旧入站资格失效，取消未消费进入意向、首次补入及普通停止兼容范围，停止本地播放并按既有设备链路收尾；保留最新 enabled=false / canAcceptStart=false 快照。正常等待启动且尚未到期不是通信故障。该故障不修改 Device 的真实 ready 或授权结果，不伪造 Device 停止失败；按全局关闭请求槽尝试通知 Unity，额度不足时仅合并，本地停止不等待通知送达。relayUnknown 表示 Bridge 无法证明完成，不等于断言原生从未执行或 Unity 已收到关闭。

同一故障只归约一次；故障通知自身再次 queued、继续变更关闭 revision 或重复 ready 不自动创建新恢复周期、重置 deadline 或周期性重试。relay 观察超时不取消原生任务，不释放底层未结束请求槽，也不允许另建并行 relay 泵；旧任务及完成回调继续精确收尾。过期关闭同步代次的迟到证明只记录原结果，不能解除当前故障、开放新门槛或恢复进入意向。

**恢复条件。**宿主明确恢复 / 一个合并后的有界重同步操作建立新的关闭同步代次及 availabilityRevision，在现有请求槽有额度时提交最新关闭状态；故障后新接受的 Flutter 下一篇同样构成一次明确恢复触发。即使 payload 相同，旧代次的 relayed 记录也不能完成新阶段。旧原生 relay 尚在途时继续由原单一泵串行 / 合并处理，不能越过它并行重发。新阶段重新观察提交回执；宿主仍不可 relay 时，首次入口未完成继续继承原 120 s entryDeadline，已完成入口的恢复才从明确恢复起算独立 30 s 期限。已可 relay 时直接登记当前就绪事实，待 queued 也满足后观察 2 s relay 完成。只有匹配的完整关闭 relay 在期限内被证明，才能解除通信故障并按当前 ready 重新开放接收门槛。没有 ready 仍报告 false/false；已有 ready 先报告 true/false。故障前被取消的意向和播放不恢复；故障后明确新建且仍有效的下一篇意向，可以按下节消费，再发布新剧情的开启状态，无需再等 Unity true。没有这类新意向时仍需有效新 true 或明确新进入。重复恢复通知合并到当前尝试，不重置其期限；正常首次启动就绪沿用原进入意向，不套用故障恢复后的关闭规则。全程不新增 Unity ACK、消息类型或 Device 接口。

验收覆盖冷启动超过 2 s 但 120 s 内就绪、启动永久未就绪、ready 先于 / 晚于 queued、完整证明先于 queued、证明通过入站 envelope 补达、宿主已就绪后任务 / 完成通知永久挂起、部分 relay、revision 持续变化不续期、旧完成晚于新恢复阶段、两个请求槽已满及原 relay 仍挂起。断言正常冷启动保留有效进入意向，初始化完成可直接开启；启动 120 s 到期才记 startupUnknown，两项条件满足后的 2 s 到期才记 relayUnknown；设备准备不续期，迟到通知不恢复故障已取消的意向，恢复重同步仍受额度和单一泵约束。

#### 通信故障后立即进入下一篇

**本轮暂缓处理：三方身份校验失败后的 Story 业务回滚与用户提示。**Flutter 已确认下一篇存在，但 Bridge / 通信协调器 / 宿主的身份校验未通过时，暂沿用 v19 的 Story 业务推进方式：回调不向 Story 返回失败，剧情会话和 `enterScene` 流程继续；不新增用户提示、重试按钮或 Unity 消息。已接受的代价是异常情况下 Story 可能已进入新剧情而 Bridge 尚未接受此次进入，设备输出可能保持关闭，不能承诺本次进入意向被消费；用户可退出后重新进入。此暂缓不放宽设备安全边界：旧身份不得获得新会话的输出资格，不得恢复旧帧或绕过初始化门槛和停止屏障；若验证发现违反这些边界，仍须修复。以下三方身份一致性、故障后恢复及正常校验通过的切篇规则仍是本轮目标；仅暂缓校验失败时的 Story 业务回滚与提示。

该暂缓只描述设备/通信三方接线的业务回滚，不允许绕过 2.4 新增的原生场景代次登记，也不涵盖登记通道已不可继续而用户被留在 Unity 内无反馈的情况。原生登记缺少确认、失败或超时时，C 的 payload 不得发送；登记超时/槽忙的可见故障回退按 2.4 执行，不通过新增 Unity 错误消息实现。已完成入口后的切篇使用 2.4 独立的场景任务/登记期限，不引用已结束的 entryDeadline，也不因此重开宿主启动预算。

**保留故障后明确接受的新进入意向，待本次恢复成功后消费；故障前已取消的旧意向不复活。**已有 fault 是通信尚不可用的状态，不是每次切篇都重新取消意向的事件。采用此规则延续 v19 新进入开启行为，避免 Unity 不补 true 时新剧情一直关闭；恢复前仍不允许输出、不缓存或补播已丢弃信号。

| 身份 / 状态 | 切到下一篇时的归属 |
|---|---|
| 剧情进入 operation：账号 generation、visit、entryGeneration | 同一 visit 内推进到新剧情；Bridge、通信协调器和宿主生命周期持有的当前剧情 operation 必须一致，用于当前意向的消费 / 取消 |
| 宿主建立标识 entryOperationId 与 hostVisitToken | 仍是同一有效容器 / 宿主周期时沿用，不随每次剧情切篇更换；首次建立时由本地进入身份关联生成，之后独立保留。真实宿主失效、旧预留已取消或恢复需要重新握手时，才按既定规则建立新宿主身份 |
| 通信阶段：关闭同步代次、availabilityRevision、attemptId 及其原 deadline | 尚未到期且仍有效的恢复阶段继续约束最新剧情意向；切篇不重开该阶段、不增加请求槽、不刷新 startup / ACK / relay 期限。已到期先结算旧阶段，再接受新进入；旧阶段完成或失败不能影响新阶段 |

**已到期先结算，不能按 Timer 回调排队顺序决定故障归属。**下一篇在同步归约入口取得同一 Dart 单调时钟的 now，校验账号 / visit 后，在推进剧情 operation、登记新意向或调用 continueEntry 之前，检查当前仍有效且尚未完成的 startup / ACK / relay 阶段期限。任一 `now >= deadline` 即先按原通信阶段和旧剧情 operation 归约超时，关闭旧播放、取消旧意向；恰好等于 deadline 也算到期。已完成、已失效或属于旧通信阶段的期限不重新触发故障。

旧阶段故障在本次归约内结算后，再接受 B、同步推进三方 operation 并登记新意向；B 此时属于故障后明确进入，可按新恢复阶段等待，不被补执行的旧超时取消。只有旧阶段尚未到期时，才把 B 合并到它继续等待，并保留原 deadline。原 Timer 回调稍后执行时，按其原宿主周期、关闭阶段及 attempt / deadline 校验，已终结阶段幂等忽略，不能改贴成 B 的超时。若是切篇之后仍有效的同一阶段后来真正到期，才取消当时最新意向。这一检查也适用于恢复中 B → C；不能先建立 C，再补处理已经到期的 B 阶段。

因到期结算而由新进入触发的恢复使用自己的既定通信预算，不是延长旧阶段；原准备 / 设备停止 / 清理期限以及实际未完成请求槽均不重置或释放。无需等待旧 Timer 被调用、旧传输 Future 返回或异步清理完成后，才登记新进入。

处理顺序统一进入 Bridge 的同步归约入口，先校验身份并结算当前已到期阶段，再推进状态，最后发起副作用：

1. 剧情 A 的当前有效通信阶段发生故障时，立即关闭本地门槛 / 播放，结束旧 G，取消当时 A 的意向、首次补入和兼容范围；设备原停止屏障、台账及未决调用继续跟踪。
2. 随后接受明确的 Flutter 下一篇 B 时，登记 B 的新剧情 operation，清旧待发和旧活动范围、捕获本次进入目标，并登记 B 的开启意向。已有有效 grant 和原准备 / 停止期限按既定规则复用；同 visit 已终结的授权绑定不复活、不重新申请。B 等待恢复期间 enabled=false，入站开始资格保持关闭，未知授权和清理隔离也不被切篇解除。
3. 在同一次同步归约中，使 Bridge、通信协调器与宿主生命周期一致指向 B；不能出现通信协调器先改 operation，再因 fault 返回 false，导致宿主仍持有 A。continueEntry 或等价操作的成功表示身份推进被接受，不表示通信健康；健康 / 恢复阶段单独记录。校验失败时不进行部分身份更新；不能简单忽略返回值掩盖状态不一致。
4. 本次故障尚未有恢复操作时，由 B 的明确进入触发一次有界恢复，建立新关闭同步代次和 revision，使用原固定请求槽及单一原生 relay 泵发送关闭状态对。恢复已在进行时只合并 B 为最新意向，沿用该阶段及剩余期限，不重置预算；槽满只保留最新关闭投影，不释放旧 Future 的槽或追加传输请求。宿主 token 仍有效时沿用，确需重新握手时按原宿主身份精确取消 / 预留，不影响另一有效宿主。
5. 当前恢复阶段的完整关闭 relay 在期限内被证明后，先解除通信故障并恢复关闭态可用性，再复核最新意向是否仍属于 B、显示确认仍有效、初始化门槛与本次设备准备仍成立；满足后仅消费一次 B 意向，建立新 G、发布开启。设备写入分别等待各自原停止屏障成功，不能为了切篇越过屏障、重置预算、恢复 A 的强度或补播恢复前丢弃的帧。准备或显示尚未完成时继续按各自原规则等待，不能因通信恢复就提前开启。
6. 恢复期间再明确切到 C，先按上面的期限规则检查；原阶段尚未到期时，C 替换 B 的意向、三个当前剧情 operation 同步推进到 C，同一恢复阶段完成后最多消费 C。原阶段已到期时先取消 B、终结旧阶段，再将 C 作为新故障后进入触发恢复。B 的回调不能开启旧剧情；当前阶段的有效完成 / 超时仍作用于当前 C，不能仅因回调捕获了先前的剧情代次就全部丢弃。宿主事件按原宿主周期校验，通信结果按原关闭阶段校验，再对当前剧情意向归约；不把旧事件改贴成新阶段身份。
7. 若当前恢复再次发生明确失败 / 超时、收到普通 false、退出 / 切号、本次进入无设备 / 准备全部失败，或相关资源按规则全部失效，则取消当时 B / C 的意向，保持关闭；后续普通 ready、unityReady、状态补发或旧成功回调不恢复它。新有效 true 或又一次明确进入仍按正常门槛处理。已经终结的旧故障阶段只收尾自身结果，不能重复取消后来建立的新意向。

此规则只细化 Flutter / 原生 Bridge 的编排，不新增 Unity 消息、不修改 Device。握手、显示及旧退出的原宿主身份保护继续生效；区别只在于一个宿主周期可以承载多次剧情进入，不能用可变的当前剧情 operation 取代已发起原生操作的宿主身份。

验收用可控时钟与宿主 / 状态提交 Future 覆盖：A 故障 → B → 明确恢复成功，仅 B 消费一次；未到期的恢复中 B → C，仅 C 开启且关闭代次 / 原 deadline / 在途槽不重置；B 等待时当前恢复再次故障或收到 false，意向取消；旧关闭阶段成功 / 失败晚到不影响新阶段；有效同宿主事件在剧情代次推进后仍可处理；旧宿主握手 / 取消不能作用于新宿主。特别在尚未执行 Timer 回调的条件下，分别把切篇归约时间置于当前有效 startup / ACK / relay deadline 前 1 ms、恰好相等及后 1 ms：未到期沿用阶段；等于 / 超过时先故障旧阶段再登记新意向，之后手动投递旧超时仍不能取消新意向；准备 / 停止预算和未完成请求槽均不刷新。另验证 fault 状态下身份推进仍一致、显式 resync / recover 不因宿主持有旧 operation 被拒绝，以及旧 idle 尚未完成时新 G 可以登记但新帧不能进入 Device。仅文档明确这些目标，不将现有未验证代码视为已满足。

#### Story 场景进入任务的代次隔离

**最后一次接受的场景进入请求生效，旧异步任务不得在新请求之后补发场景。**Bridge 的进入意向与输出代次只约束设备链路；Story 自身还须隔离进度同步、checkpoints 读取及 enterScene 发送的异步延续。该规则覆盖正常切篇和通信恢复中的 B → C，也适用于 Flutter 指定剧情进入；不是三方身份校验失败后的业务回滚或用户提示，不属于前文暂缓范围。

稳定 Story 协调层持有无 Device 类型的场景进入代次 sceneEntryGeneration；数据服务只接收捕获的原任务身份，不拥有可随 service 重建清零的场景计数器。接受已确认目标的进入请求时，在首次 await 之前同步推进代次，捕获原账号 lease / generation、当前 Story visit、服务存活身份及本次目标 characterId / sceneId / storyId / unityStoryId / permissions，形成不可变的任务上下文。接受 C 时立即使 B 的 Dart 任务失效；不能仅比较 storyId，相同剧情的两次进入也属于不同任务。该代次还须按 2.4 的原生场景代次闸门同步至 Flutter↔原生内部消息桥，但不进入 Unity JSON，不使用 grant、设备 session 或通信健康状态决定 Story 业务是否推进。

| 异步边界 | 任务校验与处理 |
|---|---|
| 引擎准备、显示或进入前的其他等待完成 | 核验原账号、visit、服务仍有效且场景代次仍为当前；只有有效任务才继续更新当前会话或执行后续进入步骤 |
| syncStoryProgressFromServer / 本地进度兜底完成 | 先核验原任务，再推进本次场景流程；B 已被 C 替代时直接结束 B 的后续发送，不等待 B 才允许 C 开始，也不回滚 C |
| _sendEnterSceneBootstrap 内部 getCheckpoints 完成 | 再次核验同一原任务，不能只在调用 helper 之前校验一次；失效时不构造或发送旧场景 |
| enterScene、该次进入附带的 userProgress / restoreUnlockProgress 实际发送前 | 每次都核验原任务，payload 全部使用捕获的原目标，不从当前 _activeSession 补上另一剧情的 characterId / unityStoryId；发送之间如果有 await，返回后再次校验 |
| 任一旧任务成功、失败、catch 或 finally | 只结束其自身工作；不得改写新任务的当前会话、清除新任务状态、补发旧 enterScene 或在新任务失败时重新启用旧任务 |

所有 helper 显式沿用首次捕获的任务上下文；不能在旧任务的 await 返回后重新捕获“当前代次”或新的进度发布 guard，给 B 的结果贴上 C 的身份。已有账号进度 guard 继续使用，但本次场景及附带进度发送还须检查场景代次；仅有账号仍有效不足以证明 B 仍为当前进入。独立的全目录进度刷新仍遵守原账号数据规则，不因本节改成设备或播放状态流程。

最终校验与实际调用传输入口之间不再插入 await 或无校验的异步队列；若发送包装自身有等待或队列，也须在真正提交平台调用前复核原任务，不能只在入队前判断。该规则拦截尚未实际提交的旧场景及其附带进度，不使用设备状态发布器的 availabilityRevision / 请求槽去合并场景消息，不改变既有 enterScene、userProgress、restoreUnlockProgress payload。

退出当前 Story visit、切换 / 终止账号时同步使原未完成场景任务失效；数据服务 dispose 使该绑定的未完成任务失效，但不能清零稳定层场景代次或原生拒旧门槛，新服务不能让旧任务重新有效。单纯通信故障 / 恢复或设备准备结果不作为 Story 场景代次的替代依据，保留前文“Bridge 校验失败时 Story 业务暂沿用原方式推进”的边界。旧进度同步等底层 Future 可以按原账号 / 原剧情的数据契约完成，不要求为此取消网络或回滚已完成的独立数据写入；其返回结果不能越权推进当前场景或发送到新 visit。

**Dart 提交、原生登记与 relay 是不同边界。**本节“实际提交”明确指 Dart 已调用平台传输入口，不是 Unity 已收到；C 被 Dart 接受后，尚未提交的 B 不得再发起平台调用。B 若此前已调用平台但尚未执行原生代码，属于在途任务，Dart 本地检查无法撤回。2.4 必须另外维护原生最新场景代次：原生登记 C 后，即使 C 已 relay、B 才到达，B 也须按较旧代次被拒绝；不再依赖通用发送链路的到达顺序或 dispatchOperationId 去重。

原生获知 C 之前仍不能禁止所有 B relay：若顺序为“Dart 接受 C → C 的代次登记尚未到原生 → 原生先处理已在途 B”，原生尚无拒绝 B 的证据。严格的原生拒旧保证从 C 在原生串行边界登记时起成立，登记回执供 Flutter 确认该事实；这不把 Dart 本地接受改名为原生接受，也不推迟本地立即失效。若要求从 Dart 接受时刻起连已在途 B 都绝不 relay，现有异步桥与不修改 Unity 的边界不能兑现，须另行确定跨端同步/消费合同，不能以增加字段声称已解决。已实际 relay 的 B 仍不承诺撤回或取消 Unity 后续处理。

**已接受的 Unity 通知限制。**现有 `storyEntered` 不携带 Flutter 场景进入代次，Unity 代码和协议不修改。Flutter 无法区分迟到的旧剧情通知与 Unity 内部主动进入同一剧情；继续按现有接收语义处理，可能暂时改变 Story 当前会话，不将它推断或补贴为新的 Flutter 场景任务。该降级不放宽设备门槛及旧操作隔离。

验收用可控进度 / checkpoints / 发送 Future 分别挂起 B 的进度同步、helper 内 checkpoints 读取及 enterScene 返回后的附带进度阶段；随后接受并完成 C，再恢复 B，断言不新增 B 的 enterScene / 过期附带进度，不覆盖 C 的会话，也不恢复 B 的 Bridge 意向。另覆盖 B 在 C 接受前已提交、C 失败时 B 不复活、相同 storyId 重复进入、退出 / 切号 / dispose 后旧任务返回，以及发送包装排队后 C 才被接受的情形。原消息结构、Unity 与 Device 均保持不变；文档目标不代表当前代码已实现或测试通过。

#### 整体播放代次与设备输出分支的作用域

`playbackGeneration` 属于一次整体播放：播放关闭时，接受有效 toggle(true)、消费一次有效进入开启意向，或接受普通停止范围内的兼容非零信号，均可建立新代次 G；当前有效播放中的重复 true 不更换 G。显式 true / 进入重置从当时 readyOutputs 初始化 activeOutputs，本次进入时已连接设备的首次准备仍可按下节补入；兼容非零恢复只选择普通 false 前记录且此刻仍有效的原精确绑定，不能扩大到全部 ready。每台设备的活动输出绑定以 `(G, exact target/session, grantId)` 标识。每设备执行器和正常 idle 屏障管理自己的资源与调用，不拥有也不能单独推进整个 G。

#### 首次准备设备补入当前播放

进入时已连接、仅首次准备较慢的设备可以补入当前 G；播放期间新增连接、断连后恢复或已失权设备仍只进入 readyOutputs。两者由 Bridge 在进入边界捕获的精确会话区分，不按产品类型或授权完成先后推断，不要求 Unity 再发 true，也不修改 Device。

**Bridge 内部记录**

| 记录 | 建立与用途 |
|---|---|
| 本次进入作用域 | 使用既有账号 generation、visit 和本次进入代次，绑定新 visit / 已接受的 Flutter 下一篇进入；重复通知不重建 |
| `entryTargets` | 在该进入事件归约时，从当前 Catalog 一次性捕获已确认连接的 `(logicalDeviceId, connectionSessionId)` 集合；能力尚在加载或授权尚未完成仍可列入，不等待全部变为输出 ready 才记录，不从历史或后续重连补齐 |
| `pendingInitialTargets` | `entryTargets` 中首次准备尚未终结的精确会话；沿用每设备原 prepareDeadline，首次成功 / 失败 / 超时 / 取消时同步移除，不等取消或释放完成，不刷新或重申来重新取得资格 |
| 本次首次补入绑定 | 本次进入首次成功建立 G 时，把仍有资格的 `pendingInitialTargets` 关联到该 G。进入开启意向已消费不清除此绑定；G 结束、显式停止或强制关闭后清除，不能转绑后续 G |

以上记录只保存于 UnityDeviceBridge 的现有归约状态，不新增 Unity / Device 字段或公共接口。`entryTargets` 只表示进入时已连接，不代表已获授权；连接处于恢复 / 断开阶段的目标不作为初始候选，仍按既有连接与输出可用规则准备。进入下一篇捕获新的集合；此前已在 ready 的精确绑定直接参加新 G，仍在同 visit 同 session 首次准备中的分支可沿用原准备操作，并以新进入作用域登记首次补入资格，不创建第二次申请。

**准备完成时的处理顺序**

1. 首次申请返回 granted 后，继续等待原授权订阅首包确认 `state.isActive(grant)`，并核验 session、能力及执行器，全部满足才安装 ready；申请返回本身不能触发补入。
2. 通过 Bridge 的同一归约入口处理“该精确会话首次准备成功”。若尚无 G，仍按既定初始化门槛和有效进入意向启动首台；将此刻已 ready 的候选加入 activeOutputs，并给其余首次准备中的候选绑定这个 G，不等待全部准备完成。
3. 若当前已在播放，只有成功事件属于本次进入作用域、目标仍在 `pendingInitialTargets`、连接 session 未变、从未断连 / 失权 / 被隔离、首次补入绑定仍匹配当前 G，才直接把 `(G, exact target/session, grantId)` 加入 activeOutputs。准备请求可早于下一篇进入发起，但完成时必须按最新有效进入记录和当前 G 归约，不能由捕获旧 G 的回调直接安装分支。
4. 成功补入只增加这一分支，不更换 G、不重启已有设备、不重新申请或释放其他 grant；移除该目标的待补入项。重复准备通知对同一精确绑定幂等；播放中的重复 true 也保持幂等，补入由准备成功事件驱动，无需重复 true 重新扫描全部 readyOutputs。
5. 当前处于普通停止、强制关闭、已退出或补入绑定已失效时，仅将仍符合条件的准备结果安装为 ready，不自动开闸、不把它加进普通 false 的兼容恢复范围；账号 / visit / session 已失效的结果则精确清理，不能安装 ready。之后的有效 true 或明确的新进入操作再按既定规则选择活动分支。

**只接收加入后的新信号**

补入事件与 signal 在同一 Dart 同步归约入口按顺序处理，遵循“Dart 入站时固定设备范围”。接收一条 signal 时，在平台回调内、异步广播或排队之前捕获当时 activeOutputs 的不可变绑定列表；各设备队列继续使用该列表中的 G / session / grant，后续只可剔除失效项，不能扩大范围。补入时不向新设备复制另一设备正在播放的帧、最新帧缓存、待发帧或有限帧的剩余时长，也不重建那些帧的计时器；没有后续新 signal 时，新设备保持零输出。补入之后进入 Dart 的合法 signal 才包含新分支，按其能力过滤并执行原 delay / duration、停止屏障与过期检查。原生已接收但尚未进入 Dart 的消息不属于此前已固定范围的帧，允许按其 Dart 入站时的集合处理；不据此证明 Unity 生成时刻。

**资格取消与失败隔离**

- 单个候选的首次准备拒绝、失败、超时、取消、断连、session 替换、授权撤销或执行器隔离，只移除该候选的首次补入资格，不中断其他活动分支，也不循环申请。恢复后的新 session 即使 logicalDeviceId 相同也不匹配旧 `entryTargets`。
- 普通 toggle(false)、明确进入下一篇、退出 visit / 账号终止或通信故障关闭，清空本次 `pendingInitialTargets` 的补入资格并结束首次补入绑定，包括尚未建立 G 的候选；普通停止不因此取消仍有效的 Device 准备，之后成功仍可安装 ready。false 后普通非零兼容恢复建立的新 G 不继承旧待补入设备，显式 true 也不复活被停止取消的资格；明确进入下一篇则单独捕获新集合并登记新作用域。
- 当前全部活动分支真实失效并结束 G 时，清除该 G 的全部待补入资格；尚在准备的设备以后成功只能成为 ready，不能让已关闭播放突然恢复。普通 signalEnded、有限帧到期、全零信号与正常 idle 不结束 G，不清除其他初始设备的首次补入资格。

验收至少覆盖：ONE / MIO 同时已连接、授权先后顺序互换，两者均可加入同一 G，后加入者只收到新帧；加入前已接收但仍排队的帧不投递给后加入者；后加入前发生 false、退出、切篇、session 替换或全活动分支失效时不误加入旧 G；初始一台准备失败不影响另一台，恢复 / 新增连接仍不自动加入；重复 true、ready 通知及准备完成回调不重启 G、不重复申请。所有场景只改 Bridge 接线及内部集合，沿用现有 Unity 协议和 Device 接口。

#### 单设备失败与整体播放状态归约

单台设备发生执行器超时、撤销、断连或安全失败时，只终止该设备在 G 下的活动绑定：取消它的开始/到期计时、清除它的待发、移除它的 ready，按原因清理或隔离它的 exact session。只要 activeOutputs 仍有其他有效分支，**G、playbackEnabled 及其他设备的帧、计时器、grant 和停止屏障均不改变**；后续共同信号继续投递给剩余活动分支，不需要 Unity 再发 true。状态发布器按归约后的集合计算状态，不因一台超时发出全局 toggle(false)。

| 归约后的集合 | 整体播放及 Unity 状态 |
|---|---|
| 仍有有效活动分支 | 保留 G；原播放开启时保持 connected=true、enabled=true |
| 当前 G 仍有效，本次进入集合内另一精确会话首次准备成功 | 按首次补入规则加入同一 G，保持开启，不重置已有分支或补发旧信号 |
| 当前 activeOutputs 已空，但还有此前恢复/新增、尚未加入 G 的 ready 分支 | 结束 G 并关闭 enabled，connected=true；发布 true/false，等待新 toggle(true)，不能把这些分支自动加入旧 G |
| readyOutputs 已空 | 结束 G 并关闭 enabled；发布 false/false，准备恢复后仍需新的播放请求 |

最新授权仍匹配的正常 idle 不从 activeOutputs 移除分支；仅有正常停止屏障不会触发“活动分支已空”。若收到有效 transitioning 则撤下匹配活动分支，不能套用 idle 保留规则。Unity toggle(false)、明确进入下一篇、退出/账号终止，以及当前通信故障策略要求关闭整体播放时，主动结束整个 G 并对其全部活动分支收尾。只有普通 false 保留原精确绑定的兼容恢复范围，强制关闭清空该范围。局部首次准备失败不影响已播放设备；同次进入中首次准备较慢且资格仍有效的设备可补入 G。局部恢复 / 新增连接则只加入 ready，下一次显式 true / 进入重置才可选入新的整体代次，普通非零恢复不能自动加入。所有“终止该设备播放”的措辞均指移除该活动绑定，不代表取消整体 G。

#### 产品无关与单信号多设备分发

Unity 每次只发送一个 bluetoothSignal，包含 swing/vibration 及可选 durationMs/delayMs，不含产品或设备字段。Bridge 解码、限幅一次，再对活动 ready 分支按 Device supportedChannels 分别过滤、构造独立不可变帧；双通道目标保留两者，vibration-only 目标过滤 swing。MIO 的过滤是能力结果，不是型号分支。

Bridge 不读产品枚举/名称、不按产品去重或计算连接上限。Device 实际提供并已授权的每个不同 logicalDeviceId + connectionSessionId 独立准备、输出和清理；准入/同产品冲突由 Device 处理，不伪造同产品超限目标。同一逻辑设备仅使用当前 session。

```text
visit 开始/新连接确认
  → UnityDeviceBridge 申请当前 exact session 的 Device grant（播放仍关闭）
  → 状态首包确认 + 执行器 ready
  → 向 Story/Unity 发布 connected=true
     ├─ 本次进入意向有效且初始化门槛完成：按 v19 重置 enabled=true
     └─ 连接恢复 / 无有效进入意向：enabled=false，等有效 true

Unity toggle(true) / 有效进入重置 / 原普通停止范围内的兼容非零恢复
  → Bridge 打开已准备输出分支的播放闸门（不再申请授权）
  → 同次进入时已连接的其他精确会话首次准备成功：补入同一 G，仅接收后续新信号
Unity 一条 {swing:70,vibration:40}
  → 双通道分支 {swing:70,vibration:40}
  → 单通道分支 {vibration:40}
  → 各自已绑定 grant 的输出器，设备间并行
```

初值缺省为 0，强度限制 0–100；沿用 signalDurationMs/signalDelayMs 别名。显式 duration 必须正数、delay 非负；坏帧不覆盖合法待发值。过滤后全零登记停止，不能直接跳过让旧信号继续。逻辑到物理协议仍由 Device/Profile 完成。

#### 同设备命令顺序与停止屏障：Bridge 次级方案

**本次不改造 Device 的代码、逻辑或公共接口，也不以修复共享 Manager 为本桥接集成的实施前置条件。**当前 Manager 存在两处与理想屏障契约的差距：后帧可替换仍在排队的前帧，前帧随后可能返回 targetUnavailable；stop 的队列任务在发起 adapter.stop 后结束，最终停止 outcome 在写队列外等待。仅串行 Bridge 调用仍不充分：有限 duration 的 A 提交返回后，Manager 可以自行到期停止，B 仍可能越过未完成的停止。次级方案因此必须同时采用**每设备串行调用 + Bridge 托管剧情时序**。

Bridge 保留 Unity 原始 delay/duration，但向 Device 提交的每一条非零帧固定为 `durationMs=null、delayMs=0`，使用现有连续、立即开始的接口语义。延迟开始、有限时长到期和停止均由 Bridge 执行器管理；到期通过同一执行器显式 `await submitIdle()`，不再触发本来源的 Manager 有限 duration 定时停止或正 delay 替换停止。不得回退为透传有限 duration 或“等待估计停止耗时后直接发 B”。

**逻辑接收、停止结果与 BLE 写入的保证边界**

| 可观察结果 | 实际含义 / 不能推导的保证 |
|---|---|
| submit(A) 返回 accepted | Adapter/Router 已接收逻辑帧，Sender 后续异步写入；不证明 A 已开始/完成 BLE 写入、旧写已排空或硬件已执行 |
| Bridge 按序 await submit(A)、submit(B) | 只保证本来源 Device API 调用有序；普通 A→B 更新允许 A 的 BLE 写入仍在途，不承诺每帧必达或逐帧物理完成 |
| submitIdle(I) 返回 accepted | 现有 Device 停止操作返回成功；是 Bridge 允许后继 submit 的依据，不能由普通 submit 成功替代；不是电机停转的设备端消费回执 |

当前生产链路中，Manager 的 submitIdle 作废旧调度并等待 stop outcome；Adapter 经 Router.stop 调用 Sender.stopAndSendSafetyStop。Sender 取消周期刷新、清除当前帧，再将零输出作为安全写交给 BleConnectionManager。安全写通过同一 GattCommandQueue.run 排队，已有 GATT 操作不被打断；队列等待该操作的 action Future 收敛后才执行安全写，并等待安全写的 gatt.write 返回。停止结果沿 Adapter/Registry/Manager 返回，Bridge 才能继续 B。因此 A→idle→B 的传输顺序依据是**既有停止链路与 GATT 队列 + Bridge 等待 idle 结果**，不是 Bridge 等待 submit 就排空了旧物理写。

Sender 的 `_sendInFlight` 只约束自身常规发送循环，stop 不通过它等待旧发送；底层排队由现有 GATT 队列承担。Sender 常规写的本地 timeout 不取消真实 GATT 操作，也不能据此认为队列已空。若旧写不收敛或停止失败/超时，Bridge 不继续该设备的 B，按局部失败/隔离规则处理；不能 sleep 固定时长、观察 Sender 标记、补发持续帧或只 await adapter.stop 的发起动作来冒充排空证明。

以上是当前 Dart/传输接口的操作顺序，不是 BLE 外设对物理执行的确认：writeWithoutResponse 或平台写 Future 返回不证明电机已停转，也不能证明一个超时的平台请求在硬件侧不会迟到执行。仅改 Bridge 无法新增底层 flush/cancel 或外设 ACK 能力；保留既有停止契约和失败处理，不宣称修复这类底层竞态。验收必须区分 Bridge API 顺序、真实 GATT 队列/写 Future 顺序与真机执行，不能让一个“stop 调用即成功”的 fake transport 证明物理排空。

**执行器与代价**

- 每个 logicalDeviceId + connectionSessionId 独立持有 Bridge 执行器。正常运行时最多一个在途 submit 或 submitIdle，必须等待其 Future 返回并归约结果后才发起下一次调用。A 的 submit 返回只代表该次逻辑提交收敛，不等待 A duration 结束或其 BLE 写 Future 完成；本地“无在途 API 调用”不代表“无在途 BLE 写入”。不同设备执行器并行，不收敛为一台设备输出。
- Unity 仍只输出一条双通道信号流。Bridge 同步解析/分配 messageSequence，按能力生成独立分支并投递给所有对应执行器，不 await 某设备后才投递另一台，也不堵塞接收控制命令、进度消息或 Unity 状态发布器。
- 普通待发帧仅保留最新一份，后到合法帧覆盖尚未调用 Device 的旧帧；丢弃用 Bridge 本地 superseded 结果记录，不伪造 Device 拒绝。输入值域/时序必须先校验，坏输入不能覆盖合法待发帧。已经调用 Device 的帧不可撤回，后续帧只能等本次调用结果。
- 接收 idle/end/过滤后全零时，立即推进本地 idleEpoch、清除此前待发帧并登记优先停止。若 submit 已在途，先等其返回，再调用 submitIdle；因此该方案允许“收到停止消息 → 发起物理停止”之间存在前一调用收敛的延迟。不能继续承诺收到消息当下立即调用 Device 或取消已开始的写入。
- 有限帧到期同样登记显式停止屏障，但到期事件只归属该帧，不作为新的 Unity 全局停止消息；不得清除更新帧 B。若 A 到期屏障先于 B 发起 submit，B 必须等待 idle accepted；若 B 已先发起，按 B 的结果及帧身份处理旧 A 的到期事件。
- idle 在途期间新帧 B 只保存在 Bridge，**在 idle 返回 accepted 且本次播放代次/session/grant 再校验通过之前，不调用 submit(B)**。不依赖 Device 队列自动保证 B 不越过停止。

**顺序规则**

| 到达顺序 | Bridge 的 Device 调用顺序 / 待发处理 |
|---|---|
| A → B | await submit(A)；B 尚待发时可被更新帧替换；A 逻辑接收或单帧拒绝收敛后才考虑最新 B，不等待 A 的 BLE 写完成或完整播放时长，不额外制造排空屏障 |
| A → idle I → B | 立即在 Bridge 登记 I 并清除 I 前待发帧；await submit(A) → await submitIdle(I)；I accepted 后才可能调用仍有效的 B |
| I 停止失败 | 终止该设备的活动输出绑定并清空其 B，按 typed result 和状态流处理授权失效/安全锁；其他有效活动分支继续，整体播放按集合归约 |
| A → I → B → J | J 同步清除尚在 Bridge 的 B。若 I 尚在途且其后没有调用过新 submit，J 可共享这次停止结果，不必再制造一次 Device idle；J 的本地作废边界仍保留 |
| idle 后又收到新帧 C | 仅在 Bridge 的最新待发槽更新；停止 accepted 后重新校验并处理最新仍有效帧，不顺序补播积压历史 |
| toggle(false) | 同步关闭播放闸门、结束旧 G 并清空待发，保存原有效精确绑定的兼容范围后串行 idle；保留 grant/ready，不立即回灌 false。后续 true 或兼容非零恢复建立新 G，仍等同 grant 旧 idle 成功 |
| 退出、撤销或 session 失效 | 同步关闭路由并清空待发，之后不再调用旧 grant；主动退出释放有效 grant，被动失权由 Device 收尾 |

正常 idle 操作的完成归属于 `(exact session, grantId, idleOperationId)`，与播放请求代次分别记录：关闭后有效 true、进入重置或兼容非零恢复可创建新播放代次，但不会使同 grant 上尚未完成的 idle 失去归属。idle 结果只能推进/失败该停止屏障，不能把旧 playbackEnabled 写回；真正提交后继帧时再复核该帧所属的当前播放代次。重复 idle 的合并仅允许在同一 target/grant 且同一次 idle 之后没有任何新 submit 发出的条件下。完成回调按 idle 操作身份归属，可覆盖合并期间更新的停止边界；不能因为 idleEpoch 已变化而丢掉当前唯一停止的成功结果，也不能因此恢复已被 J 清除的 B。停止结果和安全失败始终按当前 target/grant/session 规则处理。

#### Dart 单调时钟与接收时间契约

**本轮不做原生与 Dart 的时钟同步。所有 Bridge 调度使用 Dart 同一个常驻单调时钟，计时起点统一为 Dart 入站；原生接收时间只用于日志。**Unity 的 delayMs / durationMs 及其既有别名保持毫秒时长语义，不新增 Unity 时间字段，不修改 Device 计时器或默认超时。

| 时间 / 字段 | 取得方式与使用范围 |
|---|---|
| `nativeReceivedAt` | 原生可选诊断字段，沿用所在平台既有日志时间来源和格式；不参与开始 / 到期、过期判断、停止预算或入站门槛，也不与 Dart 数值相减 |
| `dartReceivedAtMs` | Flutter UnityBridge 的平台消息回调一进入 Dart 就读取常驻 `Stopwatch.elapsedMilliseconds`，在解析、异步广播或任务排队前固定；同条消息只记录一次，所有设备分支共用 |
| `startAt`、`endAt`、停止 / 观察 deadline、`nowMs` | 全部是同一 Dart Stopwatch 原点下的毫秒值；只能相互比较，不混入 DateTime.now、原生日志时间或平台 uptime |
| 日期、时区及北京时间展示 | 只属于既有日志的记录 / 展示，沿用 v19 日志处理，不参与调度，也不因本方案引入跨端时区转换 |

常驻时钟在应用级 Bridge 生命周期内启动一次并持续运行，不因进入 / 退出 story、账号切换、数据 Provider 重建、某台设备准备完成或重同步而 reset / stop。新进程可从新的原点开始，旧任务按既有身份作废，调度时间不持久化、不跨进程或跨时钟实例复用。Bridge 测试可注入同一语义的可控单调时钟，不能用修改系统日期模拟调度推进。

delayMs / durationMs 已是毫秒；以 Duration 配置的停止和观察预算先取毫秒值再与单调时间相加，不能把秒数直接当毫秒。定时等待使用距离 deadline 的剩余毫秒，回调再核验当前时钟；不把 DateTime 的 epoch 毫秒用于这些计算。

**计算和排队规则**

```text
dartReceivedAtMs = clock.elapsedMilliseconds  // Dart 平台消息回调入口固定
startAt = dartReceivedAtMs + (delayMs ?? 0)
endAt = durationMs == null ? null : startAt + durationMs

nowMs = clock.elapsedMilliseconds
nowMs >= endAt（有限帧） → 丢弃过期候选
nowMs < startAt         → 等待剩余时间
其余情况               → 复核身份、授权及停止屏障，再提交
```

- 先取得 Dart 接收时间，再同步解析、校验和捕获消息绑定，全部完成后才异步广播 / 排队；坏消息直接丢弃。合法消息的时间和不可变绑定随内部命令保留，不能在输出执行器出队、等待旧 idle 完成或重试状态同步时重新记时或选择设备。逐设备过滤不重新计算起点，首次补入设备不复用此前 Dart 已接收的帧。
- 定时器只用于唤醒，回调执行、任务恢复或真正提交前均重新读取同一 nowMs 检查 deadline。若等待后有限帧已过 endAt，就丢弃，不延长为“从现在完整播放 duration”；到期停止仍以原 endAt 登记。
- Unity 入站 false / signalEnded / 全零信号等显式停止，从该消息的 dartReceivedAtMs 计算停止 deadline；本地进入下一篇等停止操作在 Dart 登记停止意图时读取同一时钟。有限帧到期则从原 endAt 计算，不能从延迟执行的定时回调时刻重新起算。排队和等待已有 submit / idle 都消耗原预算，重复停止不续期。
- preparationTimeout 从 Dart 首次登记该精确 session 的准备操作起算，各准备阶段只使用同一个剩余预算；取消和精确 grant 释放的 preparationCleanupObservationTimeout 各自从第一次清理调用起算，不延长准备期限。authorizationObservationRecoveryTimeout 从 Dart 首次接受该 exact session 的观察故障时起算，含等待 Bridge 旧外层结束 / cancel 完成到新有效首包，不证明 Device 内层已取消；重复故障与重订阅不续期。
- submitObservationTimeout 从 Dart 调用 Device submit 时起算；availabilityAckTimeout 从 Dart 提交状态尝试时起算；unityStartupTimeout 从 Dart 接受新 visit 的显示 / 启动操作或真实桥接失效后的明确恢复操作时起算；availabilityRelayTimeout 从当前阶段 queued 与宿主可 relay 两项证据均已在 Dart 收到时起算，取两项接收时间较晚者，后续合并不重置。全部使用同一 Dart 单调时钟，完成证明先到时不再启动 relay 计时。Device / Sender 原有超时由其自身实现负责，Bridge 不拿它们的时间原点参与计算。

**明确的延迟边界。**Unity 生成消息到原生、原生接收到进入 Dart 的耗时均不计入上述窗口，不根据 nativeReceivedAt 推算或扣除。该方案保证同一 Dart 消息的各设备分支共享窗口及排队不重置时间，不承诺从 Unity 生成 / 原生接收时刻精确对齐；Dart 入站前若已延迟，实际输出也可能整体后移。Dart 入站后的排队、授权校验和停止等待计入原窗口，延迟处理过期帧仍丢弃。单调时钟无需时区，系统日期 / 时区调整不改变这些计算。

验收覆盖：同条消息多设备共用接收时间；Dart 回调后再挂起处理，恢复时不重置窗口；跨过 endAt 的帧丢弃、晚执行的到期停止不重开预算；修改原生日志时间或设备日期 / 时区不影响调度；原生到 Dart 传输延迟只使 Dart 起点后移，不触发跨端时间换算。仅在 UnityBridge 内验证此契约，不新增 Unity / Device 接口。

**Bridge 托管时序窗口与失败结果**

1. 接收合法非零信号时使用 Dart 入站已固定的 dartReceivedAtMs，保存原始 startAt = dartReceivedAtMs + (delayMs ?? 0)、endAt = startAt + durationMs（有限 duration 时）；所有计算均为同一 Dart 单调时钟的毫秒值，各设备分支共用，不读取原生时间。Bridge 等到 startAt 才可提交；若等待调用/停止屏障期间已到 endAt，直接丢弃过期候选，不补足时长。duration=null 没有结束定时器。原始窗口不跨播放代次或 session 补播。
2. 每设备分别记录已接受活动帧和最新待发候选，不因接收候选就删除活动帧的结束计时。提交前再次检查窗口和活动帧到期状态：到期停止已应执行时，先完成 idle 再考虑候选。真正提交的帧只含该设备支持的强度及 `durationMs=null、delayMs=0`；endAt 留在 Bridge，绝不传给 Device 制造结束定时器。
3. 新帧 B 要求正 delay 且 A 仍在输出时，立即登记预停，等待显式 idle 成功，并在不早于 B.startAt 时才提交 B；停止等待不重置 B 的窗口。无输出且上次 idle 后无新 submit 时无需重复预停。更晚合法帧只替换候选及其开始定时器，坏输入不能改变活动帧或候选的时序。
4. 已接受有限帧到 endAt 时，Bridge 将该帧的到期事件投递给同一执行器，显式调用 submitIdle 并等待最终结果；期间 B 留在 Bridge。普通到期 idle 与 signalEnded 一样保留有效 grant/ready 和播放命令。所有开始/到期回调捕获 `(visit, playbackGeneration, exact session, grantId, frameSequence)`，先校验归属，不能让被替换的 A 定时器停止 B。
5. 若 B 在 A 到期前已发起 submit、但结果尚未返回，A 到期先登记为待归约事件，不并发调用 idle。B accepted 后以 B 替换活动帧、作废 A 的到期事件；若 B 自身也已过 endAt，则立即登记 B 的显式停止。B 返回 invalidFrame/unsupportedChannel 时只丢 B，保留 A 原结束时间；A 已到期便执行 A 的停止。尚未提交就过期的 B 同样不能取消 A 的到期停止。此前已成功执行的预停不属于拒绝回滚范围，不为恢复 A 而重放旧帧。
6. 普通连续更新 A→B 在 A 尚未到期且无停止屏障时可以直接替换，不强制每帧先 idle；避免不断重启底层周期发送造成输出间断。Bridge 不并发调用 submit(A)/submit(B)，也不并发用 idle 作废仍在等待返回的 submit(A)，避免本来源造成排队替换的 targetUnavailable。真正返回的 targetUnavailable 仍按失败矩阵处理，不能猜测为正常替换或改判 accepted。
7. 为在途调用设置 Bridge 本地有限观察期限。超时不等于取消或停止成功：终止该设备执行器及其在当前 G 下的活动输出绑定，只取消该设备的帧开始/到期调度计时器、丢弃后继帧并移除 ready；原 grant 保留在资源台账。按最新授权事实选择清理：仍明确匹配原 grant 才主动释放；transitioning / 归属未知时记 cleanupUnknown 并继续跟踪，不额外 release；原授权已明确终结时只收尾。不能让超时 Future 的 finally 链继续提交 B。记录本地 executorUnavailable，不伪造 Device safetyStopFailed。若此前已因 transitioning 撤下路由，该超时只更新原操作观察及清理记录，不再次改变整体播放代次。健康活动分支保留 G 和 enabled=true。
8. 超时后旧调用未确认收敛期间，原 exact session 保持 Bridge 本地隔离，不能通过后续播放命令重建并行执行器；其他设备继续。旧调用最终成功也不恢复已终止的设备活动绑定、不修改整体 G 或其他分支，旧 submit/idle 与本次主动清理收敛仅完成隔离收尾，不凭播放命令在同 visit 同 session 自动重申；新的 visit 或物理 session 才按关闭态准备规则重新评估；新物理 session 使用独立执行器，旧回调不能影响它。退出/Unity 关闭作废整个 G 的时序，单设备撤销/session 更换只作废对应分支的时序；执行器须覆盖 visit 与停止清理生命周期，不能因 Story 数据 Provider 重建丢掉正在输出帧的结束计时。

该方案避免剧情帧触发 Device 内部有限 duration 自动停止，不是修复共享 Manager；授权交接、写失败等 Device 自身停止仍按现有状态/失败契约处理，不承诺覆盖其他来源或底层全部写入竞态。代价是剧情逻辑时序转由 Bridge 调度：不再依赖 Device 的有限帧 deadline；Bridge 定时器延迟、挂起或不可取消的在途写入都可能使物理停止晚于 endAt，不能承诺严格硬实时截止。恢复执行时先处理过期/停止，不能先补写过期帧；超时必须隔离，不能为追赶时间越过停止屏障。硬件短脉冲编码和周期刷新仍由原 Device/Profile 完成，Bridge 不编码物理时长。需用未修改的真实 Manager 和 recording transport 验证连续帧无内部到期定时器、Bridge 到期 stop outcome 被挂起时 B 不进入适配器，以及失败、超时和调度恢复窗口；当前仅设计，尚未运行验收。

#### 超时参数与剧情输出体验

逻辑播放时长、硬件脉冲长度、故障观察期限分别定义，不用一个 timeout 表示。当前 ONE/MIO Profile 将 duration=null 编码为 200 ms，Sender 每 200 ms 周期刷新；这属于当前 Device/Profile 实现事实，Bridge 不据此识别产品或编码短脉冲。Sender 默认单次写观察超时 5 s，停止 Registry 默认超时 10 s；本次不修改这些参数。5 s/10 s 是软件判定写失败/停止失败的期限，既不要求等满才请求停止，也不表示外设必然会震动这么久。

Bridge 采用下列统一配置初值；**首次 Unity 进入预算 120 s、同 visit 通信恢复/新切篇任务预算各 30 s、设备准备总预算 10 s、清理 / 提交回执 / relay / 输出观察及停止预算 2 s 均待真机校准，不是已验证的硬件安全上限**，不因 ONE/MIO 型号设不同值：

| 时序/预算 | 初始取值与计时起点 | 到点处理 |
|---|---|---|
| 首次 Unity 进入 `unityStartupTimeout` | 120 s，从 Gate 放行后开始自动进入时起算，数据/引擎初始化/token 握手/宿主可 relay/必要 bootstrap 共用 2.4 的 entryDeadline，重复事件不续期 | 握手或就绪未完成则 startupUnknown，数据/dispatch 到期按对应阶段处理；保留正常冷启动等待，无 token 不提交状态，不延长设备准备 |
| 同 visit 通信恢复 `unityRecoveryStartupTimeout` | 30 s，仅从已完成入口后的明确恢复操作起算；切篇、重绑定或 ready 通知不刷新原恢复期限 | 按原通信故障合同处理；不重做首次进入、不覆盖历史成功，也不放宽每设备准备/停止预算 |
| 每设备准备总预算 `preparationTimeout` | 10 s，从登记该精确 session 的准备操作时起；能力等待、requestOutput.result、outputStopping 及状态首包共用原 prepareDeadline | 立即终结准备和首次补入资格，取消原申请、清理已获批 / 迟到 grant；不刷新或分阶段重开预算 |
| 准备清理观察 `preparationCleanupObservationTimeout` | 2 s；request.cancel 和每个 grant 的 releaseOutput 分别从各自第一次调用时起算；release 包含调用及旧绑定终结观察，正常返回不续期 | 分别记录调用结果、旧绑定终结与 session 当前状态，不将正常返回或较新 idle 归因为本次 release 停止成功；未知事项继续跟踪，不重建同 session 并行执行器，不阻断其他设备 |
| 授权观察恢复 `authorizationObservationRecoveryTimeout` | 2 s，从 Dart 首次接受 onError / onDone 时起，包含等待旧外层结束 / cancel 完成、唯一一次重订阅及有效首包；每个 exact session 在应用生命周期内最多一次故障恢复，不续期或补额度；不包含 Device 内层取消确认 | 恢复失败 / 超时仍清理未知，不盲发 release、不继续订阅；最多一代有效 Bridge 观察，不承诺内层订阅无重叠或已回收。无法获得权威清理结果时隔离到原 session 独立确认终结，保留在途原调用，不自动恢复 ready |
| Unity 有限逻辑帧 | 原 endAt = dartReceivedAtMs + (delayMs ?? 0) + durationMs，同一 Dart 单调时钟毫秒值 | 到点立即登记停止，满足调用顺序后尽快发起 idle；不额外等待 200 ms、2 s、5 s 或 10 s 才停 |
| Bridge 单次 submit 观察 `submitObservationTimeout` | 2 s，从 Dart 调用 Device submit 时读取的同一单调时钟起算 | 只用于 API Future 未返回；超时终止/隔离该设备分支，按最新授权事实释放或登记清理未知，不提交后继帧；submit 已 accepted 后不靠此计时器监控异步 BLE 写 |
| Bridge 停止处理总预算 `stopResolutionTimeout` | 2 s；Unity 显式停止从 dartReceivedAtMs 起，本地停止从 Dart 登记意图时起，有限帧从原 endAt 起；均使用同一 Dart 单调时钟 | 包含等待已有 submit 返回、发起 idle 和等待 idle 最终结果的全部时间；路由撤下也不取消或重置该观察。耗尽时终结分支，仍确认原 grant 有效才释放；transitioning / 归属未知则记 cleanupUnknown 并保留台账及原 Future 跟踪，不把超时当停止成功 |
| 状态提交回执观察 `availabilityAckTimeout` | 2 s，从 Dart 实际调用该 attempt 的状态提交时起算；仅 pending 不计时，新 revision 或重复 ready 不延长在途 attempt 的期限 | 无有效回执则 deliveryUnknown 并进入通信故障；不释放未结束的底层请求槽、不并行重发，与 queued 后 relay 观察分开 |
| 状态 relay 观察 `availabilityRelayTimeout` | 2 s，从 Dart 已收到当前阶段 queued 且宿主可 relay 的较晚时间起算；与提交回执和启动等待独立，revision 合并及重复 ready 不续期 | 无完整证据则 relayUnknown 并进入通信故障，关闭 / 保持初始化和入站门槛，不释放未结束请求槽或并行重发 |
| 既有 Sender 写观察 | 当前默认 5 s，从 Sender 发起该次传输观察起算 | 异步写失败交给 Device 状态链路；Bridge 收到失效即处理，不再额外等本地 2 s |
| 既有 Device 停止 outcome | 当前默认 10 s，从 Registry beginStop 起算 | 现有安全锁/停止结果继续归约；Bridge 不能用本地 2 s 超时覆盖为 accepted，迟到安全失败仍按 exact session 记录 |

停止预算不是“前一 submit 最多 2 s，再让 idle 最多 2 s”：同一停止操作只用最初绝对 deadline。重复 end/零帧/false 不延长预算；false→true 也不刷新同一 idle 的期限，B 只能使用剩余等待窗口。任一明确失败先于期限到达就立即终止分支。预算耗尽后的清理受最新授权事实约束：只有仍确认原 grant 有效才发起 release，且不排在挂起的普通调用后；transitioning / 归属未知时只记 cleanupUnknown、保留待确认清理，不因超时推翻禁止干预未知接管的规则。Device 内部停止可能仍 pending，Bridge 不重建同 session 执行器、不循环发 stop/release。若 Bridge 任务被挂起，2 s 也无法保证实时触发；恢复执行先按单调时间判断超期并清理，不能先补发旧帧。

**帧调度计时器与操作观察计时器分开。**transitioning、失权或退出只取消已失效分支的 startAt / endAt 调度，不删除已在途 submit / idle 的身份、真实 Future 或原观察 deadline。以“idle 在途 → transitioning → idle 永不返回”为例：先撤下路由并保留 grant 台账，原 stopResolutionTimeout 到期后仅把该停止记为本地观察超时，并将未确认清理记 cleanupUnknown；不新发 idle / release，不重置期限，不改变其他设备。之后若明确原 grant 仍有效，才触发一次精确释放；若确认已被替换 / 撤销或 session 终结则只收尾。迟到 idle accepted 仍只结束原操作记录，不能证明当前授权归属、恢复 ready 或放行旧后继帧。超时结束有期限的观察等待，但不删除仍挂起 Future 和必要的被动清理跟踪。

已 accepted 的持续逻辑帧没有待完成的 submit Future：如果没有停止边界，单次 BLE 写挂起仍主要依赖现有 Sender 5 s 异步失败通知，不能宣称本地 2 s 能发现所有 BLE 故障。Unity duration=null 也不因暂时没有新信号就自行超时停止，它按现有协议持续到下一次替换/停止/失效；不新增“无消息 200 ms 即停”的规则。状态消息的 availabilityAckTimeout 只观察提交回执，unityStartupTimeout 等待宿主可 relay，availabilityRelayTimeout 单独观察 queued 与宿主就绪均满足后的 relay 完成，均与设备准备 / 停止预算分开。

| 场景 | 实际体验及协议状态 |
|---|---|
| 正常有限帧/主动停止 | 不等故障 timeout，尽快写零；感觉上的起停仍受 BLE 调度、固件和机械响应影响。短于 200 ms 的逻辑帧也尝试按原 endAt 提前停，不保证毫秒级物理时长 |
| 正常 idle 尚待确认且未超预算，最新授权仍匹配 | Unity 主动 false 时开关立即关闭；signalEnded/到期等保留原播放开关和 ready。后续动作等停止成功，已过期的动作丢弃，因此可能短暂停顿/漏掉某次动作，不补播追赶 |
| 停止等待期间收到有效 transitioning，无法确认原授权 | 保守撤下对应 ready / 活动绑定，按剩余分支更新 UI；即使最终正常停止，也不自动恢复旧绑定，不把该情况伪造成安全停止失败 |
| 单设备明确失败或停止超预算 | 该设备不再接收剧情输出；其他活动设备继续，Unity 的汇总开关仍 true。当前 Unity 无多设备状态能力，不虚构逐设备错误界面；Bridge 内部保留诊断 |
| 最后一个活动设备失效 | 当前播放关闭并清除原兼容恢复范围；无 ready 时同步 false/false，尚有未加入本轮的 ready 时同步 true/false。剧情内容继续，不等待长时间硬件清理才退出；恢复就绪本身不续播，需有效 Unity true 或明确的新进入操作 |
| 停止写失败、进程终止或调度停顿 | Bridge 可执行时停止新提交并尽力清理；异常时实际尾振取决于固件和已在途/缓存包，不能承诺 200 ms 或 2 s 内停机。进程不运行时不存在还能执行的 Bridge 超时定时器 |

200 ms 只有在固件对每个有限脉冲独立计时、不会积压动作，且不再收到非零包等前提成立时，才可能描述“最后实际收到的非零脉冲之后”的尾振量级；不能从进程退出时刻、逻辑 endAt 或写 Future 完成时刻直接推算。若固件累积脉冲、持续保持输出、断链处理不同，或平台仍有迟到包，结果会不同。发布验收分别在实际支持的固件上记录末条非零包、零包、断链/进程终止和可观察停转，测量丢零包/延迟/短帧/刷新抖动的尾振与断续；没有这些证据前不得宣称已有硬件自动停止兜底。仅调整 Bridge timeout 不能补出固件 watchdog/消费 ACK；不以缩短本地等待时间替代这项能力验证。

**必须成立的例子**

```text
Unity：S1 → end → S2（仍是一条共同信号流）
设备 A：submit(S1_A，duration=null/delay=0) 返回 → submitIdle_A 返回 accepted → 原窗口仍有效才 submit(S2_A，duration=null/delay=0)
设备 B：独立执行同样顺序，不等设备 A 的 Future

A 的 submit Future 未完成：只登记停止、丢弃旧待发，暂不调用 idle 或 B
A 已 accepted、其 BLE 写仍在途：允许发起 idle；停止零写在既有 GATT 队列等待旧写收敛
idle 已调用但停止 outcome 未完成：B 留在 Bridge，Device/adapter 都收不到 B
传输操作顺序：旧写 action 收敛 → 停止写 action 成功 → idle accepted → 才允许 submit(B)
以上不表示旧写一定成功，也不表示硬件已确认停转；普通 A→B 更新没有这道 idle 屏障
idle 失败或 A 超时：B 丢弃，不能以超时让出执行器继续发送
有限 A 到期：Bridge 定时器 → submitIdle_A → 等 accepted → 原窗口仍有效才提交 B
Device 不持有剧情帧的有限 duration，因此没有另一条本来源自动到期 stop 与 B 竞争
```

#### Bridge 内部失败矩阵与准备锁

下表只供 Bridge 集成实现使用，不投影给 Story 业务。所有结果按捕获的 exact target、grant 和操作代次归约；某台失败不清理另一台。

| 结果 | Bridge 内部处理 |
|---|---|
| accepted | 普通 submit 只表示逻辑帧已接收，不证明 BLE 写完成或旧写排空，仍观察异步失败与授权状态；idle accepted 表示现有 Device 停止操作成功，只有原绑定未终结且最新授权仍匹配才推进后继提交，不冒充外设停转 ACK。授权仍匹配的正常等待不撤销 ready，失败/超时按匹配分支移除资源 |
| 有效新 transitioning | 无论是否有本地 idle 在途，立即撤下匹配 ready / 活动 / 兼容绑定，丢弃该分支后继；保留 grant 台账和在途操作观察，不按停止原因猜授权。未知期间即使停止超时也不额外 release；后来原 grant 再次 granted 只触发精确清理，不恢复旧绑定 |
| invalidFrame / unsupportedChannel | 丢当前帧，保留有效 grant 与此前合法调度；不改判停机、不循环修改重发，不向 Story 暴露授权错误 |
| grantRevoked / targetUnavailable | 立即解除匹配 ready/活动绑定，清空后继帧，终止该 session 的当前准备资源；按现有 Device 状态收尾，不主动为被动交接再发 idle/release；同 visit 同 session 不自动抢回 |
| safetyStopFailed | 立即解除该 exact session 的 ready/活动绑定，关闭输出，记录安全锁；跨 service 重建/visit 保留，旧 session 不再准备或提交，只有确认的新物理 session 才有独立准备资格 |
| releaseOutput 正常返回 | 只记调用结束；原 exact session / grant 的绑定终结和 session 当前输出域 / 安全状态分别归约，较新 idle 不提供本次 release 的因果证明。不映射为 submit / idle accepted，不停止新持有者，旧绑定观察沿用原清理 deadline |
| 本地执行器超时/隔离 | 不是 Device 安全成功或安全失败；仅移除该设备 ready/活动绑定，禁止该 exact session 的并行执行器，清理收敛前不恢复；其他有效活动分支保留整体 G 和播放开启状态 |
| notAuthorized | 仅为 Bridge 边界不变量破坏或撤销竞态兜底；丢弃并更新 ready，不能让 Story 负责申请，也不回退直写 BLE |

被拒绝的准备请求是该次操作终态。准备状态不可冒充 ready；grantId 已换即使 owner 仍为 story 也须解绑。首包和后续 revision 只在同 exact target 内比较，旧订阅回调不能拆掉新 grant。准备请求已取消但迟到获批的孤立 grant 立即登记待清理；只有最新授权仍匹配才精确释放，首包缺失或 transitioning 时不因曾获批而盲发 release。

同一 session 被撤销/拒绝后不靠新信号、开关或列表刷新重申；连接恢复到新物理 session 时，由仍有效 visit 的 Bridge 关闭态准备规则创建一次新 request，而不是恢复旧播放请求或重放正值。该来源的准备、兼容及降级规则仅在本文定义，由 Bridge 通过现有 Device 接口执行；不修改共享 Device / BLE 文档的调用方通用规则，不改变 Device Policy、Manager 代码或其他 Feature 的恢复策略。

#### Unity 接口与 ready/播放状态发布

现有 Android AAR 与 iOS BigBoom.dll.bytes 的静态检查确认：FlutterBridge.OnFlutterMessage 分派 bluetoothState 到 HandleBluetoothState，更新 IsBluetoothConnected 并触发 OnBluetoothState；界面据此刷新可用性。bluetoothToggle(false) 可同步关闭 BlueEnable，且其 Flutter 入站处理不反向产生用户命令。无需修改 Unity 代码；实际安装包仍需真机验证。

Bridge 是唯一状态发布者，Story 不根据 raw Device 或授权状态独立发送连接回包。

| Bridge 内部状态 | connected / enabled |
|---|---|
| 只有连接、能力 loading、首次授权准备请求的 outputStopping 等待、grant 待首包或无 ready 分支 | false / false |
| 至少一个完整 ready，播放关闭 | true / false |
| 播放打开且活动分支已有完整 ready 通道 | true / true |
| 本次进入集合内另一设备首次准备完成并补入当前 G | 保持 true / true；不重建 G，不补旧帧，不要求 Unity 再发 true |
| 局部失权，另有 ready 且活动分支有效 | 保持 true / true；局部恢复不自动加入本次播放 |
| 当前活动分支全部失效，但仍有未加入本代次的 ready 分支 | true / false；结束本代次，新的播放请求才使用这些 ready 分支 |
| 唯一已确认 grant 执行正常 idle、播放命令未变且最新授权仍匹配 | 保持 true / 原 enabled，不将调度等待算作失权 |
| 普通 false 后正常 idle 未确认，或此时又接受 true / 兼容非零恢复；最新授权仍匹配 | connected 保持 true；enabled 以最新兼容归约状态为准，写入仍等待屏障；普通停止及非零恢复不触发即时开关回灌 |
| idle 在途收到有效 transitioning | 撤下对应分支，按剩余 ready / 活动集合计算；唯一 ready 被撤下时 false/false，不能以本地 idle 在途保持 true |
| 新进入准备及初始化门槛完成，进入开启意向仍有效 | true / true，消费一次意向并同步 Unity，不要求 Unity 补发 true |
| 最后 ready 分支失效或退出 | false / false，Bridge 立即关闭本地输出并通知 |
| 新 session 恢复且准备完成 | true / false，等新的播放命令，不自动续播 |

准备请求正常等待时，Bridge 保留原 request，不能因对外发布 false 就取消请求。false 是“尚未准备好”，不表示必须结束 visit；准备中 enabled=false，进入开启意向只在内部登记。首次就绪可按 v19 进入策略开启，失权后的恢复就绪仍关闭，不向外发布尚无 ready 的开启状态。

首次 granted 返回先记录 pendingConfirmation，不安装 ready；原子订阅首包确认 state.isActive(grant) 后才安装。获批与首包之间若撤销，全程不得发送一次 true。所有准备结果、授权通知、调用失败、停止结果和退出进入 Bridge 同步归约入口，再从完整 ready map 计算 connected。退出先关闸并推进 visit generation，迟到结果不能重开。

身份为 `(sessionGeneration, visitToken, preparationGeneration, playbackGeneration, target, grantId)`；状态发布快照中的 playbackGeneration 可空；准备中不创建播放代次，有效 true、进入重置或兼容非零恢复按各自作用域创建。进入开启意向和普通停止兼容范围仅由 Bridge 内部持有，退出及强制失效时清空匹配范围。connected 只由 readyOutputs 计算，不因 playbackEnabled=false 而否认仍有效的关闭态资源。

**唯一状态发布入口**

归约入口生成内部 `(sessionGeneration, visitToken, playbackGeneration, availabilityRevision, connected, enabled, gateGeneration, canAcceptStart)` 快照，由一个常驻 `UnityDeviceAvailabilityPublisher`（或协调器内的等价单一发布器）持有最新状态、已发状态与发送泵。内部身份、revision 和入站门槛字段不新增到 Unity JSON。

- `bluetoothState` 与 `bluetoothToggle` 的状态回包、初始化、Unity 显示及 unityReady 补发都走同一发布器；`syncBluetoothState` 只作为该发布器的协议编码入口，Provider 的连接监听和 service 私有缓存不能成为第二个发送者。
- gateGeneration / canAcceptStart 随这同一版本化快照提交，不单独维护一个无版本的原生 ready 缓存。设备就绪和强制失效导致的门槛变化必须登记同步需求，并按下述固定额度发送 / 合并；不套用普通 Unity false 的延后开关回包规则。原生按版本接受后先登记门槛，再处理后续入站；状态 Future / Unity relay 回执不阻塞这一登记。
- 普通 Unity false / 兼容非零恢复更新 enabled 真值和最新快照，但不因这条消息立即调度同名开关回包；进入重置、unityReady / 显式重同步读取最新快照发送，沿用 v19 的反馈时机。强制不可用必须立即安排关闭回包，不能套用普通停止的延后反馈；普通 signalEnded 不改 enabled，也不调度 false。
- 单一发布器按归约顺序发起传输调用，每次调用前同步校验当前 visit/播放代次与 revision；过期且尚未发起的快照不再发送。**串行的是同步调用次序，普通请求与强制关闭使用下述独立额度。**关闭额度空闲时，新强制 false 立即提交，不等挂起的普通请求回执、超时、Device 清理或用户存储；关闭额度已占用则只合并最新状态，本地关闭仍立即生效。回执处理不驱动旧快照重发。
- 尚未收到 Unity ready 时保存最新状态；补发时重新读取当前快照，不能重放服务重建前缓存的 true。Android/iOS 宿主除保持调用次序、隔离已结束 visit 外，还须按下述内部 revision 闸门过滤迟到状态，不能仅依赖 Dart Future 的完成顺序。
- 当前 `UnityBridge.sendToUnity` 捕获错误后仍正常返回，Android 在无 active visit 时也可能丢弃消息但返回 success。因此目前 send Future 完成不能证明已入 Unity 接收队列。实现时须在 Flutter/原生传输边界补充可观察的 queued / dropped / failed 结果（或等价内部状态），状态发送失败/丢弃不记为已送达；保留最新状态并在宿主重新可用、显示或 unityReady 时补发，不触发授权申请。这不改 Unity 消息或 C# 代码。
- 原生入队确认、宿主启动就绪与 relay 完成分别观察，均不是 Unity 消费确认。入队回执不等待冷启动，启动等待有独立 120 s 初始预算，queued 与宿主可 relay 均满足后才观察 2 s 转发；正常等待不取消有效进入意向。初始化播放门槛使用上文的关闭状态对 relay 完成，不能使用 queued 或 unityReady 代替；既有协议无消费 ack，端到端验收须检查 `FlutterBridge.OnFlutterMessage` 的实际接收与不可用处理。不能用 Flutter 发送成功代替 Unity 已处理。

**状态发送的全局固定额度**

额度属于应用级常驻状态发布器，统计尚未真正结束的底层状态提交 Future，跨 revision、attempt、账号 / visit、宿主重显及传输故障周期共用。不能为每个 revision 或故障周期重新分配。每次提交仍使用既有的一份内部状态 envelope，不把 bluetoothState / bluetoothToggle 拆成不受控的独立请求。

| 资源 | 固定上限 | 占用期间的处理 |
|---|---|---|
| 普通状态请求槽 | 1 | 包括普通 true 更新、就绪状态和一般重同步；已占用时，后续任意 revision 只覆盖最新待发状态，不再次调用原生，不等待超时才开始限制 |
| 强制关闭请求槽 | 额外 1 | 专供初始化关闭、强制不可用、关闭播放 / 失效入站门槛的 false 通知；不被普通请求占用。此槽已占用时，后续不同 false revision 也只合并，不再提交第三个请求 |
| 最新待发快照 | 1 | 以最新完整状态覆盖，包含当前 revision、门槛和关闭原因；不为中间 revision、恢复事件或消费者另建队列，发送时重新校验身份和当前状态 |

因此任意时刻此发布器最多持有 **2 个底层未结束的状态提交请求和 1 份待发快照**。latestSnapshot 表示当前真值，pendingSnapshot 引用 / 保存最新待发值，不积累状态历史；两个槽仅保留各自已发 attempt 的身份和必要完成跟踪。普通来源输出、剧情帧、进度消息不使用或改变这套状态配额。

**传输 Future 永不完成时的推进规则**

以下“false”描述需要通知的强制关闭；普通停止仍按 v19 规则不立即回灌。实际发送关闭快照时 enabled=false，connected 可独立保持 true。普通请求与关闭请求分别占用固定槽，不能把关闭排在旧普通 Future 的 `_tail.then` / 异步锁之后，也不能把每次更新都提交成新的 Future：

1. 仅在当前进入已绑定有效 hostVisitToken 后，才可发起状态提交；token 未取得时只保留本地最新投影，由启动期限兜底，不占状态请求槽或分配 attempt。实际发起调用前同步占用对应槽并登记 `(hostVisitToken, revision, attemptId)`，再调用传输层，避免连续更新在回执返回前重复占槽。普通 true(r1) pending 时，true(r2…r100) 仅保留最新状态；强制 false(r101) 在关闭槽空闲时立即独立发出。关闭槽也 pending 后，任何状态继续变化均只更新那一份待发快照。
2. 每个 attempt 的回执观察使用 `availabilityAckTimeout=2 s` 的 Bridge 配置初值，从 Dart 实际发起该 attempt 的提交调用起算，使用同一单调时钟的绝对 ackDeadline；新 revision、重复 ready 和最新 pending 替换不重置在途期限。回执归约也先检查 deadline，不能因定时回调晚执行而将超期回执当作按期完成。超时记为 deliveryUnknown、结束本地观察计时并进入故障处理，但**不释放槽、不移除底层 Future 的未结束记录**；包装后的 timeout Future 已完成不代表原 invoke Future 已结束。不能记 queued / delivered、不能据此续发或启动授权申请。
3. 只有对应底层 Future 实际成功或失败结束才释放该槽，完成回调按 attemptId 精确归属。迟到结果可释放其自身槽，但不能清除当前 pending、覆盖最新状态、恢复旧 enabled=true、解除当前故障或重置其他 attempt 的计时器；下一次调度只考虑当前最新有效快照。宿主入队回执仍不证明 Unity 已消费。
4. 新 revision、重复 unityReady、重新显示、切换账号 / visit、Provider 重建或再次进入故障周期，都不释放旧槽或增加额度。恢复事件只登记一次合并后的补发需求；对应槽空闲且当前通信条件允许时才发送。旧挂起调用不串入新 Future 链，但始终计入这两个全局额度；不能把“开始新的发送泵”解释为丢弃旧计数。完整进程终止后新启动才从空额度开始。
5. 故障周期停止普通 true 的进一步发送，取消未消费进入意向及普通停止兼容范围，并同步关掉本地输出及旧入站资格。关闭槽空闲时主动提交关闭；已占用时保存最新关闭状态。两个槽均挂起时不继续追加请求，不声称 Unity 已收到最新 false；设备安全清理照常推进，不等待状态发送恢复。
6. 恢复后按当前 ready 集合及播放状态构造快照，有额度才补发。没有有效新 true 或明确新进入操作时仍为 (true,false)，不能恢复旧 enabled=true。重复恢复通知不产生额外补发队列；普通非零帧不能解除通信故障关闭。即使 Future 后来结束，也不重放它携带的旧状态。

底层 Future 明确失败虽然可以释放其槽，也不能立即对同一待发状态无限循环重试。失败仅登记故障和最新待发；由宿主明确恢复 / 重同步事件触发一次合并后的尝试，仍须有空闲槽。正常成功后可继续调度尚未发送的新状态，旧失败或超时本身不构成新的重发触发器。

验收在 availabilityAckTimeout 尚未到达前连续产生大量不同 true revision，断言普通槽始终最多 1 个、待发只留最新；再挂起一次强制 false 并继续变更状态，断言底层请求总数最多 2 个。推进超时、重复 unityReady、切换 visit 或重建数据 Provider 后计数仍不变；分别完成旧 Future，只释放其原槽且不恢复旧状态。另验证关闭槽空闲时 false 绕过挂起普通请求立即提交，关闭槽已满时只合并而本地输出立即关闭。全部在 Bridge 内完成，不修改 Unity 或 Device。

**原生状态版本闸门（不修改 Unity JSON）**

仅在 Dart 侧加 timeout 然后继续发送不足以保证顺序：旧调用可能稍后才进入宿主。因此 Bridge 就绪/播放状态使用专用的 Flutter→原生状态提交入口/内部 envelope，与通用进度消息分开；无需修改现有通用 sendToUnity 调用者，也不涉及 Device 接口。envelope 带宿主当前 visit 的 token、递增 availabilityRevision、attemptId、当前关闭同步代次、gateGeneration / canAcceptStart 和原有 bluetoothState / bluetoothToggle 两份 payload。宿主按同一 revision 保存整个状态及门槛快照，避免旧 enabled=true 或旧开放门槛复活；接受时在统一串行入口先登记门槛和关闭同步代次，再独立 relay 原有状态，并在完成证据中沿用该关联。关闭或恢复为可操作时先 relay toggle(false)，再 relay bluetoothState，开启时按 connected 再 toggle(true) 的顺序。Unity 最终收到的仍是原有 `{type, data}`，不含这些内部字段。

- hostVisitToken 由原生消息桥在接受显示 / 建立周期请求时签发，按 entryOperationId 握手取得，不等待 Unity ready；token 未取得前不提交状态，见“首次显示握手与 hostVisitToken 取得前的时序”。Android/iOS 均执行相同校验。接收状态时先检查 token 对应的当前 visit，再在统一串行归约边界比较 revision：较小 revision 丢弃，较新 revision 替换最新快照；相同 revision 按下述待发/转发状态处理，不能无条件丢弃，也不能只在 Dart 开始调用时检查一次。
- 每个 visit 只保留最新一组待转发 (bluetoothState, bluetoothToggle)。r2=false 已接受后，尚未转发的 r1=true 从待发状态中移除；即使 r1 的平台调用此后才进入宿主也丢弃。转发到 FlutterBridge.OnFlutterMessage 前再次检查 visit 与 revision；版本比较与实际 relay 调用在同一串行边界，不留异步插队窗口。
- 原生 relay 使用一个合并调度的发送泵，仅保留正在 relay 的状态和最新待 relay 状态；不能为每个已确认入队的 revision 再积累一个独立 relay 任务。Dart 的请求槽因 queued 回执释放后，原生侧也不能由此形成无限待转发队列。
- 若旧 true 已先 relay 给 Unity，则 false 仍在其后 relay；若旧 true 尚未 relay，则只转发最新 false。不得出现 false 已 relay 后再 relay 旧 true。普通进度/场景消息不按可操作状态/开关快照的 revision 合并或丢弃。
- 宿主先登记当前状态并返回 queued / stale / dropped / failed 等内部结果，再独立调度实际 Unity relay；入队回执不等待 Unity 消费或 relay 结果。原生队列状态不由 Dart 的超时/回执完成顺序控制。

**改造范围与同 revision 补发幂等**

这完全是 Bridge 的投递职责。本文“宿主”在此专指 Android UnityChannelHost / UnityPlayerHostActivity 与 iOS UnityChannelBridge 等消息桥，属于 Flutter↔Unity Bridge 的原生端，不是 Unity C# 业务或 Device。状态投递改造限于应用组合层 Bridge、Flutter UnityBridge 及上述原生通信桥；Unity 代码、协议消费端完全不改，Device 不承担这套消息投递职责，也没有为其新增回执、版本或事件接口的实施项。其他通用消息调用者继续使用原接口，不必实现这套状态重发逻辑。

revision 表示最新状态的版本，不表示该状态已经成功转发。Bridge 必须分别保存 `latestSnapshot`、`pendingSnapshot`、转发尝试状态和 `lastRelayedRevision`，不能用“曾见过这个 revision”代替“已经完成 relay”。内部状态可为 pending、relaying、relayFailed、relayed；Dart 另记录 relayUnknown 观察结果，不以本地未知覆盖原生可能已有的真实完成记录。旧记录只能收尾原代次，不能自动解除当前故障；恢复须有新关闭同步代次的完整证明。queued 只是登记结果，不是 Unity 已处理。

| 同 visit 的输入/事件 | Bridge 处理 |
|---|---|
| 相同 revision、相同 payload，原状态仍 pending/未就绪 | 复用同一待发快照，不重复增加队列项；保留待发，桥接就绪后仍须 relay |
| 相同 revision、相同 payload，原尝试 relayFailed | 允许在桥接就绪或有界重试触发时重新 relay；若需再次提交到宿主，仍受全局请求槽限制。失败不能提前更新 lastRelayedRevision 或清空最新待发 |
| 相同 revision，原尝试 relaying | 合并重复等待者，不平行重发同一状态；回执未知/超时沿用有界故障周期，不循环制造尝试 |
| 相同 revision，已完成本桥接周期的 relay，且接收端没有重同步事件 | 可返回已有 relay 结果，不再重复排队 |
| unityReady、重新显示或原生消息桥重新挂接，需重新同步当前状态 | 即使 revision 已 relay，也只登记一次合并后的重同步需求，有对应空闲槽才提交；不清除旧未结束 Future 的占用。读取当前最新快照，不补旧版本、不重建授权或播放代次 |
| 同 revision 但 payload、关闭同步代次或 gateGeneration / canAcceptStart 不同 | 视为 Bridge 内部版本不变量错误，拒绝并记录；不能以“补发”为名覆盖同版本的状态或入站门槛 |
| 更新 revision 已被接受后，旧尝试失败或请求补发 | 不把旧状态放回队列；只保留最新快照，旧回调不能覆盖待发/成功记录 |

“幂等”指重复同步同一状态不会重复申请 Device 授权、建立新的播放代次或执行旧剧情信号；不要求同 revision 永远只允许调用 Unity 一次。原生桥 relay 在状态对全部调用返回后才记本次 relayed，部分成功、局部异常或引用缺失时保留最新状态为待同步；必要时可重发整个状态对，仍使用原 bluetoothState/bluetoothToggle JSON，按原顺序重复赋值。

Flutter 下发的状态同步不能回灌成 Unity 入站播放请求。当前 Unity 的两个 handler 已支持状态赋值及界面事件；其 toggle 同步不发出新的入站播放命令。重同步只使用现有接收接口，不要求 Unity 识别 revision、attemptId、去重 key 或新增消费 ACK，Device 也不参与消息重发。

lastRelayedRevision 只表示原生桥调用完成，不证明 Unity 已消费。无消费回执时无法承诺“严格一次且必达”；本设计采用有限重试、最新状态覆盖和就绪时重同步，保留日志/当前包端到端验证。不能为追求这个保证反过来要求改 Unity 或 Device。

这保证普通请求挂起时仍保留一次独立强制关闭提交机会、跨不同 revision 的底层未结束请求总数始终有界，以及旧调用迟到不会覆盖最新状态。关闭槽也挂起时不能保证每次新 false 都立即再次提交；此时本地停止和失效处理立即执行，只合并最新状态。若平台消息线程或 Unity 接收线程本身停止运行，也无法保证它当时已接收；恢复后仍须在请求槽实际释放、有额度时补发，并以端到端消费证据判断恢复成功。


**通知与跨异步边界的保证**

每次失权先使匹配设备的本地路由不可提交，再按剩余 activeOutputs/readyOutputs 发布最新 connected/enabled 状态对；不直接全局关闸，清理 Future 不阻塞通知。原生队列和发送 Future 超时/迟到规则如上。不向 Story 暴露 pending、grant、Device 错误枚举；Story 只接收现有协议中的 ready 与播放开关。

不能承诺一条已经在途的 true 永远与随后物理状态一致。若设备在 true 发出后立即断开，Bridge 禁止继续用该设备旧授权发起新提交，已在途写入无法由 Bridge 撤回，交给现有 Device 停止/会话失效链路处理；按剩余集合通知，最后一个 ready 失效才发布 connected=false。这是真实运行时变化，而不是“先报可用、等播放时才申请”的设计缺口。验收应分别覆盖准备期不报 true 和 ready 后真实失效的安全处理。

#### 实施位置与验收范围

1. 在应用组合层新增 UnityDeviceBridge 集成、准备协调器和状态发布器；Story 只保留剧情/visit 与协议交互，移除 StoryControlState 等授权泄漏。
2. Bridge 通过现有 DeviceConnectionRuntimeCatalog、DeviceTargetProvider、DeviceControlActions 准备每个 exact session；能力由本节单点兼容适配器只读 deviceContextRuntimeSourceProvider，取得同 session 冻结事实，不以无 session 的 DeviceContext 异步结果作为归属证明。不读产品字段、不新增或修改 Device 接口；明确接受这一处对内部投影的依赖。
3. 将现有 StoryDeviceSignalOutput 的单 grant 输出与各 Provider 的设备监听迁到 Bridge，落实每设备串行调用与 Bridge 托管 delay/duration、能力过滤、停止确认、ready 发布和关闭态授权保留；向 Device 的非零帧统一为 duration=null/delay=0。
   Dart 平台消息回调在排队前固定 dartReceivedAtMs，Bridge 共用常驻 Stopwatch 计算 startAt / endAt、过期判断和停止 / 观察 deadline；nativeReceivedAt 仅记录日志，不做跨端时钟同步，原生到 Dart 的传输耗时不计入窗口。
4. Bridge 的准备请求和非零播放闸门分开：进入/新 session 可以准备零输出资源，toggle(true) 不再申请，toggle(false) idle 保留有效准备，退出才主动释放。落实已确定的 v19 进入开启重置、普通 false 后原有效范围内的非零恢复及回包时机；该兼容性降级按产品已接受规则验收，不再以严格锁闭作为目标，强制门控和停止屏障仍须通过。
   本次进入先捕获精确连接集合，首台就绪先播，集合内首次准备较慢的设备按“首次准备设备补入当前播放”加入同一 G；停止或失效后取消旧补入资格，不将恢复 / 新增连接误作首次准备，不改 Unity 或 Device。
5. 完成授权首包竞态、局部/全部失权、跨账号/visit、消息传输挂起与版本闸门，以及未修改 Device Manager 的真实 transport 测试；当前 Unity 包执行恢复开关、Timeline 和真机双设备回归。
6. 按“本次兼容改造的具体接线”逐项实现：进入 / 下一篇使用现有 Flutter 入口，普通 false / 非零恢复使用现有 Unity 消息，设备操作仅使用现有 requestOutput / watchOutputState / submit / submitIdle / releaseOutput 及单点只读能力投影。生产代码变更限定在 Story 接线、应用组合层 Bridge、Flutter / 原生通信桥；Unity 包 / 协议、Device 及 Resonance / Controller 不列入改造文件。回归现有其他来源的申请、输出、停止和恢复，核对与既有 Device 交接规则一致。
7. 在既有状态 envelope 同步 gateGeneration / canAcceptStart，原生串行登记并为 Unity 入站固定 allowedAtIngress / 门槛代次；Flutter 按接收证据和当前事实复核。重点延迟“无 ready 时原生已接收的 true”到恢复后处理，验证仍丢弃；ONE / MIO 首次补入不更换整体门槛代次。
   设备范围以 Dart 同步入站为固定点：平台回调取时后直接同步校验并捕获绑定，再异步执行；原生到 Dart 途中完成的首次补入可参与其后 Dart 入站消息，Dart 已接收的旧帧不得因补入或重连扩展 / 替换绑定。
8. 状态发布器使用跨 revision / visit / 故障周期共享的固定槽，普通请求最多 1 个、强制关闭额外 1 个，未发送状态只保留最新一份。超时不释放底层未结束请求的槽，恢复事件不重置计数；原生 relay 也合并为一个发送泵，避免回执前后的两端队列增长。
9. 先按本地 entryOperationId 登记进入，沿用 2.4 从 Gate 放行起计的统一 120 s 绝对期限，显示握手绑定原生签发的 hostVisitToken 后才发送最新关闭快照；token 未取得前不占状态请求槽、不计 2 s 提交回执。实际提交后观察 2 s 回执，queued 与当前宿主可 relay 两项均满足后观察 2 s relay；尚在进入过程中时均不能延长原 entryDeadline。启动正常等待保留有效进入意向，完整证明乱序到达时幂等收尾，token 绑定 / revision 合并均不续期。启动 / relay 真正超时分别记 startupUnknown / relayUnknown 并进入通信故障。恢复使用新关闭同步代次和 revision，受原请求槽与单一 relay 泵限制，不恢复故障已取消的进入意向或播放。
10. 每设备 preparationTimeout 从首次登记准备起覆盖能力、申请、outputStopping 和授权首包，超时同步终结首次补入资格；request.cancel 与迟到 grant 的 releaseOutput 分别从首次调用观察 preparationCleanupObservationTimeout。调用结果、旧绑定终结与 session 当前状态分别记录，正常返回或较新 idle 均不能证明本次 release 停止成功；旧绑定观察不续期，未知清理继续跟踪原结果，不延长准备、不误释放新 grant、不改变 Device。

当前仍为设计。生产代码尚有 Story 内的单目标选择、单 grant、未过滤双通道和授权状态编排；以上迁移和端到端保证尚未实现，不能把文档变更当成已通过运行验收。

### 2.4 Story 入口检查与数据服务重建（2026-12-12 目标方案，待实施）

#### 问题与方案复核

当前 `StoryScreen.initState` 通过 `ref.read(storyBridgeServiceProvider)` 保存实例，随后执行 `StoryEntryGate.check`。实名认证强制远端刷新可能调用同账号的 `switchUser(force: true)`，使数据库、Repository 及旧 service 重建。Gate 放行后页面仍调用旧实例，`_beginSceneEntry` 因 disposed 返回空，`Future<void>` 正常完成；页面却继续标记 Unity 已显示。因此“原生握手成功”“service 方法返回”和“Unity 显示成功”必须作为三个不同事实。

只在 Gate 后重读一次 service 能修复上述窗口，但不能覆盖引擎初始化、payload 构造、显示和退出期间再次重建。完整方案保留稳定的入口/visit 状态，按数据任务绑定当前存储，并明确重试上限与显示结果；不能把 storage epoch 变化当作新 visit。

当前 `StoryUnitySyncCoordinator` 的 Provider 已 watch 用户存储与 service，会随依赖重建；不能据此认定它永久使用旧实例。它仍需迁移为稳定监听与可切换的数据绑定，以保留当前剧情、去重状态和待同步需求，并检查重建交界处的旧异步 continuation。2.1 的数据服务已独立实现，但生产接线尚未完成；本节规定接线目标。

#### 作用域和所有权

| 对象 | 生命周期与职责 |
|---|---|
| `StoryScreen` / `StoryEntryGate` | 页面持有入口句柄并展示检查、等待、失败状态；实名认证与设备历史弹窗继续由 UI 层处理。页面不缓存 storage-bound service，不向长期协调器传入 `BuildContext` 或 `WidgetRef`。 |
| `StoryEntryCoordinator`（拟新增，Story application） | app-root 常驻，保存入口请求、取消信号、当前剧情上下文和进入阶段；调用已有 lease/host 接口，协调初始化、暂停共鸣、显示及数据 bootstrap；不直接管理 Device grant。 |
| `StoryControlLeaseCoordinator` / 既有 host lifecycle | 继续持有唯一 visit token、session generation 和原生宿主操作；握手、显示、超时与精确取消使用 2.3 现有身份与接口。入口协调器不建立第二套 visit 或宿主状态机。 |
| `StoryDataBridgeService` / Story 数据绑定适配器（拟新增） | 数据服务依赖当前 Repository；适配器将当前账号、storage epoch、service 存活身份和绑定 revision 一起交付，在观察到绑定失效后同步阻止尚未提交的数据发送；无法观察的存储切换窗口按下节限制处理。 |
| `StoryUnitySyncCoordinator` | app-root 保持唯一入站监听，按当前绑定分发剧情数据消息，管理有界待同步需求；不固定捕获一个 Repository/service。 |

Story 内的基础修复涉及 `lib/features/story/` 中的页面、Gate、服务、Provider 和生命周期接线，根部已有 watch 接线按需复用。它读取既有 SessionLifecycle、UserStorage 状态/epoch、Unity host/Device Bridge 接口，暂停共鸣仍通过既有回调调用。严格的数据失效保证需要下述 Storage 合同；精确的 exitScene 提交与宿主终结顺序、生命周期前台确认及 Story payload 的 relay 结果，需要下述 Flutter/原生内部合同，均是额外前置项，不能再将完整严格方案称为“仅改 Story 即可完成”。不修改 Unity 协议指 Unity C#/既有 JSON 不变，不能解释为禁止一切 Flutter↔Android/iOS 内部消息桥扩展；若内部协议也禁止修改，就必须撤回当前方案中尚无证据支持的生命周期确认与 payload relay 保证。本节记录设计要求，不代表已授权修改这些共享实现；Auth、Device/BLE、Controller 与 Resonance 的业务接口不因本节改变。

#### 三种身份分别校验

- 入口句柄：在路由内检查开始前创建，绑定原账号 `userId + sessionGeneration`、单调递增的 attempt ID、不可变入口目标和取消信号。Gate 结果必须带回同一身份，不能只有一个脱离账号的 `true`。
- visit/宿主身份：Gate 和数据准备通过后取得现有 lease token，并沿用 2.3 的 entryOperationId、hostVisitToken 与场景进入代次；入口句柄不取代这些身份。
- 数据绑定：`userId + sessionGeneration + storageEpoch + bindingRevision + serviceIdentity`。同账号 storage 重建只替换此绑定，旧任务结果不改贴新身份。`serviceIdentity` 用于存活校验和诊断，不作为 visit 标识。

epoch 不能单独证明存储可用：当前 `switchUser` 可能先关闭旧库、后发布新实例并增加 epoch，也不保证先发布 AsyncLoading。适配器只在完成 Gate 的刷新 Future 或收到完整的新存储绑定后解析数据服务；观察到 loading/error、service dispose、绑定替换或旧库访问失败时撤下绑定，不能继续使用已知失效的旧值。入口在每个 await 后、每次数据发送前同时校验账号、attempt/场景代次和已观察的数据绑定；旧库读取失败按绑定失效/数据失败处理，不将其解释为显示成功。

**现有 Storage 的不可观察窗口。**“旧读取已成功 → switchUser 开始关闭旧库 → epoch/Provider 尚未更新 → Story 校验并发送”完全可能发生。Gate 的刷新 Future 只能约束该次刷新，不能约束随后其他调用者发起的切换。重复读取 epoch、比较 service identity、增加本地 bindingRevision、等待一个事件循环或捕获读异常，都不能消除该窗口。现有写协调器虽在切换时同步将私有 `_acceptingWrites` 置为 false，但没有公开的同步存活校验合同；不能把数据库写队列当作 Unity 发送锁或通过空写操作探测有效性。

因此在“本轮仅改 Story、Storage 保持现状”的范围内，保证限定为：**观察到失效后不再提交旧绑定 payload**。在上述尚未公开失效的窗口，原账号、原 generation、原 visit/场景均有效的任务可能提交此前已成功读取的同账号快照；不能宣称它是最新存储快照或“切换开始后绝无旧发送”。账号/visit 已明确失效时仍须禁止提交，不因本限制放宽这些隔离规则。后续绑定替换只影响尚未提交的工作，已经提交的消息仍受既有不可撤回限制。这是范围约束下的剩余风险说明，尚不能视为产品已接受的兼容性降级。

若验收坚持“从旧存储开始失效起，所有尚未提交的旧结果都必须被阻止”，则本方案存在 **Storage 前置项**，不能以 Story 内部实现标记完成。需要另行确定存储级同步失效合同：旧实例在关闭/等待前撤销只读 lifetime lease；Story 在实际平台提交入口同步检查原 lease，校验到提交之间不 await；重叠/排队切换、直接 dispose、clear 和初始化失败均遵守同一合同，新实例就绪后才发布新的有效 lease。若还有异步发送包装，必须把 guard 传至真正提交处。该合同可设计为只读存活检查，不必让 Story 监听新事件，但需要 Storage 提供原子失效依据，仍属于范围扩展；本节只记录前置要求，不授权或宣称已修改 Storage。原生已提交消息依然不承诺撤回。

适配器通过 Provider 的有效同步接线注册/撤下绑定，向常驻协调器提供普通对象和可取消等待；不能把将被销毁的 Provider Ref 或页面 WidgetRef 保存到长期异步回调。页面 dispose 只用已取得的入口句柄通知稳定协调器，不在 dispose 或迟到 continuation 中重新读取 ProviderScope。

#### 四层启动事实与证据（内部宿主协议前置项）

| 事实 | 可用证据与边界 | Flutter 可据此采取的动作 |
|---|---|---|
| 启动请求已接受 `launchAccepted` | 匹配原 entryOperationId 的 showUnityVisit 正常回执；当前 Android 在 startActivity 返回后即回执，initUnityEngine 也只是确认调用。此时 Activity 可能尚未创建。 | 记录启动请求已发起，继续等待；不标记显示、桥就绪或剧情进入成功。 |
| 宿主到达生命周期前台阶段 `hostPresented` | Android 当前身份绑定的 Activity 已挂接且到达 onResume、未被后续 pause/stop/destroy/退出覆盖；iOS 对应宿主窗口/controller 挂接、显示生命周期条件及 app active。须有原生身份匹配的状态证据，不能只读启动时置为 true 的 unityVisible。 | 可标记 markUnityShown/confirmShown 并更新宿主覆盖 Flutter 的可见性投影；仍等待桥初始化条件。此事实不证明 Surface 已出首帧、像素可见或用户已看到业务页面。 |
| Unity 通信桥就绪 `bridgeReady` / `canRelay` | 同一有效宿主的 hostPresented、当前 runtime 的既有 unityReady 证据和实际 relay 引用同时成立。热宿主可复用仍有效的同 runtime ready 事实，新 runtime 必须重新确认，不能继承旧 Activity/runtime 的 ready。 | 允许按既有协议向该宿主提交数据，结合初始化关闭 relay 的既有证据判定通信门槛；不等价于设备 ready，更不等价于业务完成。 |
| Unity 业务或热更完成 `businessReady` | 当前协议没有证明热更、资源下载、场景首帧或剧情可交互全部完成的明确合同；unityReady、storyEntered 和 enterScene 已提交均不能普遍证明这些事实。 | 本轮保持未知，不新增/伪造完成状态，不把它作为 Flutter 120 s 自动进入的成功条件；实际热更与画面完成交给 Unity 自身流程及当前包真机验证。 |

“host 显示确认”统一指第二层的生命周期确认，不再泛指 showUnityVisit Future 完成，也不宣称像素已经显示。当前 UnityHostHandshake/UnityHostEvent 只暴露 canRelay 等字段，不能独立提供第二层证据；现有 canRelay 的计算还使用启动/onCreate 阶段的乐观 unityVisible，因此不能假装现有事件已满足本节。

待实施的最小内部协议扩展是在宿主状态快照/事件中独立提供 hostPresented 与当前 bridgeReady/canRelay，附带 entryOperationId、hostVisitToken 及单调的宿主状态 revision。Android 的 Activity 绑定/重用、新 intent、onResume/onPause/onStop/onDestroy，及 iOS 的窗口/controller/app 生命周期变化，由原生统一串行归约后发布状态。生命周期回调必须先核验其 Activity/controller 挂接代次与原身份；不能在旧 Activity 回调到达时读取“最新 active token”给它补新身份。pause/退出应撤销当前 presented/canRelay，不把“曾经 resumed”作为永远有效的证明。

握手快照可携带已存在的当前生命周期事实，以覆盖热重入或事件早于握手；Flutter 只采用匹配身份的最新 revision。launchAccepted、生命周期与 ready 消息的 Dart 到达顺序可以交错，协调器分别记录当前事实，不要求严格按四阶段线性回调；迟到 accepted 不回退已确认阶段，旧身份/较旧 revision 不恢复已撤销的 presented。原始 unityReady 不带生命周期身份，只能由原生结合其可证明的 runtime/挂接事实形成证据；其无源端代次的已知归属限制继续保留，不宣称获得 Unity 业务 ACK。

该前置项需要修改 Flutter 内部宿主模型、Android/iOS 状态发布和组合层 lifecycle 的确认逻辑，但不修改 Unity C# 或 Unity JSON。本次仅记录设计及待建测试，不能将新增字段、跨平台生命周期实现或真实画面验收标成完成。

#### pause / 后台与同宿主恢复（目标状态转移，待实施）

分别保存历史入口结果 `entryCompletion`（pending/completed/failed/cancelled）与当前宿主可用性（presented/bridgeReady/suspended/recovering）。completed 只表示本次 Flutter/Bridge 进入合同曾完成；pause 会撤销当前 hostPresented/canRelay，但不把历史 completed 改成 pending，也不表示 Unity 业务状态消失。`StoryControlLease.phase=active` 是本 visit 曾达到相应进入节点的租约标记，不是当前前台/可输出状态，不能借 pause 将它重置后重新 acquire。

| 当时状态与事件 | 状态转移及计时 | visit / lease 与后续处理 |
|---|---|---|
| Gate 尚未放行时切后台 | Gate 按既有请求/对话框规则完成，但页面暂停时不接受结果启动 Unity；保留一次待处理结果，返回前台先复核原账号和页面，再接受放行并启动 120 s 自动进入预算 | 不提前创建 visit/宿主；页面已退出、切号或 Gate 拒绝则清除结果。非重放事件不扩展为多份队列。 |
| 入口 pending，已开始 120 s，收到 pause | 记录 suspended，hostPresented=false、canRelay=false；原 entryDeadline 继续流逝，不冻结或重新起算。只暂停需要前台/relay 的新副作用，数据读取可按原任务返回，不因此放行发送 | 暂保留原 visit/lease，不因一次 pause 立即重复 acquire/release；关闭输出并取消进入开启意向，按原准备/清理合同管理设备。 |
| pending 在后台达到 entryDeadline | 一次性归约为 failed（记录超时所处阶段），取消尚未提交的场景与数据任务，结束原 visit，释放原 lease，并按原身份终结宿主 | 不等待回到前台再给新的预算。Dart/进程被挂起而不能执行时，在恢复后的首个可执行点先按原 deadline 结算，再处理呈现/ready/数据结果；不能承诺 OS 挂起期间恰好第 120 s 执行原生隐藏。 |
| pending 在原期限内恢复同宿主 | suspended→recovering；复核账号、页面、entry/token/runtime 与最新 lifecycle revision 后继续原 attempt。全部后续步骤仍受原 entryDeadline，恢复本身没有额外 120 s | 已有 visit/lease/握手沿用；从未发起的初始化/显示或未提交 bootstrap 可继续一次，已发起/已 relay/未知的步骤按下述动作规则处理，不整体重启进入。 |
| completed 后短暂 pause | completed 保留，当前可用状态变 suspended；原 entryDeadline 已完成，不再在后台按其旧时刻报入口失败。pause 本身不发送 exitScene、不 pop 页面、不创建 terminal intent | 保留原 visit、lease、当前剧情、原 dispatch/scene 去重水位与历史成功；实际 logout/requestExit/route dispose 或宿主明确失效仍按退出合同结束，不能因正在后台而忽略。 |
| completed 后同宿主恢复 | suspended→recovering→当前 presented/bridgeReady；只恢复通信与状态同步。一次恢复周期从首次有效前台恢复证据起采用原 2.3 的 30 s recovery startup 预算，反复 pause/resume 或 ready 通知不续期 | 不改历史 completed，不重新 Gate/acquire/beginVisit/enterScene。恢复失败记当前通信不可用并保持输出关闭，不反写“从未进入成功”；不自动开始无限恢复周期，需后续明确恢复请求。 |
| 任意阶段发生切号、退出或原宿主/runtime 确认丢失 | 生命周期事件先做身份校验；已终止的原 visit 不因 resume/迟到 ready 复活。新的 runtime 不能仅凭同一 Activity 类名或旧 token 视为原宿主延续 | 对本节的同宿主恢复路径结束原 visit/lease；用户显式重新进入才走新的 Gate/attempt/宿主身份，不悄悄在 resume 中启动另一个 Unity visit。普通 pause/stop 不据此推断 runtime 已丢失。 |

**恢复时允许与禁止的动作：**

- 同一宿主已有启动请求时不再调用 showUnityVisit；普通 resume 交给原生系统生命周期，不能把每次 onResume 当成用户新进入。已有握手与有效 token 不重签发，已完成初始化/暂停共鸣不重跑；若首次入口的某一步从未发起，可在原预算内执行，但必须区分“从未发起”和“发起后结果未知”。
- hostPresented false→true 只恢复当前呈现投影；`markUnityShown/confirmShown` 的首次进入节点按本 visit 幂等登记一次，不再次建立进入开启意向或重置场景代次。runtime ready 仅在同 runtime 证据有效时复用，不能把历史 bridgeReady 直接设回 true。
- 后台期间 Bridge 保持 enabled=false，关闭原播放/兼容恢复范围、取消未消费进入意向和首次补入资格；原生在生命周期撤销时同步关闭入站播放门槛，不能只等 Dart 后台回调。暂停不是物理断连，connected 仍由当前 readyOutputs 计算；Device grant 是否仍有效继续按现有授权事实处理，不因保留 Story lease 就宣称授权有效。正常 idle/释放及未知清理仍沿用 2.3 的停止与台账规则，执行不能等待 Unity 通知。
- 恢复使用同宿主新的关闭同步代次/gateGeneration 及递增状态 revision，同步当前 connected、enabled=false；取得当前 presented/bridgeReady 和完整关闭 relay 证据后才恢复接收开启请求的资格。旧挂起状态请求仍占原固定槽，不重置计数；pause 前的 true/非零和旧关闭回执不恢复播放。即使首次入口随后才完成，其因 pause 取消的进入开启意向也不重建，需既有协议中后续有效 true 或明确的新进入才重新播放，不伪造 Unity 命令。
- 不自动重放 enterScene 或已完成 bootstrap。首次 pending 的 bootstrap 若尚无平台提交，可在原任务/数据绑定有效、原生场景登记及恢复通信条件满足后继续；已经部分发送或结果未知则按现有 dispatchUnknown/半套规则失败收尾，不以 resume 为理由补发。普通进度只处理尚未开始发送的有效合并需求或后续新接收的请求，不因前台恢复自动发送一整套已发送数据。

后台计时按统一单调时钟经过的时间，不按 Timer 回调次数或 Dart 实际运行时长；系统深睡/挂起下时钟是否覆盖目标间隔需 Android/iOS 当前包验证，不能靠暂停 fake Timer 宣称已验证。所有恢复回调先结算已到的有效期限；入口完成前的 ACK/relay/数据 deadline 不因 pause 停止，超时仍执行原合同。已完成入口的通信恢复可以有新的 recovery 周期，但不能重开原入口预算或抹除先前的故障、在途操作与防重放水位。

原生关闭入站门槛只能阻止后续播放请求，不证明已有 BLE 输出已经物理停止；Dart 获得执行机会处理 pause 时立即按既有 Device 接口登记停止/清理，若 OS 已挂起则只能在首个可执行点完成该处理。不得把保留 lease、关闭本地 enabled 或原生 ingress latch 的断言当成后台硬件停止证据；实际停止结果及挂起窗口须按原有 Device 安全合同和真机结果判断，不在本节虚构新的原生 BLE 停止能力。

原生状态须能区分“生命周期暂停”与“宿主已结束/被替换/runtime 失效”；单一 canRelay=false 无法决定保留还是终结 visit。此分类与 hostPresented/revision 一起纳入前述内部状态合同。当前通信实现将部分 canRelay 下降统一归为 relayUnknown，不能当作已经实现本节的有原因生命周期转移；已在途阶段的真实失败/期限仍记录，但普通 pause 不单独触发一次无条件 terminal。此处不要求改变 Unity 业务、Device 或其他来源的后台策略。

#### 入口时序与成功判定

1. 页面创建入口句柄，捕获活动账号；执行现有强制远端实名认证和设备历史检查。现有路由外预检查可继续作为用户提示，但 Story 直达路由仍必须完成自己的检查；不通过移除第二次检查或缓存认证结果来规避重建。
2. Gate 返回后先校验页面仍在、未取消、原账号/generation 仍活动，并按后台规则在有效前台阶段接受放行结果。同账号存储更新允许继续；即使 A→B→A 的 userId 相同，generation 不同也必须结束原入口。对话框、设备历史与本地兜底返回均遵守此规则，不拼接 A 的认证结果与 B 的设备历史。
3. 接受当前 Gate 放行结果时，以统一单调时钟记录 `entryStartedAt` 与 `entryDeadline = entryStartedAt + 120 s`，然后等待当前数据绑定可用并核验账号。Gate 的刷新完成后才首次解析 service；无存储时保留 Flutter 等待态。Gate 不通过、绑定准备失败或页面已退出时，不取得 visit、不创建宿主预留。
4. 在原 entryDeadline 内、取得 lease 和开始原生进入之前，核验 scene-registration 槽可用，并按下文“terminal 永久挂起时的准入”同步取得退出通道预留；旧登记/terminal 未收敛分别返回 sceneRegistrationBusy/hostExitChannelBusy，不排队启动新宿主。菜单入口也不能绕过登记通道检查后把用户再次送进无法切篇的 Unity。准入后取得现有 lease，登记 Bridge visit 和宿主 entryOperationId；将同一绝对期限交给宿主/通信生命周期，不能从登记时刻再加 120 s。每个入口至多登记一次；存储重建不重复 acquire、beginVisit、握手或建立播放意向，也不刷新期限及原有请求槽。
5. 引擎初始化调用与暂停共鸣由稳定入口编排持有，完成后重新核验 attempt/visit；通过 host lifecycle 发起显示请求。数据重建不使这两个已完成步骤重跑。正常回执仅记录 launchAccepted；匹配当前身份的 hostPresented 生命周期事实才允许标记 markUnityShown/confirmShown。随后仍需等待同宿主 bridgeReady 及原初始化关闭同步证据，不能用握手、原始 unityReady 或数据服务返回替代。
6. 菜单进度请求通过当前数据绑定处理；直达剧情在同宿主 hostPresented 与 bridgeReady 成立后，按 2.3 的场景任务规则完成进度读取与 bootstrap，保持既有 Unity payload 和消息顺序。入口分别记录 launchAccepted、hostPresented、bridgeReady、bootstrapDispatchAttempted、bootstrapRelayed/dispatchUnknown，以及 cancelled/failed，避免一个含糊的 shown 布尔值覆盖所有阶段。菜单的 Flutter 入口完成须生命周期前台、桥就绪及所需初始化关闭同步成立；直达还须取得本次 bootstrap 所有必要消息的原宿主 relay 证据。通用 sendToUnity 的 Future 正常返回只能记录调用结束，不能设置 bootstrapRelayed 或报告直达入口完成。即使取得 relay 证据，也只证明原生调用了 Unity 入口，不证明 Unity 已消费 bootstrap、业务/热更完成或实际场景已渲染。
7. 页面按当前阶段显示检查/启动/等待桥接/失败状态；hostPresented 到达即可更新宿主覆盖 Flutter 的投影，不必等全部入口完成。若账号、页面或 visit 已失效，稳定协调器按原 token 收尾，迟到 accepted/presented/ready 不得设置 _unityVisible=true。被取消的入口不弹失败 Toast，不覆盖新入口状态。

#### 重绑定、期限与副作用的边界

| 重建/失效时机 | 处理 |
|---|---|
| 同账号 Gate 内重建 | 等 Gate 的刷新完成后取最新绑定，继续当前 attempt；不提前保留旧 service。 |
| Gate 后、取得 lease 前数据不可用 | 等待当前绑定；准备失败返回可重试错误，不初始化/显示 Unity。 |
| 初始化/握手/显示期间重建 | 稳定层继续跟踪原宿主操作；只作废旧数据任务。新数据绑定不得重发显示；原显示成功与否只由原 host 操作判定。 |
| bootstrap 读取中观察到绑定重建，尚未发送本次数据 | 旧结果丢弃；同账号、同 attempt/visit/场景仍有效时，允许用新绑定重建一次只读 payload，不重放已提交写入或网络副作用。尚未公开的切换窗口不在此即时失效保证内。 |
| 本次数据已提交平台后重建，或发送结果未知 | 不自动重跑整个 enterScene，不声称撤回旧消息或严格一次；记录该场景失败/结果未知。直达入口未完成时结束该次进入、收尾并允许用户显式重试；普通进度对只要有一条可能已提交，就停止旧任务，不因绑定重建自动重发完整对，详见下节。 |
| Unity 已显示且入口完成后重建 | 保留 visit、当前剧情上下文、显示事实及协议去重状态，替换数据绑定；不得自动重启 Unity、重置播放或释放原 lease。新数据可用后只处理仍有效的合并同步需求。 |
| 登出、账号 generation 变化、路由取消 | 同步取消原 attempt 和场景任务；随后按原 token 清理。旧 Gate/数据/显示回调只结束原工作，不能转入新账号或关闭新 visit。 |

**统一入口计时：只有一个 120 s 绝对期限，删除独立的 10 s 数据期限。**从当前 Gate 放行被接受、开始自动进入的首次同步处理起计时，覆盖数据绑定等待/重绑定、lease 登记、引擎冷启动、暂停共鸣、握手、显示及直达剧情 bootstrap。Gate 中远端认证/设备历史采用既有请求超时，用户填写实名和确认对话框不占自动进入预算；不能在 Gate 通过前提前申请宿主来消费该预算。

120 s 是为首次冷启动及可能发生在 unityReady 之前的热更等待预留的保守配置初值，替换原 30 s 硬上限，不代表已证明当前 Unity 包会在 120 s 内完成热更。需以首次安装/清缓存、有更新、弱网和低性能机验证 ready 的真实时机及耗时；热更业务完成仍保持未确认的协议边界。放宽期限不降低播放门槛、不允许发送旧任务，也不改变用户主动返回的立即本地取消与有界原生收尾。

Story 与 Bridge/host/communication 使用同一单调时钟及同一个 entryDeadline；如果现有 begin 接口只能从自身调用时刻建立 120 s，实施时须在组合层补充传入原绝对期限的接线，不能仅在 Story 另设 Timer 却允许 Bridge 重新开窗。只有统一时钟实例的绝对时间可直接传递，不能混用 DateTime 或原生时钟。宿主此时只剩 `entryDeadline - now`，数据先用 8 s 就只剩 112 s；冷启动时没有数据 10 s 的独立提前失败。每个异步完成、准备调用显示/发送以及 Timer 回调都先比较当前时间，`now >= entryDeadline` 先结算超时，迟到回调不能因 Timer 尚未执行而成功。

同次入口内数据重建、自动重绑定、初始化完成、握手返回、unityReady、宿主恢复和当前入口的重复通知均不重置 entryStartedAt/entryDeadline。每个尚未发送的数据任务仍最多自动重绑定一次，上限与期限共同生效；明确的存储错误、数据读取失败或重复失效可提前失败，不把所有错误都等满 120 s。只有用户发起新的显式重试、完成新的 Gate 后才产生新 attempt 与预算；自动切换 service 不属于新重试。

菜单入口须在原期限内达到 hostPresented、bridgeReady 并取得所需初始化关闭同步证据，直达入口还须取得 bootstrapRelayed；业务/热更完成不在本预算的可证明目标内。2.3 的 startupDeadline 沿用 entryDeadline，hostPresented 只能标记生命周期阶段，不能提前取消桥启动观察。直达 bootstrap 尚未取得 relay 证据时，其入口观察也保留到原期限，不因宿主提前 ready 续期或丢失观察；只收到通用 void 返回不能取消该观察。到期只将尚未完成的阶段结算一次：数据等待/读取挂起返回数据准备超时；启动请求已接受却未达到 presented/bridgeReady 时沿用 startupUnknown 并附记缺失阶段；初始化关闭同步缺少证据按原通信阶段归约，bootstrap 缺少证据记 dispatchUnknown。不能把纯数据超时伪装成设备断连，也不能把未观察的 Unity 热更描述成失败原因；多个未完成阶段可分别记录事实，入口结果和清理只执行一次。

#### Story 数据发送证据与进度对的非原子性

| 证据 | 能证明的结果 |
|---|---|
| Dart sender 被调用 / void Future 返回 | 只证明调用发起/结束。当前包装捕获平台异常，Android 无 active visit 丢弃时也可正常返回；不能据此证明入队。 |
| 原生明确返回 queued | 只证明宿主接受入队，队列之后仍可能因退出、替换或错误被清空。现有通用 sendToUnity 没有这样的类型化回执，不能虚构此证据。 |
| 原宿主逐消息 relayed 证据 | 证明匹配身份的原生 relay 调用正常返回，不表示 Unity 处理成功；部分 relay 与全部 relay 必须分别记录。 |
| Unity 明确确认应用了这次 bootstrap/进度版本 | 现有协议不具备此 ACK；不修改 Unity 时保持未知，不能用 unityReady、storyEntered 或本地去重记录代替。 |

要以 bootstrapRelayed 作为直达入口的 Bridge 完成条件，须新增专用于 Story 数据的内部宿主发送合同（待实施）：携带原 nativeIncarnation/entryOperationId/hostVisitToken、可比较的 sceneEntryGeneration、带单调 dispatchSequence 的 dispatchOperationId 及按既有协议顺序排列的不可变消息。原生核验原宿主当前可 relay、消息代次等于已登记最新场景代次后，按串行顺序尝试这些消息，返回/发布逐项 relayed、未尝试、明确拒绝或结果未知；不把它们放入无结果的通用队列后就报告完成。记录已尝试的操作身份，重复登记原操作不能自动重发；relay 可能执行后抛错时记未知，不能假定未产生效果。身份保留及回收按下节，不能只保留随机 ID 集合。无需 Unity 新增字段或 ACK，也不借用设备状态发送泵的 revision/槽位。该合同与生命周期、终结合同一样需要 Flutter/Android/iOS 适配；当前仅有通用 sender 时，这项严格完成条件尚不可实现。

#### 原生最新场景代次与 relay 前拒旧（待实施）

宿主 token 只证明仍属同一宿主；dispatchOperationId 只用于同一操作的重复识别，两者都不表达场景新旧。原生须在每个有效宿主身份下独立保存 `latestSceneGeneration`，由稳定 Story 协调层分配的单调递增 sceneEntryGeneration 驱动。它与宿主状态 revision、设备状态 availabilityRevision、数据绑定 revision 各自独立，不能比较随机 operation ID、storyId 或完成时间来决定最新场景。

1. Dart 同步接受场景 C 时，先推进本地 sceneEntryGeneration 并使 B 失效，在读取 C 的进度/checkpoints 之前发起带原 entry/token 的 `advanceStorySceneGeneration` 内部登记。token 尚未取得时只合并保存最新待登记代次，绑定有效 token 后首先登记；不等待 C 的 payload 构造完成才通知原生。登记只推进失效门槛，不发送 enterScene、不重建 visit，也不代表 C 已进入成功。
2. 原生登记、Story 数据分发、实际 relay 前检查和宿主终结使用同一串行归约边界。合法的新代次只向前推进，较旧登记返回 stale 且不降低门槛；相等登记幂等。原生仅在更新完成后回传匹配 entry/token/sceneGeneration 的登记确认。Dart 等到本次确认且复核当前场景仍为 C 后，才允许发 C 的场景数据；确认迟到时若本地已接受 D，不得用它放行 C。
3. 每份场景数据只在 sceneEntryGeneration **等于**当前已登记代次时可 relay；小于则 stale，大于则 generationNotRegistered，不得由 payload 自行升代或隐式等候后补发。dispatchOperationId 去重只在场景闸门通过后处理，相同 ID 不能跨身份/代次复用。C 登记确认缺失或失败时保留原门槛并结束/失败本次任务，不自动降回 B；首次入口未完成时受原 entryDeadline 限制，入口完成后的新切篇采用下节的 sceneDeadline/sceneRegistrationDeadline，不重开原宿主 startup 期限。
4. 在批次每条消息实际调用 relay 前再次校验宿主未终结和代次仍匹配，检查到调用之间不 await、不另排无校验闭包。已有待执行任务只保留原身份，登记 C 时可标记 B 的未 relay 部分过期，但不能只在入队时过滤。未来若 relay 泵分多次调度，每次调度都必须复核；禁止旧 B 经通用 sendToUnity 路径绕过闸门。
5. B 的平台调用先发出但晚到，若原生已登记/relay C，则 B 返回 stale、不得 relay enterScene(B) 或其场景附带进度；同 storyId 的 B/C 也按代次判断。若 B 第一条已 relay、后续才登记 C，B 已 relay 部分保留事实，尚未 relay 部分被拒绝，不报告旧整批成功。即使 C 后续构造失败或 relay 失败，也不恢复 B 的资格。
6. 同账号 storage/service 重建不清零稳定层计数器或原生门槛；重新绑定仍携原任务身份，不能把 B 的结果改标 C。新 visit/token 使用独立门槛，旧宿主登记不能修改新宿主；退出后该身份不可由迟到登记复活。全目录/菜单独立进度使用明确的 account/visit 数据作用域，不得借其名义夹带 enterScene；当前场景的附带进度必须携该场景代次，不能降为目录作用域来绕过拒旧。

登记确认只证明原生已建立拒旧门槛，不是 Unity ACK。普通 Flutter 测试验证本地失效、登记先于新场景发送与乱序回执处理，Android/iOS 原生测试验证串行边界与 relay 拒旧；必须同时覆盖“C relay 后 B 晚到”和“Dart 已接受 C、原生尚未知 C”的不同顺序，不能把前者的成功测试扩张成后者的零旧 relay 保证。

#### 入口完成后的切篇与场景登记期限（待实施）

原 entryDeadline 只约束首次自动进入；entryCompletion=completed 后，它即使已过期也不约束未来的下一篇。明确接受的新场景任务需要自己的有界预算，不能用“原入口/通信期限”指代一个已经不存在的观察。新场景预算不是新的 visit 或宿主启动预算，不触发 Gate、acquire、begin/show，也不刷新任何现存通信阶段的 deadline。

| 当前事实 | 场景任务总期限 | 场景代次登记确认期限 |
|---|---|---|
| 首次入口尚未完成 | 继承原 entryDeadline，含 token 等待、场景登记、数据和 bootstrap；不再额外加 120 s | 继承该剩余期限及当前仍有效的通信阶段期限，先到者生效。首次冷启动期间不增加独立 2 s 登记限制，避免切割原 120 s 冷启动预算。 |
| 入口已完成，当前宿主健康且无通信观察阶段 | 接受新场景 C 的同步归约时记录 sceneAcceptedAt，sceneDeadline=sceneAcceptedAt+30 s，覆盖登记、进度/checkpoints 和本次 bootstrap relay | 实际调用 advanceStorySceneGeneration 前记录 registrationStartedAt，sceneRegistrationDeadline=min(sceneDeadline, registrationStartedAt+2 s)。本节配置初值 sceneRegistrationAckTimeout=2 s；不能继续等待已过期的 entryDeadline，也不能无限等待。 |
| 入口已完成，已有仍有效的 startup/recovery/ACK/relay 观察 | 新场景 C 仍记录自己的 sceneDeadline，已有阶段保持原 deadline；按 2.3 先结算已到期阶段，再接受新意向 | 除上述 2 s/sceneDeadline 上限外，同时受登记时捕获的有效通信阶段 deadline 约束，取最早者固定本次登记观察；即使原阶段随后正常完成，也不延长已固定的登记期限，已超时的阶段不能被迟到成功消除。 |

原生场景登记只更新门槛并回执，不等 Unity ready、数据构造或业务/热更完成；因此入口完成后的 2 s 是一次内部控制请求的确认观察。确认必须匹配原 incarnation/entry/token/sceneGeneration 与当前任务。每次 await/回调先比较当前时刻，恰好等于 deadline 也算到期；重复登记通知、数据绑定重建、pause/resume 或 Timer 投递延迟都不续期。sceneDeadline 覆盖已完成入口之后的这一次新业务请求，重复接收同一任务不另建预算；真正被接受的 D 可拥有自己的场景任务预算，但不刷新已有平台请求的观察、原通信期限或在途槽。后台期间这些已开始的场景期限也继续流逝。

登记调用额外使用稳定适配层的一个固定 scene-registration 在途槽，与数据 dispatch/terminal 槽分别计数但同样跨 service/visit 有界。若旧登记 Future 尚未结束，新场景先在本地升代使旧任务失效，但返回 sceneRegistrationBusy，不另发并行登记、不为其积累等待队列；明确失败的场景不因旧槽稍后释放而自动启动。超时只结束本地观察，槽仍保留到原请求真正结束，不能换 ID/重建 Provider 绕过。尚无 token 时，首次入口仅保留最新待登记代次并受原 entryDeadline 约束，不虚构登记调用的起算时刻。

入口已完成后的登记到期记 sceneRegistrationUnknown，槽忙记 sceneRegistrationBusy；终止 C 的未提交数据与本次进入/播放意向，保持输出关闭。**不再保留活动 visit 等待用户在 Unity 内重试**，按下节触发一次返回 Flutter 的故障收尾，释放原 Story lease，并通过既有终结合同结束原宿主。历史 completed 只作为曾进入成功的记录保留，不表示当前 visit 仍活动。分别记录“最后已知进入的剧情”和“失败/未知的请求目标”，不能将 C 标为已显示或声称回滚 Unity。缺少登记证据本身不改变原宿主的物理可见事实，也不冒充 startupUnknown；若同时有通信阶段真实超时则保留对应故障。旧 C 确认迟到只能收尾其原槽/结果，不重新打开已结束 visit 或发送 C。首次入口中的同类超时同样按原入口失败收尾，但失败页展示须等待 Flutter 实际可呈现。

#### 切篇登记失败的可见反馈与恢复入口（待实施）

返回值、Flutter Toast 或被 Unity 覆盖的页面错误状态，都不能作为“用户已经看到失败”的证据。不修改 Unity C#/JSON，且 Unity 既有页面没有该错误回包合同，因此本方案采用 **退出当前剧情容器、回到 Flutter 失败页** 的降级；撤回“保留当前 Unity 宿主并仅返回 sceneRegistrationBusy/Unknown”的默认行为。该体验变化是待实施方案，不伪装为 Unity 内已有的提示/重试能力。

1. 稳定协调器首次记录该场景的可见故障后，先关闭本地任务/播放，释放原 lease 并登记 Device 清理，同时创建绑定原 attempt/visit/entry 的单份 faultReturn 记录。使用为当前 visit 预留的 terminal 额度按原身份结束宿主；该槽独立于 scene-registration 槽，不能把 finish 排在挂起登记 Future 的后面。宿主仍有效且可 relay 时可尝试既有 exitScene，再按终结合同返回 Flutter；不等待登记结果，也不等 Unity 消费 exitScene 才返回。不额外发送 Unity 错误消息。
2. 返回原因固定为 sceneChangeFailed，区分用户正常 requestExit。Flutter Story 路由为故障返回保留原失败页，不按普通 Unity 退出事件立即 pop 掉它；如果该路由已被用户移除，只完成旧收尾，将一份错误保留在同账号的 Story 入口状态供后续访问读取，不强行重建路由或宣称错误已可见。切号/会话终止由认证导航接管，不能把旧账号错误覆盖到新入口。重复 requestExit、dispose 与终结回执归并到原 faultReturn，只收尾一次，不二次 pop。
3. faultReturning 阶段仅记录“正在返回/结果未知”。收到匹配原身份的原生返回完成/窗口所有权交接证据且 Flutter/app 可呈现后，才进入 errorVisible，显示持久文案“切换剧情未完成，请重新进入剧情”，并提供“返回”和有条件的“重试”。不以本地 lease 已释放、路由已 pop、canRelay=false 或 terminal Future 已结束把错误标成已展示；后台返回结果等前台可见后呈现，身份过期时丢弃，不积累 Toast。
4. scene-registration 原请求尚未结束时，失败页显示“剧情服务暂未恢复，请稍后重试”，禁用“重试”，始终允许返回 Flutter 的其他页面；新的菜单/直达入口也执行相同准入检查。按钮只有在已知登记槽/terminal 槽空闲且原宿主已终结时才可用；这只是 UI 资格，点击后仍重新核验实际状态并执行原生原子准入，不保证点击时状态一定未变。UI 按真实状态变化更新，不轮询重发登记，不靠等待超时、Provider 重建或新 operation ID 解锁。
5. 旧登记请求真正结束后只更新恢复可用性，不自动切到 C、不自动重开 Unity；用户明确点击“重试”才重新 Gate，建立新 attempt/visit 并按原失败目标进入。若结果为仍 occupied/unknown，则继续留在 Flutter 错误页，不把用户送回尚无安全进入条件的 Unity。已有半套数据/不确定命令继续按防重放合同处理，不继承到新的任务。永久未结束且无法证明旧桥接已被隔离时，只能保持不可重试；进程完整重启/已确认安全的新桥接周期是外部恢复边界，不自动杀进程或清掉记录假装恢复。

**用户显式重试的业务边界：**显式重试是一次新的业务操作，使用新的 attempt/visit/dispatch 身份，不保证 Unity 侧严格一次执行。原 enterScene 即使在 Flutter 中结果未知，也可能已经被 Unity 处理；对同一目标的新进入仍可能再次触发其业务行为，原操作去重不能覆盖新操作。如果 enterScene 可能触发奖励、扣费、一次性解锁或其他不可重复的副作用，需要对当前实际 Unity 包验证重复进入的业务结果，或由产品明确接受并登记该风险；记录包版本、目标场景、验证结论或风险接受依据。用户点击“重试”本身不等于产品已接受重复副作用风险，本轮也不将上述消费语义视为已验证。

**可见性保证的边界：**若仅旧登记回执丢失而原生串行线程仍可执行，独立 terminal 路径可返回 Flutter，普通测试与真机回归需验证这条闭环；若同一原生/UI 线程本身永久卡死，finish、窗口切换或新原生遮罩也可能无法执行，本方案无法保证在 Unity 上方展示 Flutter 错误，亦不声称用户已知失败。terminal 的 2 s 观察到期只记 faultReturnUnknown，保留原返回责任，不释放在途槽、不循环发 finish，不继续自动进入。应用恢复执行或系统正常返回 Flutter 后再显示那一份有效错误；系统返回行为不能代替终结证据或解锁新准入。该限制仍需如实记录，不以“不改 Unity 协议”为由承诺不存在的错误反馈路径。

批次只是 Bridge 的关联和顺序单位，不是 Unity 的原子事务。即使原生在一个串行任务里依次 relay 两条消息，Unity 仍可能只处理第一条后中断。新数据绑定不能把旧任务的已发送第一条与新快照的第二条拼成“同一对”；也不能撤回第一条。所有可能在途的操作继续按原身份跟踪，超时或本地取消不清零已尝试记录，不对新绑定重贴任务身份。

默认恢复规则收紧如下，不再默认重发完整进度对：

| 原进度对的发送事实 | 数据绑定变化后的处理 |
|---|---|
| 只读构造完成，尚无任何平台提交 | 原任务失效后，允许在原期限/一次重绑定额度内以新绑定构造新的完整快照。 |
| 第一条可能已提交，第二条尚未提交，或任何一条结果未知 | 失效旧任务并停止未提交部分，标记 progressSyncUnconfirmed；消费掉该次自动同步需求，不自动用新绑定重发第一条或补第二条。原生已接收部分仍不可撤回，不能承诺 Unity 没看到半套数据。 |
| 两条均有匹配原操作的 relay 证据 | 记录该任务 Bridge 发送完成；仅因数据绑定变化不重发。同一 Bridge 任务的重复分发/重建通知合并，不能将“去重”描述为 Unity 只消费一次。原始 Unity 请求没有请求 ID，不能证明两条相同入站消息究竟是重复还是新请求。 |
| 后续新接收的 requestUserProgress 或用户明确重同步 | 按既有接收语义作为新需求，从当前绑定构造完整快照，沿用原协议；第一条仍可能与之前相同，不能因此宣称严格无重复或第一次一定失败，也不证明该请求在 Unity 端是新产生的。未知旧任务不自动变为该新需求。 |

独立的新同步本来就可能重复状态，但本方案不据此推断 Unity handler 幂等。若希望进一步启用“半套后自动完整重发”，必须先对当前实际 Unity 包验证 userProgress/restoreUnlockProgress 为可重复应用的状态赋值，重复及不同版本交错不会重复解锁奖励、倒退进度或触发其他一次性行为，并明确接受中间半套/重复状态。当前仓库没有可供本方案证明这些消费语义的 Unity 源码，本轮不将其标记已成立或产品已接受。无法证明时保持上述保守恢复规则；不修改 Unity 的条件下不能同时承诺原子对、严格一次消费与失败后自动必达。enterScene 属于有进入副作用的命令，不能随进度快照恢复一起自动重放。

用户显式发起的新 enterScene 另按前述“用户显式重试的业务边界”处理：允许新业务操作不等于承诺 Unity 严格一次执行，其不可重复副作用仍需当前包验证或产品风险接受，不能用 Bridge 对旧 dispatchOperationId 的去重测试替代。

通信 ACK/relay 的原 2 s 是实际提交后开始的阶段观察，不是额外可延长入口的预算；入口未完成时与剩余 entryDeadline 先到者生效。已完成入口后的独立进度重同步另设从该次需求开始的 30 s 绝对期限，合并需求、替换绑定均不续期，其失败不重启已完成的 Unity 进入。退出终结的 2 s 观察从首次终结调用单独起算，即使入口预算已经耗尽也必须执行必要本地清理；它不延长原进入资格。设备准备原有的 10 s 属于 2.3 的逐设备合同，不是数据等待期限，不因本节改动。

超时终止的是本地等待和后续发送资格；底层 Future 迟到仍只收尾原任务。保留 2.3 的场景发送前校验、状态请求槽和原生身份闸门，不将数据重试纳入设备状态发送泵。已提交的消息/写入不承诺回滚；重试的只读 payload 构造不得隐含重复上传。

#### 进度消息、会话交接与退出

**检查点更新后的进度回传：账号和 visit 作用域。**Unity 的 `checkpointReached` / `checkpointProgress` 按既有业务保存、上传检查点后，Flutter 如需回传 `userProgress` 和 `restoreUnlockProgress`，将其作为独立进度同步需求，而不是 Flutter 发起的场景 bootstrap 附带数据。该需求绑定接收时捕获的账号 lease/generation、Story visit 和目标剧情信息，使用本节的账号/visit 目录作用域、原宿主身份及逐项 dispatch 合同；不附会或借用 Flutter 场景代次，也不发送 `enterScene`。

在处理消息的首次异步等待之前捕获原账号、visit 和由消息/当时剧情会话解析出的目标；后续保存、上传、读取和发送的延续均核验原账号与 visit，不能把旧结果重新标记为新账号或新 visit 的需求，也不能从后来的当前剧情会话补取不同目标。退出、切号或原 visit 失效后，不再发起尚未提交的回传；已提交的消息仍按原身份收尾，无法撤回。存储不可用时遵守本节既有的写入类消息拒绝规则，不为新账号积压或补发。

同一 visit 内切篇本身不使该独立需求失效：旧剧情检查点回传可以在新剧情接受或进入之后送达，payload 仍标明原剧情。这是选择账号/visit 作用域接受的行为，不表示旧消息属于新场景，也不保证 Unity 对不同剧情进度消息的处理顺序或幂等性。Unity 原始通知不携发送时 visit/场景身份，原生接收时能核验的身份及既有迟到消息限制不因此扩大。此规则不改变 Flutter `enterScene` 及其附带进度必须携原场景代次、切篇后拒绝旧场景数据的要求。

检查点回传仍是非原子的两条进度消息：只读构造尚未平台提交时，同一需求在原期限内最多重绑定一次；任一条已提交、可能已提交或结果未知后，不因绑定变化或切篇自动重发整对或补发半对。后续新收到的检查点通知是新的业务需求，不从旧任务的未知结果推断 Unity 是否已处理。原生 relay 只证明对应调用返回，不证明 Unity 消费或应用成功；入口未完成时使用原 entryDeadline，已完成入口后的该次独立需求使用原有 30 s 预算，不因切篇、重绑定或重复观察续期。

检查点回传需求与菜单需求分别限额，检查点最多保留 32 个尚未结束的需求；新检查点不会取消另一个仍有效的检查点需求。额度耗尽时记录本次回传未确认，不创建无界等待或自动重发；原账号和 visit 仍有效时，检查点本身的保存和上传继续按既有业务处理。任务完成、到期或 visit 结束时释放其需求额度；已提交的平台调用仍由共享发送槽跟踪到实际结束，不能因需求额度释放而允许并发提交。

当前剧情目标、Unity surface visit 计数、configReady 去重和未完成同步需求迁至稳定 Story 协调层，数据服务仅保存绑定内的读写工作。入站监听在 app-root 创建一次，数据绑定变化不取消再订阅非重放 stream；监听和数据绑定的生命周期分别测试。

观察到存储不可用时，尚未发送的 configReady 合并一条全目录恢复需求，requestUserProgress 只保留最新目标；各自附带原账号 generation、visit 和场景上下文，切号/退出时清除，不能把旧账号需求贴到新账号。观察到旧绑定失效后，其尚未提交的部分停止发送；新绑定只继续仍有效且从未开始平台提交的需求。已经部分发送/结果未知的任务按上节标记未确认并停止自动重发，不将旧半套续发或完整重发伪装成原子恢复。涉及账号的剧情状态更新、进度写入消息在无有效绑定时明确拒绝并记录，不扩展为无界队列或跨账号自动重试。匿名启动时现有 readiness 缓存与账号内进度请求分别管理，不扩大无标识 Unity 消息的可归属保证。

退出须分别处理本地入口/播放失效、Device 释放与原生宿主终结。先同步关闭原 attempt、数据发送资格及 Bridge 播放，按 2.3 立即登记 Device 释放责任；这一步不等 Unity 协议消息或宿主调用完成。平台 cleanup 不依赖数据 service，也不在页面 dispose 中重读 Provider。原生 `requestExit` 延续既有不回发 `exitScene` 的规则。无数据存储仍能退出；无 visit 标识的迟到 Unity 消息继续按 2.2/2.3 的协议限制记录。

#### exitScene 提交与宿主终结顺序

**现有顺序不能兑现 exitScene 提交。**Android 取消 active visit 时会进入 `requestReturnToFlutter`，使原 active visit 与待发队列失效；取消后再 `sendToUnity(exitScene)` 会因无 active visit 被丢弃。当前 lease 的 `onLeaseReleased` 已调用 `host.end`，所以即使只将文案中的“取消宿主”后移，先释放 lease 仍会提前触发取消。iOS 通用发送也采用异步队列，不能据 Dart 调用顺序推断原宿主收到消息。

单纯改成“先 await 通用 sendToUnity，再 release/cancel”仍不足够：原生可能仅入队即返回，之后取消会清空尚未 relay 的消息；无 active visit 被丢弃时 Android 也可正常返回，Flutter 包装还会捕获平台异常。通用 sendToUnity 不带预期宿主身份，旧调用迟到时还可能被绑定到当时的新宿主。不能用“Future 正常结束”“sender 被调用一次”或两个不同 MethodChannel 的发起顺序作为成功提交给原宿主的证据。

若维持现有原生接口，只能提供当前宿主仍可用时的 best-effort 退出通知，退出本地与 Device 清理不能被它阻塞；不能宣称 exitScene 一定入队/relay 给原宿主，也不能为补发而向新 visit 发送。此限制尚未被产品接受。要保留“Flutter 主动退出向原宿主提交一次退出通知”的严格目标，需要补齐以下终结合同（待实施），不能继续写成现有 Story 接线已具备的能力：

1. 在 Flutter/原生宿主 Bridge 增加按 `entryOperationId`、已取得时的 `hostVisitToken` 精确终结的内部操作，例如 `finishUnityVisit`。字段只用于宿主桥，不加入 Unity JSON；原生仍调用既有 `exitScene` handler。此操作同时负责退出通知决策和原宿主取消，不能拆成无关联的通用 send 和 cancel。
2. 本地退出在首次处理时捕获原身份和退出原因，并同步登记该身份的一份 terminal intent。Flutter 主动退出且原宿主 active、可 relay 时，原生在同一串行处理步骤内校验身份、尝试 relay 一次 exitScene，然后终结原 visit、清队列并返回 Flutter；不能把 exitScene 放进将被自身清空的普通队列，也不能在校验与 relay 之间插入异步调度。原生已退出、只有 pending 预留或从未显示时只取消对应身份，不创建新宿主来补发。
3. 原宿主未 ready/无 relay 引用、已被新宿主取代、relay 抛错时，返回明确的 skipped/failed/stale 结果并结束匹配宿主；不等待 Unity ready，不重试到新宿主，不阻塞 Device 清理。`relayed` 仅表示原生调用了原宿主 relay 且正常返回，不证明 Unity 消费或场景实际退出。无法 relay 的路径不承诺通知成功，终结结果必须与之区分。
4. Story lease 释放回调与主动退出统一走同一 terminal intent，不能继续一边无条件 `host.end → cancelUnityVisit`，另一边再独立发送 exitScene。首次退出原因固定是否通知：原生 requestExit、账号终止及未显示的启动失败不回发；Flutter 已显示页面主动返回或 sceneChangeFailed 故障回退可请求通知，通知不成功仍执行适用的宿主返回。Device 释放仍立即执行；宿主通知/终结由稳定生命周期对象持有，不等待旧数据 service 存活。具体接线需要同步检查 `UnityHostVisitLifecycle` 等组合层，不能只改 StoryScreen。
5. 重复路由 dispose、requestExit 和 lease release 合并为该身份的一次终结决策；原生按身份拒绝重复 relay。旧终结操作迟到、新 visit 建立或显示迟到均不隐藏/取消新宿主。通知失败也只结束原操作，不回滚新入口。入站/设备播放在本地已先关闭，不因宿主尚未返回保持可输出。
6. Flutter 对终结回执采用可注入的 2 s 观察期限，超时只标记结果未知并结束页面等待，不把旧请求当作已取消，也不另发无身份 exitScene。迟到请求/回执只能处理原 entry；相同身份的原生终结必须幂等。若原生串行线程本身阻塞，不能保证在 2 s 内实际隐藏，只保证 Flutter/Device 本地关闭不等待它。用户看到的页面返回也不能冒充原生已经完成终结。

该前置合同需要 Flutter 宿主适配层与 Android/iOS 原生桥的设计及测试，超出“仅改 Story”范围；本次只登记，不修改其代码。Storage 的严格失效前置项与此项独立，解决其中一项不能证明另一项已解决。

#### 操作身份、水位与有界回收（dispatch / terminal 共用原则，待实施）

“不能重复执行”与“始终能返回原结果”是两项不同保证。拒绝旧操作依赖不会倒退的水位/宿主成员关系；结果详情只使用固定容量缓存。缓存未命中不等于从未执行，不允许以缓存 TTL 到期、visit 结束或超时为理由重新 relay。

当前 Android/iOS `UnityVisitRegistry` 已保留单调 latestEntryGeneration 及 active/pending，clear 不清水位；它能拒绝退休 entry 再次 begin，但不等于已经实现本节的 dispatch/terminal 记录。新合同沿用该机制，并补充原生 Registry 存续身份 nativeIncarnation：首次只读握手取得，后续 begin/activate/cancel/advance/dispatch/finish 均带原 incarnation。仅当 Registry 真正重新创建时生成新 incarnation；旧实例的迟到请求/闭包一律 stale，不能拿旧 entry/token 在新实例重试。账号切换、service/Provider 重建、Unity 引擎卸载和普通 clear 都不构成同一 Registry 内水位清零的理由。

| 类别 | 身份作用域 | 防重放的最小常驻事实 | 可回收的结果详情 |
|---|---|---|---|
| 宿主进入 | nativeIncarnation + entryOperationId（包含单调 hostEntryGeneration），签发后再匹配 hostVisitToken | Registry 全生命周期的 hostEntry 高水位，以及至多一个 active 和一个 pending 的精确成员身份；检查现存成员后才按水位拒绝其余旧身份，不能把仍 active 的较小 entry 误判退休 | 原握手/结束结果可缓存；退休 entry 不在成员中且代次不大于高水位时始终拒绝重新 begin |
| scene dispatch（含独立目录数据的发送） | nativeIncarnation + entry/token + dispatchSequence；sceneEntryGeneration 或 catalog 作用域为该操作不可变属性 | 每个仍存续宿主一个 dispatchHighWatermark，覆盖其所有 scene/catalog 发送；场景最新代次另行保留，不用 dispatchSequence 判断场景新旧 | 原操作的 payload 摘要、逐项结果和完成状态，放入固定结果缓存；淘汰后低于/等于水位的请求返回 stale，previousOutcome=unknown |
| terminal intent | nativeIncarnation + entryOperationId，绑定其已签发 token（如有）；同一宿主只有一个 canonical terminal intent，不由每次调用另造 UUID | 存续宿主的 terminalStarted/closed 标志与第一次退出原因；宿主移除后由 hostEntry 水位和不在 active/pending 中的事实继续拒绝旧调用 | 可缓存首个终结结果；移除后无缓存也只返回 stale/previousOutcome=unknown，不能再次发 exitScene、隐藏窗口或新建宿主 |

dispatchSequence 由稳定 app/visit 协调层在实际发起新操作前分配，在同一宿主内严格递增，service/场景切换不重置；dispatchOperationId 必须包含/绑定此序号，随机 UUID 不能替代水位。重复请求必须携原序号与完全相同的不可变身份/payload；不能通过换序号把原任务伪装成重试。已知需要重新执行的独立新业务请求才分配新序号，并继续遵守场景代次、权限与进度对恢复合同。水位允许跳号：更大的有效操作先被原生处理后，较小的迟到操作即使从未执行也保守拒绝，不要求保存无限乱序集合或补执行序号空洞；接受这一丢弃语义，不承诺所有并发发送都必达。

原生对首次处理的 dispatch 先核验 incarnation、宿主成员关系及场景，再判断序号。序号不大于高水位时不产生副作用：仍有同一完整身份/摘要记录则返回已有结果或 inProgress；记录已淘汰则 stale/unknown，同序号不同内容能查明时返回 identityConflict，不能覆盖原记录。更大且有效的新操作在任何外部 relay 调用之前同步推进高水位、登记 started 及摘要，随后才执行；即使明确失败、部分 relay、relay 抛错或回执丢失也不回退水位。较新场景登记使旧场景直接 stale，即便其旧结果缓存尚在也不能据此恢复执行资格。

terminal 在第一次归约时先登记 terminalStarted、固定退出原因/是否通知，并同步禁止该 entry 接受新 dispatch，再执行一次适用的 exitScene relay 和宿主终结。重入/重复 finish 或 cancel 共享该决定；close 后不会因为回执未送达再次尝试通知。pending 预留或原身份尚未签发 token 时仍按原 entry 关闭；针对已分配且单调有效的待进入 entry，提前取消须保留其退休水位，随后迟到 begin 不得创建它。任意未知 finish 不能代替 begin 创造宿主，旧 finish 不得删除当前 active/pending 的其他身份。

**记录保留上限与回收条件：**

- 每个 Registry 仅保留 active/pending 的常数个宿主记录及各自的场景/dispatch 水位、terminal 标记；已关闭的历史宿主不保留逐 visit tombstone 集合，由 hostEntry 高水位拒旧。结果详情共用固定 `operationResultCacheCapacity=32` 的全局 FIFO 缓存，scene dispatch 与 terminal 合计不超过 32 条；条目只保存固定字段摘要（身份、payload digest、终态、已尝试/relayed 数量、失败索引/未知位），不保存无限逐消息列表、历史 payload、Activity/controller 引用或 Ref。无法从摘要恢复的旧逐项结果返回 unknown，不能为补齐结果重新执行。重复查询不增加容量，也不延长记录寿命。
- 只有操作不再执行 relay/清理副作用后，其详情才可转为已完成缓存或被淘汰；超时不等于底层已结束。在途操作由固定槽持有，不作为普通完成记录随意驱逐。Dart 宿主适配层对 Story 数据分发和 terminal 各限一个未完成平台请求，跨 visit/service 共享额度。场景和菜单需求各保留其有效的最新任务；检查点回传可按前节保留最多 32 个独立业务需求，各自在原期限内等待同一个数据发送槽，不能因此并发发起平台调用。terminal 意向只归属于已准入宿主，合并其重复退出，不能借此排队启动新宿主。原生接入侧不为同一重复请求创建独立工作/等待者。超时不释放仍未完成请求的槽，业务需求达到各自上限时按对应合同处理；终止旧 visit 时作废其尚未提交的数据需求，不补执行历史意向，但不能丢掉原宿主必要的终结责任。
- 场景推进后旧场景的完成记录可立即回收，dispatch 高水位仍保留在宿主记录；hostEntry 从 active/pending 移除后，其场景/dispatch 水位与 terminal 标记也可回收，因为该身份已经不能通过宿主成员校验，hostEntry 高水位仍保留。若有已在途闭包，只保留固定槽内的原操作及最小结果跟踪；执行前必须重新核验成员关系，不能因闭包持有旧对象而继续 relay。
- 结果缓存淘汰、定时清理、账号切换、visit 结束和 app-root 数据服务重建都不能降低任何仍有作用的拒旧水位。只有整个 Registry 销毁且新 incarnation 建立后才可释放其水位；新实例不接纳旧 incarnation 的请求。无需持久化跨进程历史，但需拒绝跨实例旧请求，不能在原生存活而 Dart 计数器被重建时偷偷重新从 1 接纳。
- 序号使用两端可无损传输的统一有界正整数；检查溢出/非法值，不允许回绕或静默截断。临近上限时拒绝新操作并显式重建受新 incarnation 隔离的桥接周期，不在同一身份作用域内重置计数器。

“stale/previousOutcome=unknown”表示请求没有新的执行资格且原结果已不可追溯，不表示原操作从未执行。调用方收到它不得重发旧任务、自动换 ID 重试或将它当作 relayed；必须按已有 dispatchUnknown/退出未知规则处理。该机制只保证 Bridge 对同一原操作不再次发起副作用，不保证 Unity 消费恰好一次，也不保证永远能查询历史成功。固定在途槽和结果缓存都需独立断言有界，大量连续进入不能用“理论上会 GC”替代验收。

#### terminal 永久挂起时的准入与退出完成口径（待实施）

跨 visit 共享一个 terminal 在途槽、超时不释放槽，与“旧 terminal 永久挂起仍无条件进入新原生 visit 并保证其原生退出”不能同时成立。新增一个备用槽也只能容纳有限次挂起，不能证明长时间运行中每次退出都能发起。本方案保留有界槽，明确采用退出通道准入门槛；撤回对永久挂起情形“不阻塞新原生进入”的承诺。这是可用性取舍，不能写成只改错误提示就已获得原生退出能力。

| 完成/故障事实 | 保证与处理 |
|---|---|
| Flutter 本地退出 | 立即失效原入口/播放/数据任务、释放本地 Story lease、登记 Device 停止/释放责任并结束页面等待；不依赖 terminal 回执，也不声称原生窗口已隐藏或 Device 物理停止已完成。 |
| cleanup 明确抛错且 Future 已实际结束 | 只释放原平台请求槽，原生宿主状态置为待确认；不因此允许新宿主进入。须另取得旧宿主已终结且当前可准入的原生证据，才可继续 Gate 后的准入；旧宿主仍 active/pending/returning 或状态未知时保守拒绝。 |
| terminal Future 永久未结束/仅本地 2 s 超时 | 保留原请求占槽；本地退出不阻塞。所有新的原生 visit 立即得到 hostExitChannelBusy，保留在 Flutter 可操作的错误态，不创建新 lease、beginUnityVisit 或 showUnityVisit，也不为此等待完整 120 s 入口预算。 |
| 旧 terminal 此后真正成功或失败结束 | 只释放原槽并记录其原身份结果；独立更新是否有宿主终结证据，不自动执行此前被拒绝的新进入。用户明确重试后重新 Gate、通道额度检查和原生宿主准入检查，全部通过才可开始新 visit。 |
| 原生 Unity 已自行 requestExit/系统返回 Flutter，但旧 terminal 回执仍挂起 | 可以记录原窗口返回事实并完成本地退出，但不能仅凭该事件假定底层平台请求已经结束或擅自释放槽；同 Registry/通道仍按忙处理。 |

稳定宿主适配器维护至多一份 `terminalReservation`：在取得新 visit lease、登记原生 begin 之前，同步检查无未完成 terminal、无仍需发起的旧宿主终结意向，再为本次进入预留退出额度。准入检查到预留之间不 await；所有生产 Story 进入路径均经该入口，不能在 _launch 与 lease acquire 之间只做一次随后可失效的“槽为空”读取。**该预留只证明有退出请求额度，不证明原生宿主已空闲**；继续进入还必须满足下文独立的宿主准入合同。预留期间不发送空 terminal，也不让旧 route dispose、迟到 callback 或其他旧身份占用它；旧请求按本地已关闭记录归并/拒绝，不作为新的平台调用提交。

当前被准入 visit 的首次退出，原子地将预留转换为其唯一 terminal 请求槽，再按原身份调用 finishUnityVisit；即使它挂起，本地退出仍立即执行，但下一个原生进入被门槛拒绝。首次进入在尚未调用任何原生方法前取消，可直接归还预留；若 begin/握手已在途或已签发宿主，则必须沿原身份终结合同处理，不能因为尚未显示就跳过责任并把退出额度交给下一个 visit。所有自动失败、账号终止和路由返回也经过同一所有者，不能直接旁路发出第二条 finish/cancel。

若平台/原生线程本身被永久阻塞，任何依赖该线程的 finish、cancel、reset 或备用 MethodChannel 都不能保证隐藏窗口；本设计不承诺这种情况下的新原生进入/退出。页面只报告“退出处理未确认/暂不可重新进入”，不伪装已完成原生 cleanup，也不反复发恢复请求。Provider 重建、改 nativeIncarnation 或本地删除记录不能证明旧请求已收敛；旧请求真实结束后仍须确认宿主可准入，或者平台确认旧桥接实例已被销毁且不会继续副作用并建立独立新通道后，再按相应生命周期规则恢复准入。无法证明时保持拒绝；进程完整重启作为外部恢复边界，不自动杀进程。

因此测试中的“cleanup 失败不阻塞新进入”须限定为 **失败 Future 已结束、且另有原生宿主可准入证据时的后续显式重试**，或仅验证不阻塞本地 lease/页面收尾；不能推广为槽空闲即可启动，更不能涵盖永久挂起。原生层仍保留旧身份拒绝/终结幂等的防御测试，但通过直接注入强行制造新宿主的原生用例不能充当 Flutter 准入可用性的证明。

#### 退出请求结束与原生宿主可准入分离（待实施）

采用保守拒绝策略，不在新 begin 中隐式接管/原子替换尚未终结的旧 active 宿主。准入条件是 `sceneRegistrationChannelAvailable && terminalChannelAvailable && nativeHostAdmissionGranted`；前两者是独立的本地请求额度，后者由原生统一串行边界作最终判断，不能互相代替。登记槽长期未收敛时，不能仅因旧窗口已结束就允许新菜单宿主进入并再次把切篇失败藏在 Unity 后面。

终结结果拆成三个维度：请求是否已结束（决定槽是否可释放）、exitScene 通知结果（relayed/skipped/failed/unknown）、宿主终结状态（returning/ended/unknown）。只有匹配原身份的 ended 证据才能说明原宿主退出合同已完成；通知 relay 失败但原生确认 ended 时仍可继续准入检查，通知已 relay 但窗口返回未知时则不可。PlatformException、正常 void 返回、canRelay=false、pause、Registry 已移除 active 或原生只发起了 returnToFlutter，都不能单独作为 ended 证据。

原生 ended 的目标合同包括：旧 entry 已退休、无其 active/pending 成员，旧宿主已完成返回 Flutter 的对应生命周期/窗口所有权处理，且在途旧回调不能使其重新占有前台。可缓存 Unity runtime/Activity 供后续复用，但必须处于无有效 visit 的空闲状态；不要求销毁 Unity 引擎，也不声称已经证明实际像素渲染。若原生只是 post 了返回任务，则先返回 returning，等匹配生命周期事实归约后再发布 ended/可准入状态，不提前报告完成。

| 原生宿主现状 | 新进入决策 |
|---|---|
| 确认空闲：没有 active/pending entry，也没有未完成的返回/所有权转交；旧进入的退休水位仍有效 | 可形成带 nativeIncarnation 和单调 admissionRevision 的可准入快照，交给后续原子 begin 复核 |
| 旧 entry 仍 active/pending、正在返回 Flutter，或 legacy Unity 窗口仍占有宿主 | 返回 hostOccupied/hostReturnPending；不分配新 token、不创建新 pending，不以新 begin 隐式清除/覆盖旧宿主 |
| 通道错误后不知道旧宿主是否存在，或快照缺少上述事实 | 返回 hostStateUnknown；允许一次有界只读状态核验，但未确认前不开始新宿主，不无限轮询 |

宿主状态核验通过稳定适配层的单个只读状态请求槽执行，首次实际调用起观察 2 s，并受本次入口剩余 entryDeadline 限制；超时返回 hostStateUnknown，原底层请求若未结束仍占该槽，后续请求不能并行追加。该查询不发送 exitScene、不重试原 terminal、不改变水位，不把失败清理伪装成成功；旧结果晚到也不自动发起已被拒绝的进入。已有匹配身份的终结/空闲证据可以用于准备，但最终准入必须由原生 begin 再核验。

为避免“查询空闲 → 旧请求迟到激活 → 新 begin”竞态，新的 begin 必须带期望的 nativeIncarnation/admissionRevision，并在**同一原生串行步骤**中核验当前确实仍可准入，然后推进 hostEntry 水位、分配 token 并建立本次 pending。宿主成员、返回阶段或窗口所有权变化都推进 admissionRevision；版本不匹配/已被占用时 begin 无副作用地拒绝。仍存续的同一 entry 重复 begin 可按其身份幂等返回，但 terminalStarted/closed 的身份不得被此例外复活。activate/show 只能操作该 pending，不能把其他旧 active 当作可替换资源。

若查询后旧 begin 先激活，原子新 begin 会因 occupied/版本变化拒绝；若新 begin 先成功保留 pending 并推进水位，旧 begin/激活/返回回调须按原身份和水位拒绝，不能取最新 token 继续执行。这里复用既有入口身份隔离，但原生原子空闲准入与 ended/returning 证据是额外前置实现，当前仅有 Registry 的 active/pending 不足以证明窗口交接完成。

Flutter 的顺序为：Gate 放行后预留退出通道额度，取得有效宿主状态证据，再发起原子 begin；本地 lease/visit 登记与 begin 拒绝要有匹配的补偿收尾，不得留下 entering lease 或误称已启动。明确被拒绝且未创建 pending 的 begin 可释放本次本地预留/lease，不发不存在宿主的 exitScene；begin 已发起但结果未知则继续保留原进入的终结责任，不能仅靠本地释放额度启动下一个。旧 terminal 虽结束但宿主仍 occupied/unknown 时，用户显式重试也只是再次进行上述准入验证，不获得绕过权限。

#### 实施步骤与验收

- [ ] A：先在 Gate 后重读 service 并校验账号与存活身份，为旧入口记录 accepted/取消/失败结果；现有 show 回执只能表示请求接受，不能提前标记生命周期显示或完整进入成功。此项是局部修复，不单独宣称覆盖进入途中重建。完整成功判定须先落实上述原生生命周期状态合同。
- [ ] B：新增稳定 `StoryEntryCoordinator` 与数据绑定适配器；页面改持入口句柄，UI Gate 与后台编排分离；实现原身份、一次重绑定，以及 Gate 放行起统一的 120 s entryDeadline，接至原 lease/Bridge/host 生命周期，禁止数据和宿主分别重新计时。实现前明确不可观察切换窗口的验收选择：若要求从存储切换开始严格阻止旧发送，须先补齐上述 Storage 合同，不能在仅改 Story 时标记该强保证完成。
- [ ] C：接入 `StoryDataBridgeService`，迁出旧 service 中的初始化/显示/退出及跨绑定会话状态；补齐数据绑定失效 guard，菜单与直达入口都遵守生命周期与 bootstrap relay 证据合同。先提供类型化的 Story 宿主发送结果、场景登记、水位与有界操作记录，再实现严格的直达 Bridge 完成判定；进度对部分发送或结果未知时默认不自动完整重发，不宣称原子性或 Unity 消费幂等。
- [ ] D：将 `StoryUnitySyncCoordinator` 接为稳定单订阅与动态数据绑定，迁移去重/当前剧情及有界待同步需求，统一无存储退出和迟到回调收尾。若保留原宿主退出通知的严格目标，须先落实精确宿主终结合同、terminal 额度预留与新进入准入门槛，并移除 lease release 中与其竞争的无条件取消；未落实前不标记该通知保证完成。
- [ ] E：按 [UnityBridge 测试清单 3.5](../test/Flutter测试清单-UnityBridge.md#35-story-入口与数据服务重建目标契约待实施) 实现普通测试，再完成真机显示回归；测试未实施/运行前保持待建立状态。

验收必须分别证明：Gate 内重建后能实际调用当前宿主显示；已观察到旧 service/绑定失效后无新增提交；同次进入只有一个 lease/宿主操作；显示/数据静默跳过不能算成功；进入中重建与退出交错后无遗留租约且新 visit 不受旧回调影响。另单独暴露“读取成功、关闭已开始、epoch 尚未发布”的窗口；仅改 Story 的测试不得通过提前发布 loading/dispose 来冒充已经覆盖严格失效。日志记录 attempt、session generation、storage epoch、binding revision/service identity、visit token、entryOperationId、所处阶段及结果，不记录实名资料、token 内容或剧情进度 payload。
