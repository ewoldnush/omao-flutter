
## 1. 蓝牙协议


## 2. 架构说明


### 2.1 扫描服务 `BleScanner`

`BleScanner` 是 Core BLE 的**服务层**，但它只负责一次系统 BLE 扫描的生命周期与原始广播事实采集；不负责型号判定、连接、GATT 读取、绑定持久化、页面状态或信号写入。

将扫描从当前 `BleConnectionManager` 中抽离后，连接不再天然绑定“最近一次扫描”的单一设备。未来两个外设可以共享一个扫描服务、分别创建两个连接会话；是否同时发起连接由上层调度决定，不是 scanner 的职责。

```text
BlePlatformAdapter / FlutterBluePlus
             │ 扫描结果
             ▼
        BleScanner
             │ BleScanAdvertisement（不可变原始事实）
             ▼
  BleDeviceDiscoveryService
             │ Profile 候选、展示用设备
             ▼
ControllerConnectionFlow / BleConnectionRegistry
```

**输入、输出与生命周期**

建议的接口形态如下；名称可在实现时微调，但职责边界不变：

```dart
abstract interface class BleScanner {
  Stream<BleScanAdvertisement> scan(BleScanRequest request);
  Future<void> stop();
  bool get isScanning;
}
```

| 对象 | 内容 | 说明 |
|---|---|---|
| `BleScanRequest` | timeout、平台扫描选项（例如 Android 定位开关） | 只表达扫描参数；不包含名称前缀、厂商 ID 或 Profile。 |
| `BleScanAdvertisement` | `deviceId`、广播名称/平台名称、RSSI、厂商数据、广播服务 UUID、原始 service data | 一次广播观测的不可变快照。保留完整事实，供后续 Profile 筛选和连接后型号确认使用。 |
| `Stream<BleScanAdvertisement>` | 持续的原始观测流 | 同一设备可多次出现，RSSI 或广播数据可能更新；scanner 不在此层按产品规则过滤或合并。 |

`BleScanner` 依赖 `BlePlatformAdapter`，由后者适配 `flutter_blue_plus`；因此 scanner 自身可用 fake adapter 单测，不直接依赖插件静态 API。它负责检查蓝牙支持/适配器状态、启动/停止扫描、转发平台扫描错误，并在订阅取消或超时后释放平台扫描资源。

同一手机适配器通常只应存在一项活动扫描。第一版采用**单活动扫描任务**：新的 `scan()` 请求应显式停止或复用已有任务，不能各自直接调用平台 `startScan`。如果以后控制器页、设备管理页等需要同时观察结果，应在 scanner 之上增加共享订阅/引用计数，而不是创建多个独立的 FlutterBlue 扫描。

### 与型号识别的边界

型号识别不放进 `BleScanner`。建议由 `BleDeviceDiscoveryService` 组合 `BleScanner` 与 `BleDeviceProfileResolver`：

```text
BleScanAdvertisement
      │ 转为 BleDeviceProfileResolutionInput
      ▼
resolver.candidatesForAdvertisement(...)
      │
      ▼
BleDiscoveredDevice
  ├─ BleDevice                 // UI 展示与连接所需的 id/name/RSSI
  ├─ resolutionInput           // 保留本次广播事实
  └─ candidateProfiles         // 仅广告条件匹配的候选
```

扫描阶段只能产生**候选**：名称、厂商数据和广播服务符合规则即可保留；含 `readExpectations` 的型号必须在连接并发现 GATT 服务后读取特征，再由 resolver 完成最终确认。`BleDiscoveredDevice` 必须随连接请求交给后续连接会话，不能只把 `deviceId` 传下去，否则会丢失厂商数据和候选范围。

旧 OMAO 设备“名称前缀匹配但系统未提供厂商数据仍可扫描”的兼容规则，也应迁入 discovery/profile 层，作为 Legacy Profile 的显式兼容策略；`BleScanner` 不应知道 `OMAO`、`ETOUCH`、`744` 或任何业务型号名。

### 与多设备连接的关系

`BleScanner` 是共享基础设施；连接则以设备为粒度。后续应由 `BleConnectionRegistry` 为每个已选设备建立一个 `BleDeviceSession`：

```text
一个 BleScanner
    ├─ 发现设备 A → BleDeviceSession(A)
    └─ 发现设备 B → BleDeviceSession(B)

每个 Session 独立持有：
    Profile、GATT 命令队列、写/通知特征、通知订阅、设备状态、重连策略
```

初期 registry 可以串行执行 `connect(A)`、`connect(B)`，降低平台差异和资源竞争；连接完成后两个 session 的通知、写入、断线与重连必须互不影响。将来若平台验证支持并发连接，只需替换 registry 的连接调度，不应修改 scanner 或单设备 session。

