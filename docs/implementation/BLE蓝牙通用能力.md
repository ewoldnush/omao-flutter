
## 1. 蓝牙协议


## 2. 分层与总流程

Core BLE 按职责分层：业务 Feature 只提交连接意图和逻辑信号，不直接持有 UUID、平台特征或重连状态。

| 类别 | 组件 | 职责 |
|---|---|---|
| 协议契约与数据模型 | `DeviceSignal`、`BleDeviceOutput`、`BleGattFacts`、Profile 配置与角色 | 表达不可变事实与协议声明，不做 I/O。 |
| Profile 与纯转换 | `BleDeviceProfile`、`BleDeviceOutputEncoder`、`BleDeviceProfileResolver` | 编码、匹配、校验；输入确定则输出确定。 |
| 平台 BLE I/O | `BlePlatformAdapter`、`BleScanner`、`BleGattSession`、`GattCommandQueue` | 隔离插件，执行扫描及 GATT 操作。 |
| 发现与连接会话 | `BleDeviceDiscoveryService`、`BleDeviceSession` | 将广播候选建成一台已确认的设备会话。 |
| 连接管理 | `BleConnectionManager`、未来 `BleConnectionRegistry` | 管理连接意图、会话、重连策略与输出路由。 |
| 信号输出控制 | `BleSignalArbitrator`、`BleSignalSender`、transport | 决定何时发送、发送什么、如何安全停止。 |

```text
业务 Feature → BleSignalArbitrator → BleSignalSender → BleDeviceOutput
                                                          │
扫描：BlePlatformAdapter → BleScanner → DiscoveryService │
连接：BleConnectionManager → BleDeviceSession → GattSession
                                                          ▼
                                            已确认 Profile 的 GATT 写入
```

`BleDeviceProtocol` 是旧 OMAO-ONE 的兼容 codec，不是通用 BLE 能力，见第 8 节。

### 2.1 当前组件调用流程

当前实现存在两条并行路径：OMAO-ONE 的扫描/建链仍使用兼容路径；信号发送已经迁移到 Profile 输出边界。新设备的严格发现与建链能力已实现，但尚未替换现有 UI 连接入口。

```text
【当前生产：OMAO-ONE 扫描与建链】
ControllerConnectionFlow
  │ scanDevices() / requestConnect(BleDevice)
  ▼
BleConnectionManager
  ├─ BlePlatformAdapter：检查适配器、扫描、连接、断开
  ├─ BleDeviceProfileResolver：扫描候选、服务/身份识别
  ├─ 旧兼容回退：名称前缀及宽松 GATT 路径
  └─ 保存 activeProfile、写特征、通知及设备信息

【当前生产：信号输出】
控制器 / 共鸣 / Story
  │ BleSignal
  ▼
BleSignalArbitrator
  │ 来源授权、独占、停止
  ▼
BleSignalSender.forProfile(LegacyDualMotorBleDeviceProfile)
  │ BleSignal → DeviceSignal → BleDeviceOutputEncoder
  ▼ BleDeviceOutput(profileId + endpoint + payload)
BleConnectionManager.writeOutput()
  │ 校验 activeProfile 与 endpoint，复用 GATT 队列/会话校验
  ▼
BlePlatformAdapter 的平台特征写入

【已实现、待接入 UI 的新设备建链】
BleScanner → BleDeviceDiscoveryService → BleDiscoveredDevice
                                      │
                                      ▼
                  BleConnectionManager.connectDiscoveredDevice(...)
                                      │
                                      ▼
                           BleDeviceSession → BleGattSession
                                      │ GATT 结构 + 身份确认
                                      ▼
                              confirmedProfile → writeOutput()
```

| 当前调用关系 | 状态 | 说明 |
|---|---|---|
| `ControllerConnectionFlow → BleConnectionManager.scanDevices/requestConnect` | 生产使用中 | 保留 OMAO-ONE 的名称前缀兼容回退与宽松 GATT 行为；这是待迁移的旧实现。 |
| `BleSignalArbitrator → BleSignalSender.forProfile → writeOutput` | 生产使用中 | 已经使用 Legacy Profile 完成编码和端点校验。 |
| `BleConnectionManager → BleDeviceDiscoveryService → BleDeviceSession` | 发现入口已接入，候选连接待接入 | Manager 已委托发现服务并向 Feature 投影候选；严格连接确认仍由已有 `connectDiscoveredDevice` 承担，等待候选连接入口统一。 |
| `BleConnectionRegistry` | 规划中 | 当前仍由单实例 Manager 管理一个活动连接。 |

