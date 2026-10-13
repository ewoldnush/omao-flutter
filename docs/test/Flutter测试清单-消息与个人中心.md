# Flutter测试清单-消息与个人中心

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、产品逻辑测试

### 2.1 个人中心

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `profile.account-security.renders-basic-account-entries` | 账号与安全页展示已脱敏手机号、修改密码、退出登录、注销账号入口，且不展示原始手机号 | Widget | ✅ | `test/features/profile/presentation/account_basic_navigation_test.dart` |
| `profile.account-security.routes-to-password-and-deactivate-entries` | 修改密码和注销账号入口进入正确路由，返回后仍回到账号与安全页 | Widget + Router | ✅ | 同上 |
| `profile.root.routes-to-account-security` | 个人中心可进入账号与安全，返回后仍展示个人中心入口 | Widget + Router | ✅ | 同上 |
| `profile.edit.seeds-nickname-and-shows-avatar-entry` | 编辑资料页预填昵称并展示头像编辑入口 | Widget | ✅ | 同上 |
| `profile.dark-mode.switch-updates-semantic-state-and-persists` | 初始亮色语义状态正确；点击开关后切换为暗色、写入外观存储，并更新无障碍语义状态 | Widget + fake Storage | ✅ | `test/features/profile/presentation/profile_dark_mode_test.dart` |
| `rejects-an-empty-library` | 空媒体库导出时抛出错误 | Service + fake Repository/Platform | ✅ | `test/features/resonance/application/export_service_test.dart` |
| `stops-before-packing-when-cancelled-during-entry-collection` | 收集媒体期间取消导出，不生成 ZIP | Service + fake Repository/Platform | ✅ | 同上 |
| `packages-media-and-companion-files-with-sanitized-names` | 导出 ZIP 包含媒体、封面、字幕和台本，文件名安全且进度完整 | Service + fake Repository/Platform | ✅ | 同上 |
| `posts-voucher-code-and-optional-device-serial-number` | 激活请求携带兑换码和可选设备序列号 | Repository + fake API | ✅ | `test/features/permission/data/permission_repository_test.dart` |
| `omits-empty-device-serial-number` | 激活请求忽略空设备序列号 | Repository + fake API | ✅ | 同上 |
| `throws-server-message-when-redemption-is-rejected` | 激活被拒绝时抛出服务端错误消息 | Repository + fake API | ✅ | 同上 |
| `profile.device-activation.blank-code-disables-confirm-and-clear` | 空激活码时确认操作禁用 | Widget + fake Repository | ✅ | `test/features/profile/presentation/device_activation_dialog_test.dart` |
| `profile.device-activation.submits-a-trimmed-code-and-shows-success` | 输入激活码后 trim 提交，并展示成功结果 | Widget + fake Repository | ✅ | 同上 |
| `profile.device-activation.shows-failure-result-when-activation-fails` | 激活失败时展示失败结果 | Widget + fake Repository | ✅ | 同上 |
| `rejects-blank-feedback-without-request` | 空反馈不发起请求 | Repository + fake API | ✅ | `test/features/profile/data/profile_repository_test.dart` |
| `submits-trimmed-feedback-with-device-and-app-metadata` | 提交内容 trim，且请求包含设备与 App 元信息 | Repository + fake API | ✅ | 同上 |
| `uses-installed-version-and-recognizes-newer-semantic-version` | 检查更新请求携带当前版本和平台；识别更高的语义化版本 | Repository + fake API | ✅ | 同上 |
| `does-not-treat-an-older-or-equal-version-as-an-update` | 当前或更低版本不被识别为可更新版本 | Repository + fake API | ✅ | 同上 |
| `maps-a-non-success-response-to-server-failure` | 非成功响应映射为服务端检查更新失败 | Repository + fake API | ✅ | 同上 |
| `profile.feedback.blank-content-keeps-submit-disabled` | 反馈页空内容时提交操作保持不可用 | Widget | ✅ | `test/features/profile/presentation/feedback_screen_test.dart` |
| `profile.feedback.submits-trimmed-content-and-returns` | 反馈页提交 trim 后内容，成功后返回 | Widget + fake Repository | ✅ | 同上 |
| `profile.feedback.failure-restores-submit-action` | 反馈提交失败后显示提示并恢复提交操作 | Widget + fake Repository | ✅ | 同上 |
| `profile.legal.user-agreement.prefers-remote-content` | 用户协议优先展示远端非空内容 | Widget + Provider override | ✅ | `test/features/profile/presentation/profile_support_screens_test.dart` |
| `profile.legal.user-agreement.falls-back-on-blank` | 用户协议远端内容为空时回退本地文本 | Widget + Provider override | ✅ | 同上 |
| `profile.legal.privacy-policy.falls-back-on-error` | 隐私政策远端请求异常时回退本地文本 | Widget + Provider override | ✅ | 同上 |
| `profile.contact.small-viewport-does-not-overflow` | 小视口下联系方式页面可滚动且无布局溢出 | Widget | ✅ | 同上 |
| `profile.contact.fallback-renders-channels` | 联系方式远端配置异常时仍显示小红书、企业微信及内置二维码回退入口 | Widget | ✅ | 同上 |
| `profile.app-info.uses-remote-values` | App 信息页展示远端版权、ICP 和安装版本 | Widget + Provider override | ✅ | 同上 |
| `profile.app-info.falls-back-to-bundled-values` | App 信息远端值缺失时回退内置版权及备案号 | Widget + Provider override | ✅ | 同上 |
| `profile.app-update-dialog.shows-latest-version-and-changelog` | 更新确认框展示最新版本、变更说明和操作按钮 | Widget | ✅ | `test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.app-update-dialog.uses-default-message-without-changelog` | 更新确认框在无变更说明时展示默认文案 | Widget | ✅ | 同上 |



