# OMAO v2

蓝牙硬件设备配套 APP，核心功能围绕 Live2D 角色交互、音频播放（共鸣）、蓝牙设备控制三大模块展开。

## 技术栈

| 层面 | 选型 |
|------|------|
| 主框架 | Flutter 3.41+ |
| Live2D 渲染 | Unity（原生容器切换） |
| 状态管理 | Riverpod + riverpod_generator |
| 本地数据库 | SQLite + drift |
| 音频引擎 | just_audio + audio_service |
| 蓝牙 | flutter_blue_plus |
| 网络 | dio |
| 路由 | go_router |
| 本地存储 | shared_preferences |

## 功能模块

| 模块 | 说明 | 状态 |
|------|------|------|
| 登录/注册 | 验证码登录、密码登录、注册、忘记密码、密码设置 | 已完成 |
| 实名认证 | 身份证+姓名认证，年龄校验，认证守卫拦截 | 已完成 |
| 主页导航 | 3-Tab（主页/消息/我的），自定义深色胶囊 TabBar | 已完成 |
| 消息 | 消息列表、详情、全部已读、未读红点 | 已完成 |
| 个人中心 | 头像/昵称编辑、账号安全、修改密码、修改手机号、建议反馈、联系我们、协议、注销 | 已完成 |
| 共鸣播放器 | 音频列表/合集、播放器（封面/字幕/进度/控制）、MiniPlayerBar、导入/导出 | 已完成 |
| 控制器 | 波形编辑/预设/常用槽位 | 骨架 |
| 剧情 | 故事场景/检查点/Unity 交互 | 骨架 |
| 蓝牙 | BLE 连接/信号发送/仲裁 | 骨架 |

## 项目结构

```
lib/
├── main.dart                  # 入口
├── app.dart                   # MaterialApp.router
├── core/                      # 公共基础设施
│   ├── bluetooth/             # BLE 连接/发信/仲裁
│   ├── database/              # drift 数据库/表/DAO
│   ├── network/               # dio + 拦截器 + token 自动附加
│   ├── platform/              # 原生桥接 & Unity 通信
│   ├── router/                # 路由 + auth guard + 公开路由白名单
│   ├── theme/                 # 主题/颜色/字体/渐变
│   ├── crypto/                # AES-256-GCM 解密
│   ├── logging/               # 日志
│   ├── storage/               # 文件管理 + token 持久化
│   └── utils/
├── features/                  # 功能域模块
│   ├── auth/                  # 登录/注册/实名认证/验证码
│   ├── permission/            # 权限码/设备绑定
│   ├── resonance/             # 共鸣播放器/合集/字幕/导入导出
│   ├── controller/            # 波形控制/编辑
│   ├── story/                 # 剧情/Unity 中转/回忆
│   ├── home/                  # 主页导航
│   ├── message/               # 消息通知
│   └── profile/               # 个人中心
└── shared/                    # 共享 UI 组件
    └── widgets/               # TabBar/按钮/验证码输入/PIN码/Toast
```

每个 feature 内部分层：

```
feature/
├── data/                      # Repository 实现
├── domain/                    # 模型 + Repository 抽象接口
├── application/               # 业务逻辑 + Riverpod providers
└── presentation/              # 页面 + 组件
```

## 开发环境

- Flutter >= 3.41.0
- Dart >= 3.11.0
- JDK 17（Android 构建需要，JDK 25 不兼容 AGP 8.11）
- Android 10+ / iOS 15+

## 快速开始

```bash
# 安装依赖
flutter pub get

# 代码生成（freezed / drift / riverpod_generator）
dart run build_runner build --delete-conflicting-outputs

# 静态分析
flutter analyze

# 运行测试
flutter test

# 构建 APK（需指定 JDK 17）
JAVA_HOME=/path/to/jdk17 flutter build apk --debug

# 运行应用
flutter run
```

## 代码生成

项目使用 `build_runner` 生成以下代码：

- **freezed** — 不可变模型类（`*.freezed.dart`）
- **json_serializable** — JSON 序列化（`*.g.dart`）
- **drift** — 数据库表/DAO（`*.g.dart`）
- **riverpod_generator** — Provider 声明（`*.g.dart`）

生成文件已加入 `.gitignore`，clone 后需执行 `dart run build_runner build`。

## API 对接

- 认证接口：登录/注册/验证码/密码重置 → `AuthRepositoryImpl`
- 实名认证：`POST /userAccounts/realNameVerify` → `VerificationGuard`
- 用户信息：`GET /auth/getCurrentUserInfo` → token 自动恢复登录态
- Token 管理：`AuthInterceptor` 自动附加 Bearer token，401 自动清除