<br>
<br>

### 2.2 扫描连接

新架构中，Feature 只表达“开始发现”“选择这台设备候选”“断开连接”的意图，并只消费 `BleDeviceCandidate` 与连接状态。它不直接依赖 `BleScanner`、`BleDeviceDiscoveryService`、`BleDeviceSession` 或 GATT 数据；`BleConnectionManager` 是 Feature 的统一 Core BLE 入口。

```text
【发现：不连接、不读 GATT】
业务层连接流 ControllerConnectionFlow（或未来 Feature 连接协调器）
  │ BleConnectionManager.discoverDevices(request)
  ▼
BleConnectionManager
  │ 委托发现并协调“停止扫描 → 连接”的切换
  ▼
BleDeviceDiscoveryService
  ├─ BleScanner：平台扫描及不可变广播事实
  └─ BleDeviceProfileResolver.matchAdvertisement(...)：广播候选筛选
  ▼
Stream<List<BleDeviceCandidate>>
  │ UI 展示候选；用户选择一台
  ▼
【连接确认：不依赖广播 Service UUID 完整性】
BleConnectionManager.connectDiscoveredDevice(discoveredDevice)
  │ 管理连接状态、用户连接意图及断连清理
  ▼
BleDeviceSession
  ├─ BlePlatformDevice.connect(...)
  ├─ BleGattSession.discover()：取得实际 BleGattFacts
  ├─ BleDeviceProfileResolver.validateGattStructure(...)：校验必需服务/特征/权限
  ├─ BleGattSession.read(...)：读取 matchRule.readExpectations
  └─ BleDeviceProfileResolver.confirmUnique(...)：只接受唯一确认的 Profile
  ▼
confirmedProfile + ready BleGattSession
  │ Manager 保存活动会话与 Profile，开放 writeOutput
  ▼
BleConnectionState.ready
```

`BleDeviceCandidate` 是 Feature 可见的**待验证设备候选**，不是“可用设备”或“已确认型号”。Manager 在内部保留与之对应的 `BleDiscoveredDevice`，后者携带完整广告事实和 `candidateProfiles`，仅供 Core BLE 连接确认使用。Feature 只能根据名称、RSSI 等展示信息选择哪一台物理设备，不能选择 Profile，也不能在此阶段保存绑定、显示已连接或开放控制输出。

| 组件 | 新架构中的边界 |
|---|---|
| `ControllerConnectionFlow` | 维护 Controller UI 状态、会话租约和设备绑定；只调用 Manager 的发现、连接、断开 API。 |
| `BleDeviceDiscoveryService` | 仅由 Manager 调用；从广播产生带候选 Profile 的 Core 内部 `BleDiscoveredDevice`，候选不等于已确认型号。 |
| `BleScanner` | 只扫描及停止扫描；不筛选型号、不连接、不读服务。 |
| `BleConnectionManager` | Feature 的统一 BLE 门面；委托发现，接收完整发现上下文，管理扫描/连接切换、连接生命周期、断连与后续输出路由；不重复实现发现或 GATT 确认规则。 |
| `BleDeviceSession` | 一次物理连接的确认事务；任一必需结构或身份校验失败即关闭 GATT/物理连接，不能产生可写会话。 |
| `BleGattSession` | 封装单台已连接设备的 discover/read/write/subscribe 与资源释放。 |
| `BleDeviceProfileResolver` | 纯匹配与校验；扫描阶段仅产生候选，连接后才按 GATT 事实与读取值唯一确认。 |

目标 Manager API 如下。当前 `discoverDevices(...)` 和 `stopDiscovery()` 已接入 `BleDeviceDiscoveryService`：Manager 缓存内部发现记录并仅输出 `BleDeviceCandidate`。`connectCandidate(...)`、显式 `BleConnectionRequest` 和结构化连接结果仍待接入；Controller 仍使用旧 `scanDevices()`。

