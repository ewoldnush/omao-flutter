# Flutter测试清单-Resonance

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、产品逻辑测试

### 2.0 导入数据库事务

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.transaction.persists-resources` | 批次提交后可读取媒体和配套资源引用及核对快照 | Repository + 内存 Drift | ✅ | `test/features/resonance/data/import_transaction_test.dart` | 无 |
| `resonance.import.transaction.rollback-preserves-empty-database` | 提交前取消后整个批次回滚 | Repository + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.transaction.child-failure-rolls-back-batch` | 子表写入失败时主表和此前子表写入均回滚 | Repository + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.transaction.busy-retries-after-rollback` | 确认回滚后才重试忙锁事务，最终没有重复记录 | Repository + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.transaction.delete-removes-records-only` | 纯数据库删除返回被解除的引用 | Repository + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.transaction.replace-preserves-release-path` | 原子替换资源后返回旧引用并保存新引用 | Repository + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.references.includes-legacy-and-collection` | 全量引用读取包含旧版信号路径及合集封面 | Repository + 内存 Drift | ✅ | 同上 | 无 |

### 导入空间预算

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.budget.checked-arithmetic-rejects-overflow` | 预算算术和 ZIP 无符号字段拒绝超范围值 | Domain | ✅ | `test/features/resonance/application/import_space_ledger_test.dart` | 无 |
| `resonance.import.budget.shared-pool-reserves-atomically` | 共享池不足时拒绝整个阶段且不残留预留 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.same-volume-combines-headroom` | 同卷目录合并后只计算一次安全余量 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.changed-volume-fails-closed` | 目录卷身份改变时停止使用旧票据 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.ticket-adjustment-is-idempotent` | 票据增额重复消息不重复记账 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.concurrent-chunks-respect-reservation` | 并发数据块不得重复使用阶段票据剩余额度 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.write-directory-verifies-volume` | 分块写入前核对实际目录所在卷与票据一致 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.cleanup-retries-real-ticket` | 写入后容量复查失败时保留票据占用，清理后重试并释放 | Service + 受控空间探测 | ✅ | `test/features/resonance/application/import_ticket_chunk_budget_test.dart` | 无 |
| `resonance.import.budget.stage-adapter-verifies-volume` | 阶段适配器核对卷身份并绑定批次和阶段 | Service | ✅ | 同上 | 无 |
| `resonance.import.budget.mobile-probe-rejects-unknown-pool` | 无法证明多个文件系统的容量关系时拒绝 | 平台桥接替身 | ✅ | `test/features/resonance/application/mobile_import_volume_probe_test.dart` | 无 |
| `resonance.import.budget.mobile-probe-rejects-unavailable-capacity` | 平台返回无效容量时拒绝 | 平台桥接替身 | ✅ | 同上 | 无 |
| `resonance.import.artifact.cancel-waits-for-writer` | 取消后等写入退出再清理归属目录 | Service + 受控替身 | ✅ | `test/features/resonance/application/import_artifact_lifecycle_test.dart` | 无 |
| `resonance.import.artifact.referenced-refuses-cleanup` | 已提交引用的产物拒绝按失败产物清理 | Service + 受控替身 | ✅ | 同上 | 无 |
| `resonance.import.artifact.copy-checks-each-chunk` | 每个数据块写入前检查预算、写入后更新预算并关闭句柄 | Service + 受控替身 | ✅ | `test/features/resonance/application/anchored_import_directory_test.dart` | 无 |
| `resonance.import.artifact.cancel-closes-writer` | 取消后等写入句柄关闭再允许清理 | Service + 受控替身 | ✅ | 同上 | 无 |
| `resonance.import.artifact.large-input-splits-bounded-chunks` | 大数据块按上限拆分并逐块检查额度 | Service + 受控替身 | ✅ | 同上 | 无 |
| `resonance.import.artifact.cleanup-retries-budget-release` | 写入退出后的额度复查失败时，清理后重试并释放数据块占用 | Service + 受控替身 | ✅ | 同上 | 无 |
| `resonance.import.artwork.owned-copy-preserves-format` | 封面字节按实际格式写入专属产物 | Service + 受控替身 | ✅ | `test/features/resonance/application/owned_artwork_extraction_test.dart` | 无 |
| `resonance.import.artwork.cancel-waits-native-reader` | 取消时等待原生封面读取退出后才清理 | Service + 受控替身 | ✅ | 同上 | 无 |

### 2.1.1 播放测试-新增/修改播放列表

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.playlist.direct-all.empty-creates-single-entry` | 点击“全部”条目且当前无播放列表时，创建仅含该条目的播放列表，将其设为当前项 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.playlist.direct-all.new-entry-inserts-and-selects` | 点击“全部”中未在当前播放列表的条目时，将其插入原当前项后一位、设为当前项；原播放列表其余项不被替换 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-all.existing-moves-and-selects` | 点击“全部”中已在当前播放列表的非当前条目时，将其移动到原当前项后一位、设为当前项，且不产生重复 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.sequential-rebuilds` | 点击合集中条目，已有播放列表且用户模式为顺序循环时，清空旧列表并按合集原顺序重建；选中条目索引与合集一致，模式保持顺序循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.single-rebuilds` | 点击合集中条目，已有播放列表且用户模式为单曲循环时，清空旧列表并按合集原顺序重建；选中条目索引与合集一致，模式保持单曲循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.empty-rebuilds-sequential` | 点击合集中条目，且生成前无播放列表时，按合集原顺序创建播放列表、模式为顺序循环；选中条目的索引与其在合集中的索引一致 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.direct-collection.shuffle-rebuilds-complete-cycle` | 点击合集中条目，已有播放列表且用户模式为随机播放时，清空旧列表；所选条目位于新播放列表第一项，其余条目随机排列，一个无干扰播放周期内与合集条目一一对应、无缺少无重复；不要求每次排列不同于合集顺序 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.new-entry` | 使用添加到播放列表，将不在当前播放列表中的条目插入当前项后方，且当前项不变 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.existing-entry` | 使用添加到播放列表，将已在当前播放列表中的条目移动到当前项后方，且不产生重复 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.add-after-current.empty-playlist` | 使用添加到播放列表，没有播放列表时新增仅含该条目的播放列表 | PlaylistService | ✅ | 同上 |
| `resonance.player.direct-all.loads-selected` | 点击“全部”条目后，播放器加载并播放所选条目 | PlayerStateNotifier + fake audio service | ✅ | `test/features/resonance/application/player_state_test.dart` |
| `resonance.player.direct-collection.sequential-loads-selected` | 点击合集中条目，顺序循环模式下，播放器加载并播放所选条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.direct-collection.single-enables-track-loop` | 点击合集中条目，单曲循环模式下，播放器加载并播放所选条目，且底层单曲循环标记开启 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.direct-collection.shuffle-loads-selected` | 点击合集中条目，随机模式下，播放器加载并播放位于新播放列表第一项的所选条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.add-preserves-playback-state` | 添加到当前播放列表不改变正在播放或暂停状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |

<br>
<br>