### 从当前实现的迁移

当前 `BleConnectionManager.scanDevices()` 同时承担平台扫描、Legacy 名称过滤、Profile 候选缓存及 `BleDevice` 去重。迁移按以下顺序进行：

1. 抽出 `BleScanner`，先以原始广播流替代 manager 内部的 `FlutterBluePlus` 扫描订阅，并保持现有超时/错误/资源释放语义。
2. 新建 `BleDeviceDiscoveryService`，承接 Profile 候选筛选、旧设备兼容策略与按 `deviceId` 的最新观测合并；对 `ControllerConnectionFlow` 暂时仍提供当前的 `Stream<List<BleDevice>>` 兼容视图。
3. 让连接入口接收 `BleDiscoveredDevice` 或等价的 discovery token；`BleConnectionManager` 仍先维持单 session，但不再拥有扫描状态。
4. 最后将单设备 manager 演化为 `BleConnectionRegistry + BleDeviceSession`，再开放双设备 UI 与信号路由。

该顺序可保证每一步都有旧设备扫描/连接回归，不要求一次完成多设备并发连接。


## 3. 组件说明

### 3.1 蓝牙设备配置 `BleDeviceProfile`

路径：`lib/core/bluetooth/ble_device_profile.dart`

`BleDeviceProfile` 是 BLE 协议配置与编码的抽象，不包含控制器页面、波形、共振或 Story 的业务规则。它的职责是说明某一种设备协议：信号应写入哪个 GATT 服务/特征，以及如何将逻辑信号编码为该设备的字节 payload。

```dart
abstract interface class BleDeviceProfile {
  BleDeviceProfileConfig get configuration;
  String get id;
  BleSignalEndpoints get signalEndpoints;
  Uint8List encode(DeviceSignal signal);
}
```

- `configuration`：Profile 的不可变型号/协议配置；`id` 与 `signalEndpoints` 均从该配置读取。
- `id`：稳定的协议 Profile 标识。后续接入设备识别或绑定缓存时可使用；当前不参与运行时选择。
- `signalEndpoints`：`BleSignalEndpoints`，包含信号主服务 UUID、写特征 UUID，以及可选通知特征 UUID。
- `encode`：纯编码函数；输入 `DeviceSignal`，输出可写入 BLE 的 `Uint8List`。不连接设备、不排队、不写 GATT。

当前有两个实现：

| Profile | 路径 | 作用 |
|---|---|---|
| `LegacyDualMotorBleDeviceProfile` | `lib/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart` | 适配当前双电机设备，复用 `BleDeviceProtocol` 的既有 UUID 和五字节帧 `[swing, vibration, durationHi, durationLo, delay]`，用于保证旧协议字节完全兼容。 |
| `SingleMotorBleDeviceProfile` | `lib/core/bluetooth/profiles/single_motor_ble_device_profile.dart` | 单电机协议外壳。构造时提供端点、唯一逻辑输入和硬件帧 encoder；Profile 负责选取强度与时序，encoder 负责生成新硬件的具体字节。 |
| `OmaoMioBleProfileConfiguration` | `lib/core/bluetooth/profiles/omao_mio_ble_profile_configuration.dart` | 根据《蓝牙协议260923》提供 OMAO-MIO 单电机型号的 GATT 配置和型号校验；只描述服务/特征，尚不提供控制帧 encoder。 |

#### 型号与协议配置

路径：`lib/core/bluetooth/ble_device_profile.dart`

多个双电机或单电机型号不需要各自复制整套 Profile 类。若它们使用相同的编码策略，只需提供不同的 `BleDeviceProfileConfig`；Profile 类复用相同 codec，差异由配置表达。

| 配置对象 | 字段 | 用途 |
|---|---|---|
| `BleDeviceProfileConfig` | `id`、`modelName`、`signalEndpoints`、`matchRule` | 描述一个稳定型号/协议变体的名称、端点与识别规则。 |
| `BleDeviceMatchRule` | 名称前缀、厂商 ID、厂商数据前缀、必需服务 UUID、读取期望值 | 为 Profile resolver 提供声明式筛选与型号校验条件；当前已由 `BleConnectionManager` 用于扫描候选、连接后的型号确认。 |
| `BleCharacteristicReadExpectation` | 特征 UUID、期望字节值 | 描述“读取某特征必须等于指定值”的型号/版本校验条件。 |
| `SingleMotorBleDeviceProfileConfig` | 通用 `profile` 配置、唯一 `input` | 在通用型号配置之外，声明单电机从 `DeviceSignalOutput.swing` 或 `DeviceSignalOutput.vibration` 读取强度。 |

