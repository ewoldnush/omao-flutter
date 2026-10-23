# 调试与测试脚本

本文档中的命令均在项目根目录执行。除特别说明外，脚本可通过 `Ctrl-C` 停止。

## 1. 日常运行与打包：`scripts/omao.sh`

这是 Flutter App 的统一入口。首次使用打包功能前，复制 [build.config.template](../scripts/build.config.template) 为 `scripts/build.config`；需要签名时再按 [env.template](../scripts/env.template) 创建相应的 `.env.*` 文件。

```bash
# 默认：staging 配置、Debug 模式，入口为 lib/main_debug.dart
bash scripts/omao.sh

# 指定设备运行；设备列表可用 flutter devices 查看
bash scripts/omao.sh run -d <device-id>

# 运行前清理或重新生成 Freezed/JSON 等代码
bash scripts/omao.sh run --clean
bash scripts/omao.sh run --codegen

# 按需从官方目录 JSON 生成 SQLite 迁移索引（run 默认不执行）
bash scripts/omao.sh run --catalog-index

# 透传 flutter run 参数
bash scripts/omao.sh run -d <device-id> --verbose
```

打包命令如下。`build` 固定执行 `flutter clean`、依赖获取、官方目录迁移索引生成、代码生成和 Flutter 构建；Android/iOS 的 release 签名由 `.env.staging` 或 `.env.release` 提供。Debug APK 固定使用 `staging` 配置，不读取 release 签名。

```bash
bash scripts/omao.sh build android staging
bash scripts/omao.sh build ios release
bash scripts/omao.sh build all staging

# 使用与 run 相同的 staging 包名、version 和 build number 构建 Debug APK
bash scripts/omao.sh build android debug

# 等价的长参数形式
bash scripts/omao.sh build --platform android --type staging
# 长参数形式的 Debug APK
bash scripts/omao.sh build --platform android --type staging --debug
```

`build android debug` 会从 `scripts/build.config` 读取并应用：

- `staging.application_id`：Android 包名；
- `version`：Android `versionName` 和 iOS `CFBundleShortVersionString`；
- `staging.build_number`：Android `versionCode` 和 iOS `CFBundleVersion`；
- `staging.app_name`：应用显示名称。

该命令使用 `lib/main_debug.dart`，并生成 Flutter 默认 Debug APK：
`build/app/outputs/flutter-apk/app-debug.apk`。同时会把 APK 复制到 `build.config` 中 `output_dir` / `output_filename` 指定的统一输出路径。因此不要直接执行项目根目录的 `flutter build apk --debug` 来验证带统一版本参数的包。

Debug 构建会将模板中的 `{appType}` 展开为 `debug`，例如：`build_output/debug/apk/1.1.18/OMAO-debug-1.1.18-202608281-20261002125819.apk`；staging/release 构建仍分别展开为 `staging`/`release`。

### 1.1 本地检查更新 mock

`--update-check-url` 只在 `run` 的 Debug App 中覆盖“检查更新”接口，其他接口仍请求 staging。该参数不会进入 Profile/Release 安装包。

```bash
bash scripts/omao.sh run \
  --update-check-url http://127.0.0.1:8787/app/check-update
```

Android 真机使用上述 `127.0.0.1` 时，脚本会自动执行 `adb reverse tcp:8787 tcp:8787`，因此手机访问的是电脑上启动的服务。该方式适用于 WSL/Windows 网络环境，通常无需填写局域网 IP。若使用非默认端口，脚本也会按 URL 中的端口配置 reverse。

## 2. 检查更新模拟服务：`scripts/update_mock_server.sh`

此脚本启动一个本地 HTTP 服务，提供：

- `GET /app/check-update`：返回模拟检查更新响应；
- `GET /healthz`：检查服务是否存活。

默认监听 `0.0.0.0:8787`，默认下发 `99.0.0` 的强制更新。可使用 `--host`、`--port` 和下列参数调整：

