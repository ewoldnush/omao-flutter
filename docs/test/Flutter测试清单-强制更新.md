# Flutter测试清单-Resonance

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、产品逻辑测试

门禁解除条件：仅在以下任一情形成立时解除已持久化的强制更新门禁：

1. 当前安装版本达到或高于本地 `RequiredUpdateRecord.requiredVersion`。
2. 检查更新响应明确要求撤销：`revokeRequiredUpdate == true`，且 `revokedRequiredVersion` 与本地 `requiredVersion` 精确一致；同时本次响应不得仍为强更（`forceUpdate != true`），且本地版本不得低于本次 `minSupportedVersion`。

接口字段缺失或非法、撤销目标不匹配、普通 `forceUpdate=false`、网络失败/离线、下载或安装失败，均不得解除门禁。若同一响应同时携带撤销与新的强更策略，新的强更门禁优先保留。


### 2.1 强制登录和门禁


| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.network.app-metadata.adds-version-and-platform-to-every-request` | 经全局 Dio 发出的公开、认证和免认证请求均覆盖/携带 `X-App-Version`、`X-Platform`；调用方传入的伪造值不得覆盖安装包真实值 | Interceptor + fake HTTP | ✅ | `test/core/network/app_metadata_interceptor_test.dart` |
| `core.network.update-check.local-override-is-debug-only` | 本地检查更新 URL 仅在 Debug、显式启用开关和非空地址同时满足时生效；Profile/预发与 Release/生产即使传入完整本地参数也必须使用生产 `/app/check-update` 路径 | Endpoint policy / compile-time define | ✅ | `test/core/network/api_endpoints_test.dart` |
| `profile.update-check.maps-server-force-and-min-supported-version` | `hasUpdate`、严格布尔 `forceUpdate`、可选 `minSupportedVersion` 映射到 `AppVersion`；iOS `downloadUrl=null` 与 App Store URL 正常保留 | Repository + fake API | ✅ | `test/features/profile/data/profile_repository_test.dart` |
| `profile.update-check.invalid-force-value-is-not-forced` | `forceUpdate` 为字符串、数字、null 或缺失时不得触发强制状态；缺失 `hasUpdate` 时仅为兼容旧响应而回退到本地版本比较 | Repository + fake API | ✅ | 同上 |
| `profile.app-update-dialog.default-content-and-platform-action` | 普通更新弹窗在无 `changelog` 时展示稳定默认说明；Android 使用 APK 下载动作、iOS 使用外部 App Store 动作 | Widget + injected platform action | ✅ | `test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.required-update-record.roundtrips-app-scope` | 强制更新记录以应用级 SharedPreferences 保存和恢复；记录包含 required/latest version、下载地址、商店地址与更新说明，且不依赖登录用户 | Storage + mock SharedPreferences | ✅ | `test/features/profile/application/required_update_storage_test.dart` |
| `profile.required-update-record.malformed-does-not-unlock` | JSON 损坏、缺少 required/latest version、非法字段类型时安全忽略该损坏记录且不抛异常；不得将其解释为“已升级” | Storage + mock SharedPreferences | ✅ | `test/features/profile/application/required_update_storage_test.dart` |
| `profile.required-update.coordinator.activates-for-force-or-minimum-version` | `hasUpdate && forceUpdate` 或安装版本低于 `minSupportedVersion` 时写入记录并发布 `requiredUpdate`；可选更新不得写入 | Coordinator + fake Repository/Storage/PackageInfo | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.coordinator.cancelled-manual-check-still-locks` | 手动检查的 loading 被取消、自动检查页面 context 已卸载时，已返回的强制结果仍必须持久化并激活门禁 | Coordinator + fake Repository/Storage | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.restore-blocks-offline-old-version` | 冷启动读取记录后，本地版本低于 requiredVersion 即恢复门禁；该恢复流程不依赖网络请求 | Coordinator + mock SharedPreferences/PackageInfo | ✅ | `test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.required-update.restore-clears-after-target-version-installed` | 本地安装版本达到 requiredVersion 后删除持久化记录并不显示门禁；版本仍低于目标时不得清除 | Coordinator + mock SharedPreferences/PackageInfo | ✅ | 同上 |
| `profile.required-update.record-is-sticky-across-server-false` | 已持久化的强制策略不因后续 `forceUpdate=false` 或网络失败解除；仅安装到 requiredVersion 后可清除 | Coordinator + fake Repository/Storage | ✅ | 同上 |
| `profile.required-update.explicit-revoke-requires-version-match` | 仅当 `revokeRequiredUpdate=true`、`revokedRequiredVersion` 精确匹配本地 requiredVersion，且本次响应不再构成强更时解除门禁；普通 `forceUpdate=false`、缺失/非法撤销字段及目标不匹配均不得解锁。若响应仍 `forceUpdate=true` 或本地低于 `minSupportedVersion`，新/现行门禁必须优先保留 | Repository + Policy + Coordinator + fake Storage | ✅ | `test/features/profile/data/profile_repository_test.dart`；`test/features/profile/application/required_update_policy_test.dart`；`test/features/profile/application/app_update_coordinator_test.dart` |
| `profile.force-update-gate.blocks-system-back-and-taps` | 门禁不含“稍后再说”，系统返回和下层点击均不能关闭或触达业务页面 | Widget | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.uses-home-background-and-theme-colors` | 门禁使用主页背景图、半透明内容卡与应用主题色，避免强更状态退化为默认 Material 外观 | Widget | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.renders-version-changelog-and-platform-action` | 展示目标版本和可选更新说明；门禁将持久化记录中的版本、APK/App Store 链接交给更新启动器，启动器再按 Android/iOS 分发 | Widget + platform/download launcher fake | ✅ | `test/features/profile/presentation/force_update_gate_test.dart`；`test/features/profile/presentation/app_update_dialog_test.dart` |
| `profile.force-update-gate.shows-download-progress-and-disables-duplicate-start` | 下载状态流的中间进度、未知进度均有可访问文本；下载中禁用重复开始，门禁重建后展示最近下载状态 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.shows-installing-feedback` | 下载完成并拉起安装器期间展示“安装中”状态，不误显示为可重新下载或已完成 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.download-failure-retries` | 下载服务发布失败状态时显示稳定错误与“重试更新”；重试仅针对当前记录的 URL/版本 | Widget + fake download-state stream | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.install-permission-guides-settings` | Android 未授予未知来源安装权限时显示“前往设置”；从设置返回后可重新尝试安装，拒绝权限不解除门禁 | Widget + fake permission/downloader | ✅ | `test/features/profile/presentation/force_update_gate_test.dart` |
| `profile.force-update-gate.resume-after-installer-or-store` | Android 从安装器返回且未完成时下载服务转换为可重试状态；应用恢复时根部同时刷新强制策略。iOS App Store 的真实跳转/回调仍需真机验证 | Download service + App lifecycle + Widget | 🟡 | `test/features/profile/application/app_update_download_service_test.dart`；真机回归清单 |
| `profile.app-update-download.cache-reuses-only-matching-apk` | APK 缓存仅在 URL、版本、文件名匹配且未超过 7 天（含 TTL 临界值）时复用；过期或 manifest 不匹配时不得复用 | Download service + temporary filesystem | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |
| `profile.app-update-download.cache-cleanup-is-scoped-and-resilient` | 清理过期/已安装旧 APK 与损坏 manifest，但保留较新、无关和活动下载文件；单个文件删除失败及旧 support-directory 缓存均不影响其余清理 | Download service + temporary filesystem | ✅ | `test/features/profile/application/app_update_download_service_test.dart` |

说明：服务端最低版本错误码拦截（方案 B/C）尚未实施，不在本节标记为客户端已覆盖。真机验证另需覆盖 Android 未知来源安装权限、真实 APK 下载/安装器取消及 iOS App Store 跳转；这些不替代上述可重复运行的 Flutter 测试。





