# Flutter测试清单-Controller

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>

<br>


## 二、产品逻辑测试

### 2.1 业务场景-常用配置

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot.save-persists` | 设置后再移出槽位时，保留槽位的页码、序号和波形 id 正确持久化并重新编号 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.favorite-slot.remove-compacts-page-and-keeps-other-channel` | 移除某频道页内的中间槽位后，后续槽位前移压缩；另一频道的槽位完全不变 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.reorder-persists-page-order` | Repository 页内重排后，波形 id 与位置顺序可完整持久化读回 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.reorder-page-preserves-other-pages-through-channel-plan` | Repository 将页内重排转换为该频道的完整 `FavoriteSlotPlan` 后，目标页按新顺序写入，其他页槽位不得丢失或改写。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.replace-channel-rejects-cross-channel-plan-without-writing` | Repository 交给共享执行器的计划若含目标频道之外的槽位，必须在写入前拒绝，原频道布局保持不变。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-persists-changed-plans-and-durable-outbox` | 编辑保存入口在同一事务内提交双频道最终计划、槽位快照、递增 revision 与 durable outbox；提交返回后两频道均可立即读取。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-no-logical-change-does-not-increment-revision-or-requeue` | 提交与数据库逻辑布局相同的计划不得重写槽位、递增 revision 或创建新的 outbox。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-accepts-unchanged-bundled-official-slots` | bundled Authority 的官方默认槽位原样提交时，事务必须按官方 Authority 内容规则复核；不得因历史官方关键帧首点非零而误判为不可引用。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-final-validation-failure-rolls-back-all-channels` | 双频道提交中任一频道最终复核失败时，另一频道的槽位和两边同步状态都不得留下部分提交。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-rechecks-waveform-content-inside-transaction` | 打开编辑页后目标波形的关键帧被删坏时，保存事务必须重新执行内容校验，拒绝引用该波形且保留原槽位/同步状态。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-clears-only-changed-channel-remote-pending` | 本地保存成功时只清除发生逻辑变更频道的远端 pending；另一频道的 deferred remote snapshot 必须完整保留。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.commit-storage-failure-rolls-back-slots-and-outbox` | 槽位实际写入在第二频道失败时，事务必须回滚两个频道的槽位和本次应产生的 outbox/sync state。 | Repository + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.config.remote-custom-response-persists-slots-and-waveform` | 无本地同名项的有效远端自定义配置，写入自定义波形、关键帧和常用槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-existing-custom-keeps-local-content` | 远端自定义项与本地同名时复用本地行，不以远端关键帧覆盖本地内容 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-invalid-response-keeps-local-config` | 业务失败或结构无效的远程响应返回失败且不得改写原有本地波形、槽位 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-empty-response-is-rejected-with-local-config-kept` | 远端返回空频道响应时必须判为失败；不得创建空名称 marker 或清空本地槽位。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.remote-codec-rejects-empty-channel-response` | 协议解码层拒绝没有任何非空槽位的远端频道响应，阻止其进入远端应用事务。 | Codec / Domain | ✅ | `test/features/controller/data/controller_waveform_config_codec_test.dart` |
| `controller.config.remote-codec-rejects-overlong-channel-response` | 远端频道槽位数超过 12 时，协议解码层整体拒绝；不得静默截断第 13 项及之后的数据。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-explicit-twelve-empty-slots` | 协议解码层拒绝显式提供完整 12 个空槽位的远端频道响应，语义与空数组相同。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-mixed-waveform-keys` | 同一远端频道的非空槽位部分携带 `waveformKey`、部分缺失时，协议解码层整体拒绝，不进入名称兼容或写库流程。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-invalid-timestamp` | `createdAt` 或 `updatedAt` 存在但不能解析为时间时，协议解码层整体拒绝该频道响应。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-codec-rejects-invalid-kind` | 非空远端槽位的 `kind` 既不是 `official` 也不是 `custom` 时，协议解码层整体拒绝该频道响应。 | Codec / Domain | ✅ | 同上 |
| `controller.config.remote-explicit-twelve-empty-slots-is-rejected` | 远端显式返回完整 12 个空槽位时，与空数组同样判为无效；本地波形、槽位和待处理状态保持不变。 | Codec + Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_waveform_config_codec_test.dart`、`test/features/controller/data/controller_repository_test.dart` |
| `controller.config.use-cloud.empty-channel-shows-sync-failure` | 用户在更新弹窗选择“使用自定义记录”后，若重新拉取到整频道全空响应，必须保留本地配置、记录失败，并展示现有“配置同步失败”提示。 | Widget + fake API + 内存 Drift | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.favorite-slot.save-persists-config-changes.swing` | 摇摆与震动配置页保存后，新增槽位的波形、页码与位置和草稿修改一致 | Widget + 内存 Drift + fake API | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.save-persists-config-changes.vibration` | 摇摆与震动配置页保存后，新增槽位的波形、页码与位置和草稿修改一致 | Widget + 内存 Drift + fake API | ✅ | 同上 |
| `controller.favorite-slot.replace-channels.rolls-back-on-second-channel-failure` | 双频道替换事务中，若震动频道写入失败，已开始替换的摇摆频道也必须回滚；两个频道原槽位均保持完整，不能留下半保存状态。 | Repository + 内存 Drift + SQLite failure trigger | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.favorite-slot.save-both-channels.enqueues-and-uploads-each-latest-snapshot` | 双标签页保存成功后，摇摆、震动都必须各自产生最新 revision/outbox，并分别向对应保存接口发送包含该频道最新槽位的 payload；任一 POST 失败仅保留该频道的 outbox。 | Widget + recording fake API + 内存 Drift | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.save-unchanged.does-not-upload-or-requeue` | 用户直接保存未修改草稿时，不得重写槽位、创建 outbox 或发起远端 POST。 | Widget + recording fake API + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.save-unchanged-bundled-official-layout-succeeds` | 初始化后的 bundled 官方默认双频道布局不作任何修改直接保存时，页面必须成功完成真实 Repository 事务；官方波形不得被最终复核误判为不可引用。 | Widget + Repository + 内存 Drift + fake API | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-original-config.swing` | 摇摆与震动配置页取消后，数据库槽位保持修改前的波形、页码与位置 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-original-config.vibration` | 摇摆与震动配置页取消后，数据库槽位保持修改前的波形、页码与位置 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.swing` | 摇摆与震动配置页取消时只丢弃槽位草稿，不回滚其中完成的自定义波形新建或编辑 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot.cancel-keeps-custom-waveform-create-and-edit.vibration` | 摇摆与震动配置页取消时只丢弃槽位草稿，不回滚其中完成的自定义波形新建或编辑 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-remove-from-favorites.swing` | 摇摆与震动中正在播放的自定义波形不可从常用槽位移除；页面经 Registry 即时提示错误后保存，持久化槽位保持不变 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-remove-from-favorites.vibration` | 摇摆与震动中正在播放的自定义波形不可从常用槽位移除；页面经 Registry 即时提示错误后保存，持久化槽位保持不变 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.save-blocks-removal-registered-after-draft.swing` | 用户已在内存草稿中移除波形后，若该波形在点击保存前才登记为实际输出，保存必须被 Coordinator 阻止、显示停止播放提示并保留数据库布局。 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.save-blocks-removal-registered-after-draft.vibration` | 同上，覆盖震动频道，确保双频道最终计划均经过实际播放事实保护。 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.other-waveform-does-not-lock-removal.swing` | 摇摆与震动中仅 Registry 所报告的当前播放波形被锁定；同频道其他常用波形仍可正常移除并保存 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.other-waveform-does-not-lock-removal.vibration` | 摇摆与震动中仅 Registry 所报告的当前播放波形被锁定；同频道其他常用波形仍可正常移除并保存 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.cannot-open-editor.swing` | 摇摆与震动中 Registry 报告正在实际输出的自定义波形不可进入编辑页，并显示需先停止的错误提示 | Widget + Registry | ✅ | 同上 |
| `controller.waveform.playing.cannot-open-editor.vibration` | 摇摆与震动中 Registry 报告正在实际输出的自定义波形不可进入编辑页，并显示需先停止的错误提示 | Widget + Registry | ✅ | 同上 |
| `controller.waveform.custom.displays-as-custom` | 自定义波形在震动频道的“自定义预设”区域展示；非内置波形不会混入官方预设 | Widget | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.waveform.catalog.separates-official-and-custom` | 官方波形只显示在官方区，自定义波形只显示在自定义区；分类不依赖本地预设名称白名单 | Widget | ✅ | `test/features/controller/presentation/controller_waveform_catalog_test.dart` |
| `controller.waveform.catalog.respects-channel` | 切换摇摆/震动频道后，只显示当前频道的候选波形 | Widget | ✅ | 同上 |
| `controller.waveform.official.edit-is-unavailable` | 官方波形没有可用编辑入口 | Widget | ✅ | 同上 |
| `controller.waveform.official.delete-is-unavailable` | 官方预设没有删除入口 | Widget | ✅ | 同上 |
| `controller.waveform.configured.cannot-add-again` | 已加入常用的官方和自定义波形均不可再次添加 | Widget | ✅ | 同上 |
| `controller.waveform.cannot-add.styles-all-presets-gray` | 已加入常用时，官方和自定义候选的文字与边框均为禁用灰色 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-page-full.disables-candidate-gray` | 当前常用页 4 格满时，未加入的官方候选不可添加，且文字与边框为禁用灰态 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-channel-full.disables-candidate-gray` | 当前频道 12 格满时，未加入的官方候选不可添加，且文字与边框为禁用灰态 | Widget | ✅ | 同上 |
| `controller.waveform.official.config-page-switch.refreshes-candidate` | 从满页切换到有空位页后，官方候选立即恢复可添加状态 | Widget | ✅ | 同上 |
| `controller.waveform.custom.edit-is-available` | 自定义波形始终有可用编辑入口，并可触发编辑行为；已加入常用的场景由下一条用例覆盖 | Widget | ✅ | `test/features/controller/presentation/controller_waveform_catalog_test.dart` |
| `controller.waveform.custom.configured.edit-remains-active` | 已加入常用的自定义波形不可再次添加，但编辑入口仍可点击并保持正常编辑图标 | Widget | ✅ | 同上 |
| `controller.waveform.config-page-full.disables-candidates` | 当前常用页 4 格满时，未加入的自定义候选不可添加 | Widget | ✅ | 同上 |
| `controller.waveform.config-channel-full.disables-candidates` | 当前频道 12 格满时，未加入的自定义候选不可添加 | Widget | ✅ | 同上 |
| `controller.waveform.config-page-switch.refreshes-candidates` | 从满页切换到有空位的页后，自定义候选立即恢复可添加状态 | Widget | ✅ | 同上 |
| `controller.config.remote-partial-failure-falls-back-per-channel` | 摇摆同步成功而震动请求失败时，成功频道保留远端配置，失败频道仍独立回填本地配置 | Provider + fake API + 内存 Drift | ✅ | `test/features/controller/application/controller_waveform_sync_test.dart` |
| `controller.favorite-slot-editor.starts-uninitialized-without-any-draft-or-candidates` | 路由级 Editor 在未收到页面读取数据前只发布无草稿、无候选的初始状态。 | Presentation state / Riverpod | ✅ | `test/features/controller/presentation/controllers/favorite_slot_configuration_editor_test.dart` |
| `controller.favorite-slot-editor.ignores-edit-commands-before-initialization` | 页面数据尚未建立草稿时，添加、删除、替换、刷新命令不得创建半成品草稿或拒绝提示。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.favorite-slot-editor.freezes-seed-input-and-published-state-collections` | Seed 必须复制输入集合；发布给 Widget 的计划、候选和失效引用集合均不可由调用方改写。 | Presentation state / pure unit | ✅ | 同上 |
| `controller.favorite-slot-editor.initializes-normalized-drafts-and-filters-invalid-candidates` | Seed 初始化必须按频道建立候选和规整草稿；内容非法波形不得进入候选或槽位，并保留内容诊断。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.initializes-authority-official-waveforms-with-legacy-nonzero-first-keyframe` | Authority 官方波形允许历史的非零首关键帧；进入常用配置编辑页后仍必须进入候选集合并保留其默认槽位，不能套用 custom 的持久化审计规则而被整体过滤。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.add-validates-the-target-then-updates-only-the-memory-draft` | 添加有效波形先经过内容校验，再仅更新目标频道内存草稿；另一频道保持不变。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.can-add-to-page-probes-the-normalizer-without-mutating-the-draft` | 候选区启用状态必须由 Editor 试算 Normalizer：未初始化、满页、无未配置候选或非法页不可添加，空页可添加，且试算不得改变草稿。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.add-rejects-content-invalid-waveform-without-changing-draft` | 添加内容非法波形必须保留草稿并发布内容校验拒绝结果。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.add-delegates-normalizer-rejections-without-changing-the-draft` | 添加遇到非法页、重复波形或满页时必须保留草稿，并原样发布 Normalizer 的拒绝原因。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.remove-delegates-minimum-slot-rejection-to-normalizer` | 删除最后一个有效槽位必须复用 Normalizer 的最少一格拒绝，不由 Widget 自行判定。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.remove-delegates-invalid-or-missing-position-rejections-without-changing-the-draft` | 删除的页码非法或位置不存在时必须保留草稿，并原样发布 Normalizer 拒绝。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.remove-compacts-a-nonfinal-slot-in-the-draft` | 删除非最后一个槽位后，Editor 必须采用 Normalizer 的连续位置计划更新内存草稿。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.replace-updates-a-valid-same-channel-target-in-the-draft` | 替换为同频道、内容有效且未配置的波形时，只更新该频道草稿并标记 dirty。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.replace-rejects-a-waveform-from-the-other-channel` | 替换为另一频道波形必须被 Normalizer 拒绝，原草稿不变。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.replace-delegates-duplicate-or-missing-position-rejections-without-changing-the-draft` | 替换到已配置波形或不存在的位置必须由 Normalizer 拒绝，草稿不得改变。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.replace-rejects-content-invalid-target-without-changing-draft` | 替换目标即使来自正确频道，只要内容非法也必须在 Normalizer 前拒绝，原草稿不变。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.add-delegates-an-unknown-waveform-to-normalizer` | 未知波形不伪造内容诊断，必须以 Normalizer 的 `waveformUnavailable` 拒绝。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.successful-edit-clears-the-previous-rejection` | 后续有效编辑成功后，页面不得继续显示上一条已处理的编辑拒绝。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.favorite-slot-editor.reinitializing-discards-the-old-draft-and-rejection` | 页面源数据在草稿未修改时重建 Editor，必须丢弃旧草稿和旧拒绝，重新以新 Seed 作为干净基线。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.favorite-slot-editor.refresh-candidates-keeps-a-dirty-draft-and-marks-lost-references` | 刷新候选时不得覆盖未保存草稿；已不可引用的草稿波形必须标记，且禁止构建提交请求。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.restoring-the-baseline-makes-the-draft-clean-and-builds-a-request` | 编辑回到基线后 `isDirty` 必须复位，提交请求只暴露不可变的双频道槽位计划。 | Presentation state / pure unit | ✅ | 同上 |
| `controller.favorite-slot-editor.build-request-rejects-uninitialized-and-unresolved-drafts` | 未初始化，或任一频道无法满足最少一格规则时，Editor 不得生成可提交请求。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.add-repairs-an-unresolved-empty-channel-and-enables-commit` | 初始化后频道可处于 `minimumSlotUnresolved`；用户添加一个合法同频道候选必须在该次 Add 指定页的第 0 格恢复草稿为 `applied`，随后可建立完整双频道提交请求。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.favorite-slot-editor.page-entry.excludes-content-invalid-candidate` | 编辑页读取波形与槽位后必须经 Editor 建立候选；内容异常波形不得展示为可添加预设，健康波形及其初始槽位正常显示。 | Widget + Provider override | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot-editor.empty-channel-add-repairs-draft-and-saves-complete-request` | 一个频道初始化为 `minimumSlotUnresolved` 时，用户在当前页添加合法候选必须恢复该页第 0 格，并与另一频道共同作为完整请求原子保存。 | Widget + Riverpod + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-editor.unresolved-channel-save-keeps-draft-and-does-not-commit` | 任一频道未补齐时，即使另一频道已有未保存编辑，保存也必须由 Editor 拒绝；页面提示、保留草稿和路由，且不得提交另一频道的半份请求。 | Widget + Riverpod + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-editor.page-removal-rejection-keeps-draft-and-storage` | 页面删除唯一常用槽位必须由 Editor/Normalizer 拒绝，显示最少一格提示；草稿与用户库均不得改变，即使随后点击保存。 | Widget + Riverpod + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-editor.read-refresh.reseeds-clean-page-from-committed-data` | 常用配置页保持打开且草稿未修改时，外部事务提交并发布 `ControllerConfigurationReadRefresh` 后，页面必须重新读取波形和槽位，以新的已提交布局及候选集合重建 Editor；不得继续展示旧数据。 | Widget + Provider + 内存 Drift + refresh notifier | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot-editor.read-refresh.preserves-dirty-draft-and-marks-lost-reference` | 常用配置页存在未保存草稿时，外部提交删除或失效草稿引用波形并发布读取刷新；页面不得覆盖草稿，必须在 Editor 状态标记失效引用并禁止构建提交请求。 | Widget + Provider + 内存 Drift + refresh notifier | ✅ | 同上 |

#### 备注：远程常用配置同步

- 上传官方项携带 officialKey。
- 拉取官方项按 officialKey 引用本地官方波形，不覆盖官方内容。
- 旧后端未带 key 时，按本地同名波形兼容，且本地内容优先。
- 同名自定义波形不被远端关键帧覆盖；本地不存在才新建远端自定义项。
- 同一份配置混合官方与自定义项。
- 未知 key、频道不符、部分可解析部分不可解析时，整份配置不发生部分写入。
- 有效/无效/空配置、双频道网络失败兜底均已测。

### 2.2 业务场景-编辑波形

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform.custom.save-persists` | 自定义波形保存后名称、频道、时长、`kind=custom`、`isBuiltIn=false` 及归一化后的关键帧可从数据库完整读回 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.name-duplicate.rejects` | Repository 层拒绝同频道同名称的新建波形，不能只依赖编辑页的临时 UI 校验 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.startup-deduplicates-and-enforces-name-index` | 历史同频道同名自定义波形保留更新时间最新的一条，重复项槽位合并至保留项并删除其关键帧/主记录；随后数据库部分唯一索引拒绝新的重复自定义，但允许同名官方 | Repository + 真实 SQLite | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.update-missing-id.rejects` | 编辑不存在的非零 id 必须失败，不能返回传入 id 作为成功结果 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.save-failure.rolls-back` | 主记录更新或关键帧替换任一步失败时，原波形和原关键帧完整保留 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.waveform.custom.save-success.completes-before-return` | `saveWaveform` 成功返回时，主记录和全部关键帧已可立即从数据库读回 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.update-replaces-keyframes` | 编辑已有波形时保留原 id、替换旧关键帧且不产生重复记录 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.update-preserves-waveform-key` | 自定义波形改名、替换关键帧后，数据库 `id` 和 `waveform_key` 均保持不变；不能因普通编辑生成新的跨端身份。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.waveform.custom.slot-move-preserves-waveform-key` | 自定义波形被移动、重排或替换到另一常用槽位后，槽位引用变化但被引用波形的 `waveform_key` 不得改变。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-recreate-same-name-generates-new-key` | 删除 custom 后重新新建同频道同规范化名称时，允许新建，但新行的 `waveform_key` 必须不同于已删除行。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.empty-name-does-not-save` | 编辑页名称仅为空白字符时，点击保存不得写入数据库且留在当前页面 | Widget + 内存 Drift | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.waveform.custom.edit-restores-four-pages-and-preserves-timeline` | 编辑已有 32 秒波形时，四页关键帧均正确恢复；不修改直接保存后时长和完整时间轴保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.duplicate-name-save-shows-feedback-and-does-not-save` | 保存同频道重复名称时，显示错误提示、不写入且留在当前页 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.vibration-create-ignores-swing-peers` | 震动新建页读取到包含摇摆波形的全量 Provider 数据时，只以震动同频道集合进行校验；任意未重名的震动名称均可保存，不得误提示名称重复。 | Widget + Provider + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.collection-error-is-not-reported-as-duplicate-name` | 当前频道 custom 数量达到上限等非重名集合错误时，保存提示必须说明配置无效，不得误报“名称已存在”。 | Widget + Provider + 内存 Drift | ✅ | 同上 |
| `controller.custom-waveform-editor.create-initializes-independent-valid-draft` | 新建 Editor 复制 Seed、组装 8 秒 custom 候选并完成内容/集合即时校验；调用方后续不能修改其草稿。 | Presentation state / Riverpod | ✅ | `test/features/controller/presentation/controllers/custom_waveform_editor_test.dart` |
| `controller.custom-waveform-editor.commands-compact-enabled-page-timeline` | 修改强度、启停分页后只更新内存草稿；候选关键帧按已启用页连续重排并按阈值归一化。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.custom-waveform-editor.rejections-and-operation-state-block-save` | 空名、同频道重名、无法映射的历史关键帧和保存中状态都必须使 `canSave=false`；第一页不能停用，停用页不能被重置。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.custom-waveform-editor.update-excludes-self-from-collection-validation` | 编辑已有 custom 时保留其稳定 key，并从同名、key 和数量关系校验中排除自身。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.guard-contracts-and-pre-init-commands` | 未初始化时所有草稿命令必须无副作用；create/update 的 Seed 契约不符（create 带 existing、update 缺失/非 custom）必须明确拒绝。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.seed-and-state-are-deeply-immutable` | Seed 必须复制外部集合；State 的分页和启用列表必须深度只读，外部后续修改不得改变集合校验或草稿。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.refresh-collection-preserves-dirty-draft` | 目录刷新不得覆写名称、强度或 dirty 状态；必须立即重新计算重名阻断，并在冲突消失后恢复可保存。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.custom-waveform-editor.update-rejects-peer-stable-key-conflict` | 编辑项自身可复用稳定 key，但另一同频道行使用相同 key 时必须拒绝保存。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.custom-waveform-editor.valid-update-restores-pages-and-can-return-clean` | 合法多页历史波形应恢复每页强度与启用布局；切页不影响 dirty，编辑后恢复基线须重新变为 clean。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.invalid-ready-commands-are-noops` | 已初始化后传入越界页、点位或目标页的命令必须保持分页、强度、当前页和 dirty 不变；`isSaving` 与 `isDeleting` 都要阻止重复提交。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.rejects-mixed-channel-collection` | 错误传入另一频道的已内容合格波形时，必须透传集合校验的 `mixedChannelInput` 并阻止保存，不能静默过滤。 | Presentation state + Domain rules | ✅ | 同上 |
| `controller.custom-waveform-editor.invalid-historical-mapping-variants-block-save` | 非整页时长、强度越界、重复时间点、超出四页范围等历史 keyframe 映射异常均须被显式标记并阻止保存。 | Presentation state / Riverpod | ✅ | 同上 |
| `controller.custom-waveform-editor.read-refresh.revalidates-open-page-against-latest-collection` | 波形编辑页保持打开时，外部事务新增同频道同名或冲突稳定 key 波形并发布 `ControllerConfigurationReadRefresh`；页面必须将最新 `waveformsProvider` 集合回灌 Editor，立即显示冲突并禁用保存。 | Widget + Provider + 内存 Drift + refresh notifier | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.waveform.custom.read-refresh.ignores-other-channel-peers` | 页面打开后，外部事务仅新增另一频道波形并发布读取刷新时，页面只能回灌当前频道集合；不得产生 `mixedChannelInput`、重名提示或保存禁用。 | Widget + Provider + 内存 Drift + refresh notifier | ✅ | 同上 |
| `controller.custom-waveform-editor.read-refresh.keeps-unsaved-draft-values` | 波形编辑页已有未保存名称、分页或强度修改时，外部数据刷新只更新集合校验依据；当前草稿、当前页和 dirty 状态不得被覆盖，冲突消失后可恢复保存。 | Widget + Provider + 内存 Drift + refresh notifier | ✅ | 同上 |
| `controller.waveform.playing.edit-save-is-blocked.swing` | 摇摆中 Registry 报告正在实际输出的既有 custom 时，草稿阶段不能改名、改点位、重置或启用新页；每次操作提示后 Editor 草稿保持原值，保存仍再次阻止写库。 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.edit-save-is-blocked.vibration` | 同上，覆盖震动频道的草稿阶段即时保护与保存阶段复核。 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.playing.delete-is-blocked-after-confirmation` | 已确认删除后若 Registry 报告该 custom 正在实际输出，必须保留编辑页与数据库记录并提示先停止；确认框不能绕过播放保护。 | Widget + Registry + 内存 Drift | ✅ | 同上 |
| `controller.waveform.editor.boundary-pages.disable-navigation` | 第 1 页上一段、第 4 页下一段均不可操作，并使用禁用箭头视觉；点击后仍停留原页 | Widget | ✅ | 同上 |
| `controller.waveform.editor.next-requires-current-page-enabled` | 仅当前页已启用时可进入下一页；未启用时下一段箭头禁用且保持当前页 | Widget | ✅ | 同上 |
| `controller.waveform.editor.disable-follows-page-enabled-state` | 仅已启用页的停用按钮可用且为有效视觉；停用后恢复禁用视觉 | Widget | ✅ | 同上 |
| `controller.waveform.editor.disabled-page-values-are-not-saved` | 已停用页已有的波形值不会写入时长或关键帧 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.editor.disabled-page-disables-reset` | 已停用页的重置按钮应禁用、置灰且点击不得改变其已有值 | Widget | ✅ | 同上 |
| `controller.waveform.editor.reset-clears-current-page-values` | 重置将当前页全部 8 个波形值归零 | Widget | ✅ | 同上 |
| `controller.waveform.editor.reset-does-not-change-other-pages` | 重置只影响当前页，其他页的波形值保持不变 | Widget | ✅ | 同上 |
| `controller.waveform.editor.all-pages-save-32-seconds` | 四页均启用时，保存结果为 32000ms、32 个按秒递增的关键帧 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-cleans-all-persisted-data` | 编辑页确认删除后，波形主记录、关键帧及关联常用槽位均被清理 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.delete-cancel-keeps-persisted-data` | 删除确认框选择取消后，波形、关键帧和关联常用槽位均保持不变 | Widget + 内存 Drift | ✅ | 同上 |
| `controller.waveform.custom.output-matches-baseline` | 编辑器实际保存的自定义波形可读回，且进入播放器后首个实际 BLE payload 保持预期；展示分类由相邻 Widget 合同覆盖 | Feature 流程 | ✅ | 同上 |
| `controller.screen.settings-entry-opens-matching-channel` | 从控制页分别点击摇摆/震动设置入口后，路由进入常用配置页，并默认选中对应频道标签 | Widget + Router + Provider | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |


### 2.3 控制器主页

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.background-products.conflict.disables-ambiguous-product` | 同产品多设备冲突时不投影控制身份或通道。 | Provider | ✅ | `test/features/controller/application/background_control_products_test.dart` |
| `controller.background-products.session.copy-preserves-identity` | ONE 控制状态更新保留会话身份并允许清除。 | Application | ✅ | 同上 |
| `controller.background-products.connections.projects-independent-products` | 无连接及双产品连接时独立投影产品、通道和强度，列表不可变。 | Provider | ✅ | 同上 |
| `controller.background-products.reconnect.rejects-stale-intensity` | 重连会话未对齐时不展示旧强度，连接过渡时清空控制身份及通道。 | Provider | ✅ | 同上 |
| `controller.background-products.availability.preserves-connection-status` | 能力加载或输出不可用时保持已连接状态并展示不可用原因。 | Provider | ✅ | 同上 |
| `controller.background-products.equivalent-input.suppresses-notifications` | 无关状态重建不通知语义相同的产品投影。 | Provider | ✅ | 同上 |
| `controller.background-products.read.does-not-access-window-or-output` | 替身控制状态下读取与订阅产品投影不直接访问窗口桥接或输出控制。 | Provider | ✅ | 同上 |
| `controller.background-products.one-session.tracks-real-notifier` | 真实 ONE 状态控制器接入新设备时发布对应精确会话身份。 | Provider | ✅ | 同上 |
| `controller.background-products.lifecycle.tracks-each-product-independently` | 双产品下一个产品断开不改变另一个产品的投影。 | Provider | ✅ | 同上 |
| `controller.background-products.operation.projects-product-connecting-state` | 连接流程的目标产品显示连接中，另一产品保持未连接。 | Provider | ✅ | 同上 |
| `controller.background-products.context.rejects-failed-and-unconfirmed-capabilities` | 上下文失败及未确认能力不提供通道且保留连接状态。 | Provider | ✅ | 同上 |
| `controller.background-products.capability.projects-only-confirmed-channels` | 仅展示设备确认支持的通道和对应强度。 | Provider | ✅ | 同上 |
| `controller.background-products.target.rejects-stale-and-conflicting-session` | 旧目标会话和产品冲突均不可控制并区分原因。 | Provider | ✅ | 同上 |
| `controller.background-products.control.projects-current-result-only` | 展示当前会话的控制拒绝原因，不复用旧会话结果。 | Provider | ✅ | 同上 |
| `controller.background-products.changes.notify-only-for-display-fields` | 非展示状态变化不通知，强度变化通知并更新。 | Provider | ✅ | 同上 |
| `controller.background-products.scope.isolates-provider-containers` | 不同 ProviderContainer 的产品连接事实相互隔离。 | Provider | ✅ | 同上 |
| `controller.background-products.output-stop.restores-without-frame` | MIO 使用真实 Device 控制管理器和可控停止回执，输出停止期间保持连接、不可控制并区分停止中原因；停止成功后，在不执行界面帧的情况下恢复可控制。所需数据：无。 | Provider + Device + fake adapter | ✅ | 同上 |
| `controller.background-products.availability.restores-while-paused` | Flutter 生命周期暂停时，模拟目标从停止中恢复；输出域事件驱动产品投影通知，无需前台界面帧。所需数据：无。 | Widget + Provider + 可控事件流 | ✅ | 同上 |
| `controller.background-wire.snapshot.encodes-online-and-offline-products` | 多产品快照编码在线通道及离线空身份和空通道。 | Application | ✅ | `test/features/controller/application/background_control_wire_codec_test.dart` |
| `controller.background-wire.action.preserves-identity-and-validates-input` | 原生档位事件保留账号及设备精确身份并拒绝非法输入。 | Application | ✅ | 同上 |
| `controller.background-wire.events.reject-unknown-variants` | 权限、前后台及失效事件解码并拒绝未知字段值。 | Application | ✅ | 同上 |
| `controller.background-bridge.action.waits-for-handler-ack` | 档位事件回执等待异步处理完成，并保留强类型操作。 | Application | ✅ | `test/features/controller/application/background_control_bridge_test.dart` |
| `controller.background-bridge.invalid-event.rejects-without-dispatch` | 缺少身份字段的原生操作被拒绝，不分发给协调器。 | Application | ✅ | 同上 |
| `controller.background-bridge.commands.propagate-platform-failure` | 清理和退后台命令传播平台异常。 | Application | ✅ | 同上 |
| `controller.background-bridge.commands.timeout-without-success` | 窗口操作超时报告失败，不当作成功。 | Application | ✅ | 同上 |
| `controller.background-bridge.hide.timeout-reuses-native-operation` | 隐藏超时后的重试复用仍在途的原生请求。 | Application | 🟡 | 同上 |
| `controller.background-bridge.invalidation.timeout-reuses-native-operation` | 账号失效清理超时后的重试复用仍在途请求。 | Application | 🟡 | 同上 |
| `controller.background-bridge.permission.reports-query-and-settings-errors` | 权限查询无效结果和设置跳转错误传递给调用方。 | Application | ✅ | 同上 |
| `controller.background-bridge.identity.rejects-invalid-commands` | 拒绝无效账号与开启代次，不发送原生命令。 | Application | ✅ | 同上 |
| `controller.background-bridge.snapshot.sends-identities-and-requires-sync-success` | 显示和同步传递代次与离线产品，同步失败向调用方报告。 | Application | ✅ | 同上 |
| `controller.background-bridge.response.reads-latest-queued-snapshot` | 档位响应排队期间读取最新快照，拒绝操作仍完成同步并返回拒绝。 | Application | ✅ | 同上 |
| `controller.background-bridge.response.rejects-stale-identity` | 过期代次不读取快照或发送同步。 | Application | ✅ | 同上 |
| `controller.background-session.members.retains-disconnected-and-adds-connected` | 本次窗口保留断连成员并加入新连接的产品。 | Application | ✅ | `test/features/controller/application/background_control_window_session_test.dart` |
| `controller.background-session.action.rejects-replaced-connection-and-syncs` | 设备连接会话替换后拒绝旧操作并同步最新窗口状态。 | Application | ✅ | 同上 |
| `controller.background-coordinator.lifecycle.background-then-foreground-closes` | 实际进入后台后再返回前台，关闭本次浮窗。 | Application | ✅ | `test/features/controller/application/background_control_coordinator_test.dart` |
| `controller.background-coordinator.activation.permission-and-window-share-generation` | 取消后重新开启时，权限流程和窗口使用同一个新开启代次。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.early-background.completed-activation` | 窗口显示在途时已进入后台，显示成功后仍可完成开启。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.early-return.rejects-late-show` | 显示在途时后台后返回，迟到显示结果不能重新开启。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.lifecycle.hidden-during-show-cancels-on-resume` | 原生显示尚未返回时应用隐藏并恢复，取消开启并清理迟到窗口。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.show.retains-transient-product` | 显示在途时短暂连接后断开的产品仍作为离线区块同步。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.initial-sync.reports-failure-and-cleans-window` | 首次补同步失败反馈同步错误，清理浮窗且不退后台。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.initial-sync.cancel-ignores-late-failure` | 取消开启后首次补同步失败迟到，不重复提示或重新开启。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.close.waits-for-inflight-sync` | 关闭前等待在途同步收尾，迟到退后台结果不能重新开启。 | Application | ✅ | 同上 |
| `controller.background-coordinator.cleanup.late-hide-success-clears-block` | 超时后的匹配窗口隐藏成功回执解除清理阻塞。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.cleanup.late-invalidation-success-clears-block` | 超时后的匹配账号撤销成功回执解除清理阻塞。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.cleanup.retry-joins-inflight-hide` | 清理重试等待同一在途隐藏请求，不重复发送。 | Application | 🟡 | 同上 |
| `controller.background-coordinator.permission.cancel-resets-phase` | 权限说明宿主销毁时取消等待并恢复关闭状态。 | Application | ✅ | 同上 |
| `controller.background-coordinator.permission.late-result-does-not-reopen` | 开启取消后的迟到权限结果不能创建窗口。 | Application | ✅ | 同上 |
| `controller.background-coordinator.permission.denial-on-return-resets` | 用户未授权返回应用时结束权限等待。 | Application | ✅ | 同上 |
| `controller.background-coordinator.permission.granted-before-confirm-skips-settings` | 用户确认前权限已授予时不重复打开系统设置。 | Application | ✅ | 同上 |
| `controller.background-coordinator.entry-replaced.cancels-permission-wait` | 入口设备连接被替换时取消待授权开启。 | Application | ✅ | 同上 |
| `controller.background-coordinator.permission-host-destroyed.cancels-system-wait` | 权限宿主销毁时取消系统授权等待。 | Application | ✅ | 同上 |
| `controller.background-coordinator.permission.late-check-does-not-block-next-attempt` | 上次权限查询迟到时，新开启仍能完成授权检查。 | Application | ✅ | 同上 |
| `controller.background-coordinator.session.invalidation-failure-requires-recovery` | 账号代次撤销失败时保留清理失败状态。 | Application | ✅ | 同上 |
| `controller.background-owner.account-change.cleanup-waits-for-explicit-retry` | 账号清理失败后，退出及新账号登录不自动重试；用户重试后解除阻塞。 | Application | 🟡 | `test/features/controller/application/background_control_coordinator_owner_test.dart` |
| `controller.background-cleanup.multi-failure.preserves-ble-safety-stop` | 多产品悬浮窗清理失败时仍执行设备安全停止。 | Application | ✅ | `test/features/controller/application/ble_output_session_participant_test.dart` |
| `controller.background-card.phases.maps-visible-status` | 全局各阶段映射为对应入口状态和提示。 | Presentation | ✅ | `test/features/controller/presentation/controller_background_control_card_test.dart` |
| `controller.background-card.availability.respects-priority-and-close` | 清理失败及未连接提示优先，已开启时输出不可用仍可关闭。 | Presentation | ✅ | 同上 |
| `controller.background-card.busy.disables-toggle-and-keeps-help` | 开启中展示进度、禁用切换并保留帮助。 | Widget | ✅ | 同上 |
| `controller.background-card.unavailable.explains-without-switching` | 不可用原因可点击说明，不能切换悬浮窗。 | Widget | ✅ | 同上 |
| `controller.background-card.on.requests-close-without-local-mutation` | 已开启入口发送关闭意图，展示状态由外部更新。 | Widget | ✅ | 同上 |
| `controller.background-host.permission.cancellation-removes-only-owned-route` | 取消等待时只移除对应权限弹窗，不影响其他路由。 | Widget | ✅ | `test/features/controller/presentation/background_control_ui_host_test.dart` |
| `controller.background-host.cleanup.dismiss-and-reopen-offers-retry` | 清理失败提示可暂不处理、重新打开并重试。 | Widget | ✅ | 同上 |
| `controller.background-host.cleanup.failed-retry-reopens-recovery` | 再次清理失败时重新展示恢复选择。 | Widget | ✅ | 同上 |
| `controller.background-host.feedback.reports-only-current-session` | 只展示当前账号会话的失败提示，忽略退出后的迟到事件。 | Widget | ✅ | 同上 |
| `controller.background-control.phase.derives-consistent-state` | 悬浮控制各阶段正确派生开关、权限等待、忙碌和清理失败状态。 | Application | ✅ | `test/features/controller/application/background_control_models_test.dart` |
| `controller.background-control.channel.maps-intensity-boundaries` | 按边界映射四档强度，并拒绝越界值。 | Application | ✅ | 同上 |
| `controller.background-control.product.validates-session-and-channels` | 设备连接身份、MIO 通道及通道列表不可变性。 | Application | ✅ | 同上 |
| `controller.background-control.snapshot.retains-immutable-offline-products` | 窗口快照允许离线成员并持有不可变列表，拒绝空列表。 | Application | ✅ | 同上 |
| `controller.background-control.action.rejects-invalid-targets` | 原生档位操作拒绝不支持的产品通道及非法强度。 | Application | ✅ | 同上 |
| `controller.background-control.card.derives-interaction-state` | 入口卡片按展示状态派生开关和交互资格。 | Presentation | ✅ | 同上 |
| `controller.background-control.permission-phase.distinguishes-explanation-and-settings` | 区分权限说明和系统设置等待，并验证初始关闭状态。 | Application | ✅ | 同上 |
| `controller.background-control.channel.separates-status-from-failure-reason` | 请求中和已授权状态拒绝过期失败原因，拒绝结果保留对应原因并验证强度下界。 | Application | ✅ | 同上 |
| `controller.background-control.product.keeps-offline-and-loading-distinct` | 离线及连接过渡不保留设备身份和通道，已连接但能力加载中保留独立不可用状态。 | Application | ✅ | 同上 |
| `controller.background-control.product.rejects-inconsistent-availability` | 拒绝不完整连接身份、矛盾的可用性原因和重复通道。 | Application | ✅ | 同上 |
| `controller.background-control.product.compares-display-semantics` | 比较 ONE 双通道的展示语义，相同内容相等、强度变化可观察。 | Application | ✅ | 同上 |
| `controller.background-control.snapshot.rejects-invalid-membership` | 拒绝无效代次及重复产品的窗口快照。 | Application | ✅ | 同上 |
| `controller.background-control.action.preserves-exact-operation-identity` | 四档操作保留账号、开启代次及设备精确身份，并拒绝非法目标身份。 | Application | ✅ | 同上 |
| `controller.background-control.action.represents-distinct-native-events` | 原生返回、权限、失效和可见性事件使用独立强类型分支。 | Application | ✅ | 同上 |
| `controller.background-control.card.rejects-empty-display-fields` | 入口卡片拒绝空标识或空状态文案，并在关闭中禁用切换。 | Presentation | ✅ | 同上 |
| `controller.preset-resolver.orders-candidates-by-favorite-slot` | 预设候选必须按同频道常用槽的页码、位置顺序输出，而不是按名称、波形 ID 或更新时间排序。 | Domain | ✅ | `test/features/controller/domain/services/favorite_slot_preset_resolver_test.dart` |
| `controller.preset-resolver.empty-input-yields-empty-channels` | 空波形和空槽位输入必须稳定返回两个空频道候选；空候选不得被解析器误表示为读取失败或跨频道数据。 | Domain | ✅ | 同上 |
| `controller.preset-resolver.preserves-slot-waveform-pairs-for-official-and-custom` | 合法 official 与 custom 均可作为预设；official 保留 Authority 的非零首帧时序语义，且每项输出必须保持排序后的原始槽位位置与对应波形成对关系，供控制器页面渲染。 | Domain | ✅ | 同上 |
| `controller.preset-resolver.keeps-channels-independent` | 摇摆、震动槽位只能解析同频道波形，两个候选集合独立。 | Domain | ✅ | 同上 |
| `controller.preset-resolver.ignores-missing-cross-channel-and-blank-name-references` | 缺失引用、跨频道引用和空名称历史行不得作为可播放预设暴露。 | Domain | ✅ | 同上 |
| `controller.preset-resolver.ignores-content-invalid-and-duplicate-references` | 内容非法或重复引用的历史槽位不得生成重复/不可播放候选。 | Domain | ✅ | 同上 |

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot.defaults-select-one-waveform-per-channel` | 常用配置加载后，摇摆与震动各自默认选中第一个有效槽位波形；每个频道状态只保留一个当前选中项 | Provider + fake BLE | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.preset-selection.shared-submission-applies-current-candidate-pair` | 共鸣等外部页面通过控制器共享入口提交一对当前候选时，两个频道原子更新为当前候选 | Provider + fake BLE | ✅ | 同上 |
| `controller.preset-selection.shared-submission-rejects-stale-pair-atomically` | 弹窗打开后候选已失效时，共享入口拒绝整对提交，既有两频道选择不得部分覆盖 | Provider + fake BLE | ✅ | 同上 |
| `controller.screen.waveform-read-failure.first-failure-offers-read-retry` | 波形首次读取发生未降级异常时，控制器页保留连接卡并仅提供“重新加载”；成功重读后恢复预设卡片，不显示重置。 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.screen.waveform-read-failure.persistent-failure-offers-confirmed-reset` | 波形重新加载后仍失败时，才显示“重置控制器配置”；入口必须复用现有二次确认对话框，取消不得调用重置协调器。 | Widget + Provider override + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.favorite-slot-read-failure.first-failure-recovers-with-read-retry` | 常用槽位首次读取失败时只显示重新加载；重读成功后展示对应波形且不显示重置入口。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.favorite-slot-read-failure.persistent-failure-offers-confirmed-reset` | 常用槽位重新加载后仍失败时，也按相同门槛显示控制器重置入口。 | Widget + Provider override + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.waveform-read-failure.confirmed-reset-runs-coordinator-and-reinitializes` | 波形持续读取失败后的二次确认必须调用既有局部重置协调器一次；重置成功后重新执行目录初始化，不能只刷新读取 Provider。 | Widget + `UserStorageNotifier` + 内存 Drift + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.configuration-repair-failure.offers-reset-after-retry` | 初始化报告控制器配置修复失败时，首次仅显示重试；重试仍失败后才显示重置入口。页面不会把 Authority、用户库或普通读取失败误展示为可重置配置。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.authority-initialization-failure.offers-retry-only` | `authorityUnavailable` 与 `invalidAuthority` 分别显示“官方目录暂不可用”和初始化重试入口；不得展示重置，也不得直接读取波形/槽位。点击重试只重跑目录初始化。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.storage-initialization-failure.shows-storage-recovery-only` | `userStorageUnavailable`、`unexpected` 及初始化 Provider 的未分类 async error 均展示上层用户库恢复提示；不得提供控制器重试、局部重置或波形/槽位读取。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.stale-initialization-result.is-silent` | 初始化结果因会话或 storage epoch 过期时，页面保持中性等待态，不展示错误、重试或重置，也不得读取旧用户的波形与槽位。 | Widget + Provider override + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.committed-catalog-publication-failure.refreshes-readable-data` | `readRefreshPublicationFailed` 表示数据库已提交：页面仍可读取并展示波形/槽位，且仅自动触发一次下游重新读取；不得展示重置或再次执行初始化事务。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.read-retry.does-not-rerun-catalog-initialization` | 普通波形/槽位读取失败后点击“重新读取”只失效下游读取 Provider，已成功的目录初始化调用次数保持不变。 | Widget + Provider override | ✅ | 同上 |
| `controller.screen.configuration-reset.account-switch-during-confirmation.is-silent` | 用户打开局部重置确认框后切换账号或 storage epoch，再确认旧对话框时不得进入写入队列、不得调用重置协调器、不得显示成功/失败 toast。 | Widget + 真实 `UserStorageNotifier` + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.configuration-reset.rebuilds-through-reset-coordinator` | 修复失败经一次初始化重试后，用户确认重置必须通过当前用户库写入队列和 `ControllerConfigurationResetCoordinator` 重建 Authority 默认配置；成功后重新初始化并刷新页面，且不得调用远程常用配置同步。 | Widget + `UserStorageNotifier` + 内存 Drift + `SessionLifecycle` | ✅ | 同上 |
| `controller.screen.configuration-reset.committed-but-unpublished.refreshes-without-second-reset` | 重置事务已提交但读取刷新发布失败时，页面提示正在刷新并重新初始化/读取；不得再次执行重置、不得把已提交状态显示为可重置失败。 | Widget + reset coordinator override | ✅ | 同上 |
| `controller.screen.configuration-reset.failure-keeps-recoverable-state` | 重置返回 Authority 不可用、Authority 非法或存储失败时，页面保留原修复失败态并给出对应失败提示；不得误报成功、自动重复重置或跳转远程同步流程。 | Widget + reset coordinator override | ✅ | 同上 |
| `controller.favorite-slot.defaults-select-from-later-pages` | 第 1 页为空、摇摆仅在第 2 页且震动仅在第 3 页有常用波形时，两个频道仍默认选中各自首个有效槽位 | Provider + fake BLE | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.connection.disconnected-resets-intensity` | 连接断开后摇摆与震动强度归零，participant 停止并清除两个频道的输出波形 | Provider + fake BLE | 🟡 | 同上；旧断言仍依赖迁移适配器 |
| `controller-connection.multiple-candidate-selection-keeps-discovery-records` | 扫描发现多个候选后停止底层扫描并展示选择列表时，必须保留 Registry 候选记录；用户选择任一已展示项仍可进入连接，不能误报“设备已离开搜索范围”。 | Provider + Registry + fake BLE | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller.connection.logout.keeps-other-product-binding` | 当前会话在 binding 写入后失效时，仅允许按该写入 receipt 的 token 清理该 logicalDeviceId；已存在的其他产品 binding 不得被停用或删除 | Flow + SessionLifecycle + 真实 SQLite + 可控写入 | 🟡 | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller.favorite-slot.empty-clears-selection-and-intensity` | 常用槽位变为空且此前已选中并有强度时，摇摆/震动选中项清空、强度归零；participant 停止输出由输出 participant 测试覆盖。 | Provider + fake Device target | 🟡 | 同上 |
| `controller.favorite-slot.removing-selected-falls-back-to-next` | 移除当前选中的常用槽位后，自动选中同频道下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.deleting-selected-falls-back-to-next` | 当前选中波形被删除、旧槽位短暂残留时，自动跳过失效引用并回退到下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.moving-selected-out-of-channel-falls-back` | 当前选中波形被移出频道、旧槽位短暂残留时，自动跳过跨频道引用并回退到同频道下一个有效波形 | Provider + fake BLE | ✅ | 同上 |
| `controller.waveform.selected-item-opens-its-page` | 控制器卡片以当前选中波形所在标签页作为初始展示页 | Widget | ✅ | 同上 |
| `controller.swing.disconnected-cannot-change-strength` | 未连接时摇摆强度滑杆语义为不可用，点击不得触发强度变更 | Widget | ✅ | `test/features/controller/presentation/controller_motor_waveform_card_test.dart` |
| `controller.vibration.disconnected-cannot-change-strength` | 未连接时震动强度滑杆语义为不可用，点击不得触发强度变更 | Widget | ✅ | 同上 |
| `controller.waveform.empty-slot-cannot-select` | 没有配置波形的常用槽位不可触发选中回调 | Widget | ✅ | 同上 |
| `controller.waveform.no-config-disables-strength` | 页面没有任何配置波形时，传入禁用状态的强度控件为不可用语义，点击不得改变强度 | Widget | ✅ | 同上 |
| `controller.connection.flow-disconnect-stops-output-and-keeps-background-control` | 可推送连接 flow 从已连接切至断开时，控制器页状态和按钮同步更新，两个强度控件禁用、预设强度归零；participant 停止输出由 participant 专项测试覆盖，后台悬浮控制保持开启并同步未连接状态。 | Widget + Provider + fake BLE / 悬浮桥 | 🟡 | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.screen.selected-waveforms-resolve-to-their-slot-pages` | ControllerProductPage 根据已选摇摆/震动波形及其常用槽位，分别自动展示第 3 页对应卡片，而非仅由卡片接收页码 | Widget + Provider | ✅ | 同上 |
| `controller.favorite-slot.remove-save-reopen-compacts-page.swing` | 摇摆与震动配置页移除页内中间槽位、保存并重新进入后，剩余槽位位置压缩并持久化，页面可正常读取 | Widget + 内存 Drift + fake API | ✅ | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.favorite-slot.remove-save-reopen-compacts-page.vibration` | 摇摆与震动配置页移除页内中间槽位、保存并重新进入后，剩余槽位位置压缩并持久化，页面可正常读取 | Widget + 内存 Drift + fake API | ✅ | 同上 |

### 2.3.1 多产品悬浮控制待补充合同