| 参数 | 说明 |
|---|---|
| `--latest-version <版本>` | 返回的 `latestVersion`。 |
| `--has-update true\|false` | 返回 `hasUpdate`。 |
| `--force-update true\|false` | 返回 `forceUpdate`。 |
| `--min-supported-version <版本>` | 返回最低支持版本；留空时不返回字段。 |
| `--download-url <URL>` | Android APK 地址；留空返回 `null`。 |
| `--app-store-url <URL>` | iOS App Store 地址；留空返回 `null`。 |
| `--changelog <文本>` | 更新说明。 |
| `--revoke-required-update true\|false` | 仅 `true` 表示显式请求撤销本地强更门禁。 |
| `--revoked-required-version <版本>` | 要撤销的本地 `requiredVersion`，必须精确匹配。 |

### 2.1 推荐的真机验证流程

先在一个终端启动 mock，在另一终端启动 Debug App。切换场景时先停止旧服务，再使用新命令重启；App 回到前台或重新检查更新后会获取新响应。

```bash
# A. 建立 1.1.18 强制更新门禁
bash scripts/update_mock_server.sh \
  --latest-version 1.1.18 \
  --has-update true \
  --force-update true \
  --download-url 'https://apk.erotouch.cn/release/apk/latestVersion/omao-release-latest.apk' \
  --changelog '测试强制更新'

# B. 显式撤销：仅当本地门禁目标也是 1.1.18 时才解除
bash scripts/update_mock_server.sh \
  --latest-version 1.1.18 \
  --has-update false \
  --force-update false \
  --revoke-required-update true \
  --revoked-required-version 1.1.18 \
  --changelog '撤销 1.1.18 强制更新'

# C. 撤销目标不匹配：门禁必须继续存在
bash scripts/update_mock_server.sh \
  --latest-version 1.1.18 \
  --has-update false \
  --force-update false \
  --revoke-required-update true \
  --revoked-required-version 1.1.19

# D. 同时撤销旧门禁并下发新强更：新门禁 1.1.19 必须优先保留
bash scripts/update_mock_server.sh \
  --latest-version 1.1.19 \
  --has-update true \
  --force-update true \
  --revoke-required-update true \
  --revoked-required-version 1.1.18 \
  --download-url 'https://apk.erotouch.cn/release/apk/latestVersion/omao-release-latest.apk' \
  --changelog '测试新强制更新优先'

# E. 本地低于最低支持版本时，即便带撤销也必须保留新门禁
bash scripts/update_mock_server.sh \
  --latest-version 1.1.20 \
  --has-update true \
  --force-update false \
  --min-supported-version 1.1.19 \
  --revoke-required-update true \
  --revoked-required-version 1.1.18 \
  --changelog '测试最低支持版本门禁优先'
```

健康检查示例：

```bash
curl http://127.0.0.1:8787/healthz
```

