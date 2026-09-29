# UI 组件与无障碍约定

供 Agent 与开发者在新增/修改 Flutter UI 时统一语义（Semantics）与交互组件用法，便于 TalkBack / VoiceOver 正确朗读，也便于自动化测试定位控件。

共享组件优先放在 `lib/shared/widgets/`，业务页内联控件也应遵守下列规则。

**实施原则**：优先在共享封装（`PinCodeInput`、`OmaoTabBar`、`OmaoDialogFrame`、`ProfileMenuItem` 等）内统一语义；业务页只在未封装场景下按本文补 `Semantics`。标准 Material 控件（带 `decoration.labelText` 的 `TextField`、`ListTile` 等）优先用内置语义，避免重复包裹。

**无障碍 vs 自动化**：`label` 面向读屏（中文、随文案）；`identifier` 面向 Patrol / E2E（稳定、英文路径，见第 11 节）。二者可同时存在，**不可互相替代**。

**文档结构**

1. **第 1–12 节**：按控件类型的约定正文（连续编号）。
2. **附录 A**：共享组件 → 章节索引。
3. **附录 B**：Agent 自检清单（覆盖第 1–12 节全文，改 UI 时按场景勾选）。
4. **附录 C**：待办清单（相对已改共享封装仍缺的 Semantics 缺口）。

---

## 1. 可点击自定义控件 (Buttons & Clickables)

凡非 Material 标准 `ElevatedButton` / `TextButton` / `IconButton`，而是用 `GestureDetector`、`PressableScale`、自定义 Container 等实现的**可点击区域**，必须包一层 `Semantics`：

```dart
Semantics(
  button: true,
  label: '确认导入',           // 中文动作名，与 UI 文案一致或更明确
  enabled: onTap != null,      // 禁用时设为 false
  onTap: enabled ? onTap : null,
  child: PressableScale(
    onTap: enabled ? onTap : null,
    enabled: enabled,
    child: ...,
  ),
)
```

**约定**

- `button: true` 表示这是一个按钮，而非普通容器。
- `label` 使用**中文**，描述用户点击后会发生的动作（如「保存」「返回」「连接设备」），不要用英文 key 或资源文件名。
- 可见文案与 `label` 一致时，可对子树使用 `ExcludeSemantics` 避免重复朗读（见第 5 节）。
- 禁用态：`enabled: false`，且不要响应 `onTap`。

**参考实现**：`lib/shared/widgets/omao_back_button.dart`（图标按钮 + 显式 `semanticLabel`）。

**参考实现**：`PurpleGradientButton`（第 12 节参数）；`PressableScale` 保持无语义（第 12 节分层）。

---

## 2. 纯图标按钮 (Icon-only Buttons)

只有图标、没有可见文字的按钮（返回、关闭、更多、播放/暂停等）**必须**显式提供 `label`，**不能**依赖 `Image.asset` 路径、`AppIcons.xxx` 枚举名或 SVG 文件名。

```dart
// ❌ 错误：无 label，读屏只能读到「图片」或静音
GestureDetector(
  onTap: onClose,
  child: AppIcons.icon(AppIcons.close2, size: 24),
)

// ✅ 正确
Semantics(
  button: true,
  label: '关闭',
  child: GestureDetector(
    onTap: onClose,
    child: AppIcons.icon(AppIcons.close2, size: 24),
  ),
)
```

图标 + 旁边有 Text 时，通常只需对整行包一层 `Semantics(button: true, label: '…')`，或对 Text 保留语义、对 Icon 使用 `ExcludeSemantics`。

---

## 3. 选中 / 勾选态 (Selection & Toggles)

Tab、列表项、开关、多选等需要表达「当前是否选中」时，使用 Semantics 状态字段，而不仅是改颜色：

```dart
Semantics(
  button: true,
  label: '波形：轻柔',
  selected: isSelected,       // Tab、列表单选
  checked: isChecked,         // 多选 checkbox 场景（与 selected 二选一或按 Material 语义）
  enabled: true,
  child: ...,
)
```

**约定**

- 单选列表 / Tab：`selected: true/false`。
- 多选勾选：`checked: true/false`（或使用标准 `Checkbox` / `Switch`，自带语义）。
- 选中态变化若需即时通知读屏，配合第 6 节 `SemanticsService.announce` 或 `liveRegion`（见下）。
- 自定义 `OmaoTabBar` 的 Tab 项见 **第 10 节**（需 `button + label + selected`）。

