# VEGA 3.0 · 星际公民独立座舱

**当前源码（尚未发布）**：Windows、Android 手机 / 平板、iPhone / iPad 各自连接《星际公民》游戏客户端。每台设备可独立选站、查看告警、设置船型按键和手动操作。游戏仍须在电脑上运行，但移动端不再需要安装或启动 Windows 版 VEGA。已移除 Windows 共享、设备配对和浏览器端。

[源码构建与验收](apps/cockpit/README.md) · [构建与更新](docs/build.md) · [可选 Stream Deck MK2](integrations/stream-deck/README.md) · [历史发布](https://github.com/RicardoLSW/vega-cockpit/releases)

> 已发布的 [v3.0.1](releases/v3.0.1.md) 仍是旧版连接流程，不能通过修改地址获得新版直连。请以对应标签的说明为准。旧证书和配对信息不是游戏遥测口令。

## 连接游戏

1. 在游戏 **Options → Comms, FOIP, VR & Head Tracking** 开启 **Game Telemetry**。性能调试字段需要 **Game Telemetry Debug Info**。使用手动按键需启用 **Game Telemetry Actions**。
2. **Windows**：同机直接连接 `127.0.0.1`。只在游戏电脑使用时，保持 **Local Services Access → Local Only**。
3. **Android / iOS / iPadOS**：在本人可信私网内，把游戏的 **Local Services Access** 设为 **External**。在每台设备填游戏电脑的私网 IPv4 和游戏端口（默认 `2942`），iOS 允许本地网络访问。不再使用旧的共享端口、二维码或证书。
4. 在本机输入 **Game Telemetry Passphrase**（不是 RSI 密码）。可选「记住遥测口令，下次自动连接」。收到有效帧后才保存；下次打开可直接手动操控，不用再次授权。断开不等于忘记。换地址或更换口令时，先忘记旧口令。游戏暂时未启动时自动退避重连；口令被拒绝则停止重试、清除对应失效记录并提示重新输入。

**数据边界**：仅连接本人游戏与本地外设。官方 External 会监听全部网卡，游戏 gRPC 不加密，不对公网开放。Windows 以当前用户 DPAPI 保护口令，移动端用本机安全存储。应用不转发遥测、不自动操作游戏；每台设备分别受游戏当前场景、座位、可用动作和限频约束。切换载具或断流清除失效状态；以游戏反馈为准。

## 工作站

驾驶舱、战斗、工程、性能可跟随场景或单独固定。量子、任务、生命信息在驾驶舱内显示，底栏可按船型选择 1–8 个动作。当前版本不提供黑匣子，不删除旧存档。下图是既有版本的合成预览，不代表直连实测。

![Windows 综合驾驶舱：两侧显示燃料、供电和任务，中间显示速度、方向、高度与四面护盾](docs/images/windows.webp)

Windows 需 Visual C++ x64 运行库；安装后保留 `cockpit.exe` 和同目录的 Rust 核心 `vega-host.exe`，后者仅使用本地管道。可收至托盘。Android APK 需签名后安装，iOS 在 macOS + Xcode 自建，不提供 IPA。

## 版本与更新

仅手动检查时访问 GitHub 正式版，未配置独立更新验签公钥时仅可检查版本。启用验签后安装前仍需用户主动发起，Windows 更新只重启 VEGA，Android 由系统确认。详见[签名与验证](docs/build.md#更新信任链)。

非官方免费项目，与 RSI、Cloud Imperium Games 和 Elgato 无隶属关系，未获其背书或支持。基于 [SDK sc-5.0.4 与许可](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)，读数受版本、场景及座位限制。[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)请只描述问题，不要附口令、真实帧或记录库。
