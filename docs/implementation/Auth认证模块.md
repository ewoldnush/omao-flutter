# Auth（认证）模块实现说明

> 本文基于 `lib/features/auth/` 的当前实现整理。认证模块负责手机号登录、注册、密码与验证码流程、实名校验，以及账户会话的初始化和安全退出。

## 1. 职责与分层

认证模块不只是“拿到 token”：`AuthNotifier` 是应用账户会话的统一入口，负责将鉴权结果与用户存储、播放、设备输出和路由状态衔接起来。

| 层 | 主要内容 | 职责 |
|---|---|---|
| `domain/` | `User`、`VerificationResult`、`VerificationStatus`、`AuthException`、`AuthRepository` | 认证数据、错误语义和仓储契约 |
| `data/` | `AuthRepositoryImpl` | 调用 API、解析兼容响应、持久化登录凭据和映射服务端错误 |
| `application/` | `AuthNotifier`、`VerificationGuard` | 串行化账户转换、生命周期、实名拦截和安全操作范围 |
| `presentation/` | 登录、密码登录、注册、验证码、设置/忘记密码、启动页和认证对话框 | 表单、倒计时、反馈和流程导航 |

```text
登录 / 注册 / 启动恢复
       │
       ▼
AuthRepositoryImpl ──► ApiClient + TokenStorage
       │
       ▼
AuthNotifier（认证状态 + 串行账户转换）
       ├── UserStorageNotifier：打开当前用户目录与数据库
       ├── SessionLifecycle：建立新的 session generation / storage epoch
       ├── Player / Signal / Device control：开启会话能力
       └── GoRouter：从认证页进入首页
```

## 2. 页面、路由与用户流程

| 路由 | 页面 | 流程作用 |
|---|---|---|
| `/startup` | `StartupScreen` | 等待 Unity 初始化及认证状态恢复后，进入首页或登录页 |
| `/login` | `LoginScreen` | 手机号验证码登录入口，亦可前往密码登录/注册 |
| `/password-login` | `PasswordLoginScreen` | 手机号密码登录入口 |
| `/register` | `RegisterScreen` | 获取注册验证码，再进入设置密码 |
| `/verification-code` | `VerificationCodeScreen` | 复用登录、注册、忘记密码三种验证码校验流程 |
| `/setup-password` | `SetupPasswordScreen` | 注册后设置密码；验证码登录后可补设密码 |
| `/forgot-password` | `ForgotPasswordScreen` | 输入手机号和新密码，再以验证码确认重置 |

GoRouter 在 `authNotifierProvider` 完成加载前不重定向。未登录访问非公开页会跳转 `/login`；登录成功后访问认证流程页面会跳转 `/`。公开页面为启动、登录、密码登录、注册、验证码、设置/忘记密码及用户协议/隐私政策。

只在 Debug 且显式传入 `OMAO_DEBUG_BYPASS_AUTH` 或 `OMAO_DEBUG_ROUTE` 时才可跳过认证守卫；正式构建不能使用此路径。

### 2.1 登录、注册与密码流程

```text
验证码登录：输入手机号 → 发送登录码 → 输入验证码 → loginWithCode → 首页
密码登录：输入手机号与密码 → loginWithPassword → 首页
注册：输入手机号 → 发送注册码 → 输入验证码 → 设置密码 → registerOnly → finalizeRegistration → 首页
忘记密码：输入手机号与新密码 → 发送找回码 → 验证码确认 → forgotPwd → 密码登录页
```

- `VerificationCodeScreen` 根据 `VerificationCodeFlow` 分流为 login、register 或 forgot-password，并管理 56 秒的重新发送倒计时。
- 登录/注册验证码由 `AuthNotifier.sendVerificationCode` 调用 Repository；忘记密码的发送与重置由页面通过 `ApiClient` 调用专用 endpoint，并使用 `AuthInterceptor.withoutCredentials()`，避免携带已有登录账号的 token。
- 注册时允许暂不传密码；Repository 将此状态映射为 `needsPasswordSetup`。多步骤注册先用 `registerOnly` 完成鉴权和会话准备，待注册流程结束后由 `finalizeRegistration` 写入全局认证状态，以避免过早触发路由跳转。
- `setupPassword` 是已登录的账户安全操作，成功后会在本地将 `needsPasswordSetup` 设为 `false`。