---

## 4. 滑块 (Sliders & Range Controls)

控制器强度、进度等滑块需可读当前数值与范围。项目内封装见 `lib/shared/widgets/scaling_slider.dart`（视觉层）；**语义层**调用方或封装应补充：

```dart
Semantics(
  slider: true,
  label: '震动强度',           // 通道或用途
  value: '$current',          // 当前值（字符串，便于读屏）
  increasedValue: '${current + step}',
  decreasedValue: '${current - step}',
  onIncrease: () => _bump(+step),
  onDecrease: () => _bump(-step),
  child: ScalingSlider(
    value: current,
    min: min,
    max: max,
    onChanged: onChanged,
  ),
)
```

**约定**

- 必须能关联 `min` / `max` 含义（通过 `label` 说明单位，如「0 到 100」）。
- 若使用 Material `Slider` 且子组件无自定义 semantics，至少在外层提供 `label`。
- 拖动过程中避免每一帧 `announce`；在 `onChangeEnd` 时可选择announce 最终值（见第 6 节）。

---

## 5. 装饰层：ExcludeSemantics & Noise Exclusion

纯装饰、不应被读屏读出的内容用 `ExcludeSemantics` 包起来，避免噪音：

- 背景图、渐变、阴影、装饰性 SVG
- 与外层 `Semantics.label` **重复**的可见 Text（由外层统一朗读时）
- 列表项里已合并语义后的冗余 Icon

```dart
Semantics(
  button: true,
  label: '删除',
  child: Row(
    children: [
      ExcludeSemantics(child: AppIcons.icon(AppIcons.trash, size: 20)),
      ExcludeSemantics(
        child: Text('删除', style: ...), // 外层 label 已覆盖
      ),
    ],
  ),
)
```

**注意**：不要对唯一信息源使用 `ExcludeSemantics`（例如仅有图标、没有 label 时不能 exclude 图标）。

### MergeSemantics（可选，默认不用）

`MergeSemantics` 会把子树里**已有的**语义节点合并成**父节点一个**（读屏通常按子节点顺序拼接）。与「显式 `label` + `ExcludeSemantics`」是两种合成方式：

| 方式 | 适用 |
|------|------|
| **显式 `label` + `ExcludeSemantics`**（**默认，优先**） | 列表项、Tab、按钮；需要固定中文句式（如「消息，3 条未读」「合集：夜语，12 首」） |
| **`MergeSemantics`** | 简单只读 `Row`/`Column` 内仅 2–3 个展示用 `Text`、无子级独立点击，且接受系统合并顺序 |

```dart
// ✅ 默认：显式 label，子节点 exclude（列表项、菜单行等）
Semantics(
  button: true,
  label: '合集：夜语，12 首',
  child: Row(
    children: [
      ExcludeSemantics(child: Text('夜语')),
      ExcludeSemantics(child: Text('12 首')),
    ],
  ),
)

// ⚠️ 可选：仅当子 Text 自带语义、且不需定制句式时
MergeSemantics(
  child: Semantics(
    button: true,
    child: Row(
      children: [
        Text('夜语'),
        Text('12 首'),
      ],
    ),
  ),
)
```

**不要用 `MergeSemantics`**

- 整页 `ListView` / `CustomScrollView` / 长 `Column`（与第 8 节 item 层语义冲突）
- 子树内有**多个可点击**控件（合并后只剩一个节点，「删除」「更多」等会丢失）
- 需要角标、状态并入 label 的固定表述（见第 8、10 节）——用手写 `label` 更稳

**与 `ExcludeSemantics` 的分工**：exclude = 不该被读到；merge = 都要读到但合成一条——本项目**多数场景用手写 label 代替 merge**。

---

## 6. 动态提示（Toast / 播放状态 / 异步结果）(Live Regions & Announcements)

短提示、不聚焦的反馈（导入成功、蓝牙断开、开始播放等）应通知读屏，避免用户看不到 Toast：

