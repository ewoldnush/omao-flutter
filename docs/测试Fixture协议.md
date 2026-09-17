# 测试 Fixture 协议

本文档是 **Patrol** 外部测试数据的公开配置说明。Patrol 与普通 Flutter 测试使用独立 profile、槽和场景注册表；两边可将不同槽绑定到同一 `path`/SHA，从而共用同一份素材。

Patrol 的唯一注册表在 `test_support/fixtures/fixture_protocol.dart`；普通 `test/` 使用 `flutter_fixture_protocol.dart`，二者互不引用。本文第 2、3 节分别由 Patrol 与 Flutter 注册表自动生成。

## 架构说明

``` text 
  共享：FixtureProfile / FixtureProfileEntry
            │
            ├── FlutterFixtureScenario / FlutterFixtureSlot
            │       │
  素材服务 ──┼── scripts/fixture_fetch.sh
            │       └── build/test-fixtures/
            │             ├── profiles/<profile>.json
            │             └── blobs/<sha256>
            │                    │
            │                    └── FixtureTestStore
            │                         └── ResonanceFixtureScenarios
            │                              └── test/real_fixtures/**
            │
            └── PatrolFixtureScenario / PatrolFixtureSlot
                    └── patrol_test/support/fixture_store.dart
                          └── 真机 Application Support/
                              patrol_fixtures/blobs/<sha256>
```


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


## 2. patrol 测试

<!-- GENERATED: patrol-fixture-protocol:start -->
> 此区块由 `Patrol` Dart 注册表自动生成；请勿手改。
> 更新命令：`dart run tool/generate_fixture_protocol.dart`；CI 校验：加 `--check`。

### 2.1 已开放场景

| 场景 ID | 测试用例 | 类型 | 必需数据槽 | 目的 |
|---|---|---|---|---|
| `resonancePlay02` | `resonance.play.02` | 单文件 | `resonancePlay02Audio` | 真实音频起播、播放/暂停与播放位置推进。 |
| `resonancePlay04` | `resonance.play.04` | 单文件 | `resonancePlay04Audio` | 真实音频播放时的进度拖动。 |
| `resonancePlay07` | `resonance.play.07` | 多文件 | `resonancePlay07Audio`、`resonancePlay07Subtitle` | 同时导入音频与字幕，验证字幕关联和播放页字幕显示。 |

### 2.2 数据槽合同

