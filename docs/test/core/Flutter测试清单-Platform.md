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
| `core.platform.background-control.transport.propagates-platform-errors` | 平台命令异常传递给调用方，供协调器处理。 | Adapter + mock channel | ✅ | `test/core/platform/background_device_control_bridge_test.dart` |
| `core.platform.background-control.unhandled-event.rejects-operation` | 无事件处理器时拒绝原生操作。 | Adapter + mock channel | ✅ | 同上 |
| `core.platform.background-control.dispose.clears-inbound-handler` | 释放后清除原生事件处理器。 | Adapter + mock channel | ✅ | 同上 |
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

### Android 多产品悬浮窗外部验收

以下原生实现和系统窗口不属于 `flutter test` 范围。现有 Kotlin 测试覆盖会话身份、附着保护、进程可见性和失效辅助逻辑，不等于完成窗口及跨端验收；下列 ⏸️ 项需 Android 原生集成测试或设备验收，所需外部 fixture 数据：无。

| 目标用例名 | 测试内容 | 层级 | 状态 | 测试文件 |
|---|---|---|---|---|
| `core.platform.overlay.layout.displays-each-product` | 分别展示 ONE、MIO 及双产品；核对名称、连接状态、各自支持的通道和四档、离线禁用及长名称显示，MIO 区块尺寸符合内容且无截断。 | Android 原生 UI / 真机 | ⏸️ | `android/app/src/main/kotlin/com/erotouch/omao/MultiProductFloatingWindow.kt` |
| `core.platform.overlay.attachment.stays-visible-across-resize` | 单双产品切换及断连导致窗口尺寸变化时，验证附着状态、拖动后位置、屏幕边缘可见性与尺寸更新，不能出现窗口丢失或越界。 | Android 原生 UI / 真机 | ⏸️ | 同上 |
| `core.platform.overlay.action.acknowledges-exact-channel` | 点击 ONE/MIO 各通道档位经 MethodChannel 往返；同通道等待回执时防重复、其他通道可操作；旧会话迟到回执不能解锁或改写新会话。 | Android 原生 + Flutter 集成 / 真机 | ⏸️ | `android/app/src/main/kotlin/com/erotouch/omao/BackgroundControlHost.kt` |
| `core.platform.overlay.lifecycle.invalidates-detached-window` | 窗口附着失败、意外脱离、权限撤销和 WindowManager 操作失败均按当前身份失效并释放，迟到事件不影响新窗口。 | Android 原生集成 / 真机 | ⏸️ | 同上 |
| `core.platform.overlay.lifecycle.handles-background-and-return` | 应用进入后台后窗口可交互；点击打开 App 或系统返回前台时，正确关闭当前窗口并保留设备强度；权限页返回与普通前台恢复区分。 | Android 系统集成 / 真机 | ⏸️ | 同上 |
| `core.platform.overlay.account.invalidates-old-generation` | 有窗口时退出或切换账号，原生窗口和点击锁释放；旧账号/开启代次的 show、sync 和点击回执不能污染新账号窗口。 | Android 原生 + Flutter 集成 / 真机 | ⏸️ | 同上 |