### 2.1.2 播放测试-播放操作

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.playlist.repeat-mode-preserves-current` | 依次切换单曲循环、随机播放、列表一次、列表循环时，当前播放条目保持不变 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.playlist.repeat-mode.single-preserves-queue` | 用户切换为单曲循环时，播放列表条目内容、顺序和当前项均不变，仅模式变为单曲循环 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.repeat-mode.shuffle-reorders-upcoming` | 用户切换为随机播放时，当前项移动为第一项；其余条目只改变顺序，且与切换前一一对应、数量不变 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.shuffle.next-before-tail-keeps-order` | 随机列表当前项不是队尾时，下一首按当前随机队列的后一项推进，不重新生成队列 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.tail-next-by-repeat-mode.wraps` | 队尾下一首在单曲循环、列表循环、列表一次时切至第一首 | PlaylistService | ✅ | 同上 |
| `resonance.playlist.tail-next-by-repeat-mode.shuffle-rebuilds` | 随机模式下用户手动在队尾切换下一首时，基于当前播放列表重建无重复随机列表，并切至新列表第一首 | PlaylistService | ✅ | 同上 |
| `resonance.player.repeat-mode.default-is-sequential` | 无本地播放模式偏好时，首次初始化恢复为列表循环，而非列表一次 | PlayerStateNotifier + mock SharedPreferences | ✅ | `test/features/resonance/application/player_state_test.dart` |
| `resonance.player.play-pause-delegates` | 播放、暂停操作正确委派给底层音频服务 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.single-entry.sequential-keeps-looping` | 列表循环仅有一条时，底层保持当前 source 循环且持续播放，不在曲终暂停 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.single-entry.shuffle-keeps-looping` | 随机播放仅有一条时，沿用持续播放语义：底层保持当前 source 循环，不在曲终暂停 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.repeat-mode-unified-writes` | 循环模式经 PlayerStateNotifier 统一同步到播放列表、底层单曲循环标记和本地偏好 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.repeat-mode.shuffle-preserves-playback-state` | 用户切换为随机播放时，底层播放/暂停状态保持不变，不额外加载或播放条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.shuffle.tail-manual-next-plays-reshuffled-first` | 随机列表在队尾时，用户手动下一首后加载并播放新随机列表第一项 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.shuffle.tail-completion-plays-reshuffled-first` | 随机列表在队尾自然播放结束后，加载并播放新随机列表第一项 | PlayerStateNotifier + fake audio service + completion stream | ✅ | 同上 |
| `resonance.player.next-previous-autoplay` | 上一首、下一首正确更新当前项，并重新加载和自动播放相邻条目 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.clear-stops-and-resets` | 清空播放列表时停止底层音频，并重置当前条目和播放状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-non-current` | 删除非当前曲目不重新加载音频，当前播放内容保持不变 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-next-preserves-state` | 删除非队尾当前曲目时切至下一首，并保持循环模式和正在播放状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-tail-wraps-first-preserves-paused` | 删除队尾当前曲目时切至第一首，并保持循环模式和暂停状态 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.playlist.remove-current-only-stops` | 删除唯一当前曲目时停止底层播放并清空列表 | PlayerStateNotifier + fake audio service | ✅ | 同上 |
| `resonance.player.surface-sync.mini-to-full` | MiniPlayer 暂停后，全屏播放控件同步显示为播放状态 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/player_surface_sync_test.dart` |
| `resonance.player.surface-sync.full-to-mini` | 全屏播放控件开始播放后，MiniPlayer 同步显示为暂停状态 | Widget + fake audio service | ✅ | 同上 |

<br>
<br>

### 2.2 列表测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.collection.entry-displays-metadata` | “全部”和合集中的条目可读回标题、封面、时长、艺人、专辑、媒体路径等展示信息 | Repository + 内存 Drift | ✅ | `test/features/resonance/data/resonance_repository_test.dart` |
| `resonance.collection.create-persists` | 新建合集后标题和关联音声 id 可读回，列表顺序稳定 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.add-entry` | “全部/合集”条目通过单条添加可正确写入目标合集 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.add-entry-idempotent` | 同一条目重复添加到同一合集不会产生重复关联 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.picker-membership-state` | 单条或批量选择添加时，已包含全部所选条目的合集 id 能被准确识别为不可选状态 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection-picker.all-entry-existing-membership-disabled` | 从“全部”条目的更多菜单进入“添加到合集”弹窗时，已包含该条目的合集显示“已添加”且语义为 disabled；未包含该条目的合集仍可选择并使“完成”可用。 | Widget + 内存 Drift | ✅ | `test/features/resonance/presentation/collection_picker_dialog_test.dart` |
| `resonance.screen.tabs-stay-below-internal-app-bar` | 共鸣“全部/合集”标签页在内部 AppBar 下方正常排列；背景仍铺满屏幕，切换标签不产生重复顶部空白或布局溢出 | Widget + Provider | ✅ | `test/features/resonance/presentation/resonance_screen_layout_test.dart` |
| `resonance.collection.detail-stays-below-internal-app-bar` | 合集内部详情页背景全屏，合集标题栏位于内容上方，合集头部和条目列表紧贴 toolbar 下方 | Widget + Provider | ✅ | 同上 |
| `resonance.collection.batch-add-missing-only` | 从合集中批量添加时，已有条目与未添加条目状态正确，最终只补齐缺失条目 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.remove-preserves-entry-data` | 从合集移除条目不影响条目存储、全部列表及其他合集中的关联 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-cleans-links` | 删除合集只删除合集及交叉关联，不误删音声实体 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.rename-from-list` | 合集列表入口重命名通过统一操作持久化新名称 | Service + 内存 Drift | ✅ | `test/features/resonance/application/collection_service_test.dart` |
| `resonance.collection.rename-from-detail` | 合集内入口重命名通过统一操作持久化新名称 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-from-list` | 合集列表入口删除通过统一操作移除合集 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-from-detail` | 合集内入口删除通过统一操作移除合集 | Service + 内存 Drift | ✅ | 同上 |
| `resonance.collection.replace-cover` | 修改合集封面时复制新文件、更新合集封面路径，并在成功后清理旧封面 | Service + 内存 Drift + 临时文件 | ✅ | 同上 |
| `resonance.entry.delete-completely-cleans-media` | 从“全部”删除条目时，音频、图片、字幕、信号、台本文件及数据库附带信息全部清理，并从所有合集移除 | Repository + 内存 Drift + 临时文件 | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.removes-noncurrent` | 从“全部”确认删除非当前播放条目时，先从运行时播放列表移除该条目，不重新加载、不停止或打断当前播放；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | `test/features/resonance/presentation/audio_entry_delete_playback_test.dart` |
| `resonance.entry.delete.runtime-playlist.current-advances-preserving-play-state` | 从“全部”确认删除非队尾当前播放条目时，播放列表切至下一条并加载；删除前正在播放则继续播放，删除前暂停则保持暂停；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.current-tail-wraps-preserving-paused` | 从“全部”确认删除队尾当前播放条目时，播放列表回绕至第一条并加载，暂停状态保持；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.delete.runtime-playlist.current-only-stops-and-resets` | 从“全部”确认删除唯一当前播放条目时，停止底层播放，清空运行时播放列表及 `currentEntry`、位置、时长；随后删除持久化条目 | Widget + PlayerStateNotifier + fake repository/audio service | ✅ | 同上 |
| `resonance.entry.rename-propagates` | 从任一列表重命名后，全部和所有拥有该条目的合集显示一致的新名称 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.sort-orders-entries` | 条目列表验证字母正序、字母倒序、时间正序、时间倒序，切换排序后按目标字段返回而非退化为插入顺序 | Provider/Repository | ✅ | `test/features/resonance/application/sort_test.dart` |
| `resonance.collection.sort-orders-collections` | 合集列表验证字母正序、字母倒序、时间正序、时间倒序，切换排序后按目标字段返回而非退化为插入顺序 | Provider/Repository | ✅ | 同上 |


<br>
<br>

### 2.3 导入匹配规则

本节只覆盖自动匹配：从文件集输入到 `ImportService` 的导入执行结果（音频的字幕、封面、台本路径）为止。不进入封面暂存、人工选择、跳过或确认覆盖阶段；这些交互另行测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.match.exact-basename` | 音/视频与去除后缀后同名的字幕、封面、台本自动关联；例如 `文件.wav` 对应 `文件.vtt`、`文件.png`、`文件.txt` | Service | ✅ | `test/features/resonance/application/import_matching_test.dart` | 无 |
| `resonance.import.match.media-basename-prefix` | 资源文件以完整音/视频 basename 开头时自动关联；例如 `文件.wav` 对应 `文件.wav.vtt`、`文件.wav.1.png` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.first-segment` | 前两种规则均未命中时，以第一个 `.` 前的名称关联；例如 `文件.声音.wav` 对应 `文件.字幕.vtt`、`文件.第一幕.png` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.rule-priority` | 同一资源可满足多条名称规则时，严格按完全同名、完整媒体 basename 前缀、首段名称的顺序选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.subtitle-format-priority` | 同一名称规则内有多个字幕候选时，按 `srt > vtt > sub > stl > lrc` 选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.cover-format-priority` | 同一名称规则内有多个封面候选时，按 `jpeg > jpg > png > tiff > tif > gif > webp > bmp > heif > heic > hdr` 选择 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.lexical-tiebreak` | 名称规则和格式优先级仍相同时，按稳定字典序选择第一个候选；例如 `文件.wav.a.vtt` 优先于 `文件.wav.b.vtt` | Service | ✅ | 同上 | 无 |
| `resonance.import.match.multi-media-independent` | 多个同名或近似名音/视频分别独立选择最优字幕、封面、台本，不因其他媒体已匹配而被占用 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.unmatched-resources-not-auto-bound` | 未匹配的字幕、封面、台本不自动写入任何音频；无资源匹配的音/视频仍正常导入。封面是否进入后续人工匹配不属于本合同 | Service | ✅ | 同上 | 无 |
| `resonance.import.match.zip-and-files-consistent` | 直接文件与 ZIP 导入在相同相对文件集下使用同一自动匹配规则并得到等价关联结果 | Service + 动态 ZIP | ✅ | 同上 | 无 |
| `resonance.import.match.txt-subtitle-detects-format` | `.txt` 资源自动识别为字幕格式后参与匹配 | Service + 临时文件 | ⏸️ | 后续优化：待确定文本字幕格式识别规则 | 无 |

<br>
<br>

