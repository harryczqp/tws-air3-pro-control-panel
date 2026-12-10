# Phase 1 · 协议与 macOS 可行性

## 结论

MacBook Pro（Mac16,8，M4 Pro）运行 macOS 27.0.1（26A434），Air3 Pro 已配对并设为默认音频输出。2026-12-04 的只读探测通过 CoreBluetooth 完成 GATT 握手并读取降噪、电量、型号与固件。CLI 采用这条路径。IOBluetooth 能解析 Classic SDP 记录，但本机的异步 RFCOMM 打开请求未完成，现阶段不把它用作自动回退。

## 源码与设备文档

- HyperEars 在 Android 真机记录中确认 Air3 Pro 的专用 RFCOMM UUID `00000837-d102-11e1-9b23-00025b00a5a5` 和三种降噪模式。其 Kotlin 适配器使用 v4 握手、v3 空载荷降噪查询、v4 电量查询，以及 v3 `mode 04 00` 设置。适配器初始化只发握手、查降噪和查电量。[Air3 Pro 抓包](https://github.com/silverpoetry/HyperEars/blob/91d6804af40fa749bb80608a30b5bd9369a96cee/docs/vivo-tws-air3-pro-protocol.md) · [适配器](https://github.com/silverpoetry/HyperEars/blob/91d6804af40fa749bb80608a30b5bd9369a96cee/integration/src/main/java/dev/hyperears/integration/VivoEarbudAdapter.kt) · [编解码](https://github.com/silverpoetry/HyperEars/blob/91d6804af40fa749bb80608a30b5bd9369a96cee/protocol/src/main/java/dev/hyperears/protocol/vivo/VivoTwsProtocol.kt)
- TWS-Pods-PC 的 Python 实现确认同一服务 UUID、命令号、Air3 Pro 降噪后缀和电量请求版本。其文档的版本表把电量响应也列为 v4，但 HyperEars 的 Air3 Pro 抓包明确显示响应为 v3。TWS-Pods-PC 记录的通知初始化链来自 TWS 3e，GATT 写入属性 `0x04` 来自 TWS 5。Windows 传输层使用 Winsock 和配对设备注册表，这些接口在 macOS 上没有直接对应实现。[协议记录](https://github.com/Zhaoyi-ya/TWS-Pods-PC/blob/3350f424c1ab69c4bc6cff92dd7b603fb0025db2/vivo/PROTOCOL.md) · [编解码](https://github.com/Zhaoyi-ya/TWS-Pods-PC/blob/3350f424c1ab69c4bc6cff92dd7b603fb0025db2/vivo/vivo_protocol.py) · [Windows 传输](https://github.com/Zhaoyi-ya/TWS-Pods-PC/blob/3350f424c1ab69c4bc6cff92dd7b603fb0025db2/vivo/transport.py)
- 两个仓库均附 GNU GPL v3。本项目独立编写 Swift 实现，只参考服务标识、协议字段和抓包数据，未复制或链接上游实现。[HyperEars 许可证](https://github.com/silverpoetry/HyperEars/blob/91d6804af40fa749bb80608a30b5bd9369a96cee/LICENSE) · [TWS-Pods-PC 许可证](https://github.com/Zhaoyi-ya/TWS-Pods-PC/blob/3350f424c1ab69c4bc6cff92dd7b603fb0025db2/LICENSE)

Classic GAIA 帧为 `FF version flags length vendor(2) command(2) payload`。`length` 仅计算载荷，厂商和命令为大端。参考编解码实现也描述了 `flags & 0x02` 的双字节大端长度及 `flags & 0x01` 的尾部 XOR。GATT 消息直接从厂商字段开始，由特征通知提供消息边界。

| 操作 | 厂商 | 请求 → 响应 | Air3 Pro 载荷 |
| --- | --- | --- | --- |
| 握手 | `000A` | `0300` → `8300` | 空 → `00 03 03 01` |
| 查降噪 | `001B` | `0230` → `8230` | 空 → `00 mode 04 00` |
| 设置降噪 | `001B` | `0130` → `8130` | `mode 04 00` → `00 mode 04 00`，另有 `8230` 上报 |
| 查电量 | `001B` | `0207` → `8207` | 空 → `00 L R C flags` |
| 查型号 | `001B` | `021B` → `821B` | 空 → 状态加长度前缀字符串 |
| 查固件 | `001B` | `021C` → `821C` | 空 → 二进制版本字段 |

模式字节为 `00` 降噪、`01` 关闭、`02` 通透。电量为 `0...100`，`FF` 表示不可读，标志位 0、1、2 分别对应左耳、右耳、盒。握手和响应首字节 `00` 表示成功。

## 本机只读证据

| 项目 | 观测 |
| --- | --- |
| Classic | `pairedDevices` 枚举到已连接 Air3 Pro。`performSDPQuery` 完成状态 `0`。按专用 UUID 解析成功，当前设备通道号 `12`。`openRFCOMMChannelAsync` 提交状态 `0`，两次探测各等待约 16 秒均未收到打开回调，其中一次 `isOpen()` 为 `false`。随后只关闭 RFCOMM 对象。 |
| BLE 发现 | `retrieveConnectedPeripherals(withServices:)` 返回 Air3 Pro。一次无过滤扫描也发现同名可连接外设，广告未列出目标服务 UUID。GATT 服务发现确认 `00001100-d102-11e1-9b23-00025b00a5a5`。 |
| BLE 特征 | `00001101-…` 属性 `0x08`，使用 `.withResponse`。`00001102-…` 属性 `0x12`，开启通知成功。`00001103-…` 属性 `0x16`，业务无需使用。 |
| 握手 | `00 0A 03 00` → `00 0A 83 00 00 03 03 01` |
| 降噪 | `00 1B 02 30` → `00 1B 82 30 00 01 04 00`（关闭） |
| 电量 | `00 1B 02 07` → `00 1B 82 07 00 64 64 FF 00`（双耳 100%，盒不可读） |
| 型号 | `821B` 载荷由状态字节和两个长度前缀字段组成，字段为 `DPD2431A` 和 `VV96D`。显示名来自 macOS 设备名。 |
| 固件 | `821C` 载荷 `00 01 02 03 04 05 09 0C 0D 11 12 15 13`，按上游已知的索引 2、5、6 解得 `2.5.9`。 |

本机的只读 GATT 查询无需额外注册命令。探测期间耳机仍是系统音频输出，说明 GATT 会话可以和音频连接共存。Classic 的提交返回值只能证明请求已开始，实际打开失败的原因尚未定位。当前也只有一个 Air3 Pro 样本，其他固件、硬件批次以及较早的 macOS 版本尚待验证。

## 权限、签名与平台接口

- 本地 CLI 将 `NSBluetoothAlwaysUsageDescription` 嵌入 Mach-O `__TEXT,__info_plist`，GUI 阶段需在应用包 `Info.plist` 声明同一用途。本机在探测进程中看到 `.allowedAlways` 与 `.poweredOn`。首次授权和拒绝可由系统管理。无管理员权限要求。[Apple 蓝牙用途说明](https://developer.apple.com/documentation/bundleresources/information-property-list/nsbluetoothalwaysusagedescription)
- 本地构建采用非沙盒运行。若另行启用 App Sandbox，蓝牙需要 `com.apple.security.device.bluetooth`。Developer ID 签名、公证和 App Store 分发需要单独配置及验证。[Apple Bluetooth entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.bluetooth) · [Developer ID](https://developer.apple.com/developer-id/)
- macOS SDK 提供 `IOBluetoothDevice` 的 SDP/RFCOMM API，以及 `CBCentralManager` 和 `CBPeripheral` 的 GATT API。`registerForConnectionEvents(options:)` 在本机 SDK 标记为 macOS 不可用。后续自动恢复可使用 CoreBluetooth 的外设连接回调，以及对已知 UUID 提交新的连接请求。[IOBluetoothDevice](https://developer.apple.com/documentation/iobluetooth/iobluetoothdevice) · [CoreBluetooth Central](https://developer.apple.com/documentation/corebluetooth/cbcentralmanager)

实现与验收状态另见 [阶段验收](validation.md)。

复测中，GATT 特征订阅有时早于 Classic 音频端点恢复，期间可能没有 GAIA 握手响应。重连实现订阅 CoreAudio 的音频设备列表变化，在 Air3 Pro 输出端点恢复后重新握手。CoreAudio 监听读取设备列表及名称，不访问麦克风或播放内容。

本机还实测了独立的 WidgetKit 控制中心入口。使用 `OpenURLIntent` 发送应用的自定义 URL 时，控件可添加，但点击在 `chronod` 返回错误 1107。Apple 将该 API 的目标描述为 Universal Link。当前本地包采用临时签名，桌面小组件继续使用已在真机通过的 `Link` 路径。当前 SDK 的公开接口未发现让 vivo 耳机接入 AirPods 专用声音面板的方式。 [Apple OpenURLIntent](https://developer.apple.com/documentation/appintents/openurlintent)