## 3. Repository、协议兼容与错误映射

`AuthRepositoryImpl` 使用 `ApiClient` 调用 `/auth/v2` 登录/注册接口、密码设置、验证码接口、`/auth/getCurrentUserInfo`、`/auth/logout` 和 `/userAccounts/realNameVerify`。常规 POST 会在请求上标记客户端风险元数据，并将业务成功码 `200` 与 `0` 视为成功。

用户响应解析兼容后端字段差异：

- token 依次识别 `token`、`accessToken`、`tokenValue`、`satoken`；
- 用户 ID 优先 `userId`、`loginId`，最后才是 `id`；
- 昵称兼容 `userName`、`username`、`nickName`、`nickname`、`name`，也会在嵌套的 userInfo/account/profile 中查找；
- `residentStatus`：`1` 为已认证，`2` 为未成年，其他为未认证。

登录和注册成功后会保存 token 与当前用户 ID。注册额外要求服务端必须返回非空 token 和用户 ID，否则作为认证异常失败。启动恢复时，若当前用户接口成功则刷新完整用户；短暂网络失败时可用本地 token + 用户 ID 构造最小用户以保持登录态；401 则返回空用户，由上层进入会话退出流程。

服务端的常见错误码会映射为 `AuthException`：未注册、已注册、手机号/验证码/密码错误、密码不一致、账号锁定、发送过频、需要设置密码和网络错误。UI 通过 `displayMessage` 展示限流、错误次数和锁定剩余时间等可读提示，而不直接展示底层错误。

## 4. 认证状态与会话生命周期

`AuthNotifier` 是 keep-alive 的 `AsyncNotifier<User?>`。其 `_transitionTail` 将登录、注册、恢复、刷新、登出、强退和账号注销串行化，防止旧退出任务与新登录交错写入凭据或用户数据。

### 4.1 启动恢复与认证成功

初始化调用 `getCurrentUser`，成功取得有效用户后切换到对应 `UserStorageService`，再调用 `_activateNewSession`：

1. 若当前没有活跃会话，`SessionLifecycle.beginSession` 使用当前 userId 和 `storageEpoch` 建立新 generation；
2. 重置 `AuthInterceptor` 的同 generation 强退去重标记；
3. 开启后台设备控制和播放器会话能力；设备输出仅在 Feature 为 exact target 取得 Device grant 后启用。

登录/注册成功也走同一逻辑。若新用户与当前 active user 不同，会先以 `accountSwitch` 终止旧会话，再打开新用户存储。Feature 的异步代码应依赖 session lease 或 storage epoch，不能假定认证状态在 await 前后不变。

### 4.2 刷新用户与实名状态

`refreshCurrentUser` 可从服务器刷新账号资料。普通 UI 刷新默认会保护“刚在本地认证成功、但服务端读回暂时仍未认证”的短暂陈旧结果；安全敏感入口可传 `preserveVerifiedOnStaleResponse: false`，严格以服务器状态为准。

刷新返回空用户且当前 session 仍存在时，会将其作为认证退出处理，而不是仅清空 UI 状态。

## 5. 实名认证守卫

`VerificationGuard.check(context, ref)` 是业务页面使用的统一入口：

```text
已有 verified 本地状态 ──► 直接放行（除非 forceRemoteCheck）
          │
          ▼
刷新当前用户 ──► 已认证：放行
          │
          ├── 未成年：显示提示，拒绝
          └── 未认证：确认提示 → 姓名/身份证输入 → verifyIdentity → 显示结果
```

`forceRemoteCheck` 适用于安全敏感功能；它即便本地为 verified 也会请求服务器。`verifyIdentity` 使用绑定当前 session 的凭据发出 JSON body 请求，并对服务端结果映射为 verified、underage、failed 或 unverified。认证成功会立即更新本地 `User` 为 verified，使下游功能生效，并异步刷新服务端资料；未成年状态同样会写回本地状态。

实名认证 API 的非 200 业务码并不按一般认证异常抛出，因为这些码需要保留“身份不符/未成年/重新认证成功”等结果语义供 UI 展示。

## 6. 登出、强退与账号注销

