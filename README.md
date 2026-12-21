# VEGA 2.1 · 星际公民智能辅助座舱

非官方、个人本机使用的中文多功能显示器（MFD）。本项目独立开发，不隶属于 RSI、Cloud Imperium Games 或 Elgato，也未获其背书或支持。Windows 版内置官方协议的本机 gRPC 客户端，无需部署服务器或自行编译。**启动不自动连游戏、不监听、不记录**，只有玩家手动连接后才采集。目标为 SDK 标签 `sc-5.0.4`，使用官方 Mock 验证，未实测真实游戏或移动设备。支持、隐私与删除问题请在本工作区私下联系项目维护人，不要附口令、真实帧或记录库。

## Windows 首次接入《星际公民》

1. 完整解压，在游戏所在的 Windows x64 电脑上运行 `VEGA.exe`（从源码构建的文件名为 `vega-deck.exe`）。需 Microsoft Edge WebView2 Runtime。**不要把浏览器的离线页面当作游戏客户端。** 无需管理员权限、插件、Mock、Python、Node 或 Rust。
2. 游戏内进入 **Options → Comms, FOIP, VR & Head Tracking** 底部。打开 **Game Telemetry → Yes**，保持 **Local Services Access → Local Only**。性能页需要 **Game Telemetry Debug Info → Yes**。只读使用不必开启动作。
3. 点击 **Game Telemetry Passphrase** 复制本机遥测口令。在 VEGA 的连接窗口粘贴，端口保持 `2942`，点 **只读连接游戏**。仅在自行更改游戏 `grpc.client.server.port` 时改为相同端口（1024–65535）。不要填 RSI 密码，别发送口令或链接。
4. 收到有效帧才显示 **游戏已连接**。主菜单不提供飞船和角色数据；进入驾驶席后切到驾驶屏。右上角 **连接管理** 可看接收帧数、最后一帧距今时间和手动权限；不是游戏网络延迟。断开后通过 **连接游戏** 可再次连接。
5. **服务未连接**：确认游戏在同机运行、遥测已开、端口匹配，程序将自动退避重连。**口令被拒绝**：已停止尝试，重新从游戏复制当前口令。**遥测过期**：检查游戏状态及发帧间隔（默认 50 ms）。**协议不匹配**：确认版本、端口，不尝试其他服务。**没有按钮**：核对是否另行开启游戏 Actions 和本屏授权，并进入有效驾驶席。

## 2.1 手机 / 平板副屏

1. 先连接游戏，或点「离线演练」试用。保持游戏 Local Only。电脑和自己的手机 / 平板连接同一个可信家庭网络，电脑可用网线。不使用公共网络、访客 Wi-Fi、端口映射或公网代理。
2. 电脑「设置 → 设备管理 · 局域网副屏 → 查找私网地址」，选择与手机同一网段的 Wi-Fi 或以太网 IPv4，确认后点「开启只读副屏」。**仅本机自检**只监听 `127.0.0.1`，用于本机测试，不是给手机用的地址。
3. **首次使用 HTTPS**：若移动设备尚不信任此服务，先展开「如何验证 HTTPS 证书」，点「导出公开证书到下载目录」。只通过自己的可信通道把这台电脑导出的 `.cer` 文件传到设备，对照电脑显示的 SHA-256 指纹。不要忽略浏览器警告或安装陌生来源证书。信任 CA 会改变设备的系统信任设置；只有能核对并接受这一点才继续。Android 通常在「安全 → 加密与凭据 → 安装证书 → CA 证书」；iOS / iPadOS 通常需在「通用 → VPN 与设备管理」安装后，在「通用 → 关于本机 → 证书信任设置」单独启用。名称随系统版本而变；受管设备不允许安装时保留原本机共享方案。程序不代装证书、不开防火墙。若并非家庭专用网络，不允许 Windows 网络访问提示。
4. 手机用浏览器扫描电脑二维码，或手动打开显示的 `https://…:39421/` 并输入 8 位配对码。二维码与配对码共用一个 120 秒、单次使用的邀请，过期点「新建配对码」。核对两端 **6 位确认码** 完全一致，电脑选择默认工作站后点「允许」。不认识的请求一律拒绝。不要转发配对码、链接或截图，副屏永远不需要游戏口令。
5. 每台设备用新邀请，最多 8 台。每屏独立选页、跟随或固定，支持横竖屏。电脑可分配、切换面板或单独撤销设备；「记住本屏上次选择」使用浏览器本地的面板偏好。支持的浏览器可用「添加到主屏幕」以独立窗口打开；独立窗口若不共享浏览器会话，需在该窗口重新配对。不能离线查看遥测，不缓存历史包。
6. 关闭面板不会停止共享。用「停止共享」断开全部；切换游戏数据源、重载主程序或退出也会清除授权。重新开启需重新配对。找不到主机时核对网段、路由器的终端隔离和 Windows 专用网络防火墙，**不要**关闭防火墙或对外开放 `2942`。