本节记录 `4b90a8b4a5a8185bac1d973d2b3921a97b06d6da` 之后的变更所需的补充合同。已有的单组件或局部链路覆盖见上表；⬜ 项的文件路径是计划新增或扩展位置，不代表已实现或已通过。全部用例所需外部 fixture 数据：无。Android 原生窗口及系统行为另见 Platform 清单，不计入 `flutter test` 覆盖。

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.background-session.dispatch.routes-each-product` | 验证会话工厂向替身 ONE 和 MIO 控制器分派各通道动作并同步最新快照。 | Provider + Session + mock channel | ✅ | `test/features/controller/application/background_control_window_session_integration_test.dart` |
| `controller.background-session.action.applies-each-product-channel` | 当前账号、开启代次和连接会话有效时，分别将 ONE 摇摆、ONE 震动和 MIO 震动事件分派至真实 Controller 状态操作；断言强度、回执和最新快照。 | Provider + Session + mock channel | ✅ | `test/features/controller/application/background_control_real_output_test.dart` |
| `controller.background-session.action.rejects-invalid-session-and-channel` | 覆盖旧账号、旧开启代次、已关闭窗口、过期设备会话、离线产品及不支持频道；无操作可改写强度，同一有效窗口内的拒绝操作同步最新快照。已有 Session 与 mock channel 测试，仍需真实 Provider 控制状态接线。 | Provider + Session + mock channel | 🟡 | `test/features/controller/application/background_control_window_session_test.dart` |
| `controller.background-session.action.failure-resyncs-current-state` | 目标 Controller 拒绝档位或同步平台失败时，断言失败回执和快照行为，不将失败伪装成成功，其他产品状态保持不变。已有 Session 与 mock channel 测试，仍需真实 Provider 与另一产品状态断言。 | Provider + Session + mock channel | 🟡 | 同上 |
| `controller.background-session.reconnect.rejects-stale-action` | 窗口成员离线时快照不含旧身份；重连后拒绝旧连接会话、接受新连接会话，并同步新身份。 | Session + mock channel | ✅ | 同上 |
| `controller.background-output.action.reaches-exact-device` | 经模拟原生事件、解码、会话、真实产品 Controller 和 Device 输出边界，以可记录设备适配器断言 ONE 双通道及 MIO 单通道发往各自精确会话，ONE 输出时 MIO 不产生帧。 | Feature 流程 + fake adapter + mock channel | ✅ | `test/features/controller/application/background_control_real_output_test.dart` |
| `controller.background-output.disconnects.clear-active-intensity` | 双产品连接、MIO 强度非零时先意外断开 ONE 再断开 MIO；断言无未处理异常、MIO 授权撤销且强度归零、离线快照保留成员，旧事件不可发信。已有真实 Controller 与 Device 输出测试，但断连事件和设备投影由测试注入，仍需覆盖 BLE Registry 到运行时目录的完整链路。 | Feature 流程 + fake adapter + mock channel | 🟡 | 同上 |
| `controller.background-output.reconnect.rejects-old-session-actions` | 双产品悬浮期间注入目标失效和重连：离线快照不含旧身份，重连使用新会话；旧档位回调被拒绝，新回调经真实 Controller 和 Device 控制输出至新会话。 | Feature 流程 + fake adapter + mock channel | ✅ | `test/features/controller/application/background_control_real_output_test.dart` |
| `controller.background-window.domain-events.coalesces-refreshes` | 同一设备会话在一个事件循环内连续更新输出域时，只触发一次悬浮窗状态刷新。 | Service + 可控事件流和虚拟时间 | ✅ | `test/features/controller/application/background_control_domain_observer_test.dart` |
| `controller.background-window.reconnect.rejects-stale-refresh` | 设备会话变更后取消旧会话已排队的刷新，仅响应当前会话的输出域事件。 | Service + 可控事件流和虚拟时间 | ✅ | 同上 |
| `controller.background-window.close.cancels-pending-refresh` | 关闭观察器后取消已排队的刷新，不再触发悬浮窗更新。 | Service + 可控事件流和虚拟时间 | ✅ | 同上 |
| `controller.background-window.products.sync-membership-through-owner` | 通过真实 owner 和产品投影开启窗口，替身设备目录中 ONE 断开且 MIO 连接后，断言快照稳定排序、离线成员保留、新成员加入及其通道和强度同步。 | Provider + Coordinator + mock channel | ✅ | `test/features/controller/application/background_control_owner_integration_test.dart` |
| `controller.background-window.activation.connects-entry-and-permission` | 从 ONE 和 MIO 两种入口分别开启，覆盖已授权、授权后返回、取消和入口会话变更；断言原生 show/sync/退后台次序、代次一致及两张卡片共享状态。已有真实卡片、宿主与协调器联测，入口组件由测试装配，仍需页面实际接线及取消、会话变化联测。 | Widget + Provider + mock channel | 🟡 | `test/features/controller/presentation/background_control_ui_host_integration_test.dart` |
| `controller.background-window.navigation.retains-global-owner` | 悬浮开启或权限等待期间切换产品页、退出控制页再返回；全局宿主与窗口不因页面销毁重复创建或提前清理，卡片恢复当前状态。已验证宿主和协调器跨路由保持，仍需实际产品页及卡片恢复联测。 | Widget + Provider + mock channel | 🟡 | `test/features/controller/presentation/background_control_ui_host_integration_test.dart` |
| `controller.background-window.lifecycle.closes-on-actual-foreground` | 通过应用级生命周期与原生可见性事件覆盖后台、前台和权限设置返回；仅本次有效开启被关闭，重复或过期事件不关闭新窗口。已覆盖应用返回前台及旧窗口可见性事件，权限设置返回仍需应用级联测。 | Widget + Provider + mock channel | 🟡 | `test/features/controller/presentation/background_control_ui_host_integration_test.dart` |
| `controller.background-window.output-recovery.syncs-while-paused` | Flutter 暂停且没有界面帧时，通过真实窗口 owner 和模拟原生通道分别同步不可控制及恢复可控制的产品快照；关闭后迟到事件不再触发同步。 | Widget + Provider + 可控事件流 + mock channel | ✅ | 同上 |
| `controller.background-window.cleanup.blocks-new-account-until-retry` | 活跃窗口退出、强退或切换账号时断言撤销旧代次、关闭输出及清理顺序；清理失败阻塞新开启，重试成功后新账号可开启且旧事件不能控制。已验证会话切换、失败重试与旧窗口事件隔离，仍需覆盖真实 Auth 与 Device 停止顺序。 | Auth + Provider + Device + mock channel | 🟡 | `test/features/controller/application/background_control_account_integration_test.dart` |
| `controller.background-window.invalidation.reports-and-recovers` | 模拟权限撤销、窗口脱离和原生操作失败事件；断言匹配窗口失效、过期事件无副作用，并可在条件恢复后重新开启。应用级可见反馈另由下项验证。 | Coordinator + mock channel | ✅ | `test/features/controller/application/background_control_coordinator_test.dart` |
| `controller.background-host.invalidation.shows-current-failure` | 真实 owner 接收当前窗口权限撤销事件后关闭窗口，应用级宿主显示权限关闭提示。 | Widget + Provider + mock channel | ✅ | `test/features/controller/presentation/background_control_ui_host_integration_test.dart` |
| `controller.connect-device.history-hint.visible-in-both-entries` | 无连接历史的首次连接页和有历史的新增设备页均显示右滑编辑配置提示，受限高度仍显示连接入口；滚动行为由 `controller.connect-device.initial-content.scrolls` 覆盖。 | Widget + 路由 | ✅ | `test/features/controller/presentation/controller_entry_screen_test.dart` |

### 2.4 远程常用配置同步

本节仅覆盖常用槽位的远程配置拉取、比较、确认和上传；未被常用槽引用的自定义波形库不在本期远程同步范围。所有 API 用例使用可录制 fake HTTP，断言 method、endpoint 与 payload；持久化用例使用独立内存 Drift 或临时用户存储，不访问真实网络或真实时间。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.config.sync-launcher.waits-for-current-user-storage` | 会话已 active 但 `UserStorageNotifier` 仍为 loading 或属于另一用户时，不构造控制器仓库、不发起拉取；当前用户存储 ready 后才启动一次 | Service + Riverpod harness | ✅ | `test/features/controller/application/waveform_config_sync_launcher_test.dart` |
| `controller.config.sync-launcher.switches-user-after-storage-matches` | A 会话结束后 B 会话已 active 但存储仍属 A 时不启动；存储切为 B 后只为 B 启动一次 | Service + `SessionLifecycle` fake | ✅ | 同上 |
| `controller.config.sync-launcher.retries-outbox-on-network-recovery` | 网络恢复事件仅在当前会话有效且对应用户存储已就绪时触发一次出站队列重试；无会话或存储不匹配时跳过 | Service + `SessionLifecycle` + controllable stream | ✅ | 同上 |
| `controller.remote-config-fetcher.fetches-each-requested-channel` | 拉取器按请求的摇摆/震动频道分别调用正确 GET endpoint，并返回尚未关联本地目录的逐频道解码载荷。 | Application service + fake API | ✅ | `test/features/controller/application/remote_waveform_config_fetcher_test.dart` |
| `controller.remote-config-fetcher.starts-requested-channels-in-parallel` | 双频道请求必须同时启动；任一频道完成前不得等待另一频道后才发起请求。 | Application service + controllable fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.deduplicates-requested-channels` | 请求中重复频道只发起一次 GET，不产生重复 Outcome。 | Application service + recording fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.requests-only-the-selected-channel` | 只请求震动或摇摆任一频道时，只能调用对应 endpoint 并返回该频道 Outcome；不得隐式拉取另一频道。 | Application service + recording fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.decodes-fixed-slot-positions-without-semantic-normalization` | 远端 custom/official 的 key、时间、滑块值按固定槽位位置解码为 12 项 DTO，缺失尾部位置为空；不得关联本地目录或改写为最终槽位计划。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.keeps-success-when-other-channel-fails` | 一个频道请求异常时，另一频道的成功载荷必须保留；Batch 按频道独立返回结果。 | Application service + partial-failure fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.reports-invalid-payload-per-channel` | 协议层非法载荷（例如整频道全空）必须仅以该频道的 `invalidPayload` Outcome 返回，不读写用户库。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.rejects-each-invalid-transport-payload-shape` | 非成功 code、缺失 data/槽位数组、超出 12 槽、非对象项、未知 kind、缺官方身份、空 custom、非法时间和混合 key 模式都必须逐频道拒绝为 `invalidPayload`。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.classifies-bad-http-response-as-malformed` | HTTP/响应层 bad response 必须映射为该频道的 `malformedResponse`，不抛出为整批失败。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.classifies-network-error-as-transport` | 网络连接、超时等 Dio 传输异常必须映射为该频道的 `transport`，不影响其他频道 Outcome。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.classifies-format-error-as-malformed` | JSON/DTO 格式异常必须映射为该频道的 `malformedResponse`，而不是泄漏为整批 Future 异常。 | Application service + fake API | ✅ | 同上 |
| `controller.remote-config-fetcher.exposes-immutable-results` | Batch 映射、成功载荷槽位和失败 diagnostics 均不可由调用方修改，避免同步协调器以外的代码篡改拉取结果。 | Application service / pure unit | ✅ | 同上 |
| `controller.remote-config-fetcher.rejects-empty-request` | 空频道请求在构造阶段被拒绝，避免产生无语义的空 Batch 或隐式拉取所有频道。 | Application service / pure unit | ✅ | 同上 |
| `controller.remote-config-normalizer.maps-keyed-official-and-custom-slots` | 完整 key 协议下，规整器依据调用方提供的本地 official `waveformKey → officialKey` 索引生成官方引用与 custom 快照，并保留固定 12 槽位位置。 | Data component / pure unit | ✅ | `test/features/controller/data/remote_waveform_config_normalizer_test.dart` |
| `controller.remote-config-normalizer.uses-name-index-only-for-keyless-legacy-payload` | 无 key 历史协议仅允许使用名称兼容索引识别 official；其余名称保持 custom，不能把该规则泄漏到完整 key 协议。 | Data component / pure unit | ✅ | 同上 |
| `controller.remote-config-normalizer.rejects-each-local-catalog-identity-conflict` | 未知 official、custom 冒用官方 key、显式 officialKey 冲突、无名称的未知 keyed 项及 keyless 未知 official 都必须在写库前返回诊断失败。 | Data component / pure unit | ✅ | 同上 |
| `controller.remote-config-normalizer.freezes-request-inputs-and-diagnostics` | 规整请求复制并冻结槽位/官方索引输入；调用方后续改动输入集合不得改变本次规整语义。 | Data component / pure unit | ✅ | 同上 |
| `controller.config.snapshot.distinguishes-slot-content` | 自定义名称、任一滑杆值、槽位位置、空槽或频道变化均产生不同 hash；缺失值补零与尾部零行裁剪保持稳定 | Domain | ✅ | `test/features/controller/data/controller_waveform_config_snapshot_test.dart` |
| `controller.config.snapshot.ignores-waveform-identity-and-timestamps-in-hash` | 同一通道、槽位、名称和滑杆值仅改变 `waveformKey`、`createdAt` 或 `updatedAt` 时 hash 保持不变；这些本地/服务端元数据不得制造伪差异 | Domain | ✅ | 同上 |
| `controller.config.snapshot.round-trips-canonical-json` | 规范化快照经 canonical JSON 持久化和读回后 hash、通道和全部槽位内容保持不变；waveform key 与创建/更新时间不参与一致性 hash | Domain | ✅ | 同上 |
| `controller.config.check.same-hash-records-success-without-pending` | 远端与本地 hash 相同时，仅更新最近成功检查时间，不留下待确认快照 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.check.different-hash-persists-pending-snapshot` | hash 不同时按通道保存规范化远端快照、hash 与拉取时间，另一通道状态不受影响 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.pending.local-catch-up-clears-stale-snapshot` | 消费待确认快照时若本地已追平同一 hash，自动清除 stale pending；仍不同则保留 | Service + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.cloud-apply.commits-channel-atomically` | 使用云端时，目标通道的自定义波形引用、常用槽位和同步状态在同一事务提交后才可见；事务完成后本地规范化快照 hash 与远端 hash 收敛 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.config.cloud-apply.failure-rolls-back-channel` | 云端应用任一步写入失败时完整回滚；旧槽位、旧同步状态和未引用自定义波形保持不变 | Repository + SQLite failure trigger | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-custom-key-from-another-channel-before-write` | 远端 custom `waveformKey` 若已属于另一频道，应用前明确拒绝；不得依赖 SQLite 写入失败，两个频道的现有波形和槽位均保持不变。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.cloud-apply.rejects-custom-key-with-invalid-namespace-before-write` | 远端 custom `waveformKey` 不以 `custom:` 开头时，应用前明确拒绝；不得创建波形或改写槽位。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-repeated-custom-key-before-write` | 同一频道远端快照中两个 custom 槽位声明同一 `waveformKey`（即使名称不同）时，应用前明确拒绝；不得等待槽位唯一约束失败或留下部分写入。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.rejects-repeated-custom-name-before-write` | 同一频道远端快照中两个 custom 槽位使用同一规范化名称（即使 `waveformKey` 不同）时，应用前明确拒绝；不得任意保留其中一条或留下部分写入。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.resolution.records-specific-custom-key-rejection` | 用户选择云端后，如远端 custom key 属于另一频道，协调器保留本地、不应用远端，并把具体拒绝原因写入该频道同步错误状态。 | Coordinator + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.keep-local.does-not-mutate-waveforms` | 用户在整频道冲突弹窗选择保留当前配置时，只生成/上传当前本地快照；波形主记录、关键帧和槽位均不得被远端快照改写。 | Coordinator + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.cloud-apply.keyed-same-name-different-key-replaces-local-custom` | 完整 key 响应中，本地同名 custom 的 key 与远端不同：删除本地行及其旧引用，以远端 key 新建 custom，并使最终槽位引用新 ID。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.cloud-apply.keyed-rename-preserves-referenced-old-key` | 完整 key 响应同时声明“同名新 key”与“旧 key 改名”时，先按 key 保留并改名旧行，再新建新 key；不得因槽位处理顺序删掉仍被远端引用的旧 key。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.keyed-name-swap-is-atomic` | 两个既有 custom key 交换名称时，应用必须在一个事务内临时让出名称并完成交换，不能触发 custom 名称唯一索引的中间态失败。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.keyed-name-swap-rolls-back-on-slot-failure` | 已临时让名并完成 key 身份更新后，如最终槽位替换失败，整个事务必须回滚，两个本地名称均恢复到应用前状态。 | Repository + 内存 Drift + SQLite trigger | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-same-name-custom-overwrites-content` | 无 key 历史响应中，同名 custom 原地保留本地 ID/key，但名称、时长、关键帧更新为远端内容。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-new-custom-generates-local-key` | 无 key 历史响应中无同名 custom 时，新增 custom 必须生成本地 `custom:` key，并由远端槽位引用。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.legacy-official-wins-over-same-name-custom` | 无 key 历史响应的名称同时命中本地官方与 custom 时，必须引用官方波形；不得把官方槽位当作 custom 覆盖。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-complete-custom-metadata` | 远端 custom 同时提供 `kind`、`createdAt`、`updatedAt` 时可被兼容解析并正确应用；本地记录的创建/更新时间仍按本地写入语义生成，不能复用远端时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-custom-metadata-all-missing` | 远端 custom 缺失 `kind`、`createdAt`、`updatedAt` 时按历史兼容规则解析为 custom；新建时间使用当前时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.accepts-partially-missing-custom-metadata` | 远端 custom 仅缺少部分 `kind` / `createdAt` / `updatedAt` 时，按字段级兼容规则应用；既有行保留本地创建时间，更新操作使用本地写入时间。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.local-duplicate-custom-auto-deduplicates-before-apply` | 本地同频道存在重复规范化名称 custom 时，云端应用在同一事务内按初始化规则保留最新项、删除旧项，再继续成功应用远端快照。 | Repository + 内存 Drift + SQLite 脏数据 | ✅ | 同上 |
| `controller.config.cloud-apply.protects-local-change-after-dialog-guard` | 弹窗基线后的本地 revision 变化（即使 hash 恰好相同）禁止云端覆盖；最新远端 pending 与本地 outbox 均保留 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.startup.deduplicates-current-session` | 同一 session/generation 的并发启动复用同一组请求，不重复 GET 或写同步状态 | Service + fake API | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.resolution.cloud-refetches-latest-snapshot` | 用户选择云端后重新 GET 对应频道，并应用该次请求返回的最新远端快照，而非弹窗打开时的旧快照 | Service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.cloud-apply.preserves-local-save-during-refetch` | 受控 GET 返回前发生本地保存时，云端选择返回 `localChanged`，不覆盖本地槽位且保留最新本地上传队列 | Service + controllable future + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.use-cloud.discards-response-after-account-switch` | 用户选择使用云端后 GET 迟到，账号切换使 lease 失效；不得应用远端波形、写 pending 或记录同步失败，结果标记为取消。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.use-cloud.discards-completed-response-before-apply-after-account-switch` | GET 已完成、但协调器尚未解码/应用前账号切换时，必须仍以旧 lease 取消；不得写波形、槽位或同步失败状态。 | Service + controllable future + `SessionLifecycle` | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.startup.respects-thirty-minute-ttl` | 最近成功检查未过 30 分钟时不拉取；过期、无成功记录或上次失败时重新拉取 | Repository + 可控时间 | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.startup.discards-stale-session-result` | A 的 GET 未完成即退出或切换 B 时，A 的迟到响应不得写入数据库；旧任务结束后 B 自动补启动一次 | Service + fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.session.stale-cloud-response-cannot-write-new-user-storage` | 旧账号“使用云端”请求迟到；真实 `UserStorageNotifier` 已切换到第二账号库后才返回时，第二账号的波形、常用槽位、同步状态及本地上传队列均不得被旧响应写入。 | Provider + `UserStorageNotifier` + 可控 API + 两个隔离内存 Drift 用户库 | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.config.keep-local.retains-pending-after-upload-failure` | POST 失败、异常或非 `0`/`200` 时不清 pending/处理记录；成功后才清除对应通道 | Service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.keep-local.discards-post-completion-after-account-switch` | 用户选择保留本地后 POST 迟到，账号切换使 lease 失效；不得完成/清除旧 outbox，结果标记为取消。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.keep-local.cancelled-keeps-pending-remote-and-is-silent` | 保留本地 POST 等待期间账号切换时，除 outbox 外，原待确认远端快照也必须保留；不得触发状态回调或被页面展示为同步失败。 | Service + controllable fake API + `SessionLifecycle` + callback spy | ✅ | 同上 |
| `controller.config.local-edit.does-not-clear-remote-pending-after-account-switch` | 编辑开始时捕获的 lease 在保存完成前失效后，不得清理旧账号的待确认远端快照，也不得发布同步状态变更。 | Service + `SessionLifecycle` + 内存 Drift + callback spy | ✅ | 同上 |
| `controller.config.local-edit.does-not-refresh-data-after-account-switch` | 编辑开始时捕获的 lease 在保存完成前失效后，不得发布 `ControllerConfigurationReadRefresh` 或刷新旧页面 Provider。 | Service + `SessionLifecycle` + callback spy | ✅ | 同上 |
| `controller.config.upload.coalesces-latest-local-revision` | 同频道连续修改只保留最终 revision；旧请求迟到返回不得清除最新待上传状态 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_sync_test.dart` |
| `controller.config.upload.restores-pending-after-restart` | 重建 Repository/协调器后，持久化的本地出站快照与 revision 仍被读取，并在新会话启动时继续尝试上传 | Service + fake API + 两阶段内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.upload.retries-after-network-recovery` | 首次 POST 网络失败后保留队列；同一会话后续显式 flush 或下一会话启动在网络恢复后上传成功并清空队列 | Service + 可切换 fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.upload.coalesces-concurrent-retry-triggers` | 网络恢复与重复进页等并发重试触发复用同一轮上传；同一频道只发送一次 POST | Service + controllable futures + 内存 Drift | ✅ | 同上 |
| `controller.config.upload.late-old-completion-keeps-newer-revision` | revision N 的 POST 未完成期间产生 N+1；N 迟到成功后不得清除 N+1，最终仅 N+1 可完成清队列 | Service + controllable futures + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.upload.discards-post-completion-after-account-switch` | 网络恢复重试的 POST 迟到，账号切换使 lease 失效；不得完成 outbox 或继续发送下一 revision。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.upload.cancelled-post-does-not-drain-newer-revision` | revision N 的 POST 等待期间产生 N+1 后账号切换；N 返回不得完成 N、不得递归发送 N+1，两个 pending 保护条件均保持。 | Service + controllable fake API + `SessionLifecycle` | ✅ | 同上 |
| `controller.config.screen.renders-local-cards-during-remote-check` | pending/远端检查加载、失败或超时时，摇摆和震动卡片始终由本地 Provider 显示，不出现整页空白 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.merges-channel-update-dialog` | 两通道均有差异时仅显示一个合并确认弹窗；单通道只显示对应更新文案 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.defers-dialog-while-editing-or-blocked` | 非控制器页、后台、编辑/保存中或已有 Dialog 时不弹窗；条件恢复且 pending 仍有效后才提示 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.editing.remote-result-defers-then-cancel-reconciles` | 编辑期间远端 GET 返回只保存 deferred pending；取消编辑后按当前本地 hash 对账，仍不同才提示、已追平则清除 | Service + controllable futures + `WaveformConfigEditingSession` + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.editing.remote-result-save-discards-stale-pending` | 编辑期间远端 GET 返回后保存本地修改；保存标记本地优先并弃用旧远端 pending，旧响应不得再次创建确认冲突 | Service + controllable futures + `WaveformConfigEditingSession` + 内存 Drift | ✅ | 同上 |
| `controller.config.screen.processing-locks-actions` | 用户确认本地选择后显示公共处理弹窗；遮罩和系统返回不能中断或重复触发处理，结束后才关闭 | Widget + controllable futures + Provider override | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.config.screen.account-switch-dismisses-stale-confirmation` | 已显示远端配置确认框时账号切换：必须主动关闭旧账号弹窗；不得继续进入“使用云端”或“保留本地”流程，也不得刷新旧页面卡片或显示同步结果。 | Widget + controllable future + `SessionLifecycle` + Provider override | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.config.screen.account-switch-during-confirmation-preparation-is-silent` | 待处理远端快照/本地 guard 尚在读取时账号切换：旧读取即使随后完成，也不得再显示确认框、刷新旧页面或显示同步结果。 | Widget + 可控 Repository future + `SessionLifecycle` + Provider override | ✅ | 同上 |
| `controller.config.screen.keep-local-cancelled-by-account-switch-is-silent` | 用户已点击“保留本地”、首个 POST 尚未返回时切换账号；进度框必须关闭且页面保留，不得显示成功/失败、刷新旧页面或继续上传另一频道。 | Widget + 可控 POST + `SessionLifecycle` + Provider override | ✅ | 同上 |
| `controller.config.screen.partial-result-refreshes-success-only` | 两频道处理时一成功一失败：处理弹窗关闭后仅成功频道发布读取刷新，失败频道保留出站队列，并展示明确的部分失败提示 | Widget + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.read-refresh.cloud-apply-refreshes-providers` | 云端事务成功提交后发布 `ControllerConfigurationReadRefresh`，`waveforms`、全量/按频道常用槽 Provider 自动重新读取；事务失败时 revision 和读取结果不变 | Provider + 内存 Drift + provider listener | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.config.read-refresh.local-edit-refreshes-providers` | 常用槽编辑或自定义波形保存成功后发布 `ControllerConfigurationReadRefresh`，相关 Provider 刷新；上传失败不改变已提交卡片数据 | Provider + 内存 Drift + provider listener | ✅ | 同上 |
| `controller.config.read-refresh.legacy-sync-refreshes-only-on-success` | 旧远端同步入口仅在至少一个频道实际同步成功时发布 `ControllerConfigurationReadRefresh`；双频道失败时不刷新 | Provider + fake API + 内存 Drift + provider listener | ✅ | 同上 |
| `controller.configuration-read-refresh.starts-at-zero-and-publishes-monotonically` | `ControllerConfigurationReadRefresh` 在每个 ProviderContainer 内从 `0` 开始；每次显式的提交后发布都只递增一次并返回相同 revision。事务是否已提交由调用方边界测试保证，组件本身不伪造数据库事务状态。 | ProviderContainer + Notifier | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.configuration-read-refresh.notifies-listeners-once-per-publication` | 每次 `publishCommittedChange()` 必须恰好向订阅者发布一个连续 revision；初始订阅、连续两次发布的序列为 `[0, 1, 2]`，不得跳号或重复通知。 | ProviderContainer + provider listener | ✅ | 同上 |
| `controller.configuration-read-refresh.is-isolated-per-provider-container` | 不同 ProviderContainer 的刷新 revision 彼此隔离；一个容器提交后另一个容器仍保持自己的初始 revision，避免跨会话/测试容器串扰。 | 两个 ProviderContainer + Notifier | ✅ | 同上 |
| `controller.configuration-read-refresh.mutation-provider-publishes-after-changed-commit` | `waveformMutationCoordinatorProvider` 必须将实际发生频道变更的提交结果接到当前 Container 的 refresh notifier；Coordinator 成功返回后 revision 恰为 `1`。 | Provider override + Repository stub + Notifier | ✅ | 同上 |

### 备注：当前实现

`waveforms` 表当前包含 `kind`（`official` / `custom`）、`officialKey`、`contentRevision` 与过渡兼容字段 `isBuiltIn`。领域层通过 `effectiveKind` 兼容旧数据：`kind == custom` 或 `isBuiltIn == false` 的记录视为自定义，其余视为官方。

配置页按当前频道和 `WaveformPolicy` 分组：官方项进入“官方预设”，自定义项进入“自定义预设”；名称不再是 UI 分组条件。官方项无编辑入口，普通 Repository CRUD 也会拒绝修改或删除；自定义项可编辑、可删除。

- Repository 在未知 officialKey 或频道不匹配时只会返回失败、保持本地数据不变；随后 syncWaveformsFromRemote() 这个 Provider 层流程才会对失败频道执行本地兜底。用户主流程的描述是对的，但不是 Repository 单独承担兜底。
- 没有任何官方记录时，写入整套离线目录。
- 已有历史官方记录时，只对通道和名称均精确匹配的记录补 `officialKey`，并保留本地 `id` 和 `favorite_slots` 关联。
- 当前离线 `officialKey` 仍由“通道 + 列表序号”生成；目录重排前应改为每条预设显式声明固定 key，否则不能保证跨版本稳定。
- `OfficialWaveformSyncService` 已能接收已校验的 `OfficialWaveformChange`；`upsert` 按 `officialKey` 原地更新，`delete` 删除关联常用槽位后删除波形。真实官方目录网络协议尚未接入。

- 上传远程时官方槽位携带 `officialKey`；拉取时带 `officialKey` 的槽位只按该稳定身份引用同频道本地官方行，远端名称和关键帧均不覆盖官方内容。旧后端尚未携带 key 时，客户端兼容地按同频道本地名称复用既有官方或自定义行，并始终以本地内容为准；本地完全没有同名项时才创建远端自定义波形。
- 未知 key 或频道不匹配拒绝该频道的整份常用配置，并只对该失败频道执行本地兜底；另一个频道仍可独立同步成功。


<br>
<br>

## 三、组件测试

本节按 [Controller 控制器实现文档](../implementation/Controller控制器.md) 的顶层分类组织：服务层、基础设施层和其他组件。产品流程中的组件用例仍在相应业务场景登记，并在本节标明归属。

<br>

### 3.3 其他组件

#### 3.3.1 业务规则层

##### 3.3.1.0 外部入口焦点策略 `ControllerEntryFocusPolicy`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.entry-focus.prefers-first-active-strength-in-input-order` | 多个产品均有有效强度输出时，Policy 必须返回输入排序中的第一个；不得识别或硬编码产品名称。 | Pure Dart | ✅ | `test/features/controller/application/services/controller_entry_focus_policy_test.dart` |
| `controller.entry-focus.prefers-active-strength-over-earlier-connection` | 较早产品仅 ready、较晚产品有有效强度输出时，强度输出优先。 | 同上 | ✅ | 同上 |
| `controller.entry-focus.uses-first-ready-connection-when-no-output` | 没有有效输出时，只按输入排序选择第一个 ready 产品。 | 同上 | ✅ | 同上 |
| `controller.entry-focus.falls-back-to-connect-device` | 没有强度输出也没有 ready 产品时，返回新增设备页焦点。 | 同上 | ✅ | 同上 |
| `controller.entry-focus.missing-facts-falls-back-to-connect-device` | 有序产品缺少运行时事实时按未命中处理，不能复用旧事实或臆测产品页。 | 同上 | ✅ | 同上 |

