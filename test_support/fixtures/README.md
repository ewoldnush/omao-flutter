# Fixture 协议层

这里是外部真实测试素材的**共享、纯 Dart 协议核心**：不发网络请求、不访问设备文件系统、不依赖业务模块。普通 `test/` 与 `patrol_test/` 共享 profile 格式和按 SHA 缓存的素材，但各自拥有独立的槽与场景注册表。

Patrol 使用 `PatrolFixtureSlot` / `PatrolFixtureScenario`；Flutter 使用 `FlutterFixtureSlot` / `FlutterFixtureScenario`。真实文件本身不进仓库；两个 profile 可以把各自槽绑定到相同 `path` 和 SHA。

测试数据不进入代码仓库。

<br>
<br>

## 1. 层级与职责


### 分工

```mermaid
flowchart LR
    %% 阶段 1：编写测试
    subgraph Stage1 [编写测试]
        direction TB
        A[写测试代码] --> B[修改 Dart 注册表]
        B --> C[生成测试协议]
    end

    %% 阶段 2：新增 / 修改测试素材
    subgraph Stage2 [新增 / 修改测试素材]
        direction TB
        D[准备测试数据到 fixture 目录] --> E[根据测试协议配置 profile]
        E --> F[测试配置流程是否跑通]
    end

    %% 连接两个阶段
    C -->|进入数据准备阶段| D
```

| 目标 | 改 Dart 注册表 | 改 profile | 入口 |
|---|---|---|---|
| 编写不需要真实素材的测试 | 否 | 否 | 按普通 `test/` 或 Patrol 约定编写。 |
| 为已有真实素材场景补/修改 Patrol 用例 | 否 | 通常否 | 查协议文档，使用已有 `FixtureScenario`。 |
| 新增一个需要真实素材的测试能力 | 是 | 是 | 按“编写新真实素材测试”流程。 |
| 替换已有槽使用的真实文件或断言数据 | 否 | 是 | 按“新增/修改真实测试数据”流程。 |
| 改变槽类型、必填 `expected` 字段或测试所需文件数 | 是 | 可能 | 这是协议变更，按“编写新真实素材测试”流程处理。 |
---

<br>

### 目录层级

```text
profile JSON
  -> 本目录：FixtureProfile / FixtureSlot / FixtureScenario（纯协议与注册表）
  -> scripts/fixture_fetch.sh（主机侧下载、SHA 校验和缓存）
  -> test/support/fixture_test_store.dart（普通 Flutter 测试读取主机缓存）
  -> test/support/*_fixture_scenarios.dart（普通测试的临时导入与业务关联）
  -> test/real_fixtures/（普通 Dart / Widget 断言）
  -> patrol_test/support/fixture_store.dart（下载、SHA 校验、缓存）
  -> patrol_test/support/fixtures/（复制到用户目录）
  -> patrol_test/support/*_fixture_scenarios.dart（业务入库与关联）
  -> Patrol flow（页面操作与断言）
```

跨目录调用方只使用稳定入口：

```dart
import '../../test_support/fixtures/fixture_protocol.dart';
```

普通 Flutter 测试和 Patrol 只共享 `FixtureProfile`、`FixtureProfileEntry`、`FixtureContract` 与 blob 缓存格式，不能引用对方的槽、场景或 `support/` 实现。普通测试运行前使用：

```bash
# scripts/fixture.env
FIXTURE_BASE_URL="<素材服务地址>"
FLUTTER_FIXTURE_PROFILE="flutter-developer-local"

# scripts/flutter_test.env
FLUTTER_FIXTURE_TEST_PATHS="test/real_fixtures/resonance"
# 可选：仅运行上述路径内测试名匹配该正则的用例。
FLUTTER_FIXTURE_TEST_NAME_REGEX="resonance\\.format\\.(audio|video)\\..*"

# 项目根目录
bash scripts/flutter_fixture_test.sh
```

脚本从所选测试路径关联的 `FlutterFixtureScenario` 自动推导 `FIXTURE_SLOTS`，调用 `fixture_fetch.sh` 准备
`build/test-fixtures/profiles/<profile>.json` 与共享的 `build/test-fixtures/blobs/<sha256>`，再只运行 `real-fixture` tag。测试代码不维护文件路径、URL 或 SHA。

内部实现文件可调整，但 `FixtureProfile`、`FixtureProfileEntry`、`FixtureSlot`、`FixtureContract`、`FixtureExpectedField`、`fixtureContracts` 和 `FixtureScenario` 通过该入口保持可用。


<br>
<br>

## 2. 编写测试

### 约定与说明

- Patrol 代码只导入稳定入口 `fixture_protocol.dart`，并引用 `FixtureScenario` / `FixtureSlot`；编写测试与数据准备隔离：
  - 不要读取 profile JSON、写 URL、文件名或 SHA。
  - 不要在测试代码中直接选文件
- 由 Patrol 领域场景层调用 `FixtureStore.requireScenario(...)` 下载、校验并准备素材；flow 只操作页面并断言结果。当前共振流程通过 `ResonanceFixtureScenarios.preparePlayback(...)` 完成这一步。
- 为增加灵活性，每个测试所需的每个数据都单独准备数据槽，不要使用可复用槽，是否复用数据交给【测试数据准备】来管理，例如：
  - 不同用例可用同一数据时，保留不同用例的使用独立的数据槽
  - 同一测试需要不同数据时，不要增加“通用可复用槽”或
  - 让不同 profile 为该测试专属槽选择不同的 `path`、`sha256` 与 `expected`