当前旧双电机使用内置的 `legacyConfiguration`：`id=omao.dual-motor.legacy-v1`、型号名 `OMAO Legacy Dual Motor`、现有 OMAO/ETOUCH/744 名称前缀、厂商 ID `511` 与既有信号端点。该配置使旧实现的名称、UUID 和识别条件不再散落在 Profile 代码中。

`SingleMotorBleDeviceProfile` 不内置任何未确认的 UUID 或帧格式。新设备协议确定后，应构造 `SingleMotorBleDeviceProfileConfig`：提供型号 ID、型号名、端点、必要的匹配/读取校验条件、输入通道及 `SingleMotorBleCommandEncoder`。`OmaoMioBleProfileConfiguration` 已根据《蓝牙协议260923》提供第一份具体的单电机 GATT 配置：以 `2A24 = SL261CLWWST` 校验型号，并映射 `F001/F222` 为震动类型、`F004/F320` 为控制写入等特征；控制帧编码与逻辑输入通道仍待协议字段确认。resolver 已接入 `BleConnectionManager` 的扫描候选、连接后型号确认与 GATT 角色发现；MIO 尚未提供可编码的 `BleDeviceProfile`，因此也尚未加入生产注册列表。

#### GATT 语义映射

`BleDeviceProfileConfig.characteristics` 以 `BleCharacteristicRole` 为 key 集中保存型号的 GATT 特征定义。角色包括 `signalWrite`、兼容旧 API 的 `signalNotify`、当前档位、电量、设备名、震动类型、剩余时间、控制源、序列号、型号、固件/硬件版本、厂商与出厂信息、待机时间等；每个 `BleCharacteristicDefinition` 声明 service UUID（旧私有特征未确认时可暂缺）、characteristic UUID、允许的 `read` / `notify` / `write` 操作及是否必需。

Profile 可通过 `characteristicFor(role)` 查找定义，或通过 `roleFor(serviceUuid, characteristicUuid)` 将实际 GATT 特征反查为角色。`signalEndpoints` 现在是兼容视图，写入端点由 `signalWrite` 推导；通知端点优先采用显式 `signalNotify`，否则仅当 `signalWrite` 自身支持通知时才采用该特征。精确的 OMAO One/MIO 配置没有声明独立 `signalNotify`，都使用支持 notify 的 `F320`；`signalNotify` 仅保留给旧式调用方提供独立通知 UUID 的兼容输入。连接管理器已按该表发现写入/通知特征并解析设备状态；信号 payload 编码仍保持旧链路不变。

### 3.2 逻辑信号 `DeviceSignal`

路径：`lib/core/bluetooth/models/device_signal.dart`

`DeviceSignal` 描述一次发送 tick 的**逻辑输出**，不是完整波形帧序列，也不是 BLE 实际字节包。它与控制器、共振、Story、GATT UUID 和命令字保持解耦。

```dart
DeviceSignal(
  levels: {
    DeviceSignalOutput.swing: 40,
    DeviceSignalOutput.vibration: 70,
  },
  durationMs: 200,
  delayMs: 0,
)
```

字段说明：

| 字段 | 含义 |
|---|---|
| `levels` | `DeviceSignalOutput` 到强度的映射。当前逻辑输出标签为 `swing`、`vibration`；它们不是物理特征 UUID 或字节位置。 |
| `durationMs` | 可选时长，原样提供给 Profile 的硬件 encoder。 |
| `delayMs` | 可选延迟，原样提供给 Profile 的硬件 encoder。 |
| `levelOf(output)` | 读取指定逻辑输出；未声明时返回 `0`，越界值统一限制到 `0..100`。 |

`levels` 在构造时复制为不可变 Map，避免调用方在交给编码边界后修改同一个信号内容。单电机 Profile 只读取其配置的一个 `DeviceSignalOutput`；另一输出不会进入该设备 encoder。

### 3.3 输出翻译器 `BleDeviceOutputEncoder`

路径：`lib/core/bluetooth/ble_device_output_encoder.dart`

`BleDeviceOutputEncoder` 是逻辑信号到“可供 transport 写入的 BLE 输出”的无副作用翻译器。它持有一个 `BleDeviceProfile`，调用 Profile 编码，并将编码结果与端点打包：

```text
DeviceSignal
    │
    ▼
BleDeviceOutputEncoder
    │  调用 profile.encode(...)
    ▼
BleDeviceOutput
    ├─ profileId
    ├─ signalEndpoints
    └─ payload (Uint8List)
```