```dart
class BleConnectionManager {
  Stream<List<BleDeviceCandidate>> discoverDevices(BleScanRequest request);
  Future<void> stopDiscovery();

  Future<BleConnectionResult> connectCandidate(
    BleDeviceCandidate candidate,
    BleConnectionRequest request,
  );
  Future<void> disconnect();
}
```

```dart
sealed class BleConnectionResult {}

class BleConnectionSucceeded extends BleConnectionResult {
  final BleDevice device;
  final BleDeviceProfile confirmedProfile;
  final int sessionId;
}

class BleConnectionFailed extends BleConnectionResult {
  final BleDevice device;
  final BleConnectionFailureReason reason;
}

enum BleConnectionFailureReason {
  linkFailed,
  gattDiscoveryFailed,
  incompatibleProfile,
  ambiguousProfile,
  identityReadFailed,
  cancelled,
}
```

调用规则：

1. `discoverDevices()` 委托 `BleDeviceDiscoveryService.discover()`；Manager 在内部缓存每个 `BleDiscoveredDevice`，再只向 Feature 返回不含广告/Profile 细节的 `BleDeviceCandidate`。
2. Feature 选择设备后进入 `connecting`，调用 `connectCandidate(candidate, request)`；Manager 从当前发现缓存取回对应的 `BleDiscoveredDevice`，先停止发现，再开始连接确认，避免同一适配器并发扫描与建链。
3. 只有得到 `BleConnectionSucceeded` 后，Feature 才可更新为 `connected`、保存设备绑定并允许控制输出；`confirmedProfile` 由 Core BLE 保存和消费，Feature 不应据此做协议分支。
4. 得到 `BleConnectionFailed` 时，Feature 保持或重新展示候选列表并显示失败原因；不得保存绑定、标记已连接或开放 `writeOutput`。
5. `BleConnectionRequest` 由 Feature 创建，声明本次连接的重连策略；Manager 持有并执行它，但不推断业务是否仍需要连接。
6. 用户主动断开、登出或 Feature 撤销请求时，Manager 清除 Request，关闭 Session，并禁止后续自动恢复。
7. 链路丢失时，Manager 仅在 Request 仍有效且策略允许时重连；否则转为 `disconnected`。

连接失败时，`BleDeviceSession` 必须清理已经建立的物理连接和 GATT 资源，并将结构化失败结果交回 Manager；Manager 转为 `disconnected`，而不是把未确认设备留在可写状态。未来同时连接多个外设时，应由 `BleConnectionRegistry`（或 `BleConnectionCoordinator`）持有共享的 DiscoveryService/Scanner，并为每台设备维护独立的 Manager/Session；Feature 仍只面对同一套发现和连接接口。

迁移 Controller UI 时，应将 `startScan()` 替换为订阅 `BleConnectionManager.discoverDevices(...)`，并将 `connectDevice(BleDevice)` 替换为 `connectCandidate(BleDeviceCandidate, request)`；完成前必须保留旧路径，避免影响已连接的 OMAO-ONE。

<br>
<br>

### 2.3 控制信号写入

BleSignalFrameEncoder 负责“协议编码”，BleDeviceOutputEncoder 负责“组装可发送输出”。

```text
  DeviceSignal
    │
    ▼
  BleSignalFrameEncoder
    └─ 按具体设备协议生成 payload 字节
    │
    ▼
  BleDeviceOutputEncoder
    └─ 组合 Profile ID、GATT 写入端点、payload
    │
    ▼
  BleDeviceOutput
    └─ 交给 BleConnectionManager / BleGattSession 实际写入
```

分工：
- BleSignalFrameEncoder
    - 每种控制帧协议一个实现；
    - 只知道 DeviceSignal → Uint8List payload；
    - 不知道 UUID、服务、连接或写入操作。
    - 例如旧双电机的 LegacyDualMotorSignalFrameEncoder，单电机的 SingleMotorSignalFrameEncoder。

- BleDeviceOutputEncoder
    - 不理解任何控制帧格式；
    - 从 BleDeviceProfile 获取：
        - signalFrameEncoder 生成 payload；
        - BleDeviceProfileConfig 派生的 signalEndpoints 确定写入位置；
        - Profile ID 标记输出属于哪个型号协议。
    - 生成 BleDeviceOutput。


<br>
<br>


