# Resonance 共鸣模块

Resonance 负责媒体播放、音频时间线、全局共鸣模式和强度意图；不直接管理 BLE。

播放器不保存或要求“选中设备”。是否可控制由 Device runtime catalog 中全部 ready 且可输出的设备决定；UI 模式为 `off`、`resonance`、`preset`、`story`，不从某一台设备的 owner 反推。输出授权仍通过 Device 的逐设备 grant 接口完成；不新增全局多设备协调器，Resonance 自己的既有输出组件维护当前 target → grant 集合，并把时间线帧 fan-out 至全部可用设备。

媒体、合集、字幕、信号文件和导入仍由 Resonance Repository 与用户存储管理，和设备输出授权相互独立。

## 导入事务基础能力

`ImportArtifactInventory` 和 `ImportTargetOccupancy` 为本次导入清理方案提供批次状态和目标占用记录。共享占用表由业务 isolate 统一持有，仅协调接入方的规范化确切路径；记录、路径和占用票据均不授予文件删除权限。

初始导入的文件准备及共享资源复制现已接入 `ImportPreparationArtifacts`：排他写入的已关闭本项产物可在准备失败时按句柄清理；未确认的移动和原生产物仅登记为 candidate。导入回滚已接入纯数据库适配及局部后台任务协调。尚未入库的产物只有引用和文件身份可确认时才回收；已入库再回滚的产物因外部消费者使用状态未知暂时保留，用户已接受该范围。异步 writer 的 Android/iOS 平台验证待完成。

`ImportTransactionRepository` 是独立的数据库操作合同：批量写入媒体及配套资源、读取原始文件引用、按媒体路径核对已写入条目、原子替换引用和纯数据库删除。实现不执行文件复制或删除；返回的旧引用不构成磁盘删除授权。写入使用捕获的用户数据库写入协调器，只有事务体失败且确认回滚后才将忙锁错误交给协调器重试；开始或提交等结果无法确认的错误按结果不明处理。

`ImportCleanupDatabase` 是导入清理的数据库合同，按捕获的 entry 与媒体路径核对绑定，在同一用户写入协调器及事务内删除并核验条目和关联；提交确认、未确认和结果不明分别返回。引用快照包含所有相关原始路径字段，失败时不返回部分结果。这些结果不授予文件删除权限。

`ImportLocalCleanupContext` 提供本批次的同步使用准入、封闭和待核对状态；`ImportSignalPublisher` 将信号引用发布至与清理相同的用户写入协调器，并在每次执行或重试时检查准入。上下文、发布器和回滚适配同时校验捕获存储实例与协调器身份；发布结果不明会阻止待回收放行。上述能力已接入导入后台信号和回滚入口，本身不直接删除文件。

`AudioAnalysisService.analyzeAndSaveForImport` 在原分析与校验后调用本次传入的保存回调；`ImportSignalFileSaver` 复用本批排他写入并返回实际路径。共享的 `analyzeAndSave` 维持固定路径和覆盖行为；导入后台已切换到新入口。

`ImportSpaceLedger` 是未接入既有导入入口的进程内阶段预算账本；通过 `ImportStageSpaceBudget` 绑定批次、阶段和卷目录。算术按 64 位非负范围检查，预留同时检查卷和共享池，写入后刷新容量再扣减，释放前调用者须确认写入任务已经退出。Android/iOS 探测实际目录的文件系统身份和可用量；当前移动端无法证明不同文件系统间的容量关系时拒绝准入。一个进程内的导入写入者须共享同一账本实例。

`AnchoredArtifactBackend` 为每个媒体项及每次操作分配专属目录，并通过锚定句柄排他创建和回收文件；写入未退出或对象身份不确定时保留产物。分配后预算初始化失败时立即尝试清理，清理失败保留句柄供重试；结束的项目 ID 不会在同一后端实例中重新分配。该后端尚未替换现有导入入口。

`ImportArtifactStage` 将上述后端与阶段票据绑定：每个写入块先核对操作目录所在卷并原子占用余额，写入后刷新容量、扣减预算；取消时阻止新分配、并行请求在途写入退出，再清理未提交产物和空的单项目录。清理或容量复查失败会保留待处理状态，允许重试；已确认提交的产物不按失败产物删除。

[导入失败文件与孤儿文件清理方案](../Resonance导入失败文件与孤儿文件清理方案.md) 已接入导入失败清理及初始化孤儿扫描；扫描只在用户根首次安全初始化、引用和身份可确认时尝试，不能保证每次启动都清理。

## 输出授权范围与生命周期

- Resonance 是一个业务 owner。用户明确启动同步/播放时，输出组件读取当前全部 `ready && outputAvailable` 的设备 session，对每个 target 分别申请 `DeviceOutputOwner.resonance`，并只向申请成功的 grant 输出。Device 仍逐 target 执行 Policy；不存在跨设备 grant、批量原子提交或对被拒绝 target 的降级直写。
- 输出组件以 `Map<DeviceSignalControlTarget, DeviceOutputGrant>` 持有自己的授权。设备进入当前 ready 集合时可加入该 map；离开集合、业务结束或切换到 `preset` / `story` 时，逐个停止其生产者并 `releaseOutput`。ONE 和 MIO 只是在其各自 Profile 下编码不同的逻辑帧，二者必须覆盖同一业务 session 集合，不能因产品不同形成不同的授权范围。
- Resonance 的正强度只能由可见的用户启动/调整动作建立。进入页面、恢复路由、Provider 重建、重新连接、模式对账、读取缓存的 timeline/强度或其他业务释放授权，均只能保持关闭，不得自行申请新 grant 或把缓存正值重新发送。用户未显式启动的设备/通道必须保持 `0`。
- 任一 grant 收到 `transitioning`、`revoked`、`unavailable`，或提交返回拒绝时，立即删除该 map 项、停止该 target 的发送器和播放登记，并丢弃缓存的输出绑定；以后不得因同一轮 reconcile 自动恢复。需要再次输出时，必须由新的明确用户动作重新以当前全部 session 申请。这样授权交接或安全停止后返回业务页面不会重新打开外设。