<br>

### 2.2 其他

| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `home.message-count.reflects-unread` | 首页未读角标与消息仓库的未读数量同步更新 | Provider/Widget | ✅ | `test/features/home/home_state_test.dart` |
| `home.menu.renders-two-top-level-entries` | 首页仅暴露“设备控制”和“体感探索”两个一级入口的稳定语义锚点；旧三入口文案不再出现 | Widget + Provider override | ✅ | `test/features/home/presentation/home_navigation_test.dart` |
| `home.controller.opens-controller` | 点击“设备控制”后进入控制器路由目标 | Widget + Router + Provider override | ✅ | 同上 |
| `home.exploration.opens-exploration` | 点击“体感探索”后进入体感探索二级页 | Widget + Router + Provider override | ✅ | 同上 |
| `exploration.menu.renders-two-child-entries` | 体感探索页展示“沉浸播放”和“联动音声功能演示”两个二级入口的稳定语义锚点 | Widget | ✅ | 同上 |
| `exploration.resonance.opens-resonance` | 点击“沉浸播放”后进入共鸣路由目标 | Widget + Router | ✅ | 同上 |
| `exploration.linked-audio-demo.opens-story` | 实名认证和设备历史均通过时，点击“联动音声功能演示”后进入剧情路由目标 | Widget + Router + fake Auth/Provider | ✅ | 同上 |
| `message.list.empty-renders-empty-state` | 消息为空时展示空态，非空时不误展示空态 | Widget | ✅ | `test/features/message/message_list_test.dart` |
| `message.mark-read.persists` | 单条消息标记已读后数据库记录和未读计数同步改变 | Repository + 内存 Drift | ✅ | `test/features/message/message_repository_test.dart` |
| `message.mark-all.clears-unread-count` | 全部已读后所有行状态更新且未读计数归零，消息不被删除 | Repository + 内存 Drift | ✅ | 同上 |
| `message.detail.internal-app-bar-keeps-background-fullscreen` | 消息详情背景从屏幕顶部铺满；页面内部 `OmaoAppBar` 位于正文上方，消息滚动区域紧贴其下方，不因重复 top padding 整体下移或溢出 | Widget | ✅ | `test/features/message/presentation/message_detail_screen_test.dart` |
| `message.detail.back-and-title-keep-semantics` | 消息详情页迁移内部顶部栏后仍暴露 `message.detail.title` 和默认返回语义，正文滚动区域仍暴露 `message.detail.scroll` | Widget/Semantics | ✅ | 同上 |
| `shared.top-banner-toast.replaces-active-banner` | 连续显示“旧提示”和“新提示”时，旧横幅立即消失，仅保留新横幅；随后消耗退场 timer，避免 widget 测试残留异步任务 | Widget | ✅ | `test/shared/widgets/top_banner_toast_test.dart` |
| `loads-light-for-missing-or-invalid-stored-value` | 外观存储缺失或无效值时读取亮色模式 | Storage | ✅ | `test/core/theme/appearance/app_appearance_test.dart` |
| `saves-and-loads-dark-mode` | 外观存储可写入并读回暗色模式 | Storage | ✅ | 同上 |
| `hydrates-the-stored-mode-after-first-frame` | Provider 在首帧后恢复已保存的外观模式 | Provider/Storage | ✅ | 同上 |
| `sets-and-persists-a-new-mode-only-on-change` | 修改外观模式后写入存储；重复设置同一模式不重复写入 | Provider/Storage | ✅ | 同上 |





