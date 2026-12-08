
## 1. 业务流程

控制器模块围绕两条独立的硬件通道运行：**摇摆（`swing`）**和**震动（`vibration`）**。每个通道有波形库、常用布局、当前选中波形与强度；用户在控制页选择常用波形、设置强度，模块将关键帧实时转换为蓝牙信号，同时维护配置同步和使用记录。

<br>

### 1.1 控制器功能总览

控制器由两条互相独立的通道组成：摇摆（`swing`）与震动（`vibration`）。下表仅说明每项用户功能的主入口、实现边界和产物；具体时序、异常与数据规则在后续小节展开。

| 用户可见功能 | 主要实现组件 | 简要职责与结果 |
|---|---|---|
| 打开控制器、编辑页或同步会话 | `controllerCatalogInitializationProvider`、`ControllerCatalogInitializationCoordinator`、`ControllerConfigurationRepairCoordinator` | 按当前 `storageEpoch` 合并初始化请求；选择并校验 Authority，在用户库事务内对账/修复官方与 custom 波形、常用槽位。成功后才发布读取刷新；过期会话结果静默丢弃。 |
| 官方目录与默认布局 | `BundledOfficialCatalogLoader`、`BundledOfficialCatalogSnapshot`、`OfficialCatalogAuthorityResolver` | 从 JSON 读取 bundled 官方目录及每频道默认槽位；已验证远程目录缓存优先，bundled 为离线兜底。 |
| 读取控制器数据并展示候选 | `waveformsProvider`、`favoriteSlotsProvider`、`FavoriteSlotPresetResolver`、`controllerPresetCandidatesProvider` | 读取 Provider 先等待初始化成功，再读当前用户库；Resolver 将有效同频道的“槽位 + 可播放波形”解析为控制器和 resonance 共用的预设集合。 |
| 主页与设备状态 | `ControllerPageShell`、`ControllerProductPage`、`FirstConnectionScreen`、`ControllerConnectDevicePage`、`ControllerScreen`、`ControllerMotorWaveformCard`、`connectedControllerProductsProvider`、`ControllerProductPresentationOrderProvider`、`controllerProductEntryFactsProvider`、`ControllerEntryFocusPolicy` | 控制器入口已按当前账号的成功连接历史决定首次连接页或统一产品容器；有任一历史产品时，产品集合由统一展示顺序 Provider 排列，并在横向分页末尾固定追加“新增设备”页。入口焦点组件按当前产品排序在“有效强度输出 → ready 连接 → 新增设备页”间选择外部进入首屏。`ControllerPageShell` 统一控制器页面外壳，供首次连接和产品分页容器使用。ONE 页面使用带 `one-swing` / `one-vibration` 身份的通用电机卡，MIO 使用独立单卡内容。产品历史只表示“曾成功连接”，不表示当前 BLE 在线。 |
| 选择波形、调整强度和蓝牙播放 | `ControllerStateNotifier`、`WaveformPlayerService`、`WaveformPlaybackRegistry` | 维护双频道内存选中/强度，按波形关键帧产生实际输出；Registry 对外公布正在播放的稳定身份，供编辑保护与 resonance 共用。 |
| 预设输出授权范围 | 现有 ONE/MIO Controller 产品输出边界及其共享的 scope 同步 | Controller 是一个业务 owner，而非按产品各自抢占输出；一次用户开启预设时，现有产品输出组件共同对当前全部 ready 且可输出的设备 session 分别申请 `DeviceOutputOwner.preset`。产品 Notifier 仅维护各自 UI 意图和帧投影。 |
| 编辑常用波形布局 | `FavoriteSlotConfigurationEditor`、`FavoriteSlotNormalizer`、`FavoriteSlotValidator`、`WaveformMutationCoordinator.commitFavoriteSlotConfiguration` | 页面先维护内存草稿；提交期检查播放中的波形仍被保留，在 Repository 事务内复核、规整并原子写入槽位与必要的同步状态。 |
| 新建、修改、删除自定义波形 | `CustomWaveformEditor`、`WaveformContentValidator`、`WaveformCollectionValidator`、`WaveformMutationCoordinator` | 编辑器提供草稿与即时提示；Coordinator 取得播放/并发 mutation lease 后交给 Repository 作最终事务复核、写入波形/关键帧，并在影响常用配置时更新 outbox。 |
| 已提交后的读取更新 | `ControllerConfigurationReadRefresh`、`controllerConfigurationReadRefreshProvider`、各读取 Provider | 任何控制器配置事务成功后发布一个提交版本；读取 Provider 失效并从数据库重读，页面不直接读写版本号。 |
| 远程常用配置提示、选择与上传 | `RemoteWaveformConfigFetcher`、`WaveformConfigSnapshotComparator`、`WaveformConfigSyncCoordinator` | 应用启动后后台获取远程快照并比较差异；UI 可选择保留本地或使用云端。已提交的本地变更写 durable outbox，后台上传失败不回滚本地配置。 |
| 初始化失败恢复与完整重置 | `ControllerCatalogInitializationResult`、`ControllerConfigurationResetCoordinator` | 可恢复的本地控制器配置失败提供重试，持续失败时可二次确认完整重置为有效 Authority 的官方目录与默认布局；用户库基础设施、Authority 或会话问题不提供局部重置。 |

```text
页面 / resonance / 同步入口
             │
             ├── 读取 ──► 初始化 Provider ──► 初始化/修复协调器 ──► 读取 Provider ──► UI
             ├── 播放 ──► ControllerStateNotifier ──► PlayerService + PlaybackRegistry
             ├── 编辑 ──► Editor ──► WaveformMutationCoordinator ──► ControllerRepository
             └── 同步 ──► WaveformConfigSyncCoordinator ──► 远程服务 / durable outbox
```

常规用户编辑通过 `ControllerRepository` 与用户库串行写入协调；初始化、修复和完整重置由 Repair/Reset Coordinator 在同一写入边界内执行。SQLite 事务成功后才允许发布读取刷新或请求后台同步。账号切换、退出登录或用户库重开会推进 `storageEpoch`：旧请求不再写入或发布，新用户库重新走初始化。失败类别对应的页面恢复规则见 **1.3 控制器初始化**。

<br>
<br>

### 1.2 建库与升级

以下为新安装App或者更新版本升级的一次性更新：

- 新装时 `onCreate` 调用 `createAll()` 只创建表。
    - 此时不写入任何官方波形、关键帧或默认常用槽位；
    - 后续首次需要控制器数据时，由 `ControllerCatalogInitializationCoordinator` 先解析并校验当前 Authority，再在一个事务中完成目录对账与按频道槽位补齐；空库会插入该 Authority 的完整官方目录。
- 旧库升级到 v15 时，在同一事务内以 bundled catalog 做一次性身份映射：可映射官方项保留本地 ID 并规范为 bundled 内容；不可映射官方项及其引用删除；有效 custom 保留 ID 并生成 `custom:<UUID>`。这一阶段还会重建最终约束、清理无效关键帧/槽位并补全 bundled 官方项，详细过程见 **数据库升级记录**。
    - 对历史官方项按有效 key 或唯一“频道 + 名称”映射 bundled 项：可映射项保留本地 ID 并更新为 bundled 内容；
    - 删除不可映射的旧官方项、包括“丝绒摩挲 / 耳鬓厮磨 / 震动深海潜流”等已知错误官方项及其关联；
    - 对官方预设波形生成稳定的`officialKey`;
    - 保留有效 custom，生成唯一 custom:<UUID>；
    - 重建 v15 三张控制器表及身份、频道、强度、槽位唯一等约束；
    - 清理非法关键帧、孤儿/跨频道/越界/重复槽位，压缩槽位；
    - 补齐 bundled 官方目录，写入 `official_catalog_state`
    - 同时创建 `controller_product_histories`。历史 `device_bindings` 不反推产品记录：旧绑定无法可靠判定产品型号，因此升级后该表保持为空，只有后续一次真实连接成功才写入。

App 打包的 `assets/config/controller/official_waveform_catalog.v1.json` 是 bundled 官方目录的唯一手写来源。`BundledOfficialCatalogLoader` 将其解码为带稳定 `officialKey`（如 `official.swing.1`）、`contentRevision`、关键帧和默认槽位布局的离线快照；它用于没有合格远程缓存时的离线 Authority 兜底，以及恢复默认配置。它不会覆盖已经通过校验的远程 Authority。

v15 的历史迁移不能在 SQLite 迁移期间依赖 Flutter `AssetBundle`。构建工具必须从同一份 JSON 自动生成最小的迁移索引（官方 key、频道、历史名称 alias、revision/hash）；迁移只读取该生成索引，运行时完整波形内容仍只从 JSON Loader 读取。生成物不可手改，CI 校验其与 JSON 同步。

<br>

**建库**

```text
新安装 / 新用户库首次打开
               │
               ▼
  AppDatabase.onCreate()
    - 只创建 v15 表、索引、外键与约束
    - 不写 waveforms / keyframes / favorite_slots
               │
               ▼
  控制器页、编辑页或同步会话首次请求控制器数据
               │
               ▼
  controllerCatalogInitializationProvider
    - 取得当前 SessionLease 与 storageEpoch
    - 同一 epoch 合并 in-flight；epoch 变化时丢弃旧结果
               │
               ▼
  ControllerCatalogInitializationCoordinator.initialize()
    - 解析已缓存 Authority，并校验其可用性
    - 以通过校验的 Authority 执行一次用户库初始化事务：
      目录对账、默认常用槽位补齐；仅实际目录变更或已应用 Authority 身份变化时写入 catalog state
               │
       ┌───────┴──────────────────────────┐
       ▼                                  ▼
 Authority 不可用 / 无效               初始化事务提交成功
       │                                  │
       ▼                                  ▼
 返回 authorityUnavailable /           发布已提交的读取刷新
 invalidAuthority；不写用户库               │
                                           ▼
                                    返回 success
                                           │
                                           ▼
                           Provider 读回本地数据；UI 显示
                           官方波形与双频道默认常用槽位

初始化事务写入或约束失败：完整回滚，返回 storageFailure，且不发布读取刷新。
发布失败或 SessionLease 在异步边界失效：返回相应失败/staleSession；已提交的用户库事务不回滚。
```

<br>
<br>

### 1.3 控制器初始化

初始化以用户库 epoch 为边界：登录、账号切换或重开用户库会重新尝试；同一库内的并发请求复用同一个 Future。控制器初始化会在这些情况下执行：
- 用户库首次可用或 storage epoch 变化后，页面首次读取控制器数据。
    - 登录、切换账号、用户库重新打开都会产生新的 storage epoch。
    - 控制器页、编辑波形页等读取 `waveformsProvider` 或 `favoriteSlotsProvider` 时，必须先等待当前 epoch 的初始化结果；同一 epoch 的并发读取复用同一次初始化。
- 控制器同步会话启动。
    - 同步入口必须先通过统一初始化入口完成目录健康检查，再处理待上传配置、远程常用配置查询或本地/云端差异选择；同步流程不再自行维护另一套官方目录初始化逻辑。
- 上次失败后的显式或受控重试。
    - “重试加载”、失败后回到前台等入口可请求新的初始化；重试策略按 storage epoch 限流，健康状态不应因普通页面返回而重复执行初始化。


**初始化流程**

```text
控制器页 / 编辑页首次读取、同步会话启动、显式重试
                              │
                              ▼
                统一初始化入口（Provider / 同步调用方）
                - 取得当前 SessionLease、storageEpoch
                - 同一 epoch 合并 in-flight；epoch 改变则丢弃旧结果
                              │
                              ▼
                  用户库写入队列（初始化任务串行）
                              │
                              ▼
 ControllerCatalogInitializationCoordinator.initialize(request)
  - Authority 配置：合格远程目录缓存优先；无缓存或缓存不可用时 bundled 兜底
  - 修复配置：官方目录对账 + custom 内容/集合审计
                + 合并槽位影响后的校验/规整 + 空频道默认槽位补齐
  - 执行配置：一个用户库事务；支持完整建库、异常修复和无变更确认
                              │
                 ┌────────────┴─────────────┐
                 ▼                          ▼
           Authority 不可用/无效           Authority 合法
                 │                          │
                 ▼                          ▼
 failure(authorityUnavailable /     固定修复配置进入 RepairCoordinator；
 invalidAuthority)；不打开用户库事务     各 Planner 根据当前本地快照产出变更或空计划
                                            │
                              ┌─────────────┼──────────────────────────┐
                              ▼             ▼                          ▼
                       空库：完整建库   历史库异常：修复          历史库健康：无物理变更
                              │             │                          │
                              └─────────────┴──────────────────────────┘
                                            │
                              ┌─────────────┴─────────────┐
                              ▼                           ▼
                        写入/约束失败                    事务提交成功
                              │                           │
                              ▼                           ▼
               failure(storageFailure)；完整回滚    发布已提交的读取刷新
                                                          │
                              ┌───────────────────────────┴──────────────────────┐
                              ▼                                                  ▼
                 SessionLease 仍有效 / 发布成功                   lease 失效或发布失败
                              │                                                  │
                              ▼                                                  ▼
                         success；Provider 读回数据                    返回 staleSession /
                         并刷新 UI                                   readRefreshPublicationFailure
```

该图描述重构完成后的目标流程与失败语义：

- `ControllerCatalogInitializationCoordinator` 是所有初始化入口的唯一协调器；空库、历史库及健康库均进入同一套修复配置。区别只在官方、custom 和槽位 Planner 基于本地快照产出的变更是否为空，不应再分叉到不同的初始化实现。
- Authority 配置只读取当前可用的权威目录，不负责发起网络请求。远程官方目录缓存由独立后台流程维护；没有合格缓存即使用 bundled 目录，绝不把未经确认的远程目录直接写入用户波形表。
- 目录对账、官方身份判定、custom 内容/集合审计，以及合并影响后的槽位校验与按频道补齐均属于协调器配置的单个用户库事务；写入或约束失败会整体回滚并返回 `storageFailure`，不会发布读取刷新。
- 读取刷新发布失败或 SessionLease 在提交后的异步边界失效时，已提交的数据库事务不回滚；Provider 丢弃旧会话结果。远程常用配置的拉取、比较和“本地/云端”选择属于同步流程，不是目录初始化的时序步骤。

<br>

**A. 波形初始化**

官方波形：
- 每次初始化均以**当前已校验 Authority** 完整对账本地官方候选；当前无合格远程缓存时，Authority 才是 bundled 目录。
    - Authority 缺失的 `officialKey` 会插入；本地同 key、同频道但内容不一致时原地更新，保留本地波形 ID；重复行会按统一 survivor 规则收敛。
    - 错频道、未知或无法安全证明为 custom 的历史官方候选会删除；不会跨频道重定向其槽位。若 Authority 仍包含该 key，则会补插正确频道的官方行。
    - 两个频道都会被审计，但槽位默认补齐按频道独立计算；另一频道健康且其逻辑槽位布局不变时，不产生该频道的波形或槽位物理写入。
- `official_catalog_state` 只在官方目录实际发生增删改，或现有 `source/revision/hash` 与本次已应用 Authority 不同（含 state 缺失）时写入；健康初始化、仅槽位规整且身份未变化时不写。
- v15 版本升级
    - 旧库 < v15：v15 迁移在事务中规范历史官方项，并补齐 bundled 中全部官方预设；同时写入 official_catalog_state。
    - 新安装：onCreate 只建 v15 表；首次控制器初始化以当前 Authority 补齐完整官方目录，并写入状态表。
    - 已经是 v15、状态表缺失时，仍会执行完整对账；若官方行均健康，只补状态元数据，不因 state 缺失重写波形。


自定义波形：
- 初始化会审计被身份分类为 custom 的本地行；`CustomWaveformIntegrityPlanner` 只输出波形删除、槽位失效/重定向候选和诊断，不直接写库。
- 内容不可播放（例如名称为空、关键帧为空或非法、时序/强度越界）的 custom 会删除；原有常用槽引用随后的统一槽位计划中失效。
- 同频道正式 `waveformKey` 重复、或去首尾空格后的名称重复时，使用与官方对账一致的 survivor 规则：优先 `updatedAt` 最新、再取 ID 最大者；被删除行的同频道常用槽位尽量重定向到保留行。
- custom 与最终确认的同频道官方波形重名时，官方行优先；冲突 custom 删除，其常用槽位在同频道可安全重定向时改指向官方行。
- 初始化不因 custom 数量超出编辑上限而删除历史数据；后续新增操作负责拒绝超限写入。若调用方为审计 Planner 提供数量上限，Planner 还会返回超限诊断。


<br>

**B. 常用槽初始化**

**常用槽读取** 数据库初始化事务会读取全部 `waveforms` 本地波形与 `favorite_slots` 本地全部常用槽位。
- 官方与 custom Planner 先分别给出波形删除、插入/更新和原始槽位影响；Coordinator 合并这些影响后，按频道交给 `FavoriteSlotNormalizer` 生成唯一的最终布局，再由 `FavoriteSlotValidator` 校验，最后由 `FavoriteSlotPlanApplier` 执行有逻辑变更的频道。
- 槽位规则按频道独立计算：清理失效/错频道/越界/重复引用后，将各页位置压缩为从 0 开始连续；另一个频道健康且布局不变时不产生槽位写入。
- 若合并影响并规整后某频道没有任何有效槽位，则按当前 Authority 的目录既有顺序补齐默认完整布局，最多 12 个官方波形连续填入三页；不是以“恰好 12 个槽位均为空”作为条件。

<br>

**C.当前波形选择** 已选波形存储在内存中 `ControllerUiState`

- 每个频道优先保留仍在常用槽位中的已选波形；若不存在，则选择该频道按“页码、槽位”排序后的第一个非空常用波形。
- 任一频道无可用波形时，两个频道的强度都会归零，并停止播放器。
- 可见 **1.8 使用记录**。

<br>

**D.异常处理**

- 历史行官方数据异常与当前已校验 Authority 不一致，官方目录按 `officialKey` 全量对账，槽位补齐按频道独立计算。
    - 包含异常场景：
        - 历史的 `officialKey` 对应的 `channel` 和 Authority 中同一个 `officialKey` 对应的 `channel` 不一致。
        - 历史存在当前 Authority 中未知的 `officialKey` 。
        - 同 key，但名称、时长、关键帧、内容 revision 被改坏。
        - 缺失部分官方预设数据。
    - 处理方式：
        - 同 key、同频道但内容异常时原地更新；同 key 重复时保留唯一 survivor，并在同频道可安全时重定向槽位。
        - 错频道、未知或无法确认的历史官方行及其槽位引用失效；Authority 所缺官方行随后补插，不跨频道迁移。
- 历史槽位异常按频道独立计算。
    - 引用槽位异常。
        - 包含场景：
            - 槽位引用已删波形。
            - 引用到另一频道。
            - 页码/位置越界。
            - 同一波形重复占位。
        - 处理方式：
            - 清理非法槽位。
            - 按照 `**FavoriteSlotNormalizer**` 规则整理槽位。
            - 如果清理和重定向后没有任何有效槽位，则使用当前 Authority 默认布局补齐。
    - custom 内容、正式 key 或名称重复：按 A 段的 custom 审计规则生成删除与同频道重定向候选；初始化不因数量超限删除历史 custom。
    - 官方身份字段不一致：`OfficialIdentityClassifier` 依次尝试 `officialKey`、`waveformKey` 和历史 key alias 与 Authority 匹配；命中即按官方行对账。仅在明确为 custom（`kind=custom` 且无官方 key）时进入 custom 审计；其余无法确认的历史官方候选按官方异常清理，避免伪装为 custom。

<br>


**E. 远程更新**

见 **1.8 远程配置同步与冲突处理**。

<br>

**F. 初始化结果模型与 Provider 映射。**

初始化协调器的 `ControllerCatalogInitializationOutcome` 是服务内部 Outcome；Provider 对外使用独立的 `ControllerCatalogInitializationResult` 契约。该模型见 **4.17**，Provider 映射边界见 **2.5**。`Succeeded` 表示初始化完整成功；`readRefreshPublicationFailed` 则表示用户库事务已提交、仅内存读取刷新通知失败，波形和槽位读取 Provider 可安全重新读取数据库。其余失败结果不得绕过初始化直接查询 Repository。

**恢复逻辑。**

- 初始化成功后，控制器页面正常读取并展示当前用户库数据，不显示恢复操作。
- 重试及重置：
  - 若已确认官方目录可用，但在修复控制器波形、槽位或其关联数据时仍无法完成写入，先向用户提供“重试”。重试后仍失败时，才提供“重置控制器配置”；重置前须明确说明会清空该账号的控制器官方/自定义波形、关键帧与常用槽位，并以当前有效官方目录重新建立默认配置。
  - 若问题是官方目录暂不可用或其内容无效，只提供“重试”，不提供重置。重置同样依赖有效官方目录，不能解决该类问题。
- 若用户库无法打开、迁移失败、数据库不可写或结构不可用，应进入更高层的用户库恢复流程；不在控制器页面提供局部重置。
- 若配置已成功提交，仅页面读取刷新发布或读取失败，则UI重新读取或刷新页面，不提供重置。
- 账号切换、退出登录或存储代际变化使本次初始化结果过期时，静默丢弃旧结果；不向用户展示失败或重置入口。


<br>
<br>


### 1.4 重置控制器配置（加载失败恢复入口）

这是控制器页出现“控制器配置加载失败”时的显式恢复入口，按钮文案为“重置控制器配置”。它不是初始化失败后的隐式兜底，也不是“先写 bundled、再直接覆盖远端常用配置”的旧路径；用户必须通过不可撤销的二次确认，才允许发起一次**以当前有效 Authority 为准**的完整配置重建。

重置的目标是让当前用户库中的控制器配置重新成为“Authority 官方目录 + Authority 默认槽位布局”：删除所有本地 official/custom 波形、关键帧、常用槽位和控制器配置同步状态，再写入已验证 Authority 的全部官方波形及默认槽位。使用记录、设备绑定和其他业务表保留。Authority 可能是合格远程目录缓存，也可能是 Resolver 选出的 bundled 回退；不能由重置流程自行绕过 Resolver 强制把 bundled 写入用户库。

```text
控制器加载失败页
     │
     ▼
用户二次确认“重置控制器配置”
     │
     ▼
页面捕获当前 SessionLease + storageEpoch，显示不可取消的进度框
     │
     ▼
当前用户库写入队列（串行）
     │
     ▼
ControllerConfigurationResetCoordinator.reset(request)
     │
     ├─ ResetSuccess ─────────────────────────► 关闭进度框；失效本地读取 Provider
     │                                           显示“已恢复默认配置”
     │                                           └─ 可选启动独立远程常用配置检查
     │
     ├─ CommittedButUnpublished ──────────────► 关闭进度框；仍失效本地读取 Provider
     │                                           显示“已重置，界面刷新失败”
     │                                           不自动再次执行重置
     │
     ├─ Authority / storage failure ──────────► 关闭进度框；保留重置前可读配置
     │                                           显示失败并允许用户再次确认后重试
     │
     └─ staleSession ─────────────────────────► 关闭旧页面进度框并静默结束；
                                                 不更新新账号 UI
```

调用方对 Outcome 的处理是流程的一部分：`ResetSuccess` 或 `CommittedButUnpublished` 都必须让读取 Provider 重新从数据库取数；后者只能提示刷新异常，不能自动发起第二次重置。只有 `ResetSuccess` 后，调用方才可按独立时序启动远程常用配置检查；该检查负责暂存、比较和用户选择，不会回滚或自动覆盖刚恢复的本地默认配置。

约束如下：

- 重置事务内先删除全部槽位，再删除关键帧和波形，最后写入 Authority 波形和默认槽位；以适配 `favorite_slots.waveform_id` 的 `RESTRICT` 外键。任一步失败必须回滚，不能保留半套默认配置。
- 这是完整重建，不保留 custom 波形、旧波形 ID、旧槽位引用、pending remote snapshot、待上传 outbox 或旧 `official_catalog_state`；提交时以实际应用的 Authority 身份写入新的 catalog state。
- 重置只接受显式授权的 `resetAuthorized=true`；普通初始化、目录对账、后台同步都不得传入该策略。
- 权威目录选择、快照校验、重置数据库事务和读取刷新发布属于一条有顺序的恢复链；每个异步边界检查 `SessionLease`。租约失效后不再启动后续写入或发布，绝不把旧会话结果应用到新账号库。
- 重置成功只代表本地已恢复为健康的 Authority 默认配置。远程**常用配置**是独立的用户配置同步：可在重置完成后异步拉取、比较并按既有交互让用户选择本地/云端；网络失败、远端数据非法或用户不选择云端，都不得回滚或再次清空本次成功的本地重置。
- 若数据库事务已经提交、但读取刷新发布失败，结果必须明确为“已提交但未发布”，页面应直接失效并重新读取本地波形/槽位，而不是把它当作可安全重复执行的重置失败。

当前 `WaveformConfigSyncCoordinator.restoreFactoryDefaultsAndFetchRemote()` 是迁移前实现：它直接调用 Repository 写 bundled，再自动逐频道应用远端常用配置。迁移后由 `ControllerConfigurationResetCoordinator` 取代其“恢复默认”职责；`WaveformConfigSyncCoordinator` 仅保留在重置提交后的独立远程常用配置拉取、比较、暂存和用户选择职责。


<br>
<br>

### 1.5 远程配置同步与冲突处理

远程常用配置同步采用“初始化成功后后台检查 + 控制器页按需确认”的方式。它同步的是用户的常用槽位布局及被槽位引用的 custom 波形内容；它不拉取、不修改官方 Authority，也不参与控制器目录初始化事务。

`waveformConfigSyncLauncherProvider` 先等待当前 `controllerCatalogInitializationProvider` 返回 `Succeeded`，再按当前 `SessionLease generation` 启动协调器；初始化为 `Failed` 或 `Stale` 时不启动远程 GET。账号切换、登出或 lease 失效时，旧操作静默丢弃，不能写入新用户库。

远端快照不在初始化前单独拉取或缓存。初始化成功后，Launcher 才启动 `WaveformConfigSyncCoordinator`；Fetcher 返回的原始快照只在本次协调过程中短暂存在于内存。只有经规整、校验和比较确认的“不同远端配置”，才会作为 pending/deferred 快照写入用户库的同步状态。

**总流程与职责边界**

```text
App 根节点 / 会话变化
    │
    ▼
waveformConfigSyncLauncherProvider
    │ 等待 controllerCatalogInitializationProvider = Succeeded
    ▼
WaveformConfigSyncCoordinator.startForActiveSession()
    │
    ├─ 后台检查：GET → 规整/校验 → 与本地比较
    │       ├─ 等价 / 失败 ─────────────► 记录检查结果或错误；本地配置不变
    │       └─ 不同 ───────────────────► Repository 写 pending/deferred 远端快照
    │
    ▼
ControllerProductPage
    │ 只读取同步状态；在页面可见、未编辑等条件满足时显示选择弹窗
    │
    ├─ 用户选择“保留本地” ────────────► WaveformConfigSyncCoordinator.keepLatestLocal()
    │                                      │
    │                                      └─ Repository 入本地 outbox → POST → 成功后清理 pending/outbox
    │
    └─ 用户选择“使用云端” ────────────► WaveformConfigSyncCoordinator.useLatestCloud()
                                           │
                                           ├─ 重新 GET → 规整/校验
                                           ├─ 核对本地 hash + revision guard
                                           └─ Repository 事务应用该频道快照、清除 pending
```

UI 不直接请求远端接口、不直接写常用槽位或波形；它只呈现 pending 状态、收集用户选择，并调用协调器。协调器决定是否重新拉取、是否可应用以及如何处理失败；Repository 是持久化事务边界。


**A1. 后台检查与待处理快照**

```text
应用启动 / 登录 / 账号切换
    │（会话激活、用户库就绪、目录初始化 = Succeeded）
    ▼
Launcher 按 SessionLease generation 启动一次
    │
    ├─ 清除两频道上个会话的远端检查缓存
    ├─ 重试两频道已有的本地上传 outbox
    └─ RemoteWaveformConfigFetcher.fetch(swing, vibration)
             │
             ▼（逐频道独立处理）
       传输解码成功？
           │否 ─────────────────────────────► 记录该频道同步失败；保持本地数据
           ▼是
 RemoteWaveformConfigNormalizer
  - 解析完整 key / 历史无 key 模式
  - 将官方引用关联到当前本地官方目录
        │
        ▼
 WaveformContentValidator
 WaveformCollectionValidator
 FavoriteSlotValidator
        │否 ─────────────────────────────► 拒绝该频道；不比较、不写 pending
        ▼是
 WaveformConfigSnapshotComparator.compare(local, remote)
        │
   ┌────┴───────────────┐
   ▼                    ▼
 等价                  不同
   │                    │
   ▼                    ├─ 编辑中且本地已保存：丢弃旧远端结果
 记录已检查              ├─ 编辑中：记录 deferred remote snapshot
                        └─ 未编辑：写入 pending remote snapshot
                                             │（本地波形、槽位不变）
                                             ▼
                       控制器页可展示时提供“使用云端 / 保留本地”
```

- 触发时机：
    - 应用根节点常驻 Launcher；登录成功、账号切换、重新建立会话且用户库就绪后，先等待初始化成功，再执行一次后台检查。
    - 同一会话 generation 内并发调用会合并；不会周期性轮询，也不会因网络恢复重新 GET。
    - 网络恢复、控制器页面进入、以及本地保存后，触发的是“待上传本地配置”的重试，**不会重新拉取远端**。
    - 控制器页首次展示、同步状态变化、或遮挡弹窗关闭后，会检查是否有“待处理远端快照”；有才展示“常用配置更新”弹窗。
    - 编辑波形期间，远端检查结果只暂存，不弹窗；若用户在编辑期间成功保存该频道，本地保存优先，之前的远端待处理记录会被丢弃。
    - 待处理远端配置只在控制页前台、当前路由可见、未编辑、未显示设备选择/搜索界面且未处理其他远端操作时弹窗；暂时不能展示时不会丢弃，条件恢复后再次尝试。

**A2. 用户选择与应用**

- 用户在弹窗选择：
    - “保留当前配置”
        - 以当前数据库中的最新频道快照入本地上传队列。
        - 立即尝试 POST。
        - POST 当前而非弹窗出现时的本地快照。
        - 上传完成只会清除对应 revision/hash 的 outbox；网络失败、离线或服务端失败会保留 outbox，等待后续重试。
    - “使用云端”
        - 再次 GET 用户所选频道，而不直接使用旧弹窗快照。
        - 再次经过 Fetcher、Normalizer、内容/集合/槽位校验和本地 guard 校验；新响应非法时不覆盖本地。
        - 在同一事务内核对本地 hash + revision 未变化后才应用；若本地已改变，保留本地、将远端继续标记待处理，并为本地生成待上传任务。
        - 某个频道失败不会影响另一个频道，页面显示现有的“配置同步失败”Toast。

<br>

**A3. Repository 应用边界**

系统会对用户选择的每个频道重新 GET 最新快照；重新拉取、规整/校验失败，或本地 `hash + revision` 已在弹窗打开后改变时，都不会覆盖本地。只有候选快照有效且 guard 仍一致时，Repository 才在该频道的一笔事务中应用。

```text
用户在弹窗选择“使用云端”（按所选频道分别执行）
    │
    ▼
重新 GET 最新远端配置 → Fetcher / Normalizer / 共用校验
    │失败（网络、全空、字段、内容、集合或槽位非法）
    ├─────────────────────────────► 记录同步失败，保留本地
    │成功
    ▼
同一事务内核对弹窗时的本地 hash + revision
    │已变化
    ├─────────────────────────────► 不覆盖；远端继续待处理，本地入 outbox
    │一致
    ▼
Repository 按 key/名称关联 custom、仅按本地 officialKey 关联官方行
    │（不覆盖官方目录内容）
    ▼
替换该频道的 favorite_slots → 清除待处理远端快照 → 提交事务
    │
    └─ 任一校验或写入失败：本频道整体回滚；另一频道不受影响
```

远端候选在写入前遵循以下边界：

- Fetcher 拒绝无法解码、超过 12 项、整频道全空、非法 `kind` 或时间字段的响应；不足 12 项时补为后续空槽。
- Normalizer 要求非空槽位的 key 模式一致：要么全部有 `waveformKey`，要么全部无；完整 key 的官方项必须能按当前频道的本地官方 `waveformKey` 解析，custom 不得冒用本地官方 key；历史无 key 模式才允许按官方名称兼容解析。
- 内容、集合和槽位校验会拒绝不可播放 custom、重复 custom key/规范化名称，以及同一波形重复占用多个槽位等候选。校验失败不会写 pending 或进入应用事务。
- 官方槽位始终只引用已初始化的本地官方行，远端配置不能覆盖 Authority 的内容。custom 的实际原地更新、新建或替换由 Repository 在频道事务内完成；数据库约束仍是最终兜底。
- 两个频道的 GET、校验、pending 和应用彼此独立：一个频道失败不会回滚另一个频道已经提交的应用。


<br>

**B. 波形同步** 当前已接入的网络同步只处理用户配置，不同步非常用槽的自定义波形，官方槽位只能引用本地已有的官方 key，不能覆盖官方内容。
- 代码预留了经校验的官方目录 `upsert` / `delete` 应用入口，但当前尚未连接独立远端目录接口。
    - `OfficialWaveformSyncService` / `OfficialWaveformChange.upsert/delete` 是未来已校验官方目录接口的本地应用入口：upsert 按 key 原地更新或新建、delete 会先清理其槽位。
    - 同一 key 不允许改频道。

远端官方目录与用户配置使用独立接口和模型。远端官方目录响应至少需要 `catalogRevision` 或 `catalogHash`、完整/增量变更列表、稳定官方 `waveformKey`、频道、内容版本、波形参数和关键帧；用户配置响应的槽位和自定义波形也使用 `waveformKey`。网络层完成鉴权、签名/完整性及 schema 校验后，才调用对应服务。

- 比较 revision/hash；未变化直接结束。
- 在一个事务内按 `waveform_key` 原地 `upsert`，保留已有行 ID；禁止同 key 改频道。
- 对远端明确 `delete` 的 key，删除该波形及其槽位引用；随后按既定规则补默认槽位。
- 写入新的 catalog 元数据；网络或校验失败时不改当前目录、不影响控制器可用性。

最终优先级应明确为：**有已验证远端目录时使用远端；无远端目录或离线时保留上次成功缓存；只有新用户/缓存为空时使用 bundled。** bundled 内容更新只能作为应用升级时的 fallback 更新来源，不能无条件覆盖已验证的远端目录。


<br>
<br>

### 1.6 波形选择、强度和蓝牙播放

#### 1.6.1 无连接记录页面

“无连接记录”指当前账号的 `connectedControllerProductsProvider` 为空。它是控制器入口的**首次连接页**，不是某个产品内容中设备暂时断开的状态：入口不会构建产品容器，也不会显示常用波形、强度控制或控制器配置失败/重置 UI。

```text
进入控制器路由
        │
        ▼
ControllerEntryScreen
        │
        ▼
connectedControllerProductsProvider
        │
        ▼
AsyncValue<List<ControllerProduct>>
        │
        ├─ loading / error ──────────────► 加载占位
        │
        └─ data(products)
              │
              ├─ products.isNotEmpty ────► ControllerScreen
              │                            （ONE 进入 1.6.2 主页加载）
              │
              └─ products.isEmpty
                                      │
                                      ▼
                         FirstConnectionScreen（首次连接页）
                           ├─ 无已配对设备插图与连接前说明
                           ├─ 蓝牙设置入口
                           ├─ “开始连接设备”
                           └─ 购买入口
                                      │
                                      ▼
              ControllerConnectionFlowController.startScan()
                                      │
          ┌───────────────────────────┴─────────────────────────┐
          ▼                                                     ▼
   搜索 / 单设备自动连接                              多设备列表，用户选择连接
          │                                                     │
          └───────────────────────────┬─────────────────────────┘
                                      ▼
                    成功：写入已识别产品历史并发布读取刷新
                                      │
                                      ▼
                    ControllerEntryScreen 改为 ControllerScreen
```

**首次连接页行为**

- 初始内容展示“暂无已配对设备，快快添加吧～”、连接前检查说明、打开系统蓝牙设置入口、`开始连接设备` 按钮和购买入口。
- 用户点击“开始连接设备”后，页面使用同一个 `ControllerConnectionFlowController` 启动扫描，并以动画切换到搜索内容。搜索中显示“设备搜索中…”，多个设备时显示可选择的设备列表；发现单个设备的短暂窗口结束后自动发起连接。
- 搜索失败或连接失败只显示 Toast 并留在首次连接页；返回操作会停止正在进行的扫描/设备选择，再离开路由。蓝牙设置和购买链接失败也以 Toast 告知，不影响会话或用户库。
- 连接成功时，连接流仍会在当前会话中保存 `DeviceBinding`，但入口切换依据是已识别产品历史写入后发布的读取刷新；入口随后从 `FirstConnectionScreen` 切换到 `ControllerScreen`。从这一步起，ONE 内容才执行 **1.6.2 控制器主页加载** 的初始化、候选读取和控制器功能。
- 当前入口以本地产品历史集合是否为空作为是否进入首次连接页的判据。Provider 仍在 loading/error 时仅展示加载占位，不把读取错误误判为“从未连接”；账号切换或登出后旧会话的扫描/连接回调必须因 lease 失效而被丢弃，新的账号重新走自己的入口判定。

**页面外壳：`ControllerPageShell`。** 首次连接页与已有产品后的“新增设备”页必须共享相同的页面坐标系：主题 scope、浅色状态栏图标、控制器背景、`SafeArea`、标题栏和标题栏以下的 `Expanded` 内容区。`ControllerPageShell` 只拥有这些外框，不拥有产品集合、分页状态、扫描状态或业务 Provider；调用方通过 `body` 放入首次连接内容或产品 `PageView`，通过可选 `bodyOverlay` 放入仅产品页需要的覆盖层。

```text
ControllerPageShell
├── AppearanceScope.controller
├── AnnotatedRegion<SystemUiOverlayStyle>
├── Scaffold + ControllerPageBackground
└── SafeArea + Column
    ├── OmaoAppBar
    └── Expanded
        ├── body
        └── bodyOverlay（可选，例如产品分页指示器）
```

- `FirstConnectionScreen` 使用 `body: ControllerConnectDevicePage`，不传 `bodyOverlay`。
- `ControllerScreen` 使用 `body: PageView`，分页指示器作为 `bodyOverlay`；指示器若会遮挡业务内容，产品页自身必须预留底部安全空间，Shell 不猜测具体 overlay 高度。
- Shell 的返回事件仅透传 `onBack`；首次连接页仍可在自己的回调中停止扫描，产品页仍可保留普通返回行为。
- Shell 不负责接入阶段的行为变化；两个页面仅将原有的重复视觉外壳收敛到 Shell，扫描、分页和产品状态仍由各自页面维护。

<br>
<br>

#### 1.6.2 控制器主页加载

`ControllerProductPage` 的主页加载分为“让用户库达到可读状态”和“构造可播放候选”两段。蓝牙设备卡片、Android 悬浮控制入口、扫描与连接流独立显示；波形控制卡片只有在第二段成功后才显示。悬浮入口由当前产品连接和全局悬浮控制状态驱动，候选加载、失败或重试不会将其移到页面底部或重置全局开关。因此远端常用配置检查、蓝牙连接或播放失败不会作为主页配置加载失败处理。

```text
进入 ControllerProductPage
        │
        ▼
controllerCatalogInitializationProvider
（仅消费 1.3 初始化流程的 ControllerCatalogInitializationResult）
        │
        ├─ loading ───────────────────────► 波形区域空白占位
        ├─ Provider error ─────────────────► 用户库恢复提示
        │
        └─ data(result)
              │
              ├─ Stale ───────────────────► 静默空白占位
              ├─ Failed ──────────────────► 按恢复策略显示重试 / 重置 / 用户库恢复
              │
              └─ Succeeded
                 或 readRefreshPublicationFailed
                        │
                        ▼
             controllerPresetCandidatesProvider
                |
                └─ waveformsProvider + favoriteSlotsProvider
                        │（当前已提交用户库状态）
                        │
              ┌─────────┼───────────────────────────┐
              ▼         ▼                           ▼
           loading     error                       data(candidates)
           空白占位    重新加载 / 重置                 │
                                                     ▼
                                      ControllerStateNotifier 同步当前选择
                                                     │
                                                     ▼
                                      ControllerProductPage 渲染摇摆、震动卡片
```

**加载中与成功状态**

- 初始化或候选读取仍在进行时，波形区域保持空白占位；不会先用未经初始化的 Repository 数据构造卡片。
- `controllerPresetCandidatesProvider` 是主页和共鸣预设面板共用的选择读模型：它在初始化成功后读取 `waveformsProvider`、`favoriteSlotsProvider`，再调用 `FavoriteSlotPresetResolver.resolve(waveforms, slots)` 构造 `ControllerPresetCandidates`。Resolver 仅解析可播放的同频道“槽位 + 波形”配对，过滤缺失引用、跨频道、内容异常和重复引用；它不补空位、不压缩位置，也不重新生成默认布局。主页按 `ResolvedFavoriteSlotPreset` 保留的 `page/index` 显示槽位。
- `ControllerStateNotifier` 是共享的内存选择/播放状态：每个频道最多一个选中波形。候选刷新后，仍在本频道候选中的选中项替换为最新波形内容；已移除或已无效则回退到该频道按槽位顺序的第一个候选；该频道无候选时清空该频道选择与强度。它不把选中项持久化到用户库。
- 强度控件是否可操作还取决于蓝牙连接和剧情模式；这属于控制/播放状态，不影响候选的加载结果。

**失败与恢复**

| 情况 | 主页行为 | 可见操作 |
| --- | --- | --- |
| `authorityUnavailable` 或 `invalidAuthority` | 显示“控制器官方目录暂不可用” | 仅“重试”；重置仍依赖同一份有效 Authority，不能解决此问题。 |
| `configurationRepairFailed` | 显示“控制器配置修复失败” | 首次显示“重试”；该次重试仍失败后，额外显示“重置控制器配置”。 |
| `userStorageUnavailable`、未知初始化异常或用户库基础设施错误 | 显示“用户数据暂不可用，请重新登录或稍后重试” | 不提供控制器局部重置；应进入更高层的用户库恢复流程。 |
| `readRefreshPublicationFailed` | 已提交的配置仍可读取 | 不显示初始化失败；页面仅失效 `waveformsProvider`、`favoriteSlotsProvider` 和候选 Provider 后重新读取，绝不重复初始化事务或重置。 |
| 候选 Provider 的波形/槽位读取或映射失败 | 显示“重新加载” | 首次重新读取三个读取 Provider；该次仍失败后显示同一套“重置控制器配置”二次确认入口。 |
| `Stale` | 空白占位 | 静默等待当前账号的新 Provider 实例；不提示、不重置。 |

局部重置必须经过二次确认，并使用当时的会话 lease 与 storage epoch；确认框等待期间发生账号切换或退出时直接丢弃操作。重置只在用户库仍能正常读写、但控制器配置无法通过普通修复恢复时使用；它会重建控制器配置，不是数据库文件损坏、迁移失败、磁盘满或只读的恢复手段。

**提交后的重新读取与后台同步**

任何控制器配置事务成功提交后，由写入协调器发布 `ControllerConfigurationReadRefresh`。主页不直接监听 revision，而是通过 `waveformsProvider`、`favoriteSlotsProvider` 和 `controllerPresetCandidatesProvider` 自动重读当前用户库；这不会再次执行目录初始化，也不会重新拉取远端配置。

初始化成功后，`WaveformConfigSyncLauncher` 才可在后台启动远端常用配置检查与 durable outbox 上传。远端检查不阻塞主页候选加载；若发现待处理远端快照，`ControllerProductPage` 仅在页面前台、路由可见、未编辑且未被设备选择/搜索等交互遮挡时再展示同步选择弹窗。网络失败保留本地健康配置和 outbox，不把主页改为加载失败。

<br>
<br>

#### 1.6.3 安卓悬浮窗

Android 悬浮窗提供产品的预设强度调节入口。整个应用只有一个悬浮控制会话，首次显示当前已连接、受支持的产品；本次窗口开始显示后，新增连接补入区块，已展示产品断连则保留区块并显示连接状态。从 ONE 或 MIO 卡片开启所得内容一致。流程由 `backgroundDeviceControlProvider` 统一编排，组件状态、桥接协议和会话隔离见 [2.15 后台悬浮控制协调器](#215-后台悬浮控制协调器-backgrounddevicecontrolprovider)。

**入口与开启流程**

ONE / MIO 产品卡片下方展示“悬浮控制”入口。入口是否可用由所在产品的当前连接状态决定，不使用历史连接记录或另一产品的连接替代判断；已连接产品的入口展示同一全局开关状态。

```text
点击产品卡片下方的“悬浮控制”入口
        │
        ▼
检查入口对应产品的当前连接
        ├─ 未连接 ─────────────────────► 提示“当前产品未连接”
        └─ 已连接
             │
             ▼
     backgroundDeviceControlProvider
        ├─ 已开启 ─────────────────────► 关闭本次悬浮控制
        ├─ 授权等待 / 开启 / 关闭中 ────► 按当前阶段处理，避免重复操作
        └─ 未开启 ──► 校验开启前置条件，不可用则反馈具体原因
             │
             ▼
       检查系统悬浮窗权限
        ├─ 无权限 ──► 展示说明 ──► 用户确认后打开系统设置
        │                            │
        │                            ▼
        │                    返回后重新校验权限、账号、
        │                    等待授权状态和入口产品连接会话
        │                            │
        └─ 已授权 ◄──────────────────┘ 校验通过
             │
             ▼
   读取全部已连接产品、能力和 Controller 状态
             │
             ▼
     构造完整面板快照，显示原生悬浮窗
        ├─ 失败 / 开启已取消 ──────────► 关闭并清理浮窗，恢复关闭状态
        └─ 附着成功且账号、开启代次及阶段仍有效
             │
             ▼
   立即补同步最新产品状态，activating 期间持续同步
             │
             ▼
       应用退到后台，入口同步为开启
             │
             ▼
   持续同步产品连接、控制状态和原生操作结果
```

- 用户取消授权或返回后仍未授权时，清除等待授权状态，不显示窗口、不退后台。
- 权限说明对应 `awaitingPermissionConfirmation`，打开系统设置和等待返回对应 `awaitingSystemPermission`。确认说明后先切换阶段再跳转设置，设置返回或 UI 重建不重复展示说明；同一账号及开启代次的说明请求只消费一次。
- 授权期间发起产品断开、连接会话被替换或账号变化，本次开启失效；不能自动改为由另一产品完成开启。
- 授权通知与应用恢复通知归并处理；显示成功后才退后台，失败则关闭并清理浮窗。全局只管理一个窗口，开启和关闭串行执行。
- 首帧快照发出后记录产品变化，窗口附着成功后立即补同步最新状态，不等进入 `on`。开始显示后的断连只更新对应区块的连接状态和操作资格，不因入口产品或全部产品断开而取消开启。
- 开启成功后，入口来源不再参与窗口内容和生命周期判断。打开窗口不改变当前预设、强度或设备输出授权。

<br>

**面板操作与状态回传**

- 仅 ONE 连接时展示摇摆、震动两个通道；仅 MIO 连接时展示单路震动；双产品连接时展示两个独立产品控制区，实际通道还须符合设备能力。
- 每个产品区块沿用 OMAO-ONE 单产品面板尺寸；已连接且能力确认后，ONE 展示两个通道按键，MIO 仅展示一个居中的“吮吸”按键。离线、连接过渡或能力无法确认时只保留区块和状态，不显示通道按键。双产品按 ONE 在上、MIO 在下纵向排列，两个区块宽高相同，具体尺寸与操作区域见 [7.7 Android 悬浮控制面板](#77-android-悬浮控制面板)。
- 用户点击浮标展开面板，通过 `关 / 弱 / 中 / 强` 四档调节当前预设强度，对应 `0 / 33 / 66 / 100`。展开、收起和拖动只改变窗口表现，悬浮窗不提供预设切换。
- 档位点击采用同通道同步互斥：发出一次目标强度后立即禁止该通道重复点击，待此次 Flutter 目标状态同步回执完成后恢复，不累计或排队点击。其他通道及“打开 App”保持可操作，具体回执与超时规则见 9.3.3。
- 原生将账号代际、开启代次、产品、精确设备连接、通道和强度发送给 Flutter。协调器仅在悬浮控制开启时校验账号、开启代次及连接，将操作交给对应产品的 Controller 状态和预设输出链路；关闭期间或旧账号、旧开启代次、旧连接的操作直接丢弃。
- 强度状态按产品更新；输出申请范围、逐设备仲裁和停止规则与 [1.6.4 波形与强度操作](#164-波形与强度操作) 一致。悬浮入口不自行持有 grant，也不绕过 Device 直接发送 BLE。
- 用户操作先由共享 Controller 状态立即更新目标强度，Controller UI、Resonance 和浮窗同步展示目标档位，授权与输出在后台执行。正常链路不要求用户等待授权后才看到档位变化；明确拒绝或失败时，由共享 Controller 状态统一修正强度并反馈原因，各入口同步收敛，原生不自行猜测回滚值。

<br>

**连接变化与结束流程**

| 事件 | 整体流程 |
| --- | --- |
| 新增产品连接 | 开启中的面板增加该产品控制区，展示当前控制状态，不自动启动输出 |
| 某个产品断开或处于连接 / 断开过渡 | 保留已展示区块，显示未连接 / 已断开、连接中或断开中；禁用该产品控制并立即拒绝旧连接操作，其他产品继续可用 |
| 最后一个产品断开 | 窗口及已展示区块均保留，各产品显示连接状态并禁用控制；设备输出由 Controller / Device 清理 |
| 产品重连 | 在同一产品区块绑定新连接会话，不恢复旧强度、不自动启动输出；窗口已由用户关闭时，重连不自动重新开启 |
| 切换卡片、跳转页面或入口页销毁 | 保持悬浮会话，不切换控制目标、不关闭窗口 |
| 用户关闭开关或返回 App | 关闭窗口并同步入口状态，保留设备当前强度；再次使用必须手动开启，不自动恢复。权限返回和本次开启产生的生命周期过渡按开启流程处理 |
| 权限撤销或窗口失效 | 拒绝原生操作并将悬浮控制收敛为关闭，不把隐藏窗口等同于设备停止 |
| 退出登录或切换账号 | 先使窗口和回调资格失效，再执行账号会话的设备安全停止、断连及清理；窗口清理失败不阻断设备清理 |

<br>
<br>

#### 1.6.4 波形与强度操作

主页的“选波形”和“调强度”是两类独立操作：前者只改变共享内存中的播放目标，后者才尝试取得预设输出模式并驱动实际输出。两者都不修改波形内容、常用槽位、设备绑定、同步 state 或 outbox。

下列双通道示例描述 ONE；MIO 使用自身单路候选和 `setStrength`，两者通过共享预设协调器遵循相同的逐设备授权及停止规则。

```text
用户点击某频道的非空常用槽位
        │
        ▼
ControllerProductPage 从 ControllerPresetCandidates
按 page + index 找到 ResolvedFavoriteSlotPreset
        │
        ▼
ControllerStateNotifier.selectSwingWaveform()
或 selectVibrationWaveform()
        │
        ▼
更新 ControllerUiState 的当前选中波形
        │
        ▼
WaveformPlayerService.update(...)
        │
        └─ 当前强度均为 0：不形成实际输出

用户拖动某频道强度（关 / 弱 / 中 / 强 = 0 / 33 / 66 / 100）
        │
        ├─ 未连接 ───────────────────────► 保持禁用，提示“请先连接设备”
        │
        └─ 已连接
              │
              ▼
ControllerStateNotifier.setSwingIntensity()
或 setVibrationIntensity()
              │
              ▼
立即写入共享目标强度，同步 Controller UI / Resonance / 浮窗
              │
              ▼
后台按精确 target 执行授权、交接及输出
              │
       ┌──────┴────────────────────┐
       ▼                           ▼
明确拒绝 / 失败                 匹配 grant 有效
共享状态统一修正目标强度            │
各入口同步并反馈原因                ▼
                         WaveformPlayerService.update(...)
                                   │
                                   ▼
                 逻辑帧 → grant.output.submit() → Device 输出适配 → BLE
```

<br>

**波形选择**

- 页面仅允许点击 `controllerPresetCandidatesProvider` 输出的 `ResolvedFavoriteSlotPreset`。空位、已被 Resolver 过滤的失效引用和跨频道波形没有可选择目标；点击有效槽位时，按频道调用 `ControllerStateNotifier.selectSwingWaveform` 或 `selectVibrationWaveform`。
- 选择只更新 `ControllerUiState` 中该频道的内存选中项，并把完整的当前“摇摆 + 震动 + 强度”组合交给 `WaveformPlayerService`。它不写用户库、不发布读取刷新、不上传远端，也不改变常用槽布局。
- 选择新波形时如果该频道已有非零强度，播放器改用新波形继续输出；如果强度为零，则只更新页面选中态，不登记实际播放活动。候选刷新使当前选择失效时，由 `ControllerStateNotifier` 回退到该频道第一个候选或清空选择与强度，规则见 2.7.1。

<br>

**强度与输出模式**

- 两个频道的 UI 档位固定为 `关 / 弱 / 中 / 强`，对应强度 `0 / 33 / 66 / 100`。页面只传递目标强度；`WaveformPlayerService` 计算关键帧插值与缩放后的逻辑通道值，经当前有效 grant 提交给 Device，产品协议映射与底层发送由 Device / BLE 完成。
- 产品全部通道强度为 0 时停止该产品的定时生产，由预设协调器按共享意图结束及释放规则处理输出；UI 不直接释放底层信号源。
- 强度控件仅在**设备已连接**时可用。禁用交互只展示“请先连接设备”，不修改 Controller 意图或播放器；连续点击提示会去重。页面不得读取当前 `activeOwner`、Story 状态或任何仲裁优先级来决定是否允许用户发起 preset 申请。
- 可用时，页面经 `ControllerStateNotifier.setSwingIntensity` / `setVibrationIntensity` 更新预设意图。正强度由预设协调器按当前 exact session 提交 `DeviceOutputOwner.preset` 申请；页面与 Notifier 不预测或等待仲裁结果。只有该申请获批且对应 grant 仍有效时，播放器才输出。
- 交互采用“即时更新、失败收敛”：`intensity` 表示用户当前设定的目标强度，操作后立即更新并同步所有入口；`controlStatus` 独立表达异步执行状态。正常授权过程不阻塞滑杆 / 档位反馈，不为每次操作强制显示加载或弹窗；等待明显变长时才由统一 UI 策略展示处理中。
- 明确拒绝、不可用、失权或提交失败时，由共享预设协调器先修正目标强度和控制结果，再由投影同步各入口。当前 Controller 已无有效输出授权时，对应产品通道强度收敛为 0；仍有有效 grant 时按与该 grant 一致的可继续执行状态收敛，不能无条件恢复旧滑块值或旧输出。
- 收敛覆盖首次申请 `requesting → rejected / unavailable`，不能仅处理 `granted → preempted / unavailable`。临时授权等待不等于失败；旧请求结果须核对共享控制意图及精确 target，不得清零或回滚后续有效操作。
- Story、resonance 或其他来源当前持有输出权时，Controller 仍允许用户提交 preset 申请；是否授权、等待交接或拒绝完全由 Device 决定。Controller 只将自己申请的 `requesting`、`granted`、`rejected`、`unavailable` 或 `preempted` 来源状态投影给 UI，不能据其他 owner 的身份阻止操作。
- 从已连接变为断开时，连接流、`ControllerStateNotifier` 与预设输出协调器会清零两频道强度、停止播放器并关闭预设输出；已选波形仍是内存选择，重新连接后用户必须再次主动调高强度，旧输出不会自动恢复。

- 播放器每 200 ms 取一次波形值。它以经过时间对 `durationMs` 取模实现循环播放，在相邻关键帧间线性插值；无关键帧时使用 50，只有一个关键帧时使用该固定值。
- 关键帧原始强度先归一化：`≤7` 为 0，`8–15` 提升为最小可运行强度 15，其他值限制在 0–100。随后结合用户选择的三档强度缩放为逻辑帧，通过有效 grant 提交，由 Device 输出适配器按已确认设备能力完成协议映射。
    - 关键帧限幅
    $$
        n(x)=
        \begin{cases}
        0,& x \le 7\ \\
        15,& 8 \le x \le 15\ \\
        \min(100,\max(0,x)),& x \ge 16
        \end{cases}
    $$

    - 波形变换公式
    $$
    f(x,i)= \begin{cases} 0, & n(x)=0 \text{ 或 } i=0 \\
    \operatorname{round}(15+0.53(n(x)-15)), &  i = \text{（弱）} \\
    \operatorname{round}(15+0.76(n(x)-15)), & i = \text{（中）} \\
    n(x), & i = \text{（强）} \end{cases}
    $$

- 用户必须先连接对应产品才能发起控制；该产品断开时清零其通道强度、停止播放器，并结算进行中的使用记录。剧情等来源持有输出权时仍允许用户提交 preset 申请，是否等待或拒绝由 Device 仲裁决定，UI 展示申请结果。Android 悬浮控制还需系统悬浮窗权限，关闭已开启的浮窗不要求设备具备输出授权。

<br>

**多设备预设授权与停止规则**

- Controller 的预设协调器负责多产品输出编排，ONE / MIO 的产品输出组件分别持有本产品 session 的 grant 与播放器；一次“开启/修改预设强度”的用户动作通过共享 scope 同步读取全部 `ready && outputAvailable` session，并逐个以 `DeviceOutputOwner.preset` 申请授权。每个申请由 Device 的逐 target Policy 决定，Controller 不假设全体原子成功，也不绕过被拒绝的 target。
- UI 仍按 ONE/MIO 分产品维护选中波形与强度，但授权范围不再等于触发操作的产品。对于每一台已获 grant 的设备，播放器按其 confirmed Profile 投影帧：用户已开启的产品/频道按波形计算值输出；未开启的产品或通道明确输出 `0`。因此用户仅开启 ONE 时，MIO 也处于 `preset` 的业务范围但只收到关闭帧，不能保留 Resonance 或旧 Controller 帧；反向同理。
- 从 `resonance` 切换到 `preset` 时，Controller 对全部目标分别申请，且只在该 target 的新 `preset` grant 已签发后发送对应帧。旧 owner 的停止与交接由每个 target 的 Policy 完成；Controller 不拿 ONE 的 grant 为 MIO 写入，也不因某个 target 的交接失败而向它回放缓存强度。
- 任一 target 的 grant 被撤销、释放、变为 unavailable，或一次提交返回拒绝时，Controller 立即清除该产品输出组件持有的 grant，解绑该 target 的 `WaveformPlayerService` 输出并清除该 target 的活动播放登记。之后页面返回、产品切换、Provider 重建、重新 ready 或模式 reconciliation 都不得以保留的滑块值自动重建授权或恢复正强度；只有新的用户强度操作才可重新按当时全部 session 申请。

<br>

**请求句柄的单一所有权** 

`PresetControlState` 协调器是 Controller 预设来源中唯一持有和取消输出申请句柄的组件。页面只提交用户操作和订阅状态，不直接持有、取消或在 dispose 时清理共享申请；页面切换、重建和多个入口订阅均不结束预设意图。协调器只在当前意图明确结束、被替代或对应 target 失效时取消等待，并在已获批时释放对应 grant。

- 异步回调必须捕获 `requestId`、exact target 和意图代次；取消或清理前须确认它们仍对应协调器当前要结束的预设意图，迟到的旧回调不得取消新请求或释放新 grant。
- 同一申请出现多个底层句柄时，它们仍属于同一预设协调器；取消作用于同一 Device 申请。Device 只保证按请求身份幂等取消，不推断页面所有权，页面订阅数量不决定输出生命周期。

<br>

**与配置编辑的边界**

- 选波形/调强度不是“编辑常用配置”：它不进入 `WaveformMutationCoordinator`、`ControllerRepository` 或用户库写队列。添加、删除、替换、重排常用槽位另走 1.7 的保存事务。
- `WaveformPlaybackRegistry` 只在 `WaveformPlayerService` 真实输出时登记活动波形，供后续槽位或波形编辑的保护逻辑读取；它不把“页面已选中”当作播放事实。

<br>
<br>

### 1.7 常用波形配置

常用波形配置不负责创建、编辑或删除波形内容。编辑页、远端应用和初始化修复最终都使用 `FavoriteSlotPlan`，但只有用户编辑路径会将用户的点击转为编辑命令。

**槽位通用规则**

- 每频道最多 12 格（3 页 × 每页 4 格）；每页有内容的位置从 `0` 起连续。
- 同一 `waveformId` 在全部常用槽位中只能出现一次，不能跨频道重复引用。
- 用户删除最后一个有效常用槽位时拒绝该编辑；初始化/远端修复的空频道规则另由其显式策略决定，不能复用为普通编辑的“清空”。
- 常用槽只能引用当前可用、频道匹配的波形。
- 常用槽保存时，对 request 中**实际改写的每个频道最终计划**，必须继续引用该频道 `WaveformPlaybackRegistry` 中的每一条具名活动播放波形。只有 `waveformKey` 的活动会在比较前解析为当前库的 `waveformId`；无身份、强度为零或未实际输出的记录不参与该规则。request 未包含的频道不被本次保存改写，也不参与检查。

**常用槽配置链路**

```text
EditWaveformsMainScreen（UI Widget）
  │ 订阅候选 / 草稿；转发添加、删除、替换、保存、取消
  │
  ├── 进入页面：读取 Provider
  │     waveformsProvider + favoriteSlotsProvider 初始化
  │                  │
  │                  ▼
  │     FavoriteSlotConfigurationEditor（页面级内存状态）
  │       │
  │       └─ 仅发布内存草稿 / rejection；不读写 DAO、不建 outbox
  │
  └── 点击保存：提交 Editor 的双频道草稿
                    │
                    ▼
      WaveformMutationCoordinator.commitFavoriteSlotConfiguration(request)
                    │
                    ▼
      读取 WaveformPlaybackRegistry 的具名活动播放记录
      校验它们仍被各自被改写频道的最终 FavoriteSlotPlan 引用
                    │
          ┌─────────┴──────────┐
          ▼                    ▼
        不满足                满足
   返回 blocked，保留草稿       │
                               ▼
                 ControllerRepository.commitFavoriteSlotConfiguration(request)
                               │
                               ▼
                 UserDatabaseWriteCoordinator（本进程普通写入串行化）
                               │
                               ▼
                 单个用户库 SQLite 写事务
                   ├─ 重读 Waveform + Keyframe + FavoriteSlot + 同步状态
                   ├─ WaveformContentValidator / FavoriteSlotNormalizer / FavoriteSlotValidator 最终复核
                   ├─ FavoriteSlotPlanApplier 写入有变化的槽位
                   └─ 同事务写 snapshot/hash、local revision、outbox，并清理失效 remote pending
                               │
                     ┌─────────┴──────────┐
                     ▼                    ▼
                   失败：全部回滚       成功：提交后发布读取刷新
                                            │
                                            ▼
                             WaveformConfigSyncCoordinator 后台发送 durable outbox
                             （网络失败保留 outbox，不回滚本地提交）
```

草稿阶段只有页面级内存状态；保存阶段进入上述用户库写队列与 SQLite 事务。写入协调器防止同一 App 进程内的普通写操作交错，SQLite 写事务保证关联的波形、关键帧、槽位和同步状态不会以半完成状态提交。

**已提交数据的页面读取刷新。** 页面不直接订阅或发布 `ControllerConfigurationReadRefresh`；它只订阅实际数据 Provider。任一控制器配置事务提交后，刷新 revision 使这些 Provider 从当前用户库重读，而不是重新初始化目录、重复写库或重新请求远端配置。

```text
外部或当前页面的控制器配置事务提交
              │
              ▼
ControllerConfigurationReadRefresh.publishCommittedChange()
              │
              ▼
waveformsProvider + favoriteSlotsProvider 失效并重新读库
              │
              ▼
EditWaveformsMainScreen 收到最新 Waveform / FavoriteSlot 集合
              │
              ▼
比较最新集合与上次交给 Editor 的集合
              │
     ┌────────┴────────────────────────────┐
     ▼                                     ▼
草稿未修改                              草稿已修改
     │                                     │
     ▼                                     ▼
FavoriteSlotConfigurationEditor         refreshCandidates(waveforms)
initialize(新的 waveforms + slots)          │
     │                                      ├─ 保留用户的槽位草稿、页签和页面视觉状态
     ▼                                      ├─ 重算可选波形及内容诊断
页面改为已提交的新布局和候选                  └─ 标记已不可引用的草稿波形；禁止构建提交请求
```

“草稿已修改”分支绝不能用数据库的最新槽位静默覆盖用户正在编辑的布局；最终保存仍会在事务内重读并复核，避免过期草稿覆盖外部提交。

<br>
<br>

#### 1.7.1 进入配置页面：建立候选与草稿

“配置常用波形”页面由页面级 `FavoriteSlotConfigurationEditor`（Notifier/应用服务）维护摇摆、震动两份内存草稿。进入页面时，它等待已经通过初始化屏障的 `waveformsProvider`、`favoriteSlotsProvider`；读取完成后，对当前波形逐行执行 `WaveformContentValidator(persistedAudit)`。只有内容合法、属于当前频道的波形才转换为 `FavoriteSlotEligibleWaveform` 并展示给用户。初始化已负责清理历史坏行；这里是普通编辑入口的防御性复用，不允许将内容异常的行重新加入常用槽。

```text
进入“配置常用波形”页面
          │
          ▼
等待初始化成功后的 waveformsProvider / favoriteSlotsProvider
          │
          ▼
对读取到的每个 Waveform 执行 WaveformContentValidator(persistedAudit)
          │
          ▼
FavoriteSlotNormalizer 建立双频道 FavoriteSlotEligibleWaveform 集合
以及双频道初始槽位草稿
          │
          ▼
显示编辑页面
```

切换标签页不丢失另一频道草稿；取消或返回只丢弃草稿，不写用户库。此阶段只在进入页面、页面重新加载，或波形内容在编辑期间已发生变化时重建候选集合；不因每次槽位点击重新读库或校验全部波形。

编辑页建立草稿时使用 `FavoriteSlotFailWhenEmpty()`：若清理历史失效引用后某频道已空，计划保持 `slots=[] + minimumSlotUnresolved`，表示“待用户补齐”，而不是凭空选择一个波形或在页面入口写入默认槽位。该状态禁止保存，但不禁止后续的合法添加操作。

<br>
<br>

#### 1.7.2 用户操作槽位：只计算内存草稿

页面不自行实现“已添加”“本页已满”“至少一格”或页内压缩等规则。
- 每次添加、替换都先对用户本次要引用的目标 `Waveform` 再次执行 `WaveformContentValidator(persistedAudit)`；内容异常立即提示“波形内容异常，不能加入常用配置”，草稿不变。
- 删除，以及会移走旧引用的替换，在构造编辑命令前须向 `WaveformPlaybackRegistry` 查询该旧波形是否正在实际输出。
  - 命中时立即提示并不改变草稿。
  - 通过后把“当前频道草稿 + 已建立的 `eligibleWaveforms` + 用户编辑命令”转换为 `FavoriteSlotEditRequest`。
- 纯重排不移走引用，直接进入 Normalizer。`FavoriteSlotNormalizer` 产出新草稿 `FavoriteSlotPlan`。

```text
用户点击添加 / 替换
        │
        ▼
WaveformContentValidator(persistedAudit)
        │内容异常
        ├──────────────────────► 显示“不能加入常用配置”；草稿不变
        │通过
        ▼
┌─────────────────────────────────────────────────────────────┐
│ 添加：携带已校验目标波形的编辑命令                              │
│ 删除 / 会移走旧引用的替换：查询 WaveformPlaybackRegistry        │
│   ├─ 正在实际输出 → 显示停止播放提示；草稿不变                  │
│   └─ 未输出 → 继续构造编辑命令                                  │
│ 纯重排：直接使用当前草稿的编辑命令                              │
└─────────────────────────────────────────────────────────────┘
        │
        ▼
FavoriteSlotConfigurationEditor
        │
        ▼
FavoriteSlotNormalizer.plan(FavoriteSlotEditRequest)
        │
┌───────┴────────────────────────────────┐
▼                                        ▼
outcome=applied                    拒绝或无法保证最小槽位
更新内存草稿与页面                 UI 将 rejection 映射为提示；草稿不变
```


`minimumSlotUnresolved` 它只表示该频道暂时没有可提交的槽位，不限制用户继续操作添加槽位，但限制用户在空槽位的情况下保存。
- 若当前草稿为空，用户随后对一个合法、同频道且未配置的候选执行 `Add`，以正常添加进行。
- 页面初始化阶段没有用户选择目标，即使异常情况导致没有槽位也不自动生成该槽位。
- 空草稿上的删除或替换仍返回 `minimumSlotUnresolved`，保存也仍被拒绝，直到每个需要提交的频道至少有一个有效槽位。

Editor 保持纯内存草稿组件。页面只将即时播放保护或 Normalizer 的 `editRejection` / `lastSlotRemovalRejected` 映射为提示文案。若以后开放拖拽重排，应先在 Normalizer 增加对应编辑命令，而不是在 Widget 内重排 `index`。此阶段不写数据库、不生成 outbox、不发布读取刷新；保存时仍必须由 Coordinator 重新查询 Registry，防止草稿操作后播放状态发生变化。

<br>
<br>

#### 1.7.3 点击保存：播放保护、事务内最终复核与原子提交

点击“保存”首先是 `EditWaveformsMainScreen` 的页面提交前检查取得**完整双频道**请求。
- 若任一频道仍为 `minimumSlotUnresolved`、存在不可引用草稿项或其他不可提交计划，Editor 拒绝构建请求；页面显示“请至少添加一个可用波形后再保存”等可恢复提示，保留草稿。
- 页面不得自行过滤 `outcome != applied` 的频道、不得拼出半份请求或空请求后伪装为保存成功。

完整请求建立成功后，页面调用 `WaveformMutationCoordinator.commitFavoriteSlotConfiguration(request)`。
- Coordinator 读取 `WaveformPlaybackRegistry` 的具名活动记录，并确认这些波形仍被其**被本次 request 改写频道的最终槽位计划**引用。
- 不满足时返回 `blocked(waveformPlaying)`，页面保留草稿且不得进入写入队列。

Coordinator 校验和槽位重建计划通过后调用语义化的 `ControllerRepository.commitFavoriteSlotConfiguration(request)`。
- Repository 是普通用户编辑的唯一持久化入口，持有该用户库的 `UserDatabaseWriteCoordinator` 与事务边界。

```text
用户点击保存
          │
          ▼
EditWaveformsMainScreen → Editor.buildCommitRequest()
          │
     ┌────┴─────────────────────────────────────────────┐
     ▼                                                  ▼
任一频道不可提交                                      完整双频道 request
提示并保留草稿；不写库                                    │
                                                        ▼
                                           WaveformMutationCoordinator
读取 WaveformPlaybackRegistry 的具名活动波形
          │
          ▼
活动波形是否仍全部被其被改写频道的最终计划引用？
          │
     ┌────┴───────────────────────────────────────────────────────┐
     ▼                                                            ▼
     否                                                           是
返回 blocked(waveformPlaying)，                             ControllerRepository
保留内存草稿，不写库                                         .commitFavoriteSlotConfiguration(request)
                                                                  │
                                                                  ▼
                                                           用户库写入队列
                                                                  │
                                                                  ▼
                                                    一个 DAO 事务内读取当前槽位、可用波形与同步 state
                                                                   │
                                                                   ▼
                                           对最终被草稿引用的 Waveform
                                           逐个执行 WaveformContentValidator(persistedAudit)
                                                                   │
                                                                   ▼
                                           再次执行 FavoriteSlotNormalizer，合并双频道最终计划
                                                                   │
                                                                   ▼
                                           FavoriteSlotValidator 复核位置、引用、频道及全局重复引用
                                                                   │
                                                     ┌─────────────┴─────────────┐
                                                     ▼                           ▼
                                                  校验失败                      校验通过
                                           不写入，返回可映射失败              FavoriteSlotPlanApplier
                                                                               写入有逻辑变更的频道
                                                                                     │
                                                                                     ▼
                                                                    从最终槽位生成 snapshot/hash，写 local revision、outbox，
                                                                    清除同频道过期 remote pending
                                                                                     │
                                                                                     ▼
                                                                                 提交事务
```

- 播放保护是 Coordinator 的运行时产品规则：它比较“Registry 当前具名活动波形”（Registry 负责管理波形播放）与“请求中包含、且在最终计划实际会被改写”是否有同channel 波形。页面上点击移除时的即时提示仅是交互优化，不能替代保存前检查。
- 事务内必须重新读取并复核，而不能只相信打开编辑页时的草稿；这避免编辑期间其他本地写入、波形删除、波形内容变坏或槽位变更被静默覆盖。若最终被引用波形的内容校验不通过，本次保存拒绝并提示刷新，不在普通编辑保存中擅自删除历史波形。
- `FavoriteSlotPlanApplier` 只执行已经通过最终校验的计划。
- 槽位、该槽位最终配置的 snapshot/hash、`localRevision`、待上传 outbox、以及失效的远端 pending 是同一提交边界：任一步失败则全部回滚。
- 没有逻辑变化的频道不得重写槽位、递增 revision 或新建 outbox。
- 读取刷新只在事务提交成功后发布；随后 `WaveformConfigSyncCoordinator` 仅后台发送 durable outbox。上传成功仅清除对应 `revision + hash` 的 outbox；网络失败保留 outbox，不回滚本地配置。
- 远端 pending/outbox 的持久化属于 Repository；远端 GET、比较、弹窗与后台 POST 属于 `WaveformConfigSyncCoordinator`。编辑 Widget 不直接拼接这些读写步骤。

**与波形内容编辑的边界**

自定义波形的新建、内容编辑和删除属于 **1.8 波形编辑**，不是槽位草稿的一部分；保留“取消常用槽编辑不回滚已经完成的自定义波形内容保存”的产品语义。若已被常用槽引用的 custom 内容发生变化，内容保存完成后也必须通过同一配置提交边界生成该频道的最新快照与 outbox，不能由 UI 另行分步写同步状态。

<br>
<br>

### 1.8 波形编辑

#### 1.8.1 编辑入口与页面职责

`NewWaveformScreen` 是 custom 波形编辑的 UI 容器；`CustomWaveformEditor` 是页面级纯内存草稿组件。编辑页不直接写 DAO、不生成 outbox，也不以 Provider 的最新数据覆盖用户正在输入的草稿。

```text
打开已有 custom
        │
        ▼
入口查询 WaveformPlaybackRegistry 是否可编辑
        │
        ├─ 正在实际输出 ──► 提示并停留在 EditWaveformsMainScreen
        │
        └─ 可编辑 ─────────────────────────────────┐
                                                   ▼
新建 custom ─────────────────────────────► NewWaveformScreen + CustomWaveformEditor
                                                   |                  ├─ 校验 existing.effectiveKind == WaveformKind.custom
                                                   |                  └─ 校验 波形频道与当前编辑频道一致
                                                   │                  
                                                   └─ 编辑命令：只更新内存草稿与即时校验
                                                               │
                                                               ▼
                                                        用户确认保存或删除
                                                               │
                                                               ▼
                                                1.8.3 提交期保护、事务与结果处理
```

<br>
<br>

#### 1.8.2 用户编辑草稿：建立、修改与即时校验

进入页面后，Screen 从 `waveformsProvider` 取得当前频道集合与既有目标（如有），构造 `CustomWaveformEditorSeed` 并初始化 Editor。Editor 持有名称、四页强度、页面启用状态、当前页、候选 `Waveform`、dirty 状态和即时校验结果；它不读取数据库、Registry 或 Repository。

```text
进入 NewWaveformScreen
    │
    ▼
CustomWaveformEditor.initializeNew / initializeExisting(seed)
    │
    ├─ 已有 custom：将持久化关键帧映射为四页草稿
    └─ 新建 custom：建立默认第一页草稿
    │
    ▼
用户改名称 / 改强度点 / 启用或停用页 / 重置页 / 切换页
    │
    ▼
CustomWaveformEditor 内存命令
    │
    ├─ 重建候选 Waveform
    ├─ WaveformContentValidator 即时校验内容
    ├─ WaveformCollectionValidator 即时校验同频道名称、key 与数量关系
    └─ 更新 canSave、dirty 和即时错误提示
    │
    ├─ 校验通过 ──► 保留草稿，可继续编辑或提交
    └─ 校验失败 ──► 保留草稿，显示提示，阻止提交
```

- 草稿操作只改变 EditorState，不读写用户库、不发布读取刷新、不创建 outbox。
- 翻页只改变 `currentPage`，不改变候选波形；停用页不参与候选关键帧和时长生成。第一页始终启用，启用页按顺序拼接为连续时间轴。
- 返回/取消编辑时，页面经确认后丢弃未提交草稿并返回 `EditWaveformsMainScreen`；它不回滚此前已经成功提交的波形编辑。
- 播放中的即时交互限制与提交期 mutation lease 统一由 1.8.3 定义；Editor 本身不读取 `WaveformPlaybackRegistry`。

**草稿业务规则**

- 只有自定义波形可以通过普通编辑器创建或打开编辑；官方波形只能由官方目录同步、初始化对账或重置流程变更。
- 名称不能为空。新建或改名后的自定义波形不得与同频道的官方或其他自定义波形同名，也不得使用已存在的正式 `waveformKey`。每个频道最多保留 18 条自定义波形；创建第 19 条会被拒绝。历史数据即使已超限，用户仍可编辑或删除已有自定义波形，以便修复数据。
- 一个波形最多编辑 4 页：每页 8 秒、8 个按秒采样点。第一页始终存在；关闭页面不会保存。已启用页面按页面顺序连续拼接，所以候选波形长度为 8–32 秒、关键帧数为 8–32 个。
- 强度始终位于 0–100：`≤7` 视为关闭并规范为 0，`8–15` 提升为 15，其余值保持不变。候选关键帧必须从 0 开始、严格递增且不超出波形长度；即时校验失败时保留草稿但不能提交。

<br>
<br>

#### 1.8.3 用户保存：播放保护、保存复核与提交

本节描述用户点击“保存”，或在删除二次确认框点击“删除”之后的过程。每次保存开启一个事务，取消页面不会回滚此次编辑前已经成功保存的波形编辑。所有会影响频道配置快照的波形、关键帧、常用槽和同步状态，最终都必须处于同一个用户库写队列任务及一个 SQLite 事务内。

**保存业务规则**

- 编辑已有自定义波形会保留其身份、频道和稳定 key；保存过程是原子操作，用户不会读到只更新了主记录或只更新了关键帧的半完成波形。
- 正在实际播放的自定义波形不能修改或删除，用户需先停止播放；删除始终要求二次确认。
- 若删除的波形仍在常用槽中，系统会自动规整剩余槽位；若无法保留该频道至少一个有效常用槽位，则拒绝删除并提示用户先添加或替换其他常用波形。
- 保存后，如该波形已被常用槽引用，系统会将该频道视为本地配置变更并后台同步；未被常用槽引用的波形内容修改只保存在本地，不触发常用配置上传。


```text
用户点击“保存” / 在删除二次确认框点击“删除”
    │
    ▼
NewWaveformScreen 读取已建立的 Editor 候选与用户意图
    │
    ├─ 候选不存在或即时校验未通过 ──► 保留草稿 + 显示校验提示（结束）
    │
    └─ 候选可提交
          │
          ▼
WaveformMutationCoordinator.commitCustomWaveform(candidate)
或 WaveformMutationCoordinator.deleteCustomWaveform(existing)
    │
    ├─ 新建 custom：没有既有持久化目标，不取得目标 lease
    └─ 编辑/删除已有 custom：以 waveformId + waveformKey 取得 lease
                       │
                       ▼
WaveformPlaybackRegistry.tryAcquireMutationLease(targets)
    │
    ├─ 正在实际输出 / 已有重叠 lease / Registry 不可用
    │     └─ blocked(reason) ──► 不写库、释放操作状态、保留草稿
    │                            └─ playbackActive：提示先停止播放
    │                            └─ mutationInProgress：提示稍后重试
    │                            └─ disposed：提示重新加载配置             （结束）
    │
    └─ 获得 lease
          │
          ▼
    调用 repository 自定义接口
ControllerRepository.commitCustomWaveformConfiguration(...)
或 ControllerRepository.deleteCustomWaveformConfiguration(...)
    │
    ▼
UserDatabaseWriteCoordinator.run(...)
    │
    ▼
一个 DAO SQLite 事务（失败即完整回滚）
    │
    ├─ 重读 waveform、keyframe、favorite slot、sync state
    ├─ 最终执行 WaveformContentValidator
    ├─ 最终执行 WaveformCollectionValidator
    ├─ 新建 / 更新：Repository / DAO
    │    写入 custom waveform + keyframe；若它已被常用槽引用，
    │    槽位布局不变，只把最终波形内容纳入后续频道 snapshot
    ├─ 删除且存在槽位引用：先按“删除后的候选槽位”
    │    FavoriteSlotNormalizer → FavoriteSlotValidator →
    │    FavoriteSlotPlanApplier，再由 Repository / DAO 删除
    │    custom waveform + keyframe
    ├─ 删除但无槽位引用：Repository / DAO 直接删除
    └─ 若频道实际配置内容变化：
    |    从最终状态生成 snapshot/hash，递增 local revision，
    |    写 durable outbox，并仅清除该频道 remote pending
    │
    ├─ 最终内容/集合/最少槽位校验拒绝
    │     └─ rejected(reason) ──► 不写库、不发布读取刷新、保留草稿（结束）
    │
    ├─ 约束冲突 / DAO 写入失败
    │     └─ failed(error) ──► 回滚、不发布读取刷新、释放 lease
    │                          保留草稿并显示可恢复失败              （结束）
    │
    └─ 事务提交成功
          │
          ▼
WaveformMutationCoordinator.publishCommittedChange()
    │
    ├─ 发布失败
    │     └─ committedButUnpublished ──► 已提交，不可重试同一草稿；
    │                                    提示重新加载配置、释放 lease （结束）
    │
    └─ 发布成功
          │
          ▼
succeeded(commit result, readRefreshRevision)
    │
    ├─ 有 changedConfigurationChannels
    │     └─ Screen 标记编辑会话本地优先，
    │        WaveformConfigSyncCoordinator 后台 flush durable outbox
    │        （网络失败保留 outbox，不回滚本地提交）
    │
    └─ 无配置频道变化：不上传
    │
    ▼
关闭页面；读取 Provider 以新 revision 重新读取                     （成功结束）

finally：已有 custom 的 mutation lease 在所有结果路径释放
```

`NewWaveformScreen` 将 `CustomWaveformEditor` 已通过即时校验的候选或删除确认交给 `WaveformMutationCoordinator`。
- Coordinator 是 custom 波形唯一最终写入入口：它完成播放/并发保护，调用 `ControllerRepository.commitCustomWaveformConfiguration()` 或 `deleteCustomWaveformConfiguration()`，并仅在 Repository 事务成功提交后发布读取刷新。
  - 既有 custom （修改/删除）在提交期以 waveformId + waveformKey 获取 `WaveformPlaybackRegistry` mutation lease；
  - 新建 custom 没有既有持久化目标，不获取目标 lease。
- Repository 在同一个用户库写队列任务与 SQLite 事务内完成最终内容与集合复核、波形和关键帧写入；
  - 新建的普通 UI 候选携带空 `waveformKey`，Repository 生成 `custom:<UUID v4>`；数据库以 `waveform_key NOT NULL UNIQUE` 与 custom 身份 `CHECK` 保护持久化身份。Repository 当前仍会保留外部调用传入的非空、合法 custom key。
  - 更新时 Repository 以已有 `id` 重新读取目标，确认它仍为同一 custom；保留数据库既有的 `waveformKey` 与频道，删除旧关键帧后写入规范化的新关键帧。
  - 保存被常用槽引用的波形时，根据提交前后频道 snapshot 的实际变化写入 revision/outbox，并清除该频道 remote pending。
  - 删除被引用波形时，先规整并复核最终槽位计划，再删除波形。
- 事务提交成功后，仅真实有修改的 channel 才会记录到 `changedConfigurationChannels`，并返回给 Screen。Coordinator 对每次成功 custom 提交都发布读取刷新；`changedConfigurationChannels` 为空时不会上传。
- Screen 仅在接收到有变化的 `changedConfigurationChannels` 时标记本地更新，并请求 `WaveformConfigSyncCoordinator` 清除过期 remote pending、后台发送 Repository 中已经持久化的 outbox。它不直接调用 Repository 或 DAO，也不自行创建 outbox。
- `playbackActive`、`mutationInProgress`、`disposed` 分别提示先停止播放、稍后重试和重新加载配置；`rejected` 保留草稿并显示可恢复业务提示，`failed` 保留草稿并显示存储/未知失败。上述未提交结果不发布读取刷新，也不关闭页面；`committedButUnpublished` 表示数据库已经写入但读取版本未发布，页面不得重提同一草稿，应提示重新读取配置。

`ControllerRepository` 提供下列最终持久化入口。只有 `WaveformMutationCoordinator` 调用这些入口；Widget、播放服务和同步服务不得直接调用：


```text
commitCustomWaveformConfiguration(Waveform)
  -> CustomWaveformConfigurationCommitResult

deleteCustomWaveformConfiguration(Waveform)
  -> CustomWaveformConfigurationCommitResult

CommitResult
  waveformId
  changedConfigurationChannels       // 提交后应刷新、后台上传的频道
```

请求模型只承载 UI 草稿和用户意图；不能包含 caller 计算出的 outbox、revision、snapshot 或远端 pending。Coordinator 从既有目标解析用于保护的稳定身份；Repository 从事务内最终数据库状态计算持久化数据，避免过期草稿覆盖并发本地写入。
<br>
<br>

#### 1.8.4 已提交数据的页面读取刷新

正常使用场景下不会出现用户并发修改，也不会触发页面刷新，本链路作为边界情况的**防御性处理**。
- 自定义波形编辑页不直接观察 revision；它订阅 `waveformsProvider`，并把 Provider 的最新集合作为 `CustomWaveformEditor` 的集合校验输入。
- 刷新只改变“与当前草稿比较的集合”，保持正在输入的草稿数据，不被刷新覆盖，仅作为是否可保存的提示。

```text
任一控制器配置事务提交
              │
              ▼
ControllerConfigurationReadRefresh.publishCommittedChange()
              │
              ▼
waveformsProvider 失效并从当前用户库重新读取
              │
              ▼
NewWaveformScreen 收到最新 Waveform 集合
              │
              ▼
CustomWaveformEditor.refreshCollection(latestWaveforms)
              │
              ├─ 保留名称、四页强度、启用页、当前页和 dirty 状态
              ├─ 重新执行 WaveformCollectionValidator
              │    （同频道重名、正式 waveformKey 冲突、数量等）
              └─ 更新 canSave / 即时错误提示
                       │
             ┌─────────┴─────────┐
             ▼                   ▼
         校验通过              发现新冲突
             │                   │
             ▼                   ▼
        草稿仍可保存       页面显示冲突，保存被阻止
```

页面已卸载时路由级 `customWaveformEditorProvider` 会随之释放，不再处理迟到的读取结果；下一次进入页面会用当时的最新读取集合重新建立草稿。

<br>
<br>

### 1.9 共鸣接口

共鸣播放器的“使用预设”不维护独立的 resonance 波形库、强度状态或输出授权。它只消费当前用户库中**已经提交**的常用槽位配置，并投影 Controller 当前的选择和强度；共鸣预设的数据和控制器的常用槽配置保持相同。

播放页的电机展示资格则是另一条纯运行时数据流：`activeResonanceMotorsProvider` 由 Device 层 `deviceConnectionRuntimeCatalogProvider.readyOutputDevices` 经 `resonanceReadyProductRuntimesProvider` 投影而来，只在已准入的 RuntimeCatalog 有 `ready && isOutputAvailable` 的产品连接时返回 descriptor。`ResonanceMotorId` 是产品电机身份（`oneSwing`、`oneVibration`、`mioSuction`），不能用 `WaveformChannel` 代替；前者可跨产品扩展，后者当前仅表达 ONE 的双频道波形库。

`activeResonanceMotorControlsProvider` 再将运行时 descriptor 适配为面板和选择弹窗共用的 `ResonanceMotorControlState`。ONE 读取 `ControllerPresetCandidates`；MIO 读取 `mioControllerPresetCandidatesProvider`，两者都只投影相应 scope 已提交的官方目录与常用槽位。MIO 的 target-local 选择和强度由 `MioControllerStateNotifier` 维护，并在会话失效时重置；它不调用 ONE 的 `ControllerStateNotifier` 或 `SignalModeNotifier` 强度接口。选中或调节 MIO 时，Notifier 经 `controllerPresetOutputControlProvider` 写入当前 Device target，由生产 Profile 与多目标输出链路执行，绝不使用迁移期本地 seed 或旁路 BLE。

#### 1.9.1 统一候选读取

```text
Resonance 打开“使用预设”
        │
        ▼
controllerPresetCandidatesProvider
        │
        ├─ 等待 controllerCatalogInitializationProvider
        │     ├─ loading / error ──► 弹窗显示加载或重试；不写库
        │     └─ succeeded
        ▼
waveformsProvider + favoriteSlotsProvider
        │（当前已提交用户库状态）
        ▼
FavoriteSlotPresetResolver
        │
        ▼
ControllerPresetCandidates { swing, vibration }
        ├───────────────────────┐
        ▼                       ▼
ONE / MIO Controller Notifier   PlayerBottomDevicePanel
维护当前选择、强度与输出       投影状态并委派用户操作
        │                       │
        └──── 选择/强度操作 ─────┘
                    ▼
Controller 选择/强度接口
                    │
                    ▼
Controller 预设输出边界 → BLE
```

向 `FavoriteSlotPresetResolver` 输入完整的 `Waveform` 与 `FavoriteSlot` 集合，按频道分别按 `page`、`index` 排序并生成 `ControllerPresetCandidates`；MIO 的 `mioControllerPresetCandidatesProvider` 同样从 `ConfigurationScope.omaoMio` 的已提交 `waveformsForScopeProvider` 和 `favoriteSlotsForScopeProvider` 投影 `ResolvedFavoriteSlotPreset`，但不与 ONE 混合频道候选：

- `controllerPresetCandidatesProvider` 先等待 `controllerCatalogInitializationProvider` 成功，再读取 `waveformsProvider` 与 `favoriteSlotsProvider`。因此首次从共鸣页打开预设时会复用同一次控制器初始化。
- `mioControllerPresetCandidatesProvider` 等待 MIO scope 的读取完成；读取中或失败时维持 `AsyncLoading`/`AsyncError`，页面显示加载或重试，不生成临时默认预设。
- Provider 只派生当前已提交的本地数据；初始化/读取 loading、error 与“初始化成功但某频道候选为空”是不同状态，UI 不得把 loading/error 伪装为空候选。


#### 1.9.2 选择、播放与刷新

- Controller Notifier 与 `PlayerBottomDevicePanel` 必须共同消费对应产品的候选 Provider，不得各自从原始槽位重新排序或筛选。
- 当前选中的波形仍存在于对应频道候选时，Notifier 保留其选择并替换为最新读取的波形内容；已失效时，按槽位顺序回退到第一个候选。频道独立，不能跨频道借用波形；任一频道没有候选时清空该频道选择和强度。
- 弹窗只暂存当前电机的本次选择；点击“完成”时调用对应 Controller Notifier 的选择接口。Notifier 以当前共享候选复核该产品/频道；候选缺失、跨频道或已失效时返回拒绝，页面保持弹窗和草稿。选择本身不改常用槽、不创建 outbox，也不由 Resonance 申请预设输出。
- 弹窗打开期间若初始化修复、重置、本地编辑或已确认的远端应用提交了新配置，候选会随读取刷新更新。仍有效的临时选择可保留；失效的临时选择即使被页面遗漏清除，也会被共享提交接口拒绝，不能提交给播放器。
- 预设输出只由 Controller 持有：ONE 的 `OneControllerStateNotifier` 与 MIO 的 `MioControllerStateNotifier` 均把 UI 意图交给**同一个业务范围的** Controller 预设输出边界；现有两个产品输出组件由该范围同步共同覆盖所有 ready session，并按各产品 Profile 投影输出。Resonance 不申请 `DeviceOutputOwner.preset` 授权、不调度预设帧；其 `preset` 模式仅用于展示预设面板。

#### 1.9.3 初始化与远端同步边界

```text
控制器初始化成功
        │
        ├─ controllerPresetCandidatesProvider 读取已提交本地配置
        │       └─ Resonance 只展示/选择/播放
        │
        ▼
waveformConfigSyncLauncherProvider
        ▼
WaveformConfigSyncCoordinator
        ├─ 拉取、校验、比较远端快照
        ├─ 不同：仅写 remote pending，交由 ControllerProductPage 确认
        └─ 用户确认应用后：事务提交 + ControllerConfigurationReadRefresh
                                           │
                                           ▼
                         controllerPresetCandidatesProvider 自动重新读取
```

- `PlayerBottomDevicePanel` 不发远端请求、不调用 Repository 写库、不手动 `invalidate` 波形或槽位 Provider，也不展示远端 pending 的“使用云端/保留本地”确认。
- 远端发现、比较、确认、应用和上传只属于 `WaveformConfigSyncCoordinator` 与 `ControllerProductPage` 的既有流程；网络失败不能影响当前已提交的本地预设或正在播放的输出。
- 已删除旧的 `_syncPresetsFromRemote()` 弹窗路径。`syncWaveformsFromRemote()`、`syncChannelConfigFromRemoteResponse()` 与 `ensureLocalChannelConfig()` 仍是待清理的遗留兼容入口，不能作为 resonance 的新入口。

#### 1.9.4 Resonance 调用接口契约

共鸣 UI 只能经下列 Provider/Notifier 进入控制器预设链路；它不直接构造 `FavoriteSlotPresetResolver`，也不调用 `ControllerRepository`、`ControllerCatalogInitializationCoordinator`、`WaveformConfigSyncCoordinator` 或 `WaveformPlayerService`。

| Resonance 调用点 | 组件接口 | 输入 | 返回 / 可观察结果 | 用途与限制 |
|---|---|---|---|---|
| 打开“使用预设”并展示产品化候选 | `ref.watch/read(activeResonanceMotorControlsProvider)` | 无参数；依赖当前 runtime 连接和对应 scope 的已提交用户库 | `AsyncValue<List<ResonanceMotorControlState>>`。波形、已选项和强度均投影 Controller 状态 | 仅供展示和选择；不得申请输出授权、调度波形或写库。 |
| 修改 ONE 预设选择 | `ref.read(oneControllerStateNotifierProvider.notifier)` 的 `selectSwingWaveform` / `selectVibrationWaveform` | 来自当前 Controller 候选的 `Waveform` | `bool`；成功后更新 Controller 选择状态 | Resonance 不保存第二份选择。 |
| 修改 ONE 预设强度 | `ref.read(oneControllerStateNotifierProvider.notifier)` 的 `setSwingIntensity` / `setVibrationIntensity` | `0–100` 强度 | `bool`；Controller 负责申请/释放 `DeviceOutputOwner.preset` 并更新播放器 | 唯一生产强度入口；Resonance 不得直接提交输出帧。 |
| 修改 MIO 预设选择或强度 | `ref.read(mioControllerStateNotifierProvider.notifier)` 的 `selectPreset` / `setStrength` | 已校验 preset id 或 `0–100` 强度 | Controller 状态更新，并由 Controller 产品输出边界处理授权和播放 | Resonance 不得持有 MIO 预设输出或授权。 |
| 选择同步共鸣 | Controller 的 `handOffToSynchronousResonance` | 无 | 清空预设强度，并等待 Controller `preset` 授权完成安全停止与释放 | Future 完成后才允许 Resonance 申请 `DeviceOutputOwner.resonance`。 |

`ControllerPresetCandidates` 的输入来自两个控制器读取 Provider，而不是 Resonance 自己的 DTO：

```text
waveformsProvider                 favoriteSlotsProvider
Future<List<Waveform>>            Future<List<FavoriteSlot>>
        │                                  │
        └──────── FavoriteSlotPresetResolver ────────┘
                           │
                           ▼
ControllerPresetCandidates(
  swing: List<Waveform>,
  vibration: List<Waveform>,
)
```

`WaveformPlayerService.update(...)` 是 `ControllerStateNotifier` 的内部调用，不是 Resonance UI 接口；播放器没有向 UI 返回“写库成功”之类的结果。BLE 连接、会话和模式仲裁不允许输出时，由 `SignalModeNotifier` / `SignalControlCoordinator` 拦截或停止输出，UI 应依据现有连接与模式状态展示反馈。

<br>
<br>


### 1.10 使用记录

- 每次频道开始运行时，以“频道 + 波形名称 + 强度档位”创建内存计时器；选中波形或档位变化、强度归零、设备断开时，结束前一段并计算实际持续时间。
- 强度映射为云端档位 1/2/3（`1–33`、`34–66`、`67–100`）；没有波形或档位为 0 不生成记录。设备型号和序列号优先取当前已连接设备，缺失时使用活动设备绑定。
- 日志优先单条上传；上传失败则写入本地待同步队列。进入控制页会批量补传，服务端确认成功后删除本地记录；会话已失效时停止上传或落库，避免跨账号记录。

<br>
<br>


### 1.11 账号租约

账号登出、账号切换或用户库重开后，旧会话发出的 GET/POST 请求即使稍后返回，也不得继续读取、写入、清理或更新新会话的控制器数据。远端响应只属于发起请求时捕获的 `SessionLease`。

```text
捕获当前 SessionLease
        │
        ▼
发起 GET / POST
        │
        ▼
网络请求返回
        │
        ├─ lease 已失效 ──→ 立即取消；不解码、不写库、不记失败、不触发 UI 回调
        │
        └─ lease 仍有效 ──→ 继续解码 / 更新本地配置 / 更新同步状态
                                      │
                                      ▼
                              每个后续 await 返回后再次校验 lease
```


**租约覆盖范围**

- 启动后台 GET（`startForActiveSession` / `_run`：已在请求返回、解码及写同步状态前检查 lease。
- 显式重置（`ControllerConfigurationResetCoordinator.reset`）：在 Authority 选择、快照校验、Repair 事务返回及读取刷新发布前后检查 lease。失效后不再启动后续写入或发布；已开始的旧库事务由其原子边界自行完成/回滚，绝不重定向到新账号库。重置完成后的远程常用配置检查仍由其独立流程携带 lease。
- 弹窗选择“使用自定义记录”（`useLatestCloud`）：捕获 lease；GET 返回、解码后、应用远端前及记录失败前检查。失效即返回取消，不写波形、槽位、pending 或错误状态。
- 弹窗选择“保留当前配置”（`keepLatestLocal`）：捕获 lease；入队前、POST 返回、完成 outbox 前检查。失效时不清除旧 outbox、不触发状态回调。
- 网络恢复/启动重试 outbox（`flushPendingLocalUpload`）：将同一 lease 递传至内部上传方法；POST 返回后、完成/递归发送下一 revision 前检查。
- 页面反馈 `mounted` 只保护 Widget 生命周期，不代表账号仍有效：取消结果关闭进度框后静默结束；不显示“同步完成”或“同步失败”。

<br>

**不受租约影响范围**

- 普通波形编辑、常用槽位保存、播放器和蓝牙控制不需要感知 `SessionLease`；
- 服务端接口和 payload 不变；
- 新账号仍按新的 lease generation 重新执行初始化与后台同步；
- 网络恢复时，旧账号迟到 POST 不会清理新会话的 outbox。


<br>
<br>


### 1.12 Bundled 官方目录配置

内置官方波形不再以 Dart 列表作为运行时事实来源。唯一手写来源是 `assets/config/controller/official_waveform_catalog.v1.json`；它包含目录 schema、`catalogRevision`、官方波形内容与每频道默认常用槽位的 `officialKey` 顺序。显示名称、数组位置、数据库 ID 都不是官方身份或默认布局依据。

```text
official_waveform_catalog.v1.json
        │
        ├─ App 正常运行 ──► BundledOfficialCatalogLoader
        │                     │
        │                     ▼
        │              BundledOfficialCatalogSnapshot
        │                     │
        │                     ▼
        │        OfficialCatalogAuthorityResolver → 初始化 / 重置
        │
        └─ 构建时 ─────────► tool/generate_controller_official_catalog_migration_index.dart
                              │
                              ▼
          generated/controller_official_catalog_migration_index.dart
                              │
                              ▼
                     AppDatabase v15 历史迁移
```

- Loader 通过 `AssetBundle` 异步读取 JSON，执行 schema/字段/默认布局结构检查，构造不可变 `BundledOfficialCatalogSnapshot`，并由规范化内容计算 hash；它不读取用户库、发网络或写任何状态。快照仍须经过 `OfficialCatalogSnapshotValidator`，加载成功不等于 Authority 已合法。
- `BundledOfficialCatalogSource` 的读取接口允许异步返回；生产 Source 委托 Loader，测试 Source 可以同步提供内存快照。Resolver 等待 Source，但不得在 SQLite 事务或用户库写入队列内加载 Asset。
- `defaultFavoriteSlots` 以每频道最多 12 个有序 `officialKey` 表示。bundled Authority 的初始化空频道补齐和显式重置均使用它；不得再按名称排序或反查预设。旧格式远程缓存尚未持久化该字段时，Resolver 才以远程目录原有顺序的前 12 个作为兼容回退；新的 bundled 配置绝不走该回退。
- v15 SQLite 迁移发生在数据库打开阶段，不能调用 `rootBundle.loadString()`。生成索引只保存历史官方行的“频道 + 名称 → officialKey”、key 对应频道以及当前 revision/hash；迁移保留能识别的历史官方行及其 ID/关键帧，不在迁移中写入完整 bundled 内容，也不写 `official_catalog_state`。首次控制器初始化随后从已验证 Authority 对账、补齐内容和状态。
- `dart run tool/generate_controller_official_catalog_migration_index.dart` 是唯一索引生成入口。生成文件不可手改；CI 在执行该脚本后检查生成目录无差异，以防 JSON 与迁移映射漂移。
- 旧 `ControllerDebugWaveformPresets` / `BundledOfficialWaveformCatalog` 仅在迁移期兼容测试完全替换前保留，不得再被新的运行时 Authority、初始化或重置链路引用；移除全部遗留调用后删除。

<br>
<br>

## 2. 服务层

### 2.1 官方权威预设处理 `OfficialCatalogAuthorityResolver`

`OfficialCatalogAuthorityResolver` 是应用层的无可变业务状态服务，负责为一次控制器初始化**选择**官方预设目录的 Authority 候选及其来源。

它不判断目录内容是否合格、不修复用户库，也不发起网络请求。


**输入、输出与依赖**

```text
OfficialCatalogAuthorityResolutionRequest
  storageEpoch                 // 仅用于诊断、会话隔离

OfficialCatalogAuthorityResolution
  candidate
    source: remoteCache | bundled
    catalog: Iterable<Waveform>
    catalogRevision             // 当前 Authority 的目录版本
    catalogHash                 // 当前 Authority 的 canonical 身份
    defaultWaveformKeysByChannel
                              // 当前 Authority 的有序默认槽位布局
    fetchedAt?                 // 仅 remoteCache
    diagnostics
  unavailable
    diagnostics
```

- 依赖 `OfficialCatalogCacheStore`：只读获取最近一次**完整写入且已通过目录校验**的远程目录缓存与元数据；Resolver 不直接读用户 `waveforms` 表。
- 依赖 `BundledOfficialCatalogSource`：异步返回由 `BundledOfficialCatalogLoader` 读取、解码后的 App 内置完整官方目录快照；Resolver 将其目录身份和默认布局原样封装进 bundled 候选。
- 可依赖诊断/日志接口。
- `storageEpoch` 不作为缓存 key 的替代品。远程官方目录缓存是 App 级 Authority 缓存；用户库仍按账号隔离。该字段只用于日志关联和防止调用方将过期会话结果发布到当前会话。

**Authority 选择流程**

```text
OfficialCatalogAuthorityResolver.resolve(request)
                 │
                 ▼
读取 OfficialCatalogCacheStore 的最近成功缓存
                 │
       ┌─────────┴──────────────────────────────┐
       ▼                                        ▼
缓存存在，封装/元数据可读且标记为已验证       无缓存 / 不完整写入 / 不可读 / schema 不兼容
       │                                        │
       ▼                                        ▼
返回 remoteCache 候选                     记录缓存诊断，读取 bundled
                                                │
                                   ┌────────────┴────────────┐
                                   ▼                         ▼
                           bundled 可构建                bundled 不可构建
                                   │                         │
                                   ▼                         ▼
                          返回 bundled 候选          返回 unavailable
```

**缓存可用性与兜底规则**

- “最近成功缓存”必须是完整的目录快照、默认布局与元数据原子写入后的记录，并带有 schema 版本、目录 revision/hash、成功校验标记与写入时间。只下载到一半、缺少元数据或反序列化失败的记录一律不可作为 Authority。
- 缓存的时间新旧不直接使它失去 Authority 资格：远程目录的刷新由缓存/同步服务在初始化关键路径之外完成；只要该缓存仍完整、schema 兼容且曾被成功校验，初始化仍可用它离线启动。缓存服务可按产品策略清理旧版本，但 Resolver 只消费其可读结果。
- Resolver 返回 `remoteCache` 后，初始化协调器仍必须执行一次 `OfficialCatalogSnapshotValidator`；缓存的“已验证”是持久化入库时的记录，不替代本次内存候选的防御性校验。
- 远程缓存无法使用时只能降级到 bundled，不能把缓存中的目录行直接写入用户 `waveforms` 表；bundled 本身无效时返回 `unavailable`，由初始化协调器终止流程且不动用户数据。

**明确不负责的事项**

- 不拉取远程目录、不等待网络、不刷新或清理缓存；这些属于远程目录同步与缓存维护服务。
- 不调用 `OfficialCatalogSnapshotValidator`、`ControllerConfigurationRepairCoordinator` 或任何槽位/波形组件；Resolver 只选择候选，验证与修复由初始化协调器继续编排。
- 不将远程目录缓存与用户常用配置缓存混用；后者由 `WaveformConfigSyncCoordinator` 管理，并不参与 Authority 选择。

<br>

### 2.2 配置修复与重置协调器 `ControllerConfigurationRepairCoordinator`

`ControllerConfigurationRepairCoordinator` 是通用的用户控制器配置写入入口，负责按输入策略编排校验、计划和数据库写入。其公开 `repair(request)` 必须先进入当前用户库的 `UserDatabaseWriteCoordinator`，再开启唯一的 DAO 事务；它在该事务内读取用户快照，分别得到 official/custom 的波形变更与槽位影响候选，**由 Coordinator 自身汇总一次**并计算唯一的 `FavoriteSlotPlan`，校验通过后才统一 apply；初始化协调器不直接清理任何波形。

`FavoriteSlotPlanApplier` 和 `WaveformTableComponent` 是共享的事务内执行器：它们直接使用事务中的 DAO，但不能作为 Provider、UI 或其他业务服务的独立写入入口。Repair Coordinator 与 ControllerRepository 都可在各自已获取同一 `UserDatabaseWriteCoordinator`、已开启的事务中复用它们；两条路径因此不会重复实现槽位替换或波形表写入。


**输入、输出与策略**

```text
ControllerConfigurationRepairRequest
  catalogReconciliation: enabled | disabled
  authority: ValidOfficialCatalogSnapshot?       // enabled 时必填
  customIntegrityAudit: enabled | disabled       // 初始化/历史修复时启用
  slotPolicy:
    preserveIfPossible
    | ensureAuthorityDefaultsWhenEmpty
    | explicitResetToAuthorityDefaults
    | failWhenEmpty
  targetChannels: { swing, vibration }
  authorityDefaultWaveformKeysByChannel: Map<channel, List<waveformKey>>
                                                // 空频道的显式 Authority 默认布局
  legacyOfficialKeyAliases: Map<oldKey, authorityKey>
  catalogState: { source, revision, hash }?     // 仅实际目录变更或已应用身份变化后写入
  resetMode: none | rebuildAllToAuthorityDefaults
  resetAuthorized: bool                          // explicitReset 时必须为 true

ControllerConfigurationRepairSummary
  catalogPlan?                                   // 本次 Authority 对账计划摘要
  customIntegrityPlan?                           // 本次 custom 审计与重复项清理摘要
  finalEligibleWaveforms                         // 两侧波形变更投影后的唯一可引用集合
  slotImpacts                                    // 两侧汇总后的失效/remap 候选
  waveformWriteSummary
  slotPlansByChannel
  repairedChannels
  usedAuthorityDefaultChannels
  catalogStateWritten
```

- `catalogReconciliation=enabled` 仅用于初始化、远程官方目录更新或显式恢复默认：必须携带已验证 Authority。`resetMode=none` 时，Coordinator 才调用 `OfficialIdentityClassifier` 与 `OfficialCatalogDiffPlanner`；官方计划得到的“最终已确认官方行”也是 custom 审计的唯一官方参照。
- 初始化与历史修复始终调用 `CustomWaveformIntegrityPlanner`：它使用最终官方行和本地 custom 快照生成删除、重定向候选及数量超限诊断；普通只修槽位的策略可以显式关闭 custom 审计，避免无关操作意外删除历史数据。官方和 custom 的输出都只描述波形变更与槽位影响，均不能直接驱动槽位写入。
- `catalogState` 不是每次初始化的心跳记录；仅本次 `CatalogRepairPlan` 实际插入、原地更新或删除官方波形并成功提交，或当前已记录的 `source/revision/hash` 与本次已应用 Authority 不同时才写入。纯健康确认、仅槽位规整且 Authority 身份相同不会覆盖既有 state。
- `catalogReconciliation=disabled` 用于不涉及官方目录的配置修复：不分类官方身份、不生成 `CatalogRepairPlan`，可复用槽位校验、规整和写入步骤。
- `customIntegrityAudit=disabled` 时不得调用 custom 完整性规划器；调用方必须明确确认本次流程只处理槽位或已在其他事务中完成 custom 审计。
- `preserveIfPossible`：清理失效引用并规整合法槽位，但不在空频道自动补官方默认项。
- `ensureAuthorityDefaultsWhenEmpty`：清理/规整后频道为空时，使用 `authorityDefaultWaveformKeysByChannel` 中调用方明确提供、且位于最终可引用索引中的 Authority 默认波形按顺序补齐，最多 12 格；缺少、失效或错频道默认项均视为不可执行而回滚。初始化使用此策略。
- `explicitResetToAuthorityDefaults`：仅当 `resetAuthorized=true` 且 `resetMode=rebuildAllToAuthorityDefaults` 时允许清空目标频道并按 Authority 默认布局重建；绝不能由普通初始化或后台同步隐式触发。
- `resetMode=rebuildAllToAuthorityDefaults` 是显式恢复默认的专用分支：它不做“保留 survivor”的增量官方/custom 对账，也不保留任何 custom 行、旧官方行或旧槽位引用；直接将全部现有波形、关键帧、槽位和控制器同步状态替换为已验证 Authority 的完整官方目录与默认槽位。由于最终集合完全由 Authority 给出，该分支不调用 `OfficialCatalogDiffPlanner` 或 `CustomWaveformIntegrityPlanner`，但仍复用 `WaveformTableComponent`、`FavoriteSlotNormalizer`、`FavoriteSlotValidator` 与 `FavoriteSlotPlanApplier` 的写入及校验边界。
- `failWhenEmpty`：发现目标频道没有有效槽位时返回不可执行结果并回滚/不写入，由上层先补目录或提示重试。

<br>

**事务内流程**

```text
repair(request)
  │
  ▼
UserDatabaseWriteCoordinator.run('controller.configuration.repair')
  │
  ▼
ControllerDao.runInTransaction(...)
  │
  ▼
                repairInTransaction(request)（仅内部事务步骤）
                             │
                             ▼
读取 RepairSnapshot（waveforms + keyframes + favorite_slots + catalog state）
                             │
                             ▼
PersistedWaveformRowAuditor + PersistedFavoriteSlotRowAuditor 官方预设权威数据校验是否合法
  - 原始未知枚举、非正/重复持久化 ID 不进入领域模型
  - 同一事务中：先删被拒绝槽位；再删被拒绝波形的槽位、关键帧与波形
  - 仅将 decodedWaveforms / decodedSlots 交给后续规划
                             │
                             ▼
           resetMode=rebuildAllToAuthorityDefaults？
       ┌──────────────────────┴────────────────────────┐
       │是                                             │否
       ▼                                               ▼
Reset projection：                                OfficialIdentityClassifier：
  - 删除全部旧槽位、关键帧、波形与同步状态          划分 official / custom / 历史异常候选
  - 以 Authority 完整目录作为最终波形集合                │
  - slotImpacts 只标记旧引用失效                        ▼
  - 不调用增量 official/custom Planner             catalogReconciliation=enabled？
       |                               ┌───────────────┴──────────────┐
       │                               │是                            │否
       │                               ▼                              ▼
       │                      Official 波形校验 +                   空 CatalogRepairPlan
       │                      OfficialCatalogDiffPlanner              |
       │                               │                              |
       │                               ▼                              |
       │                   customIntegrityAudit=enabled？             |
       │                               │是                            │否
       │                               ▼                              ▼
       │                  custom 波形校验 +                     空 CustomWaveformIntegrityPlan
       │                  CustomWaveformIntegrityPlanner              |
       │                               │                              |
       │                               ▼                              |
       │                  汇总 official/custom 波形修复结果             |  
       │                  - 新增 / 更新 / 删除及 slotImpacts           |  
       │                  - 互斥变更或冲突 remap 立即失败               |  
       │                  - 投影最终 eligible 波形索引                  |    
       │                               └────────────────┬─────────────┘
       └────────────────────────┬───────────────────────┘
                                ▼
FavoriteSlotNormalizer（逐频道，按 slotPolicy）
  输入：原始槽位 + 最终 eligible 波形索引 + 汇总 slotImpacts
  输出：唯一 FavoriteSlotPlan（在这里执行连续位置、去重、每频道最少一个槽位与空频道兜底规则）
                                │
                                ▼
FavoriteSlotValidator.validate(FavoriteSlotPlan)
           ┌────────────────────┴─────────────────────┐
           │有效                                      │无效
           ▼                                          ▼
        继续 apply                               返回 violations；事务回滚
             │
             ▼
统一 apply（同一事务）
  - 按唯一约束依赖：先处理会阻塞新增/更新的槽位引用与旧波形
  - WaveformTableComponent：执行官方/custom 的新增、原地更新、删除
  - FavoriteSlotPlanApplier：仅写入逻辑布局确有变化的受影响频道
             │
             ▼
按请求携带的有效 `catalogState` 写 catalog state；提交事务并返回 Summary
```

- 波形表与槽位表的 apply 顺序由 Coordinator 按唯一键、`favorite_slots.waveform_id ON DELETE RESTRICT` 的实际依赖确定。若待删除行阻塞新增/更新，必须先删除其槽位引用和该行；否则必须先落库最终槽位计划再删除旧波形。两种情况均在同一事务中完成。
- `OfficialCatalogDiffPlanner` 仍是唯一的官方目录对账计划来源；Coordinator 只消费其 `CatalogRepairPlan`，不重新按 key、内容或频道判断官方波形。其重复 survivor 与槽位候选由 `WaveformDuplicateSurvivorSelector`、`WaveformDuplicateResolutionPlanner` 在 Planner 内部复用。
- `CustomWaveformIntegrityPlanner` 是唯一的初始化 custom 清理计划来源；Coordinator 不重新按名称、key、时间或 ID 选择 custom survivor。两个 Planner 都复用相同的重复项选择/清理组件，因此不会出现官方和 custom 对相同 tie-break 规则理解不同。
- official/custom 计划的合流是 Coordinator 的内部编排步骤，不新增 `Composer` 组件。Coordinator 先处理两侧波形变更与槽位候选冲突，再向槽位路径提供一份最终波形索引和一份统一候选集。`CatalogRepairPlan`、`CustomWaveformIntegrityPlan` 均不得绕过 Coordinator 直接调用 `FavoriteSlotPlanApplier`。
- `CatalogRepairPlan`、`CustomWaveformIntegrityPlan` 的名字中的“Plan”仅指各自的**波形修复计划**；它们携带的 `slotImpacts` 只是输入候选。整个一次 repair 无论官方/custom 产生多少候选，每个频道最多只生成一份 `FavoriteSlotPlan`，且只能由 `FavoriteSlotNormalizer` 在两侧汇总后生成。
- `FavoriteSlotNormalizer`、`FavoriteSlotValidator` 与 `FavoriteSlotPlanApplier` 是所有策略共享的槽位路径，顺序固定为“计算计划 → 校验计划 → apply”。它们只消费汇总后的结果；策略只决定空频道如何处理，以及是否允许重建默认布局。
- 任一波形、关键帧、槽位、catalog state 写入失败，整个事务回滚；不得产生“波形已更新而槽位未修复”或“槽位已改写而旧波形未删除”的部分状态。

**调用边界**

- 调用方只能使用公开的 `repair(request)`；不得自行包裹 `writeCoordinator.run(...)`，也不得调用仅供 Coordinator 内部使用的 `repairInTransaction(...)`。这样初始化、重置、编辑保存和远程同步都会进入同一用户库写队列。
- 初始化：`ControllerCatalogInitializationCoordinator` 使用 `catalogReconciliation=enabled + customIntegrityAudit=enabled + ensureAuthorityDefaultsWhenEmpty`。
- 远程官方目录成功写入缓存后：使用 `catalogReconciliation=enabled`；槽位策略按产品明确选择，不能隐式当作用户常用配置云端覆盖。
- 普通异常槽位修复：使用 `catalogReconciliation=disabled + preserveIfPossible` 或 `failWhenEmpty`。
- 用户明确恢复默认：使用 `catalogReconciliation=enabled + resetMode=rebuildAllToAuthorityDefaults + explicitResetToAuthorityDefaults + resetAuthorized=true`；默认布局和 catalog state 必须来自同一份已验证 Authority。
- 远程常用配置应用可复用槽位策略与事务顺序；若它不涉及 Authority 官方目录，则不得调用 `OfficialCatalogDiffPlanner`。

**明确不负责的事项**

- 不解析网络响应、不拉取远程目录或远程常用配置、不选择 Authority。
- 不决定用户是否选择本地/云端，不展示 UI，不持有 Provider 的 in-flight 或 epoch 状态。


<br>

### 2.3 初始化协调器 `ControllerCatalogInitializationCoordinator`

`ControllerCatalogInitializationCoordinator` 是“用户库已可用后，控制器配置首次可以安全读取”的**应用层编排入口**。它只负责选择并验证 Authority、构造初始化专用修复请求、在提交后发布读取刷新；不保存本地快照、不实现目录/槽位规则，也不发起网络请求。

```text
ControllerCatalogInitializationCoordinator
  → OfficialCatalogAuthorityResolver
  → Authority metadata guard（revision > 0，hash 非空）
  → OfficialCatalogSnapshotValidator
  → ControllerConfigurationRepairCoordinator
       (catalogReconciliation=enabled,
        customIntegrityAudit=enabled,
        slotPolicy=ensureAuthorityDefaultsWhenEmpty)
  → readRefreshPublisher
```



**输入、输出与依赖**

```text
ControllerCatalogInitializationRequest
  storageEpoch

ControllerCatalogInitializationSuccess
  authoritySource: remoteCache | bundled
  authorityRevision / authorityHash
  repairSummary: ControllerConfigurationRepairSummary
  readRefreshRevision

ControllerCatalogInitializationFailure
  kind: authorityUnavailable | invalidAuthority | storageFailure
      | readRefreshPublicationFailure | staleSession
  diagnostics
```

- 依赖：`OfficialCatalogAuthorityResolver`、`OfficialCatalogSnapshotValidator`、`ControllerConfigurationRepairCoordinator`、读取刷新发布回调。
- `storageEpoch` 仅用于调用上下文、日志和结果有效性判断；本协调器不以它缓存 Future。同 epoch 合并并发、epoch 失效后丢弃迟到结果、显式重试使 Provider 失效，均属于 `controllerCatalogInitializationProvider`。
- 不传入本地波形、关键帧或槽位；唯一的用户库快照由 Repair Coordinator 在其单个 DB 事务中读取。

**初始化专用修复请求**

Authority 校验成功后，协调器必须一次性构造下列请求，不能让调用方遗漏默认布局或目录 state：

```text
ControllerConfigurationRepairRequest
  catalogReconciliation: true
  authority: ValidOfficialCatalogSnapshot
  customIntegrityAudit: enabled
  slotPolicy: ensureAuthorityDefaultsWhenEmpty
  targetChannels: { swing, vibration }
  authorityDefaultWaveformKeysByChannel:
    每个频道取 Authority 已定义的默认波形 waveformKey 列表（最多前 12 项）
  catalogState:
    source: resolvedAuthority.source
    revision: resolvedAuthority.catalogRevision
    hash: resolvedAuthority.catalogHash
  resetMode: none
  resetAuthorized: false
```

Authority 默认顺序必须是目录快照的既有顺序；初始化协调器不得重新按名称、ID 或更新时间排序。若某频道没有 Authority 默认项，快照本应已被 Validator 以 `missingChannel` 等问题拒绝；不得降级为 custom 或任意本地波形。

**正常时序**

```text
Provider（同 epoch 合并 in-flight；epoch 变化则丢弃旧结果）
                              │
                              ▼
ControllerCatalogInitializationCoordinator.initialize(request)
                              │
                              ▼
OfficialCatalogAuthorityResolver.resolve(storageEpoch) 选择官方预设权威数据来源
      │
      ├─ AuthorityUnavailable ───────────────► failure(authorityUnavailable)
      │                                        不开启用户库事务
      ▼
OfficialCatalogSnapshotValidator.validate(catalog) 校验官方波形数据是否合法
      │
      ├─ InvalidOfficialCatalogSnapshot ────► failure(invalidAuthority)
      │                                        不开启用户库事务
      ▼
ValidOfficialCatalogSnapshot 
      │
      ▼
构造初始化专用 ControllerConfigurationRepairRequest ：有异常构造变更请求，无修改构造无变更请求
      │
      ▼
ControllerConfigurationRepairCoordinator.repair(...)
      │
      ├─ 写入/约束失败 ──────────────────────► failure(storageFailure)
      │                                        事务完整回滚；不发布版本
      ▼
事务提交成功
      │
      ▼
注入的 publishReadRefresh 回调
      │
      ▼
success(authority source/revision/hash, repairSummary, readRefreshRevision)
```

**步骤与责任边界**

1. **选择候选**：Resolver 读取已持久化的远程官方目录缓存；仅当完整、已验证、schema 兼容且元数据完整时使用它，否则选择 bundled。Resolver 不联网、不校验目录内容、不写用户库。
2. **验证候选**：Validator 校验官方 key、频道、身份字段、revision、时序与关键帧，并将合法目录规范为 `ValidOfficialCatalogSnapshot`。失败时保留本地用户配置原样。
3. **原子修复**：只把已验证快照交给 Repair Coordinator。目录身份分类、Diff Plan、波形/槽位写入顺序、外键安全删除及 Authority 默认槽位布局都是 Repair Coordinator 的内部职责；初始化协调器不得重复计算。
4. **提交后刷新**：仅 DB 事务成功提交后调用 `publishReadRefresh`；发布失败时不得伪造 success 或返回部分 `repairSummary`。此时 Provider 可将“事务已提交”的结果暴露给 UI，由 UI 重新读取波形和槽位，而不能把它当作未提交的修复失败再次执行重置。

**失败、同步与重置的边界**

- `authorityUnavailable` 与 `invalidAuthority` 都不允许清空、覆盖或“用 bundled 波形直接写表”作为补救；Resolver 的 bundled 回退已经发生在验证前。若 bundled 也不可用或不合法，只能失败并等待重试/后续缓存更新。
- `storageFailure` 包含 Repair Coordinator 的任何波形、关键帧、槽位或 catalog state 写入/约束异常；其事务回滚后，本地数据保持进入初始化前的状态。`readRefreshPublicationFailure` 发生在事务提交之后，因此不得声称数据库会回滚。
- 每个异步边界均检查 request 中的 `SessionLease`。租约失效返回 `staleSession`，不再开启后续修复或发布版本；Provider 负责忽略该结果并维持新会话状态。
- 初始化成功只说明**本地目录和常用槽位已健康可读**。它不拉取、不比较也不应用远程常用配置；`WaveformConfigSyncCoordinator` 在独立时序中完成这些工作和用户选择。
- “恢复默认”不是初始化失败的隐式补救。用户确认后由 `ControllerConfigurationResetCoordinator` 选择并校验 Authority，再以另一请求调用 Repair Coordinator：`resetMode=rebuildAllToAuthorityDefaults + explicitResetToAuthorityDefaults + resetAuthorized=true`。

**明确不负责的事项**

- 不管理远程目录下载、缓存写入、TTL 或重试。
- 不读取 pending 常用配置，不处理本地/云端选择。
- 不显示 UI，不持有 Provider in-flight 状态，不直接读写 `waveforms`、`waveform_keyframes`、`favorite_slots` 或 `official_catalog_state`。


<br>
<br>


### 2.4 显式重置协调器 `ControllerConfigurationResetCoordinator`

`ControllerConfigurationResetCoordinator` 是用户确认“重置控制器配置”后的应用层入口。它与初始化协调器共用 Authority 选择、Authority 校验、Repair Coordinator 和读取刷新发布回调，但它的语义是**授权的全量重建**，不是历史数据对账；它不拉取、不解码、不应用远程常用配置。

**输入与输出**

```text
ControllerConfigurationResetRequest
  lease: SessionLease
  storageEpoch: int
  resetAuthorized: true                         // UI 二次确认后才能构造

ControllerConfigurationResetSuccess
  authoritySource: remoteCache | bundled
  authorityRevision / authorityHash
  repairSummary: ControllerConfigurationRepairSummary
  readRefreshRevision: int

ControllerConfigurationResetCommittedButUnpublished
  repairSummary: ControllerConfigurationRepairSummary
  diagnostics                                   // DB 已提交；仅读取刷新发布失败

ControllerConfigurationResetFailure
  kind: authorityUnavailable | invalidAuthority | storageFailure | staleSession
  diagnostics
```

**固定时序**

```text
reset(request)
     │
     ├─ lease 无效 ───────────────────────────► staleSession；不读写用户库
     ▼
OfficialCatalogAuthorityResolver.resolve(storageEpoch)
     │
     ├─ unavailable ──────────────────────────► authorityUnavailable；不启事务
     ▼
Authority metadata guard + OfficialCatalogSnapshotValidator
     │
     ├─ metadata / snapshot 非法 ─────────────► invalidAuthority；不启事务
     ▼
构造 explicit reset RepairRequest
  catalogReconciliation: enabled
  authority: validated snapshot
  customIntegrityAudit: disabled                // 不审计后保留，直接全量替换
  resetMode: rebuildAllToAuthorityDefaults
  slotPolicy: explicitResetToAuthorityDefaults
  targetChannels: { swing, vibration }
  authorityDefaultWaveformKeysByChannel: Authority 既有顺序（每频道最多 12 项）
  catalogState: 当前实际应用 Authority 身份
  resetAuthorized: true
     │
     ▼
ControllerConfigurationRepairCoordinator.repair(...)
     │
     ├─ 失败 ─────────────────────────────────► storageFailure；整个事务回滚
     ▼
发布 read refresh revision
     │
     ├─ 失败 ─────────────────────────────────► committedButUnpublished；不得重复重置
     ▼
success
```

**边界与后续动作**

- `resetAuthorized` 不是普通布尔开关：只有 UI 已完成二次确认的调用点可以构造为 `true`；服务层仍必须拒绝 `explicitResetToAuthorityDefaults + resetAuthorized=false` 的请求。
- Authority 的 source、revision、hash 与同一份波形目录一起提交。重置后 `official_catalog_state` 必须准确代表实际写入用户库的目录身份，不能沿用被删除配置的旧 state。
- 任何 Authority 选择、校验或事务失败都保留重置前控制器配置，供用户重试、退出或等待后续 Authority 缓存更新；不会因为“重置”意图而降级写入未经验证的 bundled 数据。

**明确不负责的事项**

- 不展示确认弹窗、进度框或 toast；页面负责确认和根据 Outcome 刷新读取 Provider。
- 不管理远程常用配置 GET、pending snapshot、冲突比较、用户选择或本地 outbox。
- 不直接执行 SQL；所有用户库变更都委托 `ControllerConfigurationRepairCoordinator` 的单个事务。

<br>
<br>

### 2.5 初始化 Provider `controllerCatalogInitializationProvider`

`controllerCatalogInitializationProvider` 是 Riverpod 的应用层适配服务，返回当前用户库 epoch 的 `Future<ControllerCatalogInitializationResult>`。它持有 Provider 生命周期、用户库存储等待、账号租约和写入队列的接入；因此不属于第 3 节的无状态可复用组件。它不包含 Authority、波形、槽位或恢复策略业务规则。

**输入、输出与依赖**

```text
输入
  SessionLifecycle / 当前 SessionLease
  userStorageEpoch
  UserStorageService（异步可用）
  UserStorageService.writeCoordinator
  ControllerCatalogInitializationCoordinator

输出
  ControllerCatalogInitializationResult
```

**固定映射与时序**

| 来源 | Provider Result |
|---|---|
| 协调器 `Success` | `Succeeded` |
| `authorityUnavailable` | `Failed(authorityUnavailable, resolvingAuthority)` |
| `invalidAuthority` | `Failed(invalidAuthority, validatingAuthority)` |
| `storageFailure` | `Failed(configurationRepairFailed, repairingConfiguration)` |
| `readRefreshPublicationFailure` | `Failed(readRefreshPublicationFailed, publishingReadRefresh)` |
| 协调器 `staleSession` | `Stale` |
| `UserStorageService` 打开、迁移或 schema 初始化失败 | `Failed(userStorageUnavailable, awaitingUserStorage)` |
| Provider 其余未预期异常 | 记录日志后返回 `Failed(unexpected, resolvingAuthority)` |

1. 先读取当前 `storageEpoch`，再等待当前账号的 `UserStorageService`：已有 `AsyncData` 直接使用，已有 `AsyncError` 立即映射失败，`AsyncLoading` 则监听到首次 data/error 为止；失败时不得读取协调器。
2. 存储可用后才读取当前 `SessionLease`，调用 `ControllerCatalogInitializationCoordinator.initialize()`；其中的 Repair Coordinator 自行进入该用户库的 `writeCoordinator`。同一 epoch 由 Riverpod 合并 in-flight，epoch 变化后的旧结果只可映射为 `Stale` 或被丢弃。
3. 将协调器内部 Outcome 映射为 4.17 的稳定契约：成功清除当前 epoch 的 retry gate 失败记录；各类可分类失败写入对应失败码；`Stale` 不记为失败。协调器外抛的异常尚不能可靠定位到内部步骤，统一以 `unexpected + resolvingAuthority` 返回并记录日志。
4. 不决定是否显示“重置控制器配置”。页面或独立纯 `ControllerCatalogInitializationRecoveryPolicy` 消费 Result 后决定“仅重试 / 重试加重置 / 刷新读取 / 上层存储恢复 / 静默”。

**读取门控与同步门控**

- `waveformsProvider`、`favoriteSlotsProvider`、`favoriteSlotsByChannelProvider` 都必须先等待本 Provider，并且仅接受 `Succeeded`；随后才用 `ref.read(controllerRepositoryProvider)` 查询用户库。这样存储仍在 loading 时不会过早调用 `requireValue`，失败或 stale 时也不会把旧库行伪装成可读数据。
- 非成功结果会抛出 `ControllerCatalogInitializationReadBlocked(result)`。该异常携带原始 Result，供上层 Provider/页面判定，不负责产生 UI 文案。
- 初始化成功后的远程常用配置检查由独立 Launcher/Provider 调用 `WaveformConfigSyncCoordinator.startForInitializedSession()`；初始化 Provider 只公开 Result，不在自身构建函数中执行远程副作用。非 `Succeeded` 时不启动远程检查，协调器也不得反向调用或等待初始化协调器。

### 2.6 波形读取 Provider `waveformsProvider`

`waveformsProvider` 是控制器模块共享的 `AutoDisposeFutureProvider<List<Waveform>>`，提供波形基本信息、时序和帧信息。它是“当前用户库中的全部控制器波形”的只读异步视图，不是目录校验器、页面草稿或写入入口。

```text
ControllerConfigurationReadRefresh 的 revision 变化
                │
                ▼
waveformsProvider
  ├─ 等待 controllerCatalogInitializationProvider = Succeeded
  ├─ 非成功：抛出 ControllerCatalogInitializationReadBlocked
  └─ 成功：ControllerRepository.getAllWaveforms()
                │
                ▼
AsyncValue<List<Waveform>>
```

- 它依赖 `ControllerConfigurationReadRefresh` 发布的 revision：任一已提交的波形/槽位配置变更发布新版本后，下一次读取必须重新从当前用户库加载，不能复用旧列表。
- 它先通过初始化门控，再调用 Repository；因此用户库存储仍在 loading、初始化失败或会话结果 stale 时，不能提前读库。
- 它不做内容/集合校验、不排序或筛选候选，也不保存远程快照；消费者按自身场景调用 `WaveformContentValidator`、`WaveformCollectionValidator` 或槽位规则。
- `ControllerProductPage`、常用槽配置页和自定义波形编辑页可订阅它。自定义波形编辑页当前将其结果传给 `customWaveformEditorProvider` 的初始化/集合刷新入口；后续会把这一监听收敛到该路由级 Provider 内部。

<br>
<br>

### 2.7 常用预设候选 Provider `controllerPresetCandidatesProvider`

`controllerPresetCandidatesProvider` 是控制器模块统一的只读候选入口，类型为 `FutureProvider<ControllerPresetCandidates>`。它把“已初始化、已提交的完整波形与常用槽位”交给 `FavoriteSlotPresetResolver`，得到所有选择型界面共用的可展示、可操作预设投影。

```text
controllerPresetCandidatesProvider
  ├─ 等待 controllerCatalogInitializationProvider
  │    ├─ Succeeded / readRefreshPublicationFailed：允许继续读取
  │    └─ Failed / Stale：抛出 ControllerCatalogInitializationReadBlocked
  ├─ 等待 waveformsProvider.future
  ├─ 等待 favoriteSlotsProvider.future
  └─ FavoriteSlotPresetResolver.resolve(waveforms, slots)
                │
                ▼
AsyncValue<ControllerPresetCandidates>
  ├─ swingSlots / vibrationSlots：保留槽位位置的已解析预设
  └─ swing / vibration：仅含 Waveform 的选择列表
```

- 它通过下游读取 Provider 间接依赖 `ControllerConfigurationReadRefresh`；任一控制器配置事务提交并发布刷新后，波形或槽位读取重新执行，候选 Provider 随之重建。它不自行发布刷新、不重新执行初始化，也不访问远端。
- `loading` 表示初始化或本地读取尚未完成，`error` 表示初始化门控或下游读取失败，成功后的空频道列表只表示该频道当前没有可播放预设。调用方不得将前两者伪装为“空候选”。
- `ControllerProductPage` 消费 `resolvedForChannel()` 渲染非空槽位并处理选择；`ControllerStateNotifier` 消费 `forChannel()` 维持当前选择与默认回退；Resonance 的 `PlayerBottomDevicePanel` 消费同一输出展示和暂存选择。三者不得从原始 `FavoriteSlot` 重新建立候选集合。
- 它不审计或修复用户库，不补槽位、不规整 page/index、不创建默认槽位，也不读写 Repository、DAO、同步 state 或 outbox。这些职责分别属于初始化/保存事务及对应的规则组件。

<br>
<br>

### 2.8 控制器共享选择状态 `ControllerStateNotifier`

`ControllerStateNotifier` 是控制功能的**内存选择/强度与预设播放状态**。负责：
- 提供给控制器主页和外部模块（共鸣 resonance）波形选中状态。
- 将用户在 UI 层修改的选中波形和强度同步给 `WaveformPlayerService`。
它持有两个频道当前选中的 `Waveform`、当前展示页、上次选择页以及两个强度；不是波形目录、常用槽位、编辑草稿或任何持久化配置的所有者。

```text
controllerPresetCandidatesProvider（当前已提交候选）
             │
             ▼
    ControllerStateNotifier
          ├─ 保留仍有效的当前选择
          ├─ 失效时按候选顺序回退
          ├─ 空频道时清空选择与强度
          ├─ 处理单频道控制器页选择
          └─ 原子处理跨模块的双频道预设提交
                        │
                        ▼
          WaveformPlayerService.update(...)
                        │
                        ▼
                        BLE
```

**输入、输出与对外接口**

- 订阅 `controllerPresetCandidatesProvider`。候选成功更新时，当前波形仍位于同频道候选中则替换成最新读取实例；否则回退该频道第一个候选。任一频道无候选时，两个频道强度归零并通知播放器停止对应输出。
- `ControllerUiState` 是其只读输出：`selectedSwingWaveform`、`selectedVibrationWaveform`、`swingIntensity`、`vibrationIntensity`、`selectedPage` 与 `lastSelectedPage` 都仅在内存中存在。退出 App、ProviderContainer 重建或账号存储代际切换后，不承诺恢复上次选择。
- `selectSwingWaveform` / `selectVibrationWaveform` 是控制器主页单频道点击的状态入口；`setSwingIntensity` / `setVibrationIntensity` 更新共享强度并刷新播放器。Resonance 生产路径修改强度必须先经 `SignalModeNotifier`，以遵守会话与信号模式仲裁。
- `applyPresetSelection(swing, vibration)` 是 Resonance 等外部选择界面唯一的成对提交入口。它只接受当前候选中的同频道项目，成功时原子更新两个频道；候选尚未完成返回 `candidatesUnavailable`，任一为空、失效或错频道返回 `invalidSelection`，并完全保留旧状态。`applied` 后调用播放器更新。

**明确不负责的事项**

- 不读写 `ControllerRepository`、DAO、常用槽、波形、同步 state、outbox 或用户偏好；选择操作不发布 `ControllerConfigurationReadRefresh`。
- 不决定 `SignalMode`、会话租约、蓝牙连接可用性或 Resonance/剧情的信号仲裁；这些属于 `SignalModeNotifier`、`SignalControlCoordinator` 与连接流程。
- 不以当前选择推断 `WaveformPlaybackRegistry` 的真实播放事实；波形编辑和槽位提交的播放保护只能查询 Registry。

<br>
<br>

### 2.9 活动设备绑定读取 `activeDeviceBindingProvider`

`activeDeviceBindingProvider` 是当前用户库中**活动设备绑定记录**的只读异步入口，类型为 `FutureProvider<DeviceBinding?>`。它调用 `ControllerRepository.getActiveDeviceBinding()`，不扫描蓝牙、不发起连接，也不代表该设备目前在线。

```text
ControllerEntryScreen watch activeDeviceBindingProvider
      │
      ▼
AsyncValue<DeviceBinding?>
      │
      ├─ loading ───────────────────────────► 加载占位
      ├─ error ─────────────────────────────► 加载占位
      │
      └─ data(binding)
            │
            ├─ binding == null ────────────► FirstConnectionScreen
            │                                （首次连接流程）
            │
            └─ binding != null ────────────► ControllerProductPage
                                             （进入 1.6.2 主页加载）
```

- `DeviceBinding` 仅表达该账号已有一条当前有效的本地绑定记录，包含设备 ID、名称和绑定时间等持久化身份信息；它不能替代 `ControllerConnectionFlowState.isConnected`，更不能作为 BLE 可用、已连接或可播放的判断。
- `ControllerEntryScreen` 用它决定首次进入控制器路由时展示 `FirstConnectionScreen` 还是 `ControllerProductPage`。`null` 是正常的首次使用结果；loading/error 均不能被 UI 降级解释为 `null`。
- 连接成功后，`ControllerConnectionFlowController` 通过 Repository 保存 `DeviceBinding` 并 `invalidate(activeDeviceBindingProvider)`，使入口自动重新判断并切换到主页。该 Provider 不负责这一写入，也不发布 `ControllerConfigurationReadRefresh`。
- 它不依赖控制器目录初始化、波形、常用槽、远端同步或读取刷新 revision；设备绑定变化与控制器配置变更是两条独立数据流。调用它仍要求当前用户库已可访问，用户库打开失败应作为 Provider error 交给入口的加载/恢复边界处理。

<br>
<br>

### 2.10 常用槽读取 Provider `favoriteSlotsProvider`

`favoriteSlotsProvider` 是控制器模块共享的 `FutureProvider<List<FavoriteSlot>>`，提供当前用户库中两个频道全部已提交常用槽位的只读异步视图。它输出的是原始持久化槽位领域模型，不是已过滤的可播放预设，也不是页面编辑草稿。

```text
ControllerConfigurationReadRefresh 的 revision 变化
                │
                ▼
favoriteSlotsProvider
  ├─ 等待 controllerCatalogInitializationProvider = Succeeded
  ├─ 非成功：抛出 ControllerCatalogInitializationReadBlocked
  └─ 成功：ControllerRepository.getAllFavoriteSlots()
                │
                ▼
AsyncValue<List<FavoriteSlot>>
```

- 它与 `waveformsProvider` 共同依赖读取刷新 revision；任一已提交的波形或槽位配置变更发布新版本后，两者均重新从当前用户库读取，避免槽位引用旧波形集合。
- 它先通过初始化门控，再查询 Repository；用户库存储尚在 loading、初始化失败或会话结果 stale 时，不能把旧槽位暴露为可读数据。
- 它不验证槽位位置、波形引用、频道一致性或重复引用，不补空位、不压缩布局，也不写库。初始化/保存事务中的 `FavoriteSlotValidator`、`FavoriteSlotNormalizer` 与 `FavoriteSlotPlanApplier` 才负责这些持久化规则。
- 常用配置编辑页以它建立双频道草稿；`controllerPresetCandidatesProvider` 将它与 `waveformsProvider` 一起交给 `FavoriteSlotPresetResolver`，生成仅用于控制器主页和 Resonance 的有效预设候选。

`favoriteSlotsByChannelProvider(channel)` 是同一读取边界的按频道变体：它同样等待初始化并监听读取刷新，但调用 `ControllerRepository.getFavoriteSlotsByChannel(channel)`。它适用于只需一个频道的局部页面或服务，不能替代双频道配置保存前的最终统一读取与校验。

<br>
<br>

### 2.11 读取刷新 `controllerConfigurationReadRefreshProvider`

`ControllerConfigurationReadRefresh` 是控制器服务层的目标 Riverpod `Notifier`。它用一个仅内存的递增 `revision` 广播“控制器配置已经成功提交，读取视图需要失效并重新读库”。用于生命周期内的数据刷新，状态只属于**当前应用进程、当前 ProviderContainer**，进程或容器重建后可从 `0` 重新开始。

`ControllerConfigurationReadRefresh` 负责向各方业务提供明确的刷新信号；发生修改事务时，应调用 `publishCommittedChange()` 确认刷新，同时必须遵守在事务提交成功后才调用的约定。


`controllerConfigurationReadRefreshProvider` 是 `ControllerConfigurationReadRefresh` 唯一对外的 Riverpod 入口，当前以手写的 `NotifierProvider<ControllerConfigurationReadRefresh, int>` 声明并常驻于 ProviderContainer。其 state 为生命周期中的刷新版本：

- 读取 Provider 使用 `ref.watch(controllerConfigurationReadRefreshProvider)` 建立失效依赖；不应直接以其数值驱动页面展示。
- Provider 装配层使用 `ref.read(controllerConfigurationReadRefreshProvider.notifier).publishCommittedChange` 构造并注入提交后的发布回调。
- Widget 不要读取 notifier、不要直接发布；它们只订阅 `waveformsProvider`、`favoriteSlotsProvider` 等实际数据 Provider。

```text
            发生数据变更
                │（数据库事务已 commit）
                ▼
ControllerConfigurationReadRefresh.publishCommittedChange()
                │
                ▼
        revision += 1
                │
                ├─ waveformsProvider 重新执行 Repository.getAllWaveforms()
                ├─ favoriteSlotsProvider 重新执行 getAllFavoriteSlots()
                └─ favoriteSlotsByChannelProvider(channel) 重新执行按频道读取
```

- 对外最小接口为 `int publishCommittedChange()`：只在写入事务成功提交后递增并返回新 revision。事务回滚、校验拒绝、网络拉取失败或仅内存草稿变化均不得发布。
- 初始化/完全重置协调器、`WaveformMutationCoordinator` 和远程常用配置协调器不依赖 Riverpod 类型；由 Provider 装配层向它们注入 `FutureOr<int> Function()` 发布回调。这样单测可替换回调，并保留“已提交但读取刷新发布失败”的显式结果。
- `waveformsProvider`、`favoriteSlotsProvider` 和 `favoriteSlotsByChannelProvider` watch 此 revision。版本变化只会使读取 Provider 重新查询本地库，不会再次初始化、再次写库或再次请求远端；`ControllerProductPage`、编辑页等 UI 只订阅这些实际数据 Provider，不直接 watch 或发布 refresh。
- 不要与 `waveformConfigSyncVersionProvider` 混淆：后者用于远程 pending/同步展示状态变化；本组件只表示本地 waveform/slot 数据已提交。

<br>
<br>

### 2.12 远程常用配置协调器 `WaveformConfigSyncCoordinator`

`WaveformConfigSyncCoordinator` 是当前会话中远程常用配置的应用层编排服务。它复用现有协调器的 pending、outbox、用户决策与事务应用职责，但重构后**不再持有或调用** `ControllerCatalogInitializationCoordinator`；初始化成功是由 Provider/Launcher 提供的外部前置条件。

它不是 Authority 服务：不选择官方目录来源、不刷新官方目录缓存，也不改变控制器初始化结果。远端不可用或远端配置非法只影响远程同步状态，绝不能阻断本地控制器加载。

**输入、输出与依赖**

```text
启动输入
  当前 SessionLease
  storageEpoch
  ControllerCatalogInitializationSucceeded

依赖
  RemoteWaveformConfigFetcher
  RemoteWaveformConfigNormalizer
  WaveformContentValidator
  WaveformCollectionValidator
  FavoriteSlotValidator
  WaveformConfigSnapshotComparator
  ControllerRepository（读取本地快照/官方索引、持久化同步状态、outbox、最终事务应用）
  WaveformConfigEditingSession

对外状态
  idle / checking / checkedEquivalent
  pendingRemoteConfiguration（按频道，已通过完整校验）
  syncFailure（按频道，仅供日志或非阻塞同步提示）

用户动作
  captureLocalGuards(channels) → Map<channel, hash + revision>
  useLatestCloud(channels, expectedLocalGuards)
  keepLatestLocal(channels)
```

**用户决策可调用方法**

- `captureLocalGuards(channels)`：控制器页准备展示确认弹窗时调用，捕获每个频道当前本地快照的 `hash + revision`。该 guard 随“使用云端”选择传回，防止弹窗停留期间的新本地编辑被远端覆盖。
- `useLatestCloud(channels, expectedLocalGuards)`：用户选择“使用云端”后执行。协调器不复用旧 pending 载荷，而是对所选频道重新 GET，并依次完成规整、内容/集合/槽位校验，再调用 Repository 在同一事务中复核 guard 并应用。
    - guard 一致时，Repository 应用最新远端快照并清除该频道 pending；若最新本地已经与远端等价，则只清 pending，结果为 `alreadyMatched`。
    - guard 不一致时，Repository 返回 `localChanged`：不覆盖本地，保留最新远端为 pending，并将当前本地快照放入 outbox，供后续上传。
    - 远端请求、规整/校验或写入失败仅记录该频道同步失败；其他频道仍可独立完成。
- `keepLatestLocal(channels)`：用户选择“保留当前配置”后执行。协调器先从数据库读取**当前**本地快照进入 outbox，再尝试 POST；只有上传成功后才清除对应 pending。网络或服务端失败会保留 outbox 与 pending，供后续重试。
- 两个方法均检查当前 `SessionLease` 和编辑状态；旧会话返回 `cancelled`，编辑中拒绝执行，避免跨账号写入或在编辑期间覆盖配置。它们只返回 `WaveformConfigResolutionResult` 给 UI 决定 Toast、关闭弹窗和刷新时机，不展示 UI。


**启动、缓存与后台检查时序**

```text
controllerCatalogInitializationProvider = Succeeded
    │
    ▼
Launcher / Provider（同 lease + storageEpoch 仅启动一次）
    │
    ▼
WaveformConfigSyncCoordinator.startForActiveSession()
    │
    ├─ 清除当前用户库遗留的远端检查缓存
    ├─ 重试已有本地上传 outbox
    └─ RemoteWaveformConfigFetcher.fetch(双频道)
            │
            ├─ 频道失败/无网络 ────────────────► 记录非阻塞同步失败；本地页面照常加载
            ▼
       Normalizer → 共用业务校验 → Comparator
            │
            ├─ equivalent ─────────────────────► 记录 checkedEquivalent
            ├─ 编辑中 ─────────────────────────► 记录 deferred（或本地已保存时丢弃）
            └─ different ──────────────────────► 持久化 validated pending，发布给 UI
    │
    ▼
页面仅在控制器页可见、未编辑且无更高优先级弹窗时，展示远程配置选项
```

- App 启动、登录成功、账号切换后的新会话中，Launcher 在初始化 `Succeeded` 后后台启动一次检查；不要求用户先进入控制器页。
- Fetcher 的原始 DTO 只存在于本次调用内，不会被持久化为可供 UI/应用直接使用的缓存；只有通过完整校验且不同的快照才会成为 pending/deferred 状态。
- 每个新会话 generation 都会重新 GET；无网络、超时或服务端失败只结束该频道检查。页面继续展示健康本地配置，不显示初始化失败或重置入口。
- 初始化 `Failed` / `Stale`、账号切换、登出或 storage epoch 改变时，Launcher 不启动或协调器立即丢弃旧会话结果；不得向新账号库写 pending、outbox 或同步错误。


**用户决策**

```text
ControllerProductPage 展示已校验的 remote pending
    │
    ├─ 用户选择“保留本地”
    │       │
    │       ▼
    │   WaveformConfigSyncCoordinator.keepLatestLocal(channels)
    │       │
    │       ├─ 校验当前 SessionLease 且未处于编辑会话
    │       ├─ ControllerRepository.enqueueLatestLocalUpload(channel)
    │       │      └─ 将当前最新本地 snapshot/hash/revision 写入或替换 durable outbox
    │       ├─ POST 对应频道最新本地配置
    │       │      │
    │       │      ├─ 网络/服务端失败 ──► 保留 outbox 与 remote pending；返回 failed
    │       │      └─ 上传成功
    │       │              ▼
    │       └─ Repository 完成对应 outbox、清除 remote pending
    │              └─ 返回 succeeded；UI 关闭/更新选择提示
    │
    └─ 用户选择“使用云端”
            │
            ▼
        WaveformConfigSyncCoordinator.useLatestCloud(channels, expectedLocalGuards)
            │
            ├─ 校验当前 SessionLease 且未处于编辑会话
            ├─ 对所选频道重新 GET → 规整 → 内容/集合/槽位校验
            ├─ ControllerRepository.applyLatestRemoteChannelConfig(snapshot, guard)
            │      │
            │      ├─ guard 一致 ──► 单事务应用远端快照、清 pending
            │      ├─ 已与远端等价 ──► 仅清 pending
            │      ├─ guard 已变化 ──► 不覆盖本地；保留最新 remote pending，
            │      │                    并确保当前本地快照进入 durable outbox
            │      └─ 校验/事务失败 ──► 本地配置不变，记录该频道同步失败
            │
            └─ 返回 succeeded / applied / localChanged / failed / cancelled
                   │
                   └─ UI 按结果刷新提示；仅实际远端应用提交后发布读取刷新
```

- 用户选择“使用远端”时，Coordinator 必须重新 Fetch、规整、校验并比较；随后在 Repository 单事务内复核本地 guard（hash + revision）后才应用。不得复用旧 pending 的内容直接覆盖。
- 用户选择“保留本地”时，Coordinator 将当前最新本地 Snapshot 入 outbox 并 POST；上传成功才清对应 pending，失败保留 outbox 等待后续重试。

**远端合法性、比较**

- Fetcher 成功仅表示响应可被传输层解码；Coordinator 必须用当前已初始化官方索引调用 Normalizer。
- Normalizer 成功后，Coordinator 对候选波形/槽位复用 `WaveformContentValidator`、`WaveformCollectionValidator`、`FavoriteSlotValidator`；任一失败即拒绝该频道远端配置，禁止比较 hash 或写 pending。
- 仅两侧 Snapshot 均有效时调用 `WaveformConfigSnapshotComparator`。等价时更新检查状态；不同才持久化 pending 并由 UI 提供“使用远端 / 保留本地”。


**明确不负责的事项**

- 不触发、等待或重试控制器初始化；不读取 `controllerCatalogInitializationProvider`，由 Launcher 将成功前置条件传入。
- 不展示弹窗、Toast 或错误页面；UI 只消费已校验 pending 状态和用户动作结果。
- 不直接执行 SQL；用户库读写仍通过 Repository，并由 Repository 的写入队列和事务边界保证安全。

<br>
<br>

### 2.13 波形播放注册 `WaveformPlaybackRegistry`

`WaveformPlaybackRegistry` 是进程内、跨功能的播放活动登记服务。它是“哪一条波形正在被实际输出”的唯一事实来源，不负责播放、不读写用户库、不持有 Widget 状态，也不产生提示文案。当前 `WaveformPlayerService` 已在每次预设输出更新时按 `controllerPreset + channel` 登记或清除活动记录；保存常用槽的协调器消费同一实例。共鸣等其他生产者接入时也必须登记到这一实例，不能再从页面选择状态推断播放事实。

播放生产者（控制器预设播放器、共鸣播放器及后续来源）以各自的 `source + channel` 维护一条活动记录：开始输出时登记、波形/强度变化时更新、停止、模式切换、会话释放或播放器销毁时清除。每条活动记录至少包含：`source`、`channel`、可空的 `waveformId`/`waveformKey`、`outputActive` 与 `intensity`。只有 `outputActive=true`、`intensity>0` 且能匹配目标身份的记录才阻塞对应波形修改；无具体波形身份的通用输出不阻塞某一明确 waveform。

Registry 同时提供短时 `tryAcquireMutationLease(targetWaveforms)`：

- 目标正被活动记录播放时，返回不可获取及冲突活动；调用方不得启动数据库写入。
- 没有冲突时，返回必须显式释放的 lease；同一目标在 lease 存续期间不能启动新的播放，也不能取得第二个互斥修改 lease。
- 新建等没有既有波形目标的调用可获取空目标 lease；它只是统一调用形态，不锁定任何播放活动。
- 不同波形可以并行；source 的清除只能移除自身记录，不影响其他来源。所有异常、取消、成功与失败路径都在 `finally` 释放 lease。

Registry 只处理内存中的运行时竞争，不替代数据库的写队列、事务或持久化锁。它可向 Provider 暴露只读活动快照，或以 `isActuallyOutputting(identity)` 提供页面的即时只读保护；其他业务组件不得自行查询页面 Notifier 来判断播放保护。

<br>
<br>

### 2.14 波形修改协调器 `WaveformMutationCoordinator`

`WaveformMutationCoordinator` 是 UI 发起的波形/常用槽修改的应用层入口。它依赖 `WaveformPlaybackRegistry`、`ControllerRepository` 及读取刷新发布回调；不直接执行 SQL，也不实现内容、集合或槽位业务规则。

目标职责覆盖保存 custom 波形编辑和常用槽配置的事务提交入口，对外提供三种入口：
- commitCustomWaveform：对 custom 执行提交期播放/并发保护，调用 Repository 的波形语义化事务，并在成功后发布读取刷新。
- deleteCustomWaveform：对 custom 执行提交期播放/并发保护，调用 Repository 的删除与受影响槽位规整事务，并在成功后发布读取刷新。
- commitFavoriteSlotConfiguration：校验常用槽最终计划不会移除正在实际输出的具名波形；通过后提交常用槽配置事务并发布读取刷新。


**常用槽编辑事务**

- 常用槽提交不取得 Registry mutation lease：它不修改波形内容，只需保证最终槽位布局仍可引用当前实际输出的具名波形。
- Coordinator 查询 `WaveformPlaybackRegistry`，仅处理 `outputActive=true`、可关联具体波形、且频道出现在本次 request 中的活动记录。
  - 活动记录只有 `waveformKey` 时，先只读查询当前波形集合，解析其唯一的 `waveformId`；查询异常返回 `WaveformMutationFailed`，key 不存在或对应多行则保守返回 `WaveformMutationBlocked`。
  - 若本次请求改写活动波形所在频道、但该频道的最终 `FavoriteSlotPlan` 不再引用其 `waveformId`，返回 `WaveformMutationBlocked`；不进入写队列、不写库、不发布读取刷新。UI 保留草稿并提示先停止播放。
  - 最终计划仍引用活动波形时允许提交，包括仅改变其槽位位置的重排；未出现在 request 中的频道不检查，因为本次事务不会改写该频道。
- 播放保护通过后，Coordinator 调用 `ControllerRepository.commitFavoriteSlotConfiguration()`；Repository 在写队列中的单个 SQLite 事务内完成最终波形内容、槽位布局/引用与同步 state 校验和写入。
- Repository 成功提交后才发布读取刷新：
  - 写入或活动 key 解析读取失败返回 `WaveformMutationFailed`。
  - 刷新发布失败返回 `WaveformMutationCommittedButUnpublished`，表示数据库已提交，UI 只能重新读取，不能把它当成未写入而重试。
  - 最终计划无实际配置变更时成功返回，但不发布读取刷新。


**波形编辑事务**

- 既有波形先以 `waveformId + waveformKey` 取得 Registry mutation lease。
- 失败返回带 `WaveformMutationLeaseDenial` 原因的 `CustomWaveformMutationBlocked`，不写库。拒绝情形：
  - 修改包含播放波形，返回 `playbackActive` ，可映射为停止播放提示。
  - 其他请求重叠 mutation 尚未结束，返回 `mutationInProgress` ，可映射为“正在保存或删除，请稍后重试”。
  - Registry 已销毁（例如会话/页面资源正在接入），返回 `disposed` ，可映射为“请重新加载”。
- Repository 成功提交后才发布读取刷新，所有结果都会释放 lease 。
  - 写入失败返回 `CustomWaveformMutationFailed`。
  - 发布失败返回 `CustomWaveformMutationCommittedButUnpublished`，表示数据库已提交，UI 只能重新读取，不能把它当成未写入而重试。
  - 新建波形没有既有持久化目标，因此不取得目标 lease。


**Repository接口**

Coordinator 不从 Repository 抛出的通用异常推断业务含义；它接收并映射 Repository 的类型化 `rejected`（内容、集合、最少槽位等）、`failed` 与 `commit result`：

- lease 拒绝仍直接返回 `blocked`，不进入写队列；
- Repository `rejected` 直接成为可展示的 `CustomWaveformMutationRejected`，不得发布读取刷新；
- 仅成功提交才调用读取刷新发布器；发布器失败只能形成 `committedButUnpublished`，不能重新执行 Repository 命令；
- 成功结果保留 `changedConfigurationChannels`，供页面决定是否触发后台 flush；Coordinator 自身不读取/写入 outbox 或 remote pending。

Coordinator 的测试负责 lease、结果映射和“提交后才发布”，不承担 SQLite 原子性或槽位布局断言。

```text
常用槽 UI command
    ▼
读取 Registry 的实际输出活动（具名且强度大于零）
    ▼
活动波形是否仍在其被改写频道的最终 FavoriteSlotPlan 中？
    ├─ 否 ──► WaveformMutationOutcome.blocked(waveformPlaying)
    │           （保留草稿；不调用 Repository）
    └─ 是 ──► Repository transaction
                    ├─ 业务校验拒绝 ──► failed/rejected
                    ├─ 事务/存储失败 ──► failed(storageFailure)
                    └─ 提交成功 ──► succeeded(commit result)
```

<br>
<br>


### 2.15 后台悬浮控制协调器 `backgroundDeviceControlProvider`

**组件分类与职责边界**

`backgroundControlCoordinatorProvider` 是 Controller 应用层的有状态协调器入口，由 `BackgroundControlCoordinatorOwner` 和 `BackgroundControlCoordinator` 管理状态和流程，组件路径为 [`background_control_coordinator_provider.dart`](../../lib/features/controller/application/providers/background_control_coordinator_provider.dart)。其生命周期覆盖当前账号会话，不随产品页创建、销毁或切换而重置；依赖方向遵循 [Device 设备管理 1.1 职责边界](Device设备管理.md#11-职责边界)，由 Controller 消费 Device 的公开接口。

协调器负责悬浮控制的权限流程、全局开关、应用生命周期决策、产品投影消费、Flutter / Android 状态同步、原生操作分发及窗口清理。产品展示数据由 `backgroundControlProductsProvider` 派生，协调器根据数据和事件决定下一步动作；设备连接、输出授权、仲裁、帧提交与安全停止由 Device 链路承担。悬浮窗调节动作使用 Controller 的 `preset` 控制链路，输出来源为 `DeviceOutputOwner.preset`。

协调器不持有 `BuildContext`，不直接构建弹窗或 Toast。UI 展示权限说明、帮助及操作反馈，并将确认 / 取消意图交回协调器；系统权限查询和打开设置由协调器通过 Bridge 执行。应用级监听向协调器转发前后台事件，授权返回后的处理不依赖发起操作的产品页仍然存活。页面加载、配置同步弹窗、编辑、滚动和路由交互仍由页面负责。

```text
ONE / MIO 卡片下方入口、权限说明 UI
          ↕ 开启 / 确认 / 取消意图与展示反馈
backgroundDeviceControlProvider ← 应用级生命周期事件 / 账号会话
          ↑
backgroundControlProductsProvider ← Device 事实 / Controller 状态
          ↕
BackgroundDeviceControlBridge ↔ Android FloatingControlManager
          ↓ 原生控制操作经协调器校验、分发
ONE / MIO Controller 控制状态及输出服务
          ↓
Device 公开动作、状态和 grant 契约 → 输出仲裁及设备输出
```

<br>

**产品与入口规则**

整个应用只有一个悬浮控制会话和一个原生悬浮窗。入口按所在产品校验是否可用，首帧显示全部当前已连接、受支持的产品；本次窗口显示过程开始后，已展示产品始终保留区块，新增连接补入区块，断连仅改变连接状态和操作资格。入口来源不作为窗口的持续绑定目标，浏览其他卡片、路由变化和入口页面销毁均不关闭窗口或切换控制对象。

连接策略允许 ONE、MIO 各连接一台，双产品同时在线时，同一面板展示两个独立产品控制区。

| 开启前的连接情况 | 产品卡片下方入口 | 首帧悬浮窗内容 |
| --- | --- | --- |
| 仅 ONE 连接 | ONE 可开启；MIO 显示“当前产品未连接”，点击仅提示 | ONE 摇摆、震动控制区 |
| 仅 MIO 连接 | MIO 可开启；ONE 显示“当前产品未连接”，点击仅提示 | MIO 单路震动控制区 |
| ONE、MIO 均连接 | 两个入口可开启，展示同一全局开关状态 | ONE 与 MIO 两个控制区 |
| 均未连接 | 两个入口均显示“当前产品未连接”，不能开启 | 不能新建窗口；已显示的窗口不因全部断连而关闭 |

入口标题使用“悬浮控制”；系统授权状态与本次悬浮控制的开启状态分开表达。未连接卡片展示不可用提示，不把其他产品已开启的全局状态呈现为该卡片可操作的开启状态。临时目标不可用须使用对应原因说明，不能一律显示为未连接；剧情等来源的输出仲裁结果由 Controller 申请结果反馈，不在入口根据其他 owner 身份预测或阻止申请。

<br>

**状态与操作契约**

协调器通过不可变状态模型 [9.6.1 `BackgroundDeviceControlUiState`](#961-悬浮控制状态模型-backgrounddevicecontroluistate) 发布单一阶段，入口开关和处理中状态由阶段派生。

| 阶段 | 含义与入口表现 |
| --- | --- |
| `off` | 未开启，可连接产品的入口允许发起开启 |
| `awaitingPermissionConfirmation` | 等待用户确认权限说明，UI 宿主可消费本次说明展示请求；记录待授权产品及其精确连接身份 |
| `awaitingSystemPermission` | 用户已确认，正在打开系统设置或等待设置返回；不得再次展示权限说明 |
| `activating` | 正在构造快照、显示窗口和退后台，入口显示处理中，避免重复提交 |
| `on` | 窗口显示及首次退后台流程成功完成，各已连接产品入口同步为开启 |
| `closing` | 本次窗口正在失效与清理，完成后进入 `off` |
| `cleanupFailed` | 清理失败或超时，开关关闭、停止控制；用户可重试、重启 App 或暂不处理，只有再次开启浮窗受限 |

协调器持有账号 `SessionLease` / `sessionGeneration`、开启代次 `activationGeneration`、悬浮控制阶段、待授权产品及连接信息、本次窗口的产品成员集合和最新产品快照；等待授权、开启中和开关状态由阶段派生。产品成员集合只记录展示过哪些 `productId`，不保存在线资格、旧连接目标或旧强度，窗口关闭后清空。全局只有一个悬浮窗，返回 App 即关闭，再次使用必须手动开启。运行状态只在内存保存，重新登录或进程重新启动后不自动开启。

所有操作经同一协调器收口。阶段和展示反馈属于可订阅状态；UI 确认、原生回调及异步结果依据当前账号、阶段和等待授权状态处理。开启、关闭及窗口同步串行执行，处理中不接收重复开启，关闭未完成不开始下一次开启。

**唯一浮窗与对象复用**

- Android 全局只有一个 `FloatingControlManager`，只持有一个 `FloatingWindow` 对象；该对象可跨多次开启复用。关闭时移除其浮标、展开面板及缓存，复用对象不保留上次的产品状态或控制资格。
- 显示调用幂等：同一次开启重复显示只更新 / 使用当前对象，不创建另一个对象，也不向 `WindowManager` 重复附着同一视图。所有窗口变更在 Android 主线程串行执行。
- 进入 `closing` 后立即拒绝控制和新开启，确认浮标与展开面板均已从 `WindowManager` 移除后才完成关闭。移除失败不能吞掉异常、丢弃仍持有视图的引用或创建另一个浮窗；保留关闭失败状态供清理，成功后才接受用户重新开启。
- 每次接受新的手动开启请求时，`activationGeneration` 在当前账号内递增且不复用，授权等待和显示过程使用同一代次。它标识此次开启，不标识对象；同一 `FloatingWindow` 对象可先后服务多个代次，不维护多实例注册表。
- 关闭或取消时立即使本次代次不再接受控制。窗口命令和窗口产生的回调携带 `sessionGeneration + activationGeneration`，Flutter / Android 均只处理与当前开启匹配的消息；上一代点击、同步、关闭或返回 App 操作不得影响重新开启后的浮窗。

“只有一个对象 / 已附着浮窗”由唯一持有者、幂等显示和关闭确认保证；“上一次开启的延迟消息不能被当作本次操作”由开启代次校验保证。二者同时成立，具体协议见第 9 节。

<br>

| 输入事件 / 意图 | 协调器处理 |
| --- | --- |
| 从产品入口请求开启 | 复核入口产品的当前连接与精确会话，检查平台、阶段和权限，启动一次开启操作 |
| 用户确认权限说明 | 校验账号、开启代次及 `awaitingPermissionConfirmation` 阶段，先同步切换为 `awaitingSystemPermission`，再调用 Bridge 打开系统设置；重复确认被忽略 |
| 用户取消权限说明或本次开启 | 清除等待授权状态，回到 `off`；若已创建窗口则进入关闭流程 |
| 权限说明 UI 宿主销毁 | 宿主携带其绑定的账号 / 开启代次通知 coordinator；匹配且仍处于说明确认或系统授权等待阶段时，取消本次开启、清除等待信息并回到 `off`，不交给新宿主继续恢复 |
| 系统授权通知 / 应用恢复前台 | 仅在 `awaitingSystemPermission` 检查授权结果；`awaitingPermissionConfirmation` 不跳转设置、不自动继续开启，其他阶段按各自生命周期处理 |
| 产品投影变化 | 显示请求在途时记录变化，附着后立即补同步；已展示产品保留区块并更新连接状态，新增连接加入本次成员集合，不因断连关闭窗口 |
| 原生档位操作 | 仅在 `on` 阶段复核账号、产品、精确会话及通道后交给 Controller |
| 关闭 / 原生“打开 App” / 普通返回 App | 关闭并清理浮窗，保留设备强度，重新使用须手动开启 |
| 账号会话终止 | 撤销账号代际，关闭并清理浮窗，再继续设备安全停止和断连 |
| 用户选择重试清理 | `cleanupFailed → closing`，幂等清理同一个浮窗，不递增开启代次；成功进入 `off`，失败 / 超时回到 `cleanupFailed` |
| 用户选择重启 / 暂不处理或关闭提示 | 不自动退出、不清除清理阻塞；重启须由用户确认执行，暂不处理只关闭提示，不影响其他 App 功能 |

`off → awaitingPermissionConfirmation → awaitingSystemPermission → activating → on` 是需要系统设置授权时的开启路径，已有权限时从 `off` 直接进入 `activating`。用户确认说明后若复查权限已满足，可直接进入 `activating`。取消、设置跳转失败或返回后仍未授权均收敛为 `off`，不自动重弹说明；已创建窗口的关闭经 `closing → off` 完成。关闭先使操作失效再异步清理，不能等待隐藏窗口返回后才拒绝旧操作。

“关闭并清理浮窗”包含：立即关闭开关并停止接受档位操作，清除等待授权和待授权连接信息，停止安排面板同步，移除浮标与展开面板，释放原生视图引用并清空产品区块缓存，完成后进入 `off`。未创建窗口时移除视图为空操作，等待状态仍须清除。普通关闭保留设备当前强度；账号退出、断连导致的设备输出清理由相应业务链路负责。

**清理失败的用户选择与兜底**

清理失败或超过清理超时（默认 5 秒，由 Bridge 配置）进入 `cleanupFailed`，停止进度展示并提供下列选择；同一失败不因 rebuild 或恢复前台反复弹出提示。

| 用户选择 | 行为 |
| --- | --- |
| 重试清理 | 每次点击执行一次幂等清理，先检查浮标 / 面板是否已脱离，已移除则直接成功；其余视图继续移除。任意时刻只有一个清理任务，重试期间防重复点击；成功后回到 `off`，仍须用户重新开启 |
| 重启 App | 明确说明需要完整退出当前 App 进程后重新打开，由用户确认或自行执行；不能仅退后台、返回首页或重建 Activity，也不未经选择自动退出 |
| 暂不处理 / 关闭提示 / 不选择任何操作 | 保持 `cleanupFailed`，不强制重试或退出；其他功能继续可用，浮窗入口展示失败说明，可再次打开同一选择提示 |

不做后台无限重试或复杂恢复链。每次重试仍受同一超时约束；失败 / 超时再次提供选择，不伪装清理成功。超时后的原生晚到完成只更新仍匹配的清理上下文，不能操作后续开启的浮窗。

若前次原生清理仍在途，重试先复核 / 等待同一个任务，不并行发起第二次移除；已清理成功的晚到确认可解除对应阻塞。提示可关闭，用户不选择重试或重启时不自动执行任一动作。

清理阻塞是当前进程内唯一浮窗的状态，不持久化。切换账号或 Activity 重建不能直接重置为 `off`、丢弃原生引用或另建窗口；它们也不强制发起清理重试。账号退出的设备清理照常执行，用户仍可选择重试或完整重启。完整退出进程后，系统移除该进程所属浮窗；冷启动从无窗口、无等待授权、无清理阻塞的 `off` 开始，不恢复原生窗口缓存或自动开启。

<br>

<br>

**开启与授权链路**

- 点击入口后，先检查该卡片产品的当前连接事实；未连接则提示“当前产品未连接”，不借用其他产品的连接开启。全局已开启时直接进入关闭流程；全局未开启时再校验目标和能力等开启前置条件，不满足则反馈具体原因。关闭浮窗不申请设备输出权。
- 检查 Android 平台和系统悬浮窗权限。无权限时进入 `awaitingPermissionConfirmation`，发布以当前账号和开启代次关联、只消费一次的权限说明展示请求。UI 宿主先登记该请求正在展示，再弹出说明；普通 rebuild、重复订阅或恢复前台不重复消费同一请求。
- 确认 / 取消携带展示时捕获的账号及开启代次，且仅在仍为 `awaitingPermissionConfirmation` 时接受。确认后先同步退出说明阶段，再调用 Bridge 打开系统设置；取消则清除等待信息并回到 `off`。说明关闭产生的迟到取消、重复确认和上一代 UI 回调不能覆盖后续阶段。
- 本次权限流程绑定的应用级说明 UI 宿主实际销毁时，必须向 coordinator 通知取消。账号 / 开启代次匹配且阶段仍为 `awaitingPermissionConfirmation` 或 `awaitingSystemPermission` 时，立即使本次开启失效、清除待授权产品、连接信息及展示请求，回到 `off`；后续确认、授权查询结果和设置返回均不能恢复本次开启。新宿主不重放该说明请求，重新开启须由用户操作。
- 从系统设置返回或收到原生授权通知时，只有 `awaitingSystemPermission` 才查询权限、账号 lease、开启代次及发起产品的 `logicalDeviceId + connectionSessionId`，归并处理重复通知。原产品断开、连接替换、账号变化或用户取消则结束本次开启；返回后仍无权限则回到 `off`，不重新弹说明。关闭后不能因系统权限已授予而自动重开。
- 显示请求发出前复核发起产品的精确连接资格，从 `backgroundControlProductsProvider` 当前列表中选出已连接产品，初始化本次产品成员集合并构建首帧。产品字段全部由投影提供，协调器只选择展示成员。读取投影不授予输出资格，是否能操作仍由精确目标校验及 Controller 输出申请结果决定。
- 以完整快照显示唯一的原生窗口。显示请求在途时持续记录产品变化；附着成功后立即发送一次最新完整快照，补齐新增连接、断连及强度变化，再请求退后台。此后 `activating` 与 `on` 均持续同步，不以进入 `on` 作为开始同步的条件。首次补同步失败按窗口操作失败关闭清理，不能带着未同步的首帧继续开启。
- 只有当前代次已观察到应用进入后台、退后台命令成功完成且之后未返回前台时，才进入 `on`。用户已返回、权限 / 窗口失效或命令失败均关闭并清理浮窗，不能凭迟到命令结果恢复为开启。显示请求发出后的产品断连仅更新区块，不再要求入口产品保持原连接才能完成开启。
- 每个异步完成点都复核捕获的账号、开启代次及阶段；授权等待和显示请求发出前复核入口连接，档位控制始终复核当前精确连接。授权通知与应用恢复通知合并处理，不能重复创建窗口或重复退后台。取消后先完成在途开启的收尾及浮窗清理，再允许用户重新开启。

入口产品身份只参与权限等待及显示请求发出前的开启资格校验；开始显示后，各产品独立随连接事实更新。

<br>

**产品投影、状态同步与控制分发**

协调器订阅 [2.16 悬浮控制产品投影](#216-悬浮控制产品投影-backgroundcontrolproductsprovider) 的不可变候选列表，按本次窗口成员集合选出展示产品，将变化封装为原生窗口快照。产品、连接状态、通道、档位和可用性由投影统一组合；协调器负责展示成员、唯一窗口的开关和同步顺序。显示请求在途时记录变化但不向尚未附着的窗口同步；`showFloatingWindow` 返回附着成功后，无论是否收到变化通知，都补发最新完整快照，随后在 `activating` / `on` 持续同步。关闭时先停止安排新同步，再完成在途同步收尾并清理浮窗；同步任务只能更新已显示的浮窗。

同步队列保存待执行任务及其预期账号 / 开启代次，不保存提前构造的完整产品快照。每个任务实际执行发送时，先复核身份和阶段，再读取最新产品投影，将其中新增已连接产品补入本次成员集合，选取成员条目并构造快照；普通订阅同步和档位操作的强制响应使用同一规则，不能用排队前的数据覆盖其他通道的新状态。

开启流程的异步等待不能阻塞产品变化归约；附着前的变化合并为最新事实，无需逐条回放。附着后按窗口命令顺序同步，等待退后台命令完成期间仍允许执行面板同步和取消，不能把整个 `activating` 流程占作一个阻塞同步队列的长任务。

窗口关闭时，投影变化只更新可读取的产品事实，不自动显示窗口或启动输出。显示请求发出时用首帧产品初始化成员集合，此后观察到新产品已连接即加入，本次窗口期间不因断连删除成员；同步时读取这些成员的最新投影并发送完整列表。成员集合仅决定区块是否展示，不提供设备控制身份。目标暂不可用但仍连接的产品保留区块并更新不可用原因，不能根据 `canControl == false` 或授权拒绝推断已断连。

ONE 展示 `swing`、`vibration`；MIO 展示 `vibration`，实际渲染还须符合该设备能力。强度使用 `0 / 33 / 66 / 100` 四档，按 Controller 的强度到档位映射展示。悬浮窗提供当前预设的强度调节，不提供预设切换。打开、展开窗口和新增产品区块均不修改预设或启动输出；档位是 Controller 控制状态投影，不宣称为硬件遥测值。

原生点击携带精确设备身份和通道，由协调器校验后分别调用 ONE 的 `setSwingIntensity` / `setVibrationIntensity` 或 MIO 的 `setStrength`，显式传入设备及连接会话。强度状态按产品更新，不因另一产品的投影变化重绑 target；输出申请范围、逐设备授权、交接和失败处理遵循 [1.6.4 波形与强度操作](#164-波形与强度操作)，协调器不另建授权规则。

原生发送操作后，共享 Controller 立即更新目标强度，coordinator 将该目标状态同步回浮窗，授权和提交结果随后更新。档位变化表达用户设定，不等待授权完成，也不代表外设已执行。明确拒绝或失败时，由共享 Controller 状态统一收敛后再次同步；coordinator 和原生面板不各自维护回滚值，不读取 Manager、转交 grant 或绕过 Device 仲裁直接写 BLE。

<br>

**桥接协议与会话隔离**

`BackgroundDeviceControlBridge` / `BackgroundControlHost` / `FloatingControlManager` 以带产品区块列表的窗口快照同步状态。账号代际决定账号会话有效性，开启代次区分同一账号下先后两次开启；窗口命令串行处理，原生只维护一个可复用的浮窗对象。

双向方法、传输字段、返回结果和失效顺序统一遵循 [第 9 节 Android 悬浮控制桥接契约](#9-android-悬浮控制桥接契约)。

原生控制回调至少携带以下字段：

```text
sessionGeneration
activationGeneration
productId
logicalDeviceId
connectionSessionId
channel
intensity
```

回调中的账号、开启代次和设备身份在用户操作产生时捕获，不能在延迟处理时从复用对象读取当前代次并替换。Flutter 仅在全局开关开启时核对账号 lease、开启代次、产品、精确连接、支持通道和强度范围后分发；关闭期间或旧账号、旧开启代次、旧连接的操作直接丢弃。

显示、同步、关闭清理和退后台通过桥接方法执行。返回 App 后关闭并清理浮窗；再次开启必须等待清理完成并由用户重新操作。账号退出先通过 `invalidateSession` 撤销账号代际，再执行浮窗和设备清理。

<br>

**应用生命周期接入**

- 应用级监听只向协调器转发悬浮控制所需的生命周期事件。协调器不接管页面的完整 `initState`、`dispose` 或其他业务生命周期处理。
- `resumed` 到达时，`awaitingSystemPermission` 复核设置返回结果并归并原生授权通知；`awaitingPermissionConfirmation` 保持等待用户确认，不重复弹说明或自行打开设置；其余阶段按当前生命周期处理。
- `activating` 只表达启动尚未完成，不能作为忽略返回前台的条件。每次开启记录退后台请求、实际进入后台和随后返回前台的事实；首次进入后台继续启动，之后返回前台立即取消本次开启，具体规则见 9.3.2。
- 悬浮窗处于 `on` 时，普通返回 App 或点击原生“打开 App”均关闭浮窗和开关，保留设备强度；随后再次退后台不自动恢复，必须重新点击开启。页面切换、页面销毁，以及系统弹窗引起的短暂失焦，不独立触发关闭。
- 权限说明由唯一应用级 UI 宿主处理，只在 `awaitingPermissionConfirmation` 消费当前账号 / 开启代次的说明请求，并记录已消费 / 正在展示，不能每次读取到阶段就再次弹窗。进入 `awaitingSystemPermission` 后不再产生该说明请求；发起页面卸载不影响宿主，迟到确认 / 取消必须校验代次和阶段。
- 普通产品页销毁或 UI rebuild 不等于权限说明宿主销毁。只有绑定本次权限流程的应用级宿主实际 `dispose` 才触发上述取消；确认后正常关闭说明弹窗、打开系统设置和应用暂时失焦都不是宿主销毁。流程已进入 `activating` / `on` 后，说明展示职责已结束，迟到的宿主释放通知不能关闭已交接的浮窗；上一账号 / 代次的通知同样忽略。

原生窗口失效和权限撤销通过 9.3.1 的检查点、开启期间默认 2 秒的检查及 `onFloatingWindowInvalidated` 发现。接收事件后立即禁止当前代次交互，coordinator 关闭并清理浮窗；清理失败进入 `cleanupFailed`，不自动重新开启，也不直接修改设备目标强度。

<br>

**断连处理与连接变化**

本次窗口开始显示后，产品成员只增不减，直到窗口关闭时统一清空。保留区块只保留展示位置，不保留旧连接的操作资格，也不自动连接或重试设备。

- 产品进入断开中、断开、连接中时，立即停止接受该产品控制并拒绝旧精确会话的后续操作；只保留原尺寸区块、产品标题和连接状态，不显示通道按键或旧档位，按连接视图显示“断开中”“未连接 / 已断开”“连接中”。其他已连接产品继续可用。
- 最后一个产品断开也不关闭窗口、不改变全局开启阶段；所有区块显示对应连接状态并禁用控制。浮标的展开、收起和“打开 App”仍可用，用户可以关闭窗口；普通返回 App 仍按既定规则关闭。
- 断连发生在权限等待期间或显示请求发出前，若发起产品的精确会话已失效，则取消此次开启。显示请求发出后不再以入口连接作为整个窗口的存续条件；在途变化于附着后补同步，已附着的 `activating` / `on` 窗口直接同步连接状态。
- 同产品重连在原区块内绑定新的精确会话，旧回调永久失效；读取新会话 Controller 状态，不恢复旧强度、不自动启动输出。新增已连接产品补入成员集合，仍按统一产品顺序排列。
- 窗口关闭后清空成员集合，下一次手动开启仅选取当时已连接产品；此前离线区块不跨开启保留。Controller 与 Device 负责断连后的强度清零、停止生产及授权撤销，区块保留或状态更新均不代表安全停止已完成。

| `connectionStatus` | 原生产品区块表现 |
| --- | --- |
| `disconnected` | 仅保留区块、标题及“未连接 / 已断开”等统一文案，不显示通道按键；两种文案不对应不同连接资格 |
| `connecting` | 仅保留区块、标题及“连接中”，不显示通道按键 |
| `disconnecting` | 仅保留区块、标题及“断开中”，立即隐藏通道按键并拒绝控制 |
| `connected` | 显示已连接；还须满足当前精确目标及能力可用条件才允许控制 |

| 事件 | 处理约定 |
| --- | --- |
| 切换产品卡片、进入其他页面、入口页销毁 | 保留当前会话与窗口，由应用级协调器继续管理 |
| 窗口开启期间新增产品连接 | 新增对应控制区，保留该产品当前状态，不自动启动输出 |
| 产品断开或处于连接 / 断开过渡 | 保留产品区块，更新连接状态并禁用控制，立即拒绝旧会话操作；其他产品保持可用 |
| 最后一个产品断开 | 保留窗口及全部已展示区块，控制均不可用，不自动关闭或发起重连 |
| 同产品重连 | 在原区块绑定新连接会话，拒绝旧回调，不恢复旧强度或输出；已关闭窗口不因重连自动开启 |
| 用户关闭悬浮控制 | 关闭开关、清除等待授权状态并隐藏窗口，保留设备当前强度 |
| 点击“打开 App”或从桌面返回 App | 关闭窗口及开关，保留设备强度；再次使用须由用户手动开启，后续退后台不自动恢复 |
| 从权限设置返回或本次开启引起的前后台过渡 | 按当前操作阶段处理，不误当作普通返回而关闭刚创建的窗口 |
| 系统权限撤销或窗口显示失败 | 原生拒绝操作并反馈失效，Flutter 收敛为关闭；不把窗口关闭等同于设备停止 |
| 退出登录、切换账号 | 先撤销悬浮控制及原生回调资格，再由会话清理链路执行设备输出安全停止和断连；隐藏窗口失败不能阻止后续清理 |

<br>

**组件协作与职责分工**

| 组件 | 职责 |
| --- | --- |
| `ControllerBackgroundControlCard` | ONE / MIO 共用入口，展示本产品连接状态、全局开关、处理中状态和不可用提示 |
| `ControllerProductPage` / UI 展示宿主 | 展示入口、权限说明和操作反馈，转发开启及确认 / 取消意图；页面生命周期不控制窗口开关 |
| 应用级生命周期监听 | 接收应用前后台事件并转发协调器，不自行决定开启或关闭 |
| `backgroundDeviceControlProvider` | 账号会话内的全局协调器，管理悬浮权限流程、阶段状态、应用生命周期决策、连接变化和原生操作分发 |
| `backgroundControlProductsProvider` | 只读产品投影，组合设备事实和控制状态，不保存连接事实或输出授权 |
| `BackgroundDeviceControlBridge` / `BackgroundControlHost` | 传递账号代际、产品快照及精确连接控制回调，执行窗口命令 |
| Android 产品控制区 | 按 7.7 采用相同尺寸区块，ONE 在上、MIO 在下纵向排列，MIO 单个“吮吸”按键居中；按快照绑定连接状态及通道操作 |
| `FloatingControlManager` | 管理唯一窗口的显示、隐藏、拖动、吸边、展开收起及多个产品区块 |
| ONE / MIO Controller 状态与输出服务 | 处理各产品的强度状态、预设波形和 `preset` 输出，消费 Device 授权、仲裁及提交结果 |

<br>

**验收约束**

- 仅 ONE、仅 MIO、双产品和无连接四种组合的入口、面板符合产品表；从任一可用入口开启所得内容一致。
- 切换或销毁入口页面不关闭窗口、不改变目标；断开一个产品保留区块并禁用控制，另一个仍可控制。
- 权限拒绝、取消、重复通知、授权期间断开或账号变化均正确收敛，无重复窗口或错误退后台。
- 权限说明阶段的 rebuild / 重复订阅只展示一次；确认先切阶段再跳设置，等待系统授权时不重弹，返回未授权或设置跳转失败回到 `off`；旧弹窗的确认 / 取消及重复恢复事件不覆盖当前阶段。
- 协调器不持有 `BuildContext`；权限 UI 的重复订阅和迟到确认不重复弹窗、不恢复失效开启。仅发起页面销毁时，授权返回仍由存活的应用级宿主链路处理；权限宿主实际销毁时取消本次权限开启并回到 `off`。
- 验收区分说明阶段 / 系统设置等待阶段的宿主销毁、普通产品页销毁、确认后正常关闭弹窗、进入 `activating` 后的宿主释放及旧代次销毁通知；取消后的迟到授权成功不得恢复开启。
- 单产品 / 全部产品断开均保留已展示区块，按连接状态禁用控制并拒绝旧会话操作；连接中、断开中和重连均在原区块更新。全部断连不关闭窗口，重连不恢复旧强度或输出；窗口关闭后旧区块不跨开启保留。
- 首帧发出至附着成功、附着后至退后台完成两个时间段，分别覆盖新增连接、断连、会话替换及强度变化；附着后立即补同步最新完整状态，`activating` 期间继续同步，入口产品断连不再取消已开始显示的窗口。
- ONE 两通道与 MIO 单通道操作互不串设备；目标强度立即同步，明确输出拒绝或失败后由共享状态统一修正，UI 不长期保留已失败且无有效授权的正强度。
- 控制页状态变化能同步到窗口，窗口操作经确认后能同步回控制页；打开窗口不改变预设或强度。
- 返回 App 关闭窗口和开关，后续退后台不自动显示；清理中不接受重复开启，清理完成后可由用户重新开启。设备重连不恢复缓存强度，旧账号和旧连接操作仍被拒绝。
- 同一对象多次开启始终只保留一个浮窗；重复显示不重复附着，关闭确认前不能再次开启。旧开启代次的点击、同步、关闭和返回 App 回调即使晚于重新开启到达，也不得修改或关闭当前浮窗。
- 普通返回 App、权限返回和开启导致的生命周期过渡分别覆盖；退出账号时窗口清理失败仍继续设备安全清理。

<br>
<br>

### 2.16 悬浮控制产品投影 `backgroundControlProductsProvider`

`backgroundControlProductsProvider` 是 Controller 应用层的只读派生 Provider，输出受支持 ONE / MIO 的不可变候选列表 `List<BackgroundControlProduct>`，包含未连接产品的状态。它将各产品连接视图、Device 的连接及能力事实与 Controller 控制状态组合为展示数据；输入变化时重新计算，结果与入口来源、当前页面、悬浮开关和系统授权状态无关。coordinator 首次显示只选已连接候选，此后保留本次已展示成员并补入新增连接；候选列表不等于每次都展示全部受支持产品。

**输入、输出与依赖**

| 输入 | 用途 |
| --- | --- |
| `deviceConnectionRuntimeCatalogProvider` | 获取当前运行时连接及其 `product`、`logicalDeviceId`、`connectionSessionId`，不以产品连接历史代替在线事实 |
| 各产品 Controller 连接视图 | 获取 `DeviceConnectionStatus`，区分未连接、连接中、断开中、已连接；不以 runtime 是否存在单独推断完整连接阶段 |
| `deviceContextProvider(logicalDeviceId)` | 获取 Device 已确认的产品能力和支持通道，不根据名称或页面类型猜测能力 |
| `deviceTargetProvider(logicalDeviceId)` | 投影精确设备目标的当前可用性及原因，不取得输出授权 |
| ONE / MIO Controller 状态 | 获取各产品当前强度和控制结果，按精确连接会话关联展示数据 |
| `ControllerProductPresentationOrderProvider` | 按统一产品顺序排列区块，不使用入口产品、最近连接时间或回调顺序排序 |

```text
产品连接视图 / RuntimeCatalog ──► 连接阶段及当前精确会话
Device Context / target ─► 产品能力及目标可用性
ONE / MIO 控制状态 ──────► 通道强度和控制结果
统一产品展示顺序 ────────► 稳定区块顺序
                 │
                 ▼
   backgroundControlProductsProvider
                 │
                 ▼
   不可变 List<BackgroundControlProduct>
                 │
                 ▼
   backgroundDeviceControlProvider
     ├─ 首帧选取已连接产品，记录本次展示成员
     ├─ 附着后立即补同步，activating / on 持续同步
     └─ 断连保留原区块，新增连接补入成员，关闭后清空成员
```

`BackgroundControlProduct` 与其通道条目是展示数据契约，不持有 target、grant、播放器或可写控制对象。完整字段、数据来源和状态边界见 [9.6.2 产品区块模型](#962-产品区块模型-backgroundcontrolproduct) 与 [9.6.3 通道展示模型](#963-通道展示模型-backgroundcontrolchannel)。核心字段语义如下：

| 字段 | 语义 |
| --- | --- |
| `productId` | 受支持的 `OmaoProductId`；在线身份须经 Device 确认 |
| `displayName` | 产品控制区的展示名称 |
| `connectionStatus` | `DeviceConnectionStatus`，供 UI 展示连接阶段，非已连接状态均不能控制 |
| `logicalDeviceId`、`connectionSessionId` | 已连接时成对提供当前精确身份，用于状态关联和操作回传；其他连接阶段均为空 |
| `channels` | 不可变通道列表；每条包含强类型 `WaveformChannel`、当前强度和按 Controller 规则映射的档位 |
| `canControl`、`disabledReason` | 设备目标及能力是否具备操作条件；可用时原因为空，不可用时返回类型化原因供展示层映射文案 |

<br>

**投影规则与更新边界**

- 按受支持产品配置提供 ONE / MIO 候选及各自当前连接状态；无连接时仍有不可操作的候选，但不能据此开启窗口。产品配置只提供产品标识和展示名称，在线资格、能力及精确目标必须来自当前 Device 事实，不以历史 binding 或窗口缓存补齐。
- 仅 `connectionStatus == connected` 且具备有效当前精确会话时提供连接身份；连接中、断开中和未连接候选均清空控制身份，`canControl == false`，附带连接未就绪原因，`channels` 固定为空。已连接但能力无法确认时 `channels` 同样为空，展示具体不可用原因，不从旧窗口缓存补齐按键或档位。
- 当前连接存在但能力上下文仍在加载、读取失败或目标暂不可用时，保留对应产品区块并表达具体不可用原因，不伪装成断开或支持全部通道。不能仅按 `readyOutputDevices` 过滤后把临时输出不可用的产品从面板移除。
- 能力确认后，ONE 投影 `swing`、`vibration`，MIO 投影 `vibration`，并与设备实际支持通道取交集。未知产品、产品冲突或不支持的通道不得回退到另一产品或任意设备。
- 强度来源是对应产品当前连接会话的 Controller 状态，不是硬件遥测值。重连后不能将旧 session 的非零强度关联到新条目；状态尚未归属新会话时按不可用表达，等待 Controller 完成状态对齐。
- `canControl` 只表达操作前置条件，不保证后续授权或写入成功。投影不读取其他来源的 owner 身份来预测仲裁或禁止用户申请；当前预设操作的等待、拒绝和失败由 Controller 控制结果回传，不将拒绝直接解释为设备断开。
- 连接新增、移除或会话替换，产品能力、目标可用性、通道强度和相关控制结果变化时重新计算。按展示字段做语义比较，忽略不影响面板的遥测变化和对象重建，避免无效的原生同步。
- 输出列表和通道列表均不可变；投影不保存可变产品缓存。监听由消费者持有，产品页销毁不终止应用级协调器的订阅；账号切换后只消费新会话事实，不重放上一账号的区块或强度。

<br>

**与悬浮控制协调器的分工**

| 事项 | 产品投影 | 悬浮控制协调器 |
| --- | --- | --- |
| 当前有哪些产品、通道、档位和不可用原因 | 从输入派生数据 | 消费数据并同步窗口 |
| 权限、开关阶段、应用前后台 | 不参与 | 管理流程与状态 |
| 单窗口开关与原生桥接 | 不管理、不调用 | 串行处理开启、同步和关闭，发送窗口命令 |
| 原生调节操作 | 不处理写操作 | 校验精确会话后分发 Controller 操作 |
| 断连 / 重连过渡 | 更新连接状态、清空无效控制身份并重算通道数据 | 保留本次成员区块，同步连接状态；全部断连也不关闭窗口 |
| 本次窗口展示成员 | 不保存窗口成员或上次窗口缓存 | 首帧选已连接产品，之后补入新增连接；只记录产品标识，关闭后清空 |

例如本次窗口已展示 ONE、MIO，ONE 断开后，投影将 ONE 更新为不可操作的未连接状态；协调器仍发送两个区块，MIO 继续可控。若本次仅展示 ONE，未连接的 MIO 候选不会自行出现在窗口中；MIO 后续连接成功才加入本次成员集合。读取投影本身不会显示、隐藏窗口或改变设备输出。

投影不监听原生事件、不调用 MethodChannel、不请求权限、不主动读写 BLE、不申请或释放 grant，也不写 Repository、DAO 或用户偏好。账号 `SessionLease` 和悬浮控制阶段由协调器持有，全局开关、等待授权和开启中状态由阶段派生。

<br>

**验收约束**

- 仅 ONE、仅 MIO、双产品、无连接时，各候选连接状态与通道集合正确且排序稳定；切换入口和全局开关不会改变投影内容，未连接候选不能用于首次开启。
- 同一产品的强度或可用性变化只改变对应条目；断连更新连接状态并清空控制身份，重连替换精确会话，不显示旧会话强度。展示成员由 coordinator 选择，候选投影不记录窗口历史。
- 上下文加载、读取失败、目标暂不可用、产品冲突均有明确表达，不误报断开、不猜测通道能力。
- 账号变化不残留旧产品；与展示无关的遥测或语义相同的输入不触发额外窗口同步。
- 单独读取或订阅投影没有权限请求、窗口命令、设备输出和持久化副作用。

<br>
<br>

## 3. 基础设施层

### 3.1 Bundled 官方目录加载器 `BundledOfficialCatalogLoader`

`BundledOfficialCatalogLoader` 是 App 打包官方目录的只读加载器。它以 `assets/config/controller/official_waveform_catalog.v1.json` 为唯一手写数据来源，经由注入的 `AssetBundle` 异步读取并解码；生产实现使用 root bundle，测试使用内存 AssetBundle 或直接注入 `BundledOfficialCatalogSource`。它替代 `ControllerDebugWaveformPresets` / `BundledOfficialWaveformCatalog` 中手写的官方波形内容，后两者不得继续作为运行时目录来源。

```text
official_waveform_catalog.v1.json
        │
        ▼
BundledOfficialCatalogLoader.load()
        │
        ├─ 读取 AssetBundle 文本
        ├─ JSON 解码与 schemaVersion / 字段类型检查
        ├─ 解码 officialKey、频道、内容 revision、时序和关键帧
        ├─ 解码每频道默认槽位 officialKey 顺序
        ├─ 规范化为 canonical 内容并计算 catalogHash
        └─ 构造 BundledOfficialCatalogSnapshot
                    │
                    ▼
        BundledOfficialCatalogSource → OfficialCatalogAuthorityResolver
                    │
                    ▼
        OfficialCatalogSnapshotValidator（Authority 最终校验）
```

配置根对象至少包含：

```text
schemaVersion                    // bundled 配置格式版本
catalogRevision > 0             // 官方目录的业务版本
waveforms[]
  officialKey                    // 稳定身份，不能由名称或数组位置推导
  channel                        // swing | vibration
  name / durationMs / signalIntervalMs / signalDelayMs
  contentRevision
  keyframes[[timeMs, value], ...]
defaultFavoriteSlots
  swing[] / vibration[]          // 有序 officialKey，最多 12 个/频道
```

- Loader 只负责“可读取、可解码、格式自洽”：文件缺失、JSON 非法、未知 schema、字段类型错误、空/重复 `officialKey`、未知频道、默认槽位 key 不存在、跨频道引用、同频道重复默认引用或超过 12 个都返回可诊断的加载失败，不产生半个 Snapshot。
- `catalogHash` 必须从解析后的 canonical 内容计算，覆盖 revision、官方波形字段、关键帧和默认槽位顺序；不得使用源文件字节、空格或 JSON 字段排列计算。配置格式相同但编辑排版不同，不应改变 hash。
- Loader 不读取用户库、不写缓存、不发网络、不选择 remote/bundled Authority，也不修复用户数据。波形内容范围、时序、官方目录集合关系等最终业务合法性仍由后续 `OfficialCatalogSnapshotValidator`（内部复用 `WaveformContentValidator` 与 `WaveformCollectionValidator`）确认；因此“加载成功”不等于“可被应用为 Authority”。
- Loader 结果可按 App 进程缓存同一份成功快照；缓存失败不可永久化，下一次读取仍可重试。它不以用户、storage epoch 或控制器页面生命周期为 cache key。
- `BundledOfficialCatalogSource.read()` 随此改为异步读取 `Future<BundledOfficialCatalogSnapshot>`；`OfficialCatalogAuthorityResolver` 等待它，但不能在用户库写入队列或 SQLite 事务内加载 Asset。

### 3.2 Bundled 官方目录快照 `BundledOfficialCatalogSnapshot`

`BundledOfficialCatalogSnapshot` 是 Loader 的不可变输出，也是 bundled Authority 的候选载体；它不是数据库表，也不是用户库中的 `official_catalog_state`。后者只记录某次已应用 Authority 的身份，不能替代完整官方目录快照。

```text
BundledOfficialCatalogSnapshot
  schemaVersion
  catalogRevision
  catalogHash
  catalog: List<Waveform>                    // 仅 official，保持配置既有顺序
  defaultWaveformKeysByChannel
    swing: List<String>
    vibration: List<String>
```

- `catalog` 中每条波形必须在解码后固定为 `kind=official`、`isBuiltIn=true`，带非空 `officialKey` 与配置给定的 `contentRevision`；普通 UI、custom 编辑和远程常用配置不得修改此身份。
- `defaultWaveformKeysByChannel` 是初始化“空频道补齐”和显式重置的唯一默认布局输入。Repair Coordinator 按该 key 顺序从已验证 Authority 最终集合解析本地波形 ID；不得再按显示名称、数据库 ID、更新时间或数组外排序回找。
- 同一 Snapshot 的 `catalog`、默认布局、revision 与 hash 必须来自同一次 JSON 解析，不能分别读取、拼接或由调用方补字段。Loader 失败时 Source 返回失败而不是空目录，避免将“配置不可读”误解为“官方目录为空”。
- 远程缓存 Authority 与此快照共享 `catalog / revision / hash` 的语义，但远程缓存不复用 bundled 默认布局来覆盖自己的目录；Resolver 只在远程缓存不可用时才选择本 Snapshot 作为 bundled 候选。

**迁移边界**

SQLite v15 历史迁移在 Flutter 资源系统尚不可用的阶段执行，不能调用 Loader。构建脚本从同一 JSON 生成 `controller_official_catalog_migration_index.dart`，只输出 identity 迁移所需的 key、频道、历史名称 alias、revision 与 hash。该生成索引不承载运行时完整关键帧内容；更新 JSON 后必须重新生成并由 CI 校验，避免迁移映射与 bundled Authority 漂移。

### 3.3 用户库写入协调器 `UserDatabaseWriteCoordinator`

`UserDatabaseWriteCoordinator` 是每个已打开用户库共享的一把异步写锁。它不理解控制器业务，也不持有 DAO 或数据库连接；职责仅是让同一用户库的写入区段顺序执行，并在存储失效或 SQLite 短暂锁定时提供统一处理。

```text
ControllerRepository 的普通写入 ──┐
Repair Coordinator 的 repair() ──┼→ UserDatabaseWriteCoordinator.run(...)
其他同一用户库写入 ────────────────┘              │
                                                 ▼
                                      调用方各自的 DAO transaction / DAO write
```

**负责的能力**

- 对同一已打开用户库的写入任务 FIFO 串行化；失败任务不会阻断队列中后续任务。
- 用户库关闭、登出或 storage epoch 失效后拒绝尚未开始的写入，并等待进行中的写入安全结束。
- 仅对 `SQLITE_BUSY`、`SQLITE_LOCKED` 进行有限退避重试；超过次数后将错误交回调用方映射为业务失败。

**不负责的能力**

- 不开启、提交或回滚数据库事务；原子范围由 `ControllerDao.runInTransaction(...)` 的调用方决定。
- 不读取、不修改波形、槽位、同步状态或 Authority；不包含任何控制器业务规则。
- 不管理网络、UI、SessionLease 的业务语义，也不替代 Repository 或 Repair Coordinator。

调用方只能把短暂的数据库写区段放入 `run(...)`；网络请求、文件操作与长时间计算必须在入队前完成，避免无关工作阻塞同一用户库的后续写入。

<br>
<br>

### 3.4 控制器数据仓储 `ControllerRepository`

`ControllerRepository`（实现为 `ControllerRepositoryImpl`）是控制器模块的常规用户库访问入口。它将领域模型与 Drift/DAO 行互转，并为编辑页、控制器读取 Provider 与远程常用配置同步提供稳定的数据操作语义。

```text
读取 Provider / 编辑页 / WaveformConfigSyncCoordinator
                    │
                    ▼
          ControllerRepository
          - 查询波形、槽位与同步状态
          - 保存 custom 波形及常用槽位：调用 Validator / Normalizer / FavoriteSlotPlanApplier
          - 维护 pending remote snapshot 与 local upload outbox
          - 复核远端应用的 hash + revision guard
                    │
                    ▼
       UserDatabaseWriteCoordinator.run(...)     // 仅写入操作
                    │
                    ▼
            ControllerDao / UserDao
                    │
                    ▼
              用户 SQLite（Drift）
```


**负责的能力**

- 读取领域对象：波形、关键帧、常用槽位、频道本地快照/guard，以及远程同步状态。
- 日常 custom 波形和常用配置编辑的保存、删除与读取；为远程同步提供 canonical snapshot、上传 payload、pending snapshot 与 outbox 的读写。
- `applyLatestRemoteChannelConfig()` 在 Repository 自己的写入队列和事务中复核本地 `hash + revision`，再执行远端 custom/槽位的频道级原子应用。
- 所有普通写入通过 `_runWrite()` 进入当前 `UserDatabaseWriteCoordinator`；该队列与 Repair Coordinator 使用的是同一个用户库级实例。

**custom 配置语义事务。** `commitCustomWaveformConfiguration()` 与 `deleteCustomWaveformConfiguration()` 是 custom 页面唯一允许使用的写入口；两者在同一 `_runWrite()` 任务和同一 DAO SQLite 事务中完成，不能回退到 Widget 或 Coordinator 调用旧 CRUD 后补写状态。

- 提交时重读既有目标（更新/删除）、同频道波形及关键帧、该频道槽位与同步 state；新建/更新对最终候选执行 `WaveformContentValidator`，再以事务内同频道集合执行 `WaveformCollectionValidator`。新建才执行 custom 数量上限 18；历史超限库中的既有 custom 仍允许更新/删除。
- 更新被槽位引用的 waveform 时，槽位布局无需重写，但最终频道 snapshot 已包含新的内容，故必须比较提交前后 snapshot；仅 hash/内容实际变化时才写 local revision、durable outbox，并清除**该频道** remote pending。
- 删除无引用 waveform 时只删除 waveform/keyframe，不产生频道同步状态变更。删除有引用 waveform 时，先从候选槽位移除引用，按 `FavoriteSlotNormalizer → FavoriteSlotValidator → FavoriteSlotPlanApplier` 得到并写入最终计划，随后删除 waveform/keyframe；无法保留至少一个有效槽位则返回类型化 `rejected` 并回滚。
- 波形、关键帧、槽位、snapshot、revision、outbox 和 remote pending 任一写入失败时必须整体回滚。提交结果只公开实际 `changedConfigurationChannels`，不把 DAO 行或 outbox 细节泄露给上层。

**不负责的能力**

初始化与显式重置不经由 Repository 逐项写入：它们调用 Repair Coordinator 的公开 `repair()`，由 Repair Coordinator 进入**同一个** `UserDatabaseWriteCoordinator` 并开启完整修复事务。这样 Repository 保持常规数据访问边界，Repair Coordinator 保持完整修复边界，同时仍不会发生同一用户库的并发写入。

<br>
<br>

#### 3.4.1 设备产品连接历史（Device 领域）

为支持 OMAO-ONE 与 OMAO-MIO 的控制器入口，产品是否可展示必须来自账号隔离的 `controller_product_histories`，而不是从当前活动 `DeviceBinding`、蓝牙扫描结果或设备名称推断。该表只保存产品维度的连接历史；它与“当前连接的设备”是两条独立数据流。

已新增中性产品身份 `OmaoProductId`（仅 `omaoOne` / `omaoMio`，持有稳定存储码 `omao_one` / `omao_mio`）及 Device 领域模型 `DeviceProductHistory`。它是用户可见产品与页面能力的稳定分组，不是 BLE 协议对象；`ControllerProduct` 则在 Controller 展示层将该稳定身份映射为标题、说明、无障碍标签和电机卡片数量。存储码的编解码只能位于该领域模型/Repository 边界，Widget、Provider 和连接流程不得直接比较字符串。

`OmaoProductId` 与已确认的 `BleDeviceProfile` 通过 Device 领域的 `BleProfileProductResolver` 建立**多对一**映射，但两者不能互相替代：

```text
BleDeviceProfile.id（协议/GATT/编码器身份）        OmaoProductId（产品/页面身份）
omao.dual-motor.legacy-v1                    ─┐
未来的 OMAO-ONE Profile                       ─┼──► omaoOne  / omao_one
                                               │
omao.single-motor.v1                           ─┤
未来的 OMAO-MIO Profile                       ─┴──► omaoMio  / omao_mio
```

- `BleDeviceProfile` 决定如何发现、校验、连接设备和编码蓝牙指令，包含 GATT 服务、特征、验证规则及协议版本；同一产品随硬件批次、固件或协议升级可拥有多个 Profile。
- `OmaoProductId` 不携带 UUID、编码器或协议版本，也不保存 `profileId`；`controller_product_histories.product_code` 始终只持久化产品 ID，保证新 Profile 上线后既有页面资格不变。
- 映射位于 BLE 与业务层之间的产品目录/适配器中：当前已注册的 OMAO-ONE legacy Profile 会映射到 ONE；OMAO-MIO v5.3 配置的映射已预置，待 MIO Profile 注册并完成连接协议接入后自动生效。连接流程仅在 GATT 校验成功、Profile 已成为已确认 `activeProfile` 后取得该产品 ID。广播名称、扫描候选和未验证 Profile 都不能写入产品历史。
- 为避免 core BLE 依赖 `features/controller`，`OmaoProductId` 应放在中性的设备产品模型位置；Controller 领域直接复用它，而不是反向让 `BleDeviceProfile` import `ControllerProduct`。
- **当前边界**：已完成 `OmaoProductId`、DAO、Device Repository、Profile→产品映射及连接成功回调；不修改 `BleDeviceProfile`、Profile 注册或扫描逻辑。当前已注册的 ONE Profile 成功连接时自动新增/更新历史；MIO 映射待其 Profile 注册后自动生效。未知 Profile、扫描、连接失败和取消不写入。产品页入口仍待后续接入。

Resonance 等运行时控制面不能用 `DeviceProductHistory` 判断设备是否可用。Registry 的 `watchConnections()` 只在 BLE→Device Coordinator 边界归约；Device 以已准入的 `deviceConnectionRuntimeCatalogProvider.readyOutputDevices` 投影 `ready && isOutputAvailable` 的 `DeviceRuntimeSnapshot`，再由 `resonanceReadyProductRuntimesProvider` 按 `OmaoProductId` 分组。结果固定按 ONE→MIO 排序，每个产品组保留所有 ready runtime，供输出协调器以各自的精确 `logicalDeviceId + connectionSessionId` 路由；不得从产品历史、当前 Controller 页面或 UI 选择推断/替换目标。连接降级、断开、会话结束或未通过准入时必须从该**纯内存**集合移除；Provider 不读写产品历史、数据库或后端。

`UserDao` 已增加 `ControllerProductHistories` accessor，并提供下列 SQL 能力：

- `getAllControllerProductHistories()`：读取所有历史行；DAO 返回 Drift 行，不包含产品排序、入口展示或 BLE 在线判断。
- `upsertControllerProductHistory(...)`：以 `product_code` 为冲突键原子写入。首次写入同时设置 `first_connected_at` 与 `last_connected_at`；已存在时必须保留原 `first_connected_at`，仅更新最后连接时间、设备 ID 与设备名称。不得采用“先读、再 insertOnConflictUpdate”的两步实现，以免覆盖首次连接时间或在并发写入下产生竞态。

`DeviceProductHistoryRepository` 已对上层提供以下语义接口：

```text
Future<List<DeviceProductHistory>> getConnectedProductHistories()

Future<void> recordProductConnected({
  required OmaoProductId product,
  required DateTime connectedAt,
  String? deviceId,
  String? deviceName,
})
```

- `getConnectedProductHistories()` 只做 DAO 行到领域模型的映射。异常或未知存储码不会让控制器入口崩溃：Repository 跳过该异常行并记录可诊断信息；正常排序由后续入口 Provider 统一固定为 OMAO-ONE 在前、OMAO-MIO 在后，不能借用 `lastConnectedAt` 的偶然顺序。
- `recordProductConnected(...)` 只在一次产品识别完成且 BLE 连接流程真正成功后调用；当前 `ControllerConnectionFlow` 从确认后的 `activeProfile` 解析产品再调用。扫描到设备、发起连接、连接失败、取消连接、未知 Profile 或仅恢复旧 `DeviceBinding` 时均不得调用。`connectedAt` 由成功流程在完成时捕获并传入，避免 Repository 隐式取当前时间造成测试和时序不可控。
- 写入前将空白 `deviceId` / `deviceName` 规范为 `null`；产品码必须由 `OmaoProductId` 生成，不能接受任意字符串。即使设备元数据缺失，只要产品识别和连接成功，仍应记录该产品。
- 写操作经 `_runWrite('device.product-history.record', ...)` 进入同一 `UserDatabaseWriteCoordinator`。单条 SQL upsert 已是完整原子边界；它不应调用 `deactivateAllBindings()`、修改波形/槽位、创建同步 outbox，也不发布 `ControllerConfigurationReadRefresh`。

连接流程在同一成功分支内仍可保存 `DeviceBinding`，但两次写入的职责明确分离：`DeviceBinding` 维护当前设备身份，`DeviceProductHistoryRepository` 维护“该账号可进入哪些产品页”。如两者需要作为一个“连接成功落库”结果对外可见，后续连接协调器应在同一个用户库写队列任务与 SQLite 事务内依次写入，任一步失败则整体回滚；不能用产品历史替换或反推活动绑定。


<br>
<br>

### 3.5 远程常用配置拉取器 `RemoteWaveformConfigFetcher`

`RemoteWaveformConfigFetcher` 是面向远程常用配置接口的无状态拉取组件。它把当前散落在 `WaveformConfigSyncCoordinator` 中的“按频道 GET + 响应解码”抽出，使同步协调器只编排会话、初始化门控、pending 状态、比较、用户选择和上传 outbox。

它不是 Authority 拉取器：不读取或更新 `OfficialCatalogRemoteCacheStore`，也不参与 `OfficialCatalogAuthorityResolver` 的来源选择。远程官方目录与远程用户常用配置是两条独立链路。

**输入、输出与依赖**

```text
RemoteWaveformConfigFetchRequest
  channels: 非空、去重后的 { swing, vibration } 子集

依赖
  ControllerConfigApi（或 ApiClient）
    GET /usrSwingWaveFormConfig/info/default/{channel}

RemoteWaveformConfigFetchBatch
  outcomesByChannel: Map<WaveformChannel, RemoteWaveformConfigFetchOutcome>

RemoteWaveformConfigFetchOutcome
  success
    channel
    payload: RemoteWaveformConfigPayload
  failure
    channel
    kind: transport | malformedResponse | invalidPayload | unexpected
    diagnostics: 不可变诊断快照
```

`RemoteWaveformConfigPayload` 是已完成**传输层解码**、但尚未和本地目录关联的远端载荷。它保留频道、槽位位置、官方引用标识、custom 名称/内容，以及接口所带的协议字段；不能直接当作可写入数据库的 `WaveformConfigSnapshot`。

**Fetcher 内部流程与调用边界**

```text
RemoteWaveformConfigFetchRequest(channels)
    │
    ▼
频道去重；空集合立即拒绝
    │
    ▼
Future.wait（每个频道互不阻塞）
    │
    ├─ swing ─────► ApiClient.get(querySwing)
    │                    │
    │                    ▼
    │             ControllerWaveformConfigCodec.decodeRemoteSlots
    │             - response/data/槽位数组基础结构
    │             - 固定位置 DTO 解码为 12 槽位
    │             - 传输协议的全空、key 模式、字段格式检查
    │                    │
    │                    ├─ 不可解码 ───────────────► failure(channel, invalidPayload)
    │                    └─ 可解码 ─────────────────► success(channel, payload)
    │
    └─ vibration ─► ApiClient.get(queryVibration) ───► 同一流程
                         │
                         └─ Dio / Format / 其他异常 ─► failure(channel, kind)
    │
    ▼
RemoteWaveformConfigFetchBatch（逐频道 Outcome）
```

Fetcher 的边界到此结束：它**实际只调用** `ApiClient` 与 `ControllerWaveformConfigCodec`，不调用数据库、初始化协调器、业务校验器或 hash 比较器。

**Fetch 后的统一业务校验与比较流程**

```text
RemoteWaveformConfigFetchSuccess.payload
    │
    │  前置：当前用户库初始化已成功，且 SessionLease 仍有效
    ▼
RemoteWaveformConfigNormalizer
  （payload DTO + 当前频道官方身份索引）
    │
    ├─ 身份关联失败 ───────────────────────────────► 本频道远端配置无效；不比较、不写库
    ▼
可比较 WaveformConfigSnapshot + 虚拟最终波形索引
    │
    ├─ WaveformContentValidator（official / custom 单条内容）
    ├─ WaveformCollectionValidator（同频道 key、名称、数量等集合规则）
    └─ FavoriteSlotValidator（槽位位置、频道与引用；使用虚拟最终波形索引）
    │
    ├─ 任一失败 ───────────────────────────────────► 本频道远端配置无效；不比较、不写库
    ▼
WaveformConfigSnapshotComparator
  （已校验的 local Snapshot 与 remote Snapshot）
    │
    ├─ equivalent ─────────────────────────────────► 记录已检查；不提示、不写配置
    └─ different ──────────────────────────────────► 暂存 pending，等待用户选择
```

远端请求可以在 App 启动后、用户库存储可用时后台发起；但第二段必须等待初始化成功，不能用未修复的本地目录作为 official 身份和 hash 比较基准。初始化失败或 lease 失效时，丢弃本次 Fetch Batch，不显示“远端配置非法”。

- 请求可并发执行；一个频道的网络、服务端或载荷错误不得取消、遮蔽或降级另一个频道的结果。
- 组件只校验无需本地数据即可判定的事实：响应结构与字段类型、请求频道和载荷频道一致、槽位位置范围与重复位置、协议模式是否完整（例如 key 模式不能混用），以及 custom 内容的基础可解码性。空频道是否被允许由接口协议的传输层规则明确判定并作为 `invalidPayload` 返回。
- 组件不查询本地 official/custom 波形，所以不判断 `officialKey` 是否存在于当前 Authority、不把远程 custom 与本地 custom 去重，也不生成数据库 waveform ID。这些需要用户库或已验证 Authority 的语义校验，必须在后续校验/应用步骤完成。
- 返回的载荷始终是不可信输入。只有后续的“统一业务校验 → 本地/远程快照比较 → 用户选择 → guard 复核 → 单事务应用”全部通过后，才允许写入用户库。

**调用边界**

```text
WaveformConfigSyncCoordinator
  ├─ 启动后台检查：初始化门控成功后调用 fetcher，记录逐频道检查结果
  ├─ 用户选择“使用云端”：重新调用 fetcher，不能复用旧 pending 载荷
  └─ 不在 fetcher 内重试；由 Coordinator 按会话、outbox 与交互时机决定后续动作
```

- `SessionLease`、`storageEpoch`、初始化等待、in-flight 合并、取消旧会话结果均由 `WaveformConfigSyncCoordinator` / Provider 处理；Fetcher 不持有会话或缓存，也不在异步完成后自行写状态。
- Fetcher 不读写 `waveform_config_sync_states`，不记录 pending snapshot，不比较 canonical hash，不 POST 本地 outbox，不弹窗、不 toast。
- 单次 GET 不在 Fetcher 内自动重试；避免后台检查、用户确认后的重新拉取和网络恢复重试被叠加为不可控请求。调用方需要重试时，应创建新的 fetch request。

**迁移约束**

当前 `ControllerRepository.decodeRemoteChannelConfigSnapshot()` 同时承担远端解码与依赖本地波形表的身份映射，`WaveformConfigSyncCoordinator` 也直接持有私有 `_fetch`。迁移时必须先将其拆成：

```text
RemoteWaveformConfigFetcher
  远端响应 → RemoteWaveformConfigPayload

RemoteWaveformConfigValidator / 应用前校验
  payload + 已初始化的本地目录/波形索引 → 可比较、可应用的 WaveformConfigSnapshot
```

在后一层尚未落地前，不得让 Fetcher 通过 Repository 偷读本地数据库，也不得把未经目录关联校验的 payload 直接传给现有 apply 方法。这样可以保持“远程拉取失败不阻断本地控制器加载”，并保证本地/云端冲突处理仍以最新、已校验的快照为准。

<br>
<br>


## 4. 控制器组件

为确保各个入口对于控制器的操作逻辑统一，业务基线统一通过组件完成。除非特殊入口与业务逻辑基线不同，否则编写业务逻辑应优优先使用通用组件。

<br>

### 4.1 组件总览

下列工具应由迁移、登录后初始化、远程目录刷新、恢复默认设置复用。它们应接受数据和权威快照，返回纯结果对象；数据库写入由唯一的事务编排器完成。

```text
OfficialCatalogSnapshotValidator
  输入：远程/bundled 原始目录
  输出：ValidOfficialCatalogSnapshot 或 InvalidOfficialCatalogSnapshot

OfficialIdentityClassifier
  输入：本地 waveform 行、权威目录索引、可选历史迁移映射
  输出：official(key) / custom / unrecognizedHistoricalOfficial / ambiguous

OfficialCatalogDiffPlanner
  输入：权威快照、本地官方行、身份分类结果
  输出：upsert、update-in-place、delete、slot-remap 候选的 CatalogRepairPlan

WaveformContentValidator
  输入：单条波形与校验上下文
  输出：内容合法性、可引用性与诊断

PersistedWaveformRowAuditor
  输入：尚未转换枚举的持久化 waveform 原始行与关键帧
  输出：可安全转换的 Waveform、拒绝行 ID 与结构性解码诊断

PersistedFavoriteSlotRowAuditor
  输入：尚未转换 channel 的持久化 favorite_slot 原始行
  输出：可安全转换的 FavoriteSlot、拒绝槽位行 ID 与结构性解码诊断

WaveformCollectionValidator
  输入：同频道已通过内容校验的候选集合
  输出：重复 key / 重名 / 数量等集合冲突诊断

WaveformDuplicateSurvivorSelector
  输入：单个重复冲突组与显式优先级
  输出：唯一 survivor（稳定 waveformKey）与 loser ID

WaveformDuplicateResolutionPlanner
  输入：survivor、loser 与当前槽位
  输出：删除、同频道重定向和失效槽位候选

CustomWaveformIntegrityPlanner
  输入：本地 custom、最终已确认官方行、槽位
  输出：custom 内容清理、重复收敛与超限诊断计划

FavoriteSlotValidator
  输入：最终波形索引、原始槽位
  输出：有效槽位、待删除槽位、重复引用冲突

FavoriteSlotNormalizer
  输入：有效槽位、默认官方顺序
  输出：每频道规整后的槽位，以及需要补默认槽位的频道

FavoriteSlotPresetResolver
  输入：完整 Waveform 集合、FavoriteSlot 集合
  输出：按频道、页码和位置排序的 ControllerPresetCandidates 可播放候选

ControllerConfigurationRepairCoordinator
  输入：官方/custom/槽位 plan 与 DAO
  责任：在一个数据库事务中按既定顺序执行写入，并返回修复摘要

ControllerCatalogInitializationResult
  输入：初始化协调器 Outcome、用户库存储结果和当前会话上下文
  输出：成功、带 code/phase/diagnostics 的失败，或 stale 结果

waveformsProvider
  输入：当前初始化结果、读取刷新 revision 与 ControllerRepository
  输出：当前用户库全部 Waveform 的 AsyncValue 读取视图

controllerPresetCandidatesProvider
  输入：初始化结果、waveformsProvider、favoriteSlotsProvider
  输出：AsyncValue<ControllerPresetCandidates>；统一的可展示/可操作常用预设候选

favoriteSlotsProvider / favoriteSlotsByChannelProvider
  输入：当前初始化结果、读取刷新 revision、ControllerRepository 与可选频道
  输出：当前用户库全部 / 单频道 FavoriteSlot 的 AsyncValue 读取视图

ControllerConfigurationReadRefresh
  输入：已提交的控制器配置写入完成事件
  输出：仅内存递增 revision，用于失效本地读取 Provider

ControllerProductPresentationOrderProvider
  输入：当前账号可展示的 ControllerProduct 集合、产品目录的展示顺序
  输出：不可变 orderedProducts；是入口焦点与产品容器唯一可用的产品顺序来源

controllerProductEntryFactsProvider(product)
  输入：该产品的 Device runtime、输出控制授权与 Controller 强度/播放事实
  输出：ControllerProductEntryFacts(hasActiveStrengthOutput, isConnected)

ControllerEntryFocusPolicy
  输入：orderedProducts、各产品 ControllerProductEntryFacts
  输出：ControllerEntryFocus.product(product) 或 ControllerEntryFocus.connectDevice()

FavoriteSlotConfigurationEditor
  输入：读取到的波形、槽位与页面编辑命令
  输出：不可变编辑草稿、候选与提交请求

CustomWaveformEditor
  输入：新建/既有 custom 波形、同频道波形集合与页面编辑命令
  输出：不可变波形草稿、内容/集合校验诊断与临时操作状态

customWaveformEditorProvider
  输入：当前编辑路由的 Editor 实例
  输出：CustomWaveformEditorState（自动释放的页面级状态）

RemoteWaveformConfigFetcher
  输入：目标频道集合与远程配置 API
  输出：逐频道成功的原始远程常用配置载荷，或独立的拉取/解码失败

RemoteWaveformConfigNormalizer
  输入：Fetch 后的频道 DTO、当前频道官方身份索引
  输出：可比较的 WaveformConfigSnapshot，或本地目录关联失败诊断

```

`CatalogRepairPlan` 与 `FavoriteSlotNormalizationResult` 应是可序列化/可断言的纯数据对象。这样单元测试可以直接覆盖所有异常组合，不必每个场景都启动真实数据库；DAO 集成测试只验证计划执行的事务性和约束兼容性。


各组件边界：

- OfficialCatalogDiffPlanner：消费分类结果和 Authority，生成“保留 / 原地更新 / 插入 / 删除 / 槽位重定向候选”的纯数据计划。
- CustomWaveformIntegrityPlanner：消费内容、集合校验结果与最终官方行，生成 custom 删除、重复收敛与槽位候选；它复用重复项选择/清理组件，不写库。
- PersistedWaveformRowAuditor：只处理“原始持久化行能否安全进入领域层”，不判断波形是否可播放、是否重复或应保留谁；拒绝行由更高层统一转为删除和槽位失效影响。
- PersistedFavoriteSlotRowAuditor：只处理原始槽位行能否安全转换频道枚举；页码、位置与波形引用是否合法仍由 FavoriteSlotValidator / FavoriteSlotNormalizer 处理。
- WaveformDuplicateSurvivorSelector / WaveformDuplicateResolutionPlanner：只解决“重复保留谁、被删除行的槽位如何安全过渡”，不决定最终槽位布局。
- FavoriteSlotValidator：基于计划执行后的最终波形集合，找出失效、错频道、越界、重复槽位。
- FavoriteSlotNormalizer：规整合法槽位，并为完全为空的频道生成默认槽位建议。
- ControllerProductPresentationOrderProvider：只定义产品展示顺序，不读取强度、连接状态或 `PageController`，不因最近连接时间、BLE 回调顺序或单个产品事实而重排；新增/调换产品时更新此唯一顺序来源。
- controllerProductEntryFactsProvider(product)：只将**单一产品**的有效 Controller 强度输出与 `ready` Device runtime 归约成入口可消费事实；不读取产品历史、不决定排序、不持有页面状态，也不把断连残留强度或剧情/共鸣 owner 误判为 Controller 强度开启。
- ControllerEntryFocusPolicy：纯策略，只按传入 `orderedProducts` 顺序依次选择“强度开启 → 已连接 → 新增设备页”；不访问 Riverpod、BLE、Repository、Widget 或 `PageController`。策略结果只用于外部进入的初始焦点，不得在用户已进入后抢占手动分页。
- FavoriteSlotPresetResolver：将完整读取数据投影为播放/选择用的候选，不修复历史数据、不生成槽位计划，也不读写数据库。
- ControllerConfigurationRepairCoordinator：唯一写库入口，在一个事务中执行合并后的计划。
- ControllerCatalogInitializationResult：跨 Provider、页面、读取入口与恢复策略共享的不可变应用层契约；不读写数据库、不计算波形规则。
- FavoriteSlotConfigurationEditor：页面路由生命周期内的草稿状态与编辑命令适配器；不读写数据库、不请求网络，也不承载领域校验规则。
- CustomWaveformEditor / customWaveformEditorProvider：页面路由生命周期内的 custom 波形草稿、候选组装与即时校验适配器及其 Riverpod 发布入口；它调用内容/集合 Validator，但不直接读写数据库、不查询播放 Notifier，也不自行生成 outbox 或读取刷新。
- RemoteWaveformConfigFetcher：只负责按频道请求、解码并完成传输层形状校验；不读取本地库、不比较快照、不暂存 pending 状态，也不应用云端配置。
- RemoteWaveformConfigNormalizer：将 Fetcher DTO 关联到调用方提供的官方身份索引；不自行读库、不请求网络、不比较本地/远端 hash，也不写同步状态。

<br>
<br>

### 4.2 业务规则层

#### 4.2.1 槽位规则 `FavoriteSlotNormalizer`

`FavoriteSlotNormalizer` 是独立的纯领域槽位规划组件。它仅负责按单一频道生成最终槽位计划，任何只修改常用槽位的业务都可以单独使用它，不依赖 `WaveformTableComponent`。

它的前提只是：调用方已经提供“本次操作完成后允许被该频道引用的波形索引”。普通槽位编辑由 Repository 从当前有效波形构造该索引；初始化、目录对账、远程配置整体应用、删除/合并波形等**复合流程**则由 RepairCoordinator 在 apply 前根据官方/custom 全部波形变更投影构造最终索引，并把波形组件与槽位组件放进同一个总事务。

业务尽量不直接调用它，走 Coordinator 编排。

**输入**

接口为 `plan(FavoriteSlotRequest request)`，请求类型互斥，避免“用户编辑”与“Authority 兜底重建”被错误组合。

| 输入 | 含义与约束 |
| --- | --- |
| `channel` | 一次只能处理一个频道；摇摆与震动分别调用，不能通过一次计划修改另一频道。 |
| `eligibleWaveforms` | 当前操作完成后允许被引用的不可变索引：`id → { waveformKey, channel }`。普通槽位编辑从当前有效波形构造；复合流程由 Coordinator 在波形新增/更新后构造，包含保留行与本次写入行，排除计划删除行。不能再只传纯 `eligibleWaveformIds`，否则组件无法自行判断 ID 是否属于当前频道。 |
| `FavoriteSlotEditRequest.currentSlots + change` | 编辑页的当前内存草稿，以及 `addToPage`、`removeAt` 或 `replaceAt`。编辑请求不得携带 Authority 兜底策略。草稿为空时只有携带用户明确选择的、合法目标的 `addToPage` 可以恢复为第一个槽位；不得从 `eligibleWaveforms` 猜测一个默认项。 |
| `FavoriteSlotReconciliationRequest.candidateSlots + slotImpacts + emptyResolution` | 初始化、远程配置、目录修复或异常重置的候选槽位。`slotImpacts` 是官方/custom 波形 Planner 汇总后的失效引用与同频道 remap 候选，Normalizer 必须先将其作用于候选槽位，再规整为唯一布局。空频道只能显式选择 `FavoriteSlotRestoreAuthorityDefaults(waveformIds)` 或 `FavoriteSlotFailWhenEmpty()`。 |
---
`eligibleWaveforms` 中的记录至少包含 `id`、稳定 `waveformKey` 和 `channel`；Normalizer 仅用其 ID 与频道，不接收完整关键帧或其他波形编辑字段。一个槽位只有在“ID 存在且记录频道等于请求频道”时才是可引用的。

普通初始化/强制初始化等大部分情况使用 `FavoriteSlotRestoreAuthorityDefaults`
- `FavoriteSlotRestoreAuthorityDefaults(waveformIds)`：允许按 Authority 顺序自动恢复。
    - 每个 ID 必须是当前频道最终可引用的官方波形。
    - Normalizer 最多取 12 个，连续映射为第 0～2 页、每页第 0～3 位，并标记 `usedAuthorityDefaults=true`。
    - 适用于：初始化、恢复默认设置、官方目录修复后该频道槽位全空。
- `FavoriteSlotFailWhenEmpty()`
    - 不允许组件自行猜测或补默认项。
    - 对账/初始化请求在空频道时返回 `minimumSlotUnresolved`，不产生可写入的空槽位计划，交给上层处理：先补目录、重新获取 Authority，或在编辑页提示用户补齐。
    - 它不阻止后续独立的 `FavoriteSlotEditRequest.addToPage`：该编辑命令若明确携带一个合法用户选择，允许从空草稿恢复为第一个槽位；不是默认槽位兜底。
    - 适用于：Authority 不可用、没有可验证的官方兜底波形、或当前业务不应擅自修改用户配置的情况。


<br>

**输出**

输出为不可变的 `FavoriteSlotPlan`，供 `FavoriteSlotPlanApplier` 在调用方的当前事务中整频道 replace：

| 字段 | 含义 |
| --- | --- |
| `channel` | 该计划唯一允许替换的频道。即使 `slots` 为空、或计划不可执行，也必须保留请求频道，供 `FavoriteSlotPlanApplier` 识别目标表范围；不得再从槽位列表反推频道。 |
| `slots` | 当前频道最终、规整后的全部槽位；`outcome=applied` 时才可整体写入。 |
| `outcome` | `applied`、`lastSlotRemovalRejected`、`editRejected` 或 `minimumSlotUnresolved`。 |
| `editRejection` | 编辑被拒绝时的具体原因：非法页、页已满、波形不可用、波形已配置或槽位不存在。 |
| `usedAuthorityDefaults` | 是否由 Authority 指定的默认布局生成连续槽位。 |
| `discardedCandidates` | 被清理的候选及原因：波形缺失、波形频道不匹配、槽位频道不匹配、页/位置越界、重复引用；用于初始化修复摘要和诊断日志，不参与写库。 |
---

<br>

**规整与编辑规则**

- 只保留 `slot.channel == request.channel`、页码/位置合法、且能在 `eligibleWaveforms` 中找到同频道波形的槽位。
- 同一波形在一个频道最多占一个槽位；重复时按原页码、位置保留最靠前的一项。
- 每一页的 `index` 必须从 0 连续；压缩不跨页移动波形。
- Normalizer 不修改调用方输入；请求、输出槽位、可引用波形索引与诊断集合均应不可变。
- 编辑新增要求目标页合法且未满、目标波形可引用且尚未配置；替换还要求目标槽位存在，替换为当前波形视为幂等合法。
- 当前编辑草稿为空时，不自动补任何官方或 custom 波形；但若命令是合法 `addToPage`，以命令中的 `waveformId` 和 `page` 建立该用户所选页 `index=0` 的首个真实草稿槽位并返回 `applied`。这是用户修复空频道的唯一编辑入口，并与普通添加保持相同的页选择语义。
- 编辑删除要求目标槽位存在；删除最后一个有效槽位时返回 `lastSlotRemovalRejected` 并保留规整后的当前槽位，不得自动使用 Authority 兜底。
- 空草稿上的删除或替换，以及未携带合法添加目标的编辑请求，返回 `minimumSlotUnresolved`；该结果禁止提交但不应禁用候选区的合法添加。
- 对账/修复候选规整后仍有合法槽位时直接应用，不使用默认布局；候选为空或全部失效时，只有显式有效的 `FavoriteSlotRestoreAuthorityDefaults` 才按顺序补齐最多 12 格。否则返回 `minimumSlotUnresolved`。

**复合流程的跨表约束**

以下约束只适用于“波形集合会变化”的初始化、目录修复、远程整体应用、删除/合并波形等复合流程；普通新增、删除、替换常用槽位不需要 `WaveformTableComponent` 或这些时序。

- 复合流程不得在构造最终可引用波形索引前删除波形；否则无法正确判断既有槽位是否仍有效，也可能过早触发外键限制。
- 不得在相关频道的槽位计划落库前删除旧波形。`favorite_slots.waveform_id` 使用 `ON DELETE RESTRICT`；任何未重定向或未清理的引用都必须使总事务回滚。
- 一个目录修复若涉及两个频道，RepairCoordinator 必须先为两个频道都生成并写入计划，再执行任何波形删除，避免其中一个频道仍保留旧引用。
- `FavoriteSlotNormalizer` 只决定“最终槽位应是什么”。复合流程中的跨表读取、ID 汇总、槽位 replace 与波形删除顺序属于 RepairCoordinator；普通槽位编辑则由其 Repository 负责构造索引、调用 Normalizer 并应用槽位计划。


<br>

#### 4.2.2 官方预设匹配判定 `OfficialIdentityClassifier`

只返回身份分类和判定原因，不查询、写入或删除数据库；后续由 `OfficialCatalogDiffPlanner` 消费该结果。

```text
                输入：本地 waveform 行 + 已校验 authorityByKey + 历史迁xianz移映射（可选）
                                      │
                                      ▼
                    officialKey 是否非空且精确命中 authorityByKey？
                              ┌───────┴────────────────────────┐
                              ▼                                ▼
                             是                                否
                              │                                │
                              ▼                                ▼
                 输出匹配 official(key)                 是否具有官方历史证据？
                 reason=official-key-matched                   │
                                                    ┌──────────┴───────────────────────┐
                                                    ▼                                  ▼
                                                   是                                  否
                                                    │                                  │
                                                    ▼                                  ▼
                                输出 unrecognizedHistoricalOfficial                 是否可明确证明为合法 custom？
                                reason=official-history-evidence                       │
                                                                           ┌───────────┴───────────┐
                                                                           ▼                       ▼
                                                                          是                       否
                                                                           │                       │
                                                                           ▼                       ▼
                                                      输出 custom：                         输出 ambiguous：
                                                      reason=valid-custom                                     reason=insufficient-or-conflicting-evidence
```

<br>

**输入**

- `waveform: Waveform`：一条本地波形行；组件会将 `officialKey`、`waveformKey` 的首尾空格规范化后用于匹配。
- `authorityByKey: Map<String, Waveform>`：已经由 Authority 快照校验器确认有效的官方目录索引；key 必须唯一，value 是对应的标准官方波形。
- `legacyOfficialKeyAliases: Map<String, String>`（可选）：历史持久化 key 到当前 `officialKey` 的迁移映射。仅当目标 key 仍存在于 `authorityByKey` 时生效；失效别名不制造官方匹配。

**输出**

返回一条不可变的 `OfficialIdentityClassification`，包含：

- `waveformId`：被判定的本地行 ID；供 Planner 校验结果与输入行是否对应。
- `kind`：`official`、`custom`、`unrecognizedHistoricalOfficial` 或 `ambiguous`。
- `reason`：`officialKeyMatched`、`waveformKeyMatched`、`legacyKeyAliasMatched`、`officialHistoryEvidence`、`explicitCustom` 或 `insufficientOrConflictingEvidence`。
- `authorityOfficialKey`：仅 `official` 有值，且一定是当前 Authority 中的 key；其余分类为 `null`。
- `hasAuthorityMatch`：`authorityOfficialKey != null` 的便利判断。

它只回答“这条本地行应以哪种身份进入后续处理”，不输出删除、更新或槽位操作。

<br>


#### 4.2.3 对账处理生成器 `OfficialCatalogDiffPlanner`

官方目录对账有按 key 分组、重复行合并、内容原地修复和未知行清理等多个分支，应单独维护为纯计划生成器。它不写数据库，只生成官方目录波形和关联槽位修改计划。

执行 planner 前应该先使用 Classifier 等进行官方预设匹配，custom 不进入 officialKey 官方对账分组。

```text
                  将输入按 officialKey 建立本地分组
         ┌─────────────────────────┴────────────────────┐
         ▼                                              ▼
本地未被 Authority 消费的分组           遍历 Authority 的每一个 officialKey
         │                                              │
         ▼                    ┌─────────────────────────┴─────────────────────────────┐
输出删除：deleteWaveformIds    |                                                       |
  |                           ▼                                                       |                  
  |              SurvivorSelector 选本地保留行                                           |
  |                          |                                                        |           
  |                          ▼                                                        | 
  |                      频道一致                                                      ▼     
  |                          |                                                    无本地匹配 key 
  |                          ├────────────────── 否，输出删除：deleteWaveformIds        | 
  |                          |                                   |                     | 
  |                          ▼                                   |                     | 
  |                      有无保留行 ──────> 无 ───────────────────┤                     | 
  |                          |                                   |                     | 
  |                          ▼                                   └──────────┬──────────┘ 
  |                          有                                             ▼
  |              ┌───────────┴──────────────┐                       输出新增：insertOfficial
  |              ▼                          ▼                               | 
  |          内容不一致                  内容一致                             | 
  |              │                          │                               | 
  |              ▼                          ▼                               | 
  |  输出修改：                     输出保留：                                |
  |  updateInPlace（保留原 ID）     retainedOfficialIds (无变更)             |
  |          |                            |                                 |            
  └──────────┴────────────────────────────┴─────┬───────────────────────────┘
                                                ▼
                                   ResolutionPlanner 生成槽位候选
                                                |
                    ┌───────────────────────────┴──┬────────────────────────────────┐
            同 key 全部删除，              删除 id 无常用槽引用                 同 key 删除仍有行,
            且删除 id 有常用槽引用              |                              且删除 id 有常用槽引用 
                    |                         |             ┌────────────────────────┴───────────┐                   
                    ▼                         |             ▼                                    ▼
            则删除引用：                       |      删除 id 频道错误：                  删除 id 中无错误频道                    
         deleteFavoriteSlotById               |      deleteFavoriteSlotById             将引用替换为保留/新增唯一行：
                    |                         |             |                           remapFavoriteSlotByKeyNChannel
                    └─────────────────────────┴─────┬───────┴────────────────────────────────────┘
                                    最终输出：CatalogRepairPlan
                            { retainedOfficialIds, insertOfficial, updateInPlace, deleteWaveformIds, 
                            deleteFavoriteSlotById, remapFavoriteSlotByKeyNChannel，
                                diagnostics }

```

未被 Authority 消费的本地 official 分组:
- 未知 key 。
- 空 key 。
- 不可识别历史官方行。

匹配保留行： officialKey 有多个匹配时，调用 `WaveformDuplicateSurvivorSelector`，按照优先级取零或唯一保留行：
- 过滤：频道必须一致，不一致不可保留。
- 第一优先级：数据完全匹配优先。
- 第二优先级：取 updatedAt 最新、ID 最大。

同 key 同频道的 loser 删除、槽位同频道重定向候选和跨频道失效候选由 `WaveformDuplicateResolutionPlanner` 生成；Planner 自身只合并这些纯计划，不直接改槽位。

<br>

**输入**

- `authority: Iterable<Waveform>`：当前生效的 Authority 官方目录。Planner 会再次保护性校验：每条记录必须有非空 `officialKey` 与稳定 `waveformKey`，且 `officialKey` 在 trim 后唯一；否则立即拒绝生成计划。
- `localRows: Iterable<OfficialCatalogLocalRow>`：本地波形与对应 `OfficialIdentityClassification` 的成对输入；`waveform.id` 必须等于分类结果的 `waveformId`。只有分类为 `official`、且 `authorityOfficialKey` 存在于 Authority 的行进入按 key 分组。`custom` 不参与官方对账；`ambiguous`、未知 key 和不可识别历史官方行进入未消费删除分支。
- `favoriteSlots: Iterable<FavoriteSlot>`：当前全部常用槽位，仅用于判断被删除波形是否存在引用，并生成槽位删除或重定向候选；Planner 不规整槽位的位置、页码或重复关系。

**输出**

返回不可变的 `CatalogRepairPlan`，由后续 `ControllerConfigurationRepairCoordinator` 在事务中执行：

- `retainedOfficialIds: Set<int>`：内容已与 Authority 一致、无需写入的唯一 survivor 行。
- `insertOfficial: List<Waveform>`：本地没有同频道 survivor 时需要新增的 Authority 行；其中还没有数据库 ID。
- `updateInPlace: List<OfficialCatalogUpdate>`：需保留本地 ID、以 `authorityWaveform` 覆盖内容的 survivor 行。
- `deleteWaveformIds: Set<int>`：重复、错频道或未被 Authority 消费的本地行。
- `deleteFavoriteSlotById: Set<int>`：上述删除波形中目前仍被常用槽引用的源 waveform ID。Coordinator 必须在删除波形前处理其剩余引用。
- `remapFavoriteSlotByKeyNChannel: List<FavoriteSlotRemapCandidate>`：同 key、同频道的被删重复行可重定向到的稳定目标；候选给出 `sourceWaveformId`、目标 `targetWaveformKey` 与 `channel`。目标使用 key 而非新 ID，因此可指向本次新增的 Authority 行。
- `diagnostics: List<OfficialCatalogDiagnostic>`：保留、新增、原地更新、重复删除、错频道删除、未识别删除的纯诊断记录，用于日志与可观测性，不直接写库。

同一个源 ID 可以同时出现在 `deleteFavoriteSlotById` 与 remap 候选中：Coordinator 先按候选频道执行重定向，再删除该 ID 的其余引用，避免损坏的跨频道槽位被错误迁移。

<br>

#### 4.2.4 权威数据校验 `OfficialCatalogSnapshotValidator`

`OfficialCatalogSnapshotValidator` 只校验候选官方目录快照自身，不读取用户数据库、不查询槽位、不决定本地数据是否删除。bundled 目录、远程目录缓存都必须先通过它，才能成为后续 Classifier 与 Planner 使用的 Authority。

- 权威官方预设遵守波形基础规则，逐行基础内容与身份形状调用 `WaveformContentValidator(context=authorityCandidate, expectedKind=official)`。
- 同频道稳定 key 和显示名关系调用 `WaveformCollectionValidator(namePolicy=allWaveformsMustHaveUniqueDisplayName, customLimit=null)`。本组件保留 Authority 专属约束、诊断映射和成功快照规范化。

**输入**

- `candidate: Iterable<Waveform>`：待验证的完整官方目录。输入是原始目录数据，不要求已有本地数据库 ID。
- 每条候选必须携带 `officialKey`、频道、名称、波形时序和关键帧等官方内容。原始 `waveformKey` 可以为空；验证成功后会统一以 `officialKey` 生成规范稳定 key。若原始 `waveformKey` 非空，则必须与 `officialKey` 一致。

**校验规则**

- 快照不能为空，且 swing、vibration 两个频道都至少有一条目录项；`officialKey` 非空、trim 后唯一，且必须符合带非空后缀的 `official.<channel>.…` 频道命名空间。
- 每条必须是 `kind=official`、`isBuiltIn=true`，名称非空，`contentRevision` 存在且大于 0；以上身份形状、名称、时序和关键帧基本规则由 `WaveformContentValidator` 产出后映射为目录诊断。
- `durationMs`、`signalIntervalMs` 必须大于 0，`signalDelayMs` 不得小于 0；关键帧不能为空，时间必须严格递增且在 `0..durationMs` 内，值必须在 `0..100` 内。为兼容现有 bundled 目录，首帧允许非零。
- 规范为 `waveformKey=officialKey` 后，同频道官方显示名和稳定 key 均不得重复；此项由 `WaveformCollectionValidator` 处理。`officialKey` 的命名空间、频道前缀、全目录唯一性与原始非空 `waveformKey` 的一致性仍是本组件的 Authority 专属规则。

**输出**

- `ValidOfficialCatalogSnapshot(snapshot)`：返回不可变的 `OfficialCatalogSnapshot`，包含规范化后的 `waveforms` 与 `authorityByKey`。其中所有 `officialKey` 已 trim，所有 `waveformKey == officialKey`，可直接作为 `OfficialIdentityClassifier.authorityByKey` 和 `OfficialCatalogDiffPlanner.authority` 的输入。
- `InvalidOfficialCatalogSnapshot(issues)`：返回全部发现的 `OfficialCatalogSnapshotIssue`，每条带失败类型、候选行索引及可用的 `officialKey`；缺频道问题带对应 `channel`。不会返回部分可用的 Authority。

`AuthorityUnavailable` 不属于本组件输出：它表示 Authority 解析/加载层没有可供校验的 bundled 或远程候选；Validator 对已经提供的候选只返回有效或无效。

<br>

#### 4.2.5 常用槽校验 `FavoriteSlotValidator`

`FavoriteSlotValidator` 是常用槽修复链路的**只读最终计划校验器**。它可由初始化修复、远程配置应用、重置前检查等流程复用；调用方必须先建立“本次事务完成后可被槽位引用”的波形索引，并先由 `FavoriteSlotNormalizer` 计算 `FavoriteSlotPlan`。

**校验内容与边界**

- 校验 `page` 在 `0..pageCount-1`、`index` 在 `0..slotsPerPage-1`。
- 校验 `waveformId` 存在于最终可引用波形集合 `eligibleWaveforms`。
- `waveformId` 的波形频道与槽位 `channel` 一致。
- 校验同一 `(channel, page, index)` 没有多个槽位，且同一 `waveformId` 没有被多个槽位重复引用；这与 `favorite_slots` 的位置唯一、波形唯一约束保持一致。
- 同一冲突组的所有参与槽位都标记为冲突，不在 Validator 中依赖输入顺序挑选 survivor。后续由 Normalizer 根据业务规则确定规整后的唯一布局。
- 一个槽位可同时携带多个失败原因，例如页码越界且引用波形不存在；组件收集全部可发现原因，便于修复摘要与错误日志定位。


**输入**

```text
FavoriteSlotPlanValidationRequest
  plan: FavoriteSlotPlan
  eligibleWaveforms: Iterable<FavoriteSlotEligibleWaveform>
  pageCount: int
  slotsPerPage: int
```

- `plan`：Normalizer 计算出的单频道最终布局；只有 `outcome=applied` 才可进入校验。Validator 不再从原始槽位中挑选可保留项，也不重新计算页码。
- `eligibleWaveforms`：最终可引用波形的最小不可变索引，至少包含 `id` 与 `channel`。它由 Coordinator 在官方/custom 波形变更汇总后提供；不传入计划删除或缺失的波形，且 `id` 必须唯一，否则请求构造直接失败。
- `pageCount`、`slotsPerPage`：当前布局容量，例如 3 页 × 4 位。二者必须大于 0。

**输出**

```text
FavoriteSlotPlanValidationResult
  plan: FavoriteSlotPlan
  isValid: bool
  violations: List<FavoriteSlotPlanViolation>

FavoriteSlotInvalidCandidate
  slot: FavoriteSlot
  reasons: Set<FavoriteSlotValidationReason>
```

- `isValid=true` 仅表示计划内每个槽位引用存在、频道正确、位置合法、位置与波形均不重复；否则为 `false`。
- `violations`：每个失败槽位及其不可变原因集合。原因包含 `pageOutOfRange`、`indexOutOfRange`、`waveformMissing`、`waveformChannelMismatch`、`duplicatePosition`、`duplicateWaveform`。
- 所有输入快照与输出集合均不可变；Validator 绝不返回数据库操作、删除计划、幸存槽位选择或部分写入结果。

**与后续组件的时序**

```text
最终可引用波形索引 + 原始槽位 + 官方/custom 汇总后的 slotImpacts
              │
              ▼
FavoriteSlotNormalizer.plan()
              │
              ▼
       FavoriteSlotPlan
              │
              ▼
FavoriteSlotValidator.validate(plan)
       │                      │
       │有效                  │无效
       ▼                      ▼
FavoriteSlotPlanApplier     返回 violations；
（调用方事务内 replace）    不执行 apply 并使总事务回滚
```

`FavoriteSlotValidator` 不决定“最后一个槽位能否删除”、空频道使用哪个官方兜底波形，也不执行槽位删除；这些均属于 `FavoriteSlotNormalizer` 的请求策略和 `FavoriteSlotPlanApplier` 的事务写入边界。


<br>

#### 4.2.6 常用配置比较器 `WaveformConfigSnapshotComparator`

`WaveformConfigSnapshotComparator` 是远程常用配置同步的纯比较组件，回答“同一频道的本地快照与远程快照在用户可见配置语义上是否一致、差异属于什么类别”。

这里的“常用配置”指一个频道的完整 `WaveformConfigSnapshot`：槽位位置与空位、官方波形的 `officialKey`，以及自定义波形的名称和关键帧内容。数据库波形 ID、`createdAt`、`updatedAt` 等本地存储细节不参与一致性判断。

**输入、输出与前置条件**

```text
WaveformConfigSnapshotComparisonRequest
  local: WaveformConfigSnapshot
  remote: WaveformConfigSnapshot

WaveformConfigSnapshotComparison
  equivalent
    channel
    canonicalHash
  different
    channel
    localHash
    remoteHash
    slotLayoutChanged
    officialReferenceChanged
    customWaveformChanged
```

- 两个输入必须已经由各自的边界完成解析与形状校验，且 `local.channel == remote.channel`。本组件不接受原始网络 JSON，也不负责把数据库行转换为快照。
- 本地和远程任何一侧无效，应在进入比较器之前作为无效同步结果处理；比较器仍会防御性拒绝跨频道输入或单快照中重复的 `(page, index)`，避免损坏数据被静默覆盖式索引后产生错误比较结果。
- `equivalent` 返回同一份规范化快照的 hash；`different` 同时保留两侧 hash，并给出面向 UI、日志和同步策略的差异分类。分类可同时为真，例如槽位布局和自定义内容可在一次比较中同时改变。


**比较口径**

```text
local / remote 已验证 WaveformConfigSnapshot
                    │
                    ▼
         channel 是否相同？──否──► 调用方判为无效输入
                    │是
                    ▼
       canonicalJson / hash 是否相同？
              │是                 │否
              ▼                   ▼
        equivalent          逐槽位比较规范化语义
                                      │
                                      ▼
                         输出 different + 差异分类
```

- hash 是规范化快照的快速等价判断，不是对原始数据库 ID 或原始接口 JSON 的直接哈希。
    - hash 数据包含：
- 槽位比较以 `(page, index)` 为位置键：空位与非空位不同、位置不同均为 `slotLayoutChanged`。
- 官方槽位比较 `officialKey` ；同一位置的官方 key 改变，或槽位身份从官方变为自定义，或从自定义变为官方，都标记 `officialReferenceChanged`。
- 自定义槽位比较规范化名称和关键帧（`sliderValues`）；内容不同标记 `customWaveformChanged`。不以本地 waveform ID、创建时间、更新时间作为差异依据。


返回语义：

- `officialReferenceChanged`：改变的是对权威目录中某个稳定 officialKey 的引用；官方内容本身不属于远程常用配置可覆盖的对象。
- `customWaveformChanged`：两边都确实是用户波形，才有“同一位置的自定义内容是否不同”的可比性。
- `slotLayoutChanged`：只表示槽位占用/位置发生变化，不把“删除一个槽位”误判成“官方引用或自定义内容更新”。


**在同步链路中的位置**

```text
本地库 ──► Codec.snapshotFromLocal ──┐
                                      ├─► WaveformConfigSnapshotComparator
远程响应 ─► 解码与校验快照 ──────────┘              │
                                      ┌──────────────┴──────────────┐
                                      ▼                             ▼
                                equivalent                      different
                                      │                             │
                         记录本次检查成功，               暂存远程快照并标记
                         不弹出冲突选择                    pending reconciliation
                                                                    │
                                                                    ▼
                                                        UI 请求用户选择本地/云端
```

- 用户选择“使用云端”时仍必须重新请求最新远程配置，并在应用事务中再次比较。比较器不能取代 `WaveformConfigLocalGuard`：hash 防止内容被覆盖，revision 还要识别“内容被改回相同值”的并发本地编辑。
- 初始化协调器不调用本组件，初始化只保证目录与槽位数据健康。

<br>

#### 4.2.7 波形内容校验 `WaveformContentValidator`

`WaveformContentValidator` 是无状态、纯内存的单波形校验器。它只回答“一条波形本身是否可保存、可播放、可被常用槽引用”，不读写数据库、不查询同频道其他波形、不读取或修改常用槽。

它复用于 custom 新增、custom 编辑、导入和初始化审计。`WaveformTableComponent` 只执行已确认的原子表写入，不能代替本组件的业务校验。


**规则**

1. 名称 `trim()` 后非空；频道、时长、采样间隔和延迟处于控制器支持范围。
2. custom 草稿、编辑和持久化审计的关键帧至少一项；时间点从 0 开始严格递增且不超过时长；强度值必须处于可规范化范围。Authority 目录使用 `authorityCandidate` 上下文：为兼容现有 bundled 目录允许首帧非零，但后续时间仍须严格递增、不得超出时长。
3. custom 身份形状必须为 `kind=custom`、`isBuiltIn=false`、`officialKey=null`；持久化 custom 必须有稳定 key。
4. 显式校验 official 身份形状时，要求 `kind=official`、`isBuiltIn=true`、`officialKey` 非空；key 是否存在、频道是否与 Authority 一致仍由官方对账负责。

组件不修改输入。现有的强度限幅、重复时间点收敛和时长推导应先由统一内容规范化步骤完成，再将规范化结果送入本组件复核。


**输入**

```text
WaveformContentValidationRequest
  candidate: Waveform
  context: draftCreate | draftUpdate | persistedAudit | authorityCandidate
  expectedKind: custom | official?
```

- `draftCreate` 的 custom 可以尚未拥有最终 `waveformKey`；创建写入流程生成 `custom:<UUID>`。`draftUpdate` 和 `persistedAudit` 必须有非空稳定 key。`authorityCandidate` 允许原始目录行的 `waveformKey` 为空，由 `OfficialCatalogSnapshotValidator` 在成功后规范为 `officialKey`。
- 输入只含一条波形及关键帧；重名、数量、槽位引用、官方目录归属及远程冲突都不属于本组件。
- 官方目录快照仍由 `OfficialCatalogSnapshotValidator` 校验；本组件不确认 official 行是否等于 Authority。

**输出**

```text
WaveformContentValidationResult
  isValid: bool
  issues: List<WaveformContentValidationIssue>  // 不可变，可同时报告多个字段错误
  normalizedName: String?                       // 仅供集合比较，不修改 candidate
  isEligibleForFavoriteSlot: bool
```

- `isEligibleForFavoriteSlot=false` 的波形不得加入 `FavoriteSlotValidator.eligibleWaveforms`。
- 初始化中，不合格 custom 的 ID 和诊断交给后续完整性修复规划；本组件不自动删除、改名、合并或重定向波形。

**调用顺序**

```text
新增 / 编辑 custom：内容规范化（如需要）
  → WaveformContentValidator
  → WaveformCollectionValidator
  → 通过后交给 WaveformTableComponent

初始化 / 导入审计：WaveformContentValidator
  → 合格行加入最终 eligibleWaveforms
  → 不合格行交给 custom 完整性修复规划
```


<br>

#### 4.2.8 波形关联校验 `WaveformCollectionValidator`

`WaveformCollectionValidator` 是无状态、纯内存的集合关系校验器。它建立在内容校验之后，只判断候选波形放入某频道集合后是否冲突；不重复校验关键帧、不读写数据库、不产生槽位计划，也不执行删除或改名。

它让编辑页与初始化使用一致的名称、稳定 key 与数量规则：编辑时拒绝非法写入；初始化时只产出诊断，交由更高层决定是否显式修复历史数据。

**规则**

1. 持久化波形的 `waveformKey` 在集合内唯一；创建草稿的临时/空 key 不参与，由写入层生成 UUID 后复核。
2. `namePolicy=customMustNotConflictWithAnyDisplayName` 时，候选 custom 的 `trim(name)` 不得与同频道任何可显示波形重名，包含官方和不同 ID 的 custom；`namePolicy=allWaveformsMustHaveUniqueDisplayName` 时，所有候选（包括 official）均执行同频道名称唯一校验。
3. 传入 `customLimit` 时，按内容合格的同频道 custom 数量校验；更新同一 ID 不增加数量。
4. custom 不得与 official 使用相同稳定 key；official 身份归属及 `officialKey` 是否匹配 Authority 仍由 `OfficialIdentityClassifier` 与官方对账负责。


**输入**

```text
WaveformCollectionValidationRequest
  candidate: ValidatedWaveformCandidate       // 必须先通过 WaveformContentValidator
  channelWaveforms: Iterable<ValidatedWaveformCandidate>
  operation: create | update | persistedAudit
  selfId: int?                                // update/audit 时排除自身
  customLimit: int?                           // 例如编辑页传 18；初始化可不传
  namePolicy:
    customMustNotConflictWithAnyDisplayName  // custom 编辑/导入
    | allWaveformsMustHaveUniqueDisplayName  // Authority 快照
```

- 调用方负责读取数据库快照并筛掉内容不合格的行；混入其他频道的集合必须报告 `mixedChannelInput`，不能跨频道计算重名。
- `customLimit` 是调用策略而非组件常量，避免初始化因旧版本数量限制而静默删除历史数据。


**输出**

```text
WaveformCollectionValidationResult
  isValid: bool
  issues: List<WaveformCollectionValidationIssue>  // 不可变
  conflictingWaveformIds: Set<int>
  normalizedName: String
```

- `issues` 可同时包含 `duplicateWaveformKey`、`duplicateDisplayName`、`customLimitExceeded` 和 `mixedChannelInput`；不能发现一个冲突后隐藏其余问题。
- 正常新增、修改遇到重名或重复正式 key 时拒绝写入并返回具体冲突。初始化审计不会把集合校验结果直接丢弃：`CustomWaveformIntegrityPlanner` 消费这些诊断，并在可安全确定唯一保留项时按统一的 survivor 规则生成清理计划；Authority 目录的同频道重名仍由 `OfficialCatalogSnapshotValidator` 作为无效目录拒绝。

**与常用槽组件的边界**

```text
WaveformContentValidator      → 单条波形自身是否可用
WaveformCollectionValidator   → 加入本频道后是否冲突
FavoriteSlotValidator         → 槽位引用是否存在、同频道、未重复且位置合法
FavoriteSlotNormalizer        → 将有效槽位规整为连续布局；空频道执行调用方指定的默认策略
```

因此新增或修改波形不需要调用初始化协调器：内容与集合校验通过后写波形表；仅当删除或修复使波形不可引用时，调用方才将最终可引用集合交给 `FavoriteSlotValidator` 和 `FavoriteSlotNormalizer` 生成槽位计划。

<br>

#### 4.2.9 重复波形保留选择器 `WaveformDuplicateSurvivorSelector`

`WaveformDuplicateSurvivorSelector` 是无状态、纯内存的排序选择器。从输入组内选出唯一 survivor。zai 

**输入**

```text
WaveformDuplicateSurvivorSelectionRequest
  conflictKind: waveformKey | displayName | officialKey
  channel: WaveformChannel
  candidates: Iterable<WaveformDuplicateCandidate>

WaveformDuplicateCandidate
  waveform: Waveform
  priority: authorityConfirmedOfficial | preferred | normal
```

- `candidates` 必须是同一频道、同一冲突组内且已通过本流程所需内容校验。待插入的 Authority 官方行可以作为 `authorityConfirmedOfficial` 候选（它尚无本地 ID，但必须有稳定 `waveformKey`）；所有会被丢弃的本地 loser 必须有持久化 ID。空组、跨频道组或缺少稳定 key 是调用错误。
- `authorityConfirmedOfficial` 仅能由已验证 Authority 对账后的最终官方行标记；历史 `kind=official`、疑似官方行不能借此获得优先级。
- `preferred` 用于同一 officialKey 的多条本地候选中“内容已与当前 Authority 完全一致”的行；它只可由 `OfficialCatalogDiffPlanner` 标记。其余候选使用 `normal`。
- `conflictKind` 只用于诊断与调用方验证分组，不改变排序规则。

**输出与选择规则**

```text
WaveformDuplicateSurvivorSelection
  survivorId: int?                 // 待插入 Authority 行时为空
  survivorWaveformKey: String       // 始终存在，可指向待插入目标
  discardedIds: Set<int>
  reason: authorityConfirmedOfficial | preferred | latestUpdatedAtThenLargestId
```

1. 先在最高优先级的候选集合中选择：`authorityConfirmedOfficial` 高于 `preferred`，高于 `normal`；同一合法 Authority key 理论上只能有一条 Authority 已确认行，若调用方提供多条，必须先由官方对账收敛。
2. 同一优先级内保留 `updatedAt` 最新的一行；时间相同时保留 ID 最大的一行。
3. 选择器不根据名称、内容相似度或 `kind` 自行猜测优先级；无法证明为 Authority 官方、且没有调用方明确标记为 `preferred` 的行，与 custom 一样只走时间、ID 规则。

<br>

#### 4.2.10 重复波形清理计划生成器 `WaveformDuplicateResolutionPlanner`

`WaveformDuplicateResolutionPlanner` 消费已经选出的 survivor，并把“删除 loser 后槽位如何保持安全”转换为纯计划。它不写数据库、不直接替换槽位，也不决定槽位最终页码；最终布局仍由 `FavoriteSlotValidator` 与 `FavoriteSlotNormalizer` 统一决定。

**输入与输出**

```text
WaveformDuplicateResolutionRequest
  selection: WaveformDuplicateSurvivorSelection
  survivor: Waveform
  discarded: Iterable<Waveform>
  favoriteSlots: Iterable<FavoriteSlot>

WaveformDuplicateResolutionPlan
  deleteWaveformIds: Set<int>
  remapCandidates: List<FavoriteSlotRemapCandidate>
  invalidateFavoriteSlotByWaveformId: Set<int>
  diagnostics
```

- 仅当 loser 与 survivor 同频道时，才为其槽位输出 `sourceWaveformId → targetWaveformKey` 的重定向候选；不同频道绝不重定向，只标记源引用失效。
- 同一 loser 可以同时有重定向候选和失效标记：执行方先仅处理频道正确的候选，再清理其余源引用，避免损坏的跨频道引用被迁移。
- 本组件不在“survivor 已被另一个槽位引用”时自行挑选槽位 winner；该冲突留给最终槽位校验、规整与按频道计划执行，保证所有删除来源使用同一套槽位规则。

<br>

#### 4.2.11 自定义波形完整性规划器 `CustomWaveformIntegrityPlanner`

`CustomWaveformIntegrityPlanner` 是初始化/历史审计使用的纯计划生成器。它只处理本地 custom 行及其与**最终已确认官方行**的集合冲突；不选择 Authority、不修改官方目录、不写数据库。

**输入**

```text
CustomWaveformIntegrityPlanningRequest
  localCustomWaveforms: Iterable<Waveform>
  finalAuthorityConfirmedOfficials: Iterable<Waveform>
  favoriteSlots: Iterable<FavoriteSlot>
  customLimit: int?                 // 初始化传编辑上限，仅诊断

CustomWaveformIntegrityPlan
  invalidContentDeleteWaveformIds
  duplicateResolutionPlans
  deleteWaveformIds
  remapFavoriteSlotCandidates
  invalidateFavoriteSlotByWaveformId
  customLimitExceededChannels
  diagnostics
```

**初始化审计规则**

- 每条 local custom 先调用 `WaveformContentValidator(context=persistedAudit, expectedKind=custom)`；名称为空、关键帧为空/越界、时序非法或身份/key 非法等不可播放内容没有 survivor，计划删除该波形及其槽位引用。
- 内容合格的 custom 按频道进入 `WaveformCollectionValidator(operation=persistedAudit)`：正式 `waveformKey` 重复、custom 与 official 或其他 custom 重名均形成冲突组。
- 每个可收敛冲突组调用 `WaveformDuplicateSurvivorSelector` 和 `WaveformDuplicateResolutionPlanner`。与最终已确认官方行同名时官方行为 survivor；其余冲突按 `updatedAt` 最新、ID 最大保留。删除 loser 的同频道槽位可重定向，跨频道/无法安全重定向的引用失效后由槽位流程清理。
- custom 数量超过编辑上限只记录 `customLimitExceededChannels` 与诊断，初始化不删除历史 custom；后续新增流程仍以该上限拒绝创建。

重复组按“正式 `waveformKey` → 显示名”的顺序处理：每轮先从活动集合中选 survivor、移除 loser，再用剩余活动集合构造下一轮冲突组。这样同一历史行同时参与 key、名称冲突时只会删除一次，也不会让两个独立分组给出相互矛盾的 survivor。

输出计划只描述删除、候选重定向和诊断；它不直接生成 `FavoriteSlotPlan`，也不把任何行变更为 official。

<br>

#### 4.2.12 常用预设候选解析器 `FavoriteSlotPresetResolver`

`FavoriteSlotPresetResolver` 是“完整控制器读取数据”到“可播放常用预设”的纯业务规则组件。本组件只在读取时对已提交槽位做安全投影，提供合法的可展示可操作的常用配置波形集合。接入包含控制器主页 `ControllerProductPage` 的主页波形和共鸣 resonance 模块预设波形。

`FavoriteSlotPresetResolver` 只负责过滤非法波形，不做槽位重排，不修改数据，因此槽位上索引保持和实际槽位索引保持一致，错误波形过滤后槽位出现空缺，可能导致主页展示标签页非连续。槽位规则仅由初始化和操作校验进行保证。常用配置也不接入本组件，因此异常情况下常用配置页会展示异常波形。


**输入与输出**

```text
resolve(
  waveforms: Iterable<Waveform>,
  slots: Iterable<FavoriteSlot>,
) → ControllerPresetCandidates

ControllerPresetCandidates // 完整槽位结果
  swingSlots: List<ResolvedFavoriteSlotPreset>
  vibrationSlots: List<ResolvedFavoriteSlotPreset>
  swing / vibration / forChannel(channel): List<Waveform>
  resolvedForChannel(channel): List<ResolvedFavoriteSlotPreset>

ResolvedFavoriteSlotPreset
  slot: FavoriteSlot                 // 保留 page、index 与 waveformId
  waveform: Waveform                 // 已验证、可播放的同频道波形
```

| 输入 | 处理规则 |
|---|---|
| `waveforms` | 建立 `waveformId → Waveform` 只读索引；不按名称、ID、创建/更新时间重排。 |
| `slots` | 按频道拆分，再按 `page ASC → index ASC` 排序；此顺序就是候选和默认回退顺序。 |
| 槽位引用的 waveform | 只有波形存在、频道与槽位相同、名称非空，并且通过 `WaveformContentValidator` 时才进入候选：custom 使用 `persistedAudit`，official 保留 Authority 的 `authorityCandidate` 时序语义；两者均以 `expectedKind=effectiveKind` 复核身份。 |
| 同一频道的重复 `waveformId` 引用 | 只保留排序靠前的第一次引用，避免 UI 出现重复预设。 |

**输出与责任边界**

- 缺失引用、跨频道引用、空名称、内容非法和重复引用一律忽略；Resolver 不删除这些历史坏行、不记录同步状态，也不产生修复计划。初始化审计/修复链路才负责持久化清理。
- 输出始终含两个 `ResolvedFavoriteSlotPreset` List；每一项同时保留原槽位位置与验证后的波形。空 List 表示“本次已提交配置中该频道没有可播放预设”，不是 loading 或读取失败。
- 它不接收 `Ref`、Repository、DAO、网络客户端或播放服务，因此可在纯单元测试中验证排序和过滤。
- `controllerPresetCandidatesProvider` 负责 Provider 生命周期和初始化门控：初始化成功后读取 `waveformsProvider`、`favoriteSlotsProvider`，再调用本 Resolver；它把 loading/error 包装为 `AsyncValue`。Resolver 本身不等待初始化。
- `ControllerStateNotifier` 通过 `forChannel(channel)` 取得波形列表以维持当前选择或回退第一个候选；`PlayerBottomDevicePanel` 用同一投影展示/暂存选择。二者不得再次从原始 `FavoriteSlot` 自行映射候选。
- `ControllerProductPage` 用同一组 `ResolvedFavoriteSlotPreset` 渲染全部**非空**槽位、定位当前选中项并响应点击；网格中的空位置仍由页面按固定 `page/index` 补出。页面不得再以原始槽位自行执行 `waveformId → Waveform` 映射。

```text
waveformsProvider: Future<List<Waveform>>
favoriteSlotsProvider: Future<List<FavoriteSlot>>
                  │
                  ▼
controllerPresetCandidatesProvider
  ├─ 等待目录初始化成功
  └─ FavoriteSlotPresetResolver.resolve(...)
                  │
                  ▼
AsyncValue<ControllerPresetCandidates>
       ├─ ControllerStateNotifier（默认/当前选择）
       ├─ ControllerProductPage（非空槽位卡片、选中定位与点击）
       └─ Resonance PlayerBottomDevicePanel（候选展示）
```

<br>
<br>

#### 4.2.13 配置作用域能力契约 `ConfigurationScope`

`ConfigurationScope` 是控制器组件共同消费的能力契约：它既隔离用户库中的配置数据，也唯一决定目录和配置流程允许处理哪些频道。`OmaoProductId` / `ControllerProduct` 只负责识别已连接的产品并选择 scope，不能成为 Loader、Validator、Repair Coordinator、同步或页面 Provider 重复判断能力的条件。当前固定映射如下：

| `ConfigurationScope` | 对应产品 | `supportedWaveformChannels` | 目录与默认槽位的有效频道 |
|---|---|---|---|
| `omaoOne` | OMAO-ONE | `{swing, vibration}` | `swing`、`vibration` |
| `omaoMio` | OMAO-MIO | `{vibration}` | 仅 `vibration` |

Scope 必须提供（或可由 scope 唯一推导出）`supportedWaveformChannels`。所有涉及“目录应包含哪些频道”的组件都使用这一集合，不允许依赖通用的“双频道”默认值。

```text
已识别产品
    │  product → ConfigurationScope
    ▼
ConfigurationScope
    │  scope → supportedWaveformChannels
    ├──► Bundled / Remote catalog 选择与频道过滤
    ├──► Authority snapshot 校验 requiredChannels
    ├──► 目录对账、默认槽位与重置 targetChannels
    ├──► scope-bound waveforms / favorite slots 读取
    └──► 远程配置请求、解码与同步频道
```

特别地，MIO 的 bundled Loader 会只输出 `vibration` 目录；随后 Authority snapshot 校验也必须以 `{vibration}` 作为 `requiredChannels`。若校验器沿用默认的 `{swing, vibration}`，会把一个合法的 MIO 单频道目录误判为缺少 `swing`，并以 `invalidAuthority` 阻断初始化；页面只能看到泛化的“官方目录暂不可用”。这是能力边界未贯穿初始化链路的错误，而不是资源未打包、网络不可用或目录内容缺失。

scope 也是持久化标识的一部分：`waveforms` 的官方 `waveform_key` 只在 `(configuration_scope, waveform_key)` 内唯一，允许 ONE 与 MIO 复用稳定的官方 key。v15 尚未上线，因此预发布 v15 数据库若仍保留旧的全局 `waveform_key` 唯一约束，必须在打开时原地修复为复合唯一约束，并保持 `user_version = 15`；不得为此额外发布 v16。

当前 scope 与产品能力是一对一的静态映射，因此无需新增独立 profile 组件。未来只有在同一 scope 内会随固件、授权、地区或运行时协商而改变频道/槽位/协议能力时，才在 scope 之上引入解析后的 capability profile；届时仍由 scope 选择 profile，业务链路继续只消费统一的能力契约。

<br>
<br>

#### 4.2.14 外部入口焦点策略 `ControllerEntryFocusPolicy`

`ControllerEntryFocusPolicy` 是无副作用的纯 Dart 业务规则。接口等价于 `resolve(orderedProducts, factsByProduct)`，返回 `ControllerEntryFocus.product(product)` 或 `ControllerEntryFocus.connectDevice()`；它不依赖 Riverpod，因此可用排列组合单测覆盖产品顺序和三层优先级。

```text
for product in orderedProducts:
  若 factsByProduct[product].hasActiveStrengthOutput → product 页面

for product in orderedProducts:
  若 factsByProduct[product].isConnected → product 页面

否则 → 新增设备页面
```

Policy 不对 `orderedProducts` 排序，也不识别 ONE/MIO 的名称或枚举值。因此当目录调整产品次序、未来注册新产品，或不同账号拥有不同产品集合时，“第一个”始终是传入列表的第一个命中项。没有产品历史时不调用该策略，由 `ControllerEntryScreen` 展示 `FirstConnectionScreen`。

策略结果仅是**外部进入时的默认初始焦点**：`ControllerEntryScreen` 创建 `ControllerScreen(initialFocus: ...)` 后，容器使用该结果初始化 `PageController`。运行时事实变化、普通 rebuild 与产品页内状态刷新不得再次执行跳页。刚成功连接产生的 `ControllerProductPageFocusIntent(successToken)` 是独立的一次性精确导航事件，优先于此默认值，仍仅由 `ControllerScreen` 执行跳页。

<br>
<br>

### 4.3 数据适配与审计层

#### 4.3.1 持久化波形行安全审计 `PersistedWaveformRowAuditor`

`PersistedWaveformRowAuditor` 是读取用户库后的第一道纯解码边界。它接收仍保留数据库字符串字段的 waveform 原始行，避免在调用 `WaveformChannel.values.byName()` 或 `WaveformKind.values.byName()` 时因历史未知枚举让整个初始化失败。

它不读写数据库、不调用 Authority、不删除数据，也不代替 `WaveformContentValidator`、`WaveformCollectionValidator` 或重复项组件。

**输入、输出**

```text
PersistedWaveformRow
  id
  waveformKey / name
  channel: String                 // 尚未转换为 WaveformChannel
  durationMs / signalIntervalMs / signalDelayMs
  kind: String                    // 尚未转换为 WaveformKind
  officialKey / contentRevision / isBuiltIn
  createdAt / updatedAt
  keyframes

PersistedWaveformRowAuditResult
  decodedWaveforms: List<Waveform>
  rejectedRows: List<PersistedWaveformRowRejection>
  rejectedPersistedWaveformIds: Set<int>    // 仅正 ID，可供上层安全删除
  diagnostics: List<PersistedWaveformRowAuditIssue>
```

**审计规则**

- `id` 必须为正数且在本次读取快照内唯一，`channel` 只能为 `swing` / `vibration`，`kind` 只能为 `official` / `custom`。任一条件不满足时，该行不进入领域波形集合，并为每个独立问题输出诊断；重复 ID 的所有行均拒绝，不猜测 survivor。
- 审计不对枚举值做 `trim`、大小写兼容或猜测映射；例如 `" swing "` 仍是未知频道。历史数据只能被明确诊断，不能被静默猜测为其他频道。
- 其余字段按原值构造领域 `Waveform`，再交由后续内容、集合、官方身份和重复项组件判断业务有效性；例如空名称、空 key、关键帧非法不属于本组件的拒绝范围。
- 输入关键帧和所有输出集合均不可变。组件不修改原始行，也不产生数据库操作或最终槽位布局。

**初始化接入位置**

```text
DAO 原始 waveform 行
        │
        ▼
PersistedWaveformRowAuditor
        │
        ├─ decodedWaveforms ─► OfficialIdentityClassifier
        │                      + WaveformContentValidator
        │                      + WaveformCollectionValidator
        │
        └─ rejectedPersistedWaveformIds ─► Coordinator 在同一事务中先删除
                                            其槽位引用，再删除波形/关键帧
                                              │
                                              ▼
                                   剩余 decodedWaveforms 再进入官方/custom 规划
```

`favorite_slots.channel` 同样可能出现未知枚举；它不应由本组件兼管，后续应以对应的 `PersistedFavoriteSlotRowAuditor` 在槽位映射前处理。


#### 4.3.2 持久化常用槽行安全审计 `PersistedFavoriteSlotRowAuditor`

`PersistedFavoriteSlotRowAuditor` 是槽位映射前的纯解码边界。它接收保留数据库字符串频道字段的原始槽位行，防止历史未知 `channel` 在转换 `WaveformChannel` 时让整个初始化失败。

**输入、输出**

```text
PersistedFavoriteSlotRow
  id
  channel: String                 // 尚未转换为 WaveformChannel
  page / index / waveformId

PersistedFavoriteSlotRowAuditResult
  decodedSlots: List<FavoriteSlot>
  rejectedRows: List<PersistedFavoriteSlotRowRejection>
  rejectedPersistedSlotIds: Set<int>            // 仅正 ID
  diagnostics: List<PersistedFavoriteSlotRowAuditIssue>
```

**审计规则与边界**

1. `id` 必须为正数且在本次读取快照内唯一，`channel` 必须精确为 `swing` / `vibration`。不满足时拒绝该行并返回全部独立诊断；重复 ID 的全部行均拒绝，不选 survivor。
2. `page`、`index`、`waveformId` 均按原值安全转换，不在本组件中决定其是否可用。负页码、越界位置、缺失波形、跨频道引用和重复引用分别由 `FavoriteSlotValidator` / `FavoriteSlotNormalizer` 诊断与规整，避免与槽位规则重复。
3. 输入与输出均为不可变快照；组件不读写数据库、不生成删除 SQL、不调用波形或 Authority 组件。

**初始化接入位置**

```text
DAO 原始 favorite_slot 行
        │
        ▼
PersistedFavoriteSlotRowAuditor
        │
        ├─ decodedSlots ───────────────► FavoriteSlotNormalizer / Validator
        │
        └─ rejectedPersistedSlotIds ───► Coordinator 在同一事务中按槽位 ID 删除
                                           │
                                           ▼
                                剩余 decodedSlots 进入后续规整与校验
```

#### 4.3.3 远程常用配置规整器 `RemoteWaveformConfigNormalizer`

`RemoteWaveformConfigNormalizer` 将 Fetcher 已完成传输层解码的 `DecodedWaveformSlot` 规整为可比较的 `WaveformConfigSnapshot`。它解决的是“远端某一槽位在当前用户库的官方目录里究竟是 official 还是 custom”的关联问题；不是 `FavoriteSlotNormalizer`，不会重排、补齐或写入用户的常用槽位。

```text
输入
  channel
  slots: Fetcher 返回的固定 12 槽位 DTO
  officialKeysByWaveformKey: 当前频道本地 official waveformKey → officialKey
  officialKeysByName: 仅兼容旧 keyless 协议的名称 → officialKey

输出
  ValidRemoteWaveformConfigNormalization
    snapshot: WaveformConfigSnapshot
  或
  InvalidRemoteWaveformConfigNormalization
    diagnostics
```

- 完整 key 模式下，official 只能由当前频道 `waveformKey` 映射到本地 official；远端把官方 key 伪装为 custom、未知官方 key、或同时携带冲突 `officialKey` 均拒绝。
- 旧 keyless 模式仅可用 `officialKey` / 名称兼容映射；不得把该兼容规则扩展到完整 key 模式，以免同名 custom 覆盖官方身份。
- 输出 Snapshot 保留固定槽位位置、official 引用和 custom 内容；它只做身份归类，不执行 custom 去重、最终槽位计划或数据库 ID 分配。
- 组件不持有 DAO。调用方先读取当前频道的官方行构造两个索引，再调用本组件；因此它可在 Repository、后续同步协调器或导入边界复用。

规整成功后的远端 Snapshot 与本地 Snapshot 一并交给`WaveformConfigSnapshotComparator`：

```text
RemoteWaveformConfigFetcher
  → RemoteWaveformConfigNormalizer
  → WaveformConfigSnapshotComparator
  → equivalent / different(localHash, remoteHash, 差异分类)
```

<br>
<br>

### 4.4 持久化执行层

#### 4.4.1 波形编辑数据 `WaveformTableComponent`

`WaveformTableComponent` 是波形主表和关键帧表的写入组件。它只负责把已经决定好的波形变更写入 `waveforms`、`waveform_keyframes`；不负责判断编辑是否合理、目录权威性，也不处理常用槽位关联。

**输入、输出与事务边界**

入口仅为 `applyInTransaction(WaveformTablePlan plan)`：

| 对象 | 内容 | 约束 |
| --- | --- | --- |
| `WaveformTableUpsert` | 一个完整的领域 `Waveform`（包含关键帧） | `id == 0` 表示新增；非 0 表示按该 ID 更新。`waveformKey` 必须为非空稳定 key。 |
| `WaveformTablePlan` | `upserts` 与 `deleteWaveformIds` | 两个集合在构造后不可变；计划不包含任何 `favorite_slots` 操作。 |
| `WaveformTableWriteResult` | `idsByWaveformKey` | 返回本次新增或更新后的 `waveformKey → 数据库 id` 映射；映射不可变，供 Coordinator 后续创建或重定向槽位。 |
---

组件**不自行开启、提交或回滚事务**。它仅由 Repair Coordinator 或 ControllerRepository 在已获取用户库写入队列、已开启的同一个数据库事务中调用；任一步写入或数据库约束失败时，由该外层事务整体回滚。

正常业务页面不应直接调用它，后续统一由 Repository/Coordinator 编排。

**固定写入规则**

- 每个 upsert 先校验 `waveformKey.trim()` 非空；空 key 在任何表写入前报错。
- 新增时插入 `waveforms`；更新时以既有 ID 覆盖波形主记录，并更新 `updatedAt`。未提供创建/更新时间时使用当前时间。
- 每次新增或更新都先删除该波形的全部旧 `waveform_keyframes`，再插入本次完整关键帧集合，因此关键帧是**整体替换**，不是增量合并。
- 关键帧按 `timeMs` 升序写入；同一波形内重复 `timeMs` 在写入前报错，避免依赖数据库唯一约束留下部分数据。
- 所有 upsert 完成后，才依次执行 `deleteWaveformIds`，删除时只删除关键帧和波形主行。
- `waveform_key` 的唯一性、官方/自定义身份字段等最终一致性仍由数据库 schema 约束保证；重复 key 或不合法字段导致的数据库错误同样由外层事务回滚。
- 自定义波形 `UNIQUE(channel, trim(name)) WHERE kind = 'custom'` 由数据库约束。

**与常用槽位的边界**

- 组件不读取、不新增、不删除，也不重定向 `favorite_slots`。
- `favorite_slots.waveform_id` 使用 `ON DELETE RESTRICT`。若待删波形仍被槽位引用，数据库拒绝删除，组件不会偷偷清理槽位；波形、关键帧、槽位随外层事务一起保持原状。
- 因此 Coordinator 必须先决定槽位的最终去向：新增波形时可先调用本组件取得 ID，再写槽位；删除或合并波形时，必须先重定向/替换相关槽位，再提交不含引用的删除计划。需要“先新增、再改槽位、再删除”时，在同一个总事务中分阶段调用即可。

<br>


#### 4.4.2 常用槽执行器 `FavoriteSlotPlanApplier`

`FavoriteSlotPlanApplier` 定位为“槽位计划的纯持久化执行器”
- 接收已经由 `FavoriteSlotNormalizer` 生成、或由调用方为受控清空场景显式构造的 `outcome=applied` 最终槽位计划。
- 在 Repair Coordinator 或 ControllerRepository 已开启的 DB 事务中，按频道整体替换 favorite_slots。
- 支持一次应用一个或多个频道的计划；批量模式应先校验全部计划，再写任一频道。
- 不查询波形表、不调用 WaveformTableComponent、不重新判断波形是否存在或是否属于频道。
- 不重新规整页码、位置、重复项；这些是 FavoriteSlotNormalizer 的职责。
- 不负责删除波形。涉及波形删除的目录修复由 RepairCoordinator、普通 custom 删除则由 ControllerRepository 按“先写槽位、后删波形”的顺序调度。

`FavoriteSlotPlan` 已携带必填 `channel`。即使 `slots` 为空，Applier 也能确定唯一要 replace 的频道：

```dart
Future<void> applyInTransaction(FavoriteSlotPlan plan);

Future<void> applyAllInTransaction(
  Iterable<FavoriteSlotPlan> plans,
);
```

执行前的最小保护：

- 只接受 `outcome == applied` 的计划；
- 拒绝同一批次中两个计划对应同一频道；
- 防御性确认计划内槽位频道都等于 `plan.channel`；
- 其他完整性由 Normalizer 和数据库约束（外键与唯一约束）负责。

对于 `lastSlotRemovalRejected`、`editRejected`、`minimumSlotUnresolved`，Applier 会直接拒绝执行，不能把它们误写成空频道。若业务明确要求清空频道，应传入 `outcome=applied`、`slots=[]` 且带目标 `channel` 的显式计划。

写入策略复用 DAO 的“整频道 replace”：先删除该频道旧槽位，再批量插入计划中的最终槽位。组件自身不启动事务；Repair Coordinator 或 ControllerRepository 必须持有外层事务，因此任一写入失败都会整体回滚。

**本组对普通 custom 删除的使用约束。** Repository 只能在删除目标 waveform 前调用 Applier，且必须先让 `FavoriteSlotValidator` 用“删除后可引用的最终波形索引”复核同一计划。Applier 不负责确认目标是否仍被引用、不会自动删除槽位所指的波形，也不会写 snapshot/outbox；这些顺序和同步状态仍是 Repository 事务职责。

空批次合法且是 no-op，不写入任何频道；适用于上层计算后没有受影响频道的情况。

输出为 `Future<void>`；它不生成新 ID，也不做业务决策。

<br>

### 4.5 应用契约与恢复策略

#### 4.5.1 初始化结果契约 `ControllerCatalogInitializationResult`

`ControllerCatalogInitializationResult` 定义控制器初始化在应用层对外可观察的稳定结果。它位于 `application/models/controller_catalog_initialization_result.dart`，不是协调器的内部 Outcome，也不包含 UI 文案、数据库操作或恢复动作。

```text
sealed ControllerCatalogInitializationResult
  ├─ ControllerCatalogInitializationSucceeded
  │    authoritySource / authorityRevision / authorityHash / readRefreshRevision
  ├─ ControllerCatalogInitializationFailed
  │    code / phase / immutable diagnostics
  └─ ControllerCatalogInitializationStale

ControllerCatalogInitializationReadBlocked implements Exception
  result: ControllerCatalogInitializationResult
  // 仅供读取/同步 Provider 终止不安全读库；不等同于新的失败码
```

```text
ControllerCatalogInitializationFailureCode
  authorityUnavailable          // 无可用 Authority
  invalidAuthority              // Authority 元数据或目录内容非法
  configurationRepairFailed     // 控制器配置修复事务失败且已回滚
  readRefreshPublicationFailed  // 事务已提交，仅内存读取刷新发布失败
  userStorageUnavailable        // 用户库打开、迁移、schema 或基础存储不可用
  unexpected                    // 未分类运行时异常

ControllerCatalogInitializationPhase
  awaitingUserStorage
  resolvingAuthority
  validatingAuthority
  repairingConfiguration
  publishingReadRefresh
```

**语义与边界**

- `Succeeded` 是正常读取 `waveforms`、`favorite_slots` 的放行结果。`Failed(readRefreshPublicationFailed)` 明确表示事务已提交，读取 Provider 可重新从数据库取数以恢复页面；其余 Result 不得以“库中仍有旧行”为由绕过初始化直接查询 Repository。
- `Failed` 的 `diagnostics` 为不可变原始诊断快照，供日志、错误上报和测试断言使用；页面只能根据 `code` 和恢复策略决定交互，不能解析异常文本。
- `Stale` 表示 SessionLease 已失效或 storage epoch 已变化。它不属于用户可见失败，旧页面不得显示重试、重置或错误提示。
- 恢复策略消费该契约，但不属于该模型：`authorityUnavailable`、`invalidAuthority` 对应仅重试；`configurationRepairFailed` 对应重试与二次确认后的重置；`readRefreshPublicationFailed` 对应失效读取并重读；`userStorageUnavailable`、`unexpected` 交给上层用户库恢复。
- `ControllerCatalogInitializationReadBlocked` 只在读取 Provider 或远程常用配置同步的初始化前置条件未满足时抛出；它完整保留 Result，禁止调用方退回 Repository 直接查询。

<br>
<br>

#### 4.5.2 初始化恢复策略 `ControllerCatalogInitializationRecoveryPolicy`

这是不读写数据库、不发请求、不执行重置的纯应用层策略。它只将 4.17 的 Result 归约为页面可理解的建议动作；页面仍负责是否展示入口、何时发起重试，以及经二次确认后是否调用重置协调器。

```text
输入
  ControllerCatalogInitializationResult

输出
  ControllerCatalogInitializationRecoveryAction
    none / retryOnly / retryAndReset / refreshReadsOnly / storageRecovery
```

| Result | 建议动作 |
|---|---|
| `Succeeded` / `Stale` | `none` |
| `Failed(authorityUnavailable)` / `Failed(invalidAuthority)` | `retryOnly` |
| `Failed(configurationRepairFailed)` | `retryAndReset` |
| `Failed(readRefreshPublicationFailed)` | `refreshReadsOnly` |
| `Failed(userStorageUnavailable)` / `Failed(unexpected)` | `storageRecovery` |

该策略不解析 `diagnostics` 文本，也不因 `Stale` 展示错误或恢复入口。

<br>
<br>

#### 4.5.3 产品展示顺序 `ControllerProductPresentationOrderProvider`

这是 Controller 产品页的唯一展示顺序来源。它接收当前账号可展示的 `ControllerProduct` 集合，并依照产品目录定义输出不可变的 `orderedProducts`。`ControllerEntryScreen` 的外部进入焦点、`ControllerScreen` 的产品页构建和未来新增产品的默认位置都消费这一顺序；任何调用方都不得再通过枚举声明顺序、产品名称、最近连接时间、BLE 回调到达顺序或各产品当前状态自行排序。

**输入与输出**

| 输入 / 输出 | 约束 |
| --- | --- |
| 输入：当前账号的可展示产品集合 | 来源仍是成功产品历史；该集合只说明页面资格，不代表当前设备在线。 |
| 输入：产品目录展示顺序 | 是唯一允许定义 ONE、MIO 与后续产品相对位置的来源。调整目录顺序即可使所有入口和容器采用新顺序。 |
| 输出：`List<ControllerProduct> orderedProducts` | 去重、不可变，且只包含输入集合中的产品；下游只遍历，不得再次排序。 |

它不读取强度、播放、连接状态、`PageController` 或连接成功 token；这些动态事实属于后续事实 Provider 与 Policy。

<br>
<br>

#### 4.5.4 产品入口事实 `controllerProductEntryFactsProvider(product)`

这是按产品 family 提供的只读应用状态归约 Provider。它将各产品不同的强度/电机实现收敛为入口焦点需要的统一 `ControllerProductEntryFacts`，使 `ControllerEntryScreen` 不需要知道 ONE 是双电机、MIO 是单电机，也不需要直接订阅播放器或 Device Control 内部对象。

```text
ControllerProductEntryFacts
├─ hasActiveStrengthOutput
└─ isConnected
```

| 事实 | 判定 | 明确不包含 |
| --- | --- | --- |
| `hasActiveStrengthOutput` | 本产品具备有效 Device target，Controller preset 输出已获授权，且至少一个属于该产品的电机有效强度大于 `0`。 | 断连后残留的滑块值、尚未获授权的乐观值、剧情/共鸣 owner 的输出、产品历史。 |
| `isConnected` | 本产品唯一 runtime Device 为 `ready`，且不存在产品冲突。 | connecting、reconnecting、历史曾连接、扫描候选。 |

该 Provider 只归约单个产品当前事实；它不决定产品是否可展示、不定义产品排序、不决定焦点、也不写入或停止输出。

<br>
<br>

#### 4.5.5 共享预设控制状态 `PresetControlState`


`PresetControlState` 是 Controller 应用层的预设控制状态及其协调边界。Controller 预设页和 Resonance 预设面板是同一个 `preset` 输出来源的两个入口：它们读写同一份状态，使用同一套输出组件，不能各自申请、持有或释放一套 grant。页面切换和重建不构成启动或停止操作。

该状态的业务协调器是 preset 申请句柄的唯一持有者和取消者；两个页面只提交操作并订阅状态，页面 dispose 不取消共享申请。异步清理须核对请求身份、target 和意图代次，不能由旧回调取消新意图；详见 [Device 请求句柄的单一所有权](Device设备管理.md#26-设备控制)。

- 状态包含用户意图、各产品和频道的波形及强度，以及按 exact target（`logicalDeviceId + connectionSessionId`）区分的请求、grant 和失败状态。用户意图与 Device 已授权事实分别保存；grant 和 session 仅为运行时引用，不持久化。
- 用户启动或调整预设时，入口调用同一组件，立即更新目标强度并向各入口发布。组件在后台以 `DeviceOutputOwner.preset` 逐 target 向 Device 申请，`controlStatus` 表达执行进度；Device Policy 决定接管，组件不调用同步共鸣或 Story 的停止接口。各 target 独立获批、等待或失败，不假设多设备原子成功。
- 获得与当前请求和 target 匹配的 grant 后才绑定相应波形生产者。组件持续订阅持有 grant 的 exact target 控制状态；进入交接、失权、会话失效或提交被拒绝时，停止对应生产者并丢弃绑定，按原因更新共享状态。旧 grant、旧订阅和迟到回调不得影响新请求或新 session。
- UI 在用户操作时立即展示目标档位，正常异步授权过程不强制切换为等待界面；等待明显变长时才提示处理中。只有匹配 grant 获批才形成已授权事实，不能把即时档位显示作为已输出证明。Controller UI、Resonance 和浮窗消费同一目标及结果，并可按 target 展示部分成功、被接管和失败原因。
- 明确失败的强度纠正由本协调器完成，覆盖首次申请拒绝、目标不可用、持有授权后失权及提交失败；无有效输出授权时清零该产品通道，按最新目标及请求身份处理，旧失败不能回滚新操作。不得只发布 `rejected` 却继续保留本次失败写入的正强度，也不得由各 UI 自行推断“实际值”。
- 同一次用户启动遇到临时交接时可等待其完成并由 Device 重新仲裁；用户关闭、请求被替代、断连或 session 改变时取消等待，迟到获批必须释放且不得启动。被抢占或断连后的旧正强度不得仅因页面重建、设备恢复或状态回传而自动重新申请；重新启动需要明确用户操作。
- 状态协调器只管理 preset 自身的意图、输出和 UI 投影；owner 优先级、停止顺序和 grant 有效性由 Device 负责。同步共鸣与 Story 的对应契约见 [输出来源控制状态](输出来源控制状态.md)。

<br>
<br>

## 5. 数据存储

控制器数据采用 **账号隔离的本地 SQLite（Drift）** 存储；每个已登录账号对应独立应用文档目录`/users/<userId>/omao.db`，数据库由 `UserStorageService` 打开并持有。控制器模块不直接在界面层访问表：界面通过 Riverpod 获取 `ControllerRepository`，Repository 负责领域模型与数据表互转、事务边界和业务校验；波形配置由 `ControllerDao` 查询，设备绑定和产品连接历史由 `UserDao` 查询。

```text
Controller UI / Sync coordinator / Usage-log service
                    │
                    ▼
          ControllerRepositoryImpl
   （业务校验、快照编解码、事务编排）
                    │  所有写入经账号级队列
                    ▼
       UserDatabaseWriteCoordinator
   （串行化、busy/locked 重试、账号切换失效）
                    │
                    ▼
        ControllerDao / UserDao (Drift)
                    │
                    ▼
        用户专属 SQLite：omao.db
```


<br>

### 5.1 表与职责

| 表 | 主键/关联 | 存储内容与用途 |
| --- | --- | --- |
| `waveforms` | 自增 `id`；`waveform_key` 非空且唯一；官方波形以等值的 `official_key` 表达目录身份 | 波形主数据：名称、频道（`swing` / `vibration`）、时长、蓝牙信号间隔/延迟、`kind`、官方内容版本、内置标记和创建/更新时间。`kind` 区分官方目录项与用户自定义项；保留 `is_built_in` 兼容历史数据。 |
| `waveform_keyframes` | 自增 `id`；`waveform_id → waveforms.id`；`(waveform_id, time_ms)` 唯一 | 波形的时间点与强度值。读取时按 `waveform_id`、`time_ms` 排序并聚合到波形；编辑/远端应用时在同一事务中替换该波形的整组关键帧。 |
| `favorite_slots` | 自增 `id`；`waveform_id → waveforms.id`；`(channel, page, slot_index)` 唯一 | 控制器卡片的常用位布局。一个频道有 3 页、每页 4 个位置；槽位只保存波形 ID，不复制波形内容。 |
| `waveform_config_sync_states` | `channel` 为主键 | 每频道一条同步元数据：最近远端 hash/检查时间、待用户处理的远端快照、延迟对账标记、错误文本，以及本地待上传快照/hash/revision。它是同步协议的 outbox + conflict inbox，不是波形配置本身。 |
| `usage_logs` | 自增 `id` | 使用记录：开始时间、信号模式、波形标识、强度、时长和设备信息；以 `is_synced` 标记云端同步进度。清空/重置控制器配置不会删除该表。 |
| `controller_product_histories` | `product_code` 为主键；仅允许 `omao_one` / `omao_mio` | 当前账号曾成功连接的控制器产品集合。保存首次/最近成功连接时间及最近设备 ID、名称；不代表当前 BLE 连接状态，不替代 `device_bindings`，也不参与波形配置同步。 |

`official_catalog_state` 记录本地官方波形目录来自哪里、对应哪个版本，例如：
- source：当前是 bundled，未来可记录远端来源；
- catalog_revision：目录内容版本；
- catalog_hash：目录内容指纹；
- last_successful_refresh_at：最近成功写入/刷新时间；
- last_error：最近一次目录刷新错误。

它不保存波形本身；官方波形仍在 waveforms 表中。当前在官方目录实际写入成功，或已记录身份与本次已应用 Authority 的 `source/revision/hash` 不一致时，记录本次已应用的 Authority；健康初始化、仅槽位规整且身份相同时不会更新它。

设备绑定和 `controller_product_histories` 都由 `UserDao` 管理，属于用户域表而非波形配置表；产品历史的领域访问入口是 Device 模块的 `DeviceProductHistoryRepositoryImpl`，`ControllerRepositoryImpl` 不拥有其读写职责。

<br>


### 5.2 数据约束

约束分三层：SQLite 的表结构约束负责基础完整性；Repository/Codec 负责跨行、跨表和领域规则；迁移在打开旧库时负责发现、修复或重建不兼容结构。不能只依赖其中任意一层。

| 对象 | SQLite 已有的约束 | Repository / 同步层的补充约束 |
| --- | --- | --- |
| `waveforms` | `id` 为自增主键；`waveform_key` 非空且唯一；`name`、`channel`、时序字段、`kind`、`is_built_in`、创建/更新时间均为非空；时序字段默认 `8000 / 200 / 0`，`kind` 默认 `official`，布尔列只接受 `0/1`。v15 的身份 `CHECK` 强制：official 使用非空 `official.?*` key，`official_key = waveform_key`、有 `content_revision` 且 `is_built_in=1`；custom 使用非空 `custom:?*` key，官方字段均为空且 `is_built_in=0`。 | SQLite 只能检查 key 命名空间和同一行字段一致性；key 是否确实存在于当前官方目录仍由 bundled/未来远端目录校验。只允许 Repository 编辑 `custom` 项，官方项只能由目录同步写入；同频道同类波形名称按 `trim(name)` 不可重复。 |
| `waveform_keyframes` | `id` 为自增主键；`waveform_id`、`time_ms`、`value` 非空；`waveform_id` 外键指向 `waveforms(id)`；`(waveform_id, time_ms)` 唯一。 | 保存前按时间去重（同一时间点以后一个值为准）并升序排列；自定义波形强度按策略归一化为 `0` 或 `15–100`。删除或更新波形时，关键帧与主记录在同一事务内替换/删除。 |
| `favorite_slots` | `id` 为自增主键；`channel`、`page`、`slot_index`、`waveform_id` 非空；`waveform_id` 外键指向 `waveforms(id)`；`(channel, page, slot_index)` 与 `waveform_id` 均唯一。 | 一个波形全库最多占一个常用位置；编辑页将已加入任一页的本频道波形标记为“已添加”并禁用添加。频道必须是 `swing`/`vibration`，页码只能为 0–2，槽位只能为 0–3，且槽位频道必须与被引用波形频道一致。这些跨表和范围规则由 Repository、Codec 和迁移清洗保证；删除后同页槽位从 0 连续压缩，不跨频道、页码移动。 |
| `waveform_config_sync_states` | `channel` 是主键；`pending_needs_reconciliation` 为 `0/1`；`local_revision` 默认 0；其余 hash、快照、时间和错误信息可空。 | 每频道最多一个同步状态；快照必须是可解析的 canonical JSON，hash 必须与快照匹配。待上传的 revision/hash/snapshot 被作为一组处理，完成上传时仅当 revision 和 hash 仍与当前 outbox 一致才清除，防止旧请求误清新修改。 |
| `usage_logs` | `id` 为自增主键；开始时间、信号模式、`waveform_id`、强度、时长均非空；设备型号/序列号可空；`is_synced` 为 `0/1`，默认未同步。`waveform_id` 为文本快照标识，不建立到 `waveforms` 的外键。 | 仅按未同步标记上传；成功后按 ID 批量更新/删除。日志应能在波形被删除、重置后继续保留，因此不与波形表做级联删除。 |
| `controller_product_histories` | `product_code` 为主键，且 `CHECK` 只允许 `omao_one` / `omao_mio`；首次/最近连接时间均非空，最近设备 ID、名称可空。 | 产品码只能由 `OmaoProductId` 映射；首次连接时间只在首条成功连接时写入，后续 upsert 不得改写。最近设备字段用于展示/诊断，不可用于判断当前在线或反向推断产品。 |

<br>

### 5.3 当前运行时 schema 的注意事项

源码 `controller_tables.dart` 声明并在新库中实际生效的 `CHECK` 包括：`waveforms.channel`、`favorite_slots.channel` 只能为 `swing` / `vibration`；`waveforms.kind` 只能为 `official` / `custom`；`waveform_keyframes.value` 在 0–100；以及 v15 的波形身份约束。`user_tables.dart` 中的 `controller_product_histories.product_code` 同样以 `CHECK` 限定为 `omao_one` / `omao_mio`。唯一的 v14→v15 迁移会重建控制器三表并创建产品历史表，使身份 `CHECK`、槽位波形唯一性和产品码约束同样作用于升级用户库。

`CHECK` 不能引用 bundled catalog，因此它只能保证 `official.*`/`custom:*` 命名空间和行内字段一致，不能证明 `official.swing.999` 是当前目录真实存在的条目；后者仍由目录迁移/同步层拒绝。排查新用户库的唯一性或约束问题时，可通过 `PRAGMA table_info/index_list(waveforms)` 及 `sqlite_master.sql` 确认实际表结构。

<br>

### 5.4 核心数据关系与所有权

- 一个 `waveforms` 行可有多条 `waveform_keyframes`，至多被一个 `favorite_slots` 引用；删除波形时 Repository 先删除关键帧和槽位引用，再删除主记录，保证过程原子。
- 官方波形由 `BundledOfficialCatalogLoader` 解码的内置目录快照（或已验证的远程 Authority）拥有。普通编辑接口只允许创建、更新、删除自定义波形；官方项只能由目录初始化/更新流程修改，使用 `official_key` 和 `content_revision` 对账，避免用显示名称作为长期身份。
- 自定义波形按“同频道 + 去除首尾空格后的名称”去重：Repository 在写入前校验，DAO 在目录初始化后清理历史重复项并建立局部唯一索引。发生历史重复时保留更新时间最新、再以 ID 最大者为准，并把已有槽位引用改指向保留行。
- 槽位的频道、页码和索引构成位置身份。删除一个槽位后，同页后续槽位会在事务中前移；整页重排、整频道替换也采用“先删范围、后批量插入”的单事务方式，避免中间布局暴露给读取方。
- `controller_product_histories` 按产品而非设备 ID 去重：同一产品连接不同设备仍更新同一行的最近连接信息；两个产品可同时各保留一行。它没有到 `device_bindings` 的外键，以允许活动绑定切换、解绑或历史设备清理后继续保留产品入口资格。

<br>

### 5.5 读写路径

**本地读取**：`ControllerDao` 先读取波形主表，再按所有波形 ID 批量读取关键帧并在内存按 ID 聚合，避免 N+1 查询。Repository 会过滤无法映射为合法领域对象的历史行；卡片读取再按频道、页、索引读取槽位并关联波形。

**本地编辑**：新建或编辑自定义波形时，Repository 规范化关键帧、检查同频道重名，并在一个事务内插入/更新波形、删除旧关键帧、批量写入新关键帧。官方波形的写入被业务层拒绝。所有成功提交的配置变更会通过 `ControllerConfigurationReadRefresh` 触发卡片数据刷新。

**官方目录初始化**：每次用户库 epoch 内首次需要控制器数据时，Repository 按频道检查本地是否已有官方行：某频道没有官方行才用该频道 bundled 目录首建；已有官方行的另一频道不修改。两个频道均已有官方行但缺少 `official_catalog_state` 时只补状态元数据；其余情况不改官方波形。之后仅在频道尚无槽位时补默认槽位。历史官方映射、错误内置项删除和槽位重定向由 v15 升级事务一次性完成，不在页面初始化执行。

**远端配置同步**：本地配置会被编码为固定的频道快照（3 × 4 个槽位）和 canonical JSON，其 SHA-256 作为比较 hash。远端返回先完整解码和校验，确认所有官方 key 本地可识别、位置完整且不重复后，才在一个事务中创建/更新远端自定义波形、替换该频道槽位并更新同步状态。远端与本地不一致时先持久化待处理快照，不直接覆盖用户编辑；应用远端快照前会在同一事务内核对本地 hash + revision，若本地已变化则保留本地并将其写入待上传 outbox。

**使用日志**：播放服务写入 `usage_logs`；同步服务按开始时间取未同步日志，成功后按 ID 批量标记已同步或删除。该链路与波形配置/槽位配置相互独立。

**产品连接历史**：连接成功流程仅在 Profile 已确认后，将其映射得到的 `OmaoProductId`、成功时刻及可用设备元数据传给 `DeviceProductHistoryRepository`；该 Repository 经 `UserDao` 执行单条原子 upsert。控制器入口只消费领域历史列表，后续 `connectedControllerProductHistoriesProvider` 再固定产品展示顺序并决定页面数量。该读写路径既不等待控制器目录初始化，也不触发波形读取刷新、远端同步或蓝牙扫描。

<br>

### 5.6 一致性、并发与失败处理

- ControllerRepository 与 DeviceProductHistoryRepository 的所有写入口经同一 `UserDatabaseWriteCoordinator` 串行化。同一账号的目录初始化、编辑、远端应用、同步状态更新、使用日志和产品连接历史写入不会交错执行；网络请求在进入写队列前完成，不会长期占用数据库写入权。
- SQLite 返回 `BUSY` / `LOCKED` 时最多按 50 ms、150 ms、450 ms 退避重试；其他数据库错误直接上抛。重试耗尽会携带操作名、脱敏账号标识、次数和 SQLite 错误码。
- 登出、账号切换或用户库重开会使旧写队列停止接收任务，并等待已开始的短事务结束；尚未开始的旧账号写入会因租约失效失败，避免写入新账号数据库。
- 工厂重置只在事务中清空 `favorite_slots`、`waveform_keyframes`、`waveforms` 和 `waveform_config_sync_states`，随后写入内置官方目录和默认槽位；不会触及使用日志、设备绑定或其他业务表。重置后若远端数据非法或应用失败，会再次恢复官方默认配置，避免留下部分远端写入。
- 工厂重置、波形目录修复和远端常用配置应用都不得删除或重写产品连接历史；只有一次新的成功连接可更新该产品的最近连接字段。产品历史暂不上传、下载或参与云端冲突处理。

<br>

### 5.7 关键实现位置

- 表定义：`lib/core/database/tables/controller_tables.dart`
- 产品历史表定义：`lib/core/database/tables/user_tables.dart`（`ControllerProductHistories`）
- DAO：`lib/core/database/daos/controller_dao.dart`、`lib/core/database/daos/user_dao.dart`
- Repository：`lib/features/controller/data/controller_repository_impl.dart`
- 中性产品身份：`lib/core/devices/models/omao_product_id.dart`
- 产品历史领域模型与 Repository：`lib/features/device/domain/models/device_product_history.dart`、`lib/features/device/domain/repositories/device_product_history_repository.dart`、`lib/features/device/data/device_product_history_repository_impl.dart`
- Profile→产品映射：`lib/features/device/domain/services/ble_profile_product_resolver.dart`
- Device Repository Provider：`lib/features/device/application/providers/device_product_history_providers.dart`
- 成功连接写入点：`lib/features/controller/application/providers/controller_connection_flow.dart`
- 账号级写入队列：`lib/core/storage/user_database_write_coordinator.dart`
- 本地/远端快照协议：`lib/features/controller/domain/models/waveform_config_snapshot.dart`、`lib/features/controller/data/controller_waveform_config_codec.dart`
- 同步协调：`lib/features/controller/application/services/waveform_config_sync_coordinator.dart`

<br>
<br>

## 6. 数据库升级记录

本节记录的是**当前客户端代码实际执行**、且会影响控制器数据的 schema 演进。`onUpgrade` 将整个升级包在一个 SQLite 事务中；任一步失败都会回滚表结构、数据和 `user_version`，修复源数据库后下次打开可重试。用户可以从任意旧版本直接升级到当前 v15，并不要求逐个安装中间版本。

| 版本边界 | 数据库变化 | 配套代码逻辑与边界处理 | 覆盖测试 |
| --- | --- | --- | --- |
| v1（初始） | 建立早期 `waveforms` 和 `waveform_keyframes`：波形只有名称，关键帧以 `waveform_id` 引用。 | 尚无频道、时序、常用槽位或稳定身份；这是早期单一波形模型。 | `v1-to-v14.initializes-controller-cards` 验证可直接升级到 v15 并得到可用目录/槽位。 |
| v1 → v2 | 新增 `favorite_slots` 与 `usage_logs`。前者保存频道、页码、槽位及 `waveform_id`；后者记录播放/使用历史。 | 为旧用户建立常用位置能力；当源版本低于 v2 时创建两表。`favorite_slots` 在最终 v15 仍使用波形 `id` 外键，而不是 key。 | v1 路径及 v2 路径均在历史迁移 fixture 中覆盖。 |
| v3 → v5 | 无控制器表变更。 | 这些版本仅涉及消息、台本等其他模块；控制器数据原样继续到后续版本。 | v3、v4、v5 的直升 v15 用例覆盖兼容性。 |
| v5 → v6 | **破坏性重建控制器模型**：删除并重建 `waveforms`、`waveform_keyframes`、`favorite_slots`；波形主表增加 `channel`、时长、信号间隔/延迟、`is_built_in`、创建/更新时间。 | 旧的无频道波形无法可靠投射到摇摆/震动频道，故不保留旧控制器记录；迁移时暂时关闭外键，按“子表 → 主表”删除后创建新表，再恢复外键。 | v1–v5 用例明确只验证迁移后目录和槽位可用；v6、v7 用例进一步验证可映射官方项和槽位的保留。 |
| v6 → v7 | 无控制器表变更。 | 控制器单频道模型及其数据继续保留。 | `v6-to-v14`、`v7-to-v14` 的直升 v15 用例。 |
| v7 → v8 | `usage_logs.waveform_id` 从整数语义转换为文本存储。 | 先将旧表重命名，创建新表，再用 `CAST(waveform_id AS TEXT)` 回填并删除旧表；它只影响历史播放记录，不改变 `waveforms`、关键帧或常用槽位。 | 历史 v1–v7 迁移 fixture 覆盖该链路。 |
| v8 → v9 | 为 `waveforms` 补 `kind`、`official_key`、`content_revision`，并建立 `official_key` 唯一索引。 | `kind` 默认为 `official`，其余两列可空；建立唯一索引前会按 `official_key`、更新时间、ID 收敛重复项，并把槽位改指向保留项、删除被合并项的关键帧。列/索引形态异常时升级失败并整体回滚，不能在半兼容结构上继续写入。 | 覆盖部分 v9 schema、重复 official key 收敛、异常索引回滚后重试。 |
| v10 | 没有独立的 schema 迁移分支。 | 历史版本曾将废弃预设清理放在运行期；当前已移除该启动期清理，已知错误官方项仅由 v15 的事务化迁移一次性收敛。 | v8 历史脏数据在直升 v15 用例中验证一次性清理。 |
| v11 | 新增 `waveform_config_sync_states`，按频道保存远端配置的 hash、待确认快照、拉取时间及同步错误。 | 该表用于“发现远端配置 → 弹窗确认 → 应用或上传本地”的状态，不直接改写波形目录。 | v1–v10 直升 v15 时创建此表；同步行为由控制器同步测试覆盖。 |
| v11 → v12 | `waveform_config_sync_states` 增加本地 revision、待上传本地快照/hash/revision。 | 支持用户选择“保留当前配置”后可靠上传本地快照；只在源版本为 11 时加列，避免重复添加。 | v12 历史 fixture 与同步相关测试覆盖。 |
| v13、v14 | 当前 `onUpgrade` 没有单独执行的 v13/v14 控制器表迁移分支。 | 这些版本可能留下不完整的 `kind`/约束/索引/触发器等历史形态；当前实现不再尝试先重建中间 v14 表，避免当前 v15 身份约束过早作用于无 key 旧行，而是直接交给 v15 收敛。迁移开始时会移除控制器三表上的非预期触发器，避免其阻断重建。 | 覆盖缺列、错误外键/唯一索引、错误 CHECK、残留触发器、脏频道/关键帧/槽位及回滚重试。 |
| v14 → v15（也适用于所有 `< v15` 源库） | 重建 `waveforms`、`waveform_keyframes`、`favorite_slots`；新增 `waveform_key`、`official_catalog_state` 与 `controller_product_histories`，并施加官方/custom 身份 CHECK、频道 CHECK、关键帧强度 CHECK、每个波形最多一个常用槽位的唯一约束，以及产品码 CHECK。 | 迁移读取旧三表快照后，使用 bundled catalog 仅作**一次性历史官方身份映射**：能按有效 key 或唯一“频道 + 名称”映射的官方项保留原 ID 并写入 bundled 内容；无法映射的官方项删除。custom 保留原 ID、生成 `custom:<UUID>`；名称去除空白后为空的历史波形及其关键帧、槽位引用，无效频道、越界强度、孤儿/跨频道/越界/重复槽位一并丢弃。随后补齐完整 bundled 官方目录，最后压缩槽位。产品历史表以空表创建，绝不从 `device_bindings` 或设备名称推断/回填产品。全过程单事务，任一插入/约束失败都会恢复原库和版本号。 | `app_database_migration_test.dart` 的迁移用例覆盖：v1–v14 直升、官方映射/删除、custom 规范化、空名称波形及子引用清理、重复 key、槽位去重与压缩、约束重建、触发器清理、故障回滚与修复后重试；`v15_controller_product_history_migration_test.dart` 覆盖产品历史表空表创建、主键/字段、外键检查与版本号。 |

补充：v15 后页面初始化不再根据名称扫描或整表重建已有官方目录；健康本地库只读取目录和常用槽位。`waveform_key` 是目录与同步的稳定身份，`favorite_slots` 仍以 `waveform_id` 保存本地外键，以保证本地查询和槽位重排简单可靠。

<br>
<br>

## 7. UI 控件

### 7.1 控制器入口 `ControllerEntryScreen`

> `ControllerConnectDevicePage` 已完成提取，并已作为 `ControllerScreen` 的固定新增设备末页。容器按“产品页 + 新增设备页”创建分页，并在产品集合变更时按产品页/新增设备页身份恢复焦点。

`ControllerEntryScreen` 是控制器 UI 入口，负责根据连接历史路由到指定场景并创建页面：
- 监听当前账号的 `connectedControllerProductsProvider`。
- 没有任何已连接产品历史时，展示 `FirstConnectionScreen`。
- 有产品历史时，创建单例 `ControllerScreen`，并传入可展示的产品集合及固定的新增设备页构造器。
- 负责把产品映射为对应内容：
    - ONE → ControllerProductPage 的 ONE 内容
    - MIO → ControllerProductPage 的 MIO 内容
- 同一 `storageEpoch` 内产品历史刷新时保留已展示的 `ControllerScreen`，使身份化分页恢复可以接收新集合；首次读取、账号/存储 epoch 切换或读取 error 保持加载态，避免读取失败或旧账号数据被误判成“从未连接”。
- **连接成功后的产品聚焦门控：** `ControllerEntryScreen` 同时观察产品集合和 `ControllerConnectionFlowController` 发布的一次性 `ControllerProductPageFocusIntent(product, successToken)`。若目标产品已在 `products` 中（历史已有产品重新连接），立即将意图传给 `ControllerScreen`；若目标页尚不存在（首次连接），只在产品历史写入完成、刷新结果包含该产品后再传递。它不操作 `PageController`、不从连接状态推导产品页资格；会话终止时连接流会清除未消费意图，旧会话不得影响新页面。

`successToken` 是 Controller presentation 的一次性事件序号，不属于 Device 的 UI 契约。Device 只确认本次连接的 exact session 和已识别 `product`；`ControllerConnectionFlowController` 在收到 `DeviceConnectionCompleted` 后以该 confirmed product 生成聚焦意图。产品历史仍只决定页面集合，Runtime 连接状态仍只决定产品页内的在线/输出状态。

**外部进入初始焦点**

外部进入控制器模块时，首屏焦点不是固定的 ONE 或产品列表索引 `0`，而是由以下三个组件共同确定：

- `ControllerProductPresentationOrderProvider`：提供当前可展示产品的**有序**列表。产品排序只在该 Provider 的来源中定义；焦点策略不得按产品枚举、产品名或 `if (ONE)` / `if (MIO)` 重新排序。
- `controllerProductEntryFactsProvider(product)`：为一个产品汇总入口决策所需的运行时事实：`hasActiveStrengthOutput` 与 `isConnected`。前者表示当前产品存在 Controller 自己持有的有效强度输出（有效 target、已授权 Controller preset 输出、至少一个电机有效强度大于 `0`）；不能把断连后的残留滑块值、其他 owner（剧情/共鸣）的输出或历史记录误认为“强度开启”。后者只认 Device runtime 的 `ready` 连接，不认产品历史。
- `ControllerEntryFocusPolicy`：纯 Dart 策略，不读取 Provider、BLE、Repository 或 `PageController`。输入有序产品列表和各产品 facts，输出 `ControllerEntryFocus.product(product)` 或 `ControllerEntryFocus.connectDevice()`。

策略按输入产品列表的现有顺序逐项查找，优先级固定为：

1. 第一个 `hasActiveStrengthOutput == true` 的产品页；
2. 若未命中，第一个 `isConnected == true` 的产品页；
3. 若仍未命中，固定新增设备页；没有任何产品历史时，`ControllerEntryScreen` 等价地展示 `FirstConnectionScreen`。

“第一个”只指当前 `ControllerProductPresentationOrderProvider` 的顺序。未来交换 ONE/MIO 展示顺序或注册新产品时，不修改 Policy 即可得到正确焦点。

`ControllerEntryScreen` 只在一次**外部进入**创建 `ControllerScreen` 时读取上述结果，并以 `initialFocus` 传入；运行时强度、连接状态变化和普通 rebuild 不得抢占用户手动翻到的页面。`ControllerScreen` 仍是唯一操作 `PageController` 的组件，只把 `initialFocus` 解析为本次 `PageController.initialPage`。已有的 `ControllerProductPageFocusIntent(successToken)` 属于刚完成连接的一次性精确导航事件，优先于外部进入默认焦点，且保持既有的一次性消费规则。


**页面层级**

```
ControllerEntryScreen
│
├─ connectedControllerProductsProvider
│   └─ ControllerProductPresentationOrderProvider
│       └─ orderedProducts（唯一产品展示顺序）
│
├─ 无产品连接历史
│   └─ FirstConnectionScreen
│
└─ 有产品连接历史
    ├─ 对 orderedProducts 的每一项读取
    │   controllerProductEntryFactsProvider(product)
    │
    ├─ ControllerEntryFocusPolicy.resolve(
    │     orderedProducts, productFacts)
    │   ├─ 第一个有效强度输出产品 ──► initialFocus.product
    │   ├─ 否则第一个 ready 连接产品 ──► initialFocus.product
    │   └─ 否则 ───────────────────► initialFocus.connectDevice
    │
    ├─ 未消费的 successToken（若有）
    │   └─ 覆盖 initialFocus，精确定位刚成功连接的产品
    │
    └─ ControllerScreen(initialFocus: ...)
        ├─ 固定背景 ControllerPageBackground
        ├─ 固定顶部 OmaoAppBar
        └─ PageView（页数 = 已连接产品数 + 1）
            │
            ├─ ControllerProductPage(product: OMAO-ONE)
            │   └─ SingleChildScrollView
            │       ├─ ONE 状态卡
            │       ├─ 悬浮控制入口（仅 Android）
            │       ├─ ControllerMotorWaveformCard(one-swing)
            │       └─ ControllerMotorWaveformCard(one-vibration)
            │
            ├─ ControllerProductPage(product: OMAO-MIO)
            │   └─ SingleChildScrollView
            │       ├─ MIO 状态卡
            │       ├─ 悬浮控制入口（仅 Android）
            │       └─ ControllerMotorWaveformCard(mio-vibration)
            │           └─ 使用 MIO scope 的已提交 vibration 目录；
            │               预设选择/配置本地可用，强度下发独立受 Device target 门禁
            │
            ├─ ControllerConnectDevicePage（固定最后一页）
            │   └─ 复用连接说明、扫描、设备选择与购买入口内容；
            │       不创建背景、AppBar 或独立 Scaffold
            ├─ ...
            └─ 页码指示器
```

<br>
<br>

### 7.2 连接页 `ControllerConnectDevicePage`

`ControllerConnectDevicePage` 是可复用的连接流程内容组件，供 `FirstConnectionScreen` 作为首次连接内容、供 `ControllerScreen` 作为有产品历史后的固定最后一页。它复用连接前说明、扫描动画、单设备自动连接、多设备选择、系统设置入口、购买入口和连接流错误 Toast；当前文案可与首次连接页暂时相同，后续产品设计可单独调整。

- 它**只**构造 AppBar 下方的内容，不能创建 `Scaffold`、`ControllerPageBackground`、`OmaoAppBar` 或返回按钮；这些固定视觉层统一属于 `ControllerPageShell`。
- `emptyDeviceMessage` 为必填 `String`，只控制初始态“暂无已配对设备”位置的文案。`controller.content.connect-device` 仍是连接内容固定的语义标识，不属于该参数。
- `FirstConnectionScreen` 与 `ControllerScreen` 的 `connectDevicePageBuilder` 分别构造 `ControllerConnectDevicePage` 并传入自己的 `emptyDeviceMessage`。说明列表、扫描/连接状态、候选设备、按钮动作、Toast 及整体布局均继续由 `ControllerConnectDevicePage` 自己构造和维护。
- 点击开始连接调用 `ControllerConnectionFlowController.startScan()`。扫描、待选择设备或已发现设备时，页面从初始内容动画切换为搜索内容；单一设备在发现窗口结束后自动连接，多设备显示 `ControllerDeviceConnectItem` 列表供用户选择。
- 页面监听连接流的 `isSearching` 驱动搜索动画，并监听新的 `errorMessage` 显示 Toast 后清除该错误。扫描或连接失败不创建绑定，页面回到/停留在首次连接流程；用户可再次发起搜索。
- 成功连接由连接流写入 `DeviceBinding` 和已识别产品历史，并发布 `controllerProductHistoryReadRefreshProvider`；首次连接时入口重建后自动显示 `ControllerScreen`，后续新增设备时由容器根据新产品集合完成页面定位。ONE 内容从该时刻开始控制器目录初始化，MIO 保持独立不可用卡片。


```
首次连接
FirstConnectionScreen（页面壳）
        └─ ControllerConnectDevicePage（共享内容）

非首次连接
ControllerScreen（页面壳 + PageView）
        ├─ ControllerProductPage × N
        └─ ControllerConnectDevicePage（共享内容，固定末页）
```


**构造参数**

`ControllerConnectDevicePage` 的构造函数只接受组件 `key` 和初始态空设备文案；调用方不应注入任意内容 Widget：

```dart
const ControllerConnectDevicePage({
  super.key,
  required this.emptyDeviceMessage,
})
```

<br>
<br>

#### 7.2.1 首次连接页 `FirstConnectionScreen`

`FirstConnectionScreen` 是当前账号没有任何产品连接历史时的完整首次连接 UI。`ControllerEntryScreen` 订阅 `connectedControllerProductsProvider`：集合为空时构造本组件；集合非空时构造 `ControllerScreen`。入口 Provider 处于 loading 或 error 时仅显示加载占位，不能把读取失败错误地展示成首次连接页。

```text
ControllerEntryScreen
        │
        ├─ products.isNotEmpty ──► ControllerScreen
        │
        └─ products.isEmpty ─────► FirstConnectionScreen
                                             │
                    ┌────────────────────────┼─────────────────────────┐
                    ▼                        ▼                         ▼
              首次连接说明              开始连接设备                  前往购买
                    │                        │                         │
              打开应用设置                startScan()                外部浏览器
                                             │
                                             ▼
                             搜索动画 / 单设备自动连接 / 多设备选择
                                             │
                              ┌──────────────┴──────────────┐
                              ▼                             ▼
                           失败 Toast               成功写入 DeviceBinding
                                                            │
                                                            ▼
                         controllerProductHistoryReadRefreshProvider 发布后
                         由入口切换到 ControllerScreen
```

- 它将停止扫描后的返回意图和 `ControllerConnectDevicePage` 内容传给 `ControllerPageShell`；背景、AppBar 和内容坐标系与 `ControllerScreen` 完全复用。
- 初始视图内容由 `ControllerConnectDevicePage` 提供，包含“暂无已配对设备，快快添加吧～”、设备连接前检查说明、开始连接按钮、系统设置入口和购买入口；它不读取 `waveformsProvider`、`favoriteSlotsProvider`、初始化结果或远端配置。
- 返回时，若仍在扫描或等待设备选择，先调用 `stopScan()`，再离开当前路由。打开蓝牙设置实际调用系统应用设置入口；购买链接在外部应用打开，二者失败仅显示 Toast。

<br>

#### 7.2.2 新增设备内容页 `ControllerConnectDevicePage`

- 连接页在 `ControllerScreen` 下层， 内容语义标识 `controller.content.connect-device` 标识 pageView 末页，连接标识 `ValueKey('controller.page.connect-device')`
- 它永远排在全部产品页之后，不属于 `ControllerProduct`，也没有产品存储码、BLE Profile 或产品历史记录。
- 点击连接、扫描、选择候选和连接成功仍使用同一份 `ControllerConnectionFlowController`。连接流只在确认 Profile 且成功建链后写产品历史；页面组件不得自行推断产品型号或直接写库。
- 连接一种此前未出现的产品成功后，入口 Provider 重新发布产品集合；`ControllerScreen` 根据页面身份而非旧索引，将当前新增设备页定位到新出现的产品页。若连接的是已有产品型号，继续停留在新增设备页。

<br>
<br>

### 7.3 控制器页面 `ControllerScreen`

控制器页是用户选择常用波形、调整强度、连接设备和进入波形编辑的主入口。页面不直接访问数据库；它订阅控制器初始化状态以及波形、常用槽位读取结果，并随 Provider 状态自动刷新。

`ControllerScreen` 是有连接历史后的产品分页容器：它将产品 `PageView` 与可选页码指示器交给 `ControllerPageShell`，并根据 `ControllerEntryScreen` 传入的产品集合创建对应 `ControllerProductPage`，再固定追加一页 `ControllerConnectDevicePage`。`ControllerProductPage` 持有该产品页面的加载、设备连接意图、配置恢复和纵向滚动内容；悬浮控制会话及其权限、应用生命周期决策由 2.15 的协调器管理。

```text
ControllerScreen
  └─ ControllerPageShell
      └─ Expanded 内容槽 / Stack
          ├─ PageView（页数等于产品数 + 1；不含背景/AppBar）
          │   ├─ ControllerProductPage1
          │   ├─ ControllerProductPage2
          │   ├─ ...
          │   └─ ControllerConnectDevicePage（固定最后一页）
          └─ 页码指示器（bodyOverlay）

```

- `ControllerScreen` 是唯一的产品数量容器：按 `ControllerProductPresentationOrderProvider` 提供的产品顺序构建“产品数 + 1”的横向 `PageView`，最后一页固定为新增设备页。因此只要存在一个历史产品就至少有两页并显示页码指示器；新增设备页不计入产品排序或去重。
- 它接收产品集合、产品页构造器、可选返回意图以及由 `ControllerEntryScreen` 门控后的 `ControllerProductPageFocusIntent`；不读取产品历史、设备状态、波形候选、强度、BLE、Repository 或播放器状态。
- **连接成功定位：** `ControllerScreen` 是唯一持有 `PageController` 的组件。收到目标产品已存在于当前 products 的、尚未消费的 `successToken` 时，它定位到该产品页并记录 token 已消费；`ControllerEntryScreen` 在首帧交付后向连接流确认消费并清除该 token。相同 token 的普通 rebuild、手动横向翻页、历史刷新或页面实例重建均不得再次抢回页面。此规则同时适用于首次连接后创建容器，以及已有产品历史时从“新增设备”页或另一产品页重新连接。连接页、产品页、连接流和 Device 均不得直接导航或调用 `PageController`。
- 初始页由 `ControllerEntryScreen` 传入的入口焦点决定；连接成功聚焦按一次性 `successToken` 处理。新增产品通过产品配置和内容映射接入同一个分页容器。
- 产品内容只根据 `ControllerProduct` 选择状态卡与电机卡片模型和数量，并持有自己的 `SingleChildScrollView`。各产品保有独立纵向滚动位置。
- `ControllerScreen` 只负责产品分页和页码状态；固定视觉层由 `ControllerPageShell` 提供，`PageView` 位于其 AppBar 下方的 `Expanded` 内容槽。
- `ControllerDeviceStatusCard` 接收展示数据并回传连接意图，产品页按产品配置提供名称、能力和状态。产品历史只表示页面可展示资格，在线事实由当前产品的 Device runtime 投影决定。
- `ControllerConnectionFlowController` 统一编排用户发起的扫描 / 连接操作；Device runtime 目录可同时包含 ONE、MIO。每次 `DeviceConnectionCompleted` 根据精确会话的确认产品发布递增的 `ControllerProductPageFocusIntent`，但不持有或操作 `PageController`。产品页读取本产品连接视图，电量等状态按该产品精确设备查询；不能将某个全局 `connectedProduct` 字段当作全部已连接产品集合。
- 从产品状态卡发起扫描时传入本产品意图。另一产品已连接不阻止当前产品连接，也不抢占或隐式断开另一产品；同产品数量上限由 Device 准入规则校验。确认 Profile 与发起产品不一致时，清理本次候选连接并反馈不匹配，不写入成功绑定或历史。新增设备末页不带产品意图，按实际确认产品处理。
- `ControllerStrengthSlider`、波形槽位单元和编辑按钮等视觉组件由通用卡片组合；它们只接收展示输入与回调，不读取产品身份、Repository 或 BLE。
- `ControllerPageShell` 的背景和 AppBar 不参与横向滚动；`PageView` 固定在其 AppBar 下方的 `Expanded` 区域。状态卡随各产品内容横向切换。
- 容器不维护产品内容的滚动位置、设备状态、波形选中或强度等业务状态。每个 `ControllerProductPage` 自己创建 `SingleChildScrollView`，并构造本产品专属的 `ControllerDeviceStatusCard` 与电机卡片。

<br>

**对外接口与默认行为**

调用方可通过构造参数提供产品集合、产品页构造器和可选的导航展示配置。页面控制器、当前页码和产品去重排序均为内部状态，调用方不得直接控制或持有它们。

| 构造参数 | 是否必填 | 行为与约束 |
| --- | --- | --- |
| `products` | 是 | 当前账号可展示的 `ControllerProduct` 集合，至少含一个元素，按统一产品展示顺序传入。产品页之后始终追加新增设备页。更新后按页面身份保留仍存在的当前页；连接成功跳页只消费对应的 `successToken`，普通历史刷新或 rebuild 不抢占手动分页。当前页失效时按可用页面回退。产品历史由 `ControllerEntryScreen` 持续监听并传入，容器不读取历史 Provider。 |
| `productPageBuilder` | 是 | `Widget Function(BuildContext, ControllerProduct)`，将 ONE / MIO 映射到 `ControllerProductPage(product: ...)`，不决定产品排序、背景、AppBar 或页数。 |
| `connectDevicePageBuilder` | 是 | `Widget Function(BuildContext)`，由 `ControllerEntryScreen` 注入 `ControllerConnectDevicePage` 作为固定最后一页内容，不返回完整 `FirstConnectionScreen`，不决定排序、背景、AppBar 或页数。 |
| `initialFocus` | 是 | `ControllerEntryScreen` 根据统一产品顺序及入口事实得出的初始焦点，映射为初次 `PageController.initialPage`；普通重建不重复应用。 |
| `onBack` | 否 | 顶部返回按钮的导航意图。传入时调用该回调；未传入时执行 `Navigator.of(context).maybePop()`。它不处理断连、扫描或悬浮窗口开关。 |
| `title` | 否 | `OmaoAppBar` 标题，默认“控制”；不能作为产品标题或分页标题使用。 |
| `backSemanticsIdentifier` | 否 | 返回按钮的稳定无障碍 / 测试标识，默认 `controller.screen.back`。 |

- `products` 至少包含一个 `ControllerProduct`，产品顺序由统一展示顺序 Provider 决定。产品排列与初始焦点分别处理：焦点由 `initialFocus` 决定，不用排序代替入口选择策略。
- `products.length >= 1` 时创建 `PageView`，页数等于产品数加一，初始索引由 `initialFocus` 解析；最后一个索引是新增设备内容。`PageController` 为容器内部资源，外部只提交焦点或一次性导航意图。
- 每个 `PageView` 子项是一份产品内容或固定新增设备内容。`PageView` 是外壳 `Expanded` 内容槽中的唯一产品级横向滚动区，不包含背景或 AppBar；产品内容自己持有状态卡和独立 `PageStorageKey` 的纵向滚动容器，新增设备内容自己持有扫描/选择展示状态。`ControllerScreen` 不读取波形候选、强度、BLE 状态或编辑路由，也不解释卡片动作。
- 每个产品页会被包装为稳定的 `ValueKey('controller.product.<storageCode>')`，供页面状态和测试定位；该 Key 不表示 BLE 在线状态或设备绑定。
- 产品集合更新时按页面身份保留仍存在的当前页；仅出现新产品不自动抢占分页，连接成功跳页必须消费对应的 `successToken`。当前页失效时回退到可用页面。页面重建或产品历史刷新不重置悬浮控制状态。
- 未来新增产品时，只需新增 `ControllerProduct` 配置及“产品 → `ControllerProductPage`”的构造映射；新增设备页仍复用同一个 `ControllerConnectDevicePage`，不新增按产品数量区分的容器。

<br>

**布局**

```text
顶部：设备状态卡
  - 展示设备名称、电量、连接状态
  - 点击进入连接 / 断开流程

状态卡下方（仅 Android）：悬浮控制入口
  - ONE / MIO 共用入口组件，按所在产品显示连接可用性
  - 未连接提示“当前产品未连接”，已连接入口同步全局开关
  - 向 coordinator 转发用户意图，权限说明由 UI 展示宿主呈现

内容：本产品的电机波形卡（ONE 摇摆 + 震动；MIO 单路震动）
  - 按频道展示最多三页、每页四个常用波形
  - 选择波形后向设备发送对应信号
  - 调整各频道强度
  - 点击设置进入对应频道的波形编辑页

多设备页面：左右滑动切换设备
```

<br>

**初始化与恢复状态**

- 初始化中或账号/用户库切换后：不展示旧账号的波形和槽位，显示加载态，等待新用户库的初始化结果。
- 初始化成功：读取并展示当前用户库的两频道常用槽位与波形；远程常用配置发现差异时另行弹出选择，不阻塞本地控制器卡片。
- 官方目录不可用或无效：展示加载失败与“重试”，不展示重置。
- 控制器配置修复写入失败：先展示“重试”；重复失败后才允许进入带二次确认的“重置控制器配置”。
- 初始化事务已提交、但页面刷新读取失败：保留已显示的内容（若有），自动或由用户触发重新读取；不重新初始化、不发起远程同步，也不展示重置。
- 用户库不可打开、迁移/结构失败或不可写：由应用级用户库恢复界面处理，控制器页不提供局部重置。
- 旧账号或旧 storage epoch 的异步结果：静默丢弃，不展示错误、Toast 或重置入口。

<br>

**交互约束**

- 连接、播放、权限、远程同步错误与控制器配置初始化错误分开呈现，不能以“重置控制器配置”掩盖前述非配置问题。
- 正在编辑波形、选择设备、请求权限或处理远程配置确认时，不叠加远程配置选择弹窗。
- 初始化失败时设备连接状态仍可保留；控制器配置加载失败不应主动断开已连接设备。

<br>
<br>

#### 7.3.1 设备蓝牙状态卡 `ControllerDeviceStatusCard`

`ControllerDeviceStatusCard` 是产品内容纵向滚动区域顶部的设备蓝牙状态展示组件。它接收父页面从 `ControllerConnectionFlowState` 取得的设备名称、电量和 `DeviceConnectionStatus`，显示当前连接状态与单个主操作按钮；它不是扫描页、设备选择器或 BLE 服务，不直接读取 Provider、发起蓝牙调用或写入设备绑定。

```text
Device RuntimeCatalog + 当前连接操作状态
  └─ 本产品连接视图 + 本设备状态查询
             │
             ▼
ControllerProductPage
             │  传入展示数据与 onConnectionTap
             ▼
ControllerDeviceStatusCard
  ├─ disconnected ─► “设备未连接” + “连接”
  ├─ connecting ───► “设备连接中” + 旋转加载图标 + “连接中”（按钮禁用）
  └─ connected ────► “设备已连接” + “断开连接”
             │
             ▼
onConnectionTap 回到 ControllerProductPage
  ├─ 本产品 disconnected ─► startScan(targetProduct: productId)
  ├─ 本产品 connecting ───► 忽略重复点击
  └─ 本产品 connected ─────► 按 logicalDeviceId 请求断开本产品
```

- 卡片仅负责设备名称、电量、状态胶囊、状态图标和按钮的视觉与无障碍呈现；`controller.connection.status` 与 `controller.connection.toggle` 是对应的语义标识。设备名称可来自当前连接设备、设备信息回调或历史绑定回填；卡片本身不判断来源。
- `connecting` 时卡片内部启动旋转动画，同时禁用按钮，防止同一连接请求被重复提交。状态切换离开 `connecting` 时停止并重置动画。
- 点击意图由 `ControllerProductPage._handleConnectionTap` 解释：未连接以当前产品为意图启动扫描，已连接请求断开；扫描、权限、设备选择、连接超时和错误 Toast 都属于 `ControllerConnectionFlowController` 与页面层，不能放进卡片。产品页不得直接使用未投影的全局设备状态。
- 卡片不控制波形、强度、播放或 `WaveformPlaybackRegistry`。断连由 Device 发布精确会话失效，Controller 产品状态及预设输出组件处理强度清零、播放器停止和授权清理；浮窗区块及开关由悬浮协调器更新。

<br>
<br>

#### 7.3.2 电机波形卡 ControllerMotorWaveformCard

`ControllerMotorWaveformCard` 提供单电机卡片视觉与无障碍骨架。ONE 以 `one-swing`、`one-vibration` 创建两张卡，MIO 以 `mio-vibration` 创建单张卡；`ready` 状态按本产品数据显示波形槽位、强度控件和设置入口。各产品状态、配置 scope 和控制回调独立绑定。

**组件职责。** `ControllerMotorWaveformCard` 是单个电机的纯 UI 组件。它接收已准备好的展示模型，渲染标题、说明、波形槽位、卡片内页码、选中态、强度和设置入口，并将用户意图经回调返回父级。它不读取任何 Provider，不持有产品、频道、BLE、Repository、播放器或编辑路由依赖，也不自行决定 MIO 是否可控制。

```text
父产品内容页
  ├─ 组合本产品候选、连接与共享控制状态
  ├─ 构造 MotorWaveformCardViewModel
  ├─ 传入 UI 回调
  ▼
ControllerMotorWaveformCard
  ├─ 标题 / 说明 / 产品图标或标签
  ├─ 可选的波形槽位 PageView 与页码
  ├─ 可选的强度显示与滑杆
  ├─ 可选的设置入口
  ├─ 仅回调用户意图
  ▼
父产品内容页 / 对应 Application 层
  └─ 按产品处理选择、强度、编辑和提示
```

<br>

**公开输入。** 实际构造函数可按 Flutter 类型拆分，但必须覆盖下列语义，且只接受展示数据和回调：

| 输入 | 含义与约束 |
| --- | --- |
| `cardId` | 必填稳定身份：`one-swing`、`one-vibration`、`mio-vibration`。仅用于 Key、语义和测试定位，不能由文案或 `WaveformChannel` 推导。 |
| `title`、`description`、`semanticLabel` | 必填的产品专属展示与无障碍文案；MIO 不能沿用 ONE 震动的文案或语义。 |
| `visualState` | 必填状态：`loading`、`ready`、`disabled`、`unavailable`。状态决定骨架、内容可见性和控件可用性，但不触发数据加载。 |
| `waveformPages`、`selectedPosition` | `ready` 时可传入固定三页 × 四格模型与选中位置；`disabled` / `unavailable` 时允许为空。卡片不补位、不解析波形 ID。 |
| `strength`、`strengthEnabled` | 可选的展示强度与控件可用性。缺失时不显示可操作强度控件；不得以 0 冒充“尚无 MIO 强度模型”。 |
| `showSettings`、`settingsEnabled` | 是否展示及是否允许进入设置。MIO 协议/配置规则未接入时应隐藏或禁用，而不是跳转 ONE 编辑页。 |
| `onWaveformSelected`、`onStrengthChanged`、`onSettingsTap` | 可选 UI 回调。只有当前状态与能力允许时才触发；回调不携带/不解析 BLE 指令。 |

<br>

**状态和交互**

- `loading`：显示卡片占位，不显示可点击波形、强度或设置操作；不因页面重建丢失父级正在等待的状态。
- `ready`：显示传入的波形分页、选中态及各操作的可用性。强度操作提交用户请求，是否取得输出授权由 Device 决定，不能以尚未获 grant 禁止用户申请。卡片内横向翻页只改变自己的视觉页；业务操作均回调父级。
- `disabled`：展示产品已知但当前不可操作的原因和禁用语义；可以显示静态摘要，不能触发任何业务动作。
- `unavailable`：展示能力上下文或控制数据不可用的具体原因。MIO 按自身候选、连接及控制状态展示 `ready`、`disabled` 或 `unavailable`，不能因产品类型固定为占位状态。
- 仅卡片内部的 `PageController`、当前视觉页和动画可以是 Stateful；这些状态不得写库、不得进入 `ControllerUiState`，也不得跨产品共享。

<br>

**无障碍与测试标识。** 根节点语义为 `controller.motor-card.<cardId>`；波形项为 `controller.waveform.<cardId>.item.<page>.<index>`，强度为 `controller.motor-card.<cardId>.strength`，设置入口为 `controller.motor-card.<cardId>.settings`。`disabled` / `unavailable` 必须暴露相应不可用语义和说明，不能仅通过降低透明度表达。Widget 测试应按这些稳定标识验证 ONE 两卡、MIO 单卡、禁用态和回调转发。

<br>

**明确不负责。** 此组件不得：读取 `connectedControllerProductsProvider` 或任一波形 Provider；将 `cardId` 反向转换为 `WaveformChannel`；调用 `ControllerStateNotifier`、`WaveformPlayerService`、BLE、Repository 或导航；决定产品页面数量；在 MIO 未接入时复用 ONE 的编辑入口或控制回调。

```text
产品内容（产品专属）
  ├─ OMAO-ONE
  │   ├─ ControllerMotorWaveformCard(one-swing)
  │   └─ ControllerMotorWaveformCard(one-vibration)
  │
  └─ OMAO-MIO
      └─ ControllerMotorWaveformCard(mio-vibration)
```

卡片的输入应收敛为纯展示/回调模型（名称可随实现调整），而不是直接传入 `WaveformChannel`：

```text
MotorWaveformCardViewModel
  cardId             稳定页面身份：one-swing / one-vibration / mio-vibration
  title/description  产品专属文案
  semanticLabel      产品专属无障碍语义
  visualState        loading / ready / disabled / unavailable
  waveformPages      可选的三页 × 四格展示数据
  selectedPosition   可选的当前选中位置
  strength           可选的展示强度
  actions            onWaveformSelected / onStrengthChanged / onSettingsTap
```

- 卡片可继续在内部持有仅用于视觉翻页的 `PageController`，但不得把该页码、选中态或强度写回业务层；所有动作仍经回调由产品内容页解释。
- `cardId` 必须由产品页显式传入，不能由标题或 `WaveformChannel` 推导。语义 Key 随 `cardId` 生成，例如 `controller.waveform.mio-vibration.item.<page>.<index>`，避免 MIO 与 ONE 震动发生无障碍和测试定位冲突。
- ONE 产品内容将本产品候选、选择 / 强度状态和编辑路由适配为两份卡片模型，选择及强度操作进入共享预设控制接口，输出按 Device 授权结果执行。
- MIO 产品内容仅提供 MIO 自己的卡片模型，并从 MIO scope 读取已提交的 vibration 候选和常用槽位。它与 ONE 一样按三页、每页四格的 `FavoriteSlot.page/index` 规则展示最多 12 个预设；选中和点击必须回映射到同一 slot，不能将后页位置按首行索引处理。目录成功后预设可见、可本地选择且可进入 MIO scope 配置；只有强度下发需要对应 MIO runtime target 已连接且可输出。不得临时把 MIO 映射为 ONE 的 `WaveformChannel.vibration`，也不得调用 ONE 的编辑、强度、播放器或 BLE 输出链路。
- 语义标识以显式 `cardId` 为准，标题和动作由父级传入；卡片不假定每个产品必有两个通道。ONE / MIO 使用同一卡片布局和不同的展示数据。

<br>
<br>

#### 7.3.3 产品内容容器 `ControllerProductPage` 及 `SingleChildScrollView`

`ControllerProductPage(product: ...)` 是 `PageView` 的单个产品容器，负责本产品的数据订阅、内容展示和用户意图转发。它直接持有产品自己的 `SingleChildScrollView`，并在其中依次渲染：

- 当前产品的 `ControllerDeviceStatusCard`。
- `ControllerBackgroundControlCard` 悬浮控制入口（仅 Android），固定在设备状态卡下方；未连接时保留入口并提示“当前产品未连接”。
- 本产品电机波形卡：ONE 为摇摆、震动两张，MIO 为单路震动一张；候选加载或失败时在该区域展示占位或恢复内容。
- 产品专属的可选附加内容。

各产品滚动容器使用稳定的 `PageStorageKey`，多产品分页保留独立滚动位置记忆。滚动容器是产品页面的一部分，不属于 `ControllerScreen` 的固定视觉层。它的固定结构为：

```text
产品内容(product)
  └─ SingleChildScrollView（该产品独立 controller / PageStorageKey）
      └─ Column
          ├─ 产品专属 ControllerDeviceStatusCard
          ├─ 间距
          ├─ ControllerBackgroundControlCard（仅 Android）
          ├─ 间距
          ├─ ControllerMotorWaveformCard × 产品电机数
          └─ 产品专属的可选附加卡片
```

- 状态卡必须置于同一滚动容器的首项，使其与该产品的波形卡一起上下滚动；不能作为 `ControllerScreen` 中固定的兄弟节点。
- `PageView` 的每个产品页各自创建滚动容器并使用稳定 `PageStorageKey`（例如 `controller.product.one.scroll`、`controller.product.mio.scroll`）。横向切到另一产品再切回时，应保留原产品的纵向位置，不能共享或重置为另一页的位置。
- 纵向滚动通知、渐变遮罩或吸顶等视觉效果只能消费当前产品页自己的滚动位置；不得回写 `ControllerUiState`、产品历史或 BLE 状态。
- 内容超出视口时由该容器负责滚动；内容不足一屏时仍保留相同的顶部顺序和内边距。产品页不得嵌套第二个可滚动主视图，避免与横向 `PageView` 的手势竞争。

<br>

**悬浮入口的数据与操作契约**

页面按 `product` 取得本产品的连接视图，同时订阅 `backgroundDeviceControlProvider` 的阶段及展示反馈。两者分别回答“当前卡片是否可用”和“全局悬浮控制处于什么阶段”，不能用固定的 ONE 连接状态驱动 MIO，也不能用另一产品在线代替本产品在线。

| 页面输入 | 展示与操作约定 |
| --- | --- |
| 全局 `cleanupFailed` | 优先展示清理失败，说明区域打开重试 / 重启 / 暂不处理选择；不提交开启请求，也不要求本产品已连接 |
| 本产品未连接且无全局清理失败 | 入口显示“当前产品未连接”，开关不呈现可操作的开启状态；点击只产生对应提示，不借用其他产品连接开启 |
| 本产品已连接，全局 `off` 且具备开启前置条件 | 展示关闭状态，点击向 coordinator 提交带入口产品身份的开启意图 |
| 本产品已连接，全局 `on` | 展示开启状态，点击请求关闭同一个全局悬浮会话 |
| 全局等待授权、开启或关闭中 | 显示当前阶段对应的等待 / 处理中状态，避免重复提交；授权取消由权限 UI 显式回传 |
| 本产品连接存在但目标暂不可用 | 展示具体不可用原因，不能直接写成未连接，也不根据其他 owner 身份预测输出仲裁 |

页面只将展示值和回调传给 [7.3.4 悬浮控制入口卡片](#734-悬浮控制入口卡片-controllerbackgroundcontrolcard)，最终是否允许开启由 coordinator 重新校验当前连接与精确会话。页面不缓存独立的悬浮开关，不自行决定窗口中的产品列表；面板数据由 [2.16 产品投影](#216-悬浮控制产品投影-backgroundcontrolproductsprovider) 提供，流程由 [2.15 协调器](#215-后台悬浮控制协调器-backgrounddevicecontrolprovider) 编排。

```text
本产品连接视图 + coordinator 阶段
                 │
                 ▼
       ControllerProductPage
                 │ 展示值与操作回调
                 ▼
  ControllerBackgroundControlCard
                 │ 用户开启 / 关闭意图
                 ▼
   backgroundDeviceControlProvider
     ├─ 复核入口产品与精确会话
     ├─ 发布权限说明 / 操作反馈 → UI 展示宿主
     │                            └─ 确认 / 取消回传等待授权的处理结果
     └─ 调用 Bridge 执行权限和窗口流程
```

<br>

**权限展示与页面生命周期边界**

- 权限说明、Toast 和帮助内容属于 UI 展示。应用级 UI 宿主只在 `awaitingPermissionConfirmation` 消费一次说明请求，按账号及开启代次去重后回传确认 / 取消；`awaitingSystemPermission` 只等待设置结果，不触发说明。ONE / MIO 页面不各自监听并重复弹窗。
- 权限说明宿主在 `dispose` 时通知 coordinator 取消仍绑定的权限流程，清除等待并回到 `off`；普通产品页 `dispose` 不发送此通知。关闭说明弹窗不等于销毁应用级宿主，确认后的正常弹窗退出不能被转换为取消。
- 页面不直接调用 Bridge 查询系统悬浮权限、打开系统设置、显示 / 隐藏窗口或退后台。帮助入口可以导航到权限帮助页；实际授权流程仍由 coordinator 编排。
- 系统设置返回、原生授权通知与普通返回 App 的处理经应用级链路进入 coordinator，不依赖某个产品页的 `resumed` 回调或 `mounted` 状态。原产品页卸载不等于用户取消授权；显式取消、连接会话失效和账号变化由 coordinator 处理。
- 页面 `initState` 只建立本页所需订阅和资源，不重置全局悬浮开关；`dispose` 只释放本页订阅、滚动及视觉资源，不关闭窗口、不清除全局等待授权状态，也不释放共享预设输出申请。
- 页面可以继续处理自身前台可见性、目录初始化重试、配置同步提示门控、编辑、设备选择和滚动。权限说明展示时参与 UI 弹窗互斥，避免叠加远程配置确认；互斥等待不取消或重复启动授权流程。
- 断连后页面随本产品连接视图更新入口；已显示窗口保留对应产品区块，连接状态同步及旧回调失效统一由 coordinator 处理，全部断连也不自动关闭。页面不另设断连关闭监听，不在重连后恢复缓存开关或强度。

ONE 与 MIO 都由 `ControllerProductPage(product: ...)` 创建，按产品选择独立的 `PageStorageKey`、状态卡和卡片列表。MIO 创建 `mio-vibration` 卡，候选和编辑使用 `ConfigurationScope.omaoMio`；离线时展示已提交目录并允许本地选择 / 配置，强度控件展示禁用状态和连接提示。已连接时通过 MIO 共享控制状态提交强度请求，由 Device 决定授权结果。各产品使用自身状态、候选、编辑路由及输出回调，视觉资源由产品展示配置提供。

Widget 验收覆盖统一背景与 AppBar、单产品 / 多产品分页、独立滚动位置，以及产品页的波形、强度、编辑和断连行为；`controller_product_page_test.dart` 按公开状态与稳定语义标识断言。测试不得通过 Widget 层级或像素位置推断产品业务。

悬浮入口验收覆盖 ONE / MIO 的本产品连接校验、设备卡下方布局、全局开关同步、处理中防重复操作、候选加载失败时入口保留、页面切换 / 重建 / 销毁不关闭窗口，以及权限说明的单次展示和确认 / 取消回传。另验证页面自身初始化恢复、配置同步门控和滚动位置仍按各自契约工作。

<br>
<br>

#### 7.3.4 悬浮控制入口卡片 `ControllerBackgroundControlCard`

`ControllerBackgroundControlCard` 是 ONE / MIO 共用的悬浮控制入口展示组件，组件路径为 [`controller_background_control_card.dart`](../../lib/features/controller/presentation/widgets/controller_background_control_card.dart)。它位于本产品设备状态卡下方，与状态卡、波形卡同处纵向滚动容器；由父页面决定仅在 Android 展示，候选目录加载或失败不影响入口保留。

卡片展示标题“悬浮控制”、说明或状态提示、帮助入口以及开关 / 处理中表现。它接收父级准备好的展示状态和回调，不持有独立开关状态；设备在线事实来自本产品连接视图，全局阶段来自 coordinator，最终操作资格由 coordinator 在处理意图时复核。

**公开输入与回调**

展示数据使用 [9.6.6 `BackgroundControlCardViewModel`](#966-入口卡片展示模型-backgroundcontrolcardviewmodel)，操作回调由父页面单独传入。以下为语义契约，构造参数可按 Flutter 类型组织。状态使用单一展示枚举表达，避免 `isSwitchOn`、处理中、不可用等独立布尔值产生矛盾组合。

| 输入 / 回调 | 含义与约束 |
| --- | --- |
| `cardId` | 父级显式传入的稳定展示身份，例如 `one`、`mio`，用于 Key、无障碍和测试定位；不用于推断业务产品或连接目标 |
| `viewState` | `off`、`on`、`awaitingPermission`、`activating`、`closing`、`unavailable` 中的一种，由父级归约本产品连接及全局阶段得到 |
| `statusText` | 当前说明或提示；不可用时必须有明确原因，未连接固定为“当前产品未连接”；不得暴露原始异常或桥接参数 |
| `onSwitchTap` | 仅在 `off` / `on` 时回传切换意图；卡片不先行反转状态，不向回调隐式选择设备 |
| `onUnavailableTap` | 不可用时触发说明提示，由父级或 UI 展示宿主呈现；不复用为开启请求 |
| `onHelpTap` | 请求展示权限帮助，由父级导航或 UI 宿主处理；不查询权限、不直接打开系统设置 |

主题色、圆角、字体和开关素材遵循页面的 appearance tokens。组件可消费主题展示配置，不读取连接、控制、权限或账号等业务 Provider。

<br>

**展示状态与交互**

| 展示状态 | 视觉与文案 | 用户操作 |
| --- | --- | --- |
| `off` | 开关关闭，说明在其他应用上层使用设备控制 | 开关触发 `onSwitchTap`，由 coordinator 检查权限并开启 |
| `on` | 开关开启，表示全局悬浮控制已开启 | 开关触发 `onSwitchTap`，请求关闭同一个全局会话 |
| `awaitingPermission` | 开关尚未开启；说明阶段显示等待确认，设置阶段显示等待系统授权 | 不重复提交开启；只是卡片展示态，不触发权限说明弹窗 |
| `activating` | 展示进度及“正在开启悬浮控制” | 不重复响应切换 |
| `closing` | 展示进度及“正在关闭悬浮控制” | 不重复响应切换 |
| `unavailable` | 开关关闭且不可切换，显示具体原因 | 说明区域触发 `onUnavailableTap`；开关不产生切换意图 |

- 全局清理失败时优先展示 `unavailable` 和清理失败提示，说明区域可重新打开恢复选择。无清理失败且本产品未连接时，提示“当前产品未连接”；其他产品在线不使本卡片变为可操作的开启状态。
- 本产品已连接时，各入口展示同一个全局阶段；ONE 的卡片操作不能使用 MIO 的连接身份，反向亦然。卡片只回传意图，产品身份由父页面显式绑定。
- 全局关闭且本产品目标暂不可用时，展示对应原因；全局已开启且本产品仍连接时，关闭窗口的操作不需要设备输出授权，不能因输出暂不可用而阻止用户关闭。
- 系统已授权不等于悬浮控制已开启，授权成功通知不能直接使卡片本地变为 `on`。显示成功、失败和取消均以 coordinator 回传状态为准。
- 帮助入口在各阶段均可用；查看帮助不清除等待授权状态、不隐式开关窗口。弹窗互斥与授权取消由 UI 宿主及 coordinator 处理。

<br>

**数据流与职责边界**

```text
本产品连接事实 + 全局悬浮阶段
              │ 父级归约
              ▼
       viewState / statusText
              │
              ▼
 ControllerBackgroundControlCard
    ├─ onSwitchTap ───────► page 转发 coordinator 开启 / 关闭意图
    ├─ onUnavailableTap ──► UI 展示不可用原因
    └─ onHelpTap ─────────► UI 展示帮助
              ↑
       coordinator 状态更新后重绘
```

卡片不读取 `backgroundControlProductsProvider` 生成面板列表，不持有窗口控制资源，不调用 Bridge、BLE、Repository 或设备控制 Notifier，不请求权限、不分发档位操作、不管理账号 lease 或窗口生命周期。组件挂载、卸载、重建和主题变化都不产生悬浮控制副作用。

<br>

**无障碍与验收约束**

- 根节点、开关和帮助入口分别使用 `controller.background-control.<cardId>`、`controller.background-control.<cardId>.toggle`、`controller.background-control.<cardId>.help`，不可用原因使用 `.unavailable` 后缀，避免 ONE / MIO 同屏或预构建时定位冲突。
- 可切换状态暴露开关的开启 / 关闭语义；处理中暴露进度及状态说明并移除切换动作；不可用开关暴露禁用状态，原因说明作为独立可操作区域，不能仅通过降低透明度表示不可用。装饰性图片不重复朗读。
- 验收覆盖全部展示状态及回调边界、双入口状态同步、未连接不借用其他产品连接、不可用提示、重复点击抑制、帮助独立可用，以及主题和文字缩放下的布局。
- 单独构建或重建卡片不触发权限查询、窗口命令、设备输出或持久化；用户点击后，在父级状态更新前不显示虚假的开启成功。

<br>
<br>

### 7.3 常用波形配置页 `EditWaveformsMainScreen`

`EditWaveformsMainScreen` 是“配置常用波形”路由的 UI 编排组件。它订阅初始化完成后的 `waveformsProvider`、`favoriteSlotsProvider` 和 `FavoriteSlotConfigurationEditorState`，展示频道标签、三页常用槽位、官方/自定义候选以及保存、取消操作。

- 页面只负责将用户的添加、删除、替换和切页操作转发给 Editor，并将 Editor 的候选、草稿和拒绝结果映射为界面状态或提示。
- 取消或返回仅结束该路由并丢弃 Editor 草稿。
- 保存时，页面先调用 `Editor.buildCommitRequest()` 校验。
  - 只有成功返回的完整双频道请求才能交给 `WaveformMutationCoordinator.commitFavoriteSlotConfiguration()`。
  - Editor 拒绝构建请求时，页面仅提示并保留路由/草稿，不过滤未完成频道、构造部分请求或空请求。

<br>

**页面操作后的处理。**
- 初始化及渲染：
  - `build()` 订阅 `waveformsProvider` 与 `favoriteSlotsProvider`，构造 `FavoriteSlotConfigurationEditorSeed`, build 完成后 Flutter 绘制当前帧并回调 `Editor.initialize(seed)`。
  - 读取中显示加载占位；任一读取失败显示对应的加载失败状态。
  - Editor 生成双频道候选、草稿和诊断；页面渲染其状态。
- Provider 页面刷新：
  - 用户未修改时以最新 seed 直接重新初始化。
  - 已有本地草稿时，调用 `Editor.refreshCandidates(waveforms)` 做数据校验，不修改当前草稿，仅在校验失败时，会在保存当前草稿时拒绝并toast提示。
  - 未保存的槽位草稿不被外部读取覆盖。
  - 候选变化会重新校验其可保存性。
- 切换频道标签或常用槽页：
  - 调用 `Editor.add(channel, waveformId, currentPage)`，随后读取 `lastRejection`。
  - 仅更新 Widget 持有的当前频道/页索引。
- 将候选波形加入当前页：
  - 成功时页面随新内存草稿重建。
  - 页满、重复引用、候选不可用或内容异常时保留原草稿并显示对应提示。
  - 对于空频道的 `minimumSlotUnresolved` 草稿，合法首次添加会形成该用户选择波形在当前页的真实 `index=0` 槽位。
- 从当前页移除槽位：
  - 查询 `WaveformPlaybackRegistry`，当前正在播放时拒绝并提示。
  - 校验通过则用 `Editor.remove(...)` 并映射拒绝原因。
  - 删除最后一格、不能维持最少一格时保留草稿并提示。
- 点击已有 custom 候选进行编辑：
  - 查询 `WaveformPlaybackRegistry`，当前正在播放时拒绝并提示。
  - 校验通过则push `NewWaveformScreen`，携带现有波形作为编辑目标。
- 点击新建 custom：
  - 以当前频道统计可编辑 custom 数量；达到每频道 18 条上限时提示并停止。
  - 先展示命名对话框，随后内部进行校验名称，确认后 push `NewWaveformScreen`。
    - 名称校验全频道重名、trim后不能为空、输入框最大10个字符限制。
    - 当前未调用 domain 校验组件：`WaveformContentValidator` 名称只校验trim后为空；`WaveformCollectionValidator` 则校验同 channel 名称冲突，因此领域层规则和UI校验不完全等同。
  - 返回后由读取刷新带回最新集合。
- 取消、系统返回：
  - 调用 `Navigator.maybePop()`。
  - 仅丢弃本页尚未保存的 Editor 草稿。
- 保存：
  - 调用 `Editor.buildCommitRequest()`，必须取得完整双频道请求。
  - 构建失败时若存在 `minimumSlotUnresolved` 提示“请至少添加一个可用波形后再保存”，其他不可提交状态提示检查后重试。
  - 保存提交被播放保护阻止（`WaveformMutationCoordinator` 返回 `WaveformMutationBlocked`），页面提示“当前播放的波形不能从常用配置中移除”，保持草稿与路由。
  - 保存写入失败：显示错误提示，保持草稿与路由，不发布读取刷新。
  - 保存已提交但读取刷新未发布（Coordinator 返回 `WaveformMutationCommittedButUnpublished`）：提示“已保存到本地，请重新加载配置”；不得直接重放同一请求。
  - 保存成功：
    - 对 `changedChannels` 标记当前编辑会话为本地优先，并逐频道异步调用 `WaveformConfigSyncCoordinator.flushPendingLocalUpload(channel)`。
    - 随后显示“没有需要保存的修改”或“已保存到本地，正在同步”，并关闭页面。
    - 后台上传失败只记录日志并保留 durable outbox，不回滚本地提交或阻止返回。


当前页面的独立槽位交互为添加和移除；`replace` 是 Editor 的公开草稿命令，不提供UI入口，但后续所有更改仍应遵守同一条“转发命令、映射结果、不直接改草稿”的边界。

<br>
<br>

### 7.4 常用波形配置页状态 `FavoriteSlotConfigurationEditor`

`FavoriteSlotConfigurationEditor` 是与“配置常用波形”路由同生命周期的 Riverpod Notifier，负责把页面读到的 waveforms + favoriteSlots 转成可供 UI 编辑的状态：保存动作由页面把 Editor 已形成的草稿提交给 Repository 的语义化提交入口。

Editor 本身只生成提交请求，不执行提交。它不是渲染 Widget，也不是领域规则组件：Widget 只订阅不可变状态并转发用户点击。

```text
EditWaveformsMainScreen（Widget）
  - watch FavoriteSlotConfigurationEditorState，显示候选、草稿、提示和保存中状态
  - 将用户点击转交给 Editor 命令
                 │
                 ▼
FavoriteSlotConfigurationEditor（页面级 Notifier）
  - 初始化候选与双频道草稿
  - 逐次调用 ContentValidator / FavoriteSlotNormalizer
  - 输出不可变 FavoriteSlotConfigurationEditorState 与提交草稿
                 │                    │
                 │                    └── 不读写数据库、不请求网络
                 ▼
领域纯组件：ContentValidator / FavoriteSlotNormalizer
```

**输入模型。** Editor 初始化接收一次不可变的 `FavoriteSlotConfigurationEditorSeed`：当前 `Iterable<Waveform>`、当前 `Iterable<FavoriteSlot>`，以及当前路由需要的频道信息；构造时复制输入，避免 Provider 后续列表变动直接改写草稿。

**状态模型 `FavoriteSlotConfigurationEditorState`。** 这是 Provider 对 Widget 发布的独立不可变数据模型，不是 enum，也不保存数据库实体的可变引用。它至少包含：

- 双频道的已规范化草稿 `Map<WaveformChannel, FavoriteSlotPlan>`；
- 按频道划分的有效候选 `Map<WaveformChannel, List<Waveform>>`，以及供 Normalizer 使用的 `eligibleWaveforms` 索引；
- 每个不进入候选的波形内容诊断，供日志、刷新提示或未来的禁用项 UI 使用；
- `isDirty`、最近一次编辑拒绝结果，以及 `FavoriteSlotEditorLoadStatus` 初始化/刷新状态。

`FavoriteSlotEditorLoadStatus` 是状态模型内部使用的离散 enum，只表达页面数据准备过程，例如 `initializing`、`ready`、`refreshing`、`failed`；具体失败诊断仍放在 State 的诊断字段，不能仅用 enum 丢失原因。保存中的短暂交互状态若不影响草稿语义，也可由 State 单独以 `isSaving` 表示。

选中的标签页、每页滚动位置、动画等纯视觉状态可继续由 Widget 持有；它们不属于可保存的常用槽配置草稿。

**公开命令。** Editor 提供 `initialize(seed)`、`refreshCandidates(waveforms)`、`add(channel, waveformId, page)`、`remove(channel, page, index)`、`replace(channel, page, index, waveformId)` 和 `buildCommitRequest()`。未来启用拖拽时再增加 `reorder`；该命令必须先由 `FavoriteSlotNormalizer` 获得支持。添加或替换先按 `waveformId` 取得候选原始 `Waveform` 并执行内容校验，随后才调用 Normalizer；删除和重排只调用 Normalizer。所有命令同步更新内存 `FavoriteSlotConfigurationEditorState`，不产生数据库副作用。

**刷新与路由生命周期。** 页面首次得到两个读取 Provider 的 data 时调用 `initialize`。Provider 在草稿干净时刷新，可用新 seed 重新初始化；草稿已修改时不得被异步 Provider 覆盖，而是只调用 `refreshCandidates` 更新候选并将不再可引用的草稿项标记为待保存复核。路由销毁后 `AutoDispose` 释放 Editor；取消编辑不需要额外回滚，因为草稿从未写库。


<br>
<br>

### 7.5 自定义波形编辑页 `NewWaveformScreen`

`NewWaveformScreen` 是 custom 波形编辑的 UI 容器，负责渲染和显示，它不持有可保存草稿：名称、四页强度、分页状态、候选 Waveform 和即时校验都来自 `CustomWaveformEditorState`。页面订阅 `waveformsProvider`，仅用于在目录读取完成或读取刷新后向 Editor 提供最新集合，以复核集合关系；它不以 Provider 数据覆盖正在编辑的内存草稿。

```text
NewWaveformScreen（Widget）
  - watch CustomWaveformEditorState
  - 呈现名称、分页滑块、校验错误、保存/删除进行状态
  - 保存前展示删除二次确认；转发草稿命令给 Editor
                │
                ▼
CustomWaveformEditor（页面级 Notifier）
  - 持有内存草稿、候选组装与即时校验
```

路由进入时，Screen 以 `initialName`、频道和可空 `existingWaveform` 初始化 Editor；路由离开时释放 Editor 草稿并结束 `WaveformConfigEditingSession` token。该 Session 只记录“正在编辑”及提交后的频道本地优先语义，不能保存名称、分页或关键帧草稿。

保存/删除的流程边界及 `succeeded`、`blocked`、`rejected`、`failed`、`committedButUnpublished` 定义在 **1.8.3 保存链路**。本页面只负责将这些类型化结果映射为导航、提示和 Editor 过渡状态；不得在 Widget 中增加 Repository、outbox 或 DAO 写入步骤。

已有 custom 的草稿修改、保存和删除确认都使用 `WaveformPlaybackRegistry`，不读取 `ControllerStateNotifier`。从配置页进入已有 custom 时也先做同一检查；但直接路由构造 `NewWaveformScreen` 不会额外执行入口检查。

Screen 仅向 Coordinator 传递 Editor 已校验的候选或删除确认意图，并以稳定结果码反馈：`blocked` 保留草稿并提示停止播放/稍后重试；`rejected` 保留草稿并显示内容、集合或最少槽位提示；`failed` 保留草稿并显示存储失败；`committedButUnpublished` 提示重新读取且禁止把同一草稿再次提交；只有 `succeeded` 才关闭页面。页面只在成功结果含 `changedConfigurationChannels`、且 Coordinator 已成功发布读取刷新后，标记编辑会话本地优先并请求后台 flush；无频道变化及其他结果都不得 flush。

Screen 不得绕过 `WaveformMutationCoordinator` 或 Repository 语义化事务增加持久化规则；页面仅保留即时交互保护，并在成功结果包含实际配置频道变化时执行编辑会话标记与后台上传通知。

<br>
<br>

### 7.6 自定义波形编辑 Provider `customWaveformEditorProvider`

`customWaveformEditorProvider` 是与 `NewWaveformScreen` 同生命周期的 `AutoDisposeNotifierProvider`。它创建并暴露 `CustomWaveformEditor`；后者的 `CustomWaveformEditorState` 是发布给 Widget 的独立不可变数据模型。三者共用作为唯一用户编辑草稿来源。

其 Riverpod 入口是 `customWaveformEditorProvider`：一个 `AutoDisposeNotifierProvider<CustomWaveformEditor, CustomWaveformEditorState>`。
- 页面通过 `ref.watch(customWaveformEditorProvider)` 取得每次渲染所需的 State。
- 通过 `ref.read(customWaveformEditorProvider.notifier)` 发送编辑命令。
- 路由不再被监听后，Provider 自动释放草稿。

它不读取数据库，`waveformsProvider` 的已读取列表提供给 Screen 作为 Seed 或 `refreshCollection(...)` 输入。

```text
输入命令
updateName / updateValue / togglePage / resetPage / switchPage
                │
                ▼
CustomWaveformEditor
  组装候选 custom Waveform
    ├─ WaveformContentValidator(draftCreate | draftUpdate)
    └─ WaveformCollectionValidator(同频道当前集合 + 候选)
                │
                ▼
CustomWaveformEditorState
  draft + validation diagnostics + canSave + transient operation state
```

**状态模型 `CustomWaveformEditorState`。** State 至少包含：

- `initialMode`（新建或编辑）、固定频道、既有 `waveformId`/`waveformKey`（编辑时）；
- 已 `trim` 前的名称编辑值、四页 × 八点的强度草稿、页面启用状态和当前页；
- 从草稿派生的候选 `Waveform`，及 `WaveformContentValidator`、`WaveformCollectionValidator` 的完整诊断；
- `canSave`、`isDirty`、`isSaving`、`isDeleting`；
- 一次性提交结果或 UI 事件。它必须在 Widget 消费后显式清除，避免重建重复 Toast 或重复导航。

页面关闭或取消时 State 直接丢弃，不触发任何数据库回滚。编辑已有波形时，Editor 根据已有关键帧恢复草稿；无法映射进四页八点模型的历史关键帧不能静默吞掉，必须作为内容诊断显示并使 `canSave=false`，直到用户修复。

**公开命令与边界。**

- `initializeNew(...)`、`initializeExisting(...)`：复制输入并创建独立草稿，不能保留 Provider 列表或数据库实体的可变引用。
- `updateName`、`updateValue`、`togglePage`、`resetPage`：对已有 custom，Widget 必须先完成 Registry 即时播放检查后才调用；通过后只修改内存草稿并重新计算候选与即时校验，不写数据库、不请求网络。`switchPage` 是纯界面导航，不受播放保护。
- `setSaving()`、`setDeleting()`：仅发布过渡期的操作状态，防止重复点击；不拥有数据库写入。Screen 在即时校验及 Registry 查询通过后调用 `WaveformMutationCoordinator`；Coordinator 负责取得提交期 lease、调用 Repository 的 custom 配置语义入口并发布读取刷新。Editor 不自行读取播放状态或直接调用 Repository。
- 名称输入长度、第一页必须启用、分页与强度显示属于 Editor 草稿规则；波形内容、重名和稳定 key 等业务合法性以两个 Validator 的结果为准，Repository 事务仍会最终复核。

新增页面级草稿规则必须进入本组件。


<br>
<br>

### 7.7 Android 悬浮控制面板

展开后的单产品区块以 OMAO-ONE 面板 [`view_layout.xml`](../../android/app/src/main/res/layout/view_layout.xml) 为尺寸和样式基准，沿用其宽高、内边距、标题与连接状态区、按键规格及间距。OMAO-MIO 使用完全相同尺寸的区块，不因只有一个按键而缩窄或降低高度。

以下按键布局适用于产品已连接且能力已确认的情况；离线或能力无法确认时按下述状态展示规则处理。

| 本次窗口展示成员 | 布局与按键 |
| --- | --- |
| 仅 OMAO-ONE | 一个标准尺寸区块，保留摇摆、震动两个按键及其布局 |
| 仅 OMAO-MIO | 一个与 ONE 宽高相同的区块，仅一个“吮吸”按键，在按键区域水平居中 |
| OMAO-ONE、OMAO-MIO | 两个宽高完全相同的区块纵向排列，ONE 在上，MIO 在下；MIO 的“吮吸”按键在自身区块的按键区域水平居中 |

**尺寸与可操作区域**

- 新增 MIO 时，在 ONE 下方增加一个完整的同尺寸区块，整体宽度保持单产品面板宽度；各区块保持单产品高度及按键触控尺寸，不通过缩小两个产品区块适配双产品布局。
- MIO 的“吮吸”按键沿用 ONE 单个通道按键的尺寸、样式及四档反馈，不拉伸占满两个按键的位置，也不保留可点击的空白占位。展示名称为“吮吸”，内部仍对应 MIO 的 `vibration` 通道，不新增控制通道或输出链路。
- 按键只作用于所在产品及对应通道，标题、连接状态和空白区域不触发档位操作；同通道同步禁用遵循 9.3.3。“打开 App”和收起操作作用于整个唯一悬浮窗。
- 已展示产品断连、连接中或断开中时，只保留原尺寸、原位置的区块、产品标题及连接状态，不显示通道按键、禁用按钮或旧档位；原按键区域不再具有点击动作。另一个产品的布局及操作资格不受影响。
- 已连接但能力无法确认、`channels` 为空时，同样只显示区块、标题和连接状态 / 不可用原因，不根据 ONE / MIO 产品类型补画固定数量的按钮。重连且能力重新确认后，按最新 `channels` 恢复按键；已连接且能力已确认、仅目标暂不可用时，可保留对应通道按钮并禁用。
- 展开位置按完整面板的尺寸约束在屏幕可用区域内。可用高度不足时允许内容纵向滚动，确保上下两个产品及打开 App、收起操作均可触达，不裁掉下方 MIO 区块或缩小按键。

验收覆盖仅 ONE、仅 MIO 和双产品的尺寸一致性，ONE 上 / MIO 下的固定顺序，MIO 单键居中及独立触控区域，以及新增连接、离线 / 能力未知时保留区块但不显示通道按键、能力确认后恢复按键和屏幕可用高度不足时的操作可达性。上述布局由 Android 展示层实现，不向桥接快照增加像素尺寸或布局坐标字段。

<br>
<br>

## 8 Resonance 预设

### 8.1 预设读取与选择边界

播放器的“使用预设”并没有独立的 resonance 波形库；它应始终展示并播放当前用户库中**已提交的常用槽位**。摇摆、震动候选都来自 `favorite_slots`，再按 `waveformId` 关联到 `waveforms`；官方与 custom 只要位于常用槽位中，均可作为预设。

Resonance 只消费最后一次已提交的本地控制器配置。远端发现、比较、确认、应用与上传由控制器同步链路负责，远端应用须经过 pending、hash / revision guard 和事务校验。打开预设选择器只读取候选，不触发远端拉取、用户库写入或页面手动刷新发布。

### 8.2 读取与选择链路

控制器侧通过只读派生组件 `FavoriteSlotPresetResolver` 与 `controllerPresetCandidatesProvider` 提供统一候选：

- `FavoriteSlotPresetResolver` 是纯组件，输入完整 `Waveform` 集合和 `FavoriteSlot` 集合，按频道、`page`、`slotIndex` 生成有序候选；槽位引用缺失波形、频道不匹配、空名称、不可用内容或重复引用时不输出候选。历史坏数据的诊断和修复仍由初始化审计链路负责。
- `controllerPresetCandidatesProvider` 首先等待 `controllerCatalogInitializationProvider.future`，再订阅 `waveformsProvider`、`favoriteSlotsProvider` 与读取刷新；输出两频道的 `AsyncValue<ControllerPresetCandidates>`。这允许 resonance 首次需要预设时通过**同一个 Provider**触发/合并控制器初始化，而不是自行调用 `ControllerCatalogInitializationCoordinator`。
- 初始化成功后它只做读取派生，不访问 Repository，不执行修复、远端拉取或写库。初始化中的状态、初始化失败及“初始化成功但候选为空”必须作为三种不同的 UI 状态向上传递。
- Controller 共享选择状态与 `PlayerBottomDevicePanel` 消费同一 Resolver 输出，默认项、顺序和过滤规则一致；页面不自行重建另一套候选。

```text
播放器首次需要“使用预设”
       │
       ▼
controllerPresetCandidatesProvider
       │
       ▼
等待 controllerCatalogInitializationProvider
       │
  ┌────┴────────────────────────────────────────┐
  ▼                                               ▼
初始化中 / 失败                                  初始化成功
向播放器提供加载 / 失败状态                        │
                                                  ▼
                               waveformsProvider + favoriteSlotsProvider
                                      （已提交本地状态）
                                                  │
                                                  ▼
                                  FavoriteSlotPresetResolver
                                                  │
                                                  ▼
                         两频道 ControllerPresetCandidates
                                  ├──────────────────────┐
                                  ▼                      ▼
                   ControllerStateNotifier      PlayerBottomDevicePanel
                   维持原选择或回退首个候选        只读展示候选并暂存用户选择
                                  │                      │
                                  └──── 用户点击“完成” ──┘
                         │
                         ▼
ControllerStateNotifier.applyPresetSelection(pair)
                         │
                         ▼
共享预设控制接口 → 逐设备申请 Device 授权
                         │
                         ▼
匹配 grant 有效后，WaveformPlayerService → 逻辑帧提交 → Device / BLE
```

选择仍是内存 UI 状态，不写常用槽、不创建 outbox。当前已选波形在读取刷新后仍位于对应频道候选中时保留，并用最新数据库内容替换；已失效时按同一有序候选回退到首项。两个频道独立：用户可以分别更换摇摆、震动波形；某频道没有候选时强度归零并显示该频道无可用预设，而不是从另一频道借用波形。

`WaveformPlayerService` 继续是唯一的预设播放实现：它以两个已选 `Waveform`、两个强度和同一个时间轴插值关键帧后发送 BLE，并把活动记录登记为 `WaveformPlaybackSource.controllerPreset`。播放器中的“使用预设”不是另一种 resonance 波形播放源；`SignalMode.preset` 仅决定 BLE 仲裁/模式，不能复制第二份波形状态。

### 8.3 与初始化和远端同步的边界

```text
账号与用户库就绪，或 resonance 首次读取预设
       │
       ▼
controllerCatalogInitializationProvider
       │
       ├─ 同一 storage epoch 已在运行/已成功：复用结果
       ├─ 尚未运行：由 Provider 启动一次初始化
       └─ 不由 Widget 或 resonance 服务直接调用 Coordinator
       │
       ▼
初始化成功
       │
       ▼
waveformConfigSyncLauncherProvider
       │
       ▼
WaveformConfigSyncCoordinator.startForActiveSession()
       │
       ├─ 拉取、解码、校验并比较远端频道快照
       ├─ 不一致：仅持久化 remote pending，并通知控制器页
       ├─ 用户在 ControllerProductPage 选择“保留本地 / 使用云端”
       └─ 事务应用或上传后发布读取刷新
                         │
                         ▼
controllerPresetCandidatesProvider 自动得到新的已提交候选
```

- `PlayerBottomDevicePanel` 打开选择器时只读取候选 Provider：首次打开可因此触发并等待控制器初始化；加载时显示加载态或禁用“完成”，初始化/读取失败时显示重试或不可用状态；不得把 `valueOrNull ?? []` 伪装成“当前没有预设”。
- 远端 pending 的确认弹窗只由 `ControllerProductPage` 的展示门控提供；播放器不重复展示、不隐式接受、不隐式覆盖本地槽位。
- 用户正在播放器选择预设时若远端应用、初始化修复、重置或本地编辑已提交，候选 Provider 刷新。弹窗应保留仍有效的临时选择；临时选择已失效则清空该频道选择并要求重新选择，不能把失效 `Waveform` 交给 `ControllerStateNotifier`。
- 已处于实际输出的波形被已提交配置移除时，`ControllerStateNotifier` 通过同一候选刷新回退/清零并调用 `WaveformPlayerService.update()`；波形编辑的 `WaveformPlaybackRegistry` 保护仍以真实输出为准，不由弹窗选择状态推断。

<br>
<br>

## 9 Android 悬浮控制桥接契约

本接口用于 Flutter 与 Android 原生悬浮窗之间通信，MethodChannel 名称为 `com.omao/background_control`。Flutter 侧适配器为 [`BackgroundDeviceControlBridge`](../../lib/core/platform/background_device_control_bridge.dart)，Android 侧由 [`BackgroundControlHost`](../../android/app/src/main/kotlin/com/erotouch/omao/BackgroundControlHost.kt) 接收命令、发送事件，并管理 [`MultiProductFloatingWindow`](../../android/app/src/main/kotlin/com/erotouch/omao/MultiProductFloatingWindow.kt) 的窗口及产品区块。

应用全局只有一个悬浮窗，由一个 `FloatingControlManager` 持有可复用的 `FloatingWindow` 对象。返回 App 时关闭并清理浮窗，保留设备当前强度；确认视图移除后才接受下一次手动开启，之后退后台不自动恢复。窗口命令串行执行，每次开启使用新的 `activationGeneration`，对象复用与开启代次分别管理。

接口只承载权限、唯一窗口的展示和用户操作。产品字段由 2.16 投影提供，本次展示成员、调用顺序及业务决策由 2.15 coordinator 管理，档位操作进入 Controller / Device 的预设输出链路。Android 不自行连接设备、持有 grant 或发送 BLE；page 和入口卡片不直接调用本接口。

<br>

### 9.1 账号身份与产品快照

传输使用 MethodChannel 支持的 Map / List / 标量，Bridge 转换为强类型对象。必填字段缺失、类型错误或枚举值未知时拒绝对应消息，不以默认设备、默认通道或缓存身份补齐。

显示和同步使用 [9.6.4 `BackgroundControlSnapshot`](#964-窗口快照-backgroundcontrolsnapshot)，字段如下：

| 字段 | 类型与语义 |
| --- | --- |
| `sessionGeneration` | 整数，账号会话代际；失效账号的显示、同步、退后台和控制操作均被拒绝 |
| `activationGeneration` | 正整数，当前账号内递增的开启代次；显示、同步、关闭、退后台及窗口操作回调均携带，上一代消息不能操作当前浮窗 |
| `products` | 本次窗口成员的完整区块列表：首帧为当前已连接产品，之后补入新增连接，断连保留成员并更新状态；按统一产品顺序排列 |

每个 `products` 条目包含：

| 字段 | 类型与语义 |
| --- | --- |
| `productId` | 产品标识字符串，使用 `OmaoProductId` 的稳定序列化值 |
| `displayName` | 产品展示名称，不用于识别设备或控制路由 |
| `connectionStatus` | 稳定字符串 `disconnected` / `connecting` / `disconnecting` / `connected`，对应 `DeviceConnectionStatus` |
| `logicalDeviceId` | 可空字符串；已连接时为当前 Device 逻辑设备标识，其他阶段为空 |
| `connectionSessionId` | 可空正整数；已连接时为当前连接会话，与 `logicalDeviceId` 成对存在，其他阶段为空 |
| `canControl`、`disabledReason` | boolean 与可空原因码，不可操作时表达原因 |
| `channels` | 通道展示列表，包含 `channel`、`intensity`、`level`、`controlStatus`、`controlReason`；类型及序列化语义见 9.6.3 |

产品、连接状态、通道、档位及可用性来自当前产品投影，展示成员由 coordinator 选择。已连接且能力确认后，ONE 展示两个通道，MIO 展示单路震动，实际列表须符合确认能力；Android 不根据标题、字符串后缀或入口来源推测通道和强度。非已连接区块只保留原尺寸区块、标题及未连接 / 已断开、连接中、断开中等对应状态，`channels` 为空，不显示通道按键或发送档位操作；能力无法确认时同样不显示通道按键。“未连接 / 已断开”是 `disconnected` 的展示文案，不另设可恢复的连接资格。显示前使用完整快照，附着后立即补同步；关闭时清除成员及区块缓存，重新开启只选择当时已连接产品。

<br>

### 9.2 Flutter → Android 方法

Bridge 对外提供以下方法。权限查询和窗口显示返回 boolean，其他方法以 `Future<void>` 表达命令完成；产品列表用于显示与同步，设备控制是否成功由 Controller / Device 结果决定。

| 方法 | 参数 | 执行与结果契约 |
| --- | --- | --- |
| `isOverlayPermissionGranted` | 无 | 查询系统权限，返回 boolean，不显示窗口；查询异常或非法结果视为检查失败，不据此继续开启 |
| `openOverlayPermissionSettings` | 无 | coordinator 接受说明确认后先进入 `awaitingSystemPermission`，再调用此方法，返回 `Future<void>`；重复确认不重复跳转，跳转失败回到 `off` 并反馈 |
| `showFloatingWindow` | `sessionGeneration`、`activationGeneration`、`products` | 校验账号、开启代次、权限和完整快照，使用唯一对象附着窗口成功后返回 true；同代次重复显示幂等，旧代次或关闭中请求被拒绝，失败不能退后台 |
| `syncFloatingUi` | `sessionGeneration`、`activationGeneration`、`products` | 执行时读取最新投影及本次成员集合构造完整快照，仅对匹配代次、已附着窗口替换数据；附着后立即补同步，`activating` / `on` 均可同步，成功后完成 `Future<void>`。断连成员仍在列表内且不可操作；不隐式创建窗口，不发送排队前冻结的数据 |
| `hideFloatingWindow` | `sessionGeneration`、`activationGeneration` | 清理匹配的待移除视图，先禁止交互，确认浮标 / 面板均已脱离后完成；重复清理幂等，失败或默认 5 秒超时报告给 coordinator。允许重试已失效账号 / 代次的遗留视图，但不能操作其他代次已显示的浮窗 |
| `moveAppToBackground` | `sessionGeneration`、`activationGeneration` | 校验账号、代次、权限及已显示窗口后只发起一次退后台；观察到应用实际进入后台后才成功完成，不以启动 Home Intent 作为完成。等待默认 5 秒超时报告失败；期间已返回前台则取消，本次迟到结果不能恢复开启，详见 9.3.2 |
| `invalidateSession` | `sessionGeneration` | 撤销账号代际并清理其浮窗，返回 `Future<void>`；失效账号不能再次显示或操作 |

coordinator 按阶段归约开启、同步和关闭，窗口变更依序执行。`showFloatingWindow` 尚未完成时只记录变化，返回附着成功后立即执行补同步；等待 `moveAppToBackground` 结果时不阻塞后续同步或取消。关闭中不接受新的开启请求，也不排队自动重开；完成在途操作收尾、确认视图移除后，用户才能重新开启。同步不创建窗口，关闭期间停止安排新同步。原生窗口已存在时显示调用不创建第二个对象、不重复附着视图；视图移除失败时保留唯一对象及其视图引用并报告失败，不能靠丢弃引用再新建对象处理。

Android 只保存当前账号、最新开启代次及其是否关闭；同账号下更旧的显示请求和已关闭代次不能重新附着窗口。相同代次可在有效期间幂等显示 / 同步；当前浮窗尚未确认关闭时，不接受不同代次的显示请求，即使其代次更大。确认关闭后重新开启必须使用递增代次。`invalidateSession` 负责整段账号会话撤销，允许清理该账号的当前浮窗，不需要多个窗口对象或实例注册表。

产品仍连接但 `canControl == false` 时保留区块并展示原因。断连及连接过渡同样保留本次成员区块并禁用控制，全部产品断开不关闭窗口。正常同步不因连接数变零而发送空列表；意外收到空列表时原生停止接受档位点击并报告非法快照，由 coordinator 按窗口操作失败处理，不能恢复旧缓存控制。

<br>

### 9.3 Android → Flutter 事件

Bridge 将下列事件转换为 [9.6.5 `BackgroundControlNativeAction`](#965-原生操作模型-backgroundcontrolnativeaction)，coordinator 消费强类型分支，业务层不直接读取原生 Map。

| 事件 | 参数 | Flutter 处理 |
| --- | --- | --- |
| `onChannelLevelChanged` | `sessionGeneration`、`activationGeneration`、产品、精确设备连接、通道、目标强度 | 同通道一次仅有一条在途操作；Flutter 校验并处理目标强度，完成对应快照同步后返回 boolean 回执解除原生禁用，详见 9.3.3；回执不等待 BLE 授权或执行 |
| `onOpenAppFromFloating` | `sessionGeneration`、`activationGeneration` | 原生验证操作所属代次仍有效后才返回 App，Flutter 再次校验并关闭浮窗；旧代次事件不得拉起 App 或触发关闭 |
| `onOverlayPermissionGranted` | 无 | 仅在 `awaitingSystemPermission` 查询授权结果；说明确认阶段或无授权等待时不触发开启，也不弹说明，通知本身不代表校验已通过 |
| `onFloatingWindowInvalidated` | `sessionGeneration`、`activationGeneration`、`reason` | 原生发现权限撤销、窗口异常脱离或窗口操作失败时先禁止交互再上报；coordinator 合并同代次事件，关闭清理，旧代次不影响当前窗口 |
| `onFloatingHostVisibilityChanged` | `sessionGeneration`、`activationGeneration`、`visibility` | 原生上报应用实际 `background` / `foreground` 变化；coordinator 区分首次退后台与随后返回，不因仍为 `activating` 忽略返回事件 |

档位操作的完整参数为：

```text
sessionGeneration
activationGeneration
productId / logicalDeviceId / connectionSessionId
channel / intensity
```

账号、开启代次和设备连接身份在用户点击时捕获，不得在消息延迟处理时替换成复用对象上的最新代次或连接身份。原生只允许当前可操作区块产生档位事件，目标强度限定为 `0 / 33 / 66 / 100`；不可用区块及隐藏通道不发送控制操作。

<br>

#### 9.3.1 窗口失效发现与权限复查

Android 统一负责权限及窗口附着事实的检测，coordinator 根据失效事实收敛业务状态。检查使用 `Settings.canDrawOverlays` 与预期浮标 / 面板的实际附着状态，不依赖单个“已授权”通知长期有效。

| 检查时机 | 检查与处理 |
| --- | --- |
| 显示前、视图附着完成后 | 重新检查权限并确认视图附着；显示前未授权走授权流程，附着失败不能返回显示成功；已创建窗口后发现失效则上报失效事件 |
| 展开 / 收起、更新面板和发送档位操作前 | 核对账号、开启代次、权限与当前模式应存在的视图；失败先停止交互，不继续发送档位操作 |
| 视图异常脱离、窗口操作抛错 | 监听附着状态并捕获窗口操作异常，按主线程窗口变更完成后的预期模式判断，不吞异常伪装成功 |
| 窗口显示期间 | 原生以默认 2 秒间隔调度一次权限及附着状态检查，覆盖 App 在后台且用户未操作时的权限撤销 / 窗口移除；只对当前代次检查 |
| 应用恢复前台 | 原生复查权限及窗口状态；普通返回仍关闭浮窗，授权等待则按阶段查询结果，不能因权限仍在就自动重开 |

检查在窗口成功附着后开始，包括尚在 `activating` 的显示阶段；关闭、失效、账号终止后停止调度，Activity 重建不得再启动第二个检查任务。该检查不读取 BLE、不启动 Flutter 侧高频轮询。

`reason` 使用 `BackgroundControlWindowInvalidationReason` 的稳定值：`permissionRevoked`、`windowDetached`、`windowOperationFailed`。原生保留触发检查时的账号 / 开启代次，先使其不可交互，再发送一次失效事件；重复发现合并，不反复弹提示。权限通知不能代替当前权限查询。

主动关闭以及展开 / 收起过程中预期的视图替换不算异常；窗口管理器按当前展示模式核对，不能把临时移除浮标误判成整个浮窗失效。系统短暂遮挡、页面失焦或普通可见性变化也不等于窗口脱离。

coordinator 仅处理匹配账号和开启代次的失效事件，在 `activating` / `on` 均立即进入关闭清理；已在 `closing` / `cleanupFailed` 时合并处理，不启动第二次清理。清理成功进入 `off`，失败使用既有重试 / 重启 / 暂不处理选项。窗口失效本身不代表设备输出失败，不直接清零产品强度、不自动恢复浮窗。

<br>

#### 9.3.2 首次退后台与启动期间返回竞态

本次开启在 coordinator 内部记录三个事实：是否已请求退后台、是否已观察到首次实际后台状态、此后是否已返回前台。它们绑定当前账号及开启代次，不属于入口 UI 状态，也不使用固定时间窗口猜测来源。

| 事件顺序 | 处理规则 |
| --- | --- |
| 窗口附着成功，最新状态补同步完成后请求退后台 | 保持 `activating` 并继续同步产品变化；原生只在代次仍有效时执行退后台，不重复发送 Home Intent |
| 观察到首次实际进入后台 | 记录已进入后台；还须等退后台命令成功完成并复核最新事实，才可进入 `on` |
| 已进入后台，命令尚未完成时用户返回前台 | 记录已返回并使本代次停止接受操作，立即关闭清理；`activating` 不能屏蔽该返回，迟到成功结果丢弃 |
| 命令已完成，用户随后返回前台 | 正常关闭浮窗，后续退后台不恢复 |
| 未观察到实际进入后台，命令失败或默认 5 秒超时 | 取消开启并清理，不停留在 `activating`，不自动再次退后台 |

原生观察应用整体前后台变化，而非将单个 Activity 的 `onPause`、弹窗失焦或 Activity 替换直接视为退后台。权限设置往返按权限阶段处理，不计为本次显示后的首次退后台。原生在主线程按实际观察顺序发送 `onFloatingHostVisibilityChanged`，Bridge 串行投递；coordinator 归并应用级生命周期的重复事实。

“已返回前台”在当前代次内一旦成立就不能被迟到的后台事件、窗口显示结果或命令完成结果清除。原生取消该代次尚未执行的退后台请求，执行副作用前再次复核；已发出的系统请求不假设可以撤回，但取消后不得重发。回调完成点必须核对账号、开启代次和返回事实，不能只检查 `phase == activating`；迟到结果不能重新亮起浮窗开关或发起新的退后台调用。

<br>

#### 9.3.3 档位连续点击与同步互斥

Android 按账号、开启代次、精确连接和通道管理短暂的本地同步中状态。同一通道在一次点击到 Flutter 回传完成期间禁止重复点击，避免按旧档位计算出相同目标值。

1. 用户点击时，原生从最新 Flutter 快照计算下一档，先将该通道标为同步中并禁用，再发送一次 `onChannelLevelChanged`。同步期间点击直接忽略，不排队、不累计，也不继续循环本地档位。
2. Bridge 将本次调用交给 coordinator 的异步处理入口，不能只投递到事件流后立即返回完成。coordinator 校验身份并立即更新共享目标强度，再将强制响应同步任务及本次回执上下文入队；此时不预先构造快照。任务实际发送时复核账号 / 开启代次，读取最新完整投影后构造并发送快照；即使目标值未变化或前置校验拒绝，也要在窗口仍有效时响应，不能依赖投影变化才触发同步。
3. 原生确认应用该快照、`syncFloatingUi` 成功完成后，Flutter 才完成此次 `onChannelLevelChanged` 的 MethodChannel 回执。boolean 为 true 表示目标操作已接受且展示同步完成，false 表示前置校验拒绝；它不表示 BLE 已获授权或硬件已执行，授权与输出仍异步收敛。
4. 原生仅由本次调用绑定的完成回调解除对应通道禁用，使用已同步的最新档位作为下次点击起点。其他产品快照、普通周期同步或后台授权进度不能提前解除禁用；账号、开启代次或连接已变化时，旧回执直接丢弃。
5. 等待回执默认最多 5 秒，由 Bridge 配置。调用失败、快照同步失败或超时后不重发原档位操作，也不直接解锁并按旧值继续点击；将当前浮窗按 `windowOperationFailed` 上报失效并关闭清理，反馈“同步失败，请重新开启悬浮控制”。清理失败仍使用重试 / 重启 / 暂不处理选项。

该禁用只覆盖原生与 Flutter 的一次状态同步，不等待 Device 授权结果，也不强制为每次正常点击展示加载动画。可立即展示触压 / 禁用反馈；目标档位按 Flutter 快照更新。其他通道、收起和“打开 App”不受此通道锁影响，窗口关闭、失效或对应产品断连时清除本地同步状态。

MethodChannel 自身的调用完成回调关联本次请求，无需新增档位操作编号或快照修订协议。本地同步中状态属于原生交互资源，不写入 `BackgroundControlChannel`、入口卡片状态或数据库。

双方以异步调用完成上述回传，不阻塞 Android 主线程或 Flutter 事件循环。投影订阅可对语义相同的数据去重，但本次档位请求的响应同步不能省略，否则拒绝、同值操作或被其他入口覆盖的操作可能一直无法解除禁用。

强制响应同步的是执行发送时的全局最新展示状态，不是此次点击发生时或写入目标时的快照。等待队列期间其他通道、其他产品或 Controller / Resonance 入口的更新必须一并包含；本请求的完成回执仍只解除自身通道的禁用，不能回放原目标值覆盖后来操作。若任务所属账号或开启代次已结束，任务及旧回执按失效处理，不能改填新代次继续发送。

<br>

### 9.4 状态回传与失败处理

- 原生发送档位操作后，共享 Controller 立即更新目标强度并通过产品快照同步到面板；UI 以该目标值即时反馈，正常链路不等待授权或提交回执才改变档位。`controlStatus` 记录后台执行进度，仅在等待明显变长时提示处理中。
- 9.3.3 的同通道禁用仅等待这次 Flutter 目标状态同步回执，不等待 `controlStatus == granted`。明确授权失败后的强度修正继续由共享 Controller 统一发布，不由原生锁状态决定。
- `intensity` 是用户目标值，不是硬件确认值；Bridge 调用完成、Controller 接受动作或目标档位变化均不证明外设已执行。正常成功保持目标展示，明确失败后由共享 Controller 先修正强度和结果，再通过快照统一更新各入口，Android 不自行选择回滚值。
- 首次 `requesting → rejected / unavailable` 与已授权后的失权 / 提交失败都必须收敛。当前 Controller 已无有效输出授权时通道强度归零，不自动恢复旧输出；临时等待不按失败清零，旧请求失败不能覆盖后续有效操作。Device 拒绝原因不能一律压成“未连接”。
- coordinator 仅在开关开启、账号、开启代次及精确连接仍有效时分发原生控制。断连后立即拒绝原连接操作，重连使用新的 `connectionSessionId`；同账号、同连接下重新开启也须拒绝上一开启代次操作。
- `PlatformException`、`MissingPluginException`、非法返回值等由 Bridge 转换为 coordinator 可识别的命令失败，不能吞掉异常后按成功继续流程。原因区分权限拒绝、Activity 不可用、窗口操作失败、账号失效、参数非法和平台不支持，UI 映射为简短提示。
- `Future<void>` 成功完成只表示对应窗口命令执行完成，不表示硬件执行成功；平台拒绝或执行失败以异常结果通知 coordinator。权限检查失败不继续开启，显示 / 退后台失败进入关闭清理，不能将阶段设为 `on`。
- 清理失败或默认 5 秒超时后进入 `cleanupFailed`，立即关闭业务开关并拒绝控制操作；向用户提供“重试清理 / 重启 App / 暂不处理”，关闭提示等同暂不处理。成功清理或完整重启前不接受新开启，但不阻塞其他功能；账号退出的设备清理继续执行。
- 开启失败或授权取消时关闭并清理浮窗，清理完成后恢复关闭状态，不自动重试开启。用户返回 App 后再次退后台同样不恢复浮窗，需要重新点击开启。
- iOS 不展示此入口，不模拟悬浮窗口成功。账号退出时窗口清理失败也必须继续设备安全停止和断连。

<br>

### 9.5 应用与账号清理及验收

登录后通过 `activateSessionControl()` 建立当前账号的悬浮控制上下文；无遗留清理阻塞时初始为 `off`，同进程内仍有清理失败时保留 `cleanupFailed`。退出 / 切换账号时，`BleOutputSessionParticipant` 调用 `terminateSessionControl()`：先撤销账号代际，再关闭并清理浮窗，最后继续设备安全停止和断连。浮窗清理失败不能中断后续设备清理，也不能通过换账号绕过唯一窗口的清理阻塞。

重试使用原生仍持有的待清理窗口及其账号 / 开启代次，即使该账号已退出也只允许移除匹配的遗留视图，不恢复旧账号控制资格。Activity 重建继续使用应用级唯一管理对象及其失败状态；真正的进程重启重新初始化为 `off`，失败状态不写用户库或本地偏好。

普通返回 App 或原生“打开 App”均关闭窗口；系统设置返回只在 `awaitingSystemPermission` 继续此次用户手动开启的授权流程，返回未授权则回到 `off`，不重弹说明。`awaitingPermissionConfirmation` 的前台恢复只保持待确认，不自动跳转或开启。页面切换或销毁不控制窗口开关，应用级生命周期向 coordinator 转发事件。

验收覆盖：双向字段序列化与非法参数拒绝、ONE / MIO 产品和能力通道、显示前完整快照、附着后立即补同步及 `activating` 期间持续同步、重复开启抑制、开启与关闭串行、返回 App 关闭且退后台不恢复、手动重新开启、授权重复通知及取消、单产品 / 全部断连保留区块与禁用控制、连接中 / 断开中状态、重连替换身份且强度不恢复、账号退出以及平台缺失。档位状态以 Flutter 回传为准，旧账号和旧设备连接的操作不得产生设备输出。

启动补同步验收须分别延迟窗口显示回执和退后台回执，在两段等待期间触发产品连接、断开、会话替换及强度更新。附着前不调用同步；附着后首个补同步读取发送时最新投影，等待退后台时继续发送后续变化。已开始显示后入口产品断连、全部断连均保留区块并完成正常启动，不触发旧的断连取消规则；同步失败、窗口失效、账号变化或用户返回仍按既定关闭规则处理。

唯一性与代次验收还须覆盖：同对象连续开启、同代次重复显示、视图移除失败、旧代次显示 / 同步 / 隐藏 / 退后台晚到、旧点击及返回 App 操作晚到。断言任意时刻只有一套浮标 / 面板视图，同账号同连接下重新开启后旧消息仍被拒绝；只有当前代次可以交互，关闭确认前不能重新附着。

失效发现验收覆盖：后台无用户操作时撤销权限、预期视图被异常移除、窗口操作异常、默认 2 秒检查的启停与单任务约束、主动展开 / 收起和关闭不误报，以及旧代次失效事件不影响新浮窗。失效后本代次立即不可交互，清理失败进入恢复选择，不直接清零设备目标强度。

启动竞态验收覆盖：显示成功但尚未实际退后台、首次实际后台与命令结果分别先到、命令完成前已返回前台、完成后返回前台、未进入后台即超时，以及取消后后台 / 显示 / 命令结果晚到。只有完成条件均成立且未返回时进入 `on`，已取消代次不因迟到结果复活、不重发退后台请求。

连续点击验收覆盖：同通道快速双击只发一条操作、不排队补发；完成回执后再次点击从最新档位推进；其他通道及普通快照不提前解锁；拒绝且展示值未变也有回执；同步不等待 BLE 授权；失败 / 超时关闭而不重发；关闭、断连、重新开启后的旧回执不影响当前交互。

同步新鲜度验收须阻塞发送队列，在档位请求入队后更新另一个通道 / 产品，再放行强制响应；断言响应包含执行时的最新完整状态、不覆盖后来更新。另覆盖排队期间账号 / 开启代次结束，以及读取后因异步等待而需要重新读取投影的情况。

清理恢复验收覆盖：重试成功、重试失败及超时、重复点击合并、暂不处理及关闭提示、不选择任何操作、稍后从入口重新展示选择、切换账号 / Activity 重建不解除阻塞，以及完整进程重启后无残留浮窗且可手动重新开启。不得强制重试、强制重启或恢复旧窗口缓存。

<br>

### 9.6 接口数据模型

#### 9.6.1 悬浮控制状态模型 `BackgroundDeviceControlUiState`

`BackgroundDeviceControlUiState` 是 Controller 应用层的不可变状态模型，由 `BackgroundControlCoordinator` 更新，通过 `backgroundControlCoordinatorProvider` 发布。它表达全局悬浮控制的生命周期，供 Flutter 展示入口、权限等待和处理进度；本模型是 Flutter 内部状态，不直接序列化为 Android 桥接消息。

**字段与派生属性**

| 字段 / 属性 | 类型与语义 |
| --- | --- |
| `phase` | `BackgroundControlPhase`，唯一存储的阶段值，初始为 `off` |
| `isSwitchOn` | boolean，只在 `phase == on` 时为 true |
| `needsPermissionExplanation` | boolean，只在 `phase == awaitingPermissionConfirmation` 时为 true；UI 宿主还须校验展示请求未消费，不能仅凭 true 重复弹窗 |
| `awaitingOverlayGrant` | boolean，只在 `phase == awaitingSystemPermission` 时为 true，表示正在打开系统设置或等待返回查询授权结果 |
| `isPermissionPending` | boolean，上述两个权限阶段任一为 true，用于入口卡片统一展示等待授权并防止重复开启 |
| `isBusy` | boolean，在 `activating` 或 `closing` 时为 true，用于展示进度和抑制重复操作 |
| `hasCleanupFailure` | boolean，只在 `phase == cleanupFailed` 时为 true；显示可关闭的恢复选择，不展示无限进度，禁止重新开启但允许用户重试清理 |

```dart
enum BackgroundControlPhase {
  off,
  awaitingPermissionConfirmation,
  awaitingSystemPermission,
  activating,
  on,
  closing,
  cleanupFailed,
}

class BackgroundDeviceControlUiState {
  const BackgroundDeviceControlUiState({
    this.phase = BackgroundControlPhase.off,
  });

  final BackgroundControlPhase phase;

  bool get isSwitchOn => phase == BackgroundControlPhase.on;
  bool get needsPermissionExplanation =>
      phase == BackgroundControlPhase.awaitingPermissionConfirmation;
  bool get awaitingOverlayGrant =>
      phase == BackgroundControlPhase.awaitingSystemPermission;
  bool get isPermissionPending =>
      needsPermissionExplanation || awaitingOverlayGrant;
  bool get isBusy =>
      phase == BackgroundControlPhase.activating ||
      phase == BackgroundControlPhase.closing;
  bool get hasCleanupFailure =>
      phase == BackgroundControlPhase.cleanupFailed;
}
```

说明确认与等待系统授权是两个独立阶段，`isPermissionPending` 仅用于统一展示等待，不作为弹出说明或查询系统授权的触发条件。说明请求按账号及开启代次只消费一次，确认后同步进入系统授权阶段再打开设置，防止恢复前台时重复展示。派生属性只读，消费者不能独立设置开关或等待状态。

**消费方与数据边界**

| 消费方 | 使用方式 |
| --- | --- |
| `ControllerProductPage` | 将全局阶段与本产品连接状态归约成入口卡片展示数据；未连接提示由本产品事实决定 |
| 权限 UI 展示宿主 | 仅在说明确认阶段领取一次展示请求，回传带账号 / 开启代次的确认 / 取消；系统授权阶段不弹说明，宿主实际销毁时通知取消仍绑定的权限流程 |
| Resonance 中的悬浮入口（如提供） | 订阅同一份全局阶段；预设选择、强度和输出结果通过共享产品控制接口消费 |
| Android 悬浮窗 | 接收 9.1 的产品快照和窗口命令，不直接读取此 Flutter 状态模型 |

本模型不包含产品预设、通道强度、设备连接事实或输出授权结果；这些数据由产品控制状态与 2.16 产品投影提供。账号 lease、开启代次、待授权产品及精确连接信息、退后台请求及实际后台 / 随后返回事实、桥接订阅和在途任务属于 coordinator 的内部流程数据，不作为 UI 可写字段暴露。错误提示由 coordinator 发布展示反馈，不把错误文案或系统权限是否已授予作为开关真值。

**生命周期约束**

- 冷启动或无遗留清理阻塞时登录初始为 `off`，只有用户主动开启并成功完成窗口显示及退后台流程后进入 `on`。
- 普通返回 App、点击“打开 App”或用户关闭时，先进入 `closing` 并立即使 `isSwitchOn` 为 false，完成浮窗清理后回到 `off`；设备强度保持，之后退后台不自动恢复。
- 授权取消、开启失败或账号终止均清除等待授权状态；清理完成后为 `off`。重新开启须由用户发起，不能由状态订阅或页面重建自动触发。
- 说明确认仅在 `awaitingPermissionConfirmation` 且账号 / 开启代次匹配时有效；进入 `awaitingSystemPermission` 后的重复确认或弹窗关闭回调被忽略。设置调用失败或返回未授权进入 `off`，不得因仍未授权再次自动进入说明确认阶段。
- 权限说明宿主在上述任一权限等待阶段实际销毁，且通知匹配本次账号 / 开启代次时，取消开启并回到 `off`，两个权限派生属性均为 false；迟到的确认、设置返回及授权查询结果不得改变此结论。普通页面卸载和确认后的弹窗关闭不触发此规则。
- 清理失败 / 超时进入 `cleanupFailed`，`isSwitchOn`、`isBusy` 均为 false，用户可重试、重启或暂不处理；手动重试进入 `closing`，成功后进入 `off`，失败则返回 `cleanupFailed`。
- 状态只存内存。页面创建、销毁、Activity 重建、消费者变化或同进程切换账号均不解除遗留清理阻塞；其他账号数据仍正常切换，清理只持有原生遗留视图的身份。完整进程重启后以 `off` 初始化，不恢复失败标记或原生窗口。
- 验收覆盖所有阶段的派生属性一致性、双入口同步、权限等待防重复开启、返回 App 关闭、手动重新开启，以及账号变化后的状态清除。

<br>

#### 9.6.2 产品区块模型 `BackgroundControlProduct`

`BackgroundControlProduct` 是 Controller 应用层的不可变产品展示模型，可表达已连接、未连接及连接过渡状态。由 `backgroundControlProductsProvider` 组合产品连接视图、Device 公开事实和对应 Controller 状态生成；coordinator 按本次窗口成员集合选取条目，包装为 9.1 的产品快照传给 Android。

| 字段 | 类型 / 来源 | 语义与约束 |
| --- | --- | --- |
| `productId` | `OmaoProductId`，来自受支持产品配置；在线目标须与 Device 确认产品一致 | 标识 ONE / MIO；桥接使用稳定值 `omao_one` / `omao_mio`，不能根据名称或卡片入口猜测设备产品 |
| `displayName` | 非空字符串，产品展示配置 | 区块标题，只用于展示，不作为设备身份或控制路由 |
| `connectionStatus` | `DeviceConnectionStatus`，来自本产品 Controller 连接视图 | `disconnected`、`connecting`、`disconnecting`、`connected`；前三种均禁用控制，不能仅凭旧 runtime 或旧强度推断在线 |
| `logicalDeviceId` | 可空字符串，来自当前 Device runtime | 已连接时标识当前逻辑设备，非已连接状态为空，不保留旧目标 |
| `connectionSessionId` | 可空正整数，来自同一 Device runtime | 与 `logicalDeviceId` 成对存在并组成当前精确连接身份；非已连接状态为空，所有有效控制均须匹配当前会话 |
| `canControl` | boolean，由目标及能力可用性归约 | 表示设备具备发起操作的前置条件，不代表输出已授权或提交成功 |
| `disabledReason` | 可空类型化不可用原因，来自连接视图、Device 目标、上下文及状态关联结果 | `canControl == true` 时为空，为 false 时必须说明原因；覆盖连接未就绪、上下文加载 / 失败、目标暂不可用、产品冲突及控制状态尚未对齐等情况 |
| `channels` | 不可变 `List<BackgroundControlChannel>` | 仅在已连接且能力确认后提供已确认支持的通道，ONE 按摇摆、震动排列，MIO 仅震动；非已连接或能力无法确认时固定为空，区块只展示连接状态及不可用原因，不显示通道按键 |

**身份与可用性规则**

- 同一条目的产品、设备和会话必须来自一致的当前连接事实；不能将 ONE 预设状态或旧连接强度拼接到 MIO / 新连接条目。
- 候选按统一产品展示顺序排列，包含受支持产品的当前连接状态；coordinator 首帧仅选择已连接产品，开始显示后只增加本次成员，不因断连删除。离线条目用于展示连接状态，不能以历史 binding 或上次窗口缓存补齐在线资格。
- 已展示产品断连、连接中或断开中均保留原尺寸区块，`canControl == false`、控制身份均为空且 `channels` 为空；只显示产品标题和连接状态，不保留旧通道、旧档位或禁用按钮。重连后在原区块关联新精确会话，能力确认后才恢复对应按键，不恢复旧输出。
- 仍连接但上下文加载、目标暂不可用时保留区块并展示原因；不可操作不等于已断连。只有已连接、当前精确身份有效且能力 / 目标满足条件时，`canControl` 才可为 true。
- `canControl` 不检查其他来源 owner 身份来预测仲裁。控制申请被拒绝属于通道的 `controlStatus` / `controlReason`，不能直接改写为产品未连接或永久不可操作。
- 模型不包含 target、grant、申请句柄、播放器、Repository 或可写控制对象；产品列表及通道列表只读，语义相同的数据不产生额外窗口同步。

<br>

#### 9.6.3 通道展示模型 `BackgroundControlChannel`

`BackgroundControlChannel` 是产品区块内部的不可变通道展示模型。它组合当前通道强度、档位和对应设备的预设控制结果，用于 Flutter / Android 一致展示；预设波形、播放时序和输出授权仍由 Controller / Device 管理。

| 字段 | 类型 / 来源 | 语义与约束 |
| --- | --- | --- |
| `channel` | `WaveformChannel`，来自已确认设备能力 | `swing` 或 `vibration`；同一产品内不重复，MIO 不包含 `swing` |
| `intensity` | 0–100 整数，来自该产品当前连接会话的共享 Controller 目标强度 | 用户当前设定值，操作后立即更新并同步展示，不等待异步授权；不作为外设已执行的遥测证明，失败时读取共享状态修正后的值，不使用旧 session 缓存 |
| `level` | `BackgroundStrengthLevel`，由 `intensity` 派生 | `off` / `weak` / `medium` / `strong`；只读派生，不与强度分别维护 |
| `controlStatus` | `PresetControlStatus`，从该精确 target 的共享 `PresetControlState` 投影 | `idle`、`requesting`、`granted`、`preempted`、`rejected`、`unavailable`，分别表示未请求、等待授权、已授权、失权、申请拒绝和控制不可用 |
| `controlReason` | 可空类型化控制原因，来自 Controller / Device 的公开结果 | 携带授权拒绝、授权撤销或提交失败原因；等待及正常授权不附带过期错误，不暴露原始异常或底层句柄 |

**强度、档位与控制结果**

| Controller 强度 | 展示档位 | 用户点击档位时的目标强度 |
| --- | --- | --- |
| `0` | `off`（关） | `0` |
| `1–33` | `weak`（弱） | `33` |
| `34–66` | `medium`（中） | `66` |
| `67–100` | `strong`（强） | `100` |

- ONE 的摇摆和震动分别投影本通道强度；MIO 只投影单路震动。选中预设由产品控制状态维护，本模型不传递完整波形、槽位、关键帧或播放器。
- 非已连接产品没有可关联的当前控制会话，产品模型的 `channels` 为空，不创建零强度或 `unavailable` 的通道占位，也不显示禁用按钮。已连接但能力无法确认时同样不创建通道条目；实际断连后的强度清零、停止生产及授权清理由共享 Controller / Device 负责。
- 同一设备的多个通道共享该精确 target 的预设授权结果，将结果放入各通道用于展示不代表每个通道独立申请或持有 grant。
- `requesting` 记录后台等待，目标强度与档位已立即展示；正常短暂等待不强制显示进度，等待明显变长时再提示。`granted` 表示 Device 已授权，不能宣称外设已实际动作。
- 原生同通道同步禁用是 9.3.3 的短暂交互状态，不由 `controlStatus` 派生；Flutter 目标状态同步完成即可恢复点击，不必等待授权完成。
- 明确失权、拒绝或提交失败时，投影读取共享 Controller 已修正的目标强度及原因；首次申请被拒绝也必须完成这一收敛。投影和原生 UI 不根据失败自行猜测回滚强度，不把尚未收敛的旧目标值称为“实际状态”。
- `disabledReason` 回答“当前产品为什么不具备操作前置条件”，`controlReason` 回答“控制申请或输出为什么失败”。两者分开表达，不将剧情独占等输出拒绝转换为“当前产品未连接”。
- 桥接将枚举转换为稳定字符串、原因转换为类型化原因码；`controlStatus` / `controlReason` 不携带 grant 或其他业务来源的内部状态。Android 按快照展示，不自行取得授权或修改 Controller 状态。

**组合与验收**

```text
List<BackgroundControlProduct>
  ├─ ONE：产品身份 + 连接状态 + 可空精确连接 + 可用性
  │        └─ channels：swing、vibration
  └─ MIO：产品身份 + 连接状态 + 可空精确连接 + 可用性
           └─ channels：vibration
```

两个模型都属于只读内存投影，不保存连接事实、不持久化，也不增加数据库表或迁移。验收覆盖产品与通道集合、强度边界映射、连接状态与可空身份一致性、上下文加载及暂不可用、授权等待 / 拒绝 / 失权 / 输出失败，以及断连保留已展示区块、重连不恢复旧强度和列表不可变性。

交互一致性验收须覆盖：授权结果尚未返回时各入口已展示同一目标强度；正常成功不额外阻塞档位反馈；首次申请被拒绝且无有效授权时共享强度归零；失权 / 提交失败由共享状态纠正后统一同步；临时等待不误清零，旧失败不回滚后续有效操作，任何入口都不自行推测硬件“实际强度”。

<br>

#### 9.6.4 窗口快照 `BackgroundControlSnapshot`

`BackgroundControlSnapshot` 是 Flutter 发送给 Android 的完整窗口展示数据。coordinator 在显示或同步任务实际执行发送时，校验预期账号和开启代次，读取最新 `backgroundControlProductsProvider`，按本次窗口成员集合选出条目并组合为不可变快照，交给 Bridge 序列化；Android 先校验代次，再根据快照整体更新唯一浮窗。成员集合仅保存产品标识，条目的连接状态及控制字段每次都来自最新投影。

| 字段 | 类型 / 来源 | 语义与约束 |
| --- | --- | --- |
| `sessionGeneration` | 整数，来自当前有效账号 `SessionLease` | 原生校验账号代际，失效代际的显示和同步请求被拒绝；不传递 lease 对象 |
| `activationGeneration` | 正整数，来自 coordinator 的开启代次 | 同一账号内每次新的手动开启递增，不因对象复用而复用旧值；同步只接受当前有效代次 |
| `products` | 不可变 `List<BackgroundControlProduct>`，由 coordinator 按本次成员集合选择 2.16 投影条目 | 首帧包含全部当前已连接、受支持产品；此后补入新增连接，已展示产品断连保留条目并更新状态，使用统一产品顺序，不按入口裁剪 |

**构造与传输约束**

- `showFloatingWindow` 和 `syncFloatingUi` 使用相同快照模型。快照完整替换展示数据，不依赖原生将零散字段与旧缓存拼接；显示首帧就包含本次产品、通道、强度和可用性。
- 条目的 `channels` 为空是有效状态，表示不展示通道按键，不表示删除产品区块。Android 应清除该区块此前的通道视图及点击动作，保留原尺寸区块、标题和连接状态 / 不可用原因，不能沿用旧按钮或按产品类型补齐占位按钮。
- 显示前 `products` 必须非空且由当前已连接产品初始化；显示请求发出后成员只增不减。部分或全部产品断开时仍发送本次成员的完整列表，更新连接状态、清空无效身份并禁用控制，不以空列表代表全部断连。窗口关闭后清空成员，下一次开启不带入此前离线区块。
- 显示请求在途时只记录变化，附着成功后立即补发最新完整快照，再请求退后台；此后 `activating` / `on` 同样持续同步。首帧发出后的连接、断开和强度变化均由最新投影补齐，不因进入 `on` 才开始监听或同步。
- 快照在构造后不可修改，序列化不能保留可变业务对象引用。产品、通道、档位和控制结果须匹配各自的精确连接会话，账号变化后重新构造。
- 快照构造发生在发送任务出队并完成前置等待之后，不在点击或任务入队时冻结。读取投影到发出 Bridge 调用之间不引入异步等待；若必须等待，发送前重新校验并读取。不可变性保证本次传输内容稳定，不代表允许排队发送过时内容。
- 快照不包含悬浮控制阶段、入口卡片文案、操作回调、grant、波形内容或原生视图引用。原生只负责展示和发送用户操作，不能将快照当作输出授权。
- Bridge 将产品、通道、档位和控制状态枚举转换为稳定字符串，将类型化原因转换为原因码；字段缺失、非法枚举、越界强度或强度与档位不一致时拒绝消息。
- 窗口命令串行执行；快照包含账号代际、开启代次及产品数据，全局只有一个可复用浮窗对象。关闭后清空展示缓存，用户重新开启使用新代次和新的完整快照；旧快照不能更新或重新显示当前浮窗。

验收覆盖首帧数据完整、附着后立即补同步、`activating` 期间持续同步、双产品排序、部分 / 全部断连保留区块、重连替换精确会话、连接状态与可空身份一致性、不可变列表、序列化字段校验，以及同对象重新开启时代次递增、旧快照拒绝和原生缓存清除。

<br>

#### 9.6.5 原生操作模型 `BackgroundControlNativeAction`

`BackgroundControlNativeAction` 是 Bridge 向 coordinator 发布的不可变原生事件模型。采用互斥的强类型分支表达档位操作、返回 App、权限通知、窗口失效和应用前后台事实，每个分支只携带本事件所需的数据；不使用一组可任意组合的 nullable 字段表示所有事件。

| 分支 | 原生方法 | 数据与处理语义 |
| --- | --- | --- |
| `channelLevel` | `onChannelLevelChanged` | 携带下表全部控制字段；coordinator 处理目标强度后入队强制响应任务，实际发送时读取最新投影，应用快照后才完成本次回执；原生期间禁用同通道，不等待 BLE 授权 |
| `openApp` | `onOpenAppFromFloating` | 携带 `sessionGeneration`、`activationGeneration`；原生在拉起 App 前校验，Flutter 再次校验后与应用恢复事件归并，关闭并清理浮窗，保留设备强度 |
| `overlayPermissionGranted` | `onOverlayPermissionGranted` | 无设备或通道字段；只在 `awaitingSystemPermission` 重新查询，不直接代表授权成功，说明确认阶段不消费为开启或重弹请求 |
| `windowInvalidated` | `onFloatingWindowInvalidated` | 携带 `sessionGeneration`、`activationGeneration`、`reason`；`reason` 为 `BackgroundControlWindowInvalidationReason`，稳定值为 `permissionRevoked` / `windowDetached` / `windowOperationFailed`，匹配代次立即禁止交互并关闭清理 |
| `hostVisibilityChanged` | `onFloatingHostVisibilityChanged` | 携带 `sessionGeneration`、`activationGeneration`、`visibility`；`visibility` 为 `BackgroundControlHostVisibility`，稳定值为 `background` / `foreground`，表达应用整体真实状态，不表示退后台请求本身 |

`channelLevel` 分支字段如下：

| 字段 | Flutter 类型 | 语义与约束 |
| --- | --- | --- |
| `sessionGeneration` | `int` | 产生操作时的账号代际，必须匹配当前有效账号 |
| `activationGeneration` | 正整数 | 产生操作时的开启代次，必须匹配当前有效开启；相同账号和连接也不能接受上一代操作 |
| `productId` | `OmaoProductId` | 目标产品，必须与当前精确设备连接及面板区块一致 |
| `logicalDeviceId` | 非空 `String` | 用户操作对应的逻辑设备 |
| `connectionSessionId` | 正整数 | 用户操作对应的设备连接会话，重连后旧值不能使用 |
| `channel` | `WaveformChannel` | 只能操作当前产品已确认支持且正在展示的通道 |
| `intensity` | `int` | 本次目标强度，限定为 `0 / 33 / 66 / 100`；目标值为 0 也必须通过同一身份校验 |

- 原生在点击时捕获账号、开启代次、产品及连接身份；Bridge 只做字段解码和结构校验，coordinator 在分发前重新复核实时状态，二者不能从复用对象读取最新代次或连接来覆盖消息中的值。
- 账号失效、开启代次不匹配、开关关闭、产品不在本次成员集合、连接状态非 `connected`、精确连接替换、通道不支持或参数非法时不分发控制。离线展示模型可无连接身份，档位操作则必须携带非空当前身份；保留区块不能使旧回调重新有效。权限通知只在 `awaitingSystemPermission` 触发复核，其他阶段不恢复开启或展示说明。
- 事件只表达用户操作或系统通知，不携带输出 grant，也不表示设备已接受或实际执行。Controller / Device 的结果经产品投影和窗口快照返回。
- 模型不保存原生 Activity、视图或 MethodChannel 引用，不写数据库、不重放已处理的档位操作。重复授权通知由 coordinator 按阶段合并，原生返回 App 与应用恢复事件不会重复开启或恢复浮窗。
- `channelLevel` 的调用上下文由 Bridge 关联异步处理和完成回执，不作为操作模型字段。原生每通道只保留一个在途调用，普通事件流通知不能替代这次请求的同步完成确认。
- 窗口失效、前后台事实的身份在原生观察时捕获，旧代次事件直接丢弃。主动窗口替换不生成失效事件，事件订阅不启动第二份检查任务。窗口失效在 `activating` 阶段也生效；观察到后台后返回前台时，即使退后台方法未完成，也立即取消开启。

验收覆盖各分支必填字段、非法字段拒绝、稳定枚举转换、旧账号 / 旧连接拒绝、旧开启代次拒绝、关闭期间拒绝档位操作、旧返回 App 操作不拉起应用、权限通知的阶段处理，以及窗口失效原因、前后台事件顺序与启动取消后的迟到结果处理。

<br>

#### 9.6.6 入口卡片展示模型 `BackgroundControlCardViewModel`

`BackgroundControlCardViewModel` 是 Flutter UI 层的不可变展示模型。由 `ControllerProductPage` 组合本产品连接 / 可用性与全局 `BackgroundDeviceControlUiState` 生成，传给 `ControllerBackgroundControlCard`。它不序列化给 Android，也不作为另一份全局开关状态保存。

| 字段 | 类型 / 来源 | 语义与约束 |
| --- | --- | --- |
| `cardId` | 稳定 `String`，由父级显式指定 | `one` / `mio`，用于 Key、无障碍和测试标识；不用于解析产品、设备或控制目标 |
| `viewState` | `BackgroundControlCardViewState` | `off`、`on`、`awaitingPermission`、`activating`、`closing`、`unavailable` 中的一种，是唯一的展示阶段值 |
| `statusText` | 非空 `String`，由父级映射展示文案 | 当前说明、处理中或不可用原因；全局清理失败优先展示恢复提示，无该失败且本产品未连接时显示“当前产品未连接”，不包含底层异常 |

开关状态、处理中及可交互性由 `viewState` 派生：`on` 时开关为开启，`activating` / `closing` 展示进度，只有 `off` / `on` 可触发切换；`unavailable` 只允许说明区域提示原因。卡片的 `awaitingPermission` 合并全局两个权限阶段用于展示，不能作为弹出说明的依据；确认 / 取消由应用级权限 UI 处理。帮助入口在各阶段均可用。

**父级归约规则**

| 本产品事实与全局阶段 | 卡片展示 |
| --- | --- |
| 全局 `cleanupFailed`，任意产品连接状态 | 优先展示 `unavailable` 和“悬浮窗清理失败”；点击说明区域提供重试 / 重启 / 暂不处理，不产生开启请求 |
| 本产品未连接，且无全局清理失败 | `unavailable`，提示“当前产品未连接”；即使其他产品已开启也不显示为本产品可切换 |
| 本产品已连接，全局 `awaitingPermissionConfirmation` 或 `awaitingSystemPermission` | 统一映射为卡片 `awaitingPermission`，文案区分等待确认与等待系统授权，不触发说明弹窗 |
| 本产品已连接，全局开启中 / 关闭中 | 展示相应阶段，抑制重复切换 |
| 本产品已连接，全局已开启 | `on`；即使设备输出暂不可用，也允许用户关闭全局浮窗 |
| 本产品已连接，全局关闭且具备开启前置条件 | `off`，允许提交开启请求，由 coordinator 再次校验 |
| 本产品已连接，全局关闭但目标或能力暂不可用 | `unavailable`，展示具体原因，不误报未连接、不预测其他 owner 的仲裁结果 |

- 模型只包含展示值，`onSwitchTap`、`onUnavailableTap`、`onHelpTap` 由父级单独传入，不作为模型字段、桥接数据或持久化内容。
- 清理失败的恢复选择由应用级 UI 宿主展示，卡片的 `onUnavailableTap` 可在用户暂不处理后重新打开选择；无需设备已连接，不把恢复操作绑定到失效账号的控制权限。
- 产品、设备连接和全局阶段均以各自事实来源为准；卡片模型不持有 grant、窗口控制对象或账号 lease，不生成原生控制操作。
- 点击后不先行修改 `viewState`。父级根据 coordinator 返回状态重新归约；重建、主题变化、页面切换和模型重新生成都不产生权限或窗口副作用。
- 系统权限已授予不直接映射为 `on`；返回 App 清理浮窗后，全局回到 `off`，卡片按本产品可用性显示关闭或不可用。重新退后台不会由模型触发恢复。

验收覆盖全部展示状态、归约优先级、ONE / MIO 独立不可用提示与全局开关同步、暂不可用时仍可关闭已开启浮窗，以及回调边界、状态只读和重建无副作用。

<br>
<br>
