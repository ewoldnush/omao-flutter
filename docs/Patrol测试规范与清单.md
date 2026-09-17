# Patrol 测试用例清单

本文档记录**Patrol自动化测试**

- 锚点（`Semantics.identifier`）命名约定见 [UI组件与无障碍约定.md](./UI组件与无障碍约定.md) §11

<br>
<br>

## 一、测试规范

### 1.1 命名规范

每条 Patrol 用例都使用稳定 case ID，格式为：

```text
<主域>(.<子域>){0..n}.<两位序号>
```

- **主域**：第一个片段，表示产品模块或测试类别，例如 `smoke`、`homepage`、`mine`、`messages`、`controller`、`resonance`
- **子域**：零个或多个片段，从宽到窄描述页面、能力或对象；全部使用小写英文和数字，不使用空格、连字符或下划线。例如 `resonance.play`、`resonance.audio.collection`、`controller.waveformeditor.editor`
- **命名规则**：按照文档标题，根据测试所属范围，每个用例命名前缀应匹配文档标题中的前缀
- **序号**：最后一个片段，固定两位十进制数，从 `01` 开始；它只在完整的“主域 + 子域”前缀内编号。例如 `resonance.play.01` 与 `resonance.basic.01` 可以同时存在

<br>

当前命名示例：

| 层级 | 示例 | 含义 |
|---|---|---|
| 无子域 | `messages.01` | 消息模块的第 1 条用例。 |
| 一层子域 | `homepage.tab.02`、`mine.basic.04` | 对应页面/能力下的第 N 条用例。 |
| 两层及以上子域 | `resonance.play.07`、`resonance.audio.collection.03`、`controller.waveformeditor.editor.01` | 逐层缩小到明确的业务对象或操作域。 |


<br>

### 1.2 状态口径

| 标记 | 含义 |
|---|---|
| ✅ | 已实现，且当前已有普通测试文件直接验证并通过 |
| 🟡 | 已有部分覆盖，但关键分支、持久化或可观察结果仍缺失 |
| ❌ | 测试已实现但当前失败，已确认是生产缺陷，保留至修复后转为通过 |
| ⬜ | 待建立测试 |
| ⏸️ | 明确不纳入普通测试；需人工、硬件在环或 Unity 内部测试 |


<br>
<br>


### 1.3 测试编写约定

新增测试优先复用以下工具，避免重复创建资源或遗漏释放：

| 工具 | 入口文件 | 使用场景 | 清理方式 |
|---|---|---|---|
| `PatrolTestContext.startHome/startLogin/startRegister` | `patrol_test/support/runtime/patrol_test_context.dart` | 需要启动真实 App 的业务 flow；主页、登录、注册分别选对应入口。 | context 在 `addTearDown` 中统一销毁 `ProviderContainer`，并按反序执行用例注册的清理动作。 |
| `PatrolOverrides` | `patrol_test/support/runtime/patrol_overrides.dart` | 替换认证、HTTP、个人中心等不可控外部边界。 | 只在当前 `ProviderContainer` 生效，随 context 一起释放；替身自身的调用记录在用例内断言。 |
| 域 Seed（`data/seeds/`） | `patrol_test/support/data/seeds/` | 预置消息、共振、控制器等真实本地数据库状态。 | 使用该域 Seed 提供的 `clear/seed/readback`；清理动作注册到 context，不能依赖上一条用例残留。 |
| `FixtureScenario` / `FixtureStore` / 领域 fixture scenario | `test_support/fixtures/fixture_protocol.dart`<br>`patrol_test/support/fixture_store.dart`<br>`patrol_test/support/*_fixture_scenarios.dart` | 验证真实媒体元数据、编解码、字幕解析等无法由动态素材替代的链路。 | `FixtureStore` 缓存可复用；复制到测试用户 imports 和写库的资源由场景层通过 context 清理。 |
| `SemanticsIds` 与 `PatrolExtensions` | `patrol_test/support/semantics_ids.dart`<br>`patrol_test/support/patrol_extensions.dart` | 定位控件、等待可见/可用/选中状态、执行简单点击或滚动。 | 不需要额外清理；新增锚点必须有对应 semantics 覆盖。 |
| Page Action（如 `ResonanceActions`）与 `FailureSnapshot` | `patrol_test/support/ui/`<br>`patrol_test/support/diagnostics/failure_snapshot.dart` | 同一复杂页面操作、播放等待或失败诊断在多个 flow 中重复出现时。 | 操作层不持久化业务状态；失败时输出统一快照，便于从日志定位问题。 |


新增或迁移测试应遵守以下约定：

- 新增 Patrol 用例前，先选能表达**用户可见业务能力**的主域和子域，不把文件名、Widget 名、实现类名、测试 tier、入口 route、fixture profile 或状态（如 `todo`、`fix`）编码进 case ID。
- 在本清单登记 case ID、前置数据、fixture 场景/槽（如适用）和运行 tier，填写规则见 **`1.4 本文档填写约定`**。
- 同一前缀下新增序号时使用尚未占用的下一个序号；不要为填补历史空号而重编号，已有 ID 是清单、fixture 场景、运行归档和失败日志的稳定索引。
- 启动、会话、文件回收、profile 下载和失败快照应调用公用工具，不应由用例自行实现。
- 新增用例时，同时维护 `scripts/patrol_case_matrix.json`：为它声明 route、tier、fixture、device、`targets`（该 rule 所在的 Dart 测试入口），并在重新构建后将 `PatrolGeneratedTests` 的**精确原生方法名**登记到 `rules[].methods`。不得用测试文件前缀、宽泛 pattern 或 `PATROL_ONLY` 代替登记；脚本会在执行前拒绝任何未登记方法。`PATROL_ONLY` 只用于已登记集合内临时缩小范围，并据此缩小本轮构建入口。
- flow 默认从 `PatrolTestContext` 启动；只有最小宿主/启动冒烟可以直接使用 `PatrolAppLauncher`。不要在 flow 内自行创建裸 `ProviderContainer`、手写 teardown 或假定已有活动会话。
- 新增语义锚点时，同时更新 `SemanticsIds` 与对应 semantics 用例。等待状态优先使用 `PatrolExtensions` 或 Page Action，不用固定时长 `pump`/`delay` 代替可观察条件。
- 前置数据优先使用域 Seed，外部副作用优先使用命名 `PatrolOverrides`。替身只替换 HTTP、认证、BLE、文件选择器等不可控边界；页面、路由、本地数据库和文件复制尽量保持真实实现。
- 用例断言用户可见结果、播放器状态或真实持久化结果；不要为了通过测试直接断言私有实现细节。场景层可以写库缩短前置，但不能取代 UI/业务结果断言。
- 新增真实 fixture **测试能力**时，先注册 `FixtureSlot`、`FixtureScenario`、场景层和协议单测，再运行 `dart run tool/generate_fixture_protocol.dart` 与 `dart run tool/generate_patrol_fixture_slots.dart`。前者更新协议文档，后者从 Dart 注册表生成 case → 必需槽映射；不得手改 `scripts/patrol_fixture_slots.json`。只有真实文件准备好后，数据维护者才修改 profile 的 `path`、`sha256`、`expected`；flow 只引用 `FixtureScenario`/槽，不写 URL、文件名或 SHA。数据槽仍按测试最小输入单元命名，不能以 profile 文件名命名。
- 每次新增外部替身，说明它替换的生产边界、保留的真实链路，以及用例如何验证替身收到的输入；每次新增会话保护的播放器、字幕或控制器测试，必须使用相应 context 建立和回收会话。
- 失败信息优先复用 `FailureSnapshot`；当同一页面的等待、错误读取或滚动逻辑重复出现时，再抽取 Page Action，避免为单次简单点击过度封装。
- 所有写库/写文件/激活播放器的场景必须有明确的用例级清理与活动会话，不能依赖上一条用例残留状态。
- 执行时优先以 `PATROL_ROUTE`、`PATROL_TIERS`、`PATROL_FIXTURE` 和 `PATROL_DEVICE` 选择已登记集合；fixture 用例会按本轮选中的 case 自动收集必需槽并 preflight。失败归档从 `build/patrol-logs/run-*/run-metadata.json` 的 `artifacts.failuresBySpec[spec]` 查找该 spec 对应的 case ID、instrumentation、logcat 和截图，不按文件名推断归属。
- 提交涉及 fixture 协议的改动前，运行 `dart run tool/generate_fixture_protocol.dart --check`；`patrol_test.sh` 会在执行前自动运行 `dart run tool/generate_patrol_fixture_slots.dart` 生成脚本侧映射，开发者无需手改或提交该 JSON。涉及执行矩阵或脚本时，至少运行 `bash -n scripts/patrol_test.sh`，并用当前构建生成的方法清单校验 matrix 覆盖。涉及 Dart 测试支持代码时，运行相应 `flutter analyze` / `flutter test`。
- `patrolTest` 的人类可读标题可以写完整行为描述；case ID 仍以本规范为准，并在清单、fixture 注册表和运行 metadata 中保持一致。

