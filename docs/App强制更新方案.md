# App 强制更新：现状与实施方案

## 结论

项目已具备「发现新版本 → Android 下载 APK → 拉起系统安装器」的主链路，但服务端返回的强制更新标记尚未被客户端读取、保存或用于 UI 决策。因此当前无论服务端是否下发该字段，App 的更新弹窗都能点“稍后再说”、点遮罩关闭，并继续使用 App。

本期建议先落地 **客户端根级强制更新门禁 + 本地持久化**：这能保证设备一旦收到强制策略，重启或断网均不能绕过。服务端最低版本校验可作为第二阶段；它是防止清除数据、安装旧包或从未收到策略的旧客户端绕过的唯一办法，但会增加所有核心接口的改造范围。

## 当前实现梳理

### 数据与版本判断

`GET /app/check-update` 在 `ProfileRepositoryImpl.checkForUpdate()` 中调用，请求参数为 `platform` 与当前 `version`。成功响应目前只读取：

| 服务端信息 | 当前映射 | 用途 |
|---|---|---|
| `latestVersion` / `version` | `AppVersion.latestVersion` | 与安装版本比较，决定是否有更新 |
| `downloadUrl` / `apkUrl` / `androidUrl` / `url` | `AppVersion.downloadUrl` | Android 下载 APK 或打开外链 |
| `appStoreUrl` / `iosUrl` / `storeUrl` | `AppVersion.appStoreUrl` | iOS 打开商店链接 |
| `changelog` | `AppVersion.changelog` | 弹窗文案 |
| `forceUpdate` | **未读取** | 应决定是否进入强制更新门禁 |
| `hasUpdate` | **未读取** | 后端已给出的是否有更新结论 |

已确认后端字段名为 `forceUpdate`，类型为布尔值；当前代码库没有读取或测试该字段。后端同时下发布尔字段 `hasUpdate`，当前客户端同样没有读取，而是自行比较 `latestVersion` 与本地 `version` 得出更新结论。

当前提供的 iOS 模拟响应如下：

```json
{
  "code": 200,
  "data": {
    "latestVersion": "1.1.16",
    "downloadUrl": null,
    "appStoreUrl": "https://apps.apple.com/cn/app/omao/id6755350785",
    "changelog": null,
    "forceUpdate": false,
    "hasUpdate": true
  }
}
```

该数据符合 iOS 仅跳转 App Store 的现有客户端能力：`downloadUrl` 可以为 `null`，更新地址应使用 `appStoreUrl`。客户端不应把 `null` 规范化为字符串或把它当作解析失败。

版本比较仅比较点分数字版本号，例如 `1.2.4 > 1.2.3`；当前 `buildNumber` 不参与更新判定。若发布流程会在同一 marketing version 下用 build number 修复问题，接口和比较规则需要一并升级。

### 触发与展示

- `OmaoApp` 会监听 `appUpdateCheckerProvider`；用户登录且离开认证页面后自动检查一次，失败最多重试 3 次。
- 个人中心“版本信息&检查更新”可手动检查，并显示可取消的“正在检查更新”进度框。
- `AppUpdateCoordinator` 合并并发检查、避免同一会话重复自动弹同一版本，并统一显示更新弹窗。
- `showAppUpdateConfirmDialog()` 固定提供“稍后再说”和“立即更新”，且 `barrierDismissible: true`。因此无更新拦截能力。

### 下载和安装能力

- Android 已使用 `background_downloader` 下载 APK，支持通知栏进度、断点/任务恢复、7 天缓存和下载完成后自动拉起系统安装器。
- Android Manifest 已声明 `REQUEST_INSTALL_PACKAGES`；首次安装仍可能需要用户在系统设置中授予“允许此来源安装未知应用”。应用不能替用户完成该授权或静默安装。
- iOS 只会通过 `url_launcher` 打开 App Store/外部 URL。iOS 不支持应用自行下载安装包，强制更新只能引导到商店，并依赖服务端最低版本校验来阻止旧版继续使用。
- 当前只对 Android APK 下载任务与缓存做了持久化；没有持久化“某个版本必须更新”的更新策略。因此 App 在已收到强制更新后重启并断网，现有实现仍会正常进入业务。

## 推荐方案

### 1. 明确接口合同

接口已确认使用 `forceUpdate` 和 `hasUpdate`，并可新增 `minSupportedVersion`，而非另行变更已有字段名。

请求合同保持最小化：只传 `platform`（仅允许 `ios`、`android`）和 `version`。当前不传 `buildNumber`、渠道、包名或环境；运行环境由 App 所连接的接口地址决定。若将来确实需要按渠道或 build 分流，客户端和服务端再同时升级该合同。