### 2.4 导入需求测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.entry-only-in-all` | “全部”页显示导入入口，合集页不显示；系统文件选择与完整导入链路由 Patrol 覆盖 | Widget | ✅ | `test/features/resonance/presentation/import_entry_test.dart` | 无 |
| `resonance.import.internal-app-bar-keeps-content-below-toolbar` | 资源导入页背景全屏，内部 AppBar 位于导入预览/错误提示上方，正文不再通过重复 top padding 被整体推下 | Widget + Provider | ✅ | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.top-bar.renders-white-title-and-help-action` | 资源导入页标题保持白色，右侧操作使用帮助按钮资源并保留可操作语义；搜索状态和取消操作不受影响 | Widget | ✅ | 同上 | 无 |
| `resonance.import.title.deduplicates-sequentially` | 导入文件名去掉扩展名后作为条目名；已有同名、同名1、同名2 时，新条目按十进制连续命名为同名3 | Service + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.preview.rejects-duplicate-basename` | 同一次普通文件选择出现来自不同目录的同 basename 时，拒绝并给出稳定错误，避免资源自动匹配歧义 | Service + 临时文件 | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.preview.selection-count-displays` | 勾选、取消、全选和反选后，预览页“已选 x/y”始终正确；不支持文件不计入 | Widget + fake ImportState | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.result.displays-success-and-failure-counts` | 导入结果页显示成功数、失败数；部分失败时显示每项失败原因 | Widget + fake ImportResult | ✅ | `test/features/resonance/presentation/import_result_view_test.dart` | 无 |
| `resonance.import.result.zero-failure-displays` | 全部成功时显示成功数量与失败 0，且不显示失败原因区域 | Widget + fake ImportResult | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.files-enters-matching-phase` | 普通文件导入预览识别封面并关联到对应音频，进入统一人工封面匹配输入 | Service | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.manual-cover.zip-enters-matching-phase` | ZIP 导入预览识别封面并关联到对应音频，进入统一人工封面匹配输入 | Service + 动态 ZIP | ✅ | 同上 | 测试时生成 ZIP；无真实 fixture |
| `resonance.resource-replacement.invalid-subtitle-restores-old` | 新字幕为空或解析失败时，旧字幕记录和文件保持不变，失败导入文件清理 | Service + 内存 Drift + 临时文件 | ✅ | 同上 | 无 |
| `resonance.resource-replacement.script-cleans-old-file` | 替换台本成功后，旧台本数据库记录和旧文件清理，新台本记录和文件保留 | Service + 内存 Drift + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover-selection-tracks-and-prevents-duplicates` | 人工封面匹配选择可选中/取消；同一音频已被其它封面选择时不可重复分配 | Provider | ✅ | `test/features/resonance/application/manual_cover_matching_test.dart` | 无 |
| `resonance.import.manual-cover-confirm-persists-cover-and-cleans-old` | 确认人工封面匹配后更新音频封面，清理旧封面并保留源封面文件 | Provider + Repository + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.auto-refreshes-entry-list` | 确认手动封面匹配后，已订阅的音频列表自动重算并读到新封面路径，无需额外刷新操作 | Provider + Repository + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.manual-cover.auto-refreshes-mini-player` | 当前播放条目完成手动封面匹配后，播放器内存中的当前条目自动换为新封面路径，供迷你播放器立即重建渲染 | Provider + fake PlayerState + Repository | ✅ | 同上 | 无 |
| `resonance.collection-cover.import-entry.list-more` | 合集列表中点击指定合集卡片的“更多操作”后，必须出现“修改合集封面”；选择该操作后调用图片选择器。复制、数据库更新与旧封面清理由 `resonance.collection.replace-cover` 服务测试覆盖。 | Widget + mock FilePicker | ✅ | `test/features/resonance/presentation/collection_cover_import_test.dart` | 无 |
| `resonance.collection-cover.import-entry.detail-button` | 合集内页头部提供“修改合集封面”按钮（`resonance.collection-detail.change-cover`）；点击后调用与列表“更多”同一图片选择入口。当前入口暂不开放，保留为后续实现合同（暂不做功能入口）。 | Widget + mock FilePicker | ⬜ | `test/features/resonance/presentation/collection_cover_import_test.dart` | 无 |
| `resonance.resource-import.cover-entry` | 从“全部”及“合集”条目右侧更多进入资源导入页，封面入口可见且可定位 | Widget | ✅ | `test/features/resonance/presentation/audio_entry_action_sheet_test.dart` | 无 |
| `resonance.resource-import.subtitle-script-entry` | 从“全部”及“合集”条目右侧更多进入资源导入页，字幕和台本入口均可见且可定位 | Widget | ✅ | 同上 | 无 |
| `resonance.subtitle-script.import-entry.more-menu` | 全屏播放页的“字幕选项”更多菜单提供“导入字幕/封面/台本”，并复用统一资源导入 Sheet | Widget + fake player state；Patrol 覆盖文件选择 | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 当前播放音频 |

<br>
<br>

### 2.5 播放全屏

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.player.fullscreen.empty-state` | 无当前播放条目时，全屏页显示无播放状态，播放、上一首、下一首和播放列表控件处于禁用状态 | Widget + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 无 |
| `resonance.player.fullscreen.metadata` | 有当前条目时，全屏页显示标题、艺术家、播放列表标题和封面/唱片区域 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.cover-display` | 当前播放条目设置本地封面路径时，全屏封面/唱片区域使用该文件路径渲染封面 | Widget + fake player state | ✅ | 同上 | 本地 PNG fixture |
| `resonance.player.fullscreen.imported-cover-refreshes-display` | 当前播放条目导入新封面成功后，播放器状态更新会使全屏封面区域立即改用新文件路径渲染 | Widget + fake player state | ✅ | 同上 | 两个本地 PNG fixture |
| `resonance.player.fullscreen.repeat-settings` | 全屏页播放设置入口可打开循环模式设置，选择模式后按钮图标和播放状态同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.playlist-entry` | 全屏页播放列表入口可打开播放列表页面，当前播放列表和当前项保持一致 | Widget + fake playlist service | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.display-mode-cycle` | 全屏页可在封面、字幕、台本三种显示模式间切换，标题和主体内容随模式更新 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.playback-animation-sync` | 播放、暂停和切换当前条目时，唱片旋转与唱针动画状态同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.short-title-static` | 歌名和歌手文本未超过可显示长度时保持固定显示，不触发滚动 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.long-title-marquee-loops` | 歌名和歌手文本超过可显示长度时，从开头滚动到末尾后跳回开头并循环显示全名 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.bottom-control-panel` | 全屏页底部显示播放控制面板，并与当前播放状态保持同步 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.device.current-target-displays-name` | 播放器仅展示新 Device target 接口判定可用的 runtime 快照名称，并以该 target 开启控制入口。 | Widget + Device target/runtime override | ✅ | 同上 | 无 |
| `resonance.player.device.no-target-hides-ready-device` | 新 Device target 接口不可用时，播放器显示连接入口且不回退展示任意 ready Device 名称。 | Widget + Device target/runtime override | ✅ | 同上 | 无 |
| `resonance.active-motors.maps-ready-products-to-stable-motor-order` | 当前 ready 的 ONE/MIO 产品连接映射为稳定顺序的 `oneSwing`、`oneVibration`、`mioSuction` descriptor，并提供对应产品标题。 | Provider + runtime 连接 fake | ✅ | `test/features/resonance/application/resonance_motor_providers_test.dart` | 无 |
| `resonance.active-motors.returns-empty-when-runtime-catalog-has-no-ready-output` | 运行时设备目录没有 ready 输出设备时，电机 Provider 返回空集合，不得借用产品历史或虚构 ONE/MIO 控件。 | 同上 | ✅ | 同上 | 无 |
| `resonance.active-motors.updates-with-runtime-product-change` | 运行时连接产品由 ONE 切换为 MIO 时，电机描述集合必须同步从 ONE 双电机变为仅 MIO 吮吸，不能缓存旧产品。 | 同上 | ✅ | 同上 | 无 |
| `resonance.motor-controls.projects-mio-controller-selection-and-strength` | MIO 波形选择和强度均投影 Controller 的同一状态；Resonance 不得维护第二份预设强度，强度仍按 Controller 规则钳制。 | Provider | ✅ | `test/features/resonance/application/resonance_motor_providers_test.dart` | 无 |
| `resonance.motor-controls.projects-one-controller-waveform-and-strength` | ONE 摇摆、震动的波形选择和强度均投影 Controller 的同一状态，Resonance 不得维护第二份预设状态。 | Provider | ✅ | 同上 | 无 |
| `resonance.motor-controls.resets-mio-state-when-account-session-terminates` | 账号会话终止时，经 Resonance 兼容入口读取的 Controller MIO 本地预设和强度立即恢复默认值，不能泄漏到后续账号会话。 | Provider + SessionLifecycle | ✅ | 同上 | 无 |
| `resonance.motor-controls.mio-catalog-loading-blocks-controls` | MIO 生产目录仍在读取时，Resonance 控件保持 loading，不能把它解释为空候选或显示临时默认预设。 | Provider | ✅ | 同上 | 无 |
| `resonance.motor-controls.mio-catalog-error-propagates` | MIO 生产目录读取失败时，Resonance 必须向调用方透传错误，不能降级为可操作的空控件。 | Provider | ✅ | 同上 | 无 |
| `resonance.player.active-product-motors.preset-picker-renders-every-motor` | ONE+MIO 同时活跃时，选择弹窗按稳定产品电机顺序展示 ONE 摇摆、ONE 震动、MIO 吮吸三组候选；提交 MIO 选择不覆盖 ONE 已选波形。 | Widget + fake signal/controller state | ✅ | 同上 | 无 |
| `resonance.player.preset-picker.rejects-new-unselected-active-motor` | 弹窗打开后运行时新增 ONE 电机时，旧草稿缺少新活跃电机的选择，点击完成必须保持弹窗并拒绝提交。 | Widget + fake signal/controller state | ✅ | 同上 | 无 |
| `resonance.player.preset-picker.rejects-when-no-active-motor-remains` | 弹窗打开后全部电机断开时，点击完成必须保持弹窗，不能把空集合当作有效预设提交。 | Widget + fake signal/controller state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.cover-subtitle-horizontal-swipe` | 封面页和字幕页支持左右滑动切换显示模式 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.script-horizontal-swipe-disabled` | 台本页不响应页面级左右滑动，手势保留给台本内部渲染器 | Widget + fake player state | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.play-pause` | 全屏页播放/暂停按钮根据当前状态显示，并正确委派播放和暂停操作 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/player_controls_test.dart` | 无 |
| `resonance.player.fullscreen.previous-next` | 全屏页上一首/下一首按钮正确委派相邻曲目切换，并同步当前条目 | Widget + fake audio service | ✅ | 同上 | 无 |
| `resonance.player.fullscreen.seek` | 全屏页拖动进度条将目标位置委派给播放器，当前进度显示同步更新 | Widget + fake audio service | ✅ | `test/features/resonance/presentation/seek_bar_test.dart` | 无 |