## 3. 协议契约、Profile 与纯转换

### 3.1 逻辑信号 `DeviceSignal`

路径：`lib/core/bluetooth/models/device_signal.dart`

`DeviceSignal` 表示一次输出 tick 的逻辑强度与可选时序，不是波形帧或 BLE 实际字节，也不包含页面、UUID 或字节位置。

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

缺失输出为 `0`，`levelOf` 统一限制到 `0..100`；构造时冻结输入 Map。单电机 Profile 只读取其配置的一条逻辑输出。

### 3.2 蓝牙设备配置 `BleDeviceProfile`

路径：`lib/core/bluetooth/ble_device_profile.dart`

Profile 描述一种设备协议：如何识别、信号应写入哪个 GATT 端点，以及使用哪一个控制帧编码器。它不连接、不排队、不写 GATT。

```dart
abstract interface class BleDeviceProfile {
  BleDeviceProfileConfig get configuration;
  BleSignalFrameEncoder get signalFrameEncoder;
  String get id;
  BleSignalEndpoints get signalEndpoints;
}
```

| 实现/配置 | 用途 |
|---|---|
| `LegacyDualMotorBleDeviceProfile` | OMAO-ONE 双电机 Profile，复用旧五字节 codec。 |
| `SingleMotorBleDeviceProfile` | 单电机外壳：从配置选取唯一逻辑输入，再交给硬件 encoder。 |
| `OmaoOneBleProfileConfiguration` | OMAO-ONE 的服务、特征、必需/可选能力与识别规则。 |
| `OmaoMioBleProfileConfiguration` | OMAO-MIO 的 GATT 与型号识别配置；控制帧尚未确认。 |

同一控制帧规则的不同型号复用同一个 `BleSignalFrameEncoder`，只增加不同的 `BleDeviceProfileConfig`。只有帧格式不同，才新增编码器。

### 3.3 GATT 语义与匹配规则

业务层不应感知 GATT UUID、原始字节或平台特征对象，也不应直接进行 GATT 读写。特征必须在 `BleDeviceProfileConfig.characteristics` 中以 `BleCharacteristicRole` 为 key，集中声明 service UUID、characteristic UUID、`read` / `write` / `notify` 权限与必需性。Core BLE 的会话和连接组件通过角色查询该配置，再执行实际 I/O。

| 对象 | 用途 |
|---|---|
| `BleSignalEndpoints` | 信号服务、写特征与可选通知特征；由 `signalWrite` / `signalNotify` 角色派生。 |
| `BleDeviceMatchRule` | 完整名称、兼容前缀、厂商数据、必需/可选服务和读取期望。 |
| `BleCharacteristicReadExpectation` | 指定角色/特征读取后必须完全匹配的字节。 |

`characteristicFor(role)` 用于从语义正向定位 GATT 特征；`roleFor(serviceUuid, characteristicUuid)` 用于将收到的特征反查为语义角色。Core BLE 的底层定位仍必须使用 **service UUID + characteristic UUID**，不能只用 characteristic UUID；上述 UUID 只封装在 Profile 配置和 I/O 层，不暴露给业务层。

OMAO-ONE 配置唯一来源为 `OmaoOneBleProfileConfiguration.profile`。OMAO-MIO 以 `2A24 = SL261CLWWST` 校验型号，`F222` 为震动类型，`F320` 为控制端点；帧格式确认前不注册为可发送 Profile。

### 3.4 电机信号编码组件 `BleDeviceOutputEncoder`

路径：`lib/core/bluetooth/ble_device_output_encoder.dart`

`BleDeviceOutputEncoder` 是已实现的纯转换组件。它持有一个已选定的 `BleDeviceProfile`，只将设备协议无关的 `DeviceSignal` 转换为 `signalWrite` 控制端点可消费的输出对象；不连接设备、不排队、不写 GATT，也不处理其他特征的读写。

```text
DeviceSignal
  → BleDeviceOutputEncoder.encode(profile)
  → BleDeviceOutput(profileId + signalEndpoints + payload)
  → BleConnectionManager / BleGattSession.write(...)
```

`BleSignalSender.forProfile(...)` 在当前生产信号路径中创建并使用该组件。Encoder 只能从 Profile 取得控制端点与帧编码规则，不能自行硬编码 UUID；Manager 在真正写入前仍校验当前会话/活动 Profile 与输出端点是否匹配。

