# 测试清单

OMAO Flutter App 的普通自动化测试覆盖情况测试清单。

统计范围：`flutter test` 覆盖的 Dart / Flutter 测试。

不包含Patrol、真实后端、真实蓝牙硬件、系统选择器、原生实现、Unity 工程内部逻辑。
剧情功能只统计 Flutter 侧路由与 bridge 边界。

---

## 一、测试规范

### 1.1 命名规范

用例名采用“必选两层 + 可选业务层”的形式：

```text
<domain>[.<area>[.<entity>]].<behavior>.<expectation>
```

| 段 | 是否必选 | 含义 | 示例 |
|---|---|---|---|---|
| `domain` | 是 | 功能域或 Core 域 | `controller`、`resonance`、`auth`、`core` |
| `area` | 按需 | 业务区域 | `waveform`、`collection`、`storage` |
| `entity` | 按需 | 需进一步区分的业务对象 | `custom`、`favorite-slot`、`media-path` |
| `behavior` | 是 | 被触发的业务行为 | `save`、`delete`、`select`、`resolve` |
| `expectation` | 是 | 可观察、可断言的结果 | `persists`、`cleans-links`、`matches-baseline` |

规则：

- 默认使用 3～4 段；只有存在歧义时才加入 `area` 或 `entity`，最多 5 段。
- 名称表达产品业务，不表达测试技术层；不使用 `widget`、`repository`、`provider` 等词。
- 最后一段必须是结果，不能只写动作。
- 测试类型由文件路径区分：`domain/`、`data/`、`application/`、`presentation/`、`flows/`。
- 使用小写英文与连字符，例如 `controller.favorite-slot.remove.reindexes`。
- 文档请填写***可索引用例名***。
- 同文件的测试用例在本文档同表格中尽量放到一起（不同表格的根据情况放，不必硬放到一个表格中），除首行外，其他的文件都简写"同上"；注意在编写的时候看看原文件是否已经在表格中有测试项了，不要重复测试文件名；注意插入新测试项目的时候检查是否会导致上下的测试项的文件错误（"同上"导致的实际文件错误）。


<br>

#### 源码测试名与清单 ID 的关联

新增测试时，清单中的目标用例 ID 与源码测试的**逻辑 ID**必须可自动唯一关联。逻辑 ID 指所有嵌套 `group()` 名称与 `test()`/`testWidgets()` 名称以 `.` 拼接后的结果；不使用 Flutter 测试运行器显示名称中的空格作为 ID 分隔符。

- 优先让逻辑 ID 与清单 ID 完全相同。可将完整 ID 直接写进 `test()`，也可将公共命名空间写进 `group()`。
- 使用 `group()` 时，group 名应是清单 ID 的点号前缀，测试名应是其余业务后缀；两者拼接后应得到完整清单 ID。例如：

  ```dart
  group('core.network.auth-interceptor', () {
    test('injects-token', () async {
      // 逻辑 ID：core.network.auth-interceptor.injects-token
    });
  });
  ```

- 若历史结构无法完整相等，清单 ID 与逻辑 ID 至少应共享两个连续的尾部点号片段；不得依赖单个泛化词（如 `save`、`delete`）关联。
- 参数化测试可在源码名中使用 `$name` 或 `${name}` 作为**一个**点号片段通配符；每个展开后的清单 ID 必须唯一匹配该模板。例如 `controller.waveform.save.${channel.name}` 可分别对应 `.swing` 与 `.vibration`。
- 不要在源码测试名使用自然语言句子、重复 domain 前缀或测试技术词，除非该测试被明确标记为测试基础设施；普通业务测试应保持点号业务合同形式。
- 普通业务测试无法自动唯一关联时，应重命名或拆分测试；不得以别名映射、测试文件路径或人工理解绕过校验。

特殊结构按以下规则处理，并登记到文末“3.1 特殊测试登记”：

- **参数化测试**：登记模板逻辑 ID、参数值及每个展开后的清单 ID。模板本身不替代用例；每次展开后仍须一一对应一个业务合同。
- **测试基础设施**：fixture store、test harness、资源清理、fake 等不属于产品业务合同的测试，使用稳定的 `support.*` 或 `fixture.*` ID，并登记其用途和“不计入业务覆盖”的原因。


示例：

```text
controller.waveform.save.persists
controller.waveform.output.matches-baseline
resonance.collection.delete.cleans-links
auth.login.invalid-phone.rejects
core.storage.media-path.legacy-resolves
```

