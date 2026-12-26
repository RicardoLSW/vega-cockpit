# VEGA 3.0.3 · 星际公民独立座舱

把《星际公民》的飞行仪表放在 Windows 副屏，让平板显示护盾和供电，手机查看任务、生命体征或性能。每台设备都直接连接游戏客户端，可以跟随场景，也可以固定在不同的工作站。游戏仍须在电脑上运行，移动端无需安装或启动 Windows 版 VEGA。

**[下载与校验](https://github.com/RicardoLSW/vega-cockpit/releases) · [3.0.3 更新说明](releases/v3.0.3.md)** · [连接游戏](#连接游戏) · [工作站](#工作站) · [源码构建与验收](apps/cockpit/README.md) · [可选 Stream Deck MK2](integrations/stream-deck/README.md)

![Windows 综合驾驶舱：页头显示分片名称，中央是飞行仪表和四面护盾，两侧是推进、供电、任务与个人状态，底部是船型按键](docs/images/windows.webp)

*Windows · 综合驾驶舱。本文 8 张配图均由 VEGA 3.0.3 的 Flutter 界面渲染，使用合成数据，不是真实游戏遥测。*

**3.0.3 的变化**：宽屏放大了两侧读数，界面统一使用等宽字体；量子剩余距离固定显示一位小数。驾驶舱页头显示游戏提供的分片名称，悬停或长按可查看全名。长时间等不到首帧和检查更新失败时，界面会提示下一步。

## 安装与升级

**从 v3.0.2 升级请手动安装。** 前往 [Releases](https://github.com/RicardoLSW/vega-cockpit/releases)，在 **v3.0.3 → Assets** 下载对应文件，用同一版本的 `SHA256SUMS` 校验。若还没有 v3.0.3，请等待正式发布，或查看 [v3.0.2 安装说明](https://github.com/RicardoLSW/vega-cockpit/blob/v3.0.2/README.md)。

| 平台 | 文件与安装方式 |
| --- | --- |
| Windows x64 安装版 | 彻底退出托盘中的旧版 VEGA，再运行 `VEGA-3.0.3-Windows-x64-Setup.exe`。 |
| Windows x64 便携版 | 完整解压 `VEGA-3.0.3-Windows-x64.zip`，保留同目录的 `vega-host.exe`，运行 `cockpit.exe`。 |
| Android | 安装正式签名的 `VEGA-3.0.3-Android.apk`。 |
| iPhone / iPad | 在 macOS 上用 Xcode [从源码构建](apps/cockpit/README.md#从源码运行)，不提供 IPA。 |

Windows 程序未做代码签名，需 [Visual C++ x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)。

**仍在使用 v3.0.1？** 如需回放或清理黑匣子记录，请先在旧版处理。Windows 自动连接不再限于只读；不想沿用已保存的口令，可先点「忘记本机口令」，再从托盘彻底退出并手动升级。新版不会删除旧存档，但已移除黑匣子、Windows 共享、设备配对和浏览器端。移动端需重新直连，旧证书和配对信息不能代替游戏遥测口令。

## 连接游戏

1. 在游戏 **Options → Comms, FOIP, VR & Head Tracking** 开启 **Game Telemetry**。分片名称和性能数据需要 **Game Telemetry Debug Info**。只看仪表时请保持 **Game Telemetry Actions** 关闭，需要手动按键时再开启。
2. **Windows**：同机直连 `127.0.0.1`，座舱与 `vega-host.exe` 仅通过本机管道通信。只在游戏电脑使用时，保持 **Local Services Access → Local Only**。关闭窗口会收至托盘，不会断开连接。
3. **Android / iOS / iPadOS**：在本人可信私网内，把游戏的 **Local Services Access** 设为 **External**。在每台设备填游戏电脑的私网 IPv4 和游戏端口（默认 `2942`），iOS 允许本地网络访问。无需共享端口、二维码或证书。
4. 在设备上输入 **Game Telemetry Passphrase**（不是 RSI 密码），点「连接游戏」。可选「记住遥测口令，下次自动连接」，收到有效帧后才保存。下次自动连接后，游戏允许的手动操作无需再次授权。断开不等于忘记；更换地址或口令前，先点「忘记遥测口令」。口令被拒绝后会停止重试并清除失效记录。

**显示「端口已连通 · 等待首帧」？** 主菜单可能暂时不发送遥测，请先进入游戏。建连后最多等待 30 秒，超时自动退避重试。若已收到数据后断流，旧读数会清除，操控锁定。可直接点「连接设置」，或按[重连提示排查](apps/cockpit/README.md#手机或平板一直重连)。

**数据边界**：仅连接本人游戏与本地外设。官方 External 会监听全部网卡，游戏 gRPC 不加密，不对公网开放。Windows 以当前用户 DPAPI 保护口令，移动端用本机安全存储。应用不转发遥测，不自动操作游戏。手动操作受当前场景、座位、可用动作和限频约束，以游戏反馈为准。

### 手机竖屏

| 直连游戏 | 综合驾驶舱 | 自定义操控台 |
| :---: | :---: | :---: |
| ![连接页：游戏电脑 IPv4、默认端口 2942、遥测口令和自动连接选项](docs/images/connect.webp) | ![手机驾驶舱：仪表下方显示个人状态，底部按键可翻页](docs/images/phone.webp) | ![按名称、分类或动作 ID 搜索，按顺序选择按键并保存布局](docs/images/controls.webp) |

在驾驶席点操控台最右侧的调节图标，按使用顺序选择 1–8 个动作，点「保存布局」。每台设备按船型保存自己的按键。窄屏点页码换组，编辑和翻页不会触发游戏操作。

## 工作站

点底栏切换工作站，点页头「已固定」可恢复跟随场景。固定只影响当前设备，其他屏幕仍可独立切换。

**驾驶舱 · 平板横屏**　量子航行时，中央显示目的地、抵达倒计时和剩余距离，左右保留供电与追踪任务。距离在 `Km`、`Mm`、`Gm` 间自动换算，缺值显示 `—`，不会补成零。

![从微科星前往弧光星，距抵达 1 分 48 秒，剩余 7.1 Gm](docs/images/tablet.webp)

| 战斗 · 平板 | 工程 · 平板 | 性能 · 手机 |
| :---: | :---: | :---: |
| ![导弹来袭，后盾剩余 16%；下方列出武器编组与本屏事件](docs/images/combat.webp) | ![九路供电与回路索引，下方并列告警指示灯和力反馈](docs/images/engineering.webp) | ![首屏并列客户端 68.0 FPS、服务器 26.0 FPS 和游戏网络延迟 24.0 ms](docs/images/performance.webp) |

- **战斗**：对照威胁、对抗措施余量和各面护盾，按行查看每件武器是否供电、编入预设和可开火。
- **工程**：点选九路供电中的一项，查看对应编号与状态。回路图只用于查看，不会改变供电。
- **性能**：手机首屏可在同一行比较客户端 FPS、服务器 FPS 和游戏网络延迟。「本屏接收」单独显示遥测链路和本设备收到的样本数，不代表游戏帧率或网络延迟。

## 版本与更新

在连接页或设置中打开「版本与更新」，点「仅检查」或「检查更新」查询 GitHub 最新正式版。成功结果缓存 60 秒。普通访问拒绝不再显示为限流；确实限流时，按倒计时重试。检查失败时可点「前往官方发布页」，打不开时可复制地址。无需提供 GitHub 令牌。

v3.0.1 至 v3.0.3 的默认构建未内置独立更新验签公钥，只能检查版本，不能在应用内安装更新。APK 签名与应用内更新验签是两件事，详见[构建与更新信任链](docs/build.md#更新信任链)。

非官方免费项目，与 RSI、Cloud Imperium Games 和 Elgato 无隶属关系，未获其背书或支持。基于 [SDK sc-5.0.4 与许可](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)，读数受版本、场景及座位限制。[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)请只描述问题，不要附口令、真实帧或记录库。