除检查更新接口的 query 参数外，客户端会在所有经统一 Dio 客户端发起的请求中附加 `X-App-Version` 与 `X-Platform` 请求头。当前后端可以忽略它们；后续若启用服务端最低版本校验，可直接使用这两个头部，无需再次发布客户端来补传版本信息。

```json
{
  "code": 200,
  "data": {
    "latestVersion": "1.4.0",
    "minSupportedVersion": "1.3.0",
    "forceUpdate": true,
    "hasUpdate": true,
    "downloadUrl": "https://example.com/omao-1.4.0.apk",
    "appStoreUrl": "https://apps.apple.com/app/id123",
    "changelog": "修复安全问题"
  }
}
```

字段规则：

| 字段 | 规则 |
|---|---|
| `latestVersion` | 最新可下载版本；高于本地版本时才显示更新。 |
| `minSupportedVersion` | 最低支持版本：本地 `version` 低于它时，版本已不再被支持，应进入强制更新。例如最新为 `1.1.16`、最低支持为 `1.1.10` 时，`1.1.9` 必须更新，`1.1.10` 至 `1.1.15` 是否更新由 `forceUpdate` 决定。 |
| `forceUpdate` | 已确认的布尔字段；仅当值严格等于 `true` 时表示当前客户端必须更新。后端应保证其为 `true` 时 `hasUpdate` 也为 `true`。 |
| `hasUpdate` | 已确认的布尔字段，表示服务端计算出的更新结论。 |
| `downloadUrl` | Android 更新时为 HTTPS APK 地址；iOS 可以为 `null`。地址策略变更须由两端同步改版。 |
| `appStoreUrl` | iOS 更新时为 App Store HTTPS 地址；Android 当前不按不同渠道返回不同地址。 |

客户端应将 `forceUpdate`、`hasUpdate` 解析为严格布尔值；字段缺失或类型错误时记录脱敏诊断日志。以 `hasUpdate` 为展示主判定，并以本地语义化比较作为诊断性交叉校验；两者不一致时记录日志，仍以 `hasUpdate=true` 展示更新。`minSupportedVersion` 缺失时不据此推断强制状态。本期不处理渠道差异。

### 2. 客户端领域模型和状态

在 `AppVersion` 中增加 `isForceUpdate`（必要时增加 `minSupportedVersion`），由 Repository 完成 API 字段到领域模型的唯一映射。协调器维护显式的更新状态，例如：`idle`、`checking`、`optionalAvailable`、`forceRequired`、`downloading`、`downloadFailed`。

在未接入最低支持版本前，强制状态的判定应为：

```text
hasUpdate && forceUpdate
```

新增 `minSupportedVersion` 后，客户端可扩展为：

```text
hasUpdate && (forceUpdate || installedVersion < minSupportedVersion)
```

本期版本比较只支持点分 `version`，不比较 `buildNumber`；非法版本应记录错误，不能被误判为高版本。

### 3. 强制更新交互门禁

强制更新时使用专用全屏/根导航层的 `ForceUpdateGate`，不要只复用普通确认框。它应当：

- 不显示“稍后再说”；禁止点击遮罩、系统返回键和手势返回关闭（需同时设置不可点遮罩，并用 `PopScope` 拦截返回）。
- 提供唯一主操作“立即更新”；Android 下载中显示进度、失败后显示“重试”，iOS 显示“前往 App Store”。
- Android APK 下载完成后立即请求安装；若未知来源安装授权被拒绝，停留在门禁页并提供“前往设置”“重新检查/重试”。
- 网络错误或地址缺失时显示可理解的错误和“重试”，但不解锁主业务；提供客服/帮助入口以处理长期无法更新的用户。
- 在应用回到前台、下载失败、安装器返回时重新检查版本；只有本地安装版本达到已持久化的目标版本后，才退出门禁。

为避免在任意页面插入弹窗造成竞态，推荐将门禁状态放在应用根部（`MaterialApp.router.builder` 外层或根 `Navigator` 覆盖层），并让 `AppUpdateCoordinator` 只发布状态和执行下载。普通更新保留现有确认弹窗；强制更新改走门禁。

### 4. 强制策略持久化与离线恢复

强制更新策略必须持久化，不能只保存在 Riverpod 内存状态。建议使用现有的 `SharedPreferences` 封装保存一个**应用级**（不随用户切换清除）的 `RequiredUpdateRecord`；更新策略不是某个账号的个人数据，存入用户隔离存储会让切换账号或登出成为绕过入口。

建议记录的最小字段：

```text
platform
requiredVersion / minSupportedVersion
latestVersion
forceUpdate = true
appStoreUrl / downloadUrl
changelog
receivedAt
```

写入规则：当接口返回 `hasUpdate=true && forceUpdate=true`，且目标版本高于已记录版本时立即原子写入；不要在网络失败、用户登出或下载失败时清除。启动流程在路由和业务 Provider 可用前读取该记录：本地安装版本仍低于 `requiredVersion` 时，立刻显示根级 `ForceUpdateGate`，即使设备离线也不能进入业务。联网后再检查更新，用后端返回的新策略覆盖旧记录。