**共享范围**：仅绑定所选本机 RFC1918 地址的 TCP 39421，并限制对端为同一子网。以 HTTPS/SSE 推送当前舰船、告警、性能、位置、任务和生命体征；不提供游戏操控、玩家名称、UEC、犯罪等级、分片标识或黑匣子。副屏趋势只使用配对后本屏接收的样本。断流、失去授权或网络中断后清屏。设备会话凭据只用于该次共享，由浏览器安全会话 Cookie 保存；电脑不跨共享保存设备名单。无需登录账号、云端或第三方二维码服务。

**证书与清理**：每个所选 IPv4 单独生成本机签发链，签发私钥签完一次就释放。服务端密钥由 Windows 当前用户 DPAPI 保护，保存在本地应用数据目录 `local.vega.flightdeck/display-tls/`，不含游戏口令。证书有效期约一年；换 IP、重建或到期后需核对并信任新证书。停用时请移除手机上对应的 VEGA Local Display 证书和导出的公开副本。要重建，退出 VEGA 后移走该地址的 `.dpapi` 文件。自检为临时身份，不做长期信任。

## 不连接游戏的演练

- Windows x64：运行本机构建的 `vega-deck.exe`（需 WebView2）。也可直接打开 `apps/desktop/web/index.html`；请完整保留 `web` 文件夹（含 `hud.js` 和 `orbit.webp`）。浏览器文件模式无原生连接、共享或 SQLite，刷新即重置航程。两种演练均在本地合成，**不是**官方 Mock 的捕获数据。
- 开始在综合驾驶舱；用场景选择器试「后盾受损」「导弹来袭」「量子航行」「离座探索」「角色倒地」「遥测断流」。两帧低于 20% 的盾面触发防御提示，恢复至 25% 才解除；同类提示冷却 8 秒。文字始终保留，本地中文语音和设备振动需主动开启，缺少本地语音不会回退到云端。
- 点击导航固定本屏，点「已固定 · 跟随」恢复。告警不受固定影响。在窗口聚焦且不编辑输入框时，可把 Stream Deck 或实体按键映射为 `1`–`9` 切屏、`0` 跟随；不转发游戏按键。设置可左右对调或紧凑显示。操控台「调整顺序」下点两键互换，按舰船类名保存。仅布局偏好进入本机浏览器存储，可清除站点数据重置。
- 进黑匣子拖动时间轴或点「冻结回放」。倒地、死亡或同船舰体降到 0 时保留最近一段事故（有数据时约前 60 秒、后 10 秒）；不会把断流补成零。统计显示最近 20 段有效驾驶时长，历史不足时不会生成额外帧。统计、日志和回放只读，不触发游戏动作。

## Stream Deck MK2 键位演练

在「离线演练 → 07 操控台 → MK2 模拟键盘」中，选「快捷 → 飞行 → 起落架」，再切回「快捷操控」或查看黑匣子。两套按键共用模拟状态、冷却和日志。「返回」沿实际进入路径逐级返回，点「首页」直接回到第一层。

