
# 统一顶部栏组件 OmaoAppBar

<br>

## 1. 组件说明

### 1.1 功能

统一所有 Flutter 页面顶部栏的公共行为和几何参数，保留以下页面自定义能力：

- 播放器标题的滚动、渐隐和双行内容；
- 根据页面状态切换标题 Widget；
- 顶部栏右侧放置导入、保存、刷新等自定义按钮或图标；
- 播放器、控制器使用透明顶部栏并透出 body 背景；
- 页面需要时使用白色或深色返回键 asset；
- 对标题宽度进行明确约束，避免标题覆盖返回键或右侧操作。

组件统一使用 Flutter `AppBar` 作为承载容器，由页面通过插槽传入内容，不再由每个页面重复实现返回键、标题居中和左右间距。

本内容不涉及 Unity 模块。

<br>

### 1.2 组件接口

```dart
class OmaoAppBar extends StatelessWidget implements PreferredSizeWidget {
  const OmaoAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions = const [],
    this.backStyle = OmaoBackStyle.dark,
    this.showBackButton = true,
    this.onBack,
    this.toolbarHeight = 56,
    this.topPadding = 0,
    this.leadingLeft = 20,
    this.leadingWidth,
    this.backButtonSize = 40,
    this.titleHorizontalPadding = 8,
    this.titleFontSize = 18,
    this.backgroundColor = Colors.transparent,
    this.foregroundColor,
    this.titleTextStyle,
    this.elevation = 0,
    this.scrolledUnderElevation = 0,
    this.centerTitle = true,
    this.primary = true,
    this.semanticLabel,
    this.semanticsIdentifier,
  });

  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final OmaoBackStyle backStyle;
  final bool showBackButton;
  final VoidCallback? onBack;
  final double toolbarHeight;
  final double topPadding;
  final double leadingLeft;
  final double? leadingWidth;
  final double backButtonSize;
  final double titleHorizontalPadding;
  final double titleFontSize;
  final Color backgroundColor;
  final Color? foregroundColor;
  final TextStyle? titleTextStyle;
  final double elevation;
  final double scrolledUnderElevation;
  final bool centerTitle;
  final bool primary;
  final String? semanticLabel;
  final String? semanticsIdentifier;
}
```

`extendBodyBehindAppBar` 不属于 `OmaoAppBar`，应由外层 `Scaffold` 配置；这样可以避免顶部栏组件反向控制页面 body 的布局行为。

标题采用互斥校验：`title` 和 `titleWidget` 只能设置一个，二者都为空时允许顶部栏只有返回键和 actions。

```dart
enum OmaoBackStyle {
  dark,
  white,
}
```

`backStyle` 的资源映射：

| 样式 | 资源 |
|---|---|
| `OmaoBackStyle.dark` | `AppIcons.backButtonDark` |
| `OmaoBackStyle.white` | `AppIcons.backButtonWhite` |

<br>

### 1.3 统一几何标准

普通页面默认值：

| 项目 | 默认值 | 说明 |
|---|---:|---|
| toolbar 高度 | 56px | 与 Material `AppBar` 默认高度一致 |
| 返回键显示尺寸 | 40×40px | 与两个返回键 SVG 的原始画布一致 |
| 返回键左侧距离 | 20px | 通过 `leadingWidth: 60` 和 leading 内部左 padding 实现 |
| 标题水平保护距离 | 8px | 防止标题贴近返回键或 actions |
| 背景 | 透明 | 普通页面继续透出页面背景 |
| elevation | 0 | 不显示底部阴影 |


- 页面可根据情况在约束边界内自定义，见 `2.2`、`2.3` 和 `2.4`。
- `topPadding` 表示 toolbar 内容相对状态栏安全区域的额外顶部间距，不应再由业务页面额外包一层相同的 `Padding`，避免重复计算。

<br>
<br>

## 2. 调用说明

适用情况：顶部有固定设计高度的标题、返回，以及其他自定义按键的，应当尽量统一使用 `OmaoAppBar`；在无需统一布局顶部设计时，不需要使用`OmaoAppBar`。


当前不使用 `OmaoAppBar` 的页面包括：
- 首页
- 个人中心首页
- 登录首页
- 启动页

<br>

### 2.1 普通字符串标题

普通页面使用 `title`：

```dart
OmaoAppBar(title: '账号与安全')
```