| 槽 ID | 文件数 | 文件要求 | profile `expected` 字段 |
|---|---:|---|---|
| `resonancePlay02Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.02 的可播放音频，时长不少于 30 秒。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay04Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.04 的可播放音频，时长不少于 30 秒。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay07Audio` | 1 | `mp3`、`m4a`、`wav`；resonance.play.07 的可播放音频，须与其字幕槽对应。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlay07Subtitle` | 1 | `lrc`；resonance.play.07 的 UTF-8 LRC 字幕，须与音频槽对应。 | `lines`（必填，预期展示的字幕文本数组）<br>`cues`（可选，按时间点断言的 [{atMs, text}] 数组） |

数据槽不以“可复用媒体能力”命名，也不预留没有测试用例归属的通用槽。新增测试能力时，先在对应 Dart 注册表中新增最小槽和场景，再生成本文档，最后准备 profile。
<!-- GENERATED: patrol-fixture-protocol:end -->

<br>
<br>

## 3. Flutter 测试

<!-- GENERATED: flutter-fixture-protocol:start -->
> 此区块由 `Flutter` Dart 注册表自动生成；请勿手改。
> 更新命令：`dart run tool/generate_fixture_protocol.dart`；CI 校验：加 `--check`。

### 3.1 已开放场景

| 场景 ID | 测试路径 | 类型 | 必需数据槽 | 目的 |
|---|---|---|---|---|
| `resonancePlayback` | `test/real_fixtures/resonance/resonance_playback_real_fixture_test.dart` | 多文件 | `resonancePlaybackAudio`、`resonancePlaybackSubtitle` | 真实音频、字幕经正式文件存储与共振 repository 导入。 |
| `resonanceFormatAudio` | `test/real_fixtures/resonance/resonance_audio_format_real_fixture_test.dart` | 多文件 | `resonanceFormatAudioMp3`、`resonanceFormatAudioFlac`、`resonanceFormatAudioWav`、`resonanceFormatAudioAac`、`resonanceFormatAudioM4a`、`resonanceFormatAudioOgg` | 验证真实音频素材可通过导入前媒体内容校验。 |
| `resonanceFormatVideo` | `test/real_fixtures/resonance/resonance_video_format_real_fixture_test.dart` | 多文件 | `resonanceFormatVideoMp4`、`resonanceFormatVideoMov`、`resonanceFormatVideoMkv`、`resonanceFormatVideoAvi` | 验证真实含音轨视频被导入流程识别为待抽取音轨的视频。 |
| `resonanceFormatCoverJpeg` | `test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart` | 单文件 | `resonanceFormatCoverJpeg` | 验证真实 JPEG 封面图像被导入流程识别。 |
| `resonanceFormatCoverPng` | `test/real_fixtures/resonance/resonance_image_format_real_fixture_test.dart` | 单文件 | `resonanceFormatCoverPng` | 验证真实 PNG 封面图像被导入流程识别。 |
| `resonanceFormatCoverTiff` | `test/real_fixtures/resonance/resonance_cover_tiff_format_real_fixture_test.dart` | 单文件 | `resonanceFormatCoverTiff` | 验证真实 TIFF 封面图像被导入流程识别。 |
| `resonanceFormatCoverGif` | `test/real_fixtures/resonance/resonance_cover_gif_format_real_fixture_test.dart` | 单文件 | `resonanceFormatCoverGif` | 验证真实 GIF 封面图像被导入流程识别。 |
| `resonanceFormatCoverWebp` | `test/real_fixtures/resonance/resonance_cover_webp_format_real_fixture_test.dart` | 单文件 | `resonanceFormatCoverWebp` | 验证真实 WebP 封面图像被导入流程识别。 |
| `resonanceFormatSubtitle` | `test/real_fixtures/resonance/resonance_subtitle_format_real_fixture_test.dart` | 多文件 | `resonanceFormatSubtitleSrt`、`resonanceFormatSubtitleVtt`、`resonanceFormatSubtitleLrc`、`resonanceFormatSubtitleSub`、`resonanceFormatSubtitleStl` | 验证真实字幕素材按声明格式解析出预期时间轴。 |
| `resonanceFormatScript` | `test/real_fixtures/resonance/resonance_script_format_real_fixture_test.dart` | 单文件 | `resonanceFormatScriptPdf` | 验证真实 PDF 台本在导入预览中被识别并关联到同名音频。 |

### 3.2 数据槽合同

| 槽 ID | 文件数 | 文件要求 | profile `expected` 字段 |
|---|---:|---|---|
| `resonancePlaybackAudio` | 1 | `mp3`、`m4a`、`wav`；共振领域真实导入与播放准备使用的音频。 | `minimumDurationSeconds`（可选，音频时长下限（秒）） |
| `resonancePlaybackSubtitle` | 1 | `lrc`；与共振测试音频关联的 UTF-8 LRC 字幕。 | `lines`（必填，预期字幕文本数组）<br>`cues`（可选，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatAudioMp3` | 1 | `mp3`；真实 MP3 音频文件。 |  |
| `resonanceFormatAudioFlac` | 1 | `flac`；真实 FLAC 音频文件。 |  |
| `resonanceFormatAudioWav` | 1 | `wav`；真实 WAV 音频文件。 |  |
| `resonanceFormatAudioAac` | 1 | `aac`；真实 AAC 音频文件。 |  |
| `resonanceFormatAudioM4a` | 1 | `m4a`；真实 M4A 音频文件。 |  |
| `resonanceFormatAudioOgg` | 1 | `ogg`；真实 Ogg 音频文件。 |  |
| `resonanceFormatVideoMp4` | 1 | `mp4`；含音轨、供原生抽取的真实 MP4 视频文件。 |  |
| `resonanceFormatVideoMov` | 1 | `mov`；含音轨、供原生抽取的真实 MOV 视频文件。 |  |
| `resonanceFormatVideoMkv` | 1 | `mkv`；含音轨、供原生抽取的真实 MKV 视频文件。 |  |
| `resonanceFormatVideoAvi` | 1 | `avi`；含音轨、供原生抽取的真实 AVI 视频文件。 |  |
| `resonanceFormatCoverJpeg` | 1 | `jpeg`、`jpg`；真实 JPEG 封面图像。 |  |
| `resonanceFormatCoverPng` | 1 | `png`；真实 PNG 封面图像。 |  |
| `resonanceFormatCoverTiff` | 1 | `tiff`；真实 TIFF 封面图像。 |  |
| `resonanceFormatCoverGif` | 1 | `gif`；真实 GIF 封面图像。 |  |
| `resonanceFormatCoverWebp` | 1 | `webp`；真实 WebP 封面图像。 |  |
| `resonanceFormatSubtitleSrt` | 1 | `srt`；真实 SRT 字幕文件。 | `lines`（必填，预期解析出的字幕文本数组）<br>`cues`（必填，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatSubtitleVtt` | 1 | `vtt`；真实 WebVTT 字幕文件。 | `lines`（必填，预期解析出的字幕文本数组）<br>`cues`（必填，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatSubtitleLrc` | 1 | `lrc`；真实 LRC 字幕文件。 | `lines`（必填，预期解析出的字幕文本数组）<br>`cues`（必填，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatSubtitleSub` | 1 | `sub`；真实 Micro DVD 字幕文件。 | `lines`（必填，预期解析出的字幕文本数组）<br>`cues`（必填，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatSubtitleStl` | 1 | `stl`；真实 Spruce STL 字幕文件。 | `lines`（必填，预期解析出的字幕文本数组）<br>`cues`（必填，按时间点断言的 [{atMs, text}] 数组） |
| `resonanceFormatScriptPdf` | 1 | `pdf`；真实 PDF 台本文件。 |  |