使用脚本时，`PATROL_ONLY` 匹配的是 Patrol 生成后的原生测试方法名，点分 case ID 通常会被转换为下划线。因此用 `PATROL_ONLY` 分组时使用对应前缀的下划线形式，例如 `resonance_play`；不要为了迁就 `PATROL_ONLY` 改写 case ID。脚本会先用该筛选从运行矩阵反查需要编译的 Dart 入口，再在安装后的原生方法集合上做一次同样的最终筛选。

### 1.4 本文档填写约定

- 同文件的测试用例在本文档同表格中尽量放到一起（不同表格的根据情况放，不必硬放到一个表格中），除首行外，其他的文件都简写“同上”。
- 本清单中 [所需数据] 一栏填需要的外部fixture数据情况，如非 fixture 测试，一律单填“无”。
- 保持一行对应一个identifier，能够稳定从测试用例索引到文档及从文档索引到用例。

<br>
<br>

### 测试架构说明

```text
flows/ 与 semantics/ 用例
        │  只编排行为，并断言用户可见结果
        ▼
业务场景 Scenario ────────── UI Page Action / Assertion
准备数据、fixture 与领域关联       操作页面、等待状态、断言可见结果
        │                           │
        └─────────────┬─────────────┘
                      ▼
测试运行时 TestContext
        │  会话、ProviderContainer、测试用户、资源回收、运行元数据
        ├───────────────┬─────────────────┬─────────────────┐
        ▼               ▼                 ▼                 ▼
启动与会话          数据与替身        fixture 与文件       UI 语义与诊断
AppLauncher         Seed / Fake        FixtureStore         SemanticsIds
SessionSetup        DB Reset           MediaFixtures        PatrolExtensions
ProviderOverrides   Import sandbox     Fixture scenarios    Failure snapshot
        │               │                 │                 │
        └───────────────┴─────────────────┴─────────────────┘
                                ▼
                     真实 App、真实本地库、受控原生能力
```

分层约束如下：

| 层 | 职责 | 可以依赖 | 不应承担 |
|---|---|---|---|
| 用例层 | 编排行为、断言用户可见结果 | 场景层、UI 操作与断言层 | 直接写 Drift、构造 HTTP 替身、拼文件路径。 |
| 场景层 | 表达业务准备动作，如“准备可播放音频”“准备已读消息” | 运行时、数据层、fixture 层 | 具体 UI 点击路径、跨业务域的全局启动策略。 |
| 运行时层 | 启动 App、创建活动会话、注入 overrides、资源回收 | App 与 Provider | 具体业务测试数据。 |
| 数据与替身层 | 可重复预置/清理本地数据；替换外部边界 | Repository、DAO、Provider | 断言页面布局。 |
| fixture 层 | 拉取、校验、缓存、导入真实外部素材 | fixture 协议、文件系统 | 绑定某个 UI 用例的点击步骤。 |
| UI 操作与断言层 | 语义 ID、等待、点击、滚动与可见结果断言 | Patrol、Flutter test、运行时诊断入口 | 业务数据初始化、素材准备。 |
| 诊断（横切） | 在复杂操作或等待失败时补充 case、路由、领域状态、fixture 元数据与可见错误 | 运行时、数据、fixture、UI 层的只读状态 | 改变测试业务状态或替代原始断言。 |

目录架构按职责划分如下。它描述稳定的逻辑边界，而非要求为了对齐树形移动每个
历史兼容文件：

```text
patrol_test/
  smoke/                  # Patrol 宿主、原生通道和关键入口的最小验证
  semantics/              # 页面锚点、可达性和基础交互回归
  flows/                  # 跨页面、写库、导入、播放等完整用户流程
  support/
    runtime/              # 单用例会话、容器、启动、命名 override、资源回收
    data/
      seeds/              # 各业务域的 clear / seed / readback
      fakes/              # 认证、API、BLE、文件选择等不可控边界替身
    fixtures/             # Patrol 侧的下载、复制 imports、领域素材准备与关联
    ui/                   # Page Action：复杂等待、滚动、选择与稳定交互
    diagnostics/          # 失败快照及 Patrol 侧的诊断组装
    # 根目录的语义 ID、Patrol 扩展、启动器和兼容导出属于公共支持入口

test_support/
  fixtures/               # 不依赖 Patrol 的纯 fixture 协议：profile、slot、scenario、parser

test/                      # 普通 Widget / 单元 / 服务测试；可消费 test_support/fixtures

scripts/                   # 开发机与 CI 编排：fixture 服务、preflight、矩阵筛选、Patrol 执行、归档

tool/                      # 从 Dart 注册表生成和校验脚本侧所需的协议派生产物
```