```dart
import 'package:flutter/semantics.dart';

// 方式 A：一次性播报（Toast、Snackbar 弹出后）
SemanticsService.announce('导入完成', TextDirection.ltr);

// 方式 B：区域内状态变化（播放/暂停、连接状态）
Semantics(
  liveRegion: true,
  label: isPlaying ? '正在播放' : '已暂停',
  child: ...,
)
```

**约定**

| 场景 | 推荐 |
|------|------|
| `OmaoToast` / 操作成功失败 | 展示 UI 的同时调用 `SemanticsService.announce` |
| 播放器播放态、BLE 连接态 | 状态文本容器设 `liveRegion: true`，或状态切换时 `announce` |
| 标准 `AlertDialog` / `showDialog` | 依赖 Material 标题语义，通常无需额外 announce |
| **自定义** `OmaoDialogFrame` / BottomSheet | 打开时建议 announce 标题（见第 9 节）；勿与 Toast announce 重复 |
| 高频变化（进度条每秒更新） | **不要**连续 announce；仅在开始/暂停/结束等离散事件 announce |

封装 Toast 时可在 `lib/shared/widgets/omao_toast.dart` 内统一加 announce，避免业务方遗漏。

---

## 7. 文本输入框（TextField / 验证码 / PIN）

auth、feedback、import、波形命名等场景大量使用 `TextField`、`AuthUnderlineField`、`PinCodeInput`、`VerificationCodeInput`。输入框是读屏用户的高频交互，必须在**封装层**统一语义。

### 通用 TextField / AuthUnderlineField

**约定**

- `label` / `hintText` / 可见 placeholder **中文一致**（如 hint 为「请输入手机号」，语义标签也用「手机号」）。
- 优先使用 `InputDecoration` 的 `labelText` / `hintText`，Material 会自动生成读屏语义；**不要**再外层重复包一层同义 `Semantics`。
- `AuthUnderlineField`（`auth_chrome.dart`）应在封装内保证：有 `label` 时作为字段名；`hintText` 与读屏一致。

```dart
TextField(
  decoration: InputDecoration(
    labelText: '手机号',
    hintText: '请输入手机号',
    errorText: phoneError, // 读屏会朗读错误
  ),
  keyboardType: TextInputType.phone,
)
```

### 密码框

- `obscureText: true` 时，读屏应识别为密码输入（Material `TextField` 通常自动处理）。
- 自定义密码框需在 `Semantics` 或 `decoration.labelText` 中明确 **「密码」**，不要用「请输入」 alone。
- 显示/隐藏密码的图标按钮：单独 `Semantics(button: true, label: '显示密码' / '隐藏密码')`（见第 2 节）。

### 错误提示

- 优先 `InputDecoration.errorText`（Material 会关联到字段）。
- 字段外全局错误（如表单级提示）可用：

```dart
Semantics(
  liveRegion: true,
  label: '错误：验证码不正确',
  child: Text('验证码不正确', ...),
)
```

- 错误**首次出现**时可 `SemanticsService.announce('错误：…')`；同一错误重复校验失败不要连续 announce。

### 验证码 / PIN（PinCodeInput、VerificationCodeInput）

**不要**让读屏把 6 个空框读成 6 个无意义「编辑框」。封装层应：

```dart
Semantics(
  textField: true,
  label: '6 位验证码',        // 或「6 位 PIN 码」
  hint: '逐位输入',
  child: /* 内部隐藏 TextField + 视觉格子 */,
)
```

**约定**

- `label` 含**位数与用途**（「6 位验证码」「4 位 PIN 码」）。
- 视觉格子用 `ExcludeSemantics` 包起来，避免逐个朗读。
- 输入完成（`onCompleted`）可选 announce「验证码已输入完成」（勿朗读具体数字）。

**参考实现**：`pin_code_input.dart`、`verification_code_input.dart`、`AuthUnderlineField`（第 12 节参数）。

---

## 8. 列表项与可滚动内容（ListTile / 自定义 Tile）

共鸣列表、合集卡片、消息、个人中心菜单（`ProfileMenuItem`、`AudioEntryTile`、`CollectionCard`、`MessageCard` 等）是主界面核心。语义应在 **item 层**，不要包整页 `ListView`。

### 一行 = 一个语义节点

```dart
Semantics(
  button: true,                    // 可点击进入详情用 button；纯导航也可用 link
  label: '合集：夜语，12 首',
  child: CollectionCard(...),
)
```