数据槽不以“可复用媒体能力”命名，也不预留没有测试用例归属的通用槽。新增测试能力时，先在对应 Dart 注册表中新增最小槽和场景，再生成本文档，最后准备 profile。
<!-- GENERATED: flutter-fixture-protocol:end -->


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

### 普通 Flutter 测试

普通测试不下载文件，也不直接读取 profile 路径。CI 或开发者先用
`fixture_fetch.sh` 将所选场景的槽下载到主机缓存，再由
`FixtureTestStore` 和领域准备器复制进本条测试独占的临时 imports 目录：

```dart
final prepared = await ResonanceFixtureScenarios.preparePlayback(
  fixtureStore: FixtureTestStore(FixtureTestStoreConfig.fromEnvironment()),
  scenario: FlutterFixtureScenario.resonancePlayback,
  repository: repository,
  importDirectory: imports,
);
```

因此编写真实素材测试时只做两件事：引用已经注册的 `FlutterFixtureScenario`，并断言
`prepared` 或正式业务状态；不得在测试中填写 profile 名、文件路径、URL 或 SHA。

执行入口会从 env 文件中的场景配置自动推导数据槽。先在
`scripts/fixture.env`（或 `FIXTURE_ENV_FILE` 指向的文件）配置数据来源：

```bash
FIXTURE_BASE_URL="<素材服务地址>"
FLUTTER_FIXTURE_PROFILE="flutter-developer-local"
# 本地可留空；非空时校验 profile JSON。
FLUTTER_FIXTURE_PROFILE_SHA256=""
# CI 设为 1 时强制要求上面的 SHA。
FLUTTER_REQUIRE_PROFILE_SHA256="0"
FIXTURE_CACHE_DIR="build/test-fixtures"
```

再在 `scripts/flutter_test.env`（或 `TEST_ENV_FILE` 指向的文件）配置执行范围：

```bash
# 通过测试文件或目录选择；脚本自动推导场景和数据槽。
FLUTTER_FIXTURE_TEST_PATHS="test/real_fixtures/resonance"
# 可选：仅运行上述路径内测试名匹配该正则的用例。
FLUTTER_FIXTURE_TEST_NAME_REGEX="resonance\\.format\\.(audio|video)\\..*"
```

随后直接运行：

```bash
bash scripts/flutter_fixture_test.sh
```

`FLUTTER_FIXTURE_TEST_PATHS` 留空会执行全部带 `real-fixture` tag 的普通测试，因而
profile 必须覆盖所有已注册场景；填写路径时，脚本只准备其在 Flutter 场景注册表中关联的
槽。`FLUTTER_FIXTURE_TEST_NAME_REGEX` 只进一步缩小所选路径内的测试名范围，不会扩大 fixture
场景或槽位范围。路径没有关联场景、路径不存在、或 profile 缺少对应槽都会失败。
脚本不启动 adb、不依赖 Patrol。

<br>
<br>

## 6. 新增或替换数据的方法

- **仅替换同一角色的文件**：只修改或新建 profile 中该槽的 `path`、`sha256` 和允许变化的 `expected` 值。
- **一个文件复用给多个测试**：让 profile 中多个测试专属槽指向同一 `path` 和 SHA；测试代码不预先决定是否复用。
- **一个测试需要多个文件**：为该用例场景列出全部最小输入槽；profile 分别绑定这些槽。
- **新增测试能力**：先更新 Dart 槽/场景注册表和其单元测试，再运行协议生成器，最后准备 profile；不能只在 profile 中凭空添加用例名。
- **变更数据结构**：新建 profile ID；CI 用 profile SHA 锁定其内容。

### 普通测试与数据准备的协作顺序

1. **编写测试能力**：先注册专属 `FixtureSlot` 与 `FixtureScenario`，更新协议单测和本文档；测试代码只通过场景与普通测试侧领域准备器取数据。
2. **准备数据**：数据维护者按本协议在 `test_fixtures/profiles/<profile>.json` 中把已注册槽绑定到实际 `path`、SHA 和 `expected`，运行 `bash scripts/fixture.sh hash`、`verify`。
3. **运行测试**：用 `scripts/flutter_fixture_test.sh` 按场景下载、校验并执行；脚本通过 `tool/fixture_scenario_slots.dart` 从注册表推导槽，避免维护第二份“测试到文件”的映射。

没有注册槽时，profile 中的未知槽可为未来版本预先保留，但当前测试不会引用它；不能以 profile 路径或文件名代替注册。