依赖方向必须保持为：`flows/`、`semantics/`、`smoke/` → `support/`；Patrol 的
fixture 场景层 → 顶层 `test_support/fixtures/` 纯协议层。普通 `test/` 与
`patrol_test/` 是并列消费者；Patrol 不得依赖 `test/` 下的实现。`scripts/` 和
`tool/` 只运行在开发机/CI，不会编译进 Patrol 测试 APK。

<br>
<br>

---

## 二、环境冒烟 `smoke`

覆盖 Patrol 握手、测试宿主、文本查找、语义
identifier 查找，以及真实 App 的主页/登录页两个关键入口。注册页属于业务长路径，不重复放入
环境冒烟；真实 App 的两条断言继续使用 `tab.home`、`auth.login.send-code` 这类被测页面真实锚点。

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| Patrol 最小宿主 | 挂一个最小 `MaterialApp`，不加载 OMAO | `smoke.setup.01` | ✅ | 无 | Patrol 与设备握手成功，最小 ready 文本出现 | `example_test.dart` |
| Patrol 原生通道与文本查找 | 挂最小 Widget，用文本查找器定位 | `smoke.harness.01` | ✅ | 无 | 能通过 Patrol finder 找到 ready 文本 | `smoke/harness_smoke_test.dart` |
| Semantics identifier 查找 | 手搓一个 identifier 为 `smoke.harness.semantics-target` 的 `Semantics` 节点并查找 | `smoke.harness.02` | ✅ | 无 | `bySemanticsIdentifier` 能解析 `smoke.harness.semantics-target` | 同上 |
| 真实 App 主页入口 | 启动真实 App（bypass 登录 + 直进主页） | `smoke.app.01` | ✅ | 无 | 底部 Tab `tab.home` 出现 | `smoke/app_launch_smoke_test.dart` |
| 真实 App 登录入口 | 启动真实 App（入口为登录页） | `smoke.app.02` | ✅ | 无 | 登录页 `auth.login.send-code` 出现 | 同上 |

---

<br>
<br>

## 三、登录页

**需要 `PATROL_ROUTE=login` 构建。**


<br>
<br>

## 四、主页

### 4.1 底部 Tab `homepage.tab`


| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 底部 Tab 切换 | 断言 `tab.home` / `tab.message` / `tab.profile` 存在；依次点击消息、我的，再切回主页 | `homepage.tab.01` | ✅ | 无 | 初始 `tab.home.selected=true`；点击后消息/我的的 `selected` 正确流转；最后主页 Tab 恢复选中 | `semantics/home_tab_semantics_test.dart` |
| 主页菜单入口 | 断言主页「共振」和「控制器」两个入口存在 | `homepage.tab.02` | ✅ | 无 | `home.menu.resonance`、`home.menu.controller` 均可见 | 同上 |

---

<br>
<br>

### 4.2 个人中心 `mine.basic`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 个人中心菜单入口 | 进入「我的」，检查「账号与安全」「建议反馈」入口 | `mine.basic.01` | ✅ | 无 | 两个入口均可见 | `semantics/profile_semantics_test.dart` |
| 暗色模式开关 | 记录当前状态，点击一次，再点击恢复 | `mine.basic.02` | ✅ | 无 | `checked` 翻转后恢复原值，不污染后续用例 | 同上 |
| 建议反馈 | 进入反馈页并输入占位文本 | `mine.basic.03` | ✅ | 无 | 输入框可输入，提交按钮可见；不实际提交 | 同上 |
| 设备验证&激活 | 打开弹窗，检查空输入时确认不可用；输入设备码后分别验证取消与确认 | `mine.basic.04` | ✅ | 无 | 弹窗出现；输入后确认可用；取消关闭弹窗；确认调用激活并展示结果弹窗 | 同上 |
| 联系我们 | 进入联系我们页面，检查小红书和企业微信二维码内容 | `mine.basic.05` | ✅ | 无 | 页面可进入，两个二维码卡片均可见 | 同上 |
| 用户协议 / 隐私政策 | 分别进入两个页面，连续上滑至内容底部 | `mine.basic.06` | ✅ | 无 | 两个页面均可进入，滚动容器能够到达最大滚动位置 | 同上 |
| App 信息和备案信息 | 进入备案信息页，检查 ICP 备案号并点击备案链接 | `mine.basic.07` | ✅ | 无 | 页面可进入，备案号可见且链接可触发 | 同上 |
| 版本信息&检查更新 | 点击检查更新，使用固定版本 Provider 验证检查链路完成 | `mine.basic.08` | ✅ | 无 | 点击后不崩溃，版本检查流程完成并仍停留在个人中心 | 同上 |

---

<br>
<br>

### 4.3 消息页 `messages`

消息测试数据由 `MessageSeed` **直接写入本地 Drift 库**，不依赖后端；仓库被换成纯本地实现，屏蔽掉必然失败的后台同步。

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 消息列表空状态 | 清空消息表，进入消息 Tab，点击「全部已读」 | `messages.01` | ✅ | 无 | 按钮仍可见，操作幂等且不崩溃 | `semantics/message_semantics_test.dart` |
| 消息列表渲染 | 预置 2 条未读 + 1 条已读，进入消息 Tab | `messages.02` | ✅ | 无 | 每条消息的语义锚点均出现 | 同上 |
| 全部标记已读 | 预置 2 条未读 + 1 条已读，点击「全部已读」 | `messages.03` | ✅ | 无 | 未读数变为 0，消息条目仍保留 | 同上 |
| 消息详情与滚动 | 点击一条消息进入详情，连续上滑至内容底部 | `messages.04` | ✅ | 无 | 详情页可进入，滚动容器可到达最大滚动位置 | 同上 |

---

<br>
<br>


## 五、控制器

控制器状态测试不连接真实蓝牙：未连接态使用本地设备绑定，已连接态使用 Patrol 的 Fake BLE Manager 注入连接状态、设备名称和电量。
因此不会触发扫描、系统蓝牙权限或真实 GATT 连接。