待机时间、控制来源等未来若需要写入，应按各自的语义另建命令编码器或命令对象；不能把它们塞入电机信号 Encoder。

### 3.5 控制帧编码器 `BleSignalFrameEncoder`

`BleSignalFrameEncoder` 是 Profile 持有的纯协议组件，统一定义 `DeviceSignal → payload`。它与 `BleDeviceOutputEncoder` 的分工不同：前者理解某一种设备控制帧，后者负责把 Profile、控制端点和该帧组合成 `BleDeviceOutput`。

```dart
abstract interface class BleSignalFrameEncoder {
  Uint8List encode(DeviceSignal signal);
}
```

当前组合关系如下：

```text
ConfiguredBleDeviceProfile
  ├─ BleDeviceProfileConfig
  │    └─ 型号识别、GATT 端点、权限与必需性
  └─ BleSignalFrameEncoder
       └─ DeviceSignal → 该协议的 payload
```

| 编码器实现 | 规则 |
|---|---|
| `LegacyDualMotorSignalFrameEncoder` | 适配旧 `BleDeviceProtocol.encodeSignal(...)`；必须保持 OMAO-ONE 输出逐字节不变。 |
| `SingleMotorSignalFrameEncoder` | 选取配置指定的一路逻辑信号，并按单电机协议生成 payload。 |
| 其他双电机 Encoder | 仅在控制帧规则不同于已有双电机协议时新增。 |

同一帧格式、但型号 UUID 或身份校验不同的设备，不需要新建 Encoder：复用已有 `BleSignalFrameEncoder`，并提供不同的 `BleDeviceProfileConfig` 即可。`LegacyDualMotorBleDeviceProfile` 组合 `LegacyDualMotorSignalFrameEncoder`，后者适配旧 `BleDeviceProtocol`；`SingleMotorBleDeviceProfile` 组合 `SingleMotorSignalFrameEncoder`。两者均通过同一接口被 `BleDeviceOutputEncoder` 调用。

### 3.6 特征值读取解码组件 `BleDeviceReadDecoder`

`BleDeviceReadDecoder` 是按需的纯转换组件。它应持有已确认的 `BleDeviceProfile`，仅为 UI、日志或业务确实需要消费的读取/通知角色注册解码规则；输入为语义角色和原始字节，输出为型号无关的 `BleDeviceEvent` / `DeviceTelemetry`，而非将 UUID 或裸字节交给 UI。

```text
BleGattSession.read / subscribe
  → roleFor(serviceUuid, characteristicUuid)
  → BleDeviceReadDecoder.decode(role, rawBytes)
  → BleDeviceEvent / DeviceTelemetry
  → UI 状态、日志或业务订阅
```

例如，产品需要展示电量时才注册 `batteryLevel` 解码；需要记录控制来源变更时才注册 `controlSource` 解码。未注册的角色返回“未处理”，不应视为协议错误或强行转码。已注册角色出现长度不符或值域非法时，才产生可记录的解码失败结果。它不订阅特征、不更新 UI、不写数据库，也不决定日志策略。

### 3.7 型号解析器 `BleDeviceProfileResolver`

Resolver 是纯组件：不扫描、不连接、不读写。

| 阶段 | 输入 | 结果 |
|---|---|---|
| 广播候选 | 名称、厂商数据及可靠的广播证据 | `matchAdvertisement` 返回一个或多个候选；缺少广播 Service UUID 不能提前排除。 |
| GATT 结构校验 | `BleGattFacts` | 校验必需服务、特征及访问属性；可选服务只形成分支。 |
| 身份确认 | 已读取的期望特征值 | `confirmUnique` 只接受唯一完全匹配的 Profile。 |

旧 `resolve(...)` 为兼容入口，重叠候选按配置顺序选择；新 `BleDeviceSession` 必须使用 `confirmUnique(...)`，歧义即失败。


## 4. 平台 BLE I/O 基础设施

### 4.1 `BlePlatformAdapter` 与 `GattCommandQueue`

`BlePlatformAdapter` 是 `flutter_blue_plus` 的窄适配边界，提供适配器状态、扫描、设备、连接和服务发现。Core 上层不能直接调用插件静态 API。