- [共享目录](packages/action-catalog/catalog.json) 是座舱和 [MK2 配置生成器](integrations/stream-deck/README.md) 的共同来源：175 项动作、29 个菜单模板和 6 个设备键，每页 3 行 5 列。桌面演练不需要安装插件或连接硬件。
- MK2 只模拟明确绑定的 13 个键，控制起落架、外灯、耦合、过载保护和微光增强。设备键、长按、受保护动作和其他未绑定键仅供查看。离座、断流、连续演练和着陆练习时禁止操作。游戏连接和只读副屏不提供此键盘。
- `feedback` 的 29 组候选字段以 [sc-5.0.4 types.proto](apps/desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto) 为准，路径从 `TelemetryStreamResponse` 开始。61 项动作关联候选字段，不代表获得执行权限。`Availability.enabled` 不等于 `active`，起落架还有过渡态，缺失不等于关闭。
- 修改目录后执行 `python -I packages/action-catalog/vega_catalog.py --sync-web`，同时提交 JSON 和 `index.html` 的内嵌副本。无需服务器即可从完整 `web` 目录离线打开。

## R3 · 动态进近与连续演练

- 在「跟随场景」下选「连续演练」，约 102 秒内依次体验飞行、导弹告警、后盾受损与恢复、量子校准和航行、进近接地、离座。选择其他场景可随时中断。连续演练和两种着陆练习只播放合成观测，不操作游戏，不改变操控台开关或库存。已固定的屏幕保持独立选页。
- 选「进近着陆」直接查看约 20 秒的减速下降，或选「低空急降」观察下降过快提示及复飞。驾驶席起落架正在放下或已放下时，驾驶舱显示正视投影；可在本屏切换盾面。地线只表示雷达高度变化，不是航线、停机坪或地形探测。没有高度时不绘制地线。接地只认 `flight.state.is_landed`，不以高度为零推断。
- 依据 `VehicleFlightState.gear`（2、3）、`radar_altitude`（米）和 `vertical_speed_indicator`（米/秒）。近地下降过快是应用提示，不是游戏判定：连续两个有效帧高度 0–30 米且垂速 ≤ −5 m/s，升至 35 米、垂速回到 −3.5 m/s 以上或前提失效即解除。接地事件写入本次时间轴，回放点增加垂速、起落架、接地状态。缺失或旧版未记录字段显示 —。

## 驾驶、工程与腕端