### 5.1：控制器页常规操作 `controller.basic`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 首次连接页 | 不预置设备绑定，从主页进入「控制器」 | `controller.basic.01` | 🟡 | 无 | 展示首次连接页；`controller.first-connection.start` 和返回按钮可见 | `semantics/controller_semantics_test.dart` |
| 已连接控制器页 | 预置设备绑定并注入 Fake BLE Manager，进入「控制器」，再滚动内容到底部 | `controller.basic.02` | 🟡 | 无 | 状态为 `设备已连接`；按钮为 `断开连接`；设备名称、电量和两个强度控件正常渲染且可用；滚动容器可到达最大位置 | 同上 |
| 已绑定但当前断开 | 预置设备绑定但不模拟蓝牙连接，进入「控制器」，再滚动内容到底部 | `controller.basic.03` | ✅ | 无 | 状态为 `设备未连接`；按钮为 `连接`；两个强度控件存在但不可用；滚动容器可到达最大位置 | 同上 |
| 返回主页 | 从控制器页点击返回 | `controller.basic.04` | 🟡 | 无 | 返回主页且 `home.menu.controller` 可见 | 同上 |
| 波形选择 | 在摇摆、震动两栏分别点击另一条波形 | `controller.basic.05` | 🟡 | 无 | 两栏均只能单一选中；选中状态正确，选中项切换为对应动画资源 | 同上 |
| 波形横向分页 | 在摇摆、震动两栏分别向左横向滑动波形区域 | `controller.basic.06` | 🟡 | 无 | 两栏均可切换到下一页，页码指示器选中状态正确 | 同上 |
| 常用波形配置 | 分别点击摇摆、震动栏的常用波形配置按钮，进入配置页后取消返回 | `controller.basic.07` | 🟡 | 无 | 两个配置入口均可用，分别进入对应频道的「配置常用波形」页面 | 同上 |
| 波形选择状态恢复 | 在摇摆、震动两栏分别切到第 2 页并选择一个波形；返回主页后重新进入控制器页 | `controller.basic.08` | 🟡 | 无 | 两栏均恢复到所选波形所在的第 2 页；该波形仍为选中状态 | 同上 |
| 强度选择状态恢复 | 摇摆选「中」、震动选「强」；进入震动常用配置后取消，再退出并重新进入控制器页 | `controller.basic.09` | 🟡 | 无 | 摇摆、震动强度分别仍为「中」「强」 | 同上 |

### 5.2：常用波形配置 `controller.waveformeditor.basic`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 摇摆/震动标签页 | 进入配置页，切换「摇摆波形」与「震动波形」 | `controller.waveformeditor.basic.01` | 🟡 | 无 | 两个标签页均可切换；当前标签选中状态正确，常用波形区域正常渲染 | `semantics/controller_waveform_editor_semantics_test.dart` |
| 常用波形分页 | 在常用波形栏向左滑动，依次查看三页 | `controller.waveformeditor.basic.02` | 🟡 | 无 | 三页分页指示器可切换；每页四个槽位可见，共十二个槽位 | 同上 |
| 波形候选列表 | 在下方官方/自定义波形候选区域连续上滑到底部 | `controller.waveformeditor.basic.03` | 🟡 | 无 | 候选列表可滚动，滚动位置可到达最大滚动位置 | 同上 |
| 新建波形取消 | 点击「新建波形」→ 弹窗点击「取消」 | `controller.waveformeditor.basic.04` | 🟡 | 无 | 新建波形弹窗正常出现并可取消；取消后回到配置页，波形数量和条目未增加 | 同上 |
| 播放波形配置保持 | 控制页摇摆选择第 2 页 index 1、震动选择第 3 页 index 1 的波形并开启强度；分别进入常用配置，尝试移除正在播放的波形、移除其前一项并新增波形后保存 | `controller.waveformeditor.basic.05` | 🟡 | 无 | 两次移除正在播放波形均提示不可操作；保存后摇摆、震动分别仍选中原播放波形，并因前一项移除前移至第 2 / 3 页的 index 0，与保存后的配置一致 | 同上 |

### 5.3：编辑波形 `controller.waveformeditor.editor`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 新建波形名称校验 | 新建波形后先空名称确认，再输入名称、编辑并保存 | `controller.waveformeditor.editor.01` | 🟡 | 无 | 空名称不能进入编辑页；有效名称的波形保存后出现在自定义预设 | `semantics/controller_waveform_editor_flow_semantics_test.dart` |
| 编辑波形名称 | 编辑已有自定义波形，先清空名称保存失败，再改名保存 | `controller.waveformeditor.editor.02` | 🟡 | 无 | 空名称不能覆盖旧波形；有效名称保存后新名称出现、旧名称消失 | 同上 |
| 编辑页分页启停 | 验证第 1 页边界、后续页启用后才能继续、停用后控件不可用 | `controller.waveformeditor.editor.03` | 🟡 | 无 | 最多启用 4 页；未启用页不能编辑、重置、停用或进入下一页 | 同上 |
| 删除波形 | 删除自定义波形并确认 | `controller.waveformeditor.editor.04` | 🟡 | 无 | 返回预设列表，数据库和自定义预设中均不存在该波形 | 同上 |
| 播放中波形保护与新建保持 | 摇摆、震动各播放一个自定义波形；配置页分别点击编辑；再新建、拖动并保存其他波形，取消配置后重进确认 | `controller.waveformeditor.editor.05` | 🟡 | 无 | 两个播放中波形均提示不可编辑；新建波形保存后即使取消常用配置，重新进入仍出现在自定义预设 | 同上 |

---

<br>
<br>

## 六、共鸣页


### 6.1 基础页面 `resonance.basic`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 主页 → 共振页 | 点主页「共振」菜单 → 等排序按钮出现 | `resonance.basic.01` | ✅ | 无 | `resonance.sort` 出现，以此确认已落在共振页 | `semantics/resonance_semantics_test.dart` |
| 排序面板开合 | 点排序按钮 → 等「完成」出现 → 点「完成」 | `resonance.basic.02` | ✅ | 无 | 排序按钮回来、「完成」**消失**。一开一合都验，只验开则关不掉也发现不了 | 同上 |
| 返回主页 | 进共振页 → 点头栏 `common.back` | `resonance.basic.03` | ✅ | 无 | 主页菜单入口回来、`resonance.sort` 消失。判据取**主页专有**的菜单入口而非底部 Tab——Tab 在共振页也在，拿它判断的话「压根没返回」也会通过 | 同上 |
| 收起排序面板 | 开排序面板 → 点屏幕左上角空白处 | `resonance.basic.04` | ✅ | 无 | 面板关闭、排序按钮回来。与「点完成」是两条独立路径：barrier 关闭走 Navigator pop，不经过面板自己的按钮回调 | 同上 |
| 切换到合集 Tab | 点 `resonance.tab.collection`，再切回「全部」 | `resonance.basic.05` | ✅ | 无 | 合集 Tab 下「新建合集」出现且**导入入口消失**（头栏按 tab index 切换，导入还在就说明只换了内容、Tab 没真切）；切回后导入入口回来 | 同上 |
| 合集 Tab 下排序面板 | 切合集 Tab → 点完成关一次 → 点空白再关一次 | `resonance.basic.06` | ✅ | 无 | 两条关闭路径都生效。两个 Tab 共用排序按钮与 `sortModeNotifierProvider`，但合集走的是 `_sortCollections`，值得单独验 | 同上 |