`GattCommandQueue` 串行化同一设备的发现、读、写和订阅。普通周期信号繁忙时可丢弃；零强度安全停止可提高优先级排队。断开/销毁取消尚未执行的命令。

### 4.2 扫描服务 `BleScanner`

`BleScanner` 只管理系统扫描和不可变广播事实，不识别型号、不连接、不读 GATT。

```dart
abstract interface class BleScanner {
  Stream<BleScanAdvertisement> scan(BleScanRequest request);
  Future<void> stop();
  bool get isScanning;
}
```

`BleScanRequest` 只表达 timeout 等平台选项；`BleScanAdvertisement` 包含 deviceId、名称、RSSI、厂商数据、服务 UUID 与 service data。同一适配器默认仅允许一项活动扫描；多页面共享扫描必须在上层多播，不能重复调用平台扫描。

### 4.3 GATT 会话服务 `BleGattSession`

`BleGattSession` 是一台已连接设备、一次连接期间的 I/O 服务：`discover()` 产生 `BleGattFacts`，并提供按 `BleGattCharacteristicRef` 精确定位的 `read` / `write` / `subscribe` / `close`。

它不保存 Profile、不解释业务错误、不决定连接意图或重连。`close()` 与底层断线都会使会话失效并释放通知资源。


## 5. 设备发现与连接会话

### 5.1 ble设备发现服务 `BleDeviceDiscoveryService`

DiscoveryService 是 Manager 的内部发现依赖：它订阅 Scanner 原始广播，调用 Resolver 的广告规则筛选候选，按 `deviceId` 合并重复广播并输出 `Stream<List<BleDiscoveredDevice>>`。Feature 不直接创建或订阅该 Service。

扫描阶段只产生候选，不确认型号：广播缺少 Service UUID 时仍可按名称保留；多个 Profile 命中时保留全部候选；连接后再校验 GATT。`BleDiscoveredDevice` 必须携带展示用 `BleDevice`、完整广告事实和候选 Profile 进入 Manager 的连接入口，不能只传 `deviceId`。Manager 将其投影为仅含展示数据的 `BleDeviceCandidate` 后才返回给 Feature，并保留 `deviceId → BleDiscoveredDevice` 映射以完成后续连接。

```dart
class BleDeviceDiscoveryService {
  Stream<List<BleDiscoveredDevice>> discover(BleScanRequest request);
  Future<void> stop();
}
```

| 方法 | 输入 | 返回 | 调用方 |
|---|---|---|---|
| `discover` | `BleScanRequest`：扫描超时、平台扫描选项 | `Stream<List<BleDiscoveredDevice>>`：每次广播合并后的 Core 内部发现记录快照 | 仅 `BleConnectionManager`；它缓存完整记录，并向 Feature 投影为 `Stream<List<BleDeviceCandidate>>`。 |
| `stop` | 无 | `Future<void>` | Manager 在开始连接、用户取消发现、登出或释放资源时调用。 |

`BleDiscoveredDevice` 的内容为：

```text
BleDiscoveredDevice
  ├─ device: BleDevice                    // 展示及后续连接所需的 ID、名称、RSSI
  ├─ advertisement: BleScanAdvertisement  // 原始广播事实，仅 Core BLE 使用
  ├─ candidateProfiles                    // 暂定 Profile 列表，仅 Core BLE 使用
  └─ candidate: BleDeviceCandidate        // 不含 GATT/Profile 细节的 Feature 投影
```

### 5.2 ble设备会话 `BleDeviceSession`

Session 编排一台设备从选择到确认可用：

```text
BleDiscoveredDevice → connect → GattSession.discover
  → validateGattStructure → read identity → confirmUnique
  → ready + confirmedProfile
```

唯一匹配进入 `ready`；缺少必需结构、身份不匹配或歧义时关闭 GATT、断开设备并失败。它发布 `idle / connecting / ready / failed / closed` 快照；意外断线为 `failed(linkLost)`，Session 自身绝不自动重连。


## 6. 连接管理与多设备

### 6.1 `BleConnectionManager`

Manager 是连接生命周期协调器，不是 Scanner、Resolver 或工具类。它管理连接意图、活动会话、状态流、断开/重连策略和输出路由。

