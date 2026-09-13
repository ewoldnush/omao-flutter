# 测试 Fixture 协议

本文档是外部测试数据的公开配置说明。准备 `test_fixtures/profiles/<profile>.json` 先按本表选择场景和数据槽，再在 profile 中将槽绑定为实际文件。

机器执行的唯一注册表在顶层共享目录 `test_support/fixtures/`；普通 `test/` 与 `patrol_test/` 都只通过 `fixture_protocol.dart` 导入该协议，二者互不依赖。本文第 2、3 节由该 Dart 注册表自动生成。

<br>
<br>

## 1. 关联模型

```text
测试用例 ID -> 测试场景 -> 必需数据槽 -> profile 中的实际文件
```

- 测试用例 ID：来自 `docs/Patrol测试清单.md`，例如 `resonance.play.02`。
- 测试场景：测试代码一次请求的数据组合。
- 数据槽：一条测试用例中的一个最小输入位；一个实际文件可用于多个槽。
- profile：本次环境将槽绑定至文件路径、SHA-256 和可选期望数据。

profile 不填写用例名。用例与槽的关系由本协议固定，避免某个环境配置悄悄改变测试输入结构。

<!-- GENERATED: fixture-protocol:start -->
> 此区块由 `test_support/fixtures/` 中的 Dart 注册表自动生成；请勿手改。
> 更新命令：`dart run tool/generate_fixture_protocol.dart`；CI 校验：加 `--check`。

<br>
<br>

## 2. 已开放场景

| 场景 ID | 测试用例 | 类型 | 必需数据槽 | 目的 |
|---|---|---|---|---|
| `resonancePlay02` | `resonance.play.02` | 单文件 | `resonancePlay02Audio` | 真实音频起播、播放/暂停与播放位置推进。 |
| `resonancePlay04` | `resonance.play.04` | 单文件 | `resonancePlay04Audio` | 真实音频播放时的进度拖动。 |
| `resonancePlay07` | `resonance.play.07` | 多文件 | `resonancePlay07Audio`、`resonancePlay07Subtitle` | 同时导入音频与字幕，验证字幕关联和播放页字幕显示。 |

<br>
<br>

## 3. 数据槽合同

| 槽 ID | 文件数 | 文件要求 | profile `expected` 字段 |
|---|---:|---|---|
| `resonancePlay02Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.02 的可播放音频，时长不少于 30 秒。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay04Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.04 的可播放音频，时长不少于 30 秒。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay07Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.07 的可播放音频，须与其字幕槽对应。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay07Subtitle` | 1 | `lrc`；resonance.play.07 的 UTF-8 LRC 字幕，须与音频槽对应。 | `lines`（必填，预期展示的字幕文本数组）<br>`cues`（可选，按时间点断言的 [{atMs, text}] 数组） |

数据槽不以“可复用媒体能力”命名，也不预留没有测试用例归属的通用槽。新增测试能力时，先在 Dart 注册表中新增最小槽和场景，再生成本文档，最后准备 profile。
<!-- GENERATED: fixture-protocol:end -->

<br>
<br>

## 4. Profile 写法

同一个文件可以服务多个槽，但是否复用完全由 profile 决定。下例将 `media/long-playable.mp3` 分别绑定给 `.02`、`.04` 和 `.07` 的三个独立音频槽；若要让任意用例使用不同数据，只需将对应槽改为另一条 `path` 与 SHA，无须修改测试代码：

```json
{
  "id": "developer-local",
  "schemaVersion": 1,
  "slots": {
    "resonancePlay02Audio": {
      "path": "media/long-playable.mp3",
      "sha256": "<音频文件的 64 位小写 SHA-256>",
      "expected": {
        "minimumDurationSeconds": 30
      }
    },
    "resonancePlay04Audio": {
      "path": "media/long-playable.mp3",
      "sha256": "<同一音频文件的 64 位小写 SHA-256>",
      "expected": {
        "minimumDurationSeconds": 30
      }
    },
    "resonancePlay07Audio": {
      "path": "media/long-playable.mp3",
      "sha256": "<同一音频文件的 64 位小写 SHA-256>",
      "expected": {
        "minimumDurationSeconds": 30
      }
    },
    "resonancePlay07Subtitle": {
      "path": "text/long-playable.lrc",
      "sha256": "<字幕文件的 64 位小写 SHA-256>",
      "expected": {
        "lines": ["第一句字幕", "第二句字幕"]
      }
    }
  }
}
```

对应关系为：

```text
resonance.play.02
  -> resonancePlay02
  -> resonancePlay02Audio
  -> media/long-playable.mp3

resonance.play.04
  -> resonancePlay04
  -> resonancePlay04Audio
  -> media/long-playable.mp3

resonance.play.07
  -> resonancePlay07
  -> resonancePlay07Audio + resonancePlay07Subtitle
  -> media/long-playable.mp3 + text/long-playable.lrc
```

<br>
<br>

## 5. 测试代码用法

测试不应各自调用多个字符串路径。它应请求场景，再通过槽取得已校验的本地文件：

```dart
final fixtures = await FixtureStore.requireScenario(
  FixtureScenario.resonancePlay07,
);
final audio = fixtures[FixtureSlot.resonancePlay07Audio];
final subtitle = fixtures[FixtureSlot.resonancePlay07Subtitle];
```

后续场景 helper 负责将这些文件交给正式导入流程，并回读数据库中的真实关联；profile 只负责提供文件，不能取代业务断言。

协议实现的目录职责和稳定 Dart 导入方式见 [`test_support/fixtures/README.md`](../test_support/fixtures/README.md)。

<br>
<br>

## 6. 新增或替换数据的方法

- **仅替换同一角色的文件**：只修改或新建 profile 中该槽的 `path`、`sha256` 和允许变化的 `expected` 值。
- **一个文件复用给多个测试**：让 profile 中多个测试专属槽指向同一 `path` 和 SHA；测试代码不预先决定是否复用。
- **一个测试需要多个文件**：为该用例场景列出全部最小输入槽；profile 分别绑定这些槽。
- **新增测试能力**：先更新 Dart 槽/场景注册表和其单元测试，再运行协议生成器，最后准备 profile；不能只在 profile 中凭空添加用例名。
- **变更数据结构**：新建 profile ID；CI 用 profile SHA 锁定其内容。