**约定**

- `label` **合并**主信息：`标题 + 副标题 + 状态`（如「消息：系统通知，未读」「音频：星夜，已下载」）。**优先显式 `label` 字符串**，少用 `MergeSemantics`（见第 5 节）。
- 行内装饰 Icon、箭头 `ExcludeSemantics`；信息已并入 `label` 时子 `Text` 也可 exclude。
- **不要**对整页 `ListView` / `CustomScrollView` 包 `Semantics`；**每个 item 一个节点**。

### 多选模式

```dart
Semantics(
  button: true,
  checked: isSelected,
  label: '音频：星夜${isSelected ? '' : ''}',
  child: ...,
)
```

- 多选：`checked: true/false` + label 含标题。
- 全选/反选：独立按钮，label 为「全选」「取消全选」。

### 左滑 / 长按 / 更多菜单

-  swipe 露出操作：每个操作独立 `Semantics(button: true, label: '删除')`。
- 「更多」图标：`label: '更多操作'`，打开菜单后菜单项各自有 label（`PopupMenuItem` 通常自带）。

**参考实现**：`ProfileMenuItem`（`semanticLabel` 可合并状态，如「暗色模式，已开启」）。

---

## 9. 弹窗 / BottomSheet / 路由焦点

项目大量使用 `OmaoDialogFrame`、`showDialog`、`showModalBottomSheet`（导入来源、播放设置、设备激活等）。标准 Material 弹层与自定义弹层需区分处理。

### 标题与结构

**标准 `AlertDialog` / `showDialog`**

- 使用 `title` / `content` 即可，Material 会处理 modal 语义与焦点陷阱。
- 标题 Text 可额外标记：

```dart
Semantics(
  header: true,
  child: Text('确认删除'),
)
```

**自定义 `OmaoDialogFrame`**

- 弹窗内**第一个可见标题**应 `Semantics(header: true, label: '…')`。
- 打开自定义 Dialog / BottomSheet 时，建议 **announce 标题一次**（与 Toast 区分：仅 modal 打开时）：

```dart
WidgetsBinding.instance.addPostFrameCallback((_) {
  SemanticsService.announce('确认删除', TextDirection.ltr);
});
```

- **优先**走 `showOmaoConfirmDialog` / `showOmaoSuccessDialog`：标题 announce、取消/确定语义已在封装内处理，业务方勿再重复 announce。
- **仅使用底板 `OmaoDialogFrame`、自行拼内容时**：必须在业务侧自行补标题 `header`、打开时 announce，以及关闭/确认按钮的中文 `label`（+ 关键路径 `identifier`）；`OmaoDialogFrame` 本身不提供这些语义。

### 焦点（合理预期 + 验收）

Flutter / Material 对 `showDialog`、`showModalBottomSheet` **大多**会自动：

- 打开时将焦点移入 modal；
- 关闭后将焦点还原到触发控件。

**文档约定（非强制代码实现）**：

- 自定义 Dialog 封装完成后，在 **TalkBack / VoiceOver 真机验收**时确认：打开 → 首焦点在标题或主按钮；关闭 → 焦点回到触发按钮。
- 若验收失败，再在封装层用 `FocusScope` / `requestFocus` 补救，**不在每个业务页单独处理**。

### 关闭方式

| 类型 | 读屏用户如何关闭 |
|------|------------------|
| `barrierDismissible: true` | Android 系统返回键 / iOS 下滑（Sheet）；读屏仍应提供明确「关闭」「取消」按钮 |
| 仅 barrier 关闭、无按钮 | **禁止**（自定义 Dialog 必须有关闭或取消按钮，带中文 label） |
| BottomSheet | 顶部拖拽条为装饰，需 `ExcludeSemantics`；提供「关闭」或完成按钮 |

**约定**：凡 `OmaoDialogFrame` 弹窗，**至少一个**带 `Semantics(button: true, label: '取消'/'关闭')` 的退出路径；不要只靠点遮罩关闭。

---

## 10. 导航与页面结构（OmaoTabBar + 页面标题）

`OmaoTabBar`（`home_screen.dart`）为**自定义 Tab**，不是 Material `TabBar`，第 3 节 `selected` 不足以覆盖，需在本节单独约定。