##### 3.3.1.1 官方预设匹配判定 `OfficialIdentityClassifier`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.official-identity.exact-official-key-matches` | 本地行即使 `kind=custom`，其非空 `officialKey` 精确命中已校验 Authority 时仍输出 `official`、命中的 Authority key 与 `officialKeyMatched` 原因。 | Domain | ✅ | `test/features/controller/domain/services/official_identity_classifier_test.dart` |
| `controller.official-identity.waveform-key-matches-legacy-row` | 历史行缺少 `officialKey`、但 `waveformKey` 精确命中 Authority 时输出 `official`，保证旧行可被稳定身份识别。 | Domain | ✅ | 同上 |
| `controller.official-identity.official-key-wins-over-conflicting-waveform-key` | `officialKey` 与 `waveformKey` 同时精确命中不同 Authority 项时，必须优先使用 `officialKey`，避免旧 `waveformKey` 覆盖显式官方身份。 | Domain | ✅ | 同上 |
| `controller.official-identity.accepts-validated-legacy-key-alias` | 旧持久化 key 在显式别名表中映射到当前存在的 Authority key 时，输出该官方身份与 `legacyKeyAliasMatched` 原因。 | Domain | ✅ | 同上 |
| `controller.official-identity.accepts-legacy-alias-from-waveform-key` | 缺少 `officialKey` 的历史行可通过 `waveformKey` 查询显式别名并匹配当前 Authority，保证旧稳定身份的兼容路径。 | Domain | ✅ | 同上 |
| `controller.official-identity.rejects-alias-to-missing-authority-key` | 别名目标不在当前 Authority 时不得视为官方匹配；保留为 `unrecognizedHistoricalOfficial`，避免失效别名制造错误映射。 | Domain | ✅ | 同上 |
| `controller.official-identity.classifies-unknown-official-history` | `kind=official` 且 key 未命中 Authority 时输出 `unrecognizedHistoricalOfficial` 与官方历史证据原因，不伪造匹配 key。 | Domain | ✅ | 同上 |
| `controller.official-identity.ignores-deprecated-is-built-in` | 单独的历史 `isBuiltIn=true` 不得作为官方证据；具备明确 custom 身份的行仍输出 `custom`。 | Domain | ✅ | 同上 |
| `controller.official-identity.classifies-unknown-official-namespace-key-as-history` | `kind=custom` 但 `waveformKey` 使用未知 `official.` 命名空间时，输出 `unrecognizedHistoricalOfficial`；不得因 `kind` 误标而归为 custom。 | Domain | ✅ | 同上 |
| `controller.official-identity.classifies-explicit-custom` | `kind=custom` 且不存在官方 key/命名空间证据时输出 `custom` 与 `explicitCustom` 原因。 | Domain | ✅ | 同上 |
| `controller.official-identity.trims-blank-official-key` | 空白 `officialKey` 按缺失处理；带合法 custom key 的行仍输出 `custom`，不制造 ambiguous 身份。 | Domain | ✅ | 同上 |
| `controller.official-identity.classifies-conflicting-identity-as-ambiguous` | `kind=custom` 却携带未知非 custom 的 `officialKey` 等冲突证据时输出 `ambiguous`，不得自动归为 custom 或官方。 | Domain | ✅ | 同上 |
| `controller.official-identity.kind-official-alone-is-history-evidence` | 不携带 `officialKey` 或 `waveformKey` 的 `kind=official` 行仍输出 `unrecognizedHistoricalOfficial`，单独保护 `kind` 这一历史官方证据分支。 | Domain | ✅ | `test/features/controller/domain/services/official_identity_classifier_test.dart` |
| `controller.official-identity.official-key-namespace-is-history-evidence` | `kind=custom` 但 `officialKey` 使用未知 `official.` 命名空间时输出 `unrecognizedHistoricalOfficial`，覆盖与 `waveformKey` 独立的官方命名空间分支。 | Domain | ✅ | 同上 |
| `controller.official-identity.trims-non-empty-keys-before-match` | 带首尾空格的非空 `officialKey`、`waveformKey` 或历史别名 key 规范化后，仍按精确 Authority/别名匹配，避免存储格式差异导致误分类。 | Domain | ✅ | 同上 |
| `controller.official-identity.official-key-alias-wins-over-waveform-key-alias` | 两个持久化 key 均通过别名映射到不同 Authority 项时，优先采用 `officialKey` 对应别名，保证别名遍历顺序成为受保护合同。 | Domain | ✅ | 同上 |
| `controller.official-identity.exact-match-wins-over-alias` | 一侧 key 仅能通过别名匹配、另一侧 key 可精确命中 Authority 时，必须优先精确命中，防止别名覆盖当前稳定身份。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.2 对账处理生成器 `OfficialCatalogDiffPlanner`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.official-catalog-diff.retains-content-identical-row` | 唯一且内容完全一致的同频道官方候选保留原 ID，不产生写入、删除或槽位计划。 | Domain | ✅ | `test/features/controller/domain/services/official_catalog_diff_planner_test.dart` |
| `controller.official-catalog-diff.inserts-missing-authority-row` | Authority key 没有本地候选时输出 `insertOfficial` 和缺失诊断。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.updates-damaged-content-in-place` | 同频道唯一候选内容损坏时输出 `updateInPlace`，保留既有数据库 ID。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.updates-each-authoritative-content-field` | 稳定 key、时长、间隔、延迟、身份字段、revision、内置标记或关键帧任一损坏均触发原地更新；关键帧仅重排不应误更新。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.prefers-exact-content-over-newer-duplicate` | 多行候选中，内容完全一致行优先于更新时间更晚的损坏行；其余行进入删除计划。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.chooses-newest-then-largest-id-survivor` | 没有内容完全一致行时，按 `updatedAt` 最新、再 ID 最大选择唯一原地更新 survivor。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.applies-survivor-tie-breakers-to-identical-rows` | 多个内容完全一致行仍按 `updatedAt` 最新、再 ID 最大保留唯一行，避免输入顺序决定结果。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.prefers-dated-survivor-over-null-timestamp` | 内容均不匹配时，非空且较新的 `updatedAt` 必须优先于空时间，避免 null 值意外成为 survivor。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.delegates-same-channel-candidates-to-survivor-selector-with-authority-priority` | 接入后同 key 同频道候选必须调用注入的 `WaveformDuplicateSurvivorSelector`，并把内容一致行标为 `preferred`、其他行标为 `normal`；不能在 Planner 内恢复私有排序。 | Domain | ✅ | `test/features/controller/domain/services/official_catalog_diff_planner_test.dart` |
| `controller.official-catalog-diff.replaces-wrong-channel-candidate-with-authority` | `officialKey` 命中但本地频道错误时删除该行和其槽位引用、插入 Authority 行，绝不跨频道 remap。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.delegates-known-candidate-cleanup-to-resolution-planner` | 已选 survivor 的重复/错频道 loser 必须调用注入的 `WaveformDuplicateResolutionPlanner`；Planner 只合并其删除、失效和 remap 输出，不重复自行计算。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.uses-a-virtual-authority-target-for-wrong-channel-only-candidates` | 本地仅有错频道候选而 Authority 需新增时，传给 Resolution Planner 的 survivor 必须无持久化 ID、但携带 Authority 稳定 key；不能把任一错频道行误当目标。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.remaps-same-channel-duplicate-slots-by-stable-key` | 同 key 同频道重复行被删除且有槽位引用时，输出 source ID 到保留/新增行稳定 `waveformKey` 的频道受限 remap 候选。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.never-remaps-a-wrong-channel-row` | 即使同 key 另有健康 survivor，错频道行及其槽位引用只能删除，不得输出跨频道 remap 候选。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.preserves-authority-channel-in-mixed-output` | 摇摆缺失、震动重复且内容损坏的混合输入中，新增行、原地更新目标和 remap 候选分别保留其对应 Authority 频道，不得串频道。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.never-remaps-wrong-row-with-forged-target-slot` | 错频道本地波形即使被伪造为目标频道槽位引用，也只能删除槽位，绝不据槽位频道产生跨频道 remap。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.deduplicates-slot-remap-candidates-and-binds-channel` | 一个删除波形被多个槽位引用时只输出一个 source ID/remap 候选；候选携带 Authority 频道。无槽位引用的删除行不产生槽位计划。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.excludes-custom-from-official-groups` | Classifier 标为 custom 的本地行不得进入官方分组、删除或槽位清理；缺失的 Authority 行仍独立补插。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.deletes-unrecognized-official-history-and-slots` | 未被 Authority 消费的历史官方候选删除其波形与关联槽位，且不转换为 custom。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.does-not-delegate-unrecognized-history-to-duplicate-components` | 未识别/Authority 未消费历史行不是“有 Authority 目标的重复组”；必须维持原删除路径，不得调用 survivor 或 resolution 组件并伪造 remap。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.deletes-ambiguous-or-authority-unknown-classifications` | `ambiguous` 或 Classifier 给出不存在 Authority key 的官方结果均作为未消费候选删除，不能进入官方对账或转为 custom。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.accepts-classifier-alias-result` | Planner 仅消费 Classifier 给出的 Authority key；历史别名命中无需 Planner 重新推导身份即可原地修复。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.rejects-invalid-authority-input` | 空 key、空稳定 waveform key、原始或 trim 后重复的 Authority officialKey 在计划前明确拒绝。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.emits-diagnostics-for-every-repair-decision` | 保留、原地更新、重复删除、错频道删除和未识别删除均输出对应诊断及关键关联 ID。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.snapshots-input-and-returns-immutable-plan` | 输入列表之后被修改不得影响计划；所有输出集合不可变。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.supports-a-single-pass-favorite-slot-iterable-during-duplicate-resolution` | Planner 在索引槽位后仍需把同一槽位快照传给 Resolution Planner；单次迭代 Iterable 中的 duplicate 槽位仍必须产生删除/remap，不能因二次遍历丢失。 | Domain | ✅ | 同上 |
| `controller.official-catalog-diff.reconciles-each-authority-key-independently` | 一个频道/key 已健康时，另一 Authority key 缺失只补自身，不重建已健康行。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.3 槽位规则 `FavoriteSlotNormalizer`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot.plan.configuration-requires-positive-page-and-slot-counts` | 槽位规整器拒绝非正页数或每页槽位数，避免配置导致所有槽位被静默判为无效。 | Domain | ✅ | `test/features/controller/domain/services/favorite_slot_normalizer_test.dart` |
| `controller.favorite-slot.plan.uses-configured-page-and-slot-bounds` | 自定义页数与每页容量同时控制候选清理和编辑满页判定，不能仍使用默认 3×4 边界。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-compacts-valid-slots` | 对账候选保留原页顺序并将每页位置压缩为从 0 连续。 | Domain | ✅ | `test/features/controller/domain/services/favorite_slot_normalizer_test.dart` |
| `controller.favorite-slot.plan.reconciliation-resolves-same-position-conflicts-deterministically` | 损坏数据中同页同位置引用不同波形时，按稳定波形 ID 顺序规整，避免修复结果依赖输入遍历顺序。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-drops-invalid-cross-channel-and-duplicate-references` | 对账清理跨频道、越界、失效及重复引用。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-adds-an-eligible-waveform-to-the-requested-page` | 编辑新增合格波形时写入指定页并生成计划。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejects-invalid-additions` | 编辑新增对非法页、不可用或已配置波形返回明确拒绝。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejects-adding-to-a-full-page` | 满页新增被拒绝且不改变现有槽位。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejects-removing-the-last-valid-slot` | 用户编辑不可删除最后一个有效槽位。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-removes-and-compacts-when-another-slot-remains` | 删除后仍有槽位时正常应用并压缩。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-replaces-an-existing-slot` | 指定位置替换为新的可用波形。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-replacing-with-the-current-waveform-is-idempotent` | 将槽位替换为其当前波形时视为合法幂等操作，不得误判为重复引用。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejects-invalid-replacement-target-or-waveform` | 不存在位置、不可用或重复替换目标均被拒绝。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-add-repairs-an-empty-draft-with-the-user-selected-waveform` | 当前槽位已全部失效时，合法 Add 必须以用户明确选择的波形在其指定页第 0 格恢复真实槽位；不得猜测默认项。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-does-not-repair-an-empty-draft-with-remove-or-replace` | 空草稿只允许合法 Add 恢复；删除或替换不得伪造槽位，仍返回 `minimumSlotUnresolved`。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-does-not-repair-an-empty-draft-with-an-invalid-add` | 空草稿上的非法页或不可引用 Add 必须明确拒绝并保持空，不能因“恢复入口”绕过页码和候选资格校验。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-restores-authority-default-layout-for-an-empty-candidate` | 对账空候选按明确 Authority 顺序恢复连续默认布局。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-restores-authority-defaults-after-all-candidates-are-invalid` | 对账候选均被判为失效后，仍按明确 Authority 默认布局重建频道。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-does-not-use-authority-defaults-when-a-valid-candidate-remains` | 候选仍有效时不得覆写为 Authority 默认布局。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-requires-minimum-slot-resolution-without-valid-authority-defaults` | 默认布局缺失、跨频道或 Authority 不可用时阻断写入。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-limits-authority-default-layout-to-twelve-slots` | Authority 默认项超过三页容量时只连续写入前 12 项。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.request-snapshots-input-and-returns-an-immutable-plan` | 构造请求后，调用方再修改候选槽位或可引用波形集合不得影响计划；索引、输出槽位与诊断集合均不可变。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejects-a-known-waveform-from-another-channel` | 编辑新增/替换时，即使波形 ID 存在，只要其频道不匹配当前频道也必须拒绝。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.edit-rejection-retains-diagnostics-for-invalid-current-slots` | 编辑被拒绝时仍保留当前槽位规整阶段产生的清理诊断，不能因拒绝路径丢失修复证据。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-rejects-an-otherwise-known-cross-channel-waveform` | 可引用索引中存在、但频道属于另一通道的波形不得被当前频道槽位引用，并记录频道不匹配原因。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-reports-each-discarded-candidate-reason` | 槽位频道、页/位置、波形缺失、波形频道与重复引用等每种清理路径都输出稳定诊断原因。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.request-rejects-duplicate-eligible-waveform-ids` | 最终可引用波形索引拒绝重复 ID，避免同一 ID 的频道元数据被静默覆盖。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.always-identifies-request-channel` | `applied`、编辑拒绝、最后槽位删除拒绝与最小槽位未解决等全部结果均携带请求频道；空 slots 时 Applier 也能确定唯一写入目标。 | Domain | ✅ | 同上 |
| `controller.favorite-slot.plan.reconciliation-applies-unified-waveform-slot-impacts-before-layout` | 官方/custom 汇总后的失效与同频道 remap 候选必须先作用于原槽位，再执行去重、连续位置规整；不可由任一波形 Planner 直接写槽位。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.4 权威数据校验 `OfficialCatalogSnapshotValidator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
以下合同均已由可索引的 Domain 测试直接验证；每个测试独立构造包含摇摆、震动的候选目录，除非该合同专门验证缺失频道。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.official-catalog-snapshot.accepts-complete-authority` | 摇摆、震动均有合法官方项时返回 `ValidOfficialCatalogSnapshot`，`authorityByKey` 含完整目录且不遗漏任一项。 | Domain | ✅ | `test/features/controller/domain/services/official_catalog_snapshot_validator_test.dart` |
| `controller.official-catalog-snapshot.canonicalizes-blank-waveform-key` | 原始空白 `waveformKey` 合法；成功快照将其规范为 trim 后的 `officialKey`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.canonicalizes-trimmed-keys` | 带首尾空格但内容相同的 `officialKey` 与非空 `waveformKey` 通过校验；输出两者均为无空格的稳定 key。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.accepts-bundled-authority` | 当前 `BundledOfficialWaveformCatalog.buildAll()` 可直接成为有效 Authority，兼容 bundled 原始空 `waveformKey`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.snapshots-input-and-returns-immutable-output` | 调用后修改输入列表不影响快照；`waveforms`、`authorityByKey` 与无效结果 `issues` 均不可写。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-empty-catalog` | 空目录仅返回 `emptyCatalog`，不得产生可用 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-missing-swing-channel` | 仅震动目录时报告 `missingChannel(swing)`，不得降级为单频道 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-missing-vibration-channel` | 仅摇摆目录时报告 `missingChannel(vibration)`，不得降级为单频道 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-blank-official-key` | `officialKey=null`、空串或全空白均报告 `officialKeyBlank`；不能由 `waveformKey` 补造官方身份。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-duplicate-normalized-official-key` | 不同原始格式 trim 后重复的 `officialKey` 必须报告 `officialKeyDuplicate`，不建立覆盖式索引。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-channel-mismatched-or-incomplete-official-key` | `officialKey` 的频道与行频道不一致，或仅为 `official.<channel>.` 无后缀时均报告频道 key 异常。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-conflicting-waveform-key` | 非空 `waveformKey` 与 trim 后 `officialKey` 不同必须报告 `officialKeyWaveformKeyMismatch`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-blank-name` | 名称为空或全空白时报告 `nameBlank`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-non-official-kind` | `kind=custom` 的候选不得成为 Authority，报告 `kindNotOfficial`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-built-in-flag-false` | 兼容字段 `isBuiltIn=false` 时报告 `builtInFlagFalse`，防止非内置数据进入官方目录。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-missing-or-nonpositive-revision` | `contentRevision` 缺失、为 0 或负数时分别报告 revision 异常；负数边界必须有直接断言。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-nonpositive-timing` | `durationMs` 或 `signalIntervalMs` 为 0、负数时拒绝；`signalDelayMs` 为负数时拒绝。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.accepts-timing-boundaries` | 合法的最小正时长/间隔、0 延迟与正延迟均可通过，不误伤边界合法目录。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-empty-keyframes` | 空关键帧列表报告 `keyframesEmpty`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-duplicate-keyframe-time` | 同一波形内两个或以上关键帧具有相同 `timeMs` 时报告重复时间。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.allows-nonzero-first-but-rejects-decreasing-keyframe-time` | Authority 上下文兼容 bundled 的非零首帧，但后续时间倒退仍必须报告非严格递增。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-duplicate-official-display-names-per-channel` | 同频道 official 的 trim 后显示名重复时，必须经集合校验报告 `displayNameDuplicate`，不得成为 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-keyframe-time-outside-duration` | 关键帧 `timeMs < 0` 或 `timeMs > durationMs` 时拒绝；分别断言下界与上界越界。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.rejects-keyframe-value-outside-range` | 关键帧值 `< 0` 或 `> 100` 时拒绝；分别断言下界与上界越界。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.accepts-keyframe-boundaries` | `timeMs=0`、`timeMs=durationMs`、值 0 与 100 均是合法边界，能够生成 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.reports-row-diagnostic-location` | 行级问题包含原始行索引与 trim 后可用的 `officialKey`；避免修复日志无法定位损坏目录项。 | Domain | ✅ | 同上 |
| `controller.official-catalog-snapshot.collects-all-issues-without-partial-authority` | 多行、多类型错误时返回全部可发现的精确问题集合，且结果只能是 `InvalidOfficialCatalogSnapshot`，绝不附带部分 Authority。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.5 常用槽校验 `FavoriteSlotValidator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot-validation.accepts-valid-slots-and-returns-immutable-snapshots` | 位置、引用及频道均正确的槽位保留为有效项；请求快照和两个输出列表不可被外部修改。 | Domain | ✅ | `test/features/controller/domain/services/favorite_slot_validator_test.dart` |
| `controller.favorite-slot-validation.rejects-out-of-range-position-with-every-applicable-reason` | 页码、位置同时越界时排除该槽位，并同时保留两个失败原因。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.rejects-missing-and-cross-channel-waveform-references` | 无法解析的波形引用与可解析但频道不一致的引用分别报告准确原因。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.marks-every-slot-in-duplicate-position-and-waveform-groups` | 同一位置或同一波形的所有冲突参与者均标记无效，Validator 不根据输入顺序选保留项。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.rejects-invalid-request-configuration-and-duplicate-index-ids` | 非正布局容量和重复可引用波形 ID 在开始校验前被明确拒绝，避免产生不确定索引。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.accepts-empty-snapshot` | 空槽位快照是合法输入，返回两个空且不可变的输出集合，不伪造默认槽位或错误。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.accepts-layout-upper-boundaries` | `page=pageCount-1`、`index=slotsPerPage-1` 的合法槽位必须保留，防止把最后一页/位误判为越界。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.rejects-each-layout-boundary-direction` | 页码与位置的负数、恰好等于上限两侧分别报告对应原因；不以同时越界用例替代单边界断言。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.permits-position-reuse-across-channels` | swing、vibration 可各自在相同页码和位置放置槽位；位置唯一性只在同一频道内成立。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.retains-unaffected-valid-slots-in-input-order` | 混合有效、缺失引用、错频道及重复项时，仅无原因槽位进入 `validSlots`，并保持原始输入相对顺序。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.reports-all-independent-reasons-for-one-slot` | 单一槽位同时位置越界、引用缺失并参与重复组时，`reasons` 收集全部独立原因而非遇到首个错误即停止。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.flags-cross-channel-duplicate-waveform-globally` | 同一 `waveformId` 即使被不同频道槽位引用，也必须报告全局 `duplicateWaveform`；错频道参与者同时保留其频道不匹配原因。 | Domain | ✅ | 同上 |
| `controller.favorite-slot-validation.validates-the-final-normalized-plan-without-rewriting-it` | 对 Normalizer 已生成的 `FavoriteSlotPlan` 做最终引用/频道/位置校验，只返回有效性和 violations，不重新规整或改变计划。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.6 常用配置比较器 `WaveformConfigSnapshotComparator`

以下用例覆盖纯比较器的等价语义、差异分类、规范化与防御性输入检查；均已由独立 Domain 测试覆盖。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-config-comparison.accepts-equivalent-semantic-snapshots-in-different-list-orders` | 同频道快照仅 slots 列表顺序不同但各位置语义相同时，按位置规范化后返回 `equivalent` 与稳定 canonical hash。 | Domain | ✅ | `test/features/controller/domain/services/waveform_config_snapshot_comparator_test.dart` |
| `controller.waveform-config-comparison.preserves-input-channel-in-both-result-types` | 对摇摆、震动分别比较相等与不等快照时，`equivalent`、`different` 的 `channel` 均精确保留请求频道，不串频道。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.accepts-two-empty-configurations` | 两侧均为空配置时返回 `equivalent`，不会因空集合、缺少非空槽位或 hash 初始化差异制造冲突。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.ignores-local-storage-only-custom-metadata` | 自定义波形的 `waveformKey`、创建时间、更新时间等本地存储元数据不同，不得制造远程常用配置冲突。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.does-not-mutate-input-snapshots` | 比较过程中排序、索引或计算 hash 不得改写调用方提供的 slots 列表及其中对象；同一输入可重复比较并得到相同结果。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-empty-or-nonempty-and-stable-slot-moves-as-layout-changes` | 官方项在不同位置出现或槽位由空变非空时，输出 `slotLayoutChanged`，不误报官方引用或自定义内容变化。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-custom-stable-move-as-layout-change` | 内容不变的自定义项移动到另一位置时标记 `slotLayoutChanged`；不能因使用自定义内容作为稳定身份而漏报位置变化。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-an-official-key-change-without-falsely-calling-it-layout` | 同一位置官方 `officialKey` 改变时，仅标记 `officialReferenceChanged`；位置仍被占用不应误判布局变化。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-official-custom-identity-switch-in-both-directions` | 官方→自定义、自定义→官方均标记 `officialReferenceChanged`，且都不当作空位布局变化。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-custom-slot-swaps-as-layout-and-content-changes` | 两个自定义项互换位置时同时反映布局与当前位置内容变化，不能丢失任一差异维度。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-custom-name-change-without-keyframe-change` | 同一位置仅自定义名称不同、关键帧相同时，准确标记 `customWaveformChanged`；防止实现只比较关键帧。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-custom-keyframe-change-without-name-change` | 同一位置名称相同、关键帧值/长度不同，准确标记 `customWaveformChanged`；防止实现只比较名称。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-custom-content-changes-without-falsely-calling-them-layout` | 同一位置自定义名称和关键帧均不同，仅标记 `customWaveformChanged`，不误报布局变化。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.reports-independent-difference-categories-together` | 同一次比较中布局、官方引用和自定义内容均变化时，三个分类均为真，且两侧 canonical hash 不同。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.rejects-cross-channel-input-before-comparing` | 两个快照频道不同立即拒绝，不返回可能被同步协调器误当作可应用的比较结果。 | Domain | ✅ | 同上 |
| `controller.waveform-config-comparison.rejects-duplicate-position-in-each-input-side` | 本地、远程任一快照内存在重复 `(page, index)` 都明确拒绝；不得只校验本地侧或以最后一行覆盖前一行。 | Domain | ✅ | 同上 |

<br>

##### MIO 官方模板投影 `MioInitialCatalog`

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.mio.catalog.uses-vibration-official-template` | 真实 bundled 目录投影为仅含 vibration 官方波形及对应默认槽位的不可变结果。 | Domain + bundled asset | ✅ | `test/features/controller/domain/services/mio_initial_catalog_test.dart` |
| `controller.mio.catalog.rejects-custom-or-invalid-defaults` | 不允许将用户自定义波形或无效默认槽位作为 MIO 官方初始化模板。 | Domain | ✅ | 同上 |
| `controller.mio.catalog.rejects-unsupported-capability` | 非 vibration 单通道能力不得用于生成 MIO 模板。 | Domain | ✅ | 同上 |
| `controller.mio.catalog.accepts-independent-single-channel` | 只包含 vibration 的独立官方目录可生成 MIO 模板。 | Domain | ✅ | 同上 |
| `controller.catalog.mio-loader.accepts-vibration-only` | 独立 MIO asset 只需提供 vibration 目录和默认槽位。 | Loader + fake AssetBundle | ✅ | `test/features/controller/data/bundled_official_catalog_loader_test.dart` |
| `controller.catalog.mio-loader.loads-independent-asset` | 生产默认 MIO Loader 使用独立 `official_mio_waveform_catalog.v1.json` 资源，并只发布 vibration 官方目录。 | Loader + bundled asset | ✅ | 同上 |
| `controller.catalog.mio-loader.ignores-invalid-swing-content` | 使用共享 asset 时，MIO 加载器忽略无关 swing 内容及默认槽位；ONE 加载器仍拒绝该无效目录。 | 同上 | ✅ | 同上 |
| `controller.catalog.mio-source.accepts-independent-vibration` | 按设备替换 MIO 目录源后输出独立 revision、vibration 内容与作用域身份，ONE 目录不变。 | Source + bundled asset | ✅ | `test/features/controller/data/scoped_official_catalog_source_test.dart` |
| `controller.catalog.mio-hash.ignores-one-swing-changes` | ONE swing 变更不改变 MIO 投影内容 hash。 | Source + bundled asset | ✅ | 同上 |
| `controller.catalog.scope.rejects-mismatched-capability` | 配置作用域和支持通道不匹配时拒绝构建目录。 | Source | ✅ | 同上 |
| `controller.catalog.mio-hash.tracks-content-and-defaults` | vibration 波形内容或默认槽位顺序变化会改变作用域 hash，返回默认槽位不可修改。 | Source + bundled asset | ✅ | 同上 |
| `controller.catalog.mio-source.failure-preserves-one` | MIO 目录源失败时错误向上传播，ONE 目录源仍可独立读取。 | Source | ✅ | 同上 |
| `controller.catalog.mio-source.rejects-invalid-defaults` | 默认槽位引用其他通道或不存在的 key 时拒绝形成 MIO 目录。 | Source + bundled asset | ✅ | 同上 |
| `controller.catalog.mio-source.rejects-invalid-content` | vibration 波形内容非法时拒绝发布部分目录。 | 同上 | ✅ | 同上 |
| `controller.catalog.mio-source.rejects-invalid-identity` | revision 或源 hash 非法时拒绝构建目录。 | 同上 | ✅ | 同上 |
| `controller.catalog.identity.isolates-scopes` | 作用域目录身份分别保存，MIO 更新不影响 ONE，目录应用失败时事务回滚。 | Store + 内存 Drift | ✅ | `test/features/controller/data/scoped_official_catalog_identity_store_test.dart` |
| `controller.configuration-scope.channels.matches-product-contract` | ConfigurationScope 必须唯一给出产品对应的控制器频道集合：ONE 为 swing/vibration，MIO 仅 vibration。 | Domain | ✅ | `test/features/controller/domain/models/configuration_scope_capabilities_test.dart` |
| `controller.catalog.identity.invalid-input.prevents-application` | 无效 hash、revision 或来源在执行目录写入前拒绝，数据库不产生身份。 | Store + 内存 Drift | ✅ | 同上 |
| `controller.catalog.identity.expired-lease-rejects-write` | 用户库写入租约失效时，目录应用不执行，身份不落库。 | Store + 写入协调器 | ✅ | 同上 |
| `controller.catalog.identity.failed-write.rolls-back-application` | 身份写入发生 SQLite 错误时，目录应用与身份更新整体回滚。 | Store + 内存 Drift + SQLite trigger | ✅ | 同上 |
| `controller.catalog.identity.reopen-isolates-user-and-scope` | 用户文件数据库重开后保留本用户 MIO 身份，不串到其他用户或 ONE 作用域。 | Store + 用户存储 + 后台 SQLite | ✅ | 同上 |
| `controller.catalog.identity.migrates-legacy-one` | 旧 ONE 目录身份在未发布 v15 库打开时保留，并标记为 legacy hash 方案；不创建 MIO 身份。 | Migration + 真实 SQLite | ✅ | 同上 |

##### MIO Controller 运行时状态

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.state.product-targets.project-independent-runtimes` | ONE 与 MIO 同时连接时，两个 Controller 产品页各自解析对应 runtime target；不存在可变的“当前控制设备”，任一产品页不得覆盖另一页目标。 | Provider + runtime catalog fake | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.state.product-targets.rejects-ambiguous-product-runtime` | 若违背产品策略而出现同型号的两个 ready runtime，Controller 不得任意挑选其一作为输出 target，必须投影为不可用。 | Provider + runtime catalog fake | ✅ | 同上 |
| `controller.state.product-targets.tolerates-unavailable-context-during-disconnect` | 断连/重建时 DeviceContext 返回 unavailable，产品 target 投影必须安全回退到 runtime 产品事实；不得将 unavailable context 强制转换为 available 而导致 Widget 重建异常。 | Provider / pure projection | ✅ | 同上 |
| `controller.output.one-channel-zero-keeps-preset-mode-for-other-channel` | OMAO-ONE 双电机任一强度归零后，只要另一路仍非零，Controller 必须继续向 Device 请求 `preset`，不得请求全局 `off`。 | Provider + typed Device control fake | ✅ | 同上 |
| `controller.waveform-player.rebinds-to-exact-session-port` | 全局波形播放器重绑到新 Device session 输出端口后，旧 session 最多收到切换时的一次空闲帧，后续波形输出只能写入新 session。 | Service + recording BLE transport | ✅ | `test/features/controller/application/custom_waveform_output_test.dart` |
| `controller.mio-state.select.preserves-one-state` | MIO 选择预设和强度后切换至 ONE，MIO 在同一连接 session 保留强度和预设以继续输出；选择 ONE 波形不得覆盖 MIO 选择。 | Provider + runtime connection fake | ✅ | 同上 |
| `controller.mio-state.session-change.resets-local-state` | 同一 MIO logical device 进入新 connection session 时，旧预设与强度不得复用，新状态回到安全默认值。 | Provider + runtime connection fake | ✅ | 同上 |
| `controller.mio-state.session-guard.rejects-late-writes-and-clears` | 页面或异步回调携带旧 MIO target/session 时，preset、强度和清理操作均被拒绝；当前 session 清理可以成功。 | Provider + runtime connection fake | ✅ | 同上 |
| `controller.mio-state.select.rejects-unknown-preset` | 非 MIO 候选的 preset id 必须被拒绝，现有本地选择保持不变。 | Provider | ✅ | 同上 |
| `controller.mio-state.candidates-refresh.clears-stale-selection` | MIO 候选刷新移除当前 preset 时，选择回到有效安全候选且强度归零。 | Provider | ✅ | 同上 |
| `controller.mio-state.candidates-refresh.clears-empty-selection` | MIO 候选刷新为空时，当前选择清空且强度归零。 | Provider | ✅ | 同上 |
| `controller.mio-state.strength.clamps-value` | MIO 强度必须限制在 0–100，超出上下界的输入不得泄漏到 UI 状态。 | Provider | ✅ | 同上 |
| `controller.mio-state.page.rejects-negative-position` | MIO 卡片页面位置只接受非负索引，非法负值不得覆盖当前页面状态。 | Provider | ✅ | 同上 |
| `controller.mio-state.output-unavailable.resets-local-state` | MIO 输出域出现非短暂不可用（如安全停止失败或已失效）时，target/session、预设与强度必须清除至安全默认值。 | Provider + runtime/domain availability fake | ✅ | `test/features/controller/application/mio_controller_preset_providers_test.dart` |
| `controller.mio-state.output-stop-pending-preserves-selection` | 最后一个强度关闭使 Device 输出域进入短暂 `stopPending` 时，MIO 必须保留同一 ready session 的已选 preset、页码与零强度；安全停止完成恢复 target 后仍映射该 preset，不能回退第一个槽位。 | Provider + runtime/domain availability fake | ✅ | 同上 |
| `controller.mio-state.session-termination.resets-local-state` | 账号会话终止时，MIO 的本地选择与强度立即恢复安全默认值，不能泄漏到后续账号。 | Provider + SessionLifecycle | ✅ | 同上 |
| `controller.one-state.clear-for-target-session.rejects-stale-session` | ONE 显式清理接口拒绝旧 target/session，并只清理当前 session 的输出强度。 | Provider + fake BLE | ✅ | 同上 |

##### MIO Controller 候选 Provider

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.mio-candidates.committed-slots-project-official-presets` | MIO 候选只从已提交的 MIO scope 波形和常用槽位投影，不再注入本地默认预设。 | Provider | ✅ | `test/features/controller/application/mio_controller_preset_providers_test.dart` |
| `controller.mio-candidates.ignores-slots-without-committed-waveforms` | 槽位引用不存在的已提交波形时必须跳过，不能构造悬空候选。 | Provider | ✅ | 同上 |
| `controller.mio-candidates.scope-read-failure-never-publishes-seed` | MIO scope 读取失败必须向上游暴露错误，绝不降级发布迁移期 seed。 | Provider | ✅ | 同上 |
| `controller.mio-candidates.committed-refresh-reprojects-presets` | 已提交的 MIO 波形或槽位刷新后，候选必须重新投影新快照，不能缓存旧 seed 或旧候选。 | Provider | ✅ | 同上 |
| `controller.mio-candidates.slot-read-failure-never-publishes-seed` | MIO 常用槽位读取失败必须向上游暴露错误，绝不降级发布迁移期 seed。 | Provider | ✅ | 同上 |
| `controller.mio-state.committed-refresh-clears-stale-selection` | 生产目录刷新移除当前 MIO 选择时，状态回退至新的已提交候选且强度归零。 | Provider | ✅ | 同上 |
| `controller.mio-state.strength-off-and-loading-refresh-preserve-committed-selection` | 关闭 MIO 强度只清零强度、不改选中 preset；其后候选重读进入 loading、且成功结果仍包含当前选择时，不得把 loading 当空目录清除选择或回退至第一个槽位。 | Provider | ✅ | 同上 |
| `controller.mio-state.error-refresh-preserves-committed-selection` | MIO 候选重读失败时必须向 UI 暴露错误，但不得将 error 当空目录清除已选 preset 或当前本地强度。 | Provider | ✅ | 同上 |