| 输入/输出 | 责任 |
|---|---|
| `BleDiscoveredDevice` | 新路径 `connectDiscoveredDevice(...)` 的连接输入。 |
| 生命周期事件 | 根据用户意图决定是否可重试；不能因任意断链无条件重连。 |
| `BleDeviceOutput` | `writeOutput(...)` 校验 Profile ID 与端点，再写入 ready Session 或兼容旧连接。 |
| 状态/设备信息流 | 面向 UI 的状态投影；UI 不依赖平台设备对象。 |

新路径：`DiscoveryService → Manager → DeviceSession → confirmedProfile → writeOutput → GattSession.write`。

### 6.2 多设备 `BleConnectionRegistry`

当前 Manager 可作为单活动 Session 实现。未来不应增加 `deviceA/deviceB` 字段，而应按 deviceId 或序列号管理多个独立 Session：

```text
Registry
  ├─ device A → Session A → Profile A → Sender A
  └─ device B → Session B → Profile B → Sender B
```

每台设备独立拥有 Profile、GATT 队列、订阅、失败清理和重连策略；初期可串行连接，是否并发只改变 Registry 调度。


## 7. 信号输出控制

### 7.1 `BleSignalArbitrator`

仲裁器管理 preset、resonance、story 的授权与独占：未授权来源一律拒绝，切换来源先停止，Story 独占期间其他来源不能恢复输出。它不编码、不连接。

### 7.2 `BleSignalSender` 与 transport

Sender 是已确认设备会话上的输出调度服务：保留一条最新待发送信号、固定周期节流、避免重叠写入，并在断连、会话结束与安全停止时收敛输出。

```text
Feature → Arbitrator → Sender → DeviceSignal → OutputEncoder
                                  → BleDeviceOutput → Manager / GATT Session
```

| 边界 | 含义 |
|---|---|
| `DeviceSignal` | 新的逻辑输入，不含型号、UUID、字节规则。 |
| `BleSignal` | 兼容输入；Sender 在边界转为 `DeviceSignal`。 |
| `BleDeviceOutput` | Profile ID、端点和 payload。 |
| Session-aware transport | 在最终写入前验证账户 session generation，阻止迟到普通包。 |

普通输出仅在可写链路上发送；周期内只保留最新值；零强度停止优先尝试一次，成功后停止定时器；断线不补发、不隐式重连。Sender 不负责扫描、连接、型号确认、重连或来源优先级。


## 8. 旧 OMAO-ONE 兼容与当前接线状态

### 8.1 兼容基线

`BleDeviceProtocol` 保留五字节帧 `[swing, vibration, durationHi, durationLo, delay]`。`LegacyDualMotorBleDeviceProfile` 对相同普通值、边界、时序、缺失通道和越界输入，必须与其逐字节相同。

### 8.2 当前生产接线

- `bleSignalArbitrator` 已构造 `BleSignalSender.forProfile(...)`，用 `LegacyDualMotorBleDeviceProfile` 生成 `BleDeviceOutput`。
- 控制器、共鸣、Story 仍提交 `BleSignal`；Sender 在边界转换为 `DeviceSignal`，业务层不知晓 Profile、UUID 或帧格式。
- `BleConnectionManager.writeOutput(...)` 已是生产发送出口。新 Session 只写确认端点；旧 OMAO-ONE 路径要求已解析 Legacy Profile 且端点完全匹配，再复用原 GATT 队列、会话校验、写失败恢复和安全停机。
- UI 扫描/连接仍调用旧 `connect(BleDevice)`，以保留名称兼容回退与宽松 GATT 行为。新设备只能通过 `connectDiscoveredDevice(...)`、Profile-aware Sender 和 `writeOutput(...)` 发送。

### 8.3 后续迁移顺序

1. 真机确认 OMAO-ONE 的完整必需 GATT 结构与写入模式；
2. UI 扫描迁移至 `BleScanner + BleDeviceDiscoveryService`；
3. UI 建链迁移至 `connectDiscoveredDevice(...)` / `BleDeviceSession`；
4. 引入 Registry 后开放多设备 UI 与按设备路由的 Sender。

第 1 步完成前，不能强制旧 OMAO-ONE 走严格 `BleDeviceSession` 校验。
