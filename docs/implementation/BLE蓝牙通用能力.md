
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

#### 与型号识别的边界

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

旧 OMAO 设备的完整广播名称匹配规则也应迁入 discovery/profile 层，作为 Legacy Profile 的显式配置；`BleScanner` 不应知道 `OMAO-ONE` 或任何业务型号名。

  BleScanner
    扫描广播 → Profile 候选 → BleDiscoveredDevice

  BleDeviceSession
    一台设备的一次连接
    connect / discover / resolve profile / read / notify / write / reconnect

  BleConnectionRegistry
    管理多个 BleDeviceSession
    按 deviceId / serial 查询、连接、断开、监听会话集合

#### 与多设备连接的关系

`BleScanner` 是共享基础设施；连接则以设备为粒度。后续应由 `BleConnectionRegistry` 为每个已选设备建立一个 `BleDeviceSession`：

```text
一个 BleScanner
    ├─ 发现设备 A → BleDeviceSession(A)
    └─ 发现设备 B → BleDeviceSession(B)

每个 Session 独立持有：
    Profile、GATT 命令队列、写/通知特征、通知订阅、设备状态、重连策略
```

初期 registry 可以串行执行 `connect(A)`、`connect(B)`，降低平台差异和资源竞争；连接完成后两个 session 的通知、写入、断线与重连必须互不影响。将来若平台验证支持并发连接，只需替换 registry 的连接调度，不应修改 scanner 或单设备 session。

#### 从当前实现的迁移

当前 `BleConnectionManager.scanDevices()` 同时承担平台扫描、Legacy 名称过滤、Profile 候选缓存及 `BleDevice` 去重。迁移按以下顺序进行：

1. 抽出 `BleScanner`，先以原始广播流替代 manager 内部的 `FlutterBluePlus` 扫描订阅，并保持现有超时/错误/资源释放语义。
2. 新建 `BleDeviceDiscoveryService`，承接 Profile 候选筛选、旧设备兼容策略与按 `deviceId` 的最新观测合并；对 `ControllerConnectionFlow` 暂时仍提供当前的 `Stream<List<BleDevice>>` 兼容视图。
3. 让连接入口接收 `BleDiscoveredDevice` 或等价的 discovery token；`BleConnectionManager` 仍先维持单 session，但不再拥有扫描状态。
4. 最后将单设备 manager 演化为 `BleConnectionRegistry + BleDeviceSession`，再开放双设备 UI 与信号路由。

该顺序可保证每一步都有旧设备扫描/连接回归，不要求一次完成多设备并发连接。

### 2.2 设备发现服务 `BleDeviceDiscoveryService`

`BleDeviceDiscoveryService` 是扫描与连接之间的 Core BLE 编排服务。它订阅 `BleScanner` 的原始广播流，以已注册 Profile 的**广告阶段规则**筛选候选，合并同一设备的重复广播，并向 UI 与连接入口提供稳定的 `BleDiscoveredDevice`。

它不直接访问 BLE 插件，不执行 `connect()`、`discoverServices()`、特征读写或通知订阅；这些分别属于 `BleScanner` 和连接后的 `BleGattSession`。因此它既不是扫描 transport，也不是连接 manager。

```text
BleScanner
  Stream<BleScanAdvertisement>
             │ 原始名称、RSSI、厂商数据等
             ▼
BleDeviceDiscoveryService
  ├─ 转为 Profile advertisement facts
  ├─ 调用 resolver 取得候选 Profile
  ├─ 按 deviceId 去重、更新最新名称/RSSI/广播事实
  └─ 丢弃没有任何候选 Profile 的设备
             │
             ▼
Stream<List<BleDiscoveredDevice>>
             │
             ├─ UI：显示可连接设备
             └─ BleConnectionManager：连接所选设备后做 GATT 最终确认
```

**输入、输出与过滤语义**

| 对象 | 内容 | 责任边界 |
|---|---|---|
| `BleScanAdvertisement` | 一次原始广播快照：deviceId、名称、RSSI、厂商数据、可选广播 Service UUID 等 | 由 scanner 产生，不保证携带完整 GATT 信息。 |
| `BleDeviceProfileResolver.matchAdvertisement(...)` | 根据名称及协议明确保证的广播证据返回 Profile 候选 | 纯函数；不能因为广播缺少 Service UUID 而排除设备。 |
| `BleDiscoveredDevice` | 展示用 `BleDevice`、最新广告事实、候选 Profile 列表（或其稳定 ID） | 连接入口必须保留此上下文，不能只传 deviceId。 |
| `Stream<List<BleDiscoveredDevice>>` | 按 deviceId 去重后的当前发现集 | 用于 UI；同一设备再次广播时更新条目，而非重复新增。 |

