# VEGA 3.0.2 · 星际公民独立座舱

Windows、Android 手机 / 平板、iPhone / iPad 各自连接《星际公民》游戏客户端。每台设备可独立选站、查看告警、设置船型按键和手动操作。游戏仍须在电脑上运行，但移动端不再需要安装或启动 Windows 版 VEGA。

**[下载与校验](https://github.com/RicardoLSW/vega-cockpit/releases) · [3.0.2 更新说明](releases/v3.0.2.md)** · [源码构建与验收](apps/cockpit/README.md) · [构建与更新](docs/build.md) · [可选 Stream Deck MK2](integrations/stream-deck/README.md)

![Windows 综合驾驶舱：中央显示飞行仪表和四面护盾，两侧为燃料、供电、任务和个人状态，底部为船型按键与四个工作站](docs/images/windows.webp)

*Windows · 综合驾驶舱。本文配图均由 VEGA 3.0.2 的 Flutter 界面渲染，读数为合成数据，不是实机游戏遥测。*

## 安装与升级

在 Releases 的 **v3.0.2 → Assets** 下载对应文件，用 `SHA256SUMS` 校验。若尚未列出 v3.0.2，请等待正式发布；[v3.0.1](https://github.com/RicardoLSW/vega-cockpit/blob/v3.0.1/README.md) 的移动端不能通过修改地址切换为直连。

- **Windows x64**：运行 `VEGA-3.0.2-Windows-x64-Setup.exe`，或完整解压 `VEGA-3.0.2-Windows-x64.zip` 后运行 `cockpit.exe`，保留同目录的 `vega-host.exe`。程序未做代码签名，需 [Visual C++ x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)。
- **Android**：安装正式签名的 `VEGA-3.0.2-Android.apk`。**iPhone / iPad**：用 macOS + Xcode [从源码构建](apps/cockpit/README.md#从源码运行)，不提供 IPA。

**从 v3.0.1 升级需手动安装。** 如需回放或清理黑匣子记录，请先在旧版处理，再从托盘彻底退出 Windows 版 VEGA。新版移除了 Windows 共享、设备配对和浏览器端；移动端请按下方步骤重新连接，旧证书和配对信息不是游戏遥测口令。

> Windows 自动连接不再限于只读。若只需查看，请关闭游戏的 **Game Telemetry Actions**。若不希望沿用已保存的口令，可在升级前点「忘记本机口令」。

## 连接游戏

1. 在游戏 **Options → Comms, FOIP, VR & Head Tracking** 开启 **Game Telemetry**。性能调试字段需要 **Game Telemetry Debug Info**。使用手动按键需启用 **Game Telemetry Actions**。
2. **Windows**：同机直连 `127.0.0.1`，座舱与 `vega-host.exe` 仅通过本机管道通信。只在游戏电脑使用时，保持 **Local Services Access → Local Only**。关闭窗口会收至托盘，不会断开连接。
3. **Android / iOS / iPadOS**：在本人可信私网内，把游戏的 **Local Services Access** 设为 **External**。在每台设备填游戏电脑的私网 IPv4 和游戏端口（默认 `2942`），iOS 允许本地网络访问。不再使用旧的共享端口、二维码或证书。
4. 在本机输入 **Game Telemetry Passphrase**（不是 RSI 密码）。可选「记住遥测口令，下次自动连接」。收到有效帧后才保存；下次打开可直接手动操控，不用再次授权。断开不等于忘记。换地址或更换口令时，先忘记旧口令。游戏暂时未启动时自动退避重连；口令被拒绝则停止重试、清除对应失效记录并提示重新输入。

**数据边界**：仅连接本人游戏与本地外设。官方 External 会监听全部网卡，游戏 gRPC 不加密，不对公网开放。Windows 以当前用户 DPAPI 保护口令，移动端用本机安全存储。应用不转发遥测、不自动操作游戏；每台设备分别受游戏当前场景、座位、可用动作和限频约束。切换载具或断流清除失效状态；以游戏反馈为准。

### 手机竖屏

| 直连游戏 | 综合驾驶舱 | 自定义操控台 |
| :---: | :---: | :---: |
| ![游戏电脑 IPv4、默认端口 2942、遥测口令和可选的自动连接](docs/images/connect.webp) | ![竖屏驾驶舱：飞行仪表下方显示个人状态，底部按键可翻页](docs/images/phone.webp) | ![按名称、分类或动作 ID 搜索并按顺序选择按键，保存船型布局](docs/images/controls.webp) |

在驾驶席点操控台最右侧的调节图标，按使用顺序选择 1–8 个动作，点「保存布局」。窄屏点页码换组。编辑和翻页不会触发游戏操作。

## 工作站

驾驶舱、战斗、工程、性能可跟随场景或单独固定。量子航行、任务和生命信息都在驾驶舱内显示。当前版本不提供黑匣子，不删除旧存档。

**平板横屏 · 量子航行**：中央仪表切换为目的地、抵达倒计时和剩余距离，两侧仍可查看供电和任务。

![平板量子航行：从微科星前往弧光星，距抵达 1 分 48 秒，剩余 7.142 Gm](docs/images/tablet.webp)

## 版本与更新

仅主动检查时访问 GitHub 最新正式版。v3.0.1 和 v3.0.2 均未内置独立更新验签公钥，只能检查版本，不能在应用内安装更新。详见[签名与验证](docs/build.md#更新信任链)。

非官方免费项目，与 RSI、Cloud Imperium Games 和 Elgato 无隶属关系，未获其背书或支持。基于 [SDK sc-5.0.4 与许可](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)，读数受版本、场景及座位限制。[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)请只描述问题，不要附口令、真实帧或记录库。