强更门禁的解除条件与测试清单见 [Flutter测试规范与清单.md](Flutter测试规范与清单.md#27-强制登录和门禁)。

## 3. API Header 本地 mock：`scripts/api_header_mock_server.sh`

用于在真机 Debug App 中查看本次接口改造实际生成的基础 header、请求关联 ID 和高风险 `X-Client-Ext`。服务只输出 header 白名单、`X-Client-Ext` 解码结果、请求路径、body 长度和凭证是否存在；**绝不输出** `satoken`、Cookie、Authorization、完整 query 或业务 body。

它是 header 观察工具，不模拟完整业务数据模型。任意 `/api/*` 请求会返回最小成功响应，因此请求会被记录；页面后续若依赖具体业务 data，可能无法继续完成流程。需要观察某个高风险入口时，以服务终端已打印到该请求为准。

先在一个终端启动 mock：

```bash
bash scripts/api_header_mock_server.sh

# 可选：指定监听端口或地址
bash scripts/api_header_mock_server.sh --host 127.0.0.1 --port 8788
```

再在另一个终端启动 Debug App：

```bash
bash scripts/omao.sh run \
  --api-base-url http://127.0.0.1:8788/api
```

`--api-base-url` 仅向 Debug App 传入 `OMAO_API_BASE_URL` 与显式开关；Profile/Release 即使携带这些 define 也固定使用生产 API 地址。Android 传入 `127.0.0.1` 或 `localhost` 时，`omao.sh` 会自动执行 `adb reverse tcp:8788 tcp:8788`，完成设备环回地址到开发机本地端口的映射。使用局域网 IP 时不建立映射，需自行确保真机能访问该地址。

服务输出示例：

```text
[api-header-mock] {"method":"POST","path":"/api/auth/v2/login",...,"headers":{"X-Device-Brand":"Xiaomi",...},"xClientExt":{"v":1,"mfr_os":"HyperOS"},"credentials":{"satokenPresent":false,...}}
```

验证顺序建议如下：

1. 打开任意需要网络的页面，确认每次请求都有 `X-Device-*`、`X-App-*`、`X-Request-Id` 和 `X-Platform`。
2. 触发登录、注册、实名认证、改密、注销、兑换码或绑定外设请求，确认 `xClientExt` 已解码为预期 JSON；无法识别 ROM、iOS 或采集超时时该字段应为 `null` 或缺失。
3. 若要验证 `/clientErrorLogs`，额外透传 `--dart-define=OMAO_ENABLE_CLIENT_ERROR_LOGS=true`，并使用已有登录态；错误日志仅在存在会话 token 时发送。

健康检查：

```bash
curl http://127.0.0.1:8788/healthz
```

## 4. 外部 Fixture 工具

### 3.1 管理和本地托管：`scripts/fixture.sh`

用于管理 `test_fixtures/` 下的二进制素材及其 profile SHA-256。配置可放在 `scripts/fixture.env`；其中常用项为 `FIXTURE_DIR` 和 `FIXTURE_PROFILE`。

```bash
# 默认：写回 SHA → 校验 → 在 127.0.0.1 启动 HTTP 服务
bash scripts/fixture.sh

# 仅更新 profile 中记录的 SHA-256
bash scripts/fixture.sh hash

# 仅校验 profile、路径、文件和 SHA-256
bash scripts/fixture.sh verify

# 不改 profile，仅校验并提供 HTTP 服务
bash scripts/fixture.sh serve

# 指定 profile 文件（必须位于 FIXTURE_DIR 内）
bash scripts/fixture.sh verify test_fixtures/profiles/example.json
```

`hash` 会修改 profile JSON，提交前应检查 diff；`serve` 更适合只读验证或共享现有 profile。

### 3.2 拉取远程缓存：`scripts/fixture_fetch.sh` **一般不本地执行**

供 CI 或需要下载远程 fixture 的环境使用。它读取 `scripts/fixture.env`，要求至少配置：`FIXTURE_BASE_URL`、`FIXTURE_PROFILE`；可选配置 `FIXTURE_PROFILE_SHA256`、`FIXTURE_CACHE_DIR` 与 `FIXTURE_SLOTS`。

```bash
# 配置完成后拉取 profile 和本轮所需素材到本地缓存
bash scripts/fixture_fetch.sh
```

素材以 SHA-256 blob 缓存在 `FIXTURE_CACHE_DIR`，同一份素材可被 Flutter 与 Patrol profile 复用。

### 3.3 Flutter 真实 Fixture 测试：`scripts/flutter_fixture_test.sh`

先从 [test.env.template](../scripts/test.env.template) 创建 `scripts/flutter_test.env` 和 `scripts/fixture.env`，填入 fixture 地址、profile、SHA 和测试筛选配置后运行：

```bash
# 逐项输出（默认）
bash scripts/flutter_fixture_test.sh

# CI 的结构化输出
bash scripts/flutter_fixture_test.sh --reporter json
```

该脚本会校验 Fixture 协议、根据测试范围确定所需槽、拉取缓存，并只运行带 `real-fixture` tag 的 Flutter 测试。

## 5. Android Patrol 真机测试：`scripts/patrol_test.sh`

脚本会根据 case matrix 选择用例，准备 fixture，构建/安装测试包，并将每个 Dart 用例作为独立 instrumentation 进程运行。首次使用：

```bash
cp scripts/test.env.template scripts/patrol_test.env
cp scripts/test.env.template scripts/fixture.env
# 编辑两个 env 文件后执行
bash scripts/patrol_test.sh
```

常用配置均在 `scripts/patrol_test.env`，包括：

- `PATROL_ROUTE`：`home`、`login` 或 `register`；
- `PATROL_ONLY`：可选，用例筛选；
- `PATROL_TIERS`：可选，测试层级筛选；
- `PATROL_FIXTURE`：`any`、`required` 或 `none`；
- `PATROL_DEVICE`：当前仅支持 `android`；
- `PATROL_SKIP_BUILD`、`PATROL_SKIP_CLEAN`、`PATROL_SKIP_LOGCAT`、`PATROL_SKIP_SCREENSHOT`：使用 `0` 或 `1` 控制耗时步骤。

`scripts/patrol_case_matrix.py` 与 `scripts/patrol_run_metadata.py` 是该脚本的内部辅助程序，通常不需要直接运行。

## 6. iOS Unity / Flutter Bridge 排查

### 5.1 实时系统日志：`scripts/debug_unity_flutter_bridge.sh` 

仅适用于 macOS 且已连接、解锁 iPhone。需要安装 `libimobiledevice`：

```bash
brew install libimobiledevice

# 传入设备 UDID；不传时使用脚本内当前默认 UDID
bash scripts/debug_unity_flutter_bridge.sh <udid>
```

脚本只筛选 Unity 与 Flutter bridge 的关键日志标记。启动后在手机上复现 Story/Unity 消息问题，根据终端输出判断消息停在哪一层。

### 5.2 拉取 App 内 bridge 日志：`scripts/pull_bridge_log.sh`

通过 `pymobiledevice3` 的 AFC 通道拉取 `Documents/bridge_diag.log`：

```bash
# 使用默认 UDID，保存到 /tmp/bridge_diag.log
bash scripts/pull_bridge_log.sh

# 指定 UDID 与输出文件
bash scripts/pull_bridge_log.sh <udid> /tmp/bridge_diag.log
```

该脚本当前包含本机 `pymobiledevice3` 的绝对路径和开发包名；换机器或包名变更时，先修改脚本中的 `PMD`、`BUNDLE_ID` 和默认 UDID。

### 5.3 Unity iOS IL2CPP P/Invoke 修补：`scripts/patch_unity_ios_internal_pinvoke.sh`

当 Unity iOS 导出更新且 HybridCLR 的 `DllImport("__Internal")` 再次出现解析问题时运行：

```bash
bash scripts/patch_unity_ios_internal_pinvoke.sh
```

脚本会修改 `ios/Unity/Libraries/libil2cpp/vm/PlatformInvoke.cpp`，让 `__Internal` 和 `__InternalDynamic` 从当前进程解析符号；已修补时会安全退出。日常通过 `bash scripts/omao.sh` 在 macOS 上运行时会自动执行，无需手动重复运行。

## 7. 内部构建辅助脚本 **一般不直接执行**

- `scripts/omao_build_lib.sh`：由 `omao.sh` 引入，提供配置、签名、构建产物命名等函数，**不直接执行**。
- `scripts/update_mock_server.py`：由 `update_mock_server.sh` 包装；需要 Python 参数帮助时可运行 `python3 scripts/update_mock_server.py --help`。
- `scripts/api_header_mock_server.py`：由 `api_header_mock_server.sh` 包装；需要 Python 参数帮助时可运行 `python3 scripts/api_header_mock_server.py --help`。

## 8. 常用排查顺序

1. `flutter devices` 确认真机/模拟器已连接。
2. 如涉及更新门禁，先启动 `update_mock_server.sh`，再用 `omao.sh run --update-check-url ...` 安装 Debug App；如需查看新 header，启动 `api_header_mock_server.sh` 并使用 `omao.sh run --api-base-url ...`。
3. 访问 `/healthz`，确认 mock 服务可用；Android 仍无法访问时，检查 `adb reverse --list`。
4. 如涉及 fixture，先执行 `fixture.sh verify`；真实数据测试再执行 `flutter_fixture_test.sh` 或 `patrol_test.sh`。
5. iOS Unity bridge 问题优先跑实时日志脚本，再按需拉取 `bridge_diag.log`。