- 当前连接前的过滤依赖 Profile 配置中的名称。

发现阶段的结果始终是**候选**，不是已确认型号。设备连接后，由连接层执行服务发现并将完整 `BleGattFacts` 交给 resolver：必需服务、必需特征及属性、型号读取值等仅在这一阶段校验。若广告匹配到多个 Profile，应保留全部候选供连接后消歧；不能按注册顺序在发现阶段直接选定一个 Profile。

**生命周期与多调用方**

第一版可由一个发现任务独占 scanner：`discover(request)` 启动扫描订阅，停止发现或最后一个订阅者取消时停止并释放 scanner。设备列表状态只在本次发现任务内有效，不持久化为“已绑定设备”。

未来多个页面需要同时观察设备时，应由 DiscoveryService 共享同一个 scanner 订阅并对外多播结果；不能让每个页面或每个 manager 直接重新启动平台扫描。连接完成后是否继续扫描、是否自动连接、是否允许连接多台设备，均是上层连接流程或 `BleConnectionRegistry` 的策略，不属于发现服务。

**建议测试边界**

- 名称命中任一 Profile 时输出候选，未命中任何 Profile 时不输出；
- 同一 `deviceId` 的重复广播只保留一项，并更新 RSSI、名称与最新广告事实；
- 名称同时命中多个 Profile 时保留完整候选列表；
- 广播缺少 Service UUID 时仍可按名称成为候选；
- Profile 声明为必需的厂商数据缺失/不匹配时不成为该 Profile 的候选；
- 取消发现、扫描错误及 scanner 完成时，正确结束订阅并释放资源。

### 2.3 GATT 会话服务 `BleGattSession`

`BleGattSession` 是 Core BLE 的**单设备、单次已连接会话服务**。它封装一个已经建立连接的底层 BLE 设备，负责 GATT 服务发现、特征读写和通知订阅；不负责扫描、设备型号筛选、连接意图、业务信号生成或重连策略。

它不是 Profile，也不是纯数据对象：Profile 是静态协议配置，`BleGattSession` 则是该设备本次连接期间的运行时 I/O 边界。

```text
BleConnectionManager / BleDeviceSession
    │  已完成 connect
    ▼
BleGattSession
    ├─ discoverServices() / 收集 BleGattFacts
    ├─ read / write / subscribe
    └─ 释放通知订阅与 GATT 资源
    │
    ├─ BleGattFacts ──────────────► BleDeviceProfileResolver
    │                                （纯校验，不执行 I/O）
    └─ 已确认 Profile 的角色定义 ──► 定位可读、可写、可通知的端点
```

**接口与数据边界**

```dart
abstract interface class BleGattSession {
  String get deviceId;

  Future<BleGattFacts> discover();
  Future<List<int>> read(BleGattCharacteristicRef characteristic);
  Future<void> write(
    BleGattCharacteristicRef characteristic,
    List<int> value,
  );
  Stream<List<int>> subscribe(BleGattCharacteristicRef characteristic);
  Future<void> close();
}
```

| 对象 | 内容 | 用途 |
|---|---|---|
| `BleGattFacts` | 已发现的 service UUID、每个 characteristic 的 service UUID / characteristic UUID / `read`、`write`、`notify` 属性 | 不含插件对象的不可变快照；作为 `BleDeviceProfileResolver` 的 GATT 校验输入。 |
| `BleGattCharacteristicRef` | 本次会话内某一特征的 service UUID、characteristic UUID 和内部访问句柄 | 供 read/write/subscribe 精确定位目标特征；不能只按 characteristic UUID 查找。 |
| `BleGattSession` | 上述操作以及本会话创建的通知订阅 | 将 `flutter_blue_plus` 等插件类型隔离在 Core BLE transport 层。 |

`discover()` 只执行平台的服务发现并转换为 `BleGattFacts`；它不选择 Profile。调用方应将结果交给 resolver：

```text
session.discover()
    │
    ▼
BleGattFacts
    │
    ▼
resolver.validateGattStructure(candidateProfile, facts)
    │
    ├─ 不兼容：结束本次连接或尝试另一候选 Profile
    └─ 结构兼容：按 Profile 声明读取型号识别特征
                       │
                       ▼
              resolver.validateIdentity(...)
```

这样，即使扫描广播没有携带 Service UUID，也能先按广告产生宽松候选，连接后再以完整 GATT 表确认型号。

**职责限制**