清除规则默认极窄：本地安装版本达到/超过记录的 `requiredVersion` 时清除；网络失败、没有网络、下载取消以及普通的 `forceUpdate=false` 都不得清除。后端若需要主动撤销一条已生效强更，使用下节的显式撤销合同。

### 4.1 后端主动撤销已生效强更（兼容可选字段）

现有后端不返回撤销字段时，客户端保持原有粘性强更行为，完全兼容。后端升级后可在同一检查更新响应中按需增加以下字段：

```json
{
  "forceUpdate": false,
  "revokeRequiredUpdate": true,
  "revokedRequiredVersion": "1.1.18"
}
```

| 字段 | 类型 | 语义 |
|---|---|---|
| `revokeRequiredUpdate` | 严格布尔 | 仅 `true` 表示明确撤销；缺失、`false`、字符串、数字或 `null` 都不是撤销。 |
| `revokedRequiredVersion` | 非空版本字符串 | 要撤销的本地门禁目标版本；必须与本地 `requiredVersion` 完全一致。 |

客户端仅在以下条件全部满足时清除 `RequiredUpdateRecord` 并移除根级门禁：

```text
revokeRequiredUpdate == true
&& revokedRequiredVersion == local.requiredVersion
&& 本次响应不再构成强制更新
```

“本次响应不再构成强制更新”要求 `forceUpdate != true`，且本地版本不低于本次响应的 `minSupportedVersion`。因此即使一个响应错误地同时携带撤销字段与新的强更，客户端也会保留/覆盖为新的门禁；旧缓存或普通 `forceUpdate=false` 无法误解锁较新的门禁。目标版本不匹配、字段缺失/非法、网络失败、离线、下载/安装失败均继续保留。若后端永远保持现状且不返回这两个字段，App 不会解除已生效强更，仍按粘性策略运行。

#### 实施与测试计划

1. **客户端兼容实现（已完成）**：`AppVersion` 解析可选撤销字段；旧响应缺字段安全降级为“不撤销”。协调器在启动后成功检查、前台刷新和自动检查中，按精确版本匹配规则解除门禁。
2. **Flutter 测试（已完成）**：覆盖显式撤销成功、目标不匹配不撤销、撤销标记缺失/`false` 不撤销、响应仍是强更/低于最低版本时不得撤销，以及仓储字段映射。
3. **真机 Debug mock**：使用本地模拟接口先下发 `forceUpdate=true` 建立门禁，再重启 mock 服务并返回匹配的显式撤销字段，回到前台后确认门禁解除。
4. **后端升级（可选）**：当前后端无需同步发版；准备支持撤销时才增加上述两个可选字段。建议后续再增加单调策略版本和签名，防止 CDN 旧缓存或乱序响应。

本地持久化解决的是“已收到强制策略后断网重启”的绕过，不能防止清应用数据、降级安装旧包、使用从未收到策略的旧客户端或篡改本地存储。若业务以后需要覆盖这些情形，再采用下一节的服务端最低版本校验。

### 5. 服务端最低版本校验（第二阶段，可选）

有三种处理范围：

| 方案 | 服务端改动 | 防护范围 | 适用结论 |
|---|---|---|---|
| A. 仅检查更新接口 + 客户端持久化 | 无核心业务接口改动 | 已收到强制策略的设备不能靠断网绕过；清数据/从未检查过仍可绕过 | **本期推荐**，最简单且满足当前目标。 |
| B. 登录后核心接口拦截 | 网关或核心业务接口读取 `X-App-Version`、`X-Platform` | 低版本无法继续使用线上核心功能 | 需要更强约束时采用。 |
| C. 全局网关拦截 | 网关统一版本校验与白名单 | 对线上 API 防护最完整 | 改造与联调成本最高，适合安全/合规强制场景。 |

方案 B/C 中，后端按 `minSupportedVersion` 判断低版本，返回一个稳定的业务错误码；HTTP 状态码、错误码名称和响应体本期无需预先指定，等决定实施 B/C 时再按现有服务端错误码规范统一定义。客户端拦截器识别该错误码后激活 `ForceUpdateGate`。

若采用 B/C，至少应放行检查更新、更新下载/商店地址和客服/帮助接口；登录是否放行由产品决定。因为本期选择 A，所以暂不新增业务错误码、请求头或接口白名单。

## 实施顺序