<br>

### 1.2 状态口径

| 标记 | 含义 |
|---|---|
| ✅ | 已实现，且当前已有普通测试文件直接验证并通过 |
| 🟡 | 已有部分覆盖，但关键分支、持久化或可观察结果仍缺失 |
| ❌ | 测试已实现但当前失败，已确认是生产缺陷，保留至修复后转为通过 |
| ⬜ | 待建立测试 |
| ⏸️ | 明确不纳入普通测试；需人工、硬件在环或 Unity 内部测试 |

“页面能打开”不等于业务合同已覆盖；只有数据、状态或对外输出被断言才可标记为 ✅。

<br>


## 1.3 测试层级与职责

每层只验证自己最擅长的事实。不要把所有边界条件放进一条巨大的页面测试，也不要只用纯单测
而遗漏 Provider、数据库和展示层之间的连接。

| 层级 | 运行对象 | 验证内容 | 例子 |
|---|---|---|---|
| Domain 单测 | 纯 Dart 模型/服务 | 规则、转换、边界值 | 强度归一化、排序、表单校验、权限计算 |
| Data/Repository 集成测试 | 真实 DAO + 内存数据库，或 repository + fake API | 存取、映射、失败处理、用户隔离 | 保存波形、消息已读、媒体合集关系 |
| Provider/Service 测试 | `ProviderContainer` + fake 依赖 | 状态迁移和副作用编排 | 登录态、播放列表、BLE 信号优先级 |
| Widget 测试 | 单页/组件 + Provider override | 用户可见结果与可访问性语义 | 错误提示、空态、列表项目、按钮 enabled |
| Feature 流程测试 | 少量真实 Flutter 层串联 | 跨层业务结果 | 创建合集→读回列表；编辑波形→写入 payload |
| 输出契约测试 | 真实编码/服务 + 记录器 | 对外 payload、消息、调用顺序 | BLE 五字节包、Unity bridge 消息、API 请求体 |

<br>

## 1.4 测试支撑约定

`test/` `test/support` 存放只供测试使用的基础设施，生产代码不得引用。新增测试优先复用以下工具，避免重复创建资源或遗漏释放：

| 工具 | 使用场景 | 清理方式 |
|---|---|---|
| `TestDatabase` | 需要独立的内存 Drift 数据库 | 交由 `TestResources.own(..., close)` 管理 |
| `RecordingHttpAdapter` | 需要断言 Dio 请求路径、查询参数、负载或返回受控响应 | 测试结束后关闭所属 Dio/adapter（若有） |
| `FakeUserStorage` | 不需要真实文件 SQLite 的用户存储流程 | `await dispose()`；会关闭服务并删除临时用户目录 |
| `TestAppHarness` | Widget、路由或 Riverpod 容器测试 | `await dispose(tester)`，先卸载 widget 再释放 router/container |
| `TestResources` | 组合容器、数据库、临时目录、订阅与其他可释放资源 | `addTearDown(resources.dispose)`；按注册的逆序释放 |

- 需要验证真实文件系统、持久化或后台 SQLite isolate 时，不能使用 `FakeUserStorage` 或内存 Drift；应在临时目录中构造 `UserStorageDependencies`，并使用 `NativeDatabase.createInBackground`。若测试依赖工作目录下的路径语义，可通过 `TestResources.temporaryDirectory(prefix, parent: Directory.current)` 创建并自动清理目录。

新增或迁移测试应遵守以下约定：

- 普通 `test/` 与 `patrol_test/` 的支撑体系保持独立。
- 每个测试必须独立建立状态，不依赖执行顺序、真实网络、真实时间、本机既有数据库或其他测试遗留数据。
- Repository/API 测试应通过可录制 fake HTTP 断言方法、路径、查询参数和负载等请求合同，不能只断言“调用过”。
- Widget 测试优先使用语义标识、`Key` 或稳定文本定位；避免依赖像素坐标、固定动画时长或易变的 Widget 层级。
- 异步、Timer 与 BLE 测试应注入可控的 clock、stream、transport 或 timer；订阅、发送器及其他后台资源必须在测试结束时释放。
- 涉及认证、权限或用户隔离时，测试需显式设置身份和权限前提，不得读取、污染全局认证状态或其他用户数据。
- 本地持久化测试除写入外，还应断言读回结果，以及删除、用户切换后的清理与隔离边界。
- 成功路径之外，应覆盖网络失败、空或非法响应、平台通道缺失与取消操作等失败/降级路径。
- 用例名使用业务合同式命名（如 `feature.action.expected-result`）；新增合同同步登记到本清单后方的对应模块表。
- 本清单中 [所需数据] 一栏填需要的外部fixture数据情况，如非 fixture 测试，一律填无。