接口文档：[Apifox](https://app.apifox.com/project/7391709)

## 文档

开发与协作的文档统一从此节进入。**使用 Agent / AI 辅助改代码时，请先阅读 [`docs/AGENTS.md`](docs/AGENTS.md)。**

### Agent 与开发约定（`docs/`）

| 文档 | 说明 |
|------|------|
| [AGENTS.md](docs/AGENTS.md) | Agent 项目指南：概述、架构分层、Riverpod 约定、代码风格、关键命令 |
| [UI组件与无障碍约定.md](docs/UI组件与无障碍约定.md) | 自定义控件、Semantics、滑块、Toast 播报等 UI / 无障碍约定 |


后续技术说明（如架构决策、接口字段说明等）亦请维护在 `docs/` 目录，并与上表一并在此节更新索引。

### WSL + Docker Android 调试包

普通分析与测试使用 `scripts/docker_dev.sh`；Android 构建和 Windows 真机安装使用独立的 `scripts/docker_android.sh`。先启动 Docker Desktop 的 Linux 引擎，并准备项目 Flutter 测试镜像 `omao-flutter-dev:3.41.0`。随后在 WSL 中执行：

```bash
bash scripts/docker_android.sh image            # 首次或工具链变更时构建 Android 镜像
bash scripts/docker_android.sh build            # 等价于 omao.sh build android debug
bash scripts/docker_android.sh build android staging # staging 配置，release 模式
bash scripts/docker_android.sh build android release # release 配置及签名
bash scripts/docker_android.sh install          # Windows ADB 安装已有 APK
bash scripts/docker_android.sh install --apk 'build_output/路径/文件.apk' --serial DEVICE_SERIAL
bash scripts/docker_android.sh run              # 构建并安装
bash scripts/docker_android.sh run DEVICE_SERIAL # 指定设备
bash scripts/docker_android.sh build android debug --no-clean --locked --no-codegen
```

Android 构建由容器内的 `scripts/omao.sh build android` 执行，必须先按照 `scripts/build.config.template` 创建 `scripts/build.config`；实际包名、应用名、版本号和 APK 输出路径以该配置为准。相应 `.env.staging` 或 `.env.release` 和 release 签名文件通过本次容器的私有 tmpfs 传递。安装使用上次成功构建的 APK，通过 `wslpath` 转换路径并调用 Windows `adb.exe`；可用 `--serial` 指定设备。构建不卸载应用或清除数据。

`install --apk` 可指定已导出到 WSL 文件系统的 APK，支持绝对路径或相对于当前目录的路径；`run` 仍安装本次构建的产物。容器在构建后删除，不能直接使用容器内路径。

两个入口默认均运行 clean、普通 `flutter pub get`、目录迁移索引生成和 build_runner；可通过 `--no-clean`、`--locked`、`--no-codegen` 调整。`--no-codegen` 要求源码已有完整且最新的生成文件。容器中重新解析的锁文件不会自动覆盖宿主机文件；如需同步请在本机单独更新并审查。`OMAO_ADB` 可指定 Windows ADB 路径，`OMAO_FLUTTER_IMAGE` 和 `OMAO_ANDROID_IMAGE` 可指定镜像名。调试签名缓存保存在 Docker volume 中，若设备上的同包名应用签名不同，Android 会拒绝覆盖安装。

Android 构建默认注入阿里云 Gradle 插件、Google 和 Maven 镜像，官方仓库仍可作为后备。配置只作用于本轮容器，Gradle 依赖缓存继续复用；设置 `OMAO_GRADLE_MIRRORS=0` 可关闭镜像。

首次构建需要下载 Android SDK、Gradle 和项目依赖。容器内的调试密钥保存在 Docker volume `omao-android-home`；删除该 volume 后生成的签名会变化。

Android 镜像默认使用阿里云 Ubuntu HTTPS 软件源；如需使用其他 Ubuntu noble 镜像，可在构建时设置 `OMAO_UBUNTU_MIRROR`，例如 `OMAO_UBUNTU_MIRROR=https://mirrors.tuna.tsinghua.edu.cn/ubuntu bash scripts/docker_android.sh image`。Android SDK 仍从 Google 官方地址下载。

Platform 33 和 34 会先下载到 `build_output/docker/android-sdk/`，通过 Google SDK 清单中的校验值后才交给 Docker；中断后再次运行 `image` 会尝试续传。若下载后的校验失败，按提示删除对应的 `.part` 文件再重试。