所有退出路径都由 `SessionShutdownCoordinator` 先关闭本地 session 参与者：包括 BLE 输出和音频播放。随后才清理播放队列、用户存储和 token，保证等待网络或文件 I/O 时设备不会继续输出。

| 入口 | 特点 | 清理结果 |
|---|---|---|
| `logout(purgeLocalData: false)` | 用户主动退出 | 尝试后端 logout，关闭当前用户存储，比较后清 token；默认保留用户本地目录 |
| `logout(purgeLocalData: true)` | 主动退出并要求清数据 | 同上，并删除已捕获用户的本地根目录 |
| `forceLogout` | 401 / 1020 或刷新无用户 | 立即把 UI 切至匿名态，不调用后端 logout；后台完成范围清理 |
| `deactivateAccount` | 账号注销 | 使用已捕获凭据完成注销提交，之后强制删除对应用户目录、尝试 server logout，并清凭据 |

清理不是按“当时的当前用户”执行。开始退出时会先捕获 `TokenClearTarget` 与 `UserStorageClearTarget`（含用户、token、存储 epoch/目录）；后续仅在仍匹配时清理。这样 A 用户的延迟 401/登出任务不会删掉中途登录的 B 用户凭据或存储。后端 logout 为 best effort，失败也不能阻塞进入匿名态。

`forceLogout` 还会先关闭所有根导航弹窗，避免残留 modal 阻塞路由回登录页。网络层的 `AuthInterceptor` 只会对当前 generation 的 401/1020 请求触发一次强退，具体凭据删除仍由此模块统一拥有。

## 7. 账户安全操作范围

修改密码、实名、注销等敏感操作应使用 `AuthNotifier.runAccountSecurityOperation`。它在 auth transition 队列中捕获当前 `SessionLease`、token target，必要时还捕获 storage target，并生成 `AccountSecurityOperationScope`。

- 受保护请求必须使用 `scope.capturedRequest()`，使 `AuthInterceptor` 绑定当时的凭据而非晚些时候的环境 token。
- 调用方完成自己的异步工作后应执行 `scope.throwIfInvalid()`；若 session 已变化则失败关闭，不继续发布结果。
- 注销允许在终止已开始后发送已捕获的注销请求，但仍不允许使用其他会话的凭据。

不要在页面或 Repository 中自行读取“当前 token”来实现账户安全操作，也不要绕过 AuthNotifier 直接清理 token/用户目录。

## 8. 维护要点与测试

1. 新增认证接口时，明确它是公开请求还是已登录请求；公开恢复流程必须使用 `withoutCredentials`。
2. 认证成功后只能通过 `AuthNotifier` 进入用户存储和 session 激活流程，避免遗漏播放器/BLE 访问门控。
3. 新增会话退出参与者时，接入 `sessionShutdownCoordinatorProvider`；不得在用户已退出时保留后台输出、播放或写入任务。
4. 需保护的账户操作使用 `runAccountSecurityOperation` 和 captured request；不要在 await 后依赖环境中的 token 或当前用户。
5. 修改用户解析或服务端错误映射时，保持 token、用户 ID、昵称和 `residentStatus` 的兼容字段，并补充 Repository 测试。
6. 认证状态变化会驱动路由。多步骤注册若不能立即跳首页，应采用 `registerOnly`，最后再 `finalizeRegistration`。
7. 相关测试位于 `test/features/auth/{application,data,presentation}/`，覆盖认证状态转换、实名守卫、协议解析/错误映射和核心表单流程。

## 9. 关键代码导航

| 主题 | 入口 |
|---|---|
| 认证状态、会话建立与退出 | `application/providers/auth_providers.dart` |
| 实名守卫 | `application/services/verification_guard.dart` |
| API 实现、响应兼容和错误映射 | `data/auth_repository_impl.dart` |
| 领域模型与契约 | `domain/models/`、`domain/repositories/auth_repository.dart` |
| 认证页面与验证码流程 | `presentation/screens/` |
| 路由守卫 | `core/router/app_router.dart` |
| 凭据、用户存储与网络鉴权 | `core/storage/token_storage.dart`、`core/storage/user_storage_service.dart`、`core/network/interceptors/auth_interceptor.dart` |