---


## 二、测试清单

测试登记遵守本文档的测试规范和约定。特殊结构登记到本文档的 `3.1 特殊测试登记` ，各个功能模块登记到对应的测试清单。

### 2.1 模块测试清单路径

| 模块 | 测试清单文档 |
|---|---|
| BLE | [Flutter测试清单-BLE.md](test/Flutter测试清单-BLE.md) |
| Device | [Flutter测试清单-Device.md](test/Flutter测试清单-Device.md) |
| Controller | [Flutter测试清单-Controller.md](test/Flutter测试清单-Controller.md) |
| Resonance | [Flutter测试清单-Resonance.md](test/Flutter测试清单-Resonance.md) |
| UnityBridge | [Flutter测试清单-UnityBridge.md](test/Flutter测试清单-UnityBridge.md) |
| 公用组件 | [Flutter测试清单-公用组件.md](test/Flutter测试清单-公用组件.md) |
| 强制更新 | [Flutter测试清单-强制更新.md](test/Flutter测试清单-强制更新.md) |
| 消息与个人中心 | [Flutter测试清单-消息与个人中心.md](test/Flutter测试清单-消息与个人中心.md) |
| 账号 | [Flutter测试清单-账号.md](test/Flutter测试清单-账号.md) |
| Core / Network | [Flutter测试清单-Network.md](test/core/Flutter测试清单-Network.md) |
| Core / Platform | [Flutter测试清单-Platform.md](test/core/Flutter测试清单-Platform.md) |
| Core / Storage | [Flutter测试清单-Storage.md](test/core/Flutter测试清单-Storage.md) |
| Core / 数据库 | [Flutter测试清单-数据库.md](test/core/Flutter测试清单-数据库.md) |

---

<br>
<br>

## 三、清单用例 ID 与源码测试 ID 映射

**完成测试前必读**

清单的“目标用例名”是稳定的业务合同 ID；源码可以使用 `group()` 组织测试，或用参数化模板生成测试名，因此两者**不要求完全相同**。CI 校验应将源码的逻辑测试 ID 规范化为“所有 `group` 名称加测试名，以 `.` 拼接”。

自动关联按以下顺序进行：

1. 完全相等；
2. 两者存在至少两个以 `.` 分隔的连续尾部片段相等（例如清单 `core.storage.user-root.switches` 与源码 `core.storage.user-root.user-root.switches` 以 `user-root.switches` 对应）；
3. 源码测试名中的 `$name` 或 `${name}` 视为一个点号片段通配符；参数化模板必须能分别唯一关联至清单的每个展开 ID；
4. 对参数化和测试基础设施，按“10.1 特殊测试登记”声明其有意的结构差异；普通业务测试（包括原子协议/Golden 回归）不得使用例外登记绕过唯一关联。

每个清单 ID 必须最终唯一关联一个源码测试；每个源码测试也必须被一个清单 ID 覆盖，或在清单中明确标注为测试基础设施/不计入业务覆盖。

### 3.1 特殊测试登记