组件负责普通标题的默认字号、颜色、标题区域间距和居中承载。当前普通字符串标题使用 Flutter `Text` 渲染；需要明确的单行、省略或滚动行为时，应使用 `titleWidget` 显式提供对应 Widget。


**OmaoAppBar 标题字号规则**

- `OmaoAppBar.titleFontSize` 默认值为 `18px`；调用方不传时，普通标题统一使用 18px。
- `OmaoAppBar` 默认标题颜色为黑色；共鸣、控制模块通过显式白色配置保持白色标题。
- 调用方可通过 `titleFontSize` 显式指定其他字号。
- 如果 `titleTextStyle.fontSize` 已显式设置，则优先级高于 `titleFontSize`。
- `titleWidget` 内部自带字号的特殊标题（例如播放器标题、合集详情标题、导入搜索框）继续由页面组件自己控制。

普通 `title` 与自定义 `titleWidget` 的职责边界如下：

- `title`：调用方只提供字符串，字号默认由 `OmaoAppBar.titleFontSize` 控制；
- `titleWidget`：调用方负责内部文字字号、颜色、行高、单行/多行和滚动行为；
- `OmaoAppBar` 仍负责自定义标题 Widget 的可用宽度、左右保护间距和整体居中承载。

<br>

### 2.2 自定义标题 Widget

动态标题或需要双行内容的页面使用 `titleWidget`：

```dart
OmaoAppBar(
  titleWidget: _buildPlayerTitle(),
  backStyle: OmaoBackStyle.white,
)
```

`titleWidget` 必须放在明确的约束区域内：

```text
标题可用宽度 = 页面宽度
              - leading 区域
              - actions 区域
              - titleHorizontalPadding * 2
```

组件不得让 `MarqueeText` 在无界宽度下布局。播放器标题需要保证：

- 左侧至少避开返回键右边缘 8px；
- 右侧至少避开 actions 左边缘 8px；
- 标题单行时保持垂直居中；
- 双行固定标题槽高度，避免滚动开始或结束时顶部栏跳动。

播放器封面模式的合集标题同样使用 `MarqueeText`；短标题保持静止，超长标题滚动显示。播放器通过右侧对称限位组件平衡左侧返回键区域，使标题按屏幕整体中线居中：

```dart
OmaoAppBar(
  titleWidget: _buildPlaylistTitle(),
  actions: const [
    Padding(
      padding: EdgeInsets.only(right: 20),
      child: SizedBox(width: 40, height: 40),
    ),
  ],
)
```

<br>

### 2.3 自定义按钮、图标和 actions

右侧操作统一通过 `actions` 传入：

```dart
OmaoAppBar(
  title: '资源导入',
  actions: [
    _ImportActionButton(),
  ],
)
```

允许传入的内容包括：

- `IconButton`；
- 项目已有的圆形图标按钮；
- `TextButton`，例如“保存”“添加”；
- 带自定义 Semantics 的业务按钮；
- 根据页面状态显示或隐藏的按钮。

返回键优先使用组件默认的 `OmaoBackButton`。`leading` 指的是 `AppBar` 左侧要渲染的 Widget（即返回键或其他左侧控件），不是返回处理逻辑。即使返回逻辑特殊，例如导入流程中点击返回键需要回到上一步，也应优先使用 `OmaoBackButton(onTap: ...)`；只有左侧控件的视觉样式或布局本身需要替换时，才传入自定义 `leading`。

<br>

#### 2.3.1 无返回键页面

顶部栏不能假设所有页面都有返回键。主导航入口页或明确不需要返回操作的页面，应通过 `showBackButton: false` 关闭默认返回键：

```dart
OmaoAppBar(
  title: '个人中心',
  showBackButton: false,
)
```

无返回键时应同时遵守以下规则：

- 不渲染 `OmaoBackButton`；
- 不保留仅用于返回键的空白 leading 占位；
- 标题仍按组件的标题对齐规则布局；
- 右侧 `actions` 仍可正常显示；
- 页面不能因为隐藏返回键导致标题突然偏移。普通无返回键页面不应手动补返回键占位；播放器这类需要在左右存在对称视觉区域的特殊页面，可以通过 `actions` 传入与左侧返回键区域等宽的限位组件。


<br>

#### 2.3.2 自定义 leading