<br>
<br>

### 2.6 字幕与台本显示

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.player.fullscreen.subtitle-options` | 字幕选项入口、字幕翻译开关和字幕跟随状态可操作，并反映到对应 Provider 状态 | Widget + fake subtitle state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` | 无 |
| `resonance.resource-replacement.subtitle-cleans-old-file` | 替换字幕成功后，旧字幕数据库记录和旧文件清理，新字幕记录和文件保留 | Service + 内存 Drift + 临时文件 | ✅ | `test/features/resonance/application/resource_replacement_service_test.dart` | 无 |
| `resonance.subtitle-import.replaces-active-entry` | 导入字幕复制文件、解析格式并将字幕关联到当前播放音频；不影响其他音频的字幕关联 | Service 集成 + 内存 Drift + 临时文件 | ✅ | 同上 | 两条音频记录、`.lrc` fixture |
| `resonance.script-import.replaces-active-entry` | 导入台本复制文件并关联到当前播放音频；替换时清理旧台本记录和文件，不影响其他音频 | Service 集成 + 内存 Drift + 临时文件 | ✅ | 同上 | 两条音频记录、`.md` fixture |
| `resonance.subtitle-import.single-select` | 从资源面板选择“字幕”后，仅接受一个字幕文件；取消选择不产生文件或数据库变更 | Patrol + 系统文件选择器 fake/driver | ⬜ | `patrol_test/features/resonance/subtitle_script_import_test.dart` | 有效 `.lrc`/`.srt` fixture |
| `resonance.script-import.single-select` | 从资源面板选择“台本”后，仅接受一个台本文件；取消选择不产生文件或数据库变更 | Patrol + 系统文件选择器 fake/driver | ⬜ | 同上 | 有效 `.md`/`.pdf` fixture |
| `resonance.subtitle-import.shared-flow.replaces-and-refreshes-entry` | 字幕空态页和资源 Sheet 共用的导入核心会校验、隔离存储并替换当前条目旧字幕 | Service 集成 + 内存 Drift + 临时文件 | ✅ | `test/features/resonance/application/subtitle_resource_import_service_test.dart` | `.lrc` fixture |
| `resonance.subtitle-import.shared-flow.rejects-invalid-format` | 共用字幕导入核心拒绝不支持的文件格式，且不写入资源或关联 | Service + 临时文件 | ✅ | 同上 | `.txt` fixture |
| `resonance.subtitle-import.invalid-format` | 选择非字幕扩展名时显示格式错误，不写入文件、不替换既有字幕 | Service/Widget + fake picker | ✅ | 同上 | `.txt` 或图片 fixture |
| `resonance.subtitle.follow-auto-scroll` | 播放进度跨越字幕时间点时，开启跟随会将当前字幕滚动到视口中心；用户手动滚动后暂停跟随，超时后恢复 | Widget + fake subtitle/player state | ✅ | `test/features/resonance/presentation/subtitle_view_test.dart` | 三条以上已解析字幕 |
| `resonance.subtitle.follow-toggle` | 更多菜单的“字幕跟随”开关可关闭/开启自动跟随；关闭后回到顶部且不再因播放进度自动滚动 | Widget + fake subtitle/player state | ✅ | 同上 | 三条以上已解析字幕 |
| `resonance.subtitle.translation.display` | 开启字幕翻译后请求翻译 Provider，并按时间轴在原字幕下展示译文；关闭后只展示原文 | Widget + fake subtitle translation state | ✅ | 同上 | 原字幕及对应译文 fixture |
| `resonance.subtitle.translation.failure` | 翻译加载中显示提示，失败时保留原字幕并显示降级提示，不阻断播放或字幕跟随 | Widget + fake failing translation service | ✅ | 同上 | 原字幕 fixture |
| `resonance.subtitle.import-entry.empty-state` | 无字幕时，字幕页显示“导入字幕”入口；点击后直接进入单文件字幕选择流程 | Widget + callback fake；Patrol 尚待补文件选择 | 🟡 | 同上 | 无字幕音频、`.lrc` fixture |
| `resonance.subtitle.scroll-and-seek` | 字幕列表可上下滑动；点击某条字幕委派 seek 到该条起始时间，并恢复跟随状态 | Widget + fake audio service/subtitle state | ✅ | 同上 | 多条已解析字幕 |
| `resonance.script.display` | 已导入的文本台本在台本模式加载并显示内容；缺失、空文件或读取失败时显示空状态 | Widget + fake repository + 可注入文本读取 | ✅ | `test/features/resonance/presentation/script_view_test.dart` | 无 |
| `resonance.script.scroll` | 文本台本可独立上下滚动；在台本模式下页面级左右滑动保持禁用，不与台本滚动冲突 | Widget + fake repository / 长文本；Widget + fake player state | ✅ | `test/features/resonance/presentation/script_view_test.dart`、`player_screen_test.dart` | 无 |

<br>
<br>

### 2.7 数据支持格式测试

本节验证真实文件经过正式解析/识别逻辑后，是否能产出后续业务可消费的数据：字幕必须产出带文本和起始时间的时间轴 cue，音频必须通过导入前的媒体内容校验，视频必须被识别并进入音轨抽取路径，图片必须被识别为可选封面。本节不覆盖字幕页面跟随、播放器控制或导入确认后的数据库持久化；这些行为见前文对应测试。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.format.subtitle.srt.parses-real-cues` | SRT 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_subtitle_format_real_fixture_test.dart` | 1 个 SRT，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.vtt.parses-real-cues` | WebVTT 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 VTT，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.lrc.parses-real-cues` | LRC 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 LRC，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.sub.parses-real-cues` | Micro DVD 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 SUB，并在 profile 填 `lines`、`cues` |
| `resonance.format.subtitle.stl.parses-real-cues` | Spruce STL 真实字幕必须解析出 profile 声明的文本和时间点 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个 STL，并在 profile 填 `lines`、`cues` |
| `resonance.format.audio.mp3.accepts-real-fixture` | MP3 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_audio_format_real_fixture_test.dart` | 1 个可播放 MP3 |
| `resonance.format.audio.flac.accepts-real-fixture` | FLAC 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 FLAC |
| `resonance.format.audio.wav.accepts-real-fixture` | WAV 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 WAV |
| `resonance.format.audio.aac.accepts-real-fixture` | AAC 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 AAC |
| `resonance.format.audio.m4a.accepts-real-fixture` | M4A 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 M4A |
| `resonance.format.audio.ogg.accepts-real-fixture` | Ogg 真实音频必须通过导入前的媒体内容校验 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个可播放 Ogg |
| `resonance.format.video.mp4.routes-to-audio-extraction` | 含音轨 MP4 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_video_format_real_fixture_test.dart` | 1 个含音轨 MP4 |
| `resonance.format.video.mov.routes-to-audio-extraction` | 含音轨 MOV 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 MOV |
| `resonance.format.video.mkv.routes-to-audio-extraction` | 含音轨 MKV 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 MKV |
| `resonance.format.video.avi.routes-to-audio-extraction` | 含音轨 AVI 真实视频在正式导入预览中必须识别为视频，从而进入音轨抽取路径 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个含音轨 AVI |
| `resonance.format.cover.jpeg.classifies-as-real-cover` | JPEG/JPG 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart` | 1 个真实 JPEG/JPG 图像 |
| `resonance.format.cover.png.classifies-as-real-cover` | PNG 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | ✅ | 同上 | 1 个真实 PNG 图像 |
| `resonance.format.cover.tiff.classifies-as-real-cover` | TIFF 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_tiff_format_real_fixture_test.dart` | 1 个真实 TIFF 图像 |
| `resonance.format.cover.gif.classifies-as-real-cover` | GIF 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_gif_format_real_fixture_test.dart` | 1 个真实 GIF 图像 |
| `resonance.format.cover.webp.classifies-as-real-cover` | WebP 真实图像 fixture 必须被识别为可选择封面 | Service + SHA 校验真实 fixture | 🟡 | `test/real_fixtures/resonance/resonance_cover_webp_format_real_fixture_test.dart` | 1 个真实 WebP 图像 |
| `resonance.format.script.pdf.classifies-as-real-script` | 真实 PDF 台本在正式导入预览中必须识别为可选择台本，并关联至同名音频条目 | Service + SHA 校验真实 fixture | ✅ | `test/real_fixtures/resonance/resonance_script_format_real_fixture_test.dart` | 1 个真实 PDF 台本，并在 profile 填 SHA |

<br>
<br>

### 2.8 下拉栏/锁屏控制

