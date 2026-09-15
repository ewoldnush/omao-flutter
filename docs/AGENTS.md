# OMAO v2 - Agent 项目指南

## 项目概述

OMAO v2 是 **OMAO 蓝牙硬件设备的配套 Flutter 客户端**（Android / iOS）。用户在 App 内登录并完成实名认证后，通过 BLE 连接设备，在以下三大核心场景中使用硬件：

| 模块 | 路径 | 说明 |
|------|------|------|
| **共鸣** | `lib/features/resonance/` | 音频播放（合集/导入/字幕），播放时可向设备发送同步蓝牙信号 |
| **控制器** | `lib/features/controller/` | 预设波形编辑与下发，手动控制设备震动/摇摆强度 |
| **剧情** | `lib/features/story/` | Live2D 角色交互与剧情体验；Flutter 与 **Unity** 通过原生桥接切换容器并传递消息 |

此外还有主页导航、消息通知、个人中心（账号/反馈/检查更新等），以及基于后端权限码的设备绑定与功能解锁（`lib/features/permission/`）。

**技术要点（改代码前先建立心智模型）**

- **Flutter 为主壳**，Unity 负责 Live2D/剧情渲染；原生层提供 `com.omao/native`、`com.omao/unity` 等 MethodChannel
- **BLE** 由 `core/bluetooth/` 统一管理，多来源发信经 `bleSignalArbitrator` 按优先级仲裁
- **本地数据** 使用 drift 单库 + 用户隔离存储；共鸣媒体文件落在各用户 `imports/` 目录
- **后端 API** 基址 `https://app.erotouch.cn/api`；
## 关键命令

```bash
flutter pub get                                          # 安装依赖
dart run build_runner build --delete-conflicting-outputs  # 代码生成
flutter analyze                                          # 静态分析
flutter test                                             # 运行测试
```

## 架构规范

- **分层**: core/ (基础设施) → features/ (功能域) → shared/ (共享 UI)
- **Feature 内部**: data/ → domain/ → application/ → presentation/
- **domain/ 零外部依赖**: 仅纯 Dart 模型 + Repository 抽象接口
- **状态管理**: Riverpod + riverpod_generator（`@riverpod` / `@Riverpod` 注解）
- **keepAlive providers**: appDatabase, dio, auth, bleConnectionManager, bleSignalArbitrator, unityBridge, permission
- **autoDispose providers**: player, playlist, subtitle, waveformEditor, storyProgress, collectionDetail, profile
- **数据库**: 单 drift 数据库，DAO 按功能域分拆

## 代码风格

- 使用单引号
- 必须加尾逗号（trailing commas）
- 使用 const 构造函数
- 禁止 print（使用 AppLogger）
- 生成文件（*.g.dart, *.freezed.dart）不提交到 git


## 重要文档

完整文档索引见项目根目录 [README.md — 文档](../README.md#文档)。改代码前建议按该节顺序阅读；
相关请参考以下模块并遵循文档约定：
UI 约束以本文与 [UI组件与无障碍约定.md](./UI组件与无障碍约定.md) 为准。
Flutter 测试 [Flutter测试规范与清单.md](./Flutter测试规范与清单.md)
Patrol 测试 [Patrol测试规范与清单.md](./Patrol测试规范与清单.md)
真实数据测试 [测试Fixture协议.md](./测试Fixture协议.md)