### OmaoTabBar

每个 Tab 项：

```dart
Semantics(
  button: true,
  label: unreadCount > 0 ? '消息，$unreadCount 条未读' : '消息',
  selected: currentIndex == 1,
  child: _TabItem(...),
)
```

**约定**

| Tab | label 示例 |
|-----|------------|
| 主页 | `主页` |
| 消息 | `消息` 或 `消息，3 条未读`（角标合并进 label，角标本身 `ExcludeSemantics`） |
| 我的 | `我的` |

- `button: true` + `selected: true/false`（与第 3 节一致）。
- 图标 `ExcludeSemantics`；**label 用中文 Tab 名**，不用 icon 资源名。

**参考实现**：`omao_tab_bar.dart`（`tab.home` / `tab.message` / `tab.profile`）。

### 页面主标题

- 页面顶部大标题（如「我的」「沉浸播放」）建议：

```dart
Semantics(
  header: true,
  child: Text('我的', style: ...),
)
```

- 便于读屏「按标题导航」快速定位页面。
- AppBar 自带 `title` 时通常无需重复包 header。

---

## 11. 自动化测试定位（Patrol / E2E）

项目已接入 [Patrol](https://patrol.leancode.co/)（`pubspec.yaml`、`patrol_test/`）。Patrol 基于 `flutter_test`，可用 `find.bySemanticsIdentifier` / `find.bySemanticsLabel` / `find.byKey` 定位控件。

### 三层定位，分工不同

| 机制 | 用途 | Patrol 示例 |
|------|------|-------------|
| **`Semantics.label`**（中文） | 读屏；**文案稳定**时可辅助断言 | `await $(find.bySemanticsLabel('确认导入')).tap()` |
| **`Semantics.identifier`**（**E2E 首选**） | 稳定 test id，不随文案改版变化 | `await $(find.bySemanticsIdentifier('resonance.import.confirm')).tap()` |
| **`Key` / `ValueKey`** | Widget 重建、动画切换；widget test | `await $(#import-top-bar).tap()`（Patrol 语法） |

**约定**

- **关键交互**（登录、导入、连接设备、Tab 切换、弹窗主按钮等）在 `Semantics` 上同时提供 **`label`（中文）+ `identifier`（稳定）**。
- **`identifier` 不用中文**，也不替代 `label`；读屏仍只依赖 `label`。
- **不要**把可见 `Text` 字符串当作唯一 E2E 定位（文案、多语言、列表重复项易碎）。
- 列表项：`identifier` 带唯一后缀，如 `resonance.collection.item.$collectionId`。
- `ValueKey` 继续用于 `AnimatedSwitcher` 等**重建身份**（现有 `import_screen` 等用法）；**新写的 E2E 锚点优先 `Semantics.identifier`**，避免与动画 Key 混用同一字符串。

### 命名规范

主页入口按信息架构分层命名：一级入口使用 `home.menu.<feature>`，二级页使用
`exploration.menu.<feature>`。例如首页“设备控制”为
`home.menu.controller`，首页“体感探索”为 `home.menu.exploration`；体感探索页内
“沉浸播放”和“联动音声功能演示”分别为 `exploration.menu.resonance` 与
`exploration.menu.linked-audio-demo`。不要继续为二级入口使用 `home.menu.*`。

格式：**`feature.screen.control`**，全小写，`.` 分段，多词段用 kebab：

```
auth.login.submit
auth.login.phone-field
resonance.import.confirm
resonance.import.top-bar
controller.connection.start
profile.feedback.submit
tab.resonance
tab.controller
```

- `feature`：与 `lib/features/` 域一致（`auth`、`resonance`、`controller`、`profile`、`story`…）。
- `screen`：页面或步骤（`login`、`import`、`connection`…）。
- `control`：控件角色（`submit`、`close`、`search-bar`…）。
- 动态列表：`…item.$id` 或 `…item.$index`（优先业务 id）。

### 代码示例

```dart
Semantics(
  button: true,
  label: '确认导入',
  identifier: 'resonance.import.confirm',
  child: PurpleGradientButton(...),
)

// 共享组件：封装层暴露可选参数，与 semanticLabel 并列（第 12 节）
class PurpleGradientButton extends StatelessWidget {
  const PurpleGradientButton({
    required this.text,
    this.semanticLabel,
    this.semanticsIdentifier,
    ...
  });
}
```

### 何时必须加 identifier

| 场景 | 要求 |
|------|------|
| 登录 / 注册 / 验证码 / 实名 | 主按钮、输入框、Tab |
| 导入流程各步 | 顶部栏、确认、取消、结果页 |
| BLE 连接 / 控制器 | 连接、断开、强度滑块 |
| 底部 `OmaoTabBar` | 各 Tab |
| 自定义 Dialog / Sheet | 确认、取消、关闭 |

纯装饰、一次性布局、无交互节点**不必**加 identifier。

### 与现有 Key 的关系

仓库内已有部分 `ValueKey('import-top-bar')` 等，多为步骤切换或 widget test。**新 E2E 锚点统一走 `Semantics.identifier`**；若同一控件已有 Key 且需 Patrol 覆盖，在对应 `Semantics` 上补 identifier，**命名与 Key 字符串对齐**即可（如 Key `import-top-bar` → identifier `resonance.import.top-bar`）。

---

## 12. 共享组件语义 API 与分层

带明确交互含义的共享组件（`PurpleGradientButton`、`OmaoTabBar`、`PinCodeInput`、`OmaoDialogActionButton` 等）在**封装内**统一实现 Semantics；对外 API 与 `OmaoBackButton.semanticLabel` 对齐，便于业务方只传参、避免每页重复包裹。

### 对外参数

| 参数 | 类型 | 说明 |
|------|------|------|
| `semanticLabel` | `String?` | 读屏用中文；规则见下 |
| `semanticsIdentifier` | `String?` | Patrol / E2E；命名见第 11 节 |

**`semanticLabel` 默认值**

- 有可见主文案的控件：`semanticLabel ?? text`（或 `title`、`label` 等同义字段）
- 纯图标控件：`semanticLabel` **必填**（无合理默认）

**`semanticsIdentifier`**

- 第 11 节「何时必须加 identifier」所列关键交互：**必填**
- 其余交互：可选

### 封装内实现

```dart
Semantics(
  button: true, // 或 textField / slider / header 等，见上文各节
  label: semanticLabel ?? defaultLabel,
  identifier: semanticsIdentifier,
  enabled: enabled,
  onTap: enabled ? onTap : null,
  child: /* 子树；与 label 重复的 Text / Icon 用 ExcludeSemantics */,
)
```

- 可见文案已与 `label` 一致时，对子 `Text` / 装饰 `Icon` 使用 `ExcludeSemantics`（第 5 节）。
- 禁用态：`enabled: false`，且不响应 `onTap`。

### 分层：谁负责语义

| 层级 | 示例 | 是否包 Semantics |
|------|------|------------------|
| **交互原语（无业务含义）** | `PressableScale` | **否** — 仅按压动画，由上层封装提供语义 |
| **有业务含义的共享封装** | `PurpleGradientButton`、`OmaoDialogActionButton`、`OmaoTabBar` 项、`PinCodeInput` | **是** — 封装内实现，暴露 §12 参数 |
| **Material 标准控件** | 带 `decoration.labelText` 的 `TextField`、`ListTile` | **用内置语义**，勿外层重复包 |
| **业务页未封装 UI** | 裸 `GestureDetector` + 自定义布局 | **是** — 按第 1–2 节在调用处补 |

`PressableScale` 作为底层壳**不**新增 `semanticLabel` 参数；语义放在其上的业务向封装。

### 回归抽检路径

新增或改动共享组件语义、或改动 auth / 主导航 / 全局弹层时，在真机（TalkBack / VoiceOver）上走通以下路径，确认焦点、中文 `label`、Toast/弹窗播报正常，**不必全 App 回归**：

1. 启动 → 登录 / 验证码（auth）
2. 进入主页 → 切换底部 Tab（含消息未读角标若有）
3. 触发一次 `showOmaoConfirmDialog`（如删除确认）
4. 触发一次 `OmaoToast`（成功或失败）

### Patrol 与测试

与第 11 节一致，补充执行约定：

- E2E 定位**首选** `find.bySemanticsIdentifier`；文案稳定时可辅助 `find.bySemanticsLabel`
- **`ValueKey`** 仅用于 Widget 重建 / 步骤切换；**不**用 Key 充当新 E2E 锚点
- 新增或重构共享组件语义时，建议补 1 条 `patrol_test/` 或 widget test 防回归

---

## 附录 A. 共享组件索引

按组件快速跳转到上文约定章节（**不是**某一节的子内容）。

| 组件 | 路径 | 语义约定章节 |
|------|------|-------------|
| 返回按钮 | `omao_back_button.dart` | 1、2、12（已实现） |
| 按压缩放 | `pressable_scale.dart` | 12（不包 Semantics） |
| 渐变主按钮 | `purple_gradient_button.dart` | 1、11、12（已实现） |
| 滑块 | `scaling_slider.dart` | 4、12（已实现） |
| PIN 输入 | `pin_code_input.dart` | 7、12（已实现） |
| 验证码输入 | `verification_code_input.dart` | 7、12（已实现） |
| 认证输入框 | `auth_chrome.dart` → `AuthUnderlineField` | 7、12（已实现） |
| 底部 Tab | `omao_tab_bar.dart` | 3、10、11、12（已实现） |
| 菜单行 | `profile_menu_item.dart` | 8、12（已实现） |
| 对话框底板 | `omao_dialog.dart` → `OmaoDialogFrame` | 9、11、12（底板无自动 announce；优先 `showOmaoConfirmDialog` / `showOmaoSuccessDialog`。仅用底板自拼内容时须自行补标题 header、打开 announce、关闭/确认按钮语义） |
| Toast | `omao_toast.dart` | 6、12（已实现：`TopBannerToast` announce） |

---

## 附录 B. Agent 自检清单（全文）

新增或改动 UI 时，对照**本文第 1–12 节全部约定**勾选，而不是只核对某一节。按场景选用相关分组即可。

**通用（第 1–6 节）**

- [ ] 自定义可点击区域有 `Semantics(button: true, label: 中文…, enabled: …)`
- [ ] 纯图标按钮有显式中文 `label`，未依赖资源文件名
- [ ] Tab/选项有 `selected` 或 `checked`
- [ ] 滑块有 `label` 与可读数值（或 `slider: true` + value 描述）
- [ ] 装饰性节点已 `ExcludeSemantics`，且无信息丢失
- [ ] 未对含多个可点击子控件的区域使用 `MergeSemantics`；列表项优先显式 `label` 而非 merge
- [ ] Toast / 关键状态变化有 `SemanticsService.announce` 或 `liveRegion`

**输入（第 7 节）**

- [ ] 输入框 label/hint 中文一致；密码框可读作「密码」
- [ ] 错误用 `errorText` 或 `liveRegion` + 必要时 announce
- [ ] PIN/验证码为单一语义节点（含位数说明），视觉格子已 exclude

**列表（第 8 节）**

- [ ] 每个 list item 一个语义节点，label 合并标题+状态
- [ ] 多选有 `checked`；更多/左滑操作有独立 label
- [ ] 未对整页 ListView 包 Semantics

**弹窗（第 9 节）**

- [ ] 自定义 Dialog/Sheet 标题有 `header` 或等价 label
- [ ] 有关闭/取消按钮（中文 label），不依赖仅点遮罩
- [ ] 自定义 modal 打开时封装层 announce 标题（若已接入 `OmaoDialogFrame`）

**导航（第 10 节）**

- [ ] `OmaoTabBar` 每项 `button + label + selected`，未读合并进 label
- [ ] 页面主标题 `Semantics(header: true)`（无 AppBar 时）

**自动化（第 11–12 节，Patrol / E2E）**

- [ ] 关键路径控件有 `Semantics.identifier`（与中文 `label` 并存）
- [ ] identifier 命名符合 `feature.screen.control`；列表项含唯一后缀
- [ ] 未用英文 identifier 代替中文 `label`；未仅靠可见文案作唯一定位
- [ ] 共享封装已暴露或内置 `semanticLabel` / `semanticsIdentifier`（第 12 节）；`PressableScale` 未误包语义

---

## 相关文档

- 文档总索引：[README.md — 文档](../README.md#文档)
- Agent 项目指南：[AGENTS.md](./AGENTS.md)
- 主题与图标：`lib/core/theme/app_colors.dart`、`lib/core/theme/app_icons.dart`