本节的普通 Flutter 测试只验证 Dart 侧媒体会话合同：向 `audio_service` 发布的元数据/播放状态，以及系统命令回调到播放领域后的业务结果。测试不启动 Android `MediaSession`、前台服务或通知栏；通知卡片在具体 ROM 的实际展示、媒体按键分发与后台存活由 Patrol、Android instrumentation 或人工真机回归负责。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.media-session.metadata.publishes-current-entry` | 加载/切换曲目时，媒体会话发布的 `MediaItem` 必须与当前 `AudioEntry` 一致：id、标题、作者、专辑、有效时长及可选本地封面 URI 均不得使用上一首残留值 | Service / 纯 Dart projection | ✅ | `test/features/resonance/application/media_session_bridge_test.dart` | 内存 `AudioEntry`；不需要真实媒体文件 |
| `resonance.media-session.playback-state.publishes-controls-and-progress` | 播放器的 loading/buffering/ready/completed、播放布尔值、当前位置、缓冲位置和速度必须转换为预期媒体会话状态；控制项固定为上一首、播放/暂停、下一首，紧凑通知索引保持 `[0, 1, 2]` | Service / 纯 Dart projection | ✅ | 同上 | 内存播放事件序列 |
| `resonance.media-session.command.play-pause.routes-to-player-state` | 系统 `play`、`pause` 指令必须通过会话门控路由到已注册的业务播放/暂停回调；无活跃会话、会话已终止或过期回调不得恢复播放 | Service / 纯 Dart command router | ✅ | 同上；`test/features/resonance/application/player_session_lease_test.dart` | 无 |
| `resonance.media-session.command.skip.routes-to-playlist` | 系统上一首/下一首指令必须分别路由到已注册的 `previous`/`next` 业务回调；无活跃会话时不得分发指令 | Service / 纯 Dart command router | ✅ | `test/features/resonance/application/media_session_bridge_test.dart` | 无 |
| `resonance.media-session.command.seek.routes-to-player` | 系统 seek 指令必须传递原始 `Duration` 给已注册播放器回调；会话不可用时不得发生 seek | Service / 纯 Dart command router | ✅ | 同上 | 内存时长 |
| `resonance.media-session.transition.keeps-session-alive-between-tracks` | 自动切歌的短暂间隙必须临时发布 `loading + playing`，防止会话被提前清空；新曲目加载完成或失败后必须结束保活并发布真实状态 | Service / 纯 Dart projection | ✅ | 同上 | 内存播放状态序列 |
| `resonance.media-session.session-termination.revokes-late-commands` | 会话终止后，播放、暂停、切歌和 seek 的迟到系统命令均不得到达业务回调或恢复旧曲目 | Service / 纯 Dart command router | ✅ | 同上；`test/features/resonance/application/player_session_lease_test.dart` | 无 |
| `resonance.media-session.android-notification-and-coloros-surface` | Android 前台媒体服务、系统下拉栏/锁屏卡片、封面/按钮展示、耳机媒体键、切 Unity 后后台存活及 ColorOS 通知/省电策略下的行为 | Android instrumentation / Patrol 辅助 + 人工真机回归 | ⏸️ | 不纳入普通 `flutter test` | Android/ColorOS 真机、真实可播放音频、已授予通知权限 |
| `resonance.media-session.notification-permission.checks-disabled-state` | 播放开始前正确识别应用级通知、Android 13+ `POST_NOTIFICATIONS` 以及 `com.omao.audio` 通知频道状态；通知已开启、应用通知关闭、权限拒绝、频道关闭分别得到正确结果 | Android native / MethodChannel + 真机回归 | ⬜ | `test/features/resonance/application/notification_permission_bridge_test.dart`；Android instrumentation | Android 13+ 与 Vivo 真机；可切换应用通知和通知频道 |
| `resonance.media-session.notification-permission.prompts-with-overlay-style` | 通知状态不可用时，首次播放触发与控制器悬浮窗权限弹窗同款的引导弹窗；标题、说明、“去系统设置”和“暂不开启”按钮及无障碍语义正确 | Widget / Provider | ⬜ | `test/features/resonance/presentation/android_notification_permission_sheet_test.dart` | Provider override；模拟通知权限关闭 |
| `resonance.media-session.notification-permission.opens-app-settings` | 点击“去系统设置”关闭引导弹窗，并通过 Android 原生桥接跳转当前 OMAO 的通知设置页；不误跳转悬浮窗或应用详情页 | Android instrumentation / MethodChannel + 人工真机回归 | ⬜ | `test/features/resonance/application/notification_permission_bridge_test.dart`；Android instrumentation | Vivo/Android 真机；系统设置可用 |
| `resonance.media-session.notification-permission.dismiss-keeps-playback` | 通知权限关闭时点击“暂不开启”仍继续当前播放；MediaSession active、播放状态、媒体元数据、系统媒体控制和 Android 原生媒体通道均不因弹窗结果改变 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 内存播放事件；真实可播放音频；通知权限关闭 |
| `resonance.media-session.notification-permission.prompts-once-per-session` | 同一 `PlayerStateNotifier` 生命周期内，只要通知权限提示弹出过，后续播放/暂停/系统播放命令不得重复弹出；临时防重复变量不承担跨重启持久化 | Provider / Widget | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart` | 模拟多次播放命令；通知权限关闭 |
| `resonance.media-session.notification-permission.suppression.survives-app-restart` | 用户选择“不再提醒”后，在账号、App 版本和通知权限均未变化的情况下重启 App；重新开始播放时不得再次弹出通知权限提示，且后台播放和媒体控制正常 | Storage / Provider + 真机回归 | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart`；真机回归 | SharedPreferences 持久数据；新 Storage 实例模拟重启 |
| `resonance.media-session.notification-permission.checks-on-every-playback` | 每次开始播放都重新检查通知权限；临时防重复变量只能抑制弹窗，不能跳过“权限已开启时清除持久抑制记录”的检查 | Provider / Service | ✅ | `test/features/resonance/application/player_notification_permission_test.dart` | MethodChannel fake；多次播放；通知状态为已开启 |
| `resonance.media-session.notification-permission.suppression.scopes-account` | 账号 A 选择“不再提醒”后，账号 B 在相同版本、相同通知权限状态下仍正常显示权限提示；切回账号 A 才使用 A 的抑制状态 | Storage | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart` | SharedPreferences fake；账号 A/B；版本固定 |
| `resonance.media-session.notification-permission.suppression.expires-on-version-change` | 账号 A 在旧版本选择“不再提醒”后，App 版本或 build number 变化时，旧抑制记录不得继续生效；新版本重新显示权限提示 | Storage / Service | ✅ | `test/features/resonance/application/notification_permission_prompt_storage_test.dart` | SharedPreferences fake；可注入旧/新版本 |
| `resonance.media-session.notification-permission.suppression.clears-when-enabled` | 账号 A 选择“不再提醒”后，只要任意一次权限检查发现通知已开启，就清除抑制记录；随后再次关闭通知权限，下次播放必须重新弹窗 | Storage / Provider | ✅ | `test/features/resonance/application/player_notification_permission_test.dart`；`notification_permission_prompt_storage_test.dart` | MethodChannel fake；SharedPreferences fake；开启状态 |
| `resonance.media-session.notification-permission.checkbox.persists-only-explicit-choice` | 首次引导默认未勾选；用户勾选“不再提醒”并点击任一关闭弹窗操作后返回显式选择结果；持久化写入由 Storage 测试覆盖 | Widget / Storage | 🟡 | `test/features/resonance/presentation/android_notification_permission_sheet_test.dart`；`notification_permission_prompt_storage_test.dart` | Widget tester；SharedPreferences fake |
| `resonance.media-session.notification-permission.return-confirmation.republishes-notification` | 用户从系统设置返回后显示“确认通知权限”；点击“已打开通知权限”且权限确实开启时清除抑制记录，并强制重发当前播放状态，使通知栏/系统播放组件立即挂载 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 正在播放的真实音频；权限关闭→开启；Vivo/Android 真机 |
| `resonance.media-session.notification-permission.suppression.never-blocks-playback` | 选择“不再提醒”、关闭弹窗或未授予通知权限时，后台音频、MediaSession、锁屏控制、系统媒体命令和 Android 原生媒体通道均保持可用 | Provider / Service + Android 真机回归 | ⬜ | `test/features/resonance/application/player_notification_permission_test.dart`；真机回归 | 内存播放事件；真实可播放音频；通知权限关闭 |

<br>
<br>

## 三、基础组件测试

### 3.1 基础导入测试