1. **落地已确认接口合同**：读取 `forceUpdate`、`hasUpdate` 和新增的 `minSupportedVersion`；请求只传 `platform`（`ios`/`android`）与 `version`。
2. **补齐数据层与测试（已完成）**：扩展 `AppVersion`、Repository 映射和版本比较；覆盖字段缺失、`true/false`、最低版本触发、build number、非法版本及旧响应兼容。
  - AppVersion 增加 hasUpdate、isForceUpdate、minSupportedVersion；
  - Repository 严格解析 hasUpdate、forceUpdate，兼容暂未下发的 minSupportedVersion；
  - 以服务端 hasUpdate 为主判定，并保留本地版本比较用于诊断；
  - 增加 Repository/模型测试：可选更新、强制更新、最低版本、字段缺失与类型异常。
3. **实现根级门禁与持久化（已完成）**：新增强制更新状态、`RequiredUpdateRecord` 和 `ForceUpdateGate`，与普通更新弹窗分离；处理返回键、遮罩、离线重启、下载、安装权限、失败和前后台恢复。
4. **按需接入服务端拦截**：若后续需要防清数据/旧客户端绕过，再选择方案 B 或 C，统一错误码并完成网关/客户端联调。
5. **发布与观测**：先以可选更新或小范围 `forceUpdate` 灰度验证；记录检查结果、门禁展示、下载开始/完成/失败、安装拉起和升级后解除门禁（不得记录完整下载 URL 或个人信息）。

## 验收与测试清单

- 可选更新仍可取消或关闭，行为与现状一致。
- `forceUpdate=true` 时无法通过按钮、遮罩、系统返回或手势回到业务页面。
- 已收到强制策略后杀掉 App、重启并断网：仍从持久化记录恢复门禁，不能进入业务；网络失败、登出、取消下载均不得清除记录。
- 仅安装版本达到目标版本，或满足 4.1 的“`revokeRequiredUpdate=true` 且 `revokedRequiredVersion` 精确匹配”规则时，才清除持久化记录并解除门禁；普通 `forceUpdate=false`、字段缺失或非法不得解除。
- `minSupportedVersion` 高于本地版本时，即使显式标记异常，也按合同进入强制门禁。
- Android：下载、断网失败重试、通知权限拒绝、未知来源安装权限拒绝、安装器取消、安装成功后重启，均有确定状态。
- iOS：能正确跳转 App Store；返回 App 后会再次核验版本，未升级不能进入业务。
- 若后续启用方案 B/C：服务端返回最低版本错误码时，客户端进入门禁；检查更新和恢复白名单可正常工作。
- 自动检查与手动检查并发时只保留一个门禁/下载任务；用户切换登录态或登出后清理旧会话的更新状态。
- 为 Repository、Coordinator、门禁 Widget 和 Android 下载服务补单元/组件测试；补一条 Patrol 真机流程验证返回键不可绕过。

## 真机本地模拟更新接口

本地测试无需修改生产 API 基地址。先在电脑启动模拟服务（默认监听局域网）：

```bash
bash scripts/update_mock_server.sh \
  --latest-version 99.0.0 \
  --force-update true
```

再以开发机环回地址启动 Debug 包。`omao.sh` 会自动执行 `adb reverse`，将手机的同端口转发到开发机；这尤其适用于 WSL2，无需使用 WSL 或局域网 IP：

```bash
bash scripts/omao.sh run \
  --update-check-url http://127.0.0.1:8787/app/check-update
```

`--update-check-url` 仅向 Debug 构建传入 `OMAO_UPDATE_CHECK_URL` 和启用开关，才覆盖 `/app/check-update`；登录和其他业务 API 继续使用既有 staging 服务。Release/Profile 包即使误传 URL 也强制使用生产相对路径。地址为 `127.0.0.1` 或 `localhost` 时，脚本自动建立 Android `adb reverse`；也可以通过环境变量传入同名地址。未传入该参数或环境变量时，客户端保持生产相对路径 `/app/check-update`。

模拟服务默认返回 `hasUpdate=true`、`forceUpdate=true`，可用 `--has-update false`、`--force-update false`、`--min-supported-version`、`--download-url`、`--app-store-url` 和 `--changelog` 切换场景。验证撤销时，先以默认强更响应进入门禁，再重启服务返回：

```bash
bash scripts/update_mock_server.sh \
  --has-update false \
  --force-update false \
  --revoke-required-update true \
  --revoked-required-version 1.1.18
```

其中 `1.1.18` 必须与本地门禁显示的目标版本一致；App 回到前台后会刷新检查并解除门禁。`/healthz` 可用于确认电脑服务已启动。

## 需要产品与后端确认的事项

1. 新增 `minSupportedVersion` 的后端版本和上线时间。
2. Android APK 是否始终使用与已安装 App 相同的签名。
3. 当用户无法联网、安装权限被禁或存储空间不足时，客服与恢复路径是什么。
4. 后端何时开始按需返回 `revokeRequiredUpdate` 与 `revokedRequiredVersion`；未返回时客户端保持粘性强更。