- **驾驶**：顶部航向带与左侧速度标尺跟随当前读数；四周盾弧按本帧的盾面数量和比例绘制。中央舰影是通用投影，背景是原创静态轨道纹理，不代表游戏视野或姿态。九个工作站的入口在底部，窄屏可横向滑动。
- **工程**：点「舰船工程」，在演练中选「供电异常」，再点左侧「03 武器」。中部示意图突出对应回路，右侧 WPN 显示告警。九个编号仅用于对照列表，非安装实位；选择只检查状态，不切换供电。没有有效读数时不标为断电。
- **腕端**：点「腕端」或在本窗口按 `M`（非输入或选择状态），查看角色、生命体征、位置、余额和追踪任务。点底部应用进入并固定该站，`Esc` 或 `M` 收起回到原屏。星球是位置图标而非实时星图；窗口不截获游戏按键。支持系统减少动态效果偏好。
- 视觉参考：[工程控制台指南](https://robertsspaceindustries.com/en/comm-link/transmission/20935-Engineering-Gameplay-Guide)、[mobiGlas 投影概念](https://starcitizen.tools/MobiGlas)。未打包游戏美术、商标或外部图标；使用原项目机体图和自行绘制的图形。

## 可选的桌面能力

**连接**：在版本相符、符合并接受[官方条款](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)特别是第 4、5 节后，才由玩家在本机开启 Game Telemetry，保持 Local Only，按需开启 Game Telemetry Debug Info。在 VEGA 的连接窗口粘贴本机口令并手动连接，仅访问 `127.0.0.1` 的指定游戏端口，不保存口令。该接口是未加密的本机 gRPC；不要把游戏服务对外公开。凭据拒绝后停止重试。切换数据源会停止共享和记录并重置当前会话。退出应用释放连接。

**动作**：默认只读。另需玩家在游戏开启 Game Telemetry Actions、在本屏勾选允许并连接。SDK 未返回一个可独立查询的开关状态，不能由列表推断开关已开。使用 `ListTriggerableActions` 与已核对的安全子集取交集，限驾驶席；回执和后续遥测才是实际结果。只有玩家点击才调用一次 `TriggerGameAction`，支持 `holdable` 标记动作的 800 ms 保持。按全局至少 200 ms、保持期间锁定，回执未知不重发。`demo_*`（包括对抗措施）只用于演练，不猜测游戏动作 ID，不发送宏或自动自卫。实体 StarDeck 配置生成器仍是独立工具，见 [MK2 说明](integrations/stream-deck/README.md)。

**本机浏览器副屏**：原来的「开启只读共享」仍只提供随机 `127.0.0.1` 临时地址，适合同一台电脑的其他浏览器，包含本次角色、余额和最近历史。URL 片段含临时授权，不要转发，停止后失效。手机请用上面的「设备管理」，不是这个地址。两种共享都不开放游戏接口。

**记录**：设置 → 开始记录至本机 SQLite，约每秒覆盖当前记录，含本次统计、最近 61 个样点、最近事故和 100 个事件，含开启前已在内存中的缓冲。最多保留 10 条记录，按时间淘汰；并非全帧无限录像。停止记录后重新进入黑匣子选择历史记录。数据库为当前 Windows 用户本地应用数据目录 `local.vega.flightdeck/vega.sqlite3`，版本由 `PRAGMA user_version` 管理，未另加密；仅在受保护的个人账户使用。设置 → 清空已保存记录，可删除所有存档。不要上传或同步该目录。

## 协议依据与边界

[官方入口](https://developers.robertsspaceindustries.com/sc/sdk/5.0.0/) 与 [GitHub 标签](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4)（提交 `6142464dc436238ea2b69ba714de5605272742ea`）。上游 `SDK_VERSION.md` 仍标游戏 Alpha 5.0.0、Rust crates 和 Viewer 0.2.0；本地固定的是 **sc-5.0.4 标签下实际的 `sc.game.telemetry.v1` 文件**，不据此宣称跨补丁兼容。`src-tauri/sdk-5.0.4` 是该标签的未修改 `api.proto`、`types.proto` 与 LICENSE。`build.rs` 生成完整客户端和消息绑定（不生成服务端），并为 IPC 加入 serde；sequence 与 UEC 用十进制字符串避免精度损失。参考上游 `docs/telemetry-service.md`、`docs/telemetry-viewer.md` 及 `sc-telemetry-mock`。升级时逐项比较两个 schema、许可、Viewer、动作表和 Mock，更新标签及锁文件，重新构建并执行下列测试。

| 工作站 | 字段与口径 |
| --- | --- |
| 驾驶 | `vehicle.state.flight.instruments` 速度 m/s、雷达高度/可选海拔 m、垂速 m/s、航向 °、密度 kg/m³、G 表与燃料比值；氢续航按连续 30–60 秒下降率估算，加油、切船或断流重算。机体为原有通用示意，不是实际机型资产。 |
| 防御 | `shields.faces` 仅接受 1、2、4 面，顺序前后左右；`health` 是综合完整度，`annunciators` 的 3–6 为告警，关闭/未知不作安全结论。`weapons` 的 `preset_*`、`ready_to_fire`、`is_powered`、`countermeasures` 为原始状态。盾变化率和库存下降为估算，不推断导弹方位、距离或命中时间。 |
| 工程 | `power` 九组开关、`annunciators` 指示，与损伤分开。`force_feedback.angular/linear` 六轴阻力和阻尼；可用设备对 `gunfire` / `stick_shaker` 的上升沿发短振，不是六轴电机驱动。 |
| 量子 | `quantum_travel` 3 对准、4 航行、5 冷却；`remaining_distance_m` 转 km，`eta_seconds` 加帧 UTC 时间显示本地抵达时刻。航段耗量按燃料百分比差估算。 |
| 任务 / 生命 | `actor.state.location` 层级而非完整地图；仅 `tracked_contract`，同 revision 缓存 details，截止为 UTC 毫秒。`vitals` 用有效 Gauge 的 current/max，体温 °C、心率 BPM、重力 G、气压 atm；`environment` 辐射率原值无推定单位。 |
| 操控 / 性能 | 只认动态列表与动作状态码。`game.debug` 约 1 Hz，显存 MiB、收发 bit/s、延迟与帧耗时 ms、丢包为百分数；没返回就显示 —。 |
| 黑匣子 | `header.sequence` 去重、`game_time_unix_ms` 计时、`events.events` 顺序处理。按未着陆驾驶帧梯形积分，不跨过断点；燃料消耗按下降量累计。 |

默认游戏流约 20 Hz；连续 1.5 秒无新序号判过期，失败后 1–16 秒退避。采集与显示分离，缓冲约 80 帧，优先保留事件和任务修订，超限/缺序号显式记日志。自 2.0.1 起，新帧唤醒桌面端的单个待处理读取，不再固定等待 75 ms。主驾驶与战斗航向尺、速度、雷达高度、海拔、垂直速度和过载独立跟随新帧，在相邻有效读数间做短时显示插值（桌面最多 75 ms、只读副屏最多 145 ms），目标每秒约 60 次绘制，取决于系统与负载。切换座位或舰船、断流、告警和接地不等待插值；告警、控制校验、共享和黑匣子不会使用插值样本。系统偏好减少动态效果时直接显示新帧。其他信息按需刷新，实时副屏约每 100 ms 拉取一次；离线演练仍每秒一个合成样本，游戏 Debug 信息仍约每秒更新。慢屏或休眠可能遗漏短暂状态，不应当作可靠飞行安全系统。

## 校验和构建

在仓库根目录执行。Windows 需 Rust MSVC、Tauri 2 构建环境、CMake 以及 `protoc`（PATH 或 `PROTOC` 指定可执行文件），首次 Cargo 构建需取得锁定依赖。浏览器测试需 Python Playwright 和 Chromium；`lan_test.py` 另需 NumPy 和 zxing-cpp。测试仅使用合成数据和回环端口，不需游戏或账号。隔离浏览器仅在回环自检中接受临时证书，Rust 测试另行校验签发链、IP 和错误主机拒绝。

```sh
python -I packages/action-catalog/vega_catalog.py
python -I -m unittest discover -s packages/action-catalog
node --test --experimental-test-coverage apps/desktop/*.test.cjs
python -I apps/desktop/mfd_test.py
cargo fmt --check --manifest-path apps/desktop/src-tauri/Cargo.toml
cargo test --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
cargo clippy --locked --manifest-path apps/desktop/src-tauri/Cargo.toml --all-targets -- -D warnings
cargo build --release --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
# Windows 成品验收：专用官方 Mock，仅随机回环端口，进程内临时合成口令。
cargo build --example desktop_fixture --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
python -I apps/desktop/game_link_test.py
# 用测试虚拟环境（另需 numpy、zxing-cpp）在 127.0.0.1 读取真实二维码并核对双副屏授权。
python -I apps/desktop/lan_test.py
```

KKPA-560 测试依据：旧版无 `Session` / `Feed` 且只有三个导航入口；新增测试先复现了缺少接口、跨船断点丢失、重生锁定、冷却帧漏算和事件被普通采样挤出，再以合成帧、官方 Mock、SQLite 内存库和 Playwright 回归。Node 覆盖率仅针对 `demo.js` / `session.js`。未完成真实游戏帧率与延迟基准、移动真机、语音输出或实体外设实测。

随独立生成器提供的 Geist Mono Bold 字体版权归 The Geist Project Authors 所有，遵循 [SIL Open Font License 1.1](integrations/stream-deck/fonts/GeistMono-OFL.txt)。该许可仅适用于字体。
