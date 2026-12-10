# vivo TWS Air3 Pro · macOS 控制工具

AppKit 菜单栏入口、SwiftUI 控制面板和 Swift 命令行共用 CoreBluetooth 控制层。桌面和通知中心的 WidgetKit 小组件显示状态，可直接切换降噪模式。Air3 Pro 在 Mac 上播放音频时，正式 CLI 已完成降噪、通透和关闭的真机切换。实测范围见 [阶段验收](docs/validation.md)。

## 构建与运行

使用 macOS 14 或以上和带 Swift 6 工具链的 Xcode 构建。命令行可单独使用 SwiftPM 构建。真机验证环境是 macOS 27.0.1、Xcode 27.1 和 Apple Silicon。

### 预构建制品

发布文件夹的 `dist` 中提供 `Vivo TWS.zip` 与 `VivoTWSCLI`。预构建制品适用于 Apple Silicon Mac。解压 `Vivo TWS.zip` 后，将 `Vivo TWS.app` 放入「应用程序」。从网上下载时，macOS 可能要求在「系统设置 → 隐私与安全性」中允许打开本地签名的应用。首次使用时仍需允许蓝牙访问。

应用图标的原始 SVG 和打包用的 ICNS 都在 `Support/Assets`。

### 菜单栏应用

```sh
./Scripts/build-app.sh
ditto ".build/package/Vivo TWS.app" "/Applications/Vivo TWS.app"
open "/Applications/Vivo TWS.app"
```

更新前先退出当前运行的 Vivo TWS。构建产物放在隐藏的 `.build/package` 目录，日常从「应用程序」打开安装版。首次打开时允许「Vivo TWS」访问蓝牙。点当前桌面顶部的耳机图标，控制面板会在图标下方打开。面板把「降噪」「关闭」「通透」并排显示，切换后窗口可继续使用。MacBook 内屏菜单栏空间不足时，可查看外接屏的菜单栏，或从「应用程序」打开 `Vivo TWS` 的控制窗口。关闭窗口后控制仍在菜单栏运行。耳机出盒并恢复 Mac 音频连接时，应用监听设备变化并重新握手。若面板仍显示等待，可点「重新连接」立即重试。

「登录时启动」使用 macOS 的 `SMAppService`，默认关闭。可在安装后开启。如果菜单提示待批，可在「系统设置 → 通用 → 登录项与扩展」批准。本地构建默认使用 ad-hoc 签名，重新构建可能触发新的蓝牙授权。已有签名证书时可为构建脚本设置 `VIVOTWS_SIGN_IDENTITY`。

当前可用的三档入口是菜单栏面板与桌面小组件。macOS 的 AirPods 降噪面板由系统管理，公开接口未提供第三方设备的接入方式。

### 桌面与通知中心小组件

安装后打开应用一次。可从桌面空白处的右键菜单或通知中心底部打开「编辑小组件」，搜索 **Vivo TWS**，选小号或中号。若更新时编辑器已经打开，关闭后重新进入。小组件显示应用最近读取的降噪模式和左右耳电量。保持 Vivo TWS 在菜单栏运行。耳机连接后，点击底部的「降噪」「关闭」或「通透」可在后台切换，通知中心侧栏保持打开。点小组件其余区域可打开控制窗口。应用收到耳机确认并回读后更新选中模式。收到耳机上报或切换成功时，应用会请求刷新小组件。保持连接时约每分钟回读一次模式和电量，补齐耳机未主动上报的变化。手动「刷新」成功后也会请求重绘。最终显示时机由 macOS 决定。

本地构建把状态快照写到 `~/Library/Application Support/VivoTWS/Widget/earbuds.json`，扩展的沙盒权限仅允许读取这一文件。使用正式签名时可同时设置 `VIVOTWS_SIGN_IDENTITY` 和对应的 `VIVOTWS_TEAM_ID`，使用 macOS 团队 App Group 共享状态。

### 命令行

```sh
swift build -c release
swift test

.build/release/VivoTWSCLI list
.build/release/VivoTWSCLI info
.build/release/VivoTWSCLI anc status
.build/release/VivoTWSCLI anc on
.build/release/VivoTWSCLI anc off
.build/release/VivoTWSCLI anc transparency
.build/release/VivoTWSCLI watch
```

先把 Air3 Pro 连接到 macOS，并选择为音频输出。出现蓝牙权限提示时允许访问。`list` 输出可发现的 Air3 Pro 和本机 CoreBluetooth UUID。如果有多副耳机，把 `--device <UUID>` 放在 `info`、`anc` 或 `watch` 前。状态结果为 `on`、`off` 或 `transparency`。

更改模式时，CLI 依次检查握手、设备型号和当前模式。当前模式已经相同则返回 `already_selected`。实际写入只发送一次，收到匹配的设备确认并再次读取目标模式后返回 `ack_and_readback`。出现“模式切换结果未确认”时，先运行 `anc status` 核实耳机实际状态。`watch` 在前台显示快照和设备主动上报，蓝牙断开后尝试恢复已选耳机的控制会话。重连由 CoreBluetooth 和系统音频设备事件触发，恢复后会重新握手并读取状态。按 `Ctrl+C` 退出。

## 故障排查

- **耳机无法发现**。把双耳从盒内取出，在系统设置的蓝牙页面确认 Air3 Pro 已连接，再检查声音输出和 `list`。如果错误发生在多设备环境，使用 `--device` 选择目标。
- **系统拒绝访问**。检查「系统设置 → 隐私与安全性 → 蓝牙」中启动 CLI 的终端或应用权限。检查 Mac 蓝牙是否已打开。
- **有音频但控制超时**。运行 `.build/release/VivoTWSCLI --verbose info` 和 `.build/release/VivoTWSCLI --verbose anc status`。JSON 事件在 stderr，正常结果在 stdout。区分 `gatt_ready`（特征订阅成功）和 `gaia_response`（设备回复命令）。退出只释放应用自己的 GATT 会话。菜单栏日志可通过 `log show --last 5m --info --predicate 'subsystem == "local.vivotws.menu"'` 查看。
- **型号不匹配**。当前降噪写入只对本机实测型号代码 `DPD2431A` 放行。有不同代码时，可先用 `info`、`anc status` 记录只读结果，以判断是否需要新的硬件变体验证。

协议来源、Classic SDP 硬件结果、GATT 特征差异与权限说明见 [协议与可行性](docs/feasibility.md)。
