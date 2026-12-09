# Resonance 共鸣模块

Resonance 负责媒体播放、音频时间线、全局共鸣模式和强度意图；不直接管理 BLE。

播放器不保存或要求“选中设备”。是否可控制由 Device runtime catalog 中全部 ready 且可输出的设备决定；UI 模式为 `off`、`resonance`、`preset`、`story`，不从某一台设备的 owner 反推。输出授权仍通过 Device 的逐设备 grant 接口完成；不新增全局多设备协调器，Resonance 自己的既有输出组件维护当前 target → grant 集合，并把时间线帧 fan-out 至全部可用设备。

媒体、合集、字幕、信号文件和导入仍由 Resonance Repository 与用户存储管理，和设备输出授权相互独立。

## 输出授权范围与生命周期

- Resonance 是一个业务 owner。用户明确启动同步/播放时，输出组件读取当前全部 `ready && outputAvailable` 的设备 session，对每个 target 分别申请 `DeviceOutputOwner.resonance`，并只向申请成功的 grant 输出。Device 仍逐 target 执行 Policy；不存在跨设备 grant、批量原子提交或对被拒绝 target 的降级直写。
- 输出组件以 `Map<DeviceSignalControlTarget, DeviceOutputGrant>` 持有自己的授权。设备进入当前 ready 集合时可加入该 map；离开集合、业务结束或切换到 `preset` / `story` 时，逐个停止其生产者并 `releaseOutput`。ONE 和 MIO 只是在其各自 Profile 下编码不同的逻辑帧，二者必须覆盖同一业务 session 集合，不能因产品不同形成不同的授权范围。
- Resonance 的正强度只能由可见的用户启动/调整动作建立。进入页面、恢复路由、Provider 重建、重新连接、模式对账、读取缓存的 timeline/强度或其他业务释放授权，均只能保持关闭，不得自行申请新 grant 或把缓存正值重新发送。用户未显式启动的设备/通道必须保持 `0`。
- 任一 grant 收到 `transitioning`、`revoked`、`unavailable`，或提交返回拒绝时，立即删除该 map 项、停止该 target 的发送器和播放登记，并丢弃缓存的输出绑定；以后不得因同一轮 reconcile 自动恢复。需要再次输出时，必须由新的明确用户动作重新以当前全部 session 申请。这样授权交接或安全停止后返回业务页面不会重新打开外设。