| 类型 | 源码逻辑测试 ID / 模板 | 清单 ID 或覆盖性质 | 测试文件 | 说明 |
|---|---|---|---|
| 参数化测试 | `controller.favorite-slot.save-persists-config-changes.${channel.name}` | `controller.favorite-slot.save-persists-config-changes.swing`、`controller.favorite-slot.save-persists-config-changes.vibration` | `test/features/controller/presentation/edit_waveforms_main_screen_test.dart` | `channel.name` 分别展开为 `swing` 与 `vibration`；每个展开用例独立对应清单合同。 |
| 参数化测试 | `story.entry.background-gate.$change.cancels-entry` | `story.entry.background-gate.account.cancels-entry`、`story.entry.background-gate.dispose.cancels-entry` | `test/features/story/presentation/story_screen_test.dart` | `change` 分别为 `account` 和 `dispose`，覆盖后台校验期间切号及页面销毁。 |
| 参数化测试 | `core.database.migration.v${version}-to-v14.initializes-controller-cards` | `core.database.migration.v1-to-v14.initializes-controller-cards` 至 `core.database.migration.v7-to-v14.initializes-controller-cards` | `test/core/database/app_database_migration_test.dart` | `version` 依次为 1～7；每个历史迁移边界均在独立真实 SQLite 文件中直接升级并验证 v15 最终控制器目录和双通道可读性。 |
| 测试基础设施 | `support.resources.releases-owned-resources-in-reverse-order` | 不计入业务覆盖 | `test/support/test_support_test.dart` | 验证 `TestResources` 的释放顺序和幂等性。 |
| 测试基础设施 | `support.fake-storage.isolates-user-directories` | 不计入业务覆盖 | 同上 | 验证 FakeUserStorage 为不同用户创建隔离的临时根目录与数据库。 |
| 测试基础设施 | `support.app-harness.mounts-and-unmounts-a-widget` | 不计入业务覆盖 | 同上 | 验证 TestAppHarness 可挂载 widget，并在释放时卸载 widget、释放测试资源。 |
| 测试基础设施 | `support.app-harness.smoke-mounts-minimal-app` | 不计入业务覆盖 | `test/widget_test.dart` | 验证默认 Flutter 测试入口可通过 TestAppHarness 挂载最小 Riverpod/Material 应用。 |
| 测试基础设施 | `fixture.profile.v1.parses-unknown-slots` | 不计入业务覆盖 | `test/fixtures/fixture_profile_test.dart` | 验证 schema v1 profile 解析、未知槽位前向兼容和 expected 字段读取。 |
| 测试基础设施 | `fixture.profile.validation.rejects-unsafe-path-and-checksum` | 不计入业务覆盖 | 同上 | 验证 fixture profile 在解析阶段拒绝逃逸路径和非法 SHA-256。 |
| 测试基础设施 | `fixture.flutter-scenario.resonance-playback.declares-independent-contract` | 不计入业务覆盖 | 同上 | 验证 Flutter `resonancePlayback` 的必需槽、测试路径、用途和字幕 expected 合同；不依赖 Patrol 或真实素材。 |
| 测试基础设施 | `fixture.resonance-playback.prepares-private-imports` | 不计入业务覆盖 | `test/support/resonance_fixture_scenarios_test.dart` | 验证准备器仅从临时 fixture cache 复制到测试私有 imports，建立数据库关联并在资源释放时清理临时目录；不读取真实素材。 |
| 测试基础设施 | `fixture.store.profile.rejects-id-mismatch` | 不计入业务覆盖 | `test/support/fixture_test_store_test.dart` | 缓存 profile 的 id 与配置 profileName 不一致时，拒绝读取槽位。 |
| 测试基础设施 | `fixture.store.scenario.rejects-missing-required-slot` | 不计入业务覆盖 | 同上 | 请求 Flutter fixture 场景时，拒绝缺少必需槽位的 profile。 |
| 测试基础设施 | `fixture.store.profile.rejects-unsafe-path` | 不计入业务覆盖 | 同上 | 在解析缓存文件前拒绝 profile 中的逃逸路径。 |
| 测试基础设施 | `fixture.store.cache.rejects-missing-blob` | 不计入业务覆盖 | 同上 | 拒绝 profile 已声明但 content-addressed cache blob 缺失的 fixture。 |
| 测试基础设施 | `fixture.store.cache.rejects-sha256-mismatch` | 不计入业务覆盖 | 同上 | 拒绝 cache blob 内容与 profile SHA-256 不匹配的 fixture。 |
| 测试基础设施 | `fixture.store.contract.rejects-extension-mismatch` | 不计入业务覆盖 | 同上 | 拒绝不符合 fixture slot 扩展名合同的文件。 |
| 测试基础设施 | `fixture.store.slot.resolves-verified-fixture` | 不计入业务覆盖 | 同上 | 读取单槽 fixture 后验证 source path、内容和 expected 元数据。 |
| 测试基础设施 | `fixture.store.scenario.resolves-immutable-fixtures` | 不计入业务覆盖 | 同上 | 读取多槽场景后验证全部 fixture、expected 元数据及返回对象的不可变性。 |

<br>
<br>

## 备注：日常命令

```bash
# 全量普通测试
flutter test

# 按域运行
flutter test test/core
flutter test test/features/controller
flutter test test/features/resonance

# 静态检查
flutter analyze
```

<br>
<br>