### 6.2 列表与合集 `resonance.list` / `resonance.collection`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 合集详情页 | 进「合集」Tab → 点该合集 | `resonance.collection.01` | ✅ | 无 | 详情页「播放全部」「排序」都在，且合集内音声与预置一致 | `flows/resonance_flow_test.dart` |
| 新建合集 | 进「合集」Tab → 点 `resonance.collection.create` → 填名称 → 点「确定」 | `resonance.collection.02` | ✅ | 无 | 库里恰好多出 1 个合集且标题一致；卡片按回读到的 id 渲染出来 | 同上 |
| 重命名 / 删除合集 | 卡片 `.more` → 重命名 → 改名确认；再 `.more` → 删除 → 通用弹窗确认 | `resonance.collection.03` | 🟡 | 无 | 改名后**id 不变**、标题更新、数量不变；删除后卡片消失且库中无合集，但**合集内音声仍在**「全部」Tab（弹窗承诺「音频文件不会被删除」） | 同上 |

### 6.3 音频操作 `resonance.audio`

- 条目右侧「更多」面板里的动作。整组**不点条目本体**：点了会走 `setSource` 去读真实文件，而预置数据的 `filePath` 是假路径，必然抛错。面板里的动作则只碰数据库与内存状态，`addToCurrentPlaylist` 也只是入队，不会加载音源，所以假路径下安全。
- 面板里的动作项原本只有 label、没有锚点，本轮补齐为 `resonance.audio.action.*`；
- 「添加到合集」选择器的合集项、「完成」、新建入口同样补了锚点。选择器的新建入口用的是
`resonance.collection-picker.new` 而非合集 Tab 的 `resonance.collection.create`——两者会
同时在树上，同名的话定位会撞车。

「导出」不在覆盖范围：`ExportService` 会真的读音频文件打包，假路径下只到得了失败分支。

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 「全部」Tab 列表 | 进「全部」Tab | `resonance.list.01` | ✅ | 无 | 每条的 `resonance.audio.item.*` 都出现 | `flows/resonance_flow_test.dart` |
| 合集详情列表 | 进「合集」Tab → 点该合集 | `resonance.list.collection.01` | 🟡 | 无 | 合集详情内每条 `resonance.audio.item.*` 都出现 | 同上 |
| 「更多」面板开合（全部） | [全部]点条目 `.more` → 点屏幕左上角空白处 | `resonance.audio.all.01` | ✅ | 无 | 出现「重命名」和「删除音频」、不出现「移除音频」；点空白后面板消失、条目仍在 | `flows/audio_action_test.dart` |
| 「更多」面板开合（合集） | [合集]点条目 `.more` → 点屏幕左上角空白处 | `resonance.audio.collection.01` | ✅ | 无 | 出现「重命名」和「移除音频」、不出现「删除音频」；点空白后面板消失、条目仍在 | 同上 |
| 重命名音频（全部） | [全部]执行：`.more` → 重命名 → 取消；再确认 | `resonance.audio.all.02` | ✅ | 无 | 取消不写库；确认只更新目标标题，另一条与总数不变 | 同上 |
| 重命名音频（合集） | [合集]执行：`.more` → 重命名 → 取消；再确认 | `resonance.audio.collection.02` | ✅ | 无 | 取消不写库；确认只更新目标标题，另一条与总数不变 | 同上 |
| 加入已有合集（多选，全部） | [全部]执行：`.more` → 添加到合集 → **勾选两个**合集 → 完成 | `resonance.audio.all.03` | ✅ | 无 | 两个合集的关联表里都出现该音声，勾选态为 true | 同上 |
| 加入已有合集（多选，合集） | [合集]执行：`.more` → 添加到合集 → **勾选两个**合集 → 完成 | `resonance.audio.collection.03` | ✅ | 无 | 两个合集的关联表里都出现该音声，勾选态为 true | 同上 |
| 选择器内新建合集（全部） | [全部]执行：`.more` → 添加到合集 → `resonance.collection-picker.new` → 填名 → 确定 | `resonance.audio.all.04` | ✅ | 无 | 恰好多出 1 个合集，且目标音声当场已加入 | 同上 |
| 选择器内新建合集（合集） | [合集]执行：`.more` → 添加到合集 → `resonance.collection-picker.new` → 填名 → 确定 | `resonance.audio.collection.04` | ✅ | 无 | 恰好多出 1 个合集，且目标音声当场已加入 | 同上 |
| 加入当前播放列表（全部） | [全部]执行：`.more` → 添加到当前播放列表 → 开播放列表面板 | `resonance.audio.all.05` | ✅ | 无 | 播放列表恰好 1 项；按动态 uid 前缀统计 | 同上 |
| 加入当前播放列表（合集） | [合集]执行：`.more` → 添加到当前播放列表 → 开播放列表面板 | `resonance.audio.collection.05` | ✅ | 无 | 播放列表恰好 1 项；按动态 uid 前缀统计 | 同上 |
| 删除音频（全部） | [全部]加入播放列表 → `.more` → 删除 → 确认 | `resonance.audio.all.06` | ✅ | 无 | 音声表、合集关联均清理，`PlaylistService` 内存列表为空 | 同上 |
| 移除音频（合集） | [合集] `.more` → 移除 → 确认 | `resonance.audio.collection.06` | ✅ | 无 | 只删当前关联，另一合集与音声本身不受影响 | 同上 |
| 长列表滚动到底（全部） | [全部]滚到底；使用懒加载列表，不能预先定位未构建的末条 | `resonance.audio.all.08` | 🟡 | 无 | 末条底边在 mini player 栏顶边之上，即不被播放栏遮挡 | 同上 |
| 长列表滚动到底（合集） | [合集]滚到底 | `resonance.audio.collection.08` | 🟡 | 无 | 末条底边在 mini player 栏顶边之上，即不被播放栏遮挡 | 同上 |

长列表用例按两种实际滚动容器分别固定向上拖动，先让懒加载末条进入语义树，再用
`find.byType(MiniPlayerBar)` 取得播放栏顶部，严格断言末条底边不被遮挡。

