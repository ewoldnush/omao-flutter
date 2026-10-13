# Flutter测试清单-公用组件

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>


## 二、测试清单

### 2.1 通用UI组件 OmaoAppBar

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `shared.app-bar.back-button.size-is-40` | 默认返回键实际渲染尺寸为 40×40px | Widget | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |
| `shared.app-bar.back-button.left-inset-is-20` | 默认返回键左侧边缘距离页面左侧为 20px，且普通页面不重复覆盖该定位 | Widget/Geometry | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |
| `shared.app-bar.preferred-size-includes-top-padding` | `toolbarHeight` 与 `topPadding` 合并后，组件 `preferredSize` 高度正确 | Widget | ✅ | 同上 |
| `shared.app-bar.renders-default-back-button-and-title` | 默认配置同时渲染标题和默认返回键语义 | Widget/Semantics | ✅ | 同上 |
| `shared.app-bar.can-hide-back-button` | `showBackButton: false` 时保留标题但不渲染返回键语义 | Widget | ✅ | 同上 |
| `shared.app-bar.prefers-custom-leading-and-title-widget` | 自定义 `leading` 和 `titleWidget` 可替换默认内容，且不重复生成默认返回键 | Widget | ✅ | 同上 |
| `shared.app-bar.primary-false.renders-internal-toolbar` | `primary: false` 放入页面 `Column` 时保留标题、返回键语义和 56px toolbar，不额外叠加系统状态栏 inset | Widget | ✅ | 同上 |
| `shared.app-bar.primary-true.keeps-scaffold-app-bar-contract` | 默认 `primary: true` 传给 `Scaffold.appBar` 时，返回键和标题正常渲染，并保留 `preferredSize` 与状态栏承载行为 | Widget | ✅ | 同上 |
| `shared.app-bar.back-style.white-resolves-white-asset` | `OmaoBackStyle.white` 使用白色返回键资源，`OmaoBackStyle.dark` 使用深色返回键资源 | Widget/Asset | ✅ | 同上 |
| `controller.screen.internal-app-bar-keeps-background-fullscreen` | 控制器主页的 toolbar 高度、返回键尺寸与左侧 inset、透明背景和 body 背景透出与迁移约定一致 | Widget/Geometry | ✅ | `test/features/controller/presentation/controller_screen_test.dart` |
| `controller.first-connection.internal-app-bar-keeps-content-below-toolbar` | 首次连接页的 toolbar 高度、返回键尺寸与左侧 inset、透明背景和白色返回键与迁移约定一致 | Widget/Geometry | ✅ | `test/features/controller/presentation/first_connection_screen_test.dart` |
| `resonance.player.top-title.preserves-toolbar-and-spacer` | 播放器 toolbar 高度、透明背景、左右对称限位组件和标题整体居中符合统一布局 | Widget/Geometry + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `resonance.player.top-title.marquee-keeps-metadata-visible` | 播放器歌曲名和艺术家过长时实际顶部标题均能滚动，且标题不覆盖左侧返回键或右侧对称限位区域 | Widget/Geometry + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `resonance.player.cover-title.displays-and-marquees` | 封面模式合集标题正常显示；标题过长时使用 `MarqueeText` 滚动 | Widget + fake player state | ✅ | `test/features/resonance/presentation/player_screen_test.dart` |
| `shared.app-bar.actions.render-by-state` | `OmaoAppBar.actions` 可按状态显示或隐藏右侧操作；消息列表无标题/无返回键但保留“全部已读”操作；共鸣和资源导入按页面状态显示或隐藏入口 | Widget | ✅ | `test/shared/widgets/omao_app_bar_test.dart`、`test/features/message/message_list_test.dart`、`test/features/resonance/presentation/import_entry_test.dart`、`test/features/resonance/presentation/import_screen_test.dart` |
| `message.list.app-bar.has-actions-without-title-or-back` | 消息列表使用无标题、无返回键的 `OmaoAppBar`，右侧“全部已读”操作可见并可触发 | Widget/Semantics | ✅ | `test/features/message/message_list_test.dart` |
| `shared.app-bar.back-button.preserves-action-and-semantics` | 默认 `OmaoBackButton` 保留点击返回逻辑、label 和 identifier；自定义 `onBack` 时只替换行为，不重复实现返回键外观 | Widget/Semantics | ✅ | `test/shared/widgets/omao_app_bar_test.dart` |

页面重复顶部栏配置属于静态代码审查项，不登记为自动化测试 ID；本次已核对统一页面没有活动的 `leadingWidth`、手写返回键尺寸或重复返回键左侧 padding。

### 2.2 通用任务进度弹窗

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `shared.task-progress-dialog.non-cancellable` | `canCancel: false` 时不显示取消按键 | Widget | ✅ | `test/shared/widgets/omao_task_progress_dialog_test.dart` |
| `shared.task-progress-dialog.cancellable` | 默认可取消模式保留取消入口并触发回调 | Widget | ✅ | 同上 |
| `shared.task-progress-dialog.blocks-system-back-when-requested` | `blockBackNavigation: true` 时，系统返回键不得关闭处理中弹窗；仅任务句柄可关闭它 | Widget | ✅ | 同上 |