ZIP 的预览、选择、解压和密码流程均适合在普通 Service / Widget 测试中覆盖：测试运行时用 `ZipEncoder` 生成最小 ZIP（加密包也在运行时生成），不依赖下载或保存二进制 fixture。只有验证第三方工具生成的 ZIP 兼容性时，才使用外部真实 fixture；ZIP 与普通文件的自动匹配等价性仍登记在 6.4。

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 | 所需数据 |
|---|---|---|---|---|---|
| `resonance.import.preview-classifies-files` | 临时 fixture 文件被正确识别为音频、字幕、封面、台本、信号或不支持文件；关联资源匹配到同名音频 | Service + 临时文件 | ✅ | `test/features/resonance/application/import_service_test.dart` | 无 |
| `resonance.import.preview-rejects-mixed-directory` | 常规文件导入拒绝来自多个真实目录的混合选择，避免资源关联歧义 | Service + 临时文件 | ✅ | 同上 | 无 |
| `resonance.import.resource-storage.isolated-by-entry-and-type` | 手动导入与首次导入匹配资源均按条目 ID 与资源类型隔离存放；同名源文件不共享或覆盖物理路径 | Unit + 临时文件 | ✅ | `test/features/resonance/application/resource_import_file_storage_test.dart` | 无 |
| `resonance.import.preview-selection.toggle` | 预览中单项选择/取消只影响可选项，不改变资源关联和不可选项状态 | Provider | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.preview-selection.select-all` | 全选只选中支持导入的文件，不选中不可导入文件 | Provider | ✅ | 同上 | 无 |
| `resonance.import.preview-selection.invert` | 反选行为正确，且不可选项状态保持不变 | Provider | ✅ | 同上 | 无 |
| `resonance.import.zip.preview-lists-and-classifies-entries` | 读取 ZIP 中央目录后列出非隐藏文件，并按正式导入规则识别媒体、字幕、封面、台本和不支持文件；预览阶段不得解压条目 | Service + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_preview_test.dart` | 无 |
| `resonance.import.zip.preview-selection.toggle` | ZIP 预览中选择/取消一个可选条目只改变该条目的选中状态；不支持条目不可选，资源与媒体的自动关联保持不变 | Provider + 动态 ZIP 预览 | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.zip.preview-selection.select-all-and-invert` | ZIP 预览的全选和反选只作用于可导入条目，并保留不支持条目与自动匹配关系 | Provider + 动态 ZIP 预览 | ✅ | 同上 | 无 |
| `resonance.import.zip.extracts-selected-media-and-matched-resources` | 确认导入 ZIP 后，仅解压并导入用户选中的媒体，以及与该媒体自动匹配的字幕、封面和台本；未选媒体及其资源不得出现在解压临时目录、imports 或数据库 | Service 集成 + 内存 Drift + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.zip.cleans-temporary-extraction` | ZIP 导入成功、失败或取消后清理 `omao_zip_` 解压目录；保留用户 imports 中已成功持久化的文件 | Service 集成 + 临时目录 + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.zip.password-entry-and-submit` | 用户开启 ZIP 密码开关后显示密码输入框；选择 ZIP 时将 trim 后的密码传给导入 Provider，关闭开关则传 `null` | Widget + fake ImportNotifier | ✅ | `test/features/resonance/presentation/import_source_view_test.dart` | 无 |
| `resonance.import.zip.encryption.detects-password-requirement` | 仅扫描加密 ZIP 的中央目录即可建立预览并标记“需要密码”；预览阶段不创建 imports 或解压目录 | Service + 动态加密 ZIP | ✅ | `test/features/resonance/application/import_zip_password_test.dart` | 无 |
| `resonance.import.zip.encryption.preview-does-not-verify-password` | 加密 ZIP 的预览只负责识别加密和展示条目；密码正确性保留至后续导入阶段验证 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-precheck.accepts-and-rejects-aes` | AES ZIP 使用轻量密码预检时，错误密码被拒绝、正确密码被接受；不解压条目正文 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-precheck.leaves-extraction-artifacts-untouched` | 轻量密码预检前后不得创建 `omao_zip_*` 解压目录或 imports 文件；确保预检不进入正式解压路径 | Service + 动态加密 ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-aes.imports-with-correct-password` | AES ZIP 使用正确密码时完成分块解密、认证和正式导入；导入结果指向持久化媒体文件 | Service 集成 + 动态 AES ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-aes.streams-large-entry-without-artifacts` | 2 MiB 不可压缩 AES 条目完成分块解密、认证和导入后，持久化文件内容必须完全一致，解压目录不得遗留 `.compressed` 中间文件 | Service 集成 + 动态 AES ZIP | ✅ | 同上 | 无 |
| `resonance.import.zip.password-zipcrypto.imports-with-correct-password` | 运行时由 Info-ZIP 生成的传统 ZipCrypto ZIP 使用正确密码后完成分块解密与导入 | Service 集成 + 动态 ZipCrypto ZIP | ✅ | 同上 | 测试主机需提供 `zip` 命令 |
| `resonance.import.zip.password-precheck.provider-updates-state` | 输入密码后 Provider 先进入 `unchecked`；调用真实轻量预检器后，错误密码写回 `rejected`、正确密码写回 `accepted` | Provider + 动态加密 ZIP | ✅ | `test/features/resonance/application/import_progress_test.dart` | 无 |
| `resonance.import.zip.password-cancel-keeps-preview-usable-for-retry` | 密码 ZIP 开始导入后取消，必须保留当前预览依赖的源 ZIP；再次点击开始导入会重新完成轻量预检并成功导入，不得卡在 `checking` | Provider 集成 + 动态 ZIP + 内存 Drift | ✅ | 同上 | 无 |
| `resonance.import.zip.preview.password-required-guides-entry` | 加密 ZIP 预览明确提示密码、提供受保护输入框；不显示独立“验证密码”按钮，输入密码后可直接点击开始导入 | Widget + fake ImportState | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.zip.preview.password-error-guides-reentry` | 预检拒绝后在密码框下方显示红色“密码错误，请重新输入”；开始导入仍可再次触发预检，不要求额外验证步骤 | Widget + fake ImportState | ✅ | 同上 | 无 |
| `resonance.import.preview.extraction-progress-is-visibly-moving` | ZIP 解压等无确定百分比阶段显示“正在解压”与循环移动条；移动色块在时间推进后必须改变位置，不能呈现静态进度 | Widget | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.preview.item-progress-remains-visibly-moving` | 导入计数到达 `12/12` 时仍显示循环移动条和“正在导入 12/12”；不得显示静止的确定性百分比条，避免用户将最后一项处理或后续整理误解为卡死 | Widget + ImportState | ✅ | 同上 | 无 |
| `resonance.import.preview.shows-and-invokes-cancel` | 导入中显示“取消导入”按钮，点击后调用取消回调 | Widget + fake callback | ✅ | `test/features/resonance/presentation/import_preview_view_test.dart` | 无 |
| `resonance.import.cancellation.stops-before-zip-extraction` | 取消令牌在 ZIP 解压开始前中止导入，抛出取消异常且不创建新的 `omao_zip_*` 或 imports 产物 | Service 集成 + 动态 ZIP | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.cancellation.stops-active-zip-worker-and-cleans-artifacts` | ZIP worker 已创建后取消，必须终止任务、删除新建的 `omao_zip_*` 目录及部分输出，且不得返回导入结果 | Service 集成 + worker 启动钩子 | ✅ | `test/features/resonance/application/import_zip_integration_test.dart` | 无 |
| `resonance.import.cancellation.cleans-media-created-before-duration-resolves` | 媒体已复制、正等待时长解析时取消；当前异步调用返回后必须删除本轮 imports 媒体并抛出取消异常 | Service 集成 + 可控 duration Future | ✅ | 同上 | 无 |
| `resonance.import.cancellation.rolls-back-persistence` | 数据库条目插入后取消，必须删除已插入条目、`entries/<id>/` 资源目录和本轮媒体文件，并回到预览状态 | Provider 集成 + 内存 Drift + 可取消 Repository | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancel-confirmation.actions` | 取消弹窗左侧“取消导入”才返回取消确认；右侧深色“继续导入”及系统返回均不得停止任务 | Dialog Widget | ✅ | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.cancellation.cleans-cover-staging` | 封面候选暂存目录已创建后取消，`omao_cover_staging_*` 必须删除，且不得进入封面匹配页 | Provider 集成 + 封面暂存钩子 | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancellation.is-idempotent` | 用户连续两次确认取消时，只执行一次清理，最终回到预览状态且不残留媒体或数据库条目 | Provider/Service 集成 | ✅ | 同上 | 无 |
| `resonance.import.cancellation.dispose-stops-active-import` | 导入页退出、Provider 销毁时，必须取消活动令牌和 ZIP worker；待异步任务结束后不得残留 `omao_zip_*`、imports 文件或数据库条目 | Provider 生命周期 + Service 集成 + 动态 ZIP | 🟡 | `test/features/resonance/application/import_progress_test.dart` 或新增生命周期测试文件 | 无 |
| `resonance.import.cancellation.rolls-back-resources-and-multiple-entries` | 多条媒体及封面、字幕、信号、台本的持久化过程中取消；此前已完成和正在处理的条目、关联表、`entries/<id>/` 资源目录与本轮媒体均必须全部回滚 | Provider 集成 + 内存 Drift + 临时文件 | 🟡 | `test/features/resonance/application/import_persistence_test.dart` | 无 |
| `resonance.import.cancel-confirmation.drives-import-state` | 导入中点击“取消导入”后，左侧确认按钮使真实 Provider 进入 `cancelling` 并最终回到预览；右侧“继续导入”和系统返回保持导入不变 | Screen Widget + Provider + 可控慢导入 | 🟡 | `test/features/resonance/presentation/import_screen_test.dart` | 无 |
| `resonance.import.cancellation.video-cleans-after-native-extraction-returns` | 原生视频提取进行中取消时不要求立即中断；待 bridge 返回后必须停止后续处理、清除提取音频及持久化数据，并回到预览 | Service/Provider 集成 + 可控 `MediaExtractionBridge` | 🟡 | `test/features/resonance/application/import_service_test.dart` 或新增集成测试文件 | 无 |
| `resonance.import.cancellation.zipcrypto-cleans-compressed-artifacts` | 加密 ZipCrypto 条目解压期间取消后，`omao_zip_*` 目录及其中短暂生成的 `.compressed` 中间文件必须全部删除 | Service 集成 + 动态 ZipCrypto ZIP | 🟡 | `test/features/resonance/application/import_zip_integration_test.dart` | 测试主机需提供 `zip` 命令 |
| `resonance.import.cancellation.worker-completion-race-is-terminal` | ZIP worker 正常结束与取消竞争时，只能收敛到一次稳定终态：成功则产物完整，取消则产物全清；不得卡在 `cancelling`、重复回滚或遗留临时目录 | Service/Provider 集成 + 可控 worker 时序 | 🟡 | `test/features/resonance/application/import_zip_integration_test.dart` 或新增 worker 测试文件 | 无 |
| `resonance.import.preview.hides-footer-while-keyboard-is-open` | ZIP 密码输入唤起键盘后，由页面外层传入键盘状态；预览页必须收起底部按钮和次要说明，避免 `RenderFlex` 底部溢出 | Widget + 受限高度 | ✅ | 同上 | 无 |
| `resonance.import.zip.external-archive-compatibility` | 验证第三方工具生成的 ZIP（例如 ZipCrypto/AES、中文文件名、常见压缩方法）可被预览和解压；这是 ZIP 格式兼容性，不覆盖日常选择或密码 UI 流程 | Service + 真实 ZIP fixture | ⏸️ | `test/real_fixtures/resonance/import_zip_compatibility_real_fixture_test.dart` | 外部工具生成、带格式说明和 SHA 的 ZIP fixture |
| `resonance.import.real-fixture.audio-persists-private-copy` | 真实 profile/cache 的音频复制进测试私有 imports 后，副本 SHA 与缓存一致、路径不同，并且入库条目指向该私有副本 | Service 集成 + 真实 fixture + SQLite | ✅ | `test/real_fixtures/resonance/resonance_playback_real_fixture_test.dart` | `resonancePlayback` 已校验音频 fixture |
| `resonance.import.real-fixture.cache-remains-immutable` | 真实 fixture 缓存文件保持原样；导入副本必须位于测试私有 imports，且不位于缓存目录 | Service 集成 + 真实 fixture + SQLite | ✅ | 同上 | `resonancePlayback` 已校验音频 fixture |
| `resonance.import.real-fixture.subtitle-parses-declared-cues` | 真实 LRC 导入后建立字幕数据库关联，解析出 profile 声明的文本；若声明 cues，逐条校验毫秒时间点和文本 | Service 集成 + 真实 fixture + SQLite | ✅ | 同上 | `resonancePlayback` 已校验音频 + LRC fixture |
| `resonance.import.confirm-persists-entry` | 确认导入后音频条目正确写入数据库 | Service + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-persists-resources` | 确认导入后字幕、封面、台本路径分别写入正确数据库字段和关联表 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-skips-unselected-resources` | 取消选择资源后，不写入对应字幕、封面或台本关联 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm-persists-failures` | 部分媒体导入失败时，成功项保存，失败项不产生残留记录 | Service + 内存 Drift | ✅ | 同上 | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm.files-persists-resources` | 普通文件导入确认后，音频/视频及其字幕、封面、台本均正确写入数据库和文件存储 | Service 集成 + 内存 Drift | ✅ | `test/features/resonance/application/import_persistence_test.dart` | 动态测试文件 + 可注入媒体探测 |
| `resonance.import.confirm.zip-persists-resources` | ZIP 导入确认后，音频/视频及其字幕、封面、台本均正确解压、写入数据库和文件存储 | Service 集成 + 动态 ZIP + 内存 Drift | ✅ | 同上 | 测试时生成 ZIP；可注入媒体探测 |
| `resonance.import.format.case-insensitive` | 大小写扩展名均能正确识别，如 `.MP3`、`.SRT`、`.JPG` | Service | ✅ | `test/features/resonance/application/import_format_test.dart` | 无 |
| `resonance.import.format.supported-matrix` | 音频、视频、字幕、封面、台本的全部支持扩展名均能正确分类 | Service | ✅ | 同上 | 无 |
| `resonance.import.format.unsupported-rejected` | 不支持扩展名和无扩展名文件被正确标记或拒绝 | Service | ✅ | 同上 | 无 |
| `resonance.import.media-content-extension-mismatch` | 扩展名虽支持但文件内容明显不是媒体时，导入被拒绝 | Service | ✅ | `test/features/resonance/application/media_format_validation_test.dart` | 无 |


<br>
<br>


### 6.2 其他基础测试

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `resonance.audio.create-persists` | 新增音声后标题、路径、时长、创建时间等元数据可完整读回 | Repository + 内存 Drift | ✅ | `test/features/resonance/data/resonance_repository_test.dart` |
| `resonance.audio.delete-cleans-collections` | 删除音声后其与所有合集的关联同时清除，其他音声不受影响 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.create-persists` | 新建合集后标题和关联音声 id 可读回，列表顺序稳定 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.delete-cleans-links` | 删除合集只删除合集及交叉关联，不误删音声实体 | Repository + 内存 Drift | ✅ | 同上 |
| `resonance.collection.sort-orders-items` | 改变排序方式后音声/合集返回预期顺序，排序条件不退化为插入顺序 | Provider/Repository | ✅ | `test/features/resonance/application/sort_test.dart` |
| `resonance.playlist.update-keeps-order` | 播放列表增删和重排后内存顺序与当前项一致；播放列表不承担持久化职责 | PlaylistService | ✅ | `test/features/resonance/application/playlist_test.dart` |
| `resonance.subtitle.translation-toggles-state` | 字幕翻译/跟随开关改变 Provider 状态，并对相关 UI 显示生效 | Provider/Widget | ✅ | `test/features/resonance/presentation/subtitle_view_test.dart` |
| `resonance.signal.sync-writes-payload` | 音频进度、信号文件和三路强度通过产品化 Device 共鸣输出端口换算为预期帧：ONE 收双通道，MIO 仅收吮吸/震动通道。 | Service + Device output port + fake BLE | ✅ | `test/features/resonance/application/signal_sync_service_test.dart` |
| `resonance.signal.pause-with-output-lease-writes-idle-and-resumes` | 共鸣音频暂停时，服务经 Device 输出端口请求双零空闲帧；恢复播放后仍可沿当前 Device 授予的输出资格继续按时间线发送非零信号。 | Service + Device output port + fake BLE | ✅ | 同上 |
| `resonance.signal.paused-start-keeps-output-idle-until-resume` | 同步已暂停时即使强度为非零、异步时间线加载随后完成，也只能经 Device 输出端口维持双零空闲帧；仅在音频恢复播放后才允许沿当前输出资格发送时间线信号。 | Service + Device output port + fake BLE | ✅ | 同上 |
| `resonance.signal.paused-entry.preloads-timeline-and-stays-idle` | 暂停但仍有当前音频条目时进入同步共鸣，Provider 必须预加载并缓存该条目的时间线，同时保持同步服务未激活；恢复后的输出时序由上一用例覆盖。 | Provider + fake repository/player state + temporary signal file + SessionLifecycle | ✅ | `test/features/resonance/application/signal_sync_service_test.dart` |
| `resonance.signal.session-termination-invalidates-pending-timeline-load` | 信号时间线文件正在异步加载时账号 session 失效，迟到加载不得提交时间线或启动同步。 | Provider + deferred repository + SessionLifecycle | ✅ | `test/features/resonance/application/signal_sync_service_test.dart` |
| `resonance.signal.output-intent-cancellation-invalidates-pending-timeline-load` | 正在播放且时间线文件仍在加载时，用户将同步强度清零而取消输出意图；迟到加载不得恢复时间线或 tick。 | Provider + deferred repository + player state | ✅ | 同上 |
| `resonance.signal.mode-exit-invalidates-pending-timeline-load` | 正在加载时间线时退出同步模式；迟到加载不得恢复时间线或 tick。 | Provider + deferred repository + player state | ✅ | 同上 |
| `resonance.signal.dispose-invalidates-pending-timeline-load` | Provider 销毁后，仍在途的时间线加载不得写入已销毁的服务或恢复同步。 | Provider + deferred repository + player state | ✅ | 同上 |
| `resonance.signal-analysis.generates-persists-and-starts-for-active-session` | 活跃 session 下缺少信号文件时，Resonance 必须调用分析服务、持久化生成路径、恢复 idle 分析状态并启动时间线同步。 | Provider + 内存 Drift + file fake + SessionLifecycle | ✅ | 同上 |
| `resonance.signal-output.avoids-ble-dependencies` | 共鸣同步服务及其 Provider 不得直接导入 BLE registry、manager、arbitrator、lease 或 BLE 信号类型；所有输出必须经过 Device 共鸣输出端口。 | 静态依赖契约 | ✅ | `test/features/resonance/application/resonance_signal_output_dependency_test.dart` |
| `resonance.signal-output.router-target-comes-from-grant` | 共鸣输出 router 只消费当前 grant 的 output，不能回读当前设备选择或 Device 内部控制状态。 | 静态依赖契约 | 无 | ✅ | `test/features/resonance/application/resonance_signal_output_dependency_test.dart` |
| `resonance.signal-output.router-does-not-expose-authorization-state` | router 不得暴露 grant 查询或授权状态监听；UI 授权事实只能来自 Resonance 来源状态与 Device exact-state。 | 静态依赖契约 | 无 | ✅ | 同上 |
| `resonance.source-state.hides-device-arbitration-facts` | Resonance 面向业务/UI 的来源状态只能公开本来源的授权结果；不得泄露 Device control state、active owner/grant 或内部请求代次。 | 静态投影契约 | 无 | ✅ | 同上 |
| `resonance.output-coordinator.output-request.cancelled-on-mode-exit-before-grant` | 同步共鸣退出时，协调器必须取消尚未获批的申请；不得留下 route、释放不存在的 grant 或在迟到结果后恢复输出。 | Provider/Service + 可控 request fake | 无 | ✅ | `test/features/resonance/application/resonance_output_coordinator_test.dart` |
| `resonance.control-mode.selects-synchronous` | 同步共鸣由 Resonance 全局模式状态表达，不得依赖某台选中设备的 output owner；进入同步模式时同步输出生命周期为 active。 | ProviderContainer | ✅ | `test/features/resonance/application/resonance_control_mode_test.dart` |
| `resonance.control-mode.selects-preset` | 使用预设由同一全局模式状态表达；切到 preset 不得将同步时间线视为 active。 | 同上 | ✅ | 同上 |
| `resonance.control-mode.controller-preset-takeover` | 同步共鸣期间 Controller 出现非零预设强度时，必须退出同步并切到 preset 模式。 | 同上 | ✅ | 同上 |
| `resonance.control-mode.reentry-reconciles-controller-preset` | 从 Controller 返回 Resonance 时，如 Controller 已有非零预设强度，必须立即呈现 preset 模式，不能恢复为伪同步。 | 同上 | ✅ | 同上 |
| `resonance.control-mode.entry-projects-controller-preset` | 首次进入 Resonance 时，如 Controller 已有非零预设强度，必须直接展示 preset 控制，不能停留在未选择控制模式。 | 同上 | ✅ | 同上 |
| `resonance.player.controls.exposes-synchronous-and-preset-modes` | 已连接设备的播放器展开控制面板后，必须保持 v19 的“同步共鸣”“使用预设”两个模式入口。 | Widget + Provider override | ✅ | `test/features/resonance/presentation/player_bottom_device_panel_mode_test.dart` |
| `resonance.player.controls.selects-synchronous-mode` | 用户选择同步共鸣后，面板必须进入全局同步模式并展示已连接电机的强度控制。 | 同上 | ✅ | 同上 |
| `resonance.player.preset.opens-strength-controls-before-picker` | 点击“使用预设”先进入保留 v19 强度开关的预设一级面板；不得直接打开波形选择。 | 同上 | ✅ | 同上 |
| `resonance.player.preset.clears-synchronous-strengths` | 从同步共鸣切到使用预设时，必须清空三路同步强度，后续重新打开同步共鸣不得恢复旧强度。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-mode.clears-controller-preset-strengths` | 选择同步共鸣时，必须清空 Controller 持有的 ONE 摇摆/震动及 MIO 吮吸预设强度，避免预设输出继续生效。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-mode.waits-for-controller-handoff` | Controller 预设授权的安全停止与释放未完成时，不得进入同步共鸣并申请 Resonance 授权。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-mode.waits-for-output-target-readiness` | Controller 交接完成后，只要任一 ready 输出目标仍处于 `outputStopping`，面板必须显示切换中、保持 preset 模式，并在目标恢复可用后才进入同步共鸣。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-mode.readiness-timeout-stays-preset` | 输出目标在交接等待期内未恢复可用时，面板必须保持 preset 模式并提示用户稍后重试，不得进入半成功的同步共鸣。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-strength-requires-output-grant` | 同步共鸣的单个产品尚未获得 Resonance 输出授权（包括目标不可用）时，其强度控件必须禁用，且不得修改本地同步强度。 | 同上 | ✅ | 同上 |
| `resonance.player.synchronous-strength-enables-only-after-source-grant` | 页面只消费来源投影的已授权产品集合；该产品未获 grant 时强度控件禁用，来源投影到获批后才可启用，不得由本地强度或 router 缓存放行。 | Widget + source-state provider override | ✅ | 同上 |
| `resonance.player.preset.picks-one-motor-independently` | 从一级面板切换 ONE-摇摆预设时，只展示该电机候选项；确认后必须写入同一份 ONE Controller 摇摆选中状态，不得改变 ONE-震动。 | 同上 | ✅ | 同上 |
| `resonance.player.preset.picks-one-vibration-independently` | 从一级面板切换 ONE-震动预设时，只展示该电机候选项；确认后必须写入同一份 ONE Controller 震动选中状态。 | 同上 | ✅ | 同上 |
| `resonance.player.preset.picks-mio-motor-independently` | 从一级面板切换 MIO-吮吸预设时，只展示 MIO 候选项；确认后必须写入同一份 MIO Controller 选中状态，不得改变 ONE。 | 同上 | ✅ | 同上 |
| `resonance.player.ready-runtime.opens-control-without-device-id` | 常规播放器入口不携带 `deviceId` 时，只要 runtime 中存在 ready 输出设备，底部入口必须显示打开控制，不能退回连接设备。 | Widget + fake runtime catalog | ✅ | `test/features/resonance/presentation/player_surface_sync_test.dart` |
| `resonance.runtime-projection.groups-all-ready-runtimes-by-stable-product-order` | Resonance 必须只按 ready runtime 投影产品，并保留同一产品的全部 runtime；产品与电机展示顺序不得由连接顺序决定。 | ProviderContainer + fake runtime catalog | ✅ | `test/features/resonance/application/resonance_motor_providers_test.dart` |
| `resonance.active-motors.maps-one-only-runtime-to-one-motors` | 仅 ONE runtime ready 时，控制投影只显示 ONE-摇摆、ONE-震动。 | 同上 | ✅ | 同上 |
| `resonance.active-motors.maps-mio-only-runtime-to-mio-motor` | 仅 MIO runtime ready 时，控制投影只显示 MIO-吮吸。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.fans-out-to-ready-runtimes-with-product-specific-frames` | 同步输出必须为每个 ready runtime 获取 Resonance grant 并 fan-out；ONE 接收双通道，MIO 只接收吮吸/震动通道。 | Service + fake DeviceControlActions | ✅ | `test/features/resonance/application/resonance_output_coordinator_test.dart` |
| `resonance.output-coordinator.owns-a-fixed-device-owner` | 协调器上游只能表达“是否请求同步输出”，不能传入 owner；实际 Device 申请固定为 `resonance`，避免业务感知或影响仲裁来源。 | 静态依赖契约 | ✅ | `test/features/resonance/application/resonance_signal_output_dependency_test.dart` |
| `resonance.output-coordinator.releases-removed-runtime-without-disturbing-other-grants` | runtime 移除时只 idle/release 对应 grant，不得中断仍 ready 的其他设备。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.leaving-synchronous-mode-releases-all-runtimes` | 离开同步共鸣时，Resonance 必须释放自己的全部 runtime 授权；预设授权随后只由 Controller 申请。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.routes-product-frame-only-to-its-matching-runtime` | 定向产品帧只能到达匹配产品的 grant，不得向另一产品泄漏。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.off-mode-idles-and-releases-every-runtime` | 切到 off 时必须 idle 并释放全部已授予的产品 runtime。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.same-owner-new-grant-removes-old-route` | Device 对同一 exact target 签发另一份 `resonance` grant 时，协调器必须按 grant ID 撤掉旧 router route；不得因 owner 相同继续向旧 output 写帧。 | 同上 | ✅ | 同上 |
| `resonance.output-coordinator.output-state.grant-id-gates-product-ui` | 协调器必须以自身 grant 与 raw Device 状态核验后投影来源授权态；UI 只消费该来源状态，router 缓存或同 owner 的其他 grant 都不能使控件显示已开启。 | ProviderContainer + fake DeviceControlActions state stream | ✅ | 同上 |
| `resonance.output-coordinator.sync-state.projects-partial-grant-and-target-unavailable` | 同步共鸣对每个 exact target 独立投影来源状态：ONE 获批时 MIO target 不可用必须仍显示为 `unavailable`，从而支持 UI 同时呈现部分成功与部分失败。 | Service + fake DeviceControlActions | ✅ | 同上 |
| `resonance.output-coordinator.sync-state.projects-requesting-before-device-grants` | Device 仲裁尚未完成时，来源状态必须先为 `requesting`；获批后才转换为 `granted`，正强度意图不得提前当作实际输出。 | Service + controllable DeviceControlActions | ✅ | 同上 |
| `resonance.output-coordinator.syncs-shared-timeline-to-all-ready-products` | 已同时 ready 的 ONE/MIO 经真实协调器 grant 后，共享时间线必须产生各自产品帧。 | Service 集成 + fake DeviceControlActions | ✅ | 同上 |
| `resonance.output-coordinator.plays-independent-preset-frames-to-all-ready-products` | 已同时 ready 的 ONE/MIO 在预设模式下必须经各自产品输出独立发送预设帧。 | 同上 | ✅ | 同上 |
| `resonance.sync-intensity.keeps-three-motors-independent` | ONE-摇摆、ONE-震动、MIO-吮吸的同步强度必须互不覆盖。 | ProviderContainer | ✅ | `test/features/resonance/application/resonance_control_mode_test.dart` |
| `resonance.player.controls.shows-connected-product-motors` | ONE、MIO 都连接时，展开同步共鸣面板必须显示三个带产品前缀的电机控制。 | Widget + Provider override | ✅ | `test/features/resonance/presentation/player_bottom_device_panel_mode_test.dart` |
| `resonance.player.controls.shows-only-one-motors` | 仅 ONE 连接时，面板不得显示 MIO-吮吸控制。 | 同上 | ✅ | 同上 |
| `resonance.player.controls.shows-only-mio-motor` | 仅 MIO 连接时，面板不得显示 ONE 电机控制。 | 同上 | ✅ | 同上 |
| `resonance.player.controls.locks-while-story-controls-output` | 剧情控制输出时，面板必须显示锁定态，且不得展示共鸣/预设入口。 | 同上 | ✅ | 同上 |
| `resonance.output.paused-strength-keeps-grant-idle-until-playback-resumes` | 已有音频条目且处于暂停状态时，用户调高共鸣强度不得触发时间线加载后的非零输出；切回播放后才允许经当前 `resonance` grant 输出波形。 | Service + Device output fake | ✅ | `test/features/resonance/application/resonance_output_coordinator_test.dart` |
| `story.control.return.restores-controller-output` | Story 授权释放后，用户重新开启 Controller 预设时，当前 exact target 必须重新签发 `preset` grant 并写出非零帧，而不是仅更新 Flutter 状态或安全停止帧。 | Provider + Device manager + fake BLE transport | 🟡 | 待补充 |

真实音频播放、系统媒体控制、系统选择器、视频转码为 ⏸️。


<br>
<br>