### 6.4 排序 `resonance.rank`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 排序结果 | [全部]进排序面板 → 选「按字母 A-Z」→ 点「完成」 | `resonance.rank.01` | ✅ | 无 | 初始为 `Bravo→Alpha→Charlie`，切换后为 `Alpha→Bravo→Charlie`；顺序按屏幕纵坐标比较 | `flows/resonance_flow_test.dart` |
| 排序结果（合集内页） | 进合集详情 → 开排序面板 → 选「按字母 A-Z」→ 点「完成」 | `resonance.rank.collection.01` | 🟡 | 无 | 初始为 `Bravo→Alpha→Charlie`，切换后为 `Alpha→Bravo→Charlie`；顺序按屏幕纵坐标比较 | 同上 |
| 反向与时间排序 | [全部]开排序面板 → 选「按字母 Z-A」→ 完成；再选「时间正序」→ 完成 | `resonance.rank.02` | ✅ | 无 | 选中项 `selected` 为 true 且其余三项为 false；Z-A 得 `Charlie→Bravo→Alpha`，时间正序回到 `Charlie→Alpha→Bravo` | 同上 |
| 反向与时间排序（合集内页） | 进合集详情 → 选「按字母 Z-A」→ 完成；再选「时间正序」→ 完成 | `resonance.rank.collection.02` | 🟡 | 无 | 合集内页同样验证排序选项互斥；Z-A 得 `Charlie→Bravo→Alpha`，时间正序回到 `Charlie→Alpha→Bravo` | 同上 |
| 合集列表排序 | [合集]列表分别选「按字母 A-Z」与「时间正序」 | `resonance.rank.collections.01` | 🟡 | 无 | 名称正序为 `Alpha→Bravo→Charlie`，时间正序回到创建顺序 `Charlie→Alpha→Bravo` | 同上 |
| 多选与清除选中 | 长按首项进多选 → 单击第二项加选 → 点 `resonance.selection.clear` | `resonance.rank.03` | ✅ | 无 | 进入前工具栏不存在；长按后首项 `checked` 为 true、第二项为 false；单击第二项后变 true（多选态下单击是加选而非播放，故不碰音频文件）；清除后工具栏消失、条目仍在 | 同上 |
| 排序面板背景关闭（合集内页） | 进合集详情 → 打开排序面板 → 点击左上角背景 | `resonance.rank.collection.03` | 🟡 | 无 | 面板消失，合集详情页排序按钮重新可见 | 同上 |

### 6.5 播放器与播放列表 `resonance.play`

预置数据的 `filePath` 是假路径，不能用于触发播放；真实播放用例改由 `FixtureStore`
按 profile 拉取、校验后复制至当前测试用户的导入目录，再写入本地库。

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 播放列表面板 | 测试代码预置 3 条音声加入当前播放列表（纯内存）→ 点 mini player 的播放列表按钮 → 移除一项（挑**非当前播放项**）→ 点「清空」→ 二次确认弹窗点「确认」 | `resonance.play.01` | ✅ | 无 | 循环模式、清空按钮、3 个列表项都在；移除项消失而其余仍在；清空后列表为空 | `flows/resonance_flow_test.dart` |
| 展开全屏播放器 | 测试代码预置 3 条音声在播放列表（不需要真实音频）→ 点 `resonance.mini-player.open` | `resonance.play.03` | 🟡 | 无 | 落到播放器页，`resonance.player.play-pause` 与 `resonance.player.seek` 都出现 | 同上 |
| 循环模式切换 | 测试代码预置 3 条音声在播放列表 → 在播放列表面板反复点 `resonance.playlist.repeat-mode` | `resonance.play.05` | 🟡 | 无 | 顺序/单曲/随机/列表循环四种模式各出现一次且不重复，点满一圈回到起点（模式只体现在语义标签文案上，没有独立 flag） | 同上 |
| 播放列表面板 | 测试代码生成 2 条、3 条真实可播 WAV 并加入播放列表 → 单曲循环仅剩当前曲目时删除；四种模式在播放中删除当前曲；单曲循环暂停时删除当前曲 | `resonance.play.09` | 🟡 | 无 | 单曲循环仅有当前曲目时删除后列表为空且停止；多首列表中删除当前曲均切到下一首，并保持删除前播放/暂停状态 | 同上 |
| 全屏播放器下一首（非末项） | 测试代码在设备端生成 3 条真实可播 WAV 并加入播放列表 → 四种播放模式下，在非末项点 `resonance.player.next` | `resonance.play.10` | 🟡 | 无 | 四种模式均切到列表下一首；单曲循环仅在曲目自然播放结束后循环当前曲 | 同上 |
| 全屏播放器下一首（末项） | 测试代码在设备端生成 3 条真实可播 WAV 并加入播放列表 → 四种播放模式下，在末项点 `resonance.player.next`；列表一次另测播放与暂停状态 | `resonance.play.11` | 🟡 | 无 | 单曲循环、列表循环均回第一首；列表一次也回第一首，且保持点击前的播放/暂停状态；随机播放生成新随机列表并从第一首播放（首项不得为刚播完的曲目） | 同上 |
| mini player 播放/暂停 | 拉取场景 `resonancePlay02` 的真实音频、复制至测试用户导入目录并入库 → 点列表项起播 → 点 `resonance.mini-player.play-pause` | `resonance.play.02` | 🟡 | `resonancePlay02Audio` | 起播后位置推进；暂停与恢复均使播放器状态正确切换 | 同上 |
| 拖动进度条 | 拉取场景 `resonancePlay04` 的真实音频、复制至测试用户导入目录并入库 → 进入全屏播放器，点 `resonance.player.seek` 中段 | `resonance.play.04` | 🟡 | `resonancePlay04Audio` | 播放位置跳至至少 10 秒处，且大于操作前位置 | 同上 |
| 定时关闭 | 测试代码生成真实可播 WAV 并入库、起播 → 播放器页 → 自定义定时；先点 `resonance.player.timer.cancel` 验证取消不生效，再点 `resonance.player.timer.confirm` | `resonance.play.06` | 🟡 | 无 | 取消自定义弹窗不启动定时器；确认后定时生效并显示倒计时。 | 同上 |
| 字幕展示 | 拉取场景 `resonancePlay07` 的音频和 LRC、复制至测试用户导入目录并建立默认字幕关联 → 起播并切换播放器到字幕页 | `resonance.play.07` | 🟡 | `resonancePlay07Audio` + `resonancePlay07Subtitle` | 字幕区渲染 profile `expected.lines` 的首条文本 | 同上 |
| 设备面板开合 | 测试代码生成真实可播 WAV 并入库、起播 → 点 `resonance.player.device-panel.toggle` | `resonance.play.08` | 🟡 | 无 | 面板能开能合；不触发设备连接或发送动作。 | 同上 |

**刻意不做**：不点设备面板里的连接/发送动作。会真发起 BLE 扫描，在无蓝牙权限的设备上
抛异常甚至弹系统授权框，把无人值守的回归跑挂住——理由同控制器页。


### 6.6 导入测试 `resonance.import`

导入流程不使用远程 fixture，也不依赖提交到仓库的二进制素材。测试运行时由
`MediaFixtures` 生成合法 WAV / PNG；仅以 `PatrolOverrides.importFiles(...)` 替换系统文件
选择器。文件预览分析、音频时长探测、复制到应用导入目录、数据库写入和封面关联均使用
生产实现。因此，这一组属于**无远程真实数据**测试，而不是“无文件”测试。

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 文件导入预览 | 运行时生成 1 个合法 WAV 与 1 个 PNG → fake picker 返回其路径 → 从共振页进入导入并选择文件 | `resonance.import.preview.01` | ✅ | 无 | 预览页显示两个文件，分别标为「音频」「封面」；开始导入可用。 | `flows/import_flow_test.dart` |
| 确认导入与落库 | 运行时生成 2 个合法 WAV → fake picker 返回其路径 → 确认导入 | `resonance.import.persist.02` | ✅ | 无 | 结果页出现；本地库恰有 2 条记录，文件已复制进应用导入目录，且真实解码探测出的时长大于 0。 | 同上 |
| 手动封面匹配 | 运行时生成 2 个 WAV 和 1 个不同名 PNG → 确认导入 → 在封面匹配页选择其中一个音频 | `resonance.import.cover-match.03` | ✅ | 无 | 选中条目的 `coverPath` 已写入且文件存在；未选中条目的 `coverPath` 保持为空。 | 同上 |