##### MIO Controller 输出意图边界

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|

##### MIO Controller 页面状态

| 目标用例名 | 测试内容 | 层级 | 所需数据 | 状态 | 测试文件 |
|---|---|---|---|---|---|
| `controller.mio-page.catalog-loading-hides-preset-card` | MIO 生产目录读取中不得展示迁移期默认卡片或把 loading 误作空候选。 | Widget | 无 | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.mio-page.catalog-error-shows-retryable-message` | MIO 生产目录读取失败时页面展示错误与重新加载入口，不展示可操作预设卡片。 | Widget | 无 | ✅ | 同上 |
| `controller.mio-page.offline-keeps-committed-presets-and-disables-strength` | MIO 生产目录读取成功且本产品离线时，仍展示已提交官方候选并保留预设选择/配置入口；仅强度下发禁用，不出现迁移期默认预设。 | Widget | 无 | ✅ | 同上 |
| `controller.mio-page.connection.keeps-product-title` | 状态卡在未连接、连接中和已连接时都显示 OMAO-MIO，连接状态照常更新。设备广播名不会覆盖产品名。 | 页面 + Device 运行时状态 | 无 | 🟡（待运行） | 同上 |
| `controller.mio-page.battery.follows-current-session` | 首次尚未收到电量时显示 `—`，收到读数后刷新百分比。更换会话或断开时清除旧电量，当前会话上报零时显示 `0%`。 | 页面 + Device 运行时与遥测状态 | 无 | 🟡（待运行） | 同上 |
| `controller.debug-entry.exposes-one-and-mio-pages` | debug 入口只覆盖产品历史读取，固定暴露 ONE 与 MIO 两个控制器页面资格；不模拟 BLE runtime 或输出能力。 | Provider override | 无 | ✅ | `test/main_debug_test.dart` |

##### ONE 产品适配卡片

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.one-card.selects-waveform-model` | ONE 适配卡片将槽位点击转换为对应的 ONE 波形模型回调，并保留分页槽位映射。 | Widget | ✅ | `test/features/controller/presentation/one_motor_preset_card_test.dart` |
| `controller.one-card.forwards-strength` | ONE 适配卡片将强度滑动值转发给产品回调。 | Widget | ✅ | 同上 |
| `controller.one-card.strength-disabled-keeps-waveform-selection` | 强度禁用不影响 ONE 波形选择回调，产品连接策略由页面决定。 | Widget | ✅ | 同上 |

##### MIO Controller 单电机卡片

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.mio-card.selects-mio-preset` | MIO 卡片点击候选时只回调 MIO preset ID。 | Widget | ✅ | `test/features/controller/presentation/mio_motor_preset_card_test.dart` |
| `controller.mio-card.paginates-twelve-slots-and-selects-later-page` | MIO 的 12 个已提交 vibration 槽位必须按三页、每页四格展示；第三页选择必须映射回对应的 slot preset。 | Widget | ✅ | 同上 |
| `controller.mio-card.forwards-strength` | MIO 卡片将强度滑动值转发给 MIO 回调。 | Widget | ✅ | 同上 |
| `controller.mio-card.exposes-suction-settings` | MIO 卡片使用“吮吸”文案，并向单通道常用波形配置暴露设置入口。 | Widget | ✅ | 同上 |
| `controller.mio-card.preset-selection-disabled-does-not-select` | 仅预设选择禁用时不得触发 MIO preset 选择回调。 | Widget | ✅ | 同上 |
| `controller.mio-card.strength-disabled-keeps-preset-and-settings` | 强度下发禁用不影响 MIO 已提交预设的选择或进入 scope 配置；不可下发时不渲染强度滑杆。 | Widget | ✅ | 同上 |
| `controller.mio-card.strength-disabled-notifies-interaction` | MIO 强度因未连接而禁用时，保留“请先连接设备”语义提示并将点击反馈交给页面提示；不得静默吞掉操作。 | Widget | ✅ | 同上 |
| `controller.mio-card.unavailable.shows-message` | 卡片 unavailable 时显示原因，不展示可选择候选。 | Widget | ✅ | 同上 |

##### 3.3.1.7 波形内容校验 `WaveformContentValidator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-content.accepts-a-playable-persisted-custom-waveform` | 合法持久化 custom 的名称、时序、关键帧和身份形状均正确时通过，并可进入常用槽候选集合。 | Domain | ✅ | `test/features/controller/domain/services/waveform_content_validator_test.dart` |
| `controller.waveform-content.draft-create-allows-an-unassigned-waveform-key` | 新建草稿在写入层分配 UUID 前允许空稳定 key；不能把草稿阶段误判为历史脏数据。 | Domain | ✅ | 同上 |
| `controller.waveform-content.authority-candidate-allows-a-raw-blank-waveform-key` | Authority 原始目录允许空 `waveformKey`，但仍校验 official 身份形状；成功后由 Snapshot 规范为 officialKey。 | Domain | ✅ | 同上 |
| `controller.waveform-content.draft-update-and-persisted-audit-require-a-stable-waveform-key` | 编辑和已持久化审计均拒绝空白稳定 key。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-basic-timing-and-blank-name-issues-together` | 空名称、非正时长/间隔、负延迟必须一次返回全部字段问题，并禁止进入槽位候选。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-empty-keyframes` | 空关键帧明确不可播放。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-keyframe-timeline-and-value-issues-with-locations` | 首帧非零、时间不递增、超出时长和值域越界可同时诊断，并携带关键帧位置。 | Domain | ✅ | 同上 |
| `controller.waveform-content.accepts-keyframe-boundaries-with-a-strictly-increasing-timeline` | `timeMs=0`、`timeMs=durationMs`、值 0/100 与严格递增时序均可通过。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-custom-identity-shape-issues` | custom 携带 officialKey 或 `isBuiltIn=true` 时必须拒绝。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-an-expected-kind-mismatch-and-validates-the-requested-shape` | 调用方要求 custom 却传 official 时，同时报告身份种类不匹配和请求身份形状问题。 | Domain | ✅ | 同上 |
| `controller.waveform-content.validates-an-official-identity-shape-without-authority-matching` | official 的基本身份形状由本组件校验，但不要求它已匹配某个 Authority key。 | Domain | ✅ | 同上 |
| `controller.waveform-content.snapshots-keyframes-and-returns-immutable-issues` | 构造请求后修改外部关键帧列表不得影响校验；结果问题集合不可写。 | Domain | ✅ | 同上 |
| `controller.waveform-content.infers-identity-shape-when-expected-kind-is-omitted` | `expectedKind=null` 时按 candidate 自身 kind 校验 custom/official 身份形状；不得跳过 officialKey 或 `isBuiltIn` 约束。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-reverse-expected-kind-mismatch` | 调用方要求 official 却传 custom 时，报告 `kindMismatch`，并按 requested official 形状同时报告缺失 officialKey、`isBuiltIn=false` 等问题。 | Domain | ✅ | 同上 |
| `controller.waveform-content.rejects-negative-and-decreasing-keyframe-times` | 首帧负时间、后续时间倒退分别拒绝；二者不能只因“首帧非零”或“重复时间”覆盖严格递增与下界检查。 | Domain | ✅ | 同上 |
| `controller.waveform-content.reports-keyframe-and-waveform-diagnostic-locations` | 关键帧相关问题必须携带原始 index；名称、身份、时序等波形级问题必须保持 `keyframeIndex=null`，便于 UI 精确标注。 | Domain | ✅ | 同上 |
| `controller.waveform-content.collects-independent-content-and-identity-issues` | 同一候选同时存在 key、名称、时序、关键帧与身份错误时，返回全部独立问题，不因前序失败短路。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.8 波形关联校验 `WaveformCollectionValidator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-collection.accepts-a-non-conflicting-custom-create` | 内容合格的 custom 新增候选与本频道既有官方波形无 key、名称或数量冲突时通过。 | Domain | ✅ | `test/features/controller/domain/services/waveform_collection_validator_test.dart` |
| `controller.waveform-collection.ignores-a-blank-draft-key-for-collection-key-uniqueness` | 新建草稿的空 key 不参与集合唯一性判断，不会与其他未持久化草稿互相误判重复。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.reports-a-duplicate-nonblank-waveform-key-across-kinds` | 非空稳定 key 在同频道内跨 custom/official 也必须唯一，并返回冲突行 ID。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.reports-a-custom-name-conflict-with-an-official-display-name` | custom 的 trim 后名称不得与同频道官方显示名冲突，并返回冲突行 ID。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.does-not-apply-custom-display-name-policy-to-official-candidates` | 官方候选不套用 custom 编辑页的显示名冲突策略；官方身份归属仍由官方目录组件处理。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.applies-all-waveform-display-name-policy-to-official-candidates` | Authority 使用全波形显示名策略时，official 也必须参与同频道 trim 后重名检查。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.excludes-self-for-update-and-audit-key-name-and-limit-checks` | 编辑或审计既有行时按 selfId 排除自身，不把原 key、原名称或原 custom 数量误计为冲突。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.enforces-custom-limit-after-including-the-candidate` | custom 上限按操作完成后的数量计算，新建候选使数量超限时拒绝。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.rejects-a-negative-custom-limit-at-request-construction` | `customLimit` 为负属于调用方输入错误，构造请求时明确拒绝，避免产生无意义的集合诊断。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.reports-mixed-channel-input-and-excludes-it-from-conflict-checks` | 混入另一频道的快照行必须报告 `mixedChannelInput`，且不得跨频道产生 key 或名称冲突。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.collects-independent-issues-and-conflicting-ids` | key、名称、数量与混频道问题必须一次汇总；冲突 ID 仅包含实际同频道冲突行。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.rejects-an-invalid-content-candidate-at-the-boundary` | 未先通过 `WaveformContentValidator` 的候选不得进入集合关系校验。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.snapshots-input-and-returns-immutable-output` | 请求快照和结果的 issue/冲突 ID 集合均不可被外部后续修改。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.ignores-a-blank-existing-key-for-a-nonblank-candidate` | 已有草稿的空白 key 同样不参与唯一性校验；正式候选不能因它被误判重复。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.reports-all-same-channel-conflicting-ids` | 同一候选与多条同频道行发生 key、名称交叉冲突时，`conflictingWaveformIds` 必须去重并包含全部冲突 ID。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.reports-a-custom-name-conflict-with-another-custom` | custom 显示名规则同样覆盖另一条 custom，且使用双方 `trim(name)` 后的值比较。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.custom-limit-counts-only-custom-waveforms` | custom 上限计算不得把官方波形计入；官方候选本身也不得触发 custom 数量限制。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.skips-custom-limit-when-policy-is-omitted` | `customLimit=null` 是合法的初始化/审计策略；即使已有 custom 较多也不得产生 `customLimitExceeded`。 | Domain | ✅ | 同上 |
| `controller.waveform-collection.uses-candidate-id-as-self-fallback-for-update-and-audit` | update/audit 未显式传 `selfId` 时，以 candidate 的 ID 排除自身，保持 `selfId` 的可选输入契约。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.9 重复项唯一保留选择器 `WaveformDuplicateSurvivorSelector`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-duplicate-survivor.authority-confirmed-candidate-outranks-newer-candidates` | 已确认 Authority 官方候选即使没有本地 ID、更新时间更早，也必须优先成为 survivor；其他持久化候选进入 discarded。 | Domain | ✅ | `test/features/controller/domain/services/waveform_duplicate_survivor_selector_test.dart` |
| `controller.waveform-duplicate-survivor.preferred-candidate-outranks-newer-normal-candidate` | 官方对账显式标记的内容一致 `preferred` 候选优先于较新的普通候选。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.uses-latest-update-then-largest-id-within-the-same-priority` | 相同优先级按 `updatedAt` 最新、再 ID 最大稳定选择唯一保留行。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.prefers-a-non-null-update-time-over-a-null-time` | 同优先级下有更新时间的行优先于 `updatedAt=null` 的历史行。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.uses-largest-id-when-all-priority-timestamps-are-null` | 同一最高优先级的候选均无 `updatedAt` 时，仍必须按 ID 最大稳定选择；覆盖 `null / null` 的决胜分支。 | Domain | ✅ | `test/features/controller/domain/services/waveform_duplicate_survivor_selector_test.dart` |
| `controller.waveform-duplicate-survivor.keeps-the-persisted-id-of-an-authority-confirmed-survivor` | 已落库的 Authority 确认行作为 survivor 时，输出其既有 ID 而非误标为待插入的 `null`。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.trims-the-selected-stable-key-without-mutating-the-candidate` | 输出 target `waveformKey` 去首尾空白，但不修改调用方提供的 Waveform。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.rejects-an-empty-group` | 空冲突组属于调用错误，不能产生伪 survivor。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.rejects-cross-channel-blank-key-and-unpersisted-normal-candidates` | 跨频道、空稳定 key、未持久化 normal/preferred 行均在组件边界拒绝；仅 Authority 候选可暂无 ID。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.rejects-duplicate-ids-and-multiple-authority-candidates` | 重复本地 ID 或多个 Authority 已确认候选必须拒绝，避免输出不可安全执行的删除计划。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-survivor.snapshots-candidates-and-returns-an-immutable-discard-set` | 请求快照不受外部列表后续修改影响，discarded ID 集合不可变。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.10 重复项清理计划生成器 `WaveformDuplicateResolutionPlanner`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-duplicate-resolution.plans-a-same-channel-remap-and-invalidates-the-source-references` | 被删行有同频道槽位时，输出删除 ID、稳定 key 重定向候选和源引用失效标记。 | Domain | ✅ | `test/features/controller/domain/services/waveform_duplicate_resolution_planner_test.dart` |
| `controller.waveform-duplicate-resolution.never-remaps-a-cross-channel-discarded-waveform` | survivor 与 loser 频道不同只能清理源引用，绝不能跨频道重定向。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.does-not-produce-slot-work-for-an-unreferenced-discarded-waveform` | loser 没有任何槽位引用时，只计划删除波形，不产生无效槽位操作或 remap。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.supports-an-unpersisted-authority-survivor-by-stable-key` | 待插入的 Authority survivor 没有 DB ID 时，仍可使用稳定 `waveformKey` 生成后续 remap 目标。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.produces-one-remap-per-discarded-waveform-not-per-slot` | 同一 loser 被多个损坏槽位引用时，只输出一条 source 级 remap；最终槽位冲突交给 Validator/Normalizer。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.plans-multiple-discarded-waveforms-independently-by-channel` | 同一批多个 loser 同时有同频道、跨频道或无槽位引用时，删除集合必须完整；只为同频道且被引用的项生成一条 remap。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.ignores-slots-that-reference-non-discarded-waveforms` | 输入含不属于本次删除集合的槽位时，不得为它生成失效标记或 remap。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.accepts-a-noop-selection-without-discarded-rows` | 一行冲突组/上层合并后无 loser 时，允许产生全空不可变计划，不伪造数据库或槽位操作。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.keeps-a-same-channel-remap-candidate-for-a-malformed-cross-channel-slot` | loser 与 survivor 同频道、但实际槽位频道损坏时，仍按 source 输出频道受限 remap 候选；执行器随后只迁移正确频道引用并清理剩余异常引用。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.rejects-a-selection-with-a-mismatched-survivor-key` | selection 的 survivor key 必须与执行请求的 survivor 一致，不能把计划误套到另一行。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.rejects-a-selection-with-a-mismatched-persisted-survivor-id` | selection 的非空 survivor ID 必须与请求行 ID 相同；key 相同也不能绕过 ID 身份校验。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.rejects-an-inconsistent-virtual-or-blank-survivor-target` | 虚拟 Authority survivor 不能伪装成已有本地 ID，空目标 key 也必须在计划生成前拒绝。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.rejects-missing-duplicate-or-survivor-discarded-rows` | discarded 必须与 selection 的全部 loser 一一对应、无重复且不得包含 survivor。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.rejects-an-unpersisted-discarded-waveform` | 每个待删 loser 都必须是正 ID 的持久化行；草稿/虚拟行不能进入删除或槽位失效计划。 | Domain | ✅ | 同上 |
| `controller.waveform-duplicate-resolution.snapshots-input-and-returns-immutable-collections` | 输入槽位快照与输出删除/重定向/失效集合均不可被外部修改。 | Domain | ✅ | 同上 |

<br>

##### 3.3.1.11 自定义波形完整性规划器 `CustomWaveformIntegrityPlanner`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.custom-waveform-integrity.deletes-content-invalid-custom-and-invalidates-slots` | 内容非法的 custom 波形进入删除计划；其常用槽引用进入统一失效候选，不直接生成最终槽位布局。 | Domain | ✅ | `test/features/controller/domain/services/custom_waveform_integrity_planner_test.dart` |
| `controller.custom-waveform-integrity.resolves-duplicate-custom-with-same-channel-remap` | 同频道重复 custom 按统一 survivor 规则保留一行，删除 loser 并输出稳定 key 的槽位重定向候选。 | Domain | ✅ | 同上 |
| `controller.custom-waveform-integrity.official-wins-display-name-conflict` | custom 与最终官方行重名时官方为 survivor，custom 删除；槽位重定向只使用官方稳定 key。 | Domain | ✅ | 同上 |

##### 3.3.1.12 常用预设解析 `FavoriteSlotPresetResolver`