如果页面需要自定义左侧内容，可以传入 `leading`：

```dart
OmaoAppBar(
  title: '编辑资料',
  leading: const OmaoCustomLeadingButton(),
)
```

规则如下：

- 设置了 `leading` 时，不自动生成默认 `OmaoBackButton`；
- `leading` 仍受统一的 `leadingWidth` 和左侧 20px 几何约束；
- 自定义按钮必须自行提供 `Semantics(button: true)`、中文 label 和稳定 identifier；
- 如果只是返回逻辑不同而视觉不需要变化，优先继续使用 `OmaoBackButton(onTap: ...)`，不应重复实现按钮外观；
- 如果页面既设置 `showBackButton: false` 又传入 `leading`，应视为显式自定义左侧内容，而不是产生冲突；
- 如果页面既传入 `leading` 又指定 `backStyle`，`backStyle` 只对默认返回键生效，不应影响自定义 Widget。

建议组件内部使用如下优先级：

```text
leading != null
  → 使用自定义 leading
否则 showBackButton == true
  → 使用默认 OmaoBackButton
否则
  → 不渲染 leading 内容
```

无返回键页面和带返回键页面如果都要求标题严格处于屏幕中线，应明确配置对称的 leading/actions 区域。普通页面使用组件默认布局；播放器等特殊页面由页面通过 `actions` 提供对称限位组件，不再在标题 Widget 内部写死左右避让 padding。

<br>

### 2.4 透明背景与 body 叠层

透明 `AppBar` 本身不会自动让 body 绘制到 AppBar 后面。需要由页面同时配置。当前实现约定如下：

播放器使用 `Scaffold.appBar` 承载透明顶栏；控制器使用页面内部的 `OmaoAppBar(primary: false)`，两者均采用默认 `56px` toolbar。背景层由页面自己放在 body 或 Stack 中，并通过 `extendBodyBehindAppBar`/`SafeArea` 组合控制。

**布局方式**
当页面需要“背景全屏铺满、顶部栏与业务内容上下排列”时，页面不把 `OmaoAppBar` 传给 `Scaffold.appBar`，而是在 `body` 的 `SafeArea` 内使用 `Column`：

```dart
Scaffold(
  extendBodyBehindAppBar: true,
  body: Stack(
    children: [
      Positioned.fill(child: pageBackground),
      SafeArea(
        bottom: false,
        child: Column(
          children: [
            OmaoAppBar(primary: false, title: '页面标题'),
            Expanded(child: pageContent),
          ],
        ),
      ),
    ],
  ),
)
```

此时 `SafeArea` 负责系统状态栏，`OmaoAppBar(primary: false)` 负责 56px toolbar，业务内容自然紧贴标题栏下方；不要再额外添加 `top: kToolbarHeight`。


**注意**：
- 开启 `extendBodyBehindAppBar` 后，body 内部内容必须自行预留顶部栏和状态栏所需空间。
- 统一组件或页面布局只能保留一份顶部 inset，不能同时使用 `SafeArea` 顶部 padding 和额外重复 padding。

<br>

### 2.5 页面使用示例

#### 普通个人中心页面

```dart
Scaffold(
  appBar: OmaoAppBar(title: '账号与安全'),
)
```

#### 带右侧操作的页面

```dart
Scaffold(
  appBar: OmaoAppBar(
    title: '添加音频',
    actions: [_AddActionButton()],
  ),
)
```

#### 控制器页面

```dart
Scaffold(
  extendBodyBehindAppBar: true,
  body: Stack(
    children: [
      const ControllerPageBackground(),
      SafeArea(
        bottom: false,
        child: Column(
          children: [
            OmaoAppBar(
              primary: false,
              title: '控制',
              backStyle: OmaoBackStyle.white,
            ),
            Expanded(child: controllerBody),
          ],
        ),
      ),
    ],
  ),
)
```

#### 播放器页面

```dart
Scaffold(
  extendBodyBehindAppBar: true,
  appBar: OmaoAppBar(
    backStyle: OmaoBackStyle.white,
    titleWidget: _buildStageTopMetaOrPlaylistTitle(),
    actions: const [
      Padding(
        padding: EdgeInsets.only(right: 20),
        child: SizedBox(width: 40, height: 40),
      ),
    ],
  ),
  body: playerBody,
)
```

<br>
<br>


## 3. OmaoAppBar 页面登记