### 修改已注册测试场景

- 先读 [`docs/测试Fixture协议.md`](../../docs/测试Fixture协议.md) 的自动生成表，确认目标 case 对应的 `FixtureScenario`、槽和 `expected` 合同
- 尽量保持原有协议不变，如必须修改协议/数据槽，需要和新增测试一样同步修改注册&协议

### 编写新的测试

按以下顺序提交，不能只在 profile 中凭空添加用例名：

1. 在测试清单 [`docs/Patrol测试清单.md`]确定稳定 case ID 和最小输入单元。
2. 在 `fixture_slot.dart` 新增该 case 专属的 `FixtureSlot`，并填写文件数、允许扩展名、文件合同及 `expected` 字段合同。
3. 在 `fixture_scenario.dart` 新增 `FixtureScenario`，注册 case ID、必需槽和测试目的。
4. 更新 [`test/fixtures/fixture_profile_test.dart`](../../test/fixtures/fixture_profile_test.dart)，覆盖新增的场景/槽合同。
5. 运行生成器更新协议文档：

   ```bash
   dart run tool/generate_fixture_protocol.dart
   ```

6. 在 Patrol 领域场景层增加“下载校验 → 复制到当前用户 imports → 真实业务关联”的准备逻辑；flow 不直接处理 profile 或文件路径。
7. 准备 profile 和真实数据，再运行相关 Patrol 用例。

<br>
<br>

## 3. 新增或修改真实测试数据

不需要阅读 Patrol flow，也不修改 Dart 注册表；以协议文档为准。

1. 打开 [`docs/测试Fixture协议.md`](../../docs/测试Fixture协议.md)，查出目标测试场景要求的槽、允许文件类型和 `expected` 字段。
2. 选择或新建本地 profile：`test_fixtures/profiles/<profile>.json`。profile ID 必须等于文件名和 `FIXTURE_PROFILE`。
3. 仅为文档中已有的槽填写或修改：

   ```json
    "slots": {
        "<fixture协议中的槽ID>": {
          "path": "<文件路径>",
          "sha256": "<文件hash>",
          "expected": {
            "minimumDurationSeconds": 30
          }
        },
        "<fixture协议中的槽ID>": {
          "path": "<文件路径>",
          "sha256": "<文件hash>",
          "expected": {
            "minimumDurationSeconds": 30
          }
        }
      }
   ```

   多个槽可以指向同一文件；是否复用由 profile 决定，而不是测试代码决定。
4. 计算并写回 SHA，再校验文件、路径和 profile：

   ```bash
   bash scripts/fixture.sh hash profiles/<profile>.json
   bash scripts/fixture.sh verify profiles/<profile>.json
   ```

5. 本地调试时运行 `bash scripts/fixture.sh serve`，并配置环境变量 `FIXTURE_BASE_URL` 和 `FIXTURE_PROFILE`（见对应文档）

如果发现需要新槽、不同文件数、不同格式或新的 `expected` 字段，不要直接把未知字段/槽塞进 profile：先按“编写新的真实素材测试能力”修改 Dart 注册表并生成文档。


<br>

### Profile 模板

可提交的模板在 [`profile_templates/`](profile_templates/)；实际 profile 和素材仍放在
被忽略的 `test_fixtures/`。两份模板使用同一组示例 `path`，表示 Patrol 与 Flutter
可共享素材文件，但只能各自保留自己的槽。将模板复制到 fixture 数据目录下并配置需要测试的数据

```bash
mkdir -p test_fixtures/profiles
cp test_support/fixtures/profile_templates/flutter-developer-local.template.json \
  test_fixtures/profiles/flutter-developer-local.json
cp test_support/fixtures/profile_templates/patrol-developer-local.template.json \
  test_fixtures/profiles/patrol-developer-local.json

# 放入 media/resonance-playback.mp3 和 text/resonance-playback.lrc 后，写回真实 SHA。
FIXTURE_ENV_FILE=scripts/fixture.env bash scripts/fixture.sh hash \
  profiles/flutter-developer-local.json
FIXTURE_ENV_FILE=scripts/fixture.env FIXTURE_PROFILE=patrol-developer-local \
  bash scripts/fixture.sh hash profiles/patrol-developer-local.json
```

`expected.lines` 与 `expected.cues` 必须改为实际 LRC 内容；全零 SHA 只用于模板，
不能用于测试运行。

`PATROL_FIXTURE_PROFILE_SHA256` 与 `FLUTTER_FIXTURE_PROFILE_SHA256` 都是最终 profile
JSON 的 `sha256sum` 首列。开发机可留空；非空时运行入口会校验它。CI 分别设置
`PATROL_REQUIRE_PROFILE_SHA256=1` 或 `FLUTTER_REQUIRE_PROFILE_SHA256=1` 后，对应 SHA
必须非空。


<br>
<br>

## 4. 验证与同步

```bash
# 只检查文档是否落后于 Dart 注册表；适合 CI。
dart run tool/generate_fixture_protocol.dart --check

# 运行纯协议单测。
flutter test test/fixtures/fixture_profile_test.dart
```

`scripts/patrol_test.sh` 会在构建前执行 `--check`。因此 Dart 注册表更新后遗漏文档生成时，本地 Patrol 和使用该脚本的 CI 都会在连接设备前失败。