- `BleGattSession` 不调用 `BleDeviceProfileResolver`，也不保存“当前 Profile”；它只提供事实和 I/O。最终 Profile 由 `BleDeviceSession` 或 `BleConnectionManager` 保存。
- 必需服务、必需特征及属性的判定由 Profile 配置和 resolver 完成。session 不能把“特征不存在”擅自解释为某个业务错误。
- 读写与订阅必须按 `service UUID + characteristic UUID` 定位，避免不同 Service 复用相同 Characteristic UUID 时读写到错误端点。
- `close()` 必须取消本会话创建的全部通知订阅，并使后续读写失败；底层断线时也必须使 session 失效。连接本身的断开由上层生命周期组件协调。
- 一台已连接设备对应一个 session。未来双设备时，`BleConnectionRegistry` 持有多个互不共享状态、队列和订阅的 session；是否并行连接由 registry 决定。

**与当前实现的迁移**

当前 `BleConnectionManager` 直接持有平台设备并执行 `discoverServices`、特征读写及通知订阅。迁移时先将这些 GATT 操作无行为变化地收拢到 `BleGattSession`，再让 manager 仅保留连接状态机、用户授权连接意图和重连协调。Profile 的扫描候选和连接后确认规则仍由 resolver 负责，不能重新写回 session。

### 2.4 单设备连接会话 `BleDeviceSession`

`BleDeviceSession` 是一台设备从“用户选择连接”到“已确认可用”的建链编排服务。它持有本次连接的 `BleDiscoveredDevice`、底层连接和对应的 `BleGattSession`，但不负责扫描列表管理，也不实现 Profile 的匹配规则本身。

该组件已作为独立 Core BLE 能力实现；现有 `BleConnectionManager` 暂仍保留既有连接/GATT 编排，尚未迁移为创建或管理 `BleDeviceSession`。

```text
BleDiscoveredDevice
  ├─ BleDevice
  ├─ advertisement facts
  └─ candidateProfiles
             │
             ▼
BleDeviceSession.connect()
  ├─ 建立底层 BLE 连接
  ├─ 创建 BleGattSession
  ├─ gattSession.discover() → BleGattFacts
  ├─ 对每个 candidateProfile 调用 resolver.validateGattStructure(...)
  ├─ 读取仍可能匹配的 Profile 所需型号特征
  ├─ resolver.confirmUnique(...)
  └─ 保存 confirmedProfile，进入 ready
```

**连接后 Profile 确认规则**

`BleDeviceSession` 必须先使用 `BleDeviceProfileResolver.validateGattStructure()` 校验每个候选 Profile 的 required Service、required Characteristic 及其 read/write/notify 属性。缺少任何必需结构的候选立即淘汰；`optionalServiceUuids` 只形成后续可用能力分支，不得导致会话失败。

若仍有多个结构兼容候选，session 才通过 `BleGattSession.read()` 读取其 `readExpectations` 所需特征值，再交给 `resolver.confirmUnique()`。结果必须恰好唯一：

| 确认结果 | Session 行为 |
|---|---|
| 唯一 Profile | 保存为 `confirmedProfile`，暴露可写/可订阅端点并进入 ready。 |
| 没有 Profile | 断开底层连接，关闭 GATT Session，发布“不兼容设备”失败。 |
| 多个 Profile | 同样断开并发布“型号识别歧义”失败；绝不能按注册顺序静默选择。 |

`BleDeviceSession` 不应接收一个裸 `deviceId` 后重新猜测 Profile；连接入口应传入完整 `BleDiscoveredDevice`，以保留扫描阶段的候选范围。它也不决定是否自动连接、何时重试或最多同时维持几台设备：这些是上层 `BleConnectionManager` / 后续 `BleConnectionRegistry` 的生命周期策略。

未来多设备时，每台连接设备各有一个独立 `BleDeviceSession` 和 `BleGattSession`；它们的候选、已确认 Profile、GATT 命令队列、通知订阅和失败清理均不得共享。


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
| `LegacyDualMotorBleDeviceProfile` | `lib/core/bluetooth/profiles/legacy_dual_motor_ble_device_profile.dart` | 适配当前双电机设备，使用 OMAO One 配置的 GATT 元数据，并复用 `BleDeviceProtocol` 的五字节帧 `[swing, vibration, durationHi, durationLo, delay]` encoder，保证旧协议字节完全兼容。 |
| `SingleMotorBleDeviceProfile` | `lib/core/bluetooth/profiles/single_motor_ble_device_profile.dart` | 单电机协议外壳。构造时提供端点、唯一逻辑输入和硬件帧 encoder；Profile 负责选取强度与时序，encoder 负责生成新硬件的具体字节。 |
| `OmaoOneBleProfileConfiguration` | `lib/core/bluetooth/profiles/omao_one_ble_profile_configuration.dart` | OMAO One（旧双电机）的服务、特征、必需/可选服务与识别规则；不包含控制帧编码。 |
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