页面登记只记录当前页面状态，不再记录迁移前的实现方式。除特别说明外，均使用 `OmaoAppBar` 的默认高度、返回键尺寸和左侧间距。

| 页面 | 是否有标题和返回键 | 是否有自定义组件 | 当前的特殊布局配置（非 `OmaoAppBar` 默认配置） |
|---|---|---|---|
| 悬浮窗权限帮助 | 有标题、有返回键 | 否 | `backStyle: white`；自定义 `onBack` 与无障碍 identifier |
| 账号与安全 | 有标题、有返回键 | 否 | 无 |
| App 信息和备案信息 | 有标题、有返回键 | 否 | 无 |
| 修改方式 | 有标题、有返回键 | 否 | 无 |
| 验证码修改 | 有标题、有返回键 | 否 | 无 |
| 原密码修改 | 有标题、有返回键 | 否 | 无 |
| 联系方式 | 无标题、有返回键 | 否 | 无 |
| 注销账号 | 有标题、有返回键 | 否 | 无 |
| 建议反馈 | 有标题、有返回键 | 否 | 无 |
| 隐私政策 | 有标题、有返回键 | 否 | 无 |
| 编辑个人资料 | 有标题、有返回键 | 是：右侧“保存” action | 无 |
| 扫描设备码 | 有标题、有返回键 | 否 | `backStyle: white`；白色标题和前景色；黑色背景 |
| 用户协议 | 有标题、有返回键 | 否 | 无 |
| 添加音频 | 有标题、有返回键 | 是：右侧动态“完成（数量）” action | `backStyle: white` |
| 本地音乐 | 有标题、有返回键 | 是：右侧刷新 action | `backStyle: white` |
| 控制器主页面 | 有标题、有返回键 | 否 | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；保留透明背景与自定义返回语义 |
| 首次连接页面 | 有标题、有返回键 | 否 | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；自定义返回逻辑 |
| 体感探索 | 有标题、有返回键 | 是：标题 Semantics 包装 | `extendBodyBehindAppBar: true`；显式标题语义标识 |
| 消息列表 | 无标题、无返回键 | 是：右侧“全部已读” actions | `primary: false`；页面内 `SafeArea` + `Column`；`showBackButton: false` |
| 消息详情 | 有标题、有返回键 | 是：标题 Semantics 包装 | `primary: false`；页面内 `SafeArea` + `Column`；保留标题和滚动区域语义标识 |
| 合集内部详情页 | 有标题、有返回键 | 否 | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；保留浅色主题与底部迷你播放器 |
| 资源导入页 | 有标题、有返回键 | 是：标题/搜索状态组件、右侧帮助或取消 action | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；暗色模式颜色按页面状态切换 |
| 共鸣页（全部/合集） | 有标题、有返回键 | 是：右侧导入入口或对称占位组件 | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；actions 随 Tab 状态切换 |
| 播放器 | 有标题、有返回键 | 是：`titleWidget` 使用 `MarqueeText`；右侧对称 40×40 限位组件 | `extendBodyBehindAppBar: true`；白色标题和返回键；标题按播放模式切换；右侧 `20px + 40×40` 对称占位 |
| 注册 | 有标题、有返回键 | 否 | `backgroundColor: transparent`；保留认证背景层；正文顶部间距按页面内容配置 |
| 密码登录 | 有标题、有返回键 | 否 | `backgroundColor: transparent`；保留认证背景层；正文插画和表单布局独立配置 |
| 验证码（登录 / 注册 / 忘记密码） | 有标题、有返回键 | 是：动态认证标题 | `backgroundColor: transparent`；保留认证背景层；正文表单布局独立配置 |
| 忘记密码 | 有标题、有返回键 | 否 | `backgroundColor: transparent`；保留认证背景层；正文表单布局独立配置 |
| 设置密码 | 有标题、有返回键 | 否 | `backgroundColor: transparent`；保留认证背景层；正文头像和表单布局独立配置 |
| 控制器「配置常用波形」 | 有标题、无返回键 | 否 | `primary: false`；页面内 `SafeArea` + `Column`；`showBackButton: false`；白色标题 |
| 控制器「新建 / 编辑波形」 | 有标题、有返回键 | 否 | `primary: false`；页面内 `SafeArea` + `Column`；白色标题和返回键；自定义返回逻辑 |