`BleDeviceOutput` 不执行写入；它只携带未来 transport 所需的三项信息：Profile 标识、目标 GATT 端点与 payload。这样后续让 `BleSignalSender` 接入时，sender 无需了解不同设备的 UUID、单/双电机映射或帧格式。

### 3.4 型号解析器 `BleDeviceProfileResolver`

路径：`lib/core/bluetooth/ble_device_profile_resolver.dart`

`BleDeviceProfileResolver` 是无副作用的纯 Core 组件：它根据调用方已经收集到的 BLE 事实选择协议 Profile，既不负责发现事实，也不执行连接或写入。

#### 输入

输入为 `BleDeviceProfileResolutionInput`。调用方应将扫描结果和必要的 GATT 读取结果适配为下列字段：

| 字段 | 来源 | 解析用途 | 约束 |
|---|---|---|---|
| `name` | 广播设备名称 | 匹配 `BleDeviceMatchRule.namePrefixes` | resolver 会去除首尾空格；前缀匹配区分大小写。 |
| `manufacturerData` | 广播中的 manufacturer data，`manufacturer ID → 原始字节` | 匹配 `manufacturerId` 与可选 `manufacturerDataPrefix` | 指定了 `manufacturerId` 时必须存在该项；指定了前缀时，目标数据必须以该字节序列开始。 |
| `serviceUuids` | 扫描/服务发现得到的服务 UUID | 匹配 `requiredServiceUuids` | 每个必需服务都必须存在；UUID 比较忽略大小写与首尾空格。 |
| `characteristicValues` | 连接后读取的特征值，`characteristic UUID → 原始字节` | 匹配 `readExpectations`，用于型号二次确认 | 每个期望特征都必须已读取，且字节数组必须完全相等（包含长度）。当前 key 只包含 characteristic UUID，不区分所属 service。 |

解析器构造输入时会复制并冻结 Map、List、服务 UUID 集合，避免调用方在解析期间或之后修改扫描数据造成结果漂移。

#### 输出与选择规则

```text
扫描广告 / 已读取 GATT 值
            │
            ▼
BleDeviceProfileResolutionInput
            │
            ▼
BleDeviceProfileResolver(profiles)
            │
            ├─ 依配置列表顺序逐个检查：
            │   名称 → 厂商数据 → 必需服务 → 特征读取期望
            ▼
BleDeviceProfile?   （第一个全部匹配的 Profile；没有则 null）
```

对每个候选 Profile，`BleDeviceMatchRule` 中**已声明的条件必须全部成立**；未声明的条件不参与筛选。任一条件不满足、缺少所需读取值或读取值不完全一致，都会跳过该候选并继续检查下一项。若全部候选均不匹配，返回 `null`。

选择结果只是 `BleDeviceProfile`，供后续代码获得其 `configuration`、GATT 语义映射和 `encode(DeviceSignal)` 能力；它不是连接状态、也不是可直接发送的数据包。多个 Profile 同时匹配时，目前没有评分或歧义错误，**配置列表中靠前者优先**，因此相互可能重叠的型号规则应以更强的读取校验区分，或在组装 resolver 时明确排序。

该组件不自行扫描、不连接、不读取 GATT，也不写入数据。`BleConnectionManager` 现已使用它完成以下编排：扫描时调用 `candidatesForAdvertisement` 以保留广告条件匹配的候选；连接并发现服务后读取候选的 `readExpectations`，再调用 `resolve` 确认 Profile；随后以 Profile 的角色映射定位写入/通知特征，并将设备信息按角色解析。拿到 Profile 后的服务发现、订阅与写入仍由 manager 执行。

### 3.5 当前接线状态

上述组件目前仅作为独立的 core BLE 能力存在：

- `BleSignalSender` 仍使用现有 `BleDeviceProtocol`，其运行行为与 payload 不变；
- `BleConnectionManager` 已改为从选中的 Profile 发现写入/通知端点，并按 GATT 角色读取与解析设备信息；默认只注册旧双电机 Profile，且保留未经过扫描直接连接旧设备时的兼容回退；
- 控制器、共振、Story 仍产生现有 `BleSignal`，没有转换为 `DeviceSignal`；
- Profile resolver 已接入 manager，但 `BleSignalSender` 仍未使用 `BleDeviceOutputEncoder`，所以实际发包的 payload 编码尚未切换为多 Profile 输出边界。

因此新增组件不会影响现有设备的扫描、连接、信号仲裁和实际发包。后续接入新硬件时，应先实现并测试 Profile 选择与 GATT 端点发现，再将 sender 的编码边界切换为 `BleDeviceOutputEncoder`。