待完成：
统文件选择器进入子目录或返回父目录时清空已选文件，不能跨目录保留同 basename 选择 | Patrol / 原生选择器 driver 

## 七、蓝牙及共享

### 7.1 基础测试 `bluetooth.basic`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 全局 Flutter Overlay | 注入已连接的 Patrol BLE 替身；在主页及消息页各触发一次 `ready → disconnected`；最后设为 Unity 前台并再次触发 | `bluetooth.basic.01` | ✅ | 无 | 主页和消息页都显示一次“蓝牙已断开”顶部提示；`unitySurfaceVisible=true` 时不插入 Flutter 提示。 | `semantics/bluetooth_semantics_test.dart` |
| 共鸣控制面板同步共鸣 | 运行时生成可播放音频及持续为非零的共鸣信号时间线；在共鸣控制面板选择「同步共鸣」，将摇摆、震动均调为「弱」→ 暂停音频 → 恢复播放。 | `bluetooth.basic.02` | 🟡 | 无 | 暂停后 BLE 输出归零且不再继续发送非零摇摆、震动信号；面板中两路强度仍显示「弱」。恢复音频后，两路非零 BLE 信号继续发送。 | `flows/bluetooth_basic_flow_test.dart` |
| 共鸣控制面板使用预设 | 运行时生成可播放音频与可选的摇摆、震动预设；在共鸣控制面板选择任一预设波形并将两路强度调为「弱」→ 暂停音频。 | `bluetooth.basic.03` | 🟡 | 无 | 暂停音频后，BLE 仍持续发送两路非零预设信号。 | 同上 |

### 7.2 蓝牙仲裁 `bluetooth.focus`

| <div style="min-width: 140px;">页面/组件</div> | 操作内容 | 用例 | 状态 | 所需数据 | 通过条件 | 文件 |
|---|---|---|---|---|---|---|
| 控制器波形配置 → 共鸣控制面板预设 | 在控制器中分别进入摇摆、震动的「修改」：各自只在第 2 页第 2 个槽位配置指定自定义波形，其余槽位均留空；切换到共鸣并打开控制面板的「使用预设」。 | `bluetooth.focus.01` | 🟡 | 无 | 面板中摇摆、震动的波形槽均与控制器配置一致：各自只有第 2 页第 2 个槽位显示该指定自定义波形，其余槽位为空；不得因跨页面同步补充、丢失或错位波形。 | `flows/bluetooth_focus_flow_test.dart` |
| 控制器预设 → 同步共鸣模式切换 | 在控制器中分别为摇摆、震动选择第 3 页最后一个波形，并将强度调至「中」；进入共鸣，打开控制面板并切换至「同步共鸣」，再返回控制器。 | `bluetooth.focus.02` | 🟡 | 无 | 控制器仍停留在原波形标签页，且摇摆、震动均保持第 3 页最后一个波形为选中项；两路强度均归零。不得因模式切换重置波形页签或选中波形。 | 同上 |
| 共鸣切换震动预设并接管强度 | 在控制器中选中摇摆、震动第 2 页第 3 个波形并将两路强度调至「强」；进入共鸣控制面板，将震动切换为控制器第 3 页第 2 个位置的另一波形并调至「弱」，再返回控制器。 | `bluetooth.focus.03` | 🟡 | 无 | 控制器震动停留在第 3 页且该页第 2 个波形选中、强度为「弱」；摇摆强度为「关」。 | 同上 |
| 共鸣切换摇摆预设并接管强度 | 在控制器中选中震动第 1 页第 2 个波形并将强度调至「强」；进入共鸣控制面板，将摇摆切换为控制器第 3 页第 4 个位置的另一波形并调至「弱」，再返回控制器。 | `bluetooth.focus.04` | 🟡 | 无 | 控制器摇摆停留在第 3 页且该页第 4 个波形选中、强度为「弱」；震动强度为「关」。 | 同上 |
| 控制器接管摇摆同步共鸣 | 从共鸣控制面板将摇摆、震动同步共鸣均调至「弱」；进入控制器，选定任意摇摆波形并将强度调至「中」；再进入共鸣控制面板。 | `bluetooth.focus.05` | 🟡 | 无 | 共鸣控制面板显示刚在控制器选定的摇摆波形及「中」强度；震动为「关」。 | 同上 |
| 控制器接管震动同步共鸣 | 从共鸣控制面板将摇摆同步共鸣调至「弱」；进入控制器，选定任意震动波形并将强度调至「中」；再进入共鸣控制面板。 | `bluetooth.focus.06` | 🟡 | 无 | 共鸣控制面板显示刚在控制器选定的震动波形及「中」强度；摇摆为「关」。 | 同上 |


---

<br>
<br>


## 五、控制器

控制器状态测试不连接真实蓝牙：未连接态使用本地设备绑定，已连接态使用 Patrol 的 Fake BLE Manager 注入连接状态、设备名称和电量。
因此不会触发扫描、系统蓝牙权限或真实 GATT 连接。

### 5.1：控制器页常规操作 `controller.basic`


<br>
<br>


## 常用命令

### 配置文件

`patrol_test.sh` 会依次读取两个配置文件；它们均不进仓库，且脚本不会为 Patrol
配置项补默认值。首次使用时分别从同一模板创建：

```bash
cp scripts/test.env.template scripts/patrol_test.env
cp scripts/test.env.template scripts/fixture.env
```

`scripts/patrol_test.env` 放 Patrol 的入口、筛选、Android 包名和执行开关；
`scripts/fixture.env` 放素材服务地址、缓存、profile 和本地 `fixture.sh` 的素材目录。
虽然模板同时包含两组字段，日常修改时应按此职责维护。通过外部环境变量
`PATROL_ENV_FILE`、`FIXTURE_ENV_FILE` 可指定其他配置文件路径，例如：

脚本先 `source` `patrol_test.env`，再 `source` `fixture.env`；若两份文件声明同名变量，
以后者为准。因此共享的 `FIXTURE_*` 与 `PATROL_FIXTURE_*` 应保持一致，或只在
`fixture.env` 维护，避免把前一份配置意外覆盖掉。

```bash
PATROL_ENV_FILE=config/patrol-ci.env \
FIXTURE_ENV_FILE=config/fixture-ci.env \
bash scripts/patrol_test.sh
```

