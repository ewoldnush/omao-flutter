# Flutter测试清单-Platform

## 一、测试规范

编写测试前，请先阅读测试规范文档，按照文档的规范与约定编写测试并填写表格。
测试规范与约束文档 [Flutter测试规范与清单目录.md](docs/Flutter测试规范与清单目录.md)

<br>
<br>

## 二、测试清单


| 目标用例名 | <div style="min-width: 140px;"> 测试内容 </div> | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.platform.native.prewarm.failure-degrades` | `tryInitUnityEngine` 遇到 `PlatformException` 或 `MissingPluginException` 返回 false，不阻断启动 | Adapter + mock channel | ✅ | `test/core/platform/native_bridge_test.dart` |
| `core.platform.native.lifecycle.serializes-methods` | `switchToUnity`、`switchToFlutter`、`initUnityEngine`、`destroyUnityEngine` 分别调用既定方法名、无多余参数，成功空返回可完成 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.risk-metadata.native-collector.degrades-on-unsupported-rom` | Android 真机/原生测试验证白名单 `getprop` 读取；不支持 ROM、命令失败或字段为空时返回空 map，不读取唯一设备标识 | Android 原生测试 + 真机回归 | ⏸️ | `android/app/src/main/kotlin/com/erotouch/omao/RiskDeviceMetadataHost.kt` |
| `core.platform.risk-metadata.ios-omits-header` | iOS 真机验证高风险请求不读取 ROM/市场机型，也不会生成 `X-Client-Ext`；基础 header 仍可用 | iOS 真机回归 + 抓包 | ⏸️ | `ios/`、真机回归 |
| `core.platform.unity-message.roundtrips-json` | `UnityMessage` JSON 序列化/反序列化合同稳定，type 与 data 字段不丢失 | Domain | ✅ | `test/core/platform/unity_message_test.dart` |
| `core.platform.unity-bridge.send.serializes-and-contains-failure` | `sendToUnity` 发送完整 JSON payload；`PlatformException` 或 `MissingPluginException` 不向调用方传播 | Adapter + mock channel | ✅ | `test/core/platform/unity_bridge_test.dart` |
| `core.platform.unity-bridge.inbound.parses-and-ignores-invalid` | `onUnityMessage` 解析合法 JSON；畸形 JSON、非字符串参数和未知 channel 方法不发出错误事件 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.unity-bridge.dispose.clears-inbound-handler` | dispose 后清除 `com.omao/unity` 入站 handler，不再处理迟到消息或向已关闭 stream 写入；不改变 Unity 消息协议 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.background-control.outbound.serializes-contract` | Android 下 overlay 权限、浮窗显示/隐藏、会话失效、退后台和 UI 同步均调用正确方法名及完整参数；bool 空值返回 false | Adapter + mock channel + Android target override | ✅ | 同上 |
| `core.platform.background-control.inbound.maps-valid-actions` | 原生 `onChannelLevelChanged`、`onOpenAppFromFloating`、`onOverlayPermissionGranted` 映射为正确 action，保留可选 session generation | Adapter + mock channel + stream | ✅ | 同上 |
| `core.platform.background-control.inbound.invalid-is-ignored-and-dispose-clears-handler` | 非法参数或未知方法不发 action；dispose 后不保留 handler | Adapter + mock channel + stream | ✅ | 同上 |
| `core.platform.background-control.failure-and-missing-plugin-degrade` | Android channel 的 `PlatformException` 与 `MissingPluginException` 安全降级：bool 查询回退 false，void 操作完成但不抛出，不使控制流程崩溃 | Adapter + mock channel + Android target override | ✅ | 同上 |
| `core.platform.translation.empty-input.skips-channel` | 空 texts 直接返回空列表，不调用 channel | Adapter + mock channel | ✅ | `test/core/platform/text_translation_bridge_test.dart` |
| `core.platform.translation.serializes-and-maps-response` | `translateBatch` 发送 texts/sourceLanguage/targetLanguage；成功结果按字符串列表返回 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.translation.null-platform-error-and-missing-plugin-map` | null 结果、`PlatformException`、`MissingPluginException` 均转换为稳定、可展示的错误 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.audio-analysis.serializes-success-empty-and-platform-error` | 移动端调用 `analyzeAudio` 传递 `audioFilePath`；成功返回 JSON，空结果和 `PlatformException` 映射为稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | `test/core/platform/audio_bridges_test.dart` |
| `core.platform.audio-analysis.missing-plugin-degrades` | 移动端缺少音频分析插件时转换为“当前平台暂不支持音频分析”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-artwork.serializes-success-empty-and-platform-error` | 移动端调用 `extractEmbeddedArtwork` 传递 input/output 路径；有效路径返回、null/空返回 null、`PlatformException` 映射稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-artwork.missing-plugin-degrades` | 移动端缺少封面提取插件时转换为“当前平台暂不支持音频封面提取”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-metadata.serializes-and-normalizes-response` | 移动端调用 `extractEmbeddedMetadata` 传递 inputPath；有效字段 trim，null/空 map/全空字段返回 null | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.audio-metadata.platform-error-and-missing-plugin-degrade` | `PlatformException` 与缺插件转换为稳定可展示结果；缺插件提示“当前平台暂不支持音频元信息读取” | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-extraction.serializes-success-empty-and-platform-error` | 移动端调用 `extractAudio` 传递 input/output 路径；有效路径返回，空值与 `PlatformException` 转换为稳定错误 | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-extraction.missing-plugin-degrades` | 移动端缺少媒体抽取插件时转换为“当前平台暂不支持视频音频抽取”，不暴露裸 `MissingPluginException` | Adapter + mock channel + 可注入平台判断 | ✅ | 同上 |
| `core.platform.media-store.export.serializes-success-empty-and-platform-error` | 导出保存 channel 发送文件路径、显示名和 MIME；成功 URI、空 URI、`PlatformException` 均符合导出服务合同 | Service + mock channel | ✅ | `test/features/resonance/application/export_service_test.dart` |
| `core.platform.media-store.export.missing-plugin-degrades` | 缺少 MediaStore channel 时转换为“当前设备暂不支持保存到下载目录”，不暴露裸插件异常 | Service + mock channel | ✅ | 同上 |
| `core.router.startup.resolves-route` | 登录态变化后，受保护页、认证页和注册/协议/隐私例外进入预期 Flutter 路由 | Router/Widget + Riverpod harness | ✅ | `test/core/router/app_router_test.dart` |
| `core.router.exploration.opens-for-authenticated-user` | 已登录用户访问 `/exploration` 时保持在体感探索路由，不被认证重定向拦截 | Router/Widget + Riverpod harness | ✅ | 同上 |
| `core.router.unknown-in-app.retains-current-route` | App 内部导航到非法或不存在的路由时，保留当前有效页面，不进入默认错误页 | Router/Widget + Riverpod harness | ✅ | 同上 |

说明：四个音频 bridge 与导出服务均通过可选的平台能力判断注入覆盖移动端 channel 分支；默认实现仍使用 `dart:io Platform`，不改变正常运行时的平台分支。所有“缺插件降级”项均以测试固定用户可见结果，不能把裸插件异常当作通过。