该组件的解析合同及测试登记在 [2.3 控制器主页](#23-控制器主页) 的首张用例表，覆盖排序、跨频道隔离、缺失引用与内容非法引用过滤。

#### 3.3.2 数据适配与审计层

##### 3.3.2.1 持久化波形行安全审计 `PersistedWaveformRowAuditor`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.persisted-waveform-row-auditor.decodes-supported-enums-and-preserves-persisted-content` | 合法原始行的 `channel`、`kind` 被安全转换为领域枚举，并保留 ID 与关键帧；覆盖 official/custom 和双频道的基础转换。 | Domain | ✅ | `test/features/controller/domain/services/persisted_waveform_row_auditor_test.dart` |
| `controller.persisted-waveform-row-auditor.rejects-an-unknown-channel-without-dropping-decodable-neighbors` | 单行未知频道只拒绝该行并输出诊断；同批其他可解码行仍可进入后续审计，避免整库初始化失败。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.rejects-an-unknown-kind-without-using-domain-by-name` | 未知 `kind` 被显式诊断和拒绝，不调用会抛异常的领域枚举转换。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.collects-all-structural-decode-issues-for-one-row` | 非正 ID、未知频道和未知 kind 同时存在时一次汇总全部问题；非正 ID 不进入可安全删除的持久化 ID 集合。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.rejects-every-row-that-shares-a-persisted-id` | 同一原始快照出现重复正 ID 时拒绝全部冲突行并输出单一可删除 ID；不在安全解码阶段猜测 survivor。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.snapshots-keyframes-and-returns-immutable-result-collections` | 原始关键帧输入与已解码波形快照隔离；`decodedWaveforms` 与 `diagnostics` 不可写。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.preserves-all-raw-scalar-and-nullable-fields` | 已解码行必须完整保留名称、稳定 key、时序、officialKey、contentRevision、isBuiltIn、创建/更新时间与关键帧；不得在安全解码阶段隐式规范化字段。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.defers-content-and-identity-validation` | 空名称、空 key、非法时序/关键帧或不一致身份字段在枚举和持久化 ID 合法时仍应安全转换；内容、身份与可播放性由后续校验组件负责。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.empty-snapshot-returns-an-empty-immutable-result` | 空输入返回无 decoded、无 rejected、无诊断的不可变结果，不伪造失败或删除候选。 | Domain | ✅ | 同上 |
| `controller.persisted-waveform-row-auditor.returns-all-rejection-collections-immutable` | `rejectedRows`、每条 rejection 的 issues、`rejectedPersistedWaveformIds` 与 diagnostics 均不可由调用方修改。 | Domain | ✅ | 同上 |


##### 3.3.2.2 持久化常用槽行安全审计 `PersistedFavoriteSlotRowAuditor`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.persisted-favorite-slot-row-auditor.decodes-supported-channel-enums-and-preserves-slot-fields` | 合法原始槽位行安全转换频道枚举，并完整保留页码、位置与波形 ID。 | Domain | ✅ | `test/features/controller/domain/services/persisted_favorite_slot_row_auditor_test.dart` |
| `controller.persisted-favorite-slot-row-auditor.rejects-an-unknown-channel-without-dropping-decodable-neighbors` | 未知槽位频道仅拒绝当前行并输出诊断；同批可解码槽位仍可进入后续规整。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.collects-all-structural-decode-issues-for-one-row` | 非正 ID 与未知频道同时存在时返回全部独立问题；非正 ID 不进入可安全删除集合。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.rejects-every-row-that-shares-a-persisted-id` | 原始快照出现重复正 ID 时拒绝全部冲突行，不在解码阶段选择 survivor。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.leaves-layout-and-reference-repair-for-slot-components` | 页码/位置越界及无效波形引用仍可安全转换，明确由现有槽位校验和规整组件处理。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.returns-immutable-result-collections` | `decodedSlots` 与 `rejectedPersistedSlotIds` 不可被调用方修改。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.empty-snapshot-returns-an-empty-immutable-result` | 空输入返回无 decoded、无 rejected、无诊断的不可变结果，不伪造槽位删除候选。 | Domain | ✅ | 同上 |
| `controller.persisted-favorite-slot-row-auditor.returns-all-rejection-collections-immutable` | `rejectedRows`、每条 rejection 的 issues 与 diagnostics 均不可由调用方修改。 | Domain | ✅ | 同上 |

##### 3.3.2.3 远程配置规整 `RemoteWaveformConfigNormalizer`

该数据适配组件的协议规整测试登记在 [2.4 远程常用配置同步](#24-远程常用配置同步) 的 `controller.remote-config-normalizer.*` 用例组。

#### 3.3.3 持久化执行层

##### 3.3.3.1 波形编辑数据 `WaveformTableComponent`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-table.upsert-replaces-keyframes-atomically` | 在调用方事务内新增后更新同一波形时，关键帧集合整体替换；组件只处理波形主表与关键帧表。 | Data + 内存 Drift | ✅ | `test/features/controller/data/components/waveform_table_component_test.dart` |
| `controller.waveform-table.duplicate-keyframes-roll-back-the-transaction` | 同一写入计划包含重复关键帧时间时拒绝写入；调用方事务回滚后不得残留波形主记录。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.delete-preserves-slot-boundary-and-rolls-back` | 存在常用槽位外键引用时，组件不得删除或清理槽位；删除失败后波形、关键帧与槽位均保持不变。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.rejects-blank-waveform-key-before-write` | 空白 `waveformKey` 在执行任何表写入前被拒绝，事务内不得残留波形或关键帧。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.inserts-keyframes-in-time-order-and-returns-id` | 新增乱序关键帧后按时间顺序读回，结果中以稳定 `waveformKey` 返回生成的数据库 ID。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.updates-missing-waveform-rolls-back` | 更新不存在的波形 ID 时必须失败，不能插入孤立关键帧或留下部分波形写入。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.delete-unreferenced-waveform-cleans-keyframes` | 无常用槽位引用的波形删除成功，且对应关键帧在同一事务内删除。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.multiple-upserts-return-all-key-mappings` | 同一计划新增多个不同稳定 key 的波形时，结果必须包含全部 `waveformKey → id` 映射。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.duplicate-waveform-key-rolls-back-the-plan` | 同一计划或数据库既有记录出现重复 `waveformKey` 时，整个调用方事务回滚，不留下先前已插入的波形。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.waveform-table.plan-and-result-are-immutable` | 写入计划输入集合与写入结果 ID 映射均不可被外部修改，防止 Coordinator 在事务中篡改计划。 | Data | ✅ | 同上 |

##### 3.3.3.2 常用槽执行器 `FavoriteSlotPlanApplier`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.favorite-slot-applier.replaces-only-the-planned-channel` | 在调用方事务内 replace 一个 `applied` 计划时，只替换其 `plan.channel` 的槽位，另一频道保持不变。 | Data + 内存 Drift | ✅ | `test/features/controller/data/components/favorite_slot_plan_applier_test.dart` |
| `controller.favorite-slot-applier.applies-empty-plan-to-its-channel` | `applied` 的空 slots 计划仍依靠 `plan.channel` 精确清空目标频道，不影响另一频道。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-applier.applies-two-channels-in-one-batch` | 两频道均已有旧槽位时，批量计划在调用方同一事务内分别完整替换为新槽位；不得只追加或只替换其中一个频道。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-applier.empty-batch-is-a-no-op` | 空批次不写入任何频道；调用前已有的摇摆、震动槽位均保持不变。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-applier.rejects-invalid-plans-before-write` | 非 `applied` 计划、批次重复频道或计划内跨频道槽位在任何 replace 前被拒绝，已有槽位保持不变。 | Data + 内存 Drift | ✅ | 同上 |
| `controller.favorite-slot-applier.database-failure-rolls-back-batch` | 后续频道因波形外键失败时，调用方事务回滚先前已替换频道，不暴露部分批量写入。 | Data + 内存 Drift | ✅ | 同上 |

### 3.2 基础设施层

#### 3.2.1 `BundledOfficialCatalogLoader`、`BundledOfficialCatalogSnapshot`

bundled 权威目录的加载、元数据与不可用降级由 [3.1.1.1 官方权威预设处理](#3111-官方权威预设处理-officialcatalogauthorityresolver) 的 `controller.official-catalog-authority.*` 用例覆盖。

#### 3.2.2 `UserDatabaseWriteCoordinator`

当前用户库写入队列的串行化、storage epoch 隔离与事务边界由 [3.1.1 目录与修复](#311-目录与修复) 和 [4.1 建库与升级](#41-建库与升级) 的协调器集成用例覆盖。

#### 3.2.3 `ControllerRepository`

Repository 的常用槽、custom 波形及远程快照事务合同登记在 [2.4 远程常用配置同步](#24-远程常用配置同步) 与 [3.1.4.2 用户修改协调器](#3142-用户修改协调器-waveformmutationcoordinator) 的 `controller.repository.*` 用例组。

#### 3.2.4 `RemoteWaveformConfigFetcher`

逐频道拉取、协议解码和失败分类登记在 [2.4 远程常用配置同步](#24-远程常用配置同步) 的 `controller.remote-config-fetcher.*` 用例组。


<br>
<br>

### 3.1 服务层

服务层按实现文档中的职责分为目录与修复、读取模型与状态、远程配置同步、播放与修改。Provider 的端到端用例仍登记在主页和建库流程，以避免与产品流程测试重复。

#### 3.1.1 目录与修复

##### 3.1.1.1 官方权威预设处理 `OfficialCatalogAuthorityResolver`

以下清单覆盖来源优先级、缓存资格、降级、诊断、元数据与“只选择、不校验内容”的职责边界；均已由独立测试覆盖。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.official-catalog-authority.default-bundled-source-exposes-packaged-catalog-metadata` | 默认 bundled 适配器返回当前内置目录、目录 revision 与 hash；不依赖用户库或网络。 | Domain + Data adapter | ✅ | `test/features/controller/domain/services/official_catalog_authority_resolver_test.dart` |
| `controller.official-catalog-authority.prefers-a-complete-verified-compatible-remote-cache` | 完整、已验证且 schema 兼容的远程目录缓存优先于 bundled；来源、revision、hash、抓取时间和目录内容均保持不变。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.uses-a-structurally-valid-stale-cache-without-network` | 远程缓存即使抓取时间很旧，只要完整、已验证且 schema 兼容仍优先使用；Resolver 不以 TTL、网络状态或刷新结果改变 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.falls-back-to-bundled-when-remote-cache-is-missing` | 无远程缓存时读取 bundled，结果携带 `remoteCacheMissing` 诊断。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.falls-back-for-each-unusable-remote-cache-state` | 缓存不完整、未验证或 schema 不兼容时均拒绝作为 Authority 并分别降级 bundled。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.rejects-cache-with-missing-or-invalid-required-metadata` | `catalogRevision` 非正、`catalogHash` 为空白等“负载存在但元数据不完整”的缓存不得作为 Authority，必须带准确诊断并降级 bundled。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.uses-deterministic-cache-rejection-diagnostic-precedence` | 同一缓存同时不完整、未验证或 schema 不兼容时，只按约定优先级产生稳定拒绝诊断，避免日志与测试依赖条件判断顺序。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.falls-back-when-reading-remote-cache-throws` | 读取远程缓存抛错时不冒泡，记录 `remoteCacheUnreadable` 后继续 bundled 兜底。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.returns-unavailable-when-no-remote-candidate-and-bundled-fails` | 缓存不可用且 bundled 构建失败时返回 `unavailable` 与完整诊断，不伪造 Authority。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.unavailable-retains-cache-rejection-diagnostic` | 已读取但不完整/未验证/schema 不兼容的缓存随后又遇 bundled 构建失败时，`unavailable` 同时保留缓存拒绝原因与 `bundledUnavailable`。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.does-not-validate-or-replace-a-selected-remote-catalog` | Resolver 只选择完整、已验证的缓存候选；即使其波形内容需要后续 Validator 拒绝，也不得在此处替换为 bundled 或改写内容。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.does-not-validate-or-replace-a-selected-bundled-catalog` | 缓存不可用时，bundled 候选的波形内容仍原样交由后续 Validator；Resolver 不在来源切换时擅自判空、修复或伪造目录。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.snapshots-catalogs-and-diagnostics-as-immutable-output` | 输入缓存列表后续被修改不影响已解析结果；返回目录和诊断均不可外部写入。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.snapshots-bundled-catalog-and-clears-remote-only-metadata` | bundled 候选的目录同样必须快照且不可写；其 `fetchedAt` 必须为 `null`，不得遗留远程缓存时间。 | Domain | ✅ | 同上 |
| `controller.official-catalog-authority.reads-cache-once-per-resolution-and-does-not-read-bundled-on-remote-success` | 单次 `resolve()` 只读取一次缓存；远程缓存成功时不读取 bundled，避免隐式多次 I/O 或不必要构建。 | Domain | ✅ | 同上 |

<br>

##### 3.1.1.2 配置修复与重置协调器 `ControllerConfigurationRepairCoordinator`

以下用例覆盖协调器的单事务编排：Authority 对账、槽位规整、外键安全删除、空频道策略与显式重置授权。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.configuration-repair.reconciles-authority-removes-wrong-channel-row-and-restores-slots` | Authority 对账删除同 key 错频道历史官方行时，先清理其槽位以释放唯一 key/FK 约束，再插入正确官方行、按显式 Authority 默认布局补齐空频道槽位并写入目录 state。 | Application service + 内存 Drift | ✅ | `test/features/controller/application/services/controller_configuration_repair_coordinator_test.dart` |
| `controller.configuration-repair.disabled-catalog-cleans-invalid-target-slots-without-touching-other-channel` | 禁用目录对账时只校验并替换目标频道槽位；跨频道引用被清理，另一频道数据与波形表不被隐式改写。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.repairs-deleted-waveform-references-in-a-channel-outside-the-request-target` | 目录计划删除的波形若被非目标频道槽位引用，该频道自动纳入槽位处理，保证删除不会被 FK 阻断或残留失效引用。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.updates-an-existing-official-row-in-place-and-keeps-its-slot-id` | 内容不一致但身份和频道正确的官方行原地更新，保留既有波形 ID 与常用槽引用。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.audits-unknown-persisted-enums-before-domain-mapping` | 原始用户库含未知 waveform `channel` 或 `kind` 时，先由行审计器清理坏波形及其槽位引用，再继续修复可解码数据；不得因 `byName` 映射抛错而整体失败。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.audits-unknown-persisted-slot-channel-by-id` | 原始槽位 `channel` 未知时按持久化槽位 ID 删除，不能依赖未知的 `(channel, page, index)`；合法波形及同频道合法槽位必须保留。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.audit-deleted-waveform-restores-authority-defaults` | 行审计删除坏波形及其最后一个槽位后，`ensureAuthorityDefaultsWhenEmpty` 必须将该频道纳入规整并按 Authority 默认顺序补齐。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.audit-cleanup-rolls-back-when-later-slot-planning-fails` | 审计已执行的槽位/波形删除若后续槽位规划失败，必须与其他修复写入一并回滚，不能留下半清理用户库。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.fails-when-empty-and-keeps-transaction-unchanged` | `failWhenEmpty` 遇到无有效槽位频道抛出失败，事务回滚且既有频道配置保持不变。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.explicit-reset-requires-authorization-before-opening-a-transaction` | `explicitResetToAuthorityDefaults` 未携带明确授权时在请求校验阶段拒绝，不能隐式重置用户配置。 | Application service | ✅ | 同上 |
| `controller.configuration-repair.ensure-authority-defaults-when-empty-requires-an-authority` | `ensureAuthorityDefaultsWhenEmpty` 未携带已验证 Authority 时在请求校验阶段拒绝，禁止把 custom 或任意本地波形误用作官方默认布局。 | Application service | ✅ | 同上 |
| `controller.configuration-repair.explicit-reset-rebuilds-only-target-channel-from-authority-default-order` | 已授权显式重置按 Authority 默认顺序连续重建目标频道槽位，不改写非目标频道槽位。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.request.rejects-incompatible-catalog-and-reset-combinations` | 空 `targetChannels`、启用目录对账却未提供 Authority、未启用对账却提供 Authority、`catalogState` 却未启用对账、已授权但无 Authority 的显式重置，均须在开启事务前明确拒绝。 | Application service | ✅ | 同上 |
| `controller.configuration-repair.request-and-summary.snapshot-mutable-inputs` | 请求中的频道集合、Authority 默认布局/alias 映射在构造后被调用方修改不得影响执行；成功结果中的 key→id、频道→槽位计划及频道集合均不可外部写入。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.catalog-reconciliation.inserts-all-missing-authority-rows` | 本地没有官方候选时按已校验 Authority 插入每个缺失 key，返回稳定 key→新 ID 索引；custom 波形保持不变，未目标频道槽位不被无故重写。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.catalog-reconciliation.applies-legacy-key-alias-before-diff` | 历史 key 经 `legacyOfficialKeyAliases` 匹配当前 Authority 后，必须进入同一官方行的原地更新/保留路径，而非删除后插入或误判 custom。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.catalog-reconciliation.deletes-unrecognized-official-history-and-its-slots` | `OfficialIdentityClassifier` 标为未知历史官方或 ambiguous 的行必须按 Planner 删除；其引用槽位清理后才删波形，未关联 custom 行不得受影响。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.catalog-reconciliation.remaps-same-channel-duplicate-slots-before-delete` | 同一 Authority key 的重复候选存在 survivor 时，删除行在同频道的槽位重定向到 survivor；错频道引用不跨频道迁移而被清理，随后旧行可被 `RESTRICT` 外键安全删除。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.preserve-normalizes-valid-target-slots` | `preserveIfPossible` 对目标频道保留可引用槽位、清理越界/错频道/已删引用，并将每页位置压缩为从 0 连续；另一频道的合法布局保持原样。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.ensure-authority-defaults-when-empty.rejects-missing-or-unknown-defaults` | 空频道使用 `ensureAuthorityDefaultsWhenEmpty` 时缺少默认布局、默认 key 不在最终索引，或 key 已在对账中删除，均失败并回滚此前的官方插入、更新和槽位写入。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.ensure-authority-defaults-when-empty.rejects-cross-channel-defaults` | 默认 key 指向另一频道波形时不得跨频道补槽；事务回滚，不产生错误频道的 `favorite_slots` 引用。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.fail-when-empty.rolls-back-prior-catalog-writes` | `failWhenEmpty` 在目录计划已新增或原地更新官方波形后发现目标频道无有效槽位时，波形、关键帧、槽位和目录 state 全部恢复事务前状态。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.explicit-reset-compacts-authority-defaults-across-pages` | 显式重置的 Authority 默认项超过单页容量时按 Authority 顺序连续填入后续页；旧目标频道槽位完全替换，非目标频道不变。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.catalog-state.writes-when-applied-identity-changes-or-catalog-mutates` | 合法 `catalogState` 仅在 `CatalogRepairPlan` 实际插入、原地更新或删除官方波形，或已记录的 source/revision/hash 与本次已应用 Authority 不同时更新；纯槽位规整且身份相同不得写 state，Summary 必须准确反映。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.catalog-state.invalid-metadata-rolls-back-all-writes` | 空 source/hash 或非正 revision 在 state 写入前被拒绝；即使此前已执行波形和槽位写入，整个事务仍回滚。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.transaction.rolls-back-on-mid-write-database-failure` | 波形更新、槽位整体替换或旧波形删除任一阶段发生 SQLite 故障时，所有频道的波形、关键帧、槽位及目录 state 都不得留下部分提交。 | Application service + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.configuration-repair.summary.reports-final-plans-and-authority-default-channels` | 成功结果准确反映 CatalogRepairPlan、最终 key→id、实际受影响频道、各频道最终槽位计划与仅真正使用 Authority 默认布局的频道；不把未改频道或失败路径报告为已修复。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.empty-channel-restores-full-authority-default-layout-without-touching-valid-other-channel` | 一个频道清理后为空时按 Authority 顺序补齐 12 格；另一频道存在有效槽位时不得补满或写入。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.custom-audit-deletes-invalid-custom-and-plans-slots-after-its-impact` | custom 审计删除不可播放波形后，Coordinator 必须将其槽位影响与其他候选合并，再生成该频道唯一最终槽位计划并安全删除波形。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.full-reset-replaces-all-controller-configuration-with-authority-defaults` | 已授权全量重置删除旧 official/custom 波形、关键帧、槽位、同步状态和旧 catalog state，再按同一份 Authority 写入官方波形、默认槽位与新的目录身份；Summary 标明全频道使用默认布局。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-repair.full-reset-rolls-back-every-deletion-when-authority-write-fails` | 全量重置已开始删除旧配置后，Authority 波形写入失败时，旧波形与槽位必须完整回滚，不得留下半套默认配置。 | Application service + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.configuration-repair.full-reset-request-allows-complete-authorized-scope-input` | 全量重置允许 ConfigurationScope 所有频道组成的目标集合；缺少有效 Authority、显式重置槽位策略、catalog state 或授权时，必须在事务前拒绝。 | Application service | ✅ | 同上 |
| `controller.configuration-repair.full-reset-recovers-undecodable-historical-waveform-rows` | 即使旧波形行含无法映射的历史 `channel`/`kind`，全量重置也不依赖领域解码审计：直接清空控制器表后写入健康 Authority 默认配置。 | Application service + 内存 Drift + 历史脏数据 | ✅ | 同上 |
| `controller.configuration-repair.full-reset-preserves-unrelated-data` | 全量重置只影响控制器配置表；使用记录、设备绑定等非控制器数据不得被删除或改写。 | Application service + 内存 Drift | ✅ | 同上 |

<br>

##### 3.1.1.3 初始化协调器 `ControllerCatalogInitializationCoordinator`

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.catalog-initialization.repairs-empty-database-and-publishes-after-commit` | 已验证 Authority 初始化空用户库后写入官方目录和双频道 Authority 默认布局，并返回发布的读取刷新 revision。 | Application service + 内存 Drift | ✅ | `test/features/controller/application/services/controller_catalog_initialization_coordinator_test.dart` |
| `controller.catalog-initialization.mio-scope.initializes-vibration-authority` | MIO scope 的 Authority 只有 vibration 时，校验、目录写入和默认槽位补齐均成功；不得要求 swing 或返回 `invalidAuthority`。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.mio-scope.coexists-with-one-authority` | 同一用户库已初始化 ONE 后，MIO 可写入同 key 的 vibration Authority；两个 scope 的波形行和默认槽位不得冲突或互相覆盖。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.invalid-authority-does-not-open-repair-transaction` | Authority 快照校验失败时不进入 Repair Coordinator，用户库保持为空。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.invalid-lease-does-not-read-or-write` | Provider 捕获的 SessionLease 已失效时直接返回 `staleSession`，不读写控制器用户库。 | Application service + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.catalog-initialization.publication-failure-does-not-roll-back-committed-repair` | 读取刷新发布在 DB 提交后失败时返回独立失败，已提交目录与槽位不得被宣称或尝试回滚。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.authority-unavailable-does-not-open-repair-or-publish` | 远程缓存不可用且 bundled 读取失败时返回 `authorityUnavailable`，保留 Resolver 诊断；不得开启用户库修复事务或发布读取刷新。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.falls-back-to-bundled-and-persists-authority-metadata` | 缓存缺失、不可用或不兼容时使用合法 bundled 目录完成修复；成功结果和 `official_catalog_state` 均写入 bundled 的 source/revision/hash。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.rejects-invalid-bundled-authority-metadata-before-repair` | bundled 的 revision 非正或 hash 空白时，在内容校验和 Repair 事务前返回 `invalidAuthority`；不得误报 `storageFailure`、写用户库或发布读取刷新。 | Application service + fake bundled source + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.rejects-invalid-selected-remote-metadata-before-repair` | 即使上游适配器错误地返回了元数据异常的已选 remote Authority，初始化协调器仍必须统一拦截，确保未来 Authority 来源扩展不把输入问题带入用户库事务。 | Application service + fake Authority resolver + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.rejects-each-invalid-authority-metadata-field-independently` | `revision ≤ 0` 且 hash 合法、以及 revision 合法但 hash 空白必须分别被拒绝；诊断只能包含实际失效字段，防止“任一字段异常就虚报全部元数据异常”。 | Application service + fake Authority resolver + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.metadata-guard-precedes-content-validation` | 同一 Authority 同时具有非法 revision/hash 与非法波形内容时，必须优先返回元数据诊断，且不进入快照内容校验、Repair 事务或读取刷新发布。 | Application service + fake Authority resolver + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.remote-cache-persists-authority-metadata` | 合格远程缓存优先于 bundled；成功结果及 `official_catalog_state` 精确携带 remoteCache 的 revision/hash，不误用 bundled 元数据。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.success-exposes-committed-repair-summary` | 成功结果中的 `repairSummary` 与实际已提交的 CatalogRepairPlan、最终槽位计划和 catalog-state 写入结果一致；不得返回事务中间态或可被外部修改的集合。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.forwards-storage-epoch-to-authority-resolution` | 初始化请求仅以 `storageEpoch` 作为本次解析的会话/诊断上下文并原样传给 Authority Resolver；不携带未参与行为决策的触发来源，也不把 epoch 当作用户库写入的替代身份。 | Application service + recording Authority cache port + SessionLifecycle | ✅ | 同上 |
| `controller.catalog-initialization.invalid-authority-returns-validation-issues-and-does-not-publish` | 快照校验失败时返回 `invalidAuthority` 及不可变的具体校验问题；不进入 Repair Coordinator，也不发布读取刷新。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.empty-channel-restores-authority-default-layout-per-channel` | 每个频道存在多个 Authority 波形而本地槽位为空时，初始化按已校验目录顺序补齐该频道默认布局；另一频道独立处理。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.healthy-local-catalog-accepts-no-change-repair-and-publishes` | 本地目录、槽位及 catalog state 已完全健康时仍可提交无变更 Repair；不得重复插入、重排、删除或覆盖 catalog state，也不得整体重写槽位行，并只发布一次新的读取刷新 revision。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.storage-failure-rolls-back-and-does-not-publish` | Repair 事务任一写入阶段发生数据库错误时映射为 `storageFailure` 并携带异常诊断；所有目录、关键帧、槽位及 catalog state 回滚，且不发布版本。 | Application service + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.catalog-initialization.publishes-only-after-repair-commit` | 发布回调执行时已能从独立读取中观察到完整的目录、槽位和 catalog state；不得在 Repair 事务尚未提交时发布版本。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.catalog-initialization.lease-invalidated-after-authority-resolution-stops-before-repair` | Authority 异步解析完成后 SessionLease 失效时返回 `staleSession`；不得开始 Repair 或发布版本。 | Application service + controllable Authority port + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.catalog-initialization.lease-invalidated-during-repair-does-not-publish-stale-result` | Repair 异步完成前后 lease 已失效时不得把旧会话结果发布为成功或调用读取刷新发布器；返回 `staleSession`。 | Application service + controllable SQLite/Repair boundary + SessionLifecycle | ✅ | 同上 |
| `controller.catalog-initialization.lease-invalidated-during-publication-does-not-return-success` | 读取刷新发布回调期间 lease 失效时，即使回调返回 revision 也只能返回 `staleSession`，不得向新会话暴露旧初始化成功结果。 | Application service + controllable publisher + SessionLifecycle | ✅ | 同上 |

<br>

##### 3.1.1.4 显式重置协调器 `ControllerConfigurationResetCoordinator`

以下用例覆盖用户明确授权后的完整配置恢复；它选择并校验 Authority，再委托 Repair Coordinator 的单个事务重建用户库，不接入远程常用配置同步。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.configuration-reset.rebuilds-all-controller-configuration-from-resolved-authority` | 合格 remote Authority 下，重置必须清空旧 custom、槽位与同步状态，写入 Authority 波形、默认槽位和准确 catalog state；发布仅在提交后发生。 | Application service + 内存 Drift + SessionLifecycle | ✅ | `test/features/controller/application/services/controller_configuration_reset_coordinator_test.dart` |
| `controller.configuration-reset.mio-scope.rebuilds-vibration-authority` | MIO scope 的显式重置仅校验、写入并恢复 vibration Authority 与默认槽位；不得要求或写入 swing。 | Application service + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.configuration-reset.authority-unavailable-keeps-existing-configuration` | Resolver 无可用 Authority 时返回 `authorityUnavailable`；不删除既有配置、不发布读取刷新。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.configuration-reset.invalid-authority-metadata-keeps-existing-configuration` | 已选 Authority 的 revision 非正或 hash 空白时，在 Repair 事务前返回 `invalidAuthority` 及实际元数据问题。 | Application service + fake Authority resolver + 内存 Drift | ✅ | 同上 |
| `controller.configuration-reset.invalid-authority-content-keeps-existing-configuration` | Authority 波形快照内容不合法时不进入重建事务，旧配置原样保留。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.configuration-reset.storage-failure-rolls-back-and-does-not-publish` | 重置事务内 Authority 写入失败时返回 `storageFailure`；此前删除的旧配置必须回滚且不发布版本。 | Application service + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.configuration-reset.publication-failure-keeps-committed-reset` | 数据库提交后读取刷新发布失败时返回 `committedButUnpublished`；新官方配置仍可从库中读取，调用方不得把它当作可直接重试的失败。 | Application service + 内存 Drift | ✅ | 同上 |
| `controller.configuration-reset.stale-lease-does-not-read-or-write` | 调用前 lease 已失效时直接返回 `staleSession`，不解析 Authority、不写用户库。 | Application service + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.configuration-reset.request-requires-explicit-authorization` | `resetAuthorized=false` 的请求不能构造，避免普通初始化或后台任务误触发全量清空。 | Application service | ✅ | 同上 |
| `controller.configuration-reset.falls-back-to-bundled-and-persists-applied-identity` | 没有远程缓存时，重置可使用 Resolver 选出的 bundled Authority，并把 bundled 的 source/revision/hash 写入成功结果与 catalog state。 | Application service + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.configuration-reset.forwards-storage-epoch-to-authority-resolution` | 重置请求的 `storageEpoch` 必须原样传入 Authority Resolver，作为当前用户库存储上下文。 | Application service + recording Authority resolver + SessionLifecycle | ✅ | 同上 |
| `controller.configuration-reset.lease-invalidated-after-authority-resolution-does-not-repair` | Authority 异步解析后 lease 失效时停止在事务前；不得写入或发布。 | Application service + controllable Authority resolver + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.configuration-reset.lease-invalidated-during-repair-does-not-publish-stale-result` | Repair 返回前后 lease 失效时，旧库事务虽可完成，但不得发布版本或返回成功给新会话。 | Application service + controllable Repair boundary + 内存 Drift + SessionLifecycle | ✅ | 同上 |
| `controller.configuration-reset.lease-invalidated-during-publication-does-not-return-success` | 读取刷新发布回调期间 lease 失效时，即使回调成功返回 revision 也只能返回 `staleSession`，不得暴露旧会话 success。 | Application service + controllable publisher + 内存 Drift + SessionLifecycle | ✅ | 同上 |

<br>
<br>

#### 3.1.2 读取模型与状态

##### 3.1.2.1 `controllerCatalogInitializationProvider`

覆盖登记在 [4.1 建库与升级](#41-建库与升级) 的 `controller.catalog-init.*` 用例组；其职责是按 storage epoch 共享并公开目录初始化结果。

##### 3.1.2.2 `waveformsProvider`、`favoriteSlotsProvider`

覆盖登记在 [4.1 建库与升级](#41-建库与升级) 的读取 Provider 用例，以及 [2.3 控制器主页](#23-控制器主页) 的读取失败、重试与重置入口用例。

##### 3.1.2.3 `oneControllerPresetCandidatesProvider`

覆盖登记在 [2.3 控制器主页](#23-控制器主页)：与 `FavoriteSlotPresetResolver` 配合读取波形和常用槽位，输出控制器/共鸣共用的候选。

##### 3.1.2.4 `OneControllerStateNotifier`、`activeDeviceBindingProvider`、`controllerConfigurationReadRefreshProvider`

覆盖登记在 [2.3 控制器主页](#23-控制器主页) 的默认选择、连接状态、读取刷新和页面恢复用例。

#### 3.1.3 远程配置同步

##### 3.1.3.1 `WaveformConfigSyncCoordinator`

覆盖登记在 [2.4 远程常用配置同步](#24-远程常用配置同步) 的 `controller.config.*` 协调、冲突决策和上传用例组。

#### 3.1.4 播放与修改

##### 3.1.4.1 波形播放注册 `WaveformPlaybackRegistry`

以下用例覆盖跨功能播放事实、按目标波形的 mutation lease 与播放/修改竞争；并覆盖预设播放器向 Registry 登记实际输出。UI 对保存阻止的映射见 2.1 与 3.1.4.2。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-playback.identity-requires-a-usable-id-or-key` | 播放/修改目标必须至少提供正数 waveform id 或非空 stable key；空、空白和非正 id 在构造期拒绝。 | Application service | ✅ | `test/features/controller/application/services/waveform_playback_registry_test.dart` |
| `controller.waveform-scheduler.interpolates-logical-frame` | 纯 Controller 调度器只根据波形时间轴和强度生成共享通道 `0..100` 逻辑帧，并按 target/session 记录活动；不依赖 Device 输出。 | Application service | ✅ | `test/features/controller/application/services/waveform_playback_scheduler_test.dart` |
| `controller.waveform-scheduler.anonymous-waveform-stays-idle` | 完全匿名的临时占位波形不得注册播放保护或生成逻辑输出；对应强度保持 idle，避免把未解析的槽位当作真实波形发送。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.activity-rejects-out-of-range-intensity` | 活动强度不在 0–100 时拒绝登记，避免非法运行时事实进入 Registry。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.active-matching-waveform-denies-mutation-lease` | 正在实际输出的同一波形拒绝 mutation lease，并返回冲突活动。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.all-matching-activities-are-returned-as-mutation-blockers` | 多个来源/频道同时输出同一波形时，拒绝结果必须完整包含全部冲突活动，供后续 UI 或诊断准确说明。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.key-or-id-match-denies-mutation-lease` | 播放方和修改方分别只持有 id 或 stable key 时，只要身份可重叠就必须互斥。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.reports-only-matching-actual-output-for-immediate-ui-guards` | 页面即时保护查询只对相同 id/key 的实际输出返回真；无关波形与强度为零活动不阻止草稿操作。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.zero-or-inactive-output-does-not-lock-mutation` | 选中但强度为零或输出未启动的活动不锁定修改；已有 lease 也不阻止其记录非输出状态。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.unidentified-output-does-not-lock-specific-mutation` | 无法关联具体波形的通用输出可登记，但不得阻止某一明确 waveform 的修改。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.lease-blocks-matching-playback-and-release-restores-it` | 已获取 mutation lease 时同一波形不能启动输出；lease 释放幂等，释放后可重新播放。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.lease-rejected-playback-update-preserves-the-old-activity` | 同一来源/频道尝试切换到被 lease 锁定的波形时，登记失败且既有活动不得被覆盖或丢失。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.empty-mutation-target-is-a-no-op-lease` | 新建等没有既有波形目标的修改可取得空 lease；它不阻塞任何播放活动。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.disjoint-mutations-and-playback-can-proceed-in-parallel` | 不同波形的 mutation lease 与播放可并行；只阻止与现有 lease 重叠的播放。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.overlapping-mutations-are-serialized` | 相同 waveform 的 id/key 表示方式不同仍视作同一目标，第二个 mutation lease 必须拒绝。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.stop-and-clear-source-are-isolated` | 停止单一 source/channel 或清理一个 source 时，不得删除其他频道或其他来源的活动。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.target-session-stop-keeps-replacement-active` | 清理旧 connection session 的活动时，只移除旧 target/session，替换 session 的同一波形活动必须保留。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.updating-the-same-source-channel-replaces-the-old-activity` | 同一来源和频道更新波形时覆盖旧活动，不能残留两条过时输出事实。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.activity-snapshot-cannot-be-mutated` | 对外活动快照不可写，调用方不能篡改 Registry 内部运行时状态。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.reports-activity-changes-to-listeners` | 有效登记与停止活动必须通知监听者；无变化的 source 清理不产生伪刷新。 | Application service | ✅ | 同上 |
| `controller.waveform-playback.disposed-registry-rejects-new-work` | 服务销毁后拒绝播放登记和 lease 请求，不抛出或复活旧会话状态。 | Application service | ✅ | 同上 |
| `controller.waveform-player.registers-and-clears-actual-preset-output` | 预设播放器更新双频道强度时必须登记各自 waveform identity；频道归零仅清除该频道，停止时清除全部预设来源活动。 | Application service + Registry + fake BLE | ✅ | `test/features/controller/application/custom_waveform_output_test.dart` |
| `controller.waveform-player.requires-output-lease-for-device-output` | 未绑定 output lease 的控制器播放器可以维护本地播放状态，但绝不能向 BLE 写出波形包；所有真实输出必须由仲裁器授权的 lease 触发。 | Application service + fake BLE | ✅ | 同上 |
| `controller.preset-control-state.hides-device-arbitration-facts` | preset 面向业务/UI 的来源状态只能公开自身授权标识和可展示结果；不得泄露 Device control state、active owner/grant 或内部请求代次。 | 静态投影契约 | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |

<br>

##### 3.1.4.2 用户修改协调器 `WaveformMutationCoordinator`

当前覆盖常用槽最终提交、读取刷新发布边界，以及“正在实际输出的具名波形必须保留在其被改写频道最终计划中”的提交前保护；custom 保存/删除的过渡 CRUD 适配、mutation lease 与读取刷新结果也已接入本协调器。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform-mutation.favorite-slots.changed-commit-publishes-read-refresh-once` | Repository 成功提交一个或多个频道的实际变更时，Coordinator 仅在提交返回后发布一次读取刷新 revision，并返回提交结果与 revision。 | Application service + Repository stub | ✅ | `test/features/controller/application/services/waveform_mutation_coordinator_test.dart` |
| `controller.waveform-mutation.favorite-slots.waits-for-async-publication-before-success` | 读取刷新发布器异步未完成时不得提前返回成功；完成后才携带发布 revision 返回。 | Application service + controllable async publisher | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.no-change-does-not-publish-read-refresh` | 最终计划无逻辑变更时返回成功但不得发布读取刷新，避免无意义读取刷新。 | Application service + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.commit-failure-is-not-published` | Repository 事务失败时返回 `failed`，不得执行读取刷新发布。 | Application service + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.publication-failure-keeps-committed-result` | 数据库提交后读取刷新发布失败时返回 `committedButUnpublished` 并保留原提交结果；调用方不得将其当作未提交失败重试。 | Application service + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.blocks-removal-of-an-actively-playing-waveform` | 活动播放波形若会被本次频道最终计划移除，Coordinator 返回 `blocked(waveformPlaying)`；不得调用 Repository 或发布读取刷新。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.allows-an-actively-playing-waveform-that-remains-referenced` | 活动波形仍位于最终计划中（即使位置已重排）时允许提交，避免把播放保护错误扩大为禁止全部常用槽编辑。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.ignores-active-waveform-in-a-channel-not-written-by-the-request` | request 未改写的频道保持原布局，活动波形不应导致另一频道的提交被误阻止。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.resolves-a-key-only-active-waveform-before-protecting-the-plan` | 活动记录仅有稳定 `waveformKey` 时，Coordinator 必须从当前波形集合解析其 ID 后参与最终计划保护，不能因缺少 id 放行移除。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.blocks-an-unresolved-key-only-active-waveform` | 具名活动的 key 已无法在当前用户库解析时，Coordinator 必须保守阻止提交，避免无法确认引用仍存在时删除播放目标。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.allows-a-key-only-active-waveform-that-remains-referenced` | key 解析为当前波形 ID 且该 ID 仍在最终计划中时，允许提交，避免 key-only 来源被保守逻辑错误锁死。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.blocks-an-ambiguous-key-only-active-waveform` | 历史坏数据造成同一 key 对应多条波形时，Coordinator 不得任意选择一条；必须保守阻止而非放行。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.key-resolution-failure-is-not-committed-or-published` | 为 key-only 活动读取当前波形集合失败时返回 `failed`，不得调用槽位提交或发布读取刷新。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.ignores-zero-strength-and-unidentified-activity` | 强度为零的选中项及无具体 waveform 身份的通用输出并非实际可识别播放，不得阻止常用槽保存。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.favorite-slots.reports-every-active-waveform-removed-by-the-plan` | 同一频道多个来源的活动波形都被计划移除时，阻止结果必须返回完整活动列表，且不得产生部分提交。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.existing-active-is-blocked-without-write-or-publication` | 已持久化 custom 正在实际输出时，保存必须因 lease 拒绝返回带 `playbackActive` 原因的 `blocked`；不得调用 Repository custom 配置提交入口或发布读取刷新。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.save-success-publishes-refresh-and-releases-lease` | 非播放中的既有 custom 保存成功后必须返回写入 ID 与读取 revision，并在结束后释放 lease，使同一目标可继续操作。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.new-save-uses-no-existing-waveform-lease` | 新建 custom 没有既有持久化目标；保存不得因不存在的 mutation target 被阻止，仍须发布读取刷新。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.delete-success-publishes-refresh-and-releases-lease` | 删除既有 custom 必须走 Coordinator、调用删除 CRUD、发布读取刷新，并在返回前释放目标 lease。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.write-failure-is-not-published-and-releases-lease` | custom CRUD 写入失败时返回 `failed`、不得发布读取刷新，且必须释放 lease，避免将该波形永久锁住。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.delete-failure-is-not-published-and-releases-lease` | custom 删除 CRUD 失败时同样返回 `failed`、不得发布读取刷新，且必须释放 lease。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.publication-failure-keeps-commit-and-releases-lease` | custom 已写入而读取刷新发布失败时必须返回 `committedButUnpublished`，不得伪装成未提交失败，并释放 lease。 | Application service + Registry + Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.concurrent-mutation-is-blocked-until-the-first-write-finishes` | 同一既有 custom 的第一笔写入尚未完成时，第二笔保存或删除必须以 `mutationInProgress` 被 lease 阻止，不能并发进入 Repository custom 配置提交入口。 | Application service + Registry + controllable Repository stub | ✅ | 同上 |
| `controller.waveform-mutation.custom.disposed-registry-is-blocked-without-write` | Registry 已销毁时既有 custom 的提交必须以 `disposed` 原因返回 `blocked`，不得触发 Repository custom 配置提交入口或读取刷新。 | Application service + disposed Registry + Repository stub | ✅ | 同上 |
| `controller.repository.custom-config.save-referenced-waveform-atomically-updates-sync-state` | 保存已被常用槽引用的 custom 时，波形/关键帧更新、频道 snapshot、local revision、pending local upload 与 remote pending 清除必须同一事务提交；任一步失败全部回滚。 | Repository + 内存 Drift + SQLite failure trigger | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.repository.custom-config.save-revalidates-content-and-collection-in-transaction` | 新建/更新 custom 必须在事务内重新执行内容和集合校验；名称、关键帧、频道、正式 key 或同频道重名任一非法时不得写入，也不得更新同步 state。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.create-rejects-the-nineteenth-custom-but-allows-historical-overlimit-update` | 第 19 条新 custom 必须被拒绝；历史已超限时，既有 custom 的更新与删除仍可完成，不能把历史数据修复锁死。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.save-unreferenced-waveform-does-not-create-configuration-upload` | 未被任何常用槽引用的 custom 内容更新只写波形/关键帧，不得产生频道 revision、outbox 或清除 remote pending。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.delete-referenced-waveform-normalizes-slots-before-delete` | 删除被常用槽引用的 custom 时，Repository 必须先生成并校验最终槽位计划，再删除波形；若无法保留至少一个有效槽位则整体拒绝且保持原数据。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.delete-referenced-waveform-compacts-slots-and-isolates-channel-sync-state` | 删除有替代候选的引用 custom 后，槽位必须连续压缩、不得再引用已删波形；仅该频道产生新的 snapshot/revision/outbox 并清除其 remote pending，另一频道完全不变。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.delete-last-effective-slot-is-rejected-without-partial-write` | 删除会使频道没有任何有效槽位时，必须拒绝；波形、关键帧、槽位、revision、outbox 与 remote pending 均保持删除前状态。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.repository.custom-config.transaction-write-failure-rolls-back-waveform-slots-and-sync-state` | 在波形、槽位或同步 state 任一物理写入步骤注入失败时，整笔自定义波形提交必须回滚，不能残留已删波形、半套槽位或孤立 outbox。 | Repository + 内存 Drift + SQLite failure trigger | ✅ | 同上 |
| `controller.waveform-mutation.custom.repository-rejection-is-not-published-and-preserves-draft` | Repository 的内容/集合/最少槽位拒绝必须映射为可展示的 `rejected`；Coordinator 不发布读取刷新，页面保留 Editor 草稿与编辑页。 | Application service + Repository stub + Widget | ✅ | `test/features/controller/application/services/waveform_mutation_coordinator_test.dart`、`test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.waveform.custom.persistence-failure-keeps-editor-actionable` | 波形事务写入失败时页面显示失败提示、保留编辑页与数据库原数据，并恢复保存按钮可操作状态；不得把预期失败抛成测试框架异常。 | Widget + 内存 Drift + SQLite failure trigger | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.waveform.custom.referenced-save-flushes-only-after-commit` | 已引用 custom 成功事务提交、Coordinator 已发布读取刷新后，页面才标记本地优先并触发对应频道的后台上传。 | Widget + 内存 Drift + active session + recording API client | ✅ | 同上 |
| `controller.waveform.custom.unreferenced-save-does-not-flush-configuration` | 未引用 custom 的内容保存虽成功，但不改变常用配置 snapshot；页面不得创建/发送配置上传请求。 | Widget + 内存 Drift + active session + recording API client | ✅ | 同上 |

<br>
<br>

## 四、基础流程测试

### 4.1 建库与升级

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.catalog-init.blank-custom-row-does-not-block-default-slots` | 已处于 v15 的历史库若仍残留空名称 custom 行、但频道没有槽位，初始化必须忽略该行并补齐该频道默认槽位。 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |
| `controller.catalog-init.default-slots-are-isolated-per-channel` | 摇摆已有槽位、震动无槽位时，只初始化震动默认槽位；摇摆的槽位、顺序与引用不得重写，反向情形同理。 | Repository + 内存 Drift | ✅ | 同上 |
| `controller.database.v15.favorite-slot-restricts-waveform-delete-after-migration` | 旧版用户库升级到 v15 后，常用槽位仍保留，且删除被引用波形受 `RESTRICT` 外键阻止。 | 数据库迁移 + 临时文件 SQLite | ✅ | `test/core/database/app_database_migration_test.dart` |
| `controller.catalog-init.recovers-keyed-channel-mismatch` | `officialKey` 可确认但频道错误的历史官方行必须由目录初始化修复；波形和常用槽位 Provider 返回修复后的正确频道数据，不能进入失败降级态。 | Provider + 内存 Drift | ✅ | `test/features/controller/application/controller_providers_sync_test.dart` |
| `controller.catalog-init.fresh-user-database-uses-initialization-coordinator` | 新安装或新用户首次打开的空控制器库必须经 `ControllerCatalogInitializationCoordinator` 初始化；读回 bundled 的完整官方 `officialKey` 集合、双频道各 12 格默认槽位、`catalog_state.source=bundled`，并在提交后发布一次读取刷新。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + 隔离内存 Drift | ✅ | 同上 |
| `controller.catalog-init.storage-error-is-returned-as-initialization-failure` | 新协调器的目录/槽位事务发生 SQLite 写入错误时，Provider 必须映射为 `Failed(configurationRepairFailed, repairingConfiguration)`，完整回滚且不得把失败降级为可用旧数据或抛出未分类错误。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + SQLite trigger | ✅ | 同上 |
| `controller.catalog-init.user-storage-error-is-mapped-without-starting-repair` | 用户库打开、迁移或 schema 初始化已报错时，Provider 必须立刻返回 `Failed(userStorageUnavailable, awaitingUserStorage)` 并保留原始诊断；不得等待不到状态变更，也不得调用初始化协调器或写库。 | Provider + 可控 `UserStorageNotifier` | ✅ | 同上 |
| `controller.catalog-init.user-storage-loading-then-error-is-mapped` | 用户库尚为 loading 时 Provider 可以等待；随后变为 error 必须立即完成为 `Failed(userStorageUnavailable, awaitingUserStorage)`，不能永久 pending。 | Provider + 可控 `UserStorageNotifier` | ✅ | 同上 |
| `controller.catalog-init.maps-each-coordinator-failure-and-success-identity` | Provider 必须分别映射 Authority 不可用、Authority 非法、修复失败、读取刷新发布失败和未预期异常的 code/phase，并在成功时原样公开实际应用 Authority 的 source/revision/hash 和发布后的 read refresh revision。 | Provider + fake Authority ports + 内存 Drift | ✅ | 同上 |
| `controller.catalog-init.retry-gate-backs-off-per-storage-epoch` | 同一用户存储 epoch 的已知目录冲突在 30 秒退避内不重复重试；epoch 改变或退避到期后允许新尝试。 | Domain | ✅ | 同上 |
| `controller.catalog-init.fresh-user-database-persists-complete-bundled-authority-state` | 新用户建库成功后 `official_catalog_state` 的 source、revision、hash 和成功时间必须与 bundled Authority 完全一致；两频道各有 12 个连续默认槽位（第 0～2 页、每页 0～3 位），分别引用本频道官方波形。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + 隔离内存 Drift | ✅ | 同上 |
| `controller.catalog-init.fresh-user-database.concurrent-first-reads-share-one-initialization` | 同一 storage epoch 内同时读取 `waveformsProvider` 与 `favoriteSlotsProvider` 时只执行一次建库事务；官方行、默认槽位和 catalog state 不重复写入，读取刷新仅发布一次。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + 隔离内存 Drift | ✅ | 同上 |
| `controller.catalog-init.favorite-slots-by-channel-awaits-shared-initialization` | `favoriteSlotsByChannelProvider` 与全量波形/槽位 Provider 一样必须等待共享目录初始化完成；初始化未完成时保持 loading，完成后才查询指定频道槽位，不能绕过目录修复屏障。 | Provider + 内存 Drift + controllable initialization Future | ✅ | 同上 |
| `controller.catalog-init.read-providers-block-on-non-success-result` | `waveforms`、全量槽位和按频道槽位 Provider 在初始化返回未提交的 `Failed` 或 `Stale` 时，必须抛出携带 Result 的受控阻断错误，且不得查询 Repository 把历史行伪装成成功。 | Provider + 内存 Drift + initialization Result override | ✅ | 同上 |
| `controller.catalog-init.read-providers-allow-committed-catalog-when-version-publication-fails` | 初始化事务已提交但读取刷新发布失败时，三个读取 Provider 必须允许重新从数据库读取健康的波形与槽位；不得把该状态误作可重置的未提交失败。 | Provider + 内存 Drift + initialization Result override | ✅ | 同上 |
| `controller.catalog-init.remote-sync-launcher-does-not-start-on-non-success-result` | 外层远程同步启动器收到初始化 `Failed` 或 `Stale` 时不得启动协调器、不得发起远程请求；初始化/重试 UI 保留其自身的结果处理权。 | Provider helper / initialization Result override | ✅ | 同上 |
| `controller.catalog-init.remote-sync-launcher-starts-after-success` | 外层远程同步启动器仅在初始化返回 `Succeeded` 后启动一次协调器。 | Provider helper / initialization Result override | ✅ | 同上 |
| `controller.catalog-init.recovery-policy-maps-failure-codes` | 纯恢复策略必须把 Authority 失败映射为仅重试、修复事务失败映射为重试加重置、读取刷新发布失败映射为刷新读取、存储/未知失败映射为上层存储恢复；成功与 stale 静默。 | Application service / pure unit | ✅ | 同上 |
| `controller.catalog-init.result-diagnostics-are-immutable` | `Failed` 构造后必须复制并冻结 diagnostics；外部继续修改输入集合或返回集合均不得影响已发布 Result。 | Application model / pure unit | ✅ | 同上 |
| `controller.catalog-init.fresh-user-database.storage-failure-rolls-back-and-keeps-load-failed` | 新用户建库事务发生 SQLite 写入/约束失败时，waveforms、keyframes、slots 与 catalog state 均回滚为空；不得发布读取刷新，初始化状态必须可被页面识别为失败而非把空列表当成功。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + SQLite failure trigger | ✅ | 同上 |
| `controller.catalog-init.fresh-user-database.retry-after-storage-failure-commits-once` | 首次建库失败并清除故障触发条件后，页面显式重试在同一 epoch 能完成一笔完整建库事务；不遗留首次失败的部分数据，版本只在最终成功提交后增加。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + SQLite failure trigger | ✅ | 同上 |
| `controller.catalog-init.history-with-custom-row-uses-new-repair-and-preserves-custom-row` | 含自定义波形的历史库也必须进入新初始化协调器：补齐 Authority 官方目录与双频道槽位，但保留既有 custom 行及其 ID，并在提交后发布一次读取刷新。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + 隔离内存 Drift | ✅ | 同上 |
| `controller.catalog-init.healthy-history-uses-no-change-repair` | 已有完整健康目录、槽位和 catalog state 的历史库必须仍走新协调器的无变更 RepairPlan；不得重写官方行 ID 或槽位布局，仅发布本次已确认的读取刷新 revision。 | Provider + `UserStorageNotifier` + `SessionLifecycle` + 隔离内存 Drift | ✅ | 同上 |
| `controller.config.startup.fetches-channels-before-comparing` | 已由外层确认目录初始化成功后，协调器必须经 `RemoteWaveformConfigFetcher` 并行拉取双频道，再规整、校验和比较；不得自行调用目录初始化。 | Application service + fake API + 内存 Drift | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.startup.rejects-content-invalid-remote-custom-before-pending` | 传输层可解码、但自定义波形关键帧为空/时长无效的远端配置必须被 `WaveformContentValidator` 拒绝；不得进入比较、pending 或应用流程，另一频道健康结果仍可独立保存。 | Application service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.startup.rejects-collection-conflicting-remote-custom-before-pending` | 同一远端频道内 custom 的规范化名称冲突（即使稳定 `waveformKey` 不同）时，协调器必须经 `WaveformCollectionValidator` 拒绝该频道；不得任意选择一个候选或写入 pending，另一频道仍独立完成。 | Application service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.startup.rejects-duplicate-remote-slot-reference-before-pending` | 同一远端频道把一个官方波形重复放入两个槽位时，协调器必须经 `FavoriteSlotValidator` 拒绝；不得进入比较或 pending，另一频道仍独立完成。 | Application service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.config.use-cloud.revalidates-invalid-content-before-apply` | 用户点击“使用远端”后的重新拉取必须再次走内容校验；若新响应内容非法，返回该频道失败、保留原本地配置，不能复用旧 pending 或写入部分远端数据。 | Application service + fake API + 内存 Drift | ✅ | 同上 |
| `controller.catalog-init.fresh-user-database.stale-session-does-not-publish-or-affect-next-user` | 新用户建库尚未结束时 SessionLease 因退出/切换账号失效，旧任务不得发布读取刷新或向新账号 Provider 返回成功；新账号库保持未被旧任务写入。 | Provider + `UserStorageNotifier` + 可控初始化边界 + `SessionLifecycle` + 两个隔离内存 Drift 用户库 | ✅ | 同上 |

<br>

### 4.2 新增本地连接设备历史表




<br>

### 4.2 新增本地连接设备历史表

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.product-history.migrate.creates-empty-table` | 真实线上 v14 临时 SQLite 用户库升级至 v15 后，创建以 `product_code` 为主键的本地产品连接历史表，字段完整、表初始为空且 `foreign_key_check` 无孤儿引用；旧 `DeviceBindings` 记录因无法可靠识别产品类型不得被推断为 ONE 或 MIO 历史。 | 数据库迁移 + 临时文件 SQLite | ✅ | `test/core/database/v15_controller_product_history_migration_test.dart` |
| `device.product-id.storage-code.round-trips` | `OmaoProductId` 的 ONE/MIO 稳定存储码可双向解析，未知码明确返回 `null`。 | Domain | ✅ | `test/features/device/domain/models/omao_product_id_test.dart` |
| `device.product-history.record.preserves-first-connection` | 真实 UserDao/Device Repository 写入 ONE、MIO 产品历史；同一产品再次成功连接时保留首次连接时间，仅更新最近连接时间和设备元数据，并将空白设备元数据规范为 `null`。 | Data/Repository + 内存 Drift | ✅ | `test/features/device/data/device_product_history_repository_test.dart` |
| `device.product-history.record.failure-preserves-existing-history` | 数据库拒绝既有产品行的更新时，Repository 将错误上抛且已保存的首次/最近连接时间、设备元数据保持不变。 | 同上 | ✅ | 同上 |
| `device.product-history.record.rejects-expired-write-lease` | 写队列租约失效后拒绝产品历史写入，且不产生历史行。 | Data/Repository + 写队列 | ✅ | 同上 |
| `device.product-history.record.isolated-by-user-storage` | 两个账号使用独立用户库时，一个账号写入的产品连接历史不得被另一账号读取。 | Data/Repository + 两个隔离 UserStorage | ✅ | 同上 |
| `device.product-profile.resolve.rejects-unknown-profile` | 不在产品目录中的 Profile 明确不映射为产品。 | 同上 | ✅ | 同上 |
| `device.product-history.connection.records-confirmed-known-product` | 单候选自动连接在 GATT 已确认的已知 Profile 成功连接后调用 Device Repository，并传入产品、设备 ID 与名称；成功写入后才发布完成事件，随后创建 ONE 的一次性产品聚焦 token 并刷新产品集合读取；会话终止必须清除该 token。 | Controller Flow + Device Repository fake | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `device.product-history.connection.records-confirmed-mio-product` | 已确认 OMAO-MIO v5.3 Profile 成功连接后，连接流程必须记录 MIO 稳定产品 ID 与设备身份，成功后生成 MIO 的一次性产品聚焦 token 并发布产品集合读取刷新。 | 同上 | ✅ | 同上 |
| `controller.connection.completion-waits-for-runtime-product-before-focusing` | Device 完成事件先于 runtime 产品目录到达时，Flow 必须保留待交付逻辑设备；目录随后发布匹配 MIO runtime 后才生成一次性聚焦 token，不能因瞬时缺少产品事实而丢失跳转。 | Controller Flow + 可控 Device operation/runtime providers | ✅ | 同上 |
| `controller.connection.reconnect-same-device-publishes-new-focus-token` | 同一逻辑设备在已消费上一次 token 后经历新的非完成操作并再次完成连接时，Flow 必须生成递增的新 token；不能因上次完成事件的去重状态而漏掉重新连接后的跳转。 | 同上 | ✅ | 同上 |
| `device.product-history.connection.failure-keeps-confirmed-connection-and-refreshes` | 产品历史持久化失败不得使已确认的设备连接退化为失败；连接流仍可刷新读取，但首次连接因历史中无产品而不会获得可传给分页容器的目标页。 | 同上 | ✅ | 同上 |
| `device.product-history.connection.skips-unknown-profile` | 未知 Profile 即使连接成功也不写产品历史。 | 同上 | ✅ | 同上 |
| `device.product-history.connection.skips-failed-profile` | 连接失败时不得写入产品历史。 | 同上 | ✅ | 同上 |
| `device.runtime-product-connections.filters-ready-known-products` | 运行时产品集合只接受 `ready` 且 `isOutputAvailable` 的已识别 ONE/MIO Profile；未知 Profile、连接中和不可输出连接均不得出现，并固定输出 ONE→MIO 顺序。 | Device Provider / RuntimeCatalog fake | 🟡 | 待补充 |
| `device.runtime-product-connections.returns-empty-without-ready-products` | 当所有连接均为 degraded/reconnecting 等非 ready 状态，或虽 ready 但 Profile 未知时，运行时产品集合必须为空，不能借用历史产品填充。 | 同上 | ✅ | 同上 |
| `device.runtime-product-connections.deduplicates-stable-target` | 同一产品意外存在多个 ready 连接时，集合只能保留一个可路由目标，按最新 connection session、再按 logical device ID 作确定性选择。 | 同上 | ✅ | 同上 |
| `device.runtime-product-connections.removes-disconnected-product` | Registry 发布连接断开后，运行时集合必须移除对应产品，不能依赖本地产品历史保留已断开设备。 | 同上 | ✅ | 同上 |
| `device.runtime-product-connections.propagates-registry-error` | Registry 连接流异常必须作为 Provider error 暴露，不能被错误降级为空集合或历史产品集合。 | 同上 | ✅ | 同上 |

<br>

### 4.3 控制器产品页面模型

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.product-page.config.maps-device-product` | Device 域的稳定 `OmaoProductId` 显式映射到对应的 Controller 展示产品，不能依赖存储字符串或 BLE Profile。 | Presentation model / Domain | ✅ | `test/features/controller/presentation/models/controller_product_test.dart` |
| `controller.product-page.config.defines-distinct-page-contracts` | ONE 与 MIO 必须分别定义标题、说明、无障碍标签和电机卡片数量；ONE 为两张、MIO 为一张，不能复用为同一页面合同。 | 同上 | ✅ | 同上 |
| `controller.product-page.reads-connected-products-in-display-order` | 当前账号的产品历史映射为展示产品并去重，且无论数据库返回顺序如何均固定为 ONE 在前、MIO 在后。 | Provider + Device Repository fake | ✅ | `test/features/controller/application/controller_product_providers_test.dart` |
| `controller.product-page.presentation-order.uses-catalog-order` | 产品展示顺序 Provider 必须以产品目录顺序投影当前可展示集合，入口与产品容器不再自行按枚举或历史顺序重排。 | Provider + Device Repository fake | ✅ | 同上 |
| `controller.product-entry-facts.ready-preset-output-is-active` | ONE 只有在唯一 ready runtime、Controller preset 获授权且至少一个电机强度大于 0 时，才发布有效强度输出。 | ProviderContainer + fake runtime / output grant | ✅ | 同上 |
| `controller.product-entry-facts.non-granted-source-is-not-active` | ready 设备即使存在强度值，若 preset 来源状态未获授权，不能被误判为 Controller 强度开启；页面不读取其他 owner。 | 同上 | ✅ | 同上 |
| `feature.source-coordinators-are-the-only-raw-output-state-listeners` | Controller、Resonance、Story 的页面、notifier 与其他业务组件不得订阅 raw Device 输出状态或其 Provider；仅各来源协调器可内部核验自身 grant，并将结果投影为来源状态。 | 静态架构契约 | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |
| `controller.product-entry-facts.zero-strength-is-not-active` | preset grant 已获授权但所有 ONE 电机强度为 0 时，必须视为无有效强度输出。 | 同上 | ✅ | 同上 |
| `controller.product-entry-facts.mio-preset-output-is-active` | MIO 单电机以其独立强度状态参与相同的 preset grant 判定，不能依赖 ONE 双电机状态。 | 同上 | ✅ | 同上 |
| `controller.product-entry-facts.requires-one-ready-runtime` | connecting runtime 或同产品多 runtime 冲突时，均不得发布已连接事实或有效强度输出。 | 同上 | ✅ | 同上 |
| `controller.product-page.reads-storage-failure-is-exposed` | 产品历史读取失败必须作为 Provider error 暴露，不能降级为空产品集合。 | 同上 | ✅ | 同上 |
| `controller.product-page.reads-waits-for-user-storage` | 用户数据库尚在打开时 Provider 保持 loading；存储就绪后才读取产品历史，不能提前使用未初始化数据库。 | Provider + 可控 UserStorage | ✅ | 同上 |
| `controller.product-page.reads-refreshes-after-confirmed-connection` | 本地成功连接写入后发布轻量读取刷新，已被监听的产品集合必须重新读取并出现新产品；刷新不能通过提前打开未被监听的用户存储实现。 | 同上 | ✅ | 同上 |
| `controller.product-page.reads-exposes-user-storage-failure` | 用户数据库初始化失败必须作为 Provider error 暴露，不能降级为空产品集合或继续调用历史 Repository。 | 同上 | ✅ | 同上 |
| `controller.product-page.reads-persisted-current-user-history` | 产品集合 Provider 必须通过当前用户存储创建的真实 Device Repository 读取持久化历史，而非仅依赖 fake Repository。 | Provider + 隔离内存 Drift | ✅ | 同上 |
| `controller.motor-waveform-card.unavailable-hides-unimplemented-controls` | MIO 单电机卡在能力未接入时展示独立不可用说明，不创建波形分页、设置或强度控件，并具有产品专属根语义标识。 | Widget | ✅ | `test/features/controller/presentation/controller_motor_waveform_card_test.dart` |
| `controller.motor-waveform-card.ready-forwards-waveform-selection` | 通用卡片在 ready 状态按显式 `cardId` 生成波形语义标识，并只将选择位置回调给父页面。 | 同上 | ✅ | 同上 |
| `controller.motor-waveform-card.disabled-prevents-strength-change` | 通用卡片处于 disabled 状态时强度控件必须禁用，用户操作不得触发回调。 | 同上 | ✅ | 同上 |
| `controller.motor-waveform-card.disabled-prevents-settings-navigation` | 设置入口显式禁用时必须暴露不可用语义，点击不得进入配置页或触发父页面回调。 | 同上 | ✅ | 同上 |
| `controller.motor-waveform-card.parent-selection-updates-visible-page` | 父页面更新选中页后，通用卡片必须切换可见波形页并同步对应分页语义的选中状态。 | 同上 | ✅ | 同上 |
| `controller.screen.appends-connect-device-page` | 统一产品容器只有一个产品时，必须渲染产品页与固定新增设备末页共两页，并同步两个页码指示点。 | Widget | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.screen.preserves-provided-product-order` | 统一产品容器必须保留入口传入的产品顺序并去重，不得按 ONE/MIO 枚举重排；新增设备页固定追加在末尾。 | 同上 | ✅ | 同上 |
| `controller.screen.initial-focus.opens-requested-product` | 外部入口传入产品初始焦点时，容器以该产品页初始化；不得先展示第 0 个产品后再跳页。 | 同上 | ✅ | 同上 |
| `controller.screen.initial-focus.opens-connect-device-page` | 外部入口没有任何强度输出或 ready 连接命中时，容器必须以新增设备末页初始化。 | 同上 | ✅ | 同上 |
| `controller.screen.page-change-forwards-visible-product` | 首次展示及横向切换到产品页时，必须将可见产品通知给入口组合层，以同步该产品的当前 Device 控制 target；切到 MIO 页面不得继续把强度手势路由给 ONE。 | Widget | ✅ | 同上 |
| `controller.connection.product-intent.rejects-mismatched-profile` | 产品页发起扫描后，仅该产品页立刻投影为连接中，其他产品页保持未连接；随后若确认 Profile 与意图不匹配，必须清除过渡态并拒绝连接。 | Controller flow + Device runtime | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller.screen.back.invokes-provided-intent` | 调用方提供返回意图时，固定 AppBar 的返回操作必须只转发该意图。 | 同上 | ✅ | 同上 |
| `controller.screen.product-update-resets-invalid-active-page` | 已在 MIO 页时产品集合缩减为仅 ONE，容器必须回到 ONE 页且保留产品页与新增设备页的两个指示点，不能保留失效 MIO 页。 | 同上 | ✅ | 同上 |
| `controller.screen.product-update.preserves-current-product` | 当前停留在仍存在的产品页时，产品集合增加新型号后必须继续展示该产品，不能按旧索引或新增型号改变焦点。 | 同上 | ✅ | 同上 |
| `controller.screen.connect-page.focuses-new-product` | 当前停留新增设备页且集合刷新出现新产品时，必须自动跳到该新产品页，新增设备页仍为最后一页。 | 同上 | ✅ | 同上 |
| `controller.screen.connect-page.known-product.stays` | 当前停留新增设备页且重复连接已有产品型号时，不能新增产品页或改变当前新增设备页焦点。 | 同上 | ✅ | 同上 |
| `controller.screen.connection-success.focuses-known-product` | 已有 ONE/MIO 产品页时，从新增设备页重新连接已存在的 MIO，连接成功的一次性 token 必须定位到 MIO；用户随后手动回到新增设备页后，相同 token 的 rebuild 不得再次抢占焦点。 | 同上 | ✅ | 同上 |
| `controller.screen.connect-page.reuses-fixed-shell` | 使用默认新增设备内容时，滑到新增设备末页后必须出现连接内容根语义；产品容器必须通过 `ControllerPageShell` 提供唯一的背景、固定 AppBar 与返回语义。 | 同上 | ✅ | 同上 |
| `controller.page-shell.composes-shared-chrome` | 页面外壳必须提供控制器背景、固定 AppBar、默认标题、稳定返回语义、内容 body 与状态栏样式；未提供 overlay 时不得创建额外覆盖内容。 | Widget + ProviderScope | ✅ | `test/features/controller/presentation/controller_page_shell_test.dart` |
| `controller.page-shell.appearance.uses-current-controller-mode` | 外壳必须将当前全局外观模式注入控制器 AppearanceScope；暗色持久化状态 hydrate 后不得继续使用亮色 scope/token。 | Widget + Provider override | ✅ | 同上 |
| `controller.page-shell.body.fills-content-region` | body 必须位于 AppBar 下方，并填满标题栏以下的可用宽度/高度，保证首次连接页和产品分页页拥有相同内容坐标系。 | 同上 | ✅ | 同上 |
| `controller.page-shell.customization.applies` | 调用方传入标题和返回语义标识时，外壳必须替换默认值且不得保留默认返回标识。 | 同上 | ✅ | 同上 |
| `controller.page-shell.back.forwards-provided-intent` | 调用方提供返回回调时，返回操作只能透传该回调。 | 同上 | ✅ | 同上 |
| `controller.page-shell.back.pops-current-route-by-default` | 未提供返回回调时，返回操作必须仅弹出当前路由，不影响前一页。 | Widget + Navigator | ✅ | 同上 |
| `controller.page-shell.overlay.layers-above-body` | 提供 bodyOverlay 时，覆盖层必须与 body 同处内容区并绘制在 body 上方，供产品分页指示器等局部覆盖层使用。 | Widget + ProviderScope | ✅ | 同上 |
| `controller.entry.history-without-runtime-opens-connect-device` | 已有产品历史但没有有效强度输出或 ready 连接时，入口仍创建统一产品容器，但首屏必须是新增设备页。 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_entry_screen_test.dart` |
| `controller.entry.external-focus.prefers-active-strength` | 多产品中存在 Controller 已获授权的有效强度输出时，入口必须优先定位该产品页，即使较早产品仅处于 ready 连接。 | 同上 | ✅ | 同上 |
| `controller.entry.external-focus.uses-active-mio-runtime` | 运行时目录、MIO preset 输出授权及 MIO 强度状态共同形成有效输出时，入口必须经真实产品事实聚合优先定位 MIO；产品历史输入顺序不得改变目录展示顺序。 | Widget + Provider override | ✅ | 同上 |
| `controller.entry.external-focus.uses-first-ready-runtime` | 没有有效强度输出且 ONE/MIO 都 ready 时，入口必须经真实产品事实聚合按产品目录顺序定位第一个产品，不能按历史输入顺序选择 MIO。 | 同上 | ✅ | 同上 |
| `controller.entry.external-focus.falls-back-to-connect-device` | 所有产品都没有有效强度输出且没有 ready 连接时，入口必须定位新增设备页。 | 同上 | ✅ | 同上 |
| `controller.entry.history-empty.shows-first-connection` | 当前账号没有产品连接历史时，入口必须展示首次连接页，不能创建完整控制器页面。 | 同上 | ✅ | 同上 |
| `controller.entry.connect-page.injects-builder` | 有产品历史时入口必须显式注入新增设备内容 Builder；末页仍由容器提供稳定新增设备页面 Key。 | 同上 | ✅ | 同上 |
| `controller.entry.history-load-failure.keeps-loading-state` | 产品历史读取失败时入口保持加载占位，不能误展示首次连接页或控制器页面。 | 同上 | ✅ | 同上 |
| `controller.entry.history-change.updates-product-pages` | 已展示入口收到产品历史更新后，必须将新集合传给完整控制器页面；单产品时已有产品页与新增设备页两个指示点，双产品更新后展示三个指示点。 | 同上 | ✅ | 同上 |
| `controller.entry.history-change.focuses-new-product` | 入口持续监听产品历史；用户停留新增设备页时，历史新增 MIO 后必须将更新传给容器并自动显示 MIO 页。 | 同上 | ✅ | 同上 |
| `controller.entry.connection-success.waits-for-product-history` | 连接成功意图的目标页尚未存在时，入口不得把意图交给容器；产品历史刷新出现 MIO 后才转交同一 token 并定位到 MIO。 | 同上 | ✅ | 同上 |
| `controller.entry.connection-success.focuses-known-product-immediately` | 目标产品已在当前历史中时，入口必须立刻向容器交付连接成功 token 并定位到该产品页；交付后的帧回执必须清除连接流 token，避免页面重建再次跳转。 | 同上 | ✅ | 同上 |
| `controller.entry.storage-epoch.hides-previous-products` | 存储 epoch 切换且新账号产品历史仍在读取时，入口必须隐藏旧账号的产品容器并显示加载态。 | 同上 | ✅ | 同上 |
| `controller.first-connection.internal-app-bar-keeps-content-below-toolbar` | 无产品历史时，首次连接完整页面必须通过 `ControllerPageShell` 提供透明 AppBar、返回按钮和位于工具栏下方的连接内容。 | Widget | ✅ | `test/features/controller/presentation/first_connection_screen_test.dart` |
| `controller.connect-device.content-excludes-page-chrome` | 可复用新增设备内容只提供带 `controller.content.connect-device` 根语义的连接内容与稳定开始连接语义，不得创建 Scaffold 或 AppBar，以便嵌入控制器分页。 | 同上 | ✅ | 同上 |
| `controller.connect-device.initial-content.scrolls` | 新增设备初始内容在受限页面高度内必须提供独立滚动容器，不能因说明、连接按钮和购买入口同时存在而发生纵向溢出。 | 同上 | ✅ | 同上 |
| `controller.connect-device.initial-content.separates-connect-action` | 初始说明必须位于独立滚动视口，去连接按钮固定在视口外且不得与其重叠；说明区保留底部空隙，受限高度时允许滚动查看。 | 同上 | ✅ | 同上 |
| `controller.connect-device.connecting-keeps-connection-content` | BLE 已停止扫描且候选设备已清空、但 Device 仍处于连接中时，连接页必须继续显示连接中内容，不能错误回退到初始空设备页。 | 同上 | ✅ | 同上 |
| `controller.connect-device.connecting-keeps-activity-animation` | Device 处于连接中时，连接页加载环必须持续旋转；扫描结束后的 GATT/Profile 建连阶段不得出现静止而造成卡顿感。 | 同上 | ✅ | 同上 |
| `controller.connect-device.connecting-on-entry.starts-activity-animation` | 连接页在 Device 已处于连接中时被创建或重建，加载环必须立即启动；不得依赖此前扫描页已运行的动画控制器。 | 同上 | ✅ | 同上 |
| `controller.connect-device.connection-terminal.restores-initial-content` | 连接中的 Device 进入断开终态后，连接页必须结束连接中展示并恢复初始内容；不得遗留搜索中页面。 | 同上 | ✅ | 同上 |
| `controller.connect-device.start-begins-scan-and-shows-search` | 点击可复用连接内容的开始连接入口必须调用连接流扫描，并切换到搜索中内容。 | 同上 | ✅ | 同上 |
| `controller.connect-device.candidate-selection-forwards-candidate` | 搜索到多个候选设备时，用户点击某一设备的连接入口必须将同一个候选交给连接流，不能按列表位置或名称重新构造。 | 同上 | ✅ | 同上 |
| `controller.first-connection.back-stops-active-scan` | 首次连接完整页面返回时，若扫描仍在进行，必须先停止扫描再执行返回意图。 | 同上 | ✅ | 同上 |
| `controller.product-page.composes-scrollable-product-content` | 单个产品页必须直接持有独立纵向滚动容器、产品滚动语义和状态卡；不再依赖额外的通用内容容器组件。 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.product-page.mio-composes-single-motor-content` | MIO 产品页持有独立滚动容器和状态卡，只渲染一张具有 MIO 标题/描述的 `mio-vibration` 单电机卡，且不得渲染 ONE 的摇摆或震动卡。 | 同上 | ✅ | 同上 |
| `controller.editor.mio-scope.allows-vibration-only-device` | MIO 的 vibration 路由在设备 scope 与能力匹配时允许进入编辑器；仍由能力校验拒绝不支持频道。 | Widget + Provider override | ✅ | `test/features/controller/presentation/controller_editor_context_gate_test.dart` |
| `controller.editor.mio-scope.rejects-unsupported-swing` | MIO 路由即使携带正确 scope，若请求未声明的 swing 频道仍必须在入口处拒绝。 | Widget + Provider override | ✅ | 同上 |
| `controller.mio-editor.open.shows-selected-suction-tab` | MIO 常用配置显示单个已选中的「吮吸」标签，带图标、深紫色选中底色和 16 号文字。页面继续展示 MIO 的波形与常用槽。 | 页面 + MIO 配置数据替身 | 🟡（待运行） | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` |
| `controller.editor.mio-routes.allow-vibration-scope` | Router 在 MIO device context 的 scope 与 vibration 能力匹配时，常用配置和新建波形路由均进入对应编辑页面。 | Router + Widget | ✅ | `test/core/router/app_router_test.dart` |
| `controller.editor.mio-offline-route-preserves-mio-scope` | MIO 控制页在没有当前 Device runtime 的离线场景进入常用配置时，路由仍携带 `omaoMio` scope 并跳过仅依赖设备 ID 的运行时校验；不得回退为 ONE 双通道配置。 | Router + Widget | ✅ | 同上 |
| `controller.remote-config-fetcher.fetches-scoped-channels-and-accepts-legacy-one-response` | 所有拉取请求均携带 `scope`；历史响应缺失 `scope` 时固定解释为 `omao_one`，保证 ONE 的存量数据可继续读取。 | Application + fake API | ✅ | `test/features/controller/application/remote_waveform_config_fetcher_test.dart` |
| `controller.remote-config-fetcher.rejects-cross-scope-response` | 请求 MIO scope 时，服务端回传 ONE 或未知 scope 必须作为非法 payload 拒绝，不能进入 MIO 同步流程。 | Application + fake API | ✅ | 同上 |
| `controller.config.mio-sync.requests-scoped-vibration-only` | MIO 启动同步只请求 vibration，并以 `scope=omao_mio` 拉取。 | Application + fake API | ✅ | `test/features/controller/application/waveform_config_sync_coordinator_test.dart` |
| `controller.config.mio-sync.rejects-unscoped-or-cross-scope-response` | 缺失 scope 的历史响应按 ONE 解释；MIO 不得将其写入 pending/本地配置。 | Application + fake API | ✅ | 同上 |
| `controller.config.mio-sync.uploads-scoped-payload` | MIO 上传 body 必须带 `scope=omao_mio`，且只写 vibration endpoint。 | Application + fake API | ✅ | 同上 |
| `controller.product-page.mio-controls-update-mio-state` | 当前 MIO 目标下，产品页卡片选择 preset 和调整强度后，分别更新独立的 MIO 状态，不触碰 ONE 状态。 | 同上 | ✅ | 同上 |
| `controller.output-grant.preset-acquires-exact-target` | Controller 开启预设输出时只能经 `DeviceControlActions` 为当前 exact target 提交 `preset` 申请；业务不预检其他 owner 或仲裁顺序。只有返回 grant 后才绑定 player，关闭时归还同一 grant。 | Service + typed Device control fake | ✅ | `test/features/controller/application/controller_preset_output_control_test.dart` |
| `controller.product-page.preset-does-not-precheck-story-owner` | Controller 页面不得读取 Story owner 或 Device 原始输出状态来禁用预设强度操作；只以连接可用性决定控件是否可操作，已连接时由后续 preset 申请结果决定是否实际输出。 | Widget 页面边界 | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.output-grant.deduplicates-inflight-same-target` | 同一产品/target 的并发强度操作只允许发起一次 `preset` grant 请求；两个调用共同等待同一结果，不能将同 owner 的新 grant 误当抢占目标并安全停止。 | Service + delayed Device actions fake | ✅ | 同上 |
| `controller.output-grant.mio-player-emits-vibration-with-zero-swing-placeholder` | MIO 播放器周期帧必须包含 `swing: 0` 占位和按强度计算的 vibration 值；该帧与 Device 的单马达零值占位放行合同共同覆盖，确保不会再被误判为 unsupportedChannel。 | Service + fake clock/output | ✅ | 同上 |
| `controller.output-grant.unavailable-target-does-not-acquire` | 当前 target 不可用时，Controller 不申请 grant、不绑定 player，也不回退到其他 ready 设备。 | 同上 | ✅ | 同上 |
| `controller.output-grant.release-uses-device-safety-stop-as-the-only-idle-path` | Controller 归还预设 grant 时必须仅由 Device 执行带确认的安全停止；播放器解绑不得并发提交旧 output 的 idle 帧。 | 同上 | ✅ | 同上 |
| `controller.output-grant.revocation-detaches-and-reacquires` | 当前 grant 变为 revoked/unavailable 后，Controller 必须解绑播放器并丢弃 held grant；再次启用时只能重新申请 grant，不能复用已撤销对象。 | 同上 | ✅ | 同上 |
| `controller.output-grant.same-owner-new-grant-detaches-old-output` | 即使 Device 仍报告 `preset` owner，若 exact target 的 active grant ID 已变为另一份 grant，Controller 也必须解绑旧播放器；不得只按 owner 相同继续发送。 | 同上 | ✅ | 同上 |
| `controller.preset-state.separates-granted-from-preempted-intent` | 预设 UI 的“已授权”必须同时匹配来源持有 grant 与 Device exact-state；同 owner 的新 grant 或撤销后，保留的强度意图不得继续显示为已开启。 | Service + controllable Device state stream | ✅ | 同上 |
| `controller.preset-state.projects-requesting-and-rejected` | 用户启动时先投影 `requesting`；Device 拒绝且目标不可用时必须投影 `unavailable` 与拒绝原因，不能将 slider 意图误显示为输出已开启。 | Service + typed Device control fake | ✅ | 同上 |
| `controller.player.stops-after-current-session-output-is-rejected` | 当前 exact session 的输出返回 `grantRevoked` 后，播放器必须停止周期任务、清除输出与 target；后续 tick 不得继续提交旧 grant。 | Service + fake clock/output | ✅ | 同上 |
| `controller.mode-entry.notifier-keeps-intent-without-control-domain` | 控制域尚未 attach 时，Controller Notifier 的强度意图仍保持在本地状态，但不抛出异常、不取得其他 target 的授权，也不产生输出。 | Provider + unavailable Device control domain | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.notifier.capability-rejects-unsupported-channel` | SelectedDeviceContext 已提供能力事实时，ONE Notifier 拒绝未声明的通道选择、强度和双通道提交；不产生播放意图。 | Provider + SelectedDeviceContext | ✅ | `test/features/controller/application/controller_state_test.dart` |
| `controller.product-page.mio-hides-one-connection-state` | 全局连接流确认连接 ONE 时，MIO 页面必须投影为未连接，不能展示 ONE 的设备名、电量或连接态。 | 同上 | ✅ | 同上 |
| `controller.connection.product-view.hides-other-connected-product` | 单一连接流已确认 ONE 后，产品状态投影仅向 ONE 暴露设备信息；MIO 视图必须为默认未连接状态。 | Application model / pure unit | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |
| `controller.connection.product-view.never-falls-back-to-feature-connection-facts` | 设备目录没有该产品时，即使 Controller 仍保留旧设备名和已连接状态，产品视图也显示默认名称和未连接状态，且不暴露可选设备。 | Application model / pure unit | 🟡（待运行） | 同上 |
| `controller.connection.product-view.blocks-conflicting-product-devices` | 同产品存在多个连接时，产品视图报告冲突，不暴露已连接状态或设备 ID。 | Application model / pure unit | ✅ | 同上 |
| `controller.connection.product-view.exposes-only-own-operation` | 扫描/连接意图属于 MIO 时，只有 MIO 产品视图可见连接中与扫描状态；ONE 视图保持未连接。 | 同上 | ✅ | 同上 |
| `controller.connection.product-view.projects-device-disconnecting` | MIO runtime 发布断开中时，只有 MIO 产品页投影设备名与断开中状态；ONE 页面仍保持未连接，且 MIO 不再视为已连接。 | 同上 | ✅ | 同上 |
| `controller.connection.product-view.keeps-products-independent` | ONE 与 MIO 同时连接时，两个产品页必须各自投影自己的设备名和连接态；将 MIO 选为当前控制目标不得使 ONE 断开或被隐藏。 | Application model / pure unit | ✅ | 同上 |
| `controller.connection.status-card.omits-global-device-selector` | 控制器状态卡不得重新呈现全局“当前操作设备”选择器；页面仅展示自身产品对应设备的状态与连接操作。 | Widget | ✅ | `test/features/controller/presentation/controller_device_status_card_test.dart` |
| `controller.connection.status-card.transitions.disable-toggle` | 状态卡在连接中和断开中均展示独立状态语义、禁用连接切换按钮并拒绝点击，避免用户重复发起连接生命周期操作。 | Widget | ✅ | `test/features/controller/presentation/controller_device_status_card_test.dart` |
| `controller.connection.current-device-picker.selects-page-target-without-registry-action` | 当前设备选择器消费 Device 连接快照；切换当前操作目标只更新逻辑设备选择，不连接、断开或替换其他 BLE 连接。 | Widget + Device snapshot | ✅ | `test/features/controller/presentation/controller_product_page_test.dart` |
| `controller.connection-contracts.keep-ble-out-of-feature-read-models` | Controller 连接流不重新暴露 `managedConnections`，使用日志不重新依赖 `BleConnectionManager` 或 `BleManagedConnection`。 | Static dependency contract | ✅ | `test/features/controller/application/controller_connection_flow_state_test.dart` |
| `controller.architecture.device-boundary.rejects-ble-compatibility-dependencies` | Controller、Resonance、Story 的 application/presentation 不得直接引用 BLE manager/registry、lease、arbitrator、Profile/GATT 或协议编码器；必须消费 Device 的上下文、控制与输出契约。 | Static dependency contract | ✅ | 同上 |
| `controller.binding.compatibility-entry.remains-removed` | Controller Provider 不得重新暴露 active/list/by-id binding 入口或经 Controller repository 读取 binding；绑定读取只能从 Device Provider 进入。 | Static dependency contract | ✅ | 同上 |
| `controller.usage-log.device-binding.serializes-fallback-identity` | 使用日志已有明确逻辑设备但连接快照缺少名称/序列号时，必须经 Device binding 仓储补全型号和序列号，并按既有上传请求契约发送。 | Service + Device Repository + 内存 Drift + recording HTTP adapter | ✅ | `test/features/controller/application/services/waveform_usage_log_service_test.dart` |
| `controller.connection.product-intent.rejects-mismatched-profile` | 从 MIO 页面发起连接而最终确认 ONE Profile 时，连接流必须主动断开、清除产品操作/连接身份并且不写产品历史。 | Controller Flow + Device Repository fake | ✅ | `test/features/controller/application/controller_connection_flow_session_test.dart` |
| `controller.connection.link-loss.projects-device-lifecycle` | Controller 将当前逻辑设备的重连中与恢复失败分别投影为连接中和断开。终态后迟到的 ready 无效；确认连接写入本地绑定与连接历史，后续遥测中的名称不覆盖连接展示名。 | 连接流程 + Registry + 可控 Manager + 内存 Drift | 🟡（待运行） | 同上 |

<br>

### 4.11 其他基础逻辑测试

自定义波形基线使用固定 JSON fixture；官方内置预设的完整输出基线已集中登记于“2.3.2.1 数据库 - 官方预设波形”。真实扫描、连接、GATT 发现和电机物理输出仍不纳入普通自动化测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `controller.waveform.json.round-trips-storage-fields` | 包含时长、发送间隔、延迟和 7 个关键帧的自定义波形 JSON 往返后与原对象相等，字段值和关键帧数量不变 | Golden/Domain | ✅ | `test/features/controller/waveform_golden_test.dart` |
| `controller.waveform.strength.normalizes-designed-boundaries` | 固定断言设计值 0/1/2/3/7/8/14/15/16/33/66/100 的归一化结果保持兼容 | Golden/Domain | ✅ | 同上 |
| `controller.waveform.strength.applies-modes-and-rounds` | 固定断言波形值 8/15/16/33/66/100 在 33%、66%、100% 三档强度下的输出与取整结果保持兼容 | Golden/Domain | ✅ | 同上 |
| `controller.waveform.custom.mapping-preserves-input` | 编辑器中的名称、频道及首个滑块值保存后映射为自定义 Waveform；波形值按既定阈值归一化 | Widget + 内存 Drift | ✅ | `test/features/controller/presentation/new_waveform_screen_test.dart` |
| `controller.favorite-slot.select-updates-player` | 控制器选择波形并设置强度后，状态与当前 target participant 持有同一 Waveform | Provider/Service | 🟡 | `test/features/controller/application/controller_state_test.dart`；旧断言仍依赖迁移适配器 |
| `controller.favorite-slot.select-swing-updates-player` | 控制器选择摇摆波形并设置强度后，状态与当前 target participant 持有同一 Waveform | Provider/Service | 🟡 | 同上；旧断言仍依赖迁移适配器 |
| `controller.connection.disconnected-resets-intensity` | fake BLE 断开时两个强度归零、participant 停止且不再保留预设信号源 | Provider + fake BLE | 🟡 | 同上；旧断言仍依赖迁移适配器 |
| `controller.connection.initial-ready-keeps-output-off` | 刚连接且用户尚未操作时，可保留两个频道的默认常用波形选中，但强度均为 0，participant 不得启动 | Provider + fake BLE | 🟡 | 同上；旧断言仍依赖迁移适配器 |
| `controller.waveform.custom.output-matches-baseline` | 数据库读回 fixture 中的自定义波形后，连续 1 个周期及回绕首包的 `逻辑时间:payload` 与 fixture 一致 | 输出契约 | ✅ | `test/features/controller/application/custom_waveform_output_test.dart` |
| `controller.waves.consistency.01` | 内置调试波形目录与输出基线的名称、频道、时序和关键帧结构一致。 | 输出契约 | ✅ | `test/features/controller/controller_waveform_output_consistency_test.dart` |
| `controller.waves.consistency.02` | 单频道各强度档位的定时逻辑输出与基线一致，并在停止时只发送一次 idle。 | 输出契约 + fake BLE | ✅ | 同上 |
| `controller.waves.consistency.03` | 双频道组合波形在共享调度器下的逻辑输出序列与基线一致。 | 输出契约 + fake BLE | ✅ | 同上 |
| `controller.waves.consistency.04` | 首帧延迟符合输出基线，调度器不会提前提交波形帧。 | 输出契约 + fake BLE | ✅ | 同上 |
| `controller.waveform.custom.delete-cleans-slots` | 删除自定义波形后，数据库中的波形、关键帧及关联常用槽位均不再保留 | Repository + 内存 Drift | ✅ | `test/features/controller/data/controller_repository_test.dart` |




<br>