当前旧双电机使用 `OmaoOneBleProfileConfiguration.profile`：`id=omao.dual-motor.legacy-v1`、型号名 `OMAO Legacy Dual Motor`、完整广播名 `OMAO-ONE` 与既有信号端点。`LegacyDualMotorBleDeviceProfile.legacyConfiguration` 仅保留为兼容别名；名称、UUID 和识别条件的唯一配置来源是 OMAO One 配置文件。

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
BleDeviceProfileResolution?
├─ profile（第一个全部匹配的 Profile；没有则 null）
├─ availableOptionalServiceUuids
└─ missingOptionalServiceUuids
```

**输入**

输入为 `BleDeviceProfileResolutionInput`。调用方应将扫描结果和必要的 GATT 读取结果适配为下列字段：

| 字段 | 来源 | 解析用途 | 约束 |
|---|---|---|---|
| `name` | 广播设备名称 | 匹配 `BleDeviceMatchRule.namePrefixes` | resolver 会去除首尾空格；前缀匹配区分大小写。 |
| `manufacturerData` | 广播中的 manufacturer data，`manufacturer ID → 原始字节` | 匹配 `manufacturerId` 与可选 `manufacturerDataPrefix` | 指定了 `manufacturerId` 时必须存在该项；指定了前缀时，目标数据必须以该字节序列开始。 |
| `serviceUuids` | 扫描/服务发现得到的服务 UUID | 匹配 `requiredServiceUuids`，并计算 `optionalServiceUuids` 的可用性 | 每个必需服务都必须存在；可选服务缺失不拒绝 Profile，但会记录为缺失分支；UUID 比较忽略大小写与首尾空格。 |
| `characteristicValues` | 连接后读取的特征值，`characteristic UUID → 原始字节` | 匹配 `readExpectations`，用于型号二次确认 | 每个期望特征都必须已读取，且字节数组必须完全相等（包含长度）。当前 key 只包含 characteristic UUID，不区分所属 service。 |

解析器构造输入时会复制并冻结 Map、List、服务 UUID 集合，避免调用方在解析期间或之后修改扫描数据造成结果漂移。

**输出与选择规则**

对每个候选 Profile，名称、厂商数据、**必需服务**和读取期望等识别条件必须全部成立；未声明的条件不参与筛选。任一条件不满足、缺少所需读取值或读取值不完全一致，都会跳过该候选并继续检查下一项。若全部候选均不匹配，返回 `null`。

`optionalServiceUuids` 不属于型号准入条件：声明的可选服务出现时进入 `availableOptionalServiceUuids`，缺失时进入 `missingOptionalServiceUuids`，两种情况都保留同一个已确认 Profile。调用方据此决定是否读取/订阅电量、定时、控制来源等扩展 GATT 分支；不能把可选服务缺失误判为型号不兼容。`resolve(input)` 保持兼容，只返回 `profile`；需要区分两条后续路径时使用 `resolveWithServiceAvailability(input)`。

选择结果只是 `BleDeviceProfile`，供后续代码获得其 `configuration`、GATT 语义映射和 `encode(DeviceSignal)` 能力；它不是连接状态、也不是可直接发送的数据包。多个 Profile 同时匹配时，目前没有评分或歧义错误，**配置列表中靠前者优先**，因此相互可能重叠的型号规则应以更强的读取校验区分，或在组装 resolver 时明确排序。

该组件不自行扫描、不连接、不读取 GATT，也不写入数据。`BleConnectionManager` 现已使用它完成以下编排：扫描时调用 `candidatesForAdvertisement` 以保留广告条件匹配的候选；连接并发现服务后读取候选的 `readExpectations`，再调用 `resolve` 确认 Profile；随后以 Profile 的角色映射定位写入/通知特征，并将设备信息按角色解析。拿到 Profile 后的服务发现、订阅与写入仍由 manager 执行。


### 3.5 当前接线状态

上述组件目前仅作为独立的 core BLE 能力存在：

- `BleSignalSender` 仍使用现有 `BleDeviceProtocol`，其运行行为与 payload 不变；
- `BleConnectionManager` 已改为从选中的 Profile 发现写入/通知端点，并按 GATT 角色读取与解析设备信息；默认只注册旧双电机 Profile，且保留未经过扫描直接连接旧设备时的兼容回退；
- 控制器、共振、Story 仍产生现有 `BleSignal`，没有转换为 `DeviceSignal`；
- Profile resolver 已接入 manager，但 `BleSignalSender` 仍未使用 `BleDeviceOutputEncoder`，所以实际发包的 payload 编码尚未切换为多 Profile 输出边界。

因此新增组件不会影响现有设备的扫描、连接、信号仲裁和实际发包。后续接入新硬件时，应先实现并测试 Profile 选择与 GATT 端点发现，再将 sender 的编码边界切换为 `BleDeviceOutputEncoder`。