以下变量由 `patrol_test.sh` 强制检查；除明确标注“可为空”的变量外，缺失或空值都会在
构建前报错：

| 类别 | 变量 | 取值 / 作用 |
|---|---|---|
| 入口与筛选 | `PATROL_ROUTE` | `home`、`login` 或 `register`；决定本次编译的 Dart define。 |
| 入口与筛选 | `PATROL_TIERS` | 逗号分隔的 `smoke`、`offline-flow`、`fixture`；可为空，表示不按 tier 过滤。 |
| 入口与筛选 | `PATROL_FIXTURE` | `any`、`required` 或 `none`；按矩阵中 case 的 fixture 需求过滤。 |
| 入口与筛选 | `PATROL_DEVICE` | 当前仅支持 `android`。 |
| 入口与筛选 | `PATROL_ONLY` | 可为空；对已登记的**原生方法名**做 Bash ERE 筛选，例如 `resonance_play`。筛选结果同时决定本轮 `patrol build -t` 的 Dart 入口，并在安装后再次过滤原生方法。 |
| fixture | `FIXTURE_BASE_URL` | 可为空；真实 fixture 用例需配置为 profile 服务根地址，例如 `http://127.0.0.1:8000`。 |
| fixture | `FIXTURE_CACHE_DIR`、`PATROL_FIXTURE_PROFILE` | 必填；缓存目录和 Patrol profile 名称。即使本轮筛选 `fixture=none`，profile 名仍须显式配置。 |
| fixture | `PATROL_FIXTURE_PROFILE_SHA256`、`PATROL_REQUIRE_PROFILE_SHA256` | 前者可为空；后者为 `1` 时前者必须是 64 位小写 SHA-256，CI 应启用。 |
| fixture | `PATROL_ALLOW_MISSING_FIXTURES` | `0` 为缺素材即失败；`1` 为允许依赖素材的 Dart 用例显式跳过。 |
| fixture | `PATROL_FIXTURE_PREFLIGHT` | `auto`（仅本轮含 fixture case 时）、`always` 或 `never`。 |
| 矩阵 | `PATROL_CASE_MATRIX_FILE`、`PATROL_CASE_MATRIX_TOOL`、`PATROL_FIXTURE_SLOT_MAP_FILE` | 默认项目内路径；脚本据此校验全部原生方法已精确登记，并收集本轮必需槽。 |
| Android / Patrol | `PATROL_APP_PKG`、`PATROL_TEST_PKG`、`PATROL_RUNNER`、`PATROL_GENERATED_CLASS`、`PATROL_MAIN_ACTIVITY` | 被测包、测试包、Patrol runner、生成测试类和主 Activity。 |
| Android / Patrol | `PATROL_ACTIVITY_NUDGE_AFTER`、`PATROL_ACTIVITY_WAIT_SECONDS` | ROM 拦截后台启动时，补发 Activity 启动的等待阈值和总等待秒数。 |
| Android / Patrol | `PATROL_APP_APK`、`PATROL_TEST_APK`、`PATROL_BASE_LOG_DIR` | 编译产物路径和运行归档根目录。 |
| 开关 | `PATROL_SKIP_BUILD`、`PATROL_SKIP_CLEAN`、`PATROL_SKIP_LOGCAT`、`PATROL_SKIP_SCREENSHOT`、`PATROL_SKIP_ACTIVITY_NUDGE` | 均只能为 `0` 或 `1`；跳过构建时，设备上必须已有被测应用和测试包。 |

`fixture.env` 中用于本地服务的 `FIXTURE_DIR` 不被 `patrol_test.sh` 消费，而由
`fixture.sh` 使用；它通常指向未提交的 `test_fixtures` 目录。

### 执行 Patrol

配置完成后直接运行。需要切换入口、用例范围或是否重新构建时，修改
`scripts/patrol_test.env` 后再执行：

```bash
# 主入口：已登录 + 直进主页，覆盖最多
bash scripts/patrol_test.sh

# 登录页入口：将 PATROL_ROUTE 改为 login
bash scripts/patrol_test.sh

# 注册页入口：将 PATROL_ROUTE 改为 register
bash scripts/patrol_test.sh

# 只跑真实 fixture 组：PATROL_TIERS="fixture"；auto 策略会自动 preflight
bash scripts/patrol_test.sh

# 只跑离线流程：PATROL_TIERS="offline-flow"，PATROL_FIXTURE="none"
bash scripts/patrol_test.sh
```

> **注意**：不匹配当前入口的用例会被 `skip`，而 **skip 不要记为通过**。
> 想确认某条真的跑过，看它有没有出现在逐条输出里；结构化筛选通过 `PATROL_ROUTE`、`PATROL_TIERS`、`PATROL_FIXTURE` 和 `PATROL_DEVICE` 设置，`PATROL_ONLY` 会在已登记集合中进一步缩小构建入口与最终运行方法。配置文件在脚本启动时被 `source`，因此不要依赖临时写在命令前的 `PATROL_TIERS=... bash ...` 覆盖文件内的值；应直接修改配置文件或通过 `PATROL_ENV_FILE` 选择另一份文件。

每轮会在 `build/patrol-logs/run-<时间>-<pid>/run-metadata.json` 写入筛选结果、Dart define、APK SHA、设备、fixture profile/槽 SHA、日志目录和通过/失败用例，可直接作为本地或 CI 归档。

### 本地 fixture 服务

真实 fixture 组需要先由开发机显式启动静态文件服务；Patrol 脚本只负责在
`FIXTURE_BASE_URL` 是 `localhost` / `127.0.0.1` 时建立 `adb reverse`，不会替你启动服务。
在 `scripts/fixture.env` 中填写 `FIXTURE_DIR` 与 `FIXTURE_BASE_URL` 后执行：

```bash
# 先更新 profile 文件 SHA，再校验并启动 HTTP 服务（前台运行，Ctrl-C 退出）
bash scripts/fixture.sh start test_fixtures/profiles/patrol-developer-local.json

# 仅更新或校验 profile
bash scripts/fixture.sh hash test_fixtures/profiles/patrol-developer-local.json
bash scripts/fixture.sh verify test_fixtures/profiles/patrol-developer-local.json
```

显式 profile 路径按运行命令时的终端目录解析，且必须位于 `FIXTURE_DIR` 内。`hash` 会将
每个已配置槽对应文件的 SHA-256 写回同一份 profile；`verify` 只校验 profile、路径、文件
存在性和 SHA，不改写文件。


用例名为 `<主域>.<子域>.<序号>` 的层级式命名，例如按子域整组执行：

```bash
# 修改 scripts/patrol_test.env：PATROL_ONLY="resonance_play"，再执行脚本跑播放相关
bash scripts/patrol_test.sh
# 修改 scripts/patrol_test.env：PATROL_ONLY="resonance_"，再执行脚本跑整个共振模块
bash scripts/patrol_test.sh
```
