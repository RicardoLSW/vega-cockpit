# VEGA 2.1.8 · 星际公民智能辅助座舱

非官方、个人本机使用的中文多功能显示器（MFD）。本项目独立开发，不隶属于 RSI、Cloud Imperium Games 或 Elgato，也未获其背书或支持。Windows 版内置官方协议的本机 gRPC 客户端，无需部署服务器或自行编译。**默认不自动连接、不监听、不记录**。只有主动记住口令后，下次启动才会只读连接本机游戏。目标为 SDK 标签 `sc-5.0.4`，使用官方 Mock 验证，未实测真实游戏或移动设备。支持、隐私与删除问题请在本工作区私下联系项目维护人，不要附口令、真实帧或记录库。

**3.0 源码预览**：[Flutter Windows / Android / iPhone / iPad 与新版网页：01–09 工作站与独立授权的黑匣子](apps/cockpit/README.md)。同一主机会话，新网页入口为配对地址加 `/v3/`，旧版 `/` 不变。下文的 2.1.8 下载包不包含新版。

## 下载与安装

- **最新主线构建**：登录 GitHub，打开 [Windows and Stream Deck](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml)，选中相应的 `main` 成功运行，在页面下方 **Artifacts** 分别下载 Windows 客户端、MK2 配置或校验清单。构建产物保留 14 天。
- **已发布的正式版**：从 [GitHub Releases / Latest](https://github.com/RicardoLSW/vega-cockpit/releases/latest) 下载。正式版与最新主线构建可能不是同一个版本。请先阅读下方用途、限制和数据说明。

- **Windows x64**：`VEGA-<版本>-Windows-x64.zip` 含 `VEGA.exe`、使用说明和 SDK 许可。无需 Stream Deck 即可独立使用。程序未做代码签名。
- **Stream Deck MK2（15 键，可选）**：先下载 [CIG 官方 StarDeck v1.0.1 插件 ZIP](https://github.com/cig-oss/sc-stardeck-plugin/releases/download/v1.0.1/StarDeck-v1.0.1.zip)，解压后打开 `StarDeck.streamDeckPlugin`。再解压 `VEGA-<版本>-StreamDeck-MK2.zip`，双击 `.streamDeckProfile` 导入中文配置。包内另附按键图，不重新分发官方插件或图标。
- **校验**：在 PowerShell 使用 `Get-FileHash -Algorithm SHA256 文件名.zip` 对照同一次构建或同一正式版的 `SHA256SUMS`。不要使用 GitHub 自动生成的源码 ZIP 代替成品。

## Windows 首次接入《星际公民》

1. 完整解压，在游戏所在的 Windows x64 电脑上运行 `VEGA.exe`（从源码构建的文件名为 `vega-deck.exe`）。需 Microsoft Edge WebView2 Runtime。**不要把浏览器的离线页面当作游戏客户端。** 无需管理员权限、插件、Mock、Python、Node 或 Rust。
2. 游戏内进入 **Options → Comms, FOIP, VR & Head Tracking** 底部。打开 **Game Telemetry → Yes**，保持 **Local Services Access → Local Only**。性能页需要 **Game Telemetry Debug Info → Yes**。只读使用不必开启动作。
3. 点击 **Game Telemetry Passphrase** 复制本机遥测口令。在 VEGA 的连接窗口粘贴，端口保持 `2942`，点 **只读连接游戏**。仅在自行更改游戏 `grpc.client.server.port` 时改为相同端口（1024–65535）。不要填 RSI 密码，别发送口令或链接。
4. 收到有效帧才显示 **游戏已连接**。主菜单不提供飞船和角色数据；进入驾驶席后切到驾驶屏。右上角 **连接管理** 可看接收帧数、最后一帧距今时间和手动权限；不是游戏网络延迟。断开后通过 **连接游戏** 可再次连接。
5. **服务未连接**：确认游戏在同机运行、遥测已开、端口匹配，程序将自动退避重连。**口令被拒绝**：已停止尝试，重新从游戏复制当前口令。**遥测过期**：检查游戏状态及发帧间隔（默认 50 ms）。**协议不匹配**：确认版本、端口，不尝试其他服务。**没有按钮**：在「07 操控台」清除筛选，查看游戏是否返回空清单或读取失败。清单可在只读状态下浏览，发送动作另需开启游戏 Actions、本屏授权及有效驾驶席。

## 2.1 手机 / 平板副屏

1. 先在 Windows 客户端连接游戏，确认已收到有效遥测。保持游戏 Local Only。电脑和自己的手机 / 平板连接同一个可信家庭网络，电脑可用网线。不使用公共网络、访客 Wi-Fi、端口映射或公网代理。
2. 电脑「设置 → 设备管理 · 局域网副屏 → 查找私网地址」，选择与手机同一网段的 Wi-Fi 或以太网 IPv4，确认后点「开启只读副屏」。**仅本机自检**只监听 `127.0.0.1`，用于本机测试，不是给手机用的地址。
3. **首次使用 HTTPS**：若移动设备尚不信任此服务，先展开「如何验证 HTTPS 证书」，点「导出公开证书到下载目录」。只通过自己的可信通道把这台电脑导出的 `.cer` 文件传到设备，对照电脑显示的 SHA-256 指纹。不要忽略浏览器警告或安装陌生来源证书。信任 CA 会改变设备的系统信任设置；只有能核对并接受这一点才继续。Android 通常在「安全 → 加密与凭据 → 安装证书 → CA 证书」；iOS / iPadOS 通常需在「通用 → VPN 与设备管理」安装后，在「通用 → 关于本机 → 证书信任设置」单独启用。名称随系统版本而变；受管设备不允许安装时保留原本机共享方案。程序不代装证书、不开防火墙。若并非家庭专用网络，不允许 Windows 网络访问提示。
4. 手机用浏览器扫描电脑二维码，或手动打开显示的 `https://…:39421/` 并输入 8 位配对码。二维码与配对码共用一个 120 秒、单次使用的邀请，过期点「新建配对码」。核对两端 **6 位确认码** 完全一致，电脑选择默认工作站后点「允许」。不认识的请求一律拒绝。不要转发配对码、链接或截图，副屏永远不需要游戏口令。
5. 每台设备用新邀请，最多 8 台。每屏独立选页、跟随或固定，支持横竖屏。电脑可分配、切换面板或单独撤销设备；「记住本屏上次选择」使用浏览器本地的面板偏好。支持的浏览器可用「添加到主屏幕」以独立窗口打开；独立窗口若不共享浏览器会话，需在该窗口重新配对。不能离线查看遥测，不缓存历史包。
6. 关闭面板不会停止共享。用「停止共享」断开全部；切换游戏数据源、重载主程序或退出也会清除授权。重新开启需重新配对。找不到主机时核对网段、路由器的终端隔离和 Windows 专用网络防火墙，**不要**关闭防火墙或对外开放 `2942`。

**共享范围**：仅绑定所选本机 RFC1918 地址的 TCP 39421，并限制对端为同一子网。以 HTTPS/SSE 推送当前舰船、告警、性能、位置、任务和生命体征；不提供游戏操控、玩家名称、UEC、犯罪等级、分片标识或黑匣子。副屏趋势只使用配对后本屏接收的样本。断流、失去授权或网络中断后清屏。设备会话凭据只用于该次共享，由浏览器安全会话 Cookie 保存；电脑不跨共享保存设备名单。无需登录账号、云端或第三方二维码服务。

**证书与清理**：每个所选 IPv4 单独生成本机签发链，签发私钥签完一次就释放。服务端密钥由 Windows 当前用户 DPAPI 保护，保存在本地应用数据目录 `local.vega.flightdeck/display-tls/`，不含游戏口令。证书有效期约一年；换 IP、重建或到期后需核对并信任新证书。停用时请移除手机上对应的 VEGA Local Display 证书和导出的公开副本。要重建，退出 VEGA 后移走该地址的 `.dpapi` 文件。自检为临时身份，不做长期信任。

## Windows 后台运行（源码构建）

- **最小化**留在任务栏；**点 ×** 收到系统托盘，首次会说明去向。双击图标或右键「还原 VEGA」返回原窗口。托盘不可用则回退到任务栏。不会设置开机启动，也不会阻止 Windows 休眠。
- 这两种收起方式都不改变连接、已开启的共享、只读授权或记录选择。桌面暂停绘制与本屏语音；主机继续处理收到的遥测，已授权的副屏仍可独立切屏、看告警。还原不重订阅或重新配对。断流照常清空当前读数、锁定操控；只有重新收到有效输入才恢复。
- 托盘显示连接、本机共享、设备授权数和记录状态。**停止全部共享**关闭本机浏览器副屏和 HTTPS 设备共享并撤销授权，不停止本机采集或记录。**退出 VEGA**（托盘或设置）结束会话，收尾记录并释放监听。下次启动不恢复操控、记录或共享，记住的连接只读。

## 连接状态与操作

- 未保存口令时，启动只打开连接面板，不访问游戏。未连接时无实时读数、操作按钮或预填航程；收到有效数据后才可开启记录与副屏。浏览器只用于打开客户端提供的共享地址。
- **记住口令**：用自己的 Windows 账户，在首次连接前勾选「记住口令和端口，下次启动时只读连接」。只在收到有效遥测后保存。重新打开客户端时使用同一端口；即使上次允许了操作，也只恢复只读连接，不开启共享、记录或手动操作。游戏尚未启动时会退避重试。关闭面板不是断开连接。
- **取消或更换**：「断开连接」只停止本次会话；「连接管理 → 忘记口令」删除保存项并关闭下次自动连接，不会中断当前会话。要彻底停止请再点「断开连接」。换口令或端口时先忘记，再输入并连接。若游戏拒绝已记住的口令，VEGA 停止重试并尝试删除该项；删除失败会提示手动处理。
- 连接中断后清空过期读数、锁定操控；临时断流按退避策略重试。点「连接管理 → 断开连接」则停止采集、记录、共享及重试，回到未连接状态。已有真实航程可在黑匣子中回看，旧版的合成记录不再列出，升级不主动删除记录。
- 工作站跟随实际座位、航行状态和告警切换。通常同一盾面连续两帧低于 20% 触发防御提示，恢复到 25% 或读数缺失时解除。重复通知冷却 8 秒。中文语音和设备振动需主动开启，缺少本地语音不会回退到云端。
- **量子状态暂停低盾检测（2.1.7）**：进入 NAV 主模式、座位量子导航、启动校准或航行时，立即解除低盾提示，暂停所有盾面的低量判断和变化率估算。仍显示实际读数，即使长期为 0% 也不会因低盾标红、切到战斗页、播报或新增告警记录。受击、导弹和接近告警不受影响。离开这些模式后，从新采样重新判断；普通飞行时量子引擎待机或冷却本身不屏蔽告警。若量子阶段短时缺失，仅在同船同座的连续数据中延续暂停，最多 1 秒。这是 VEGA 的显示规则，依据 `sc-5.0.4` 的 `master_mode.mode`、`actor.state.operator_mode` 和 `quantum_travel.state`，不改变游戏状态。
- **倒地与救援（2.1.6）**：`sc-5.0.4` 的 `ACTOR_DOWNED` 是一次性事件，没有独立的原地救起事件。未死亡时，VEGA 可根据步行或舱外状态下连续恢复的生命值、血氧与心率解除提示，并在日志注明「推断」。这不是游戏确认，不会单独解锁操控。死亡后仍需角色出现或重生事件；断流会清空当前状态，不删除历史事故。重新进入驾驶席后必须重新核对可用动作。
- 点击导航固定本屏，点「已固定 · 跟随」恢复。告警不受固定影响。在窗口聚焦且不编辑输入框时，可把 Stream Deck 或实体按键映射为 `1`–`9` 切屏、`0` 跟随；不转发游戏按键。设置可左右对调或紧凑显示。操控台「调整顺序」下点两键互换，按舰船类名保存。仅布局偏好进入本机浏览器存储，可清除站点数据重置。
- 进黑匣子拖动时间轴或点「冻结回放」。倒地、死亡或同船舰体降到 0 时保留最近一段事故（有数据时约前 60 秒、后 10 秒）；不会把断流补成零。统计显示最近 20 段有效驾驶时长，历史不足时不会生成额外帧。统计、日志和回放只读，不触发游戏动作。

## 操控台与实体 Stream Deck MK2

- **清单由游戏提供**：参考 [StarDeck 的连接流程](https://github.com/cig-oss/sc-stardeck-plugin/blob/8e7c47f9f8834e31eb4363d9aff0d7fbd1ffc78b/crates/sc-telemetry-client/src/stream.rs#L331-L347)，Windows 客户端收到首帧后自动读取 `ListTriggerableActions`，座位或场景切换时重新核对，连接期间约每 3 秒刷新。只读连接也能在本机浏览，不会因此获准操作。副屏不接收这份清单。
- **查找动作**：进「07 操控台」按游戏分类筛选、搜索中文名或原始动作 ID，每页最多 15 个动作。默认按游戏返回顺序显示，已保存的舰船排序只用于当前仍在列的动作。新动作即使不在本地目录也会显示，发送前需要核对原始 ID、分类和触发方式。弹射、紧急离座、自毁、抛弃易爆货物仅在清单中标识，请回到游戏内操作。
- **清单并非实时可执行保证**：游戏只返回动作 ID、分类和能否保持，不提供所有键位或每项的实时反馈。读取失败、返回空清单或断流时撤下旧键，不用内置目录补齐。实际可执行性取决于本屏授权、当前驾驶状态及游戏回执。
- [共享目录](packages/action-catalog/catalog.json) 为 175 项共用动作和 18 项桌面补充动作提供中文名，其中 14 项有专用标签和反馈映射。补充名称及防误触标记参考 [StarDeck 动作元数据](https://github.com/cig-oss/sc-stardeck-plugin/blob/8e7c47f9f8834e31eb4363d9aff0d7fbd1ffc78b/assets.toml)。这些数字不是清单上限，也不授予执行权限。独立 [MK2 配置生成器](integrations/stream-deck/README.md) 的 29 个菜单模板和 6 个设备键不受影响。
- `feedback` 的 29 组候选字段以 [sc-5.0.4 types.proto](apps/desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto) 为准，路径从 `TelemetryStreamResponse` 开始。61 项动作关联候选字段，不代表获得执行权限。`Availability.enabled` 不等于 `active`，起落架还有过渡态，缺失不等于关闭。
- 修改动作目录中的标签或反馈字段后执行 `python -I packages/action-catalog/vega_catalog.py --sync-web`，同时提交 JSON 和 `index.html` 的内嵌按键表。

## 01 综合驾驶舱

点「综合驾驶舱」或按 `1` 固定总览，点「已固定 · 跟随」或按 `0` 恢复场景切换。固定不影响告警。点击带 `›` 的标题进入对应工作站，不会触发游戏动作。

- **飞行仪表带**：横向排列速度、航向、雷达高度、海拔、垂速、过载和大气密度。进近时雷达高度与垂速移到着陆仪表，点「查看护盾」回到仪表带。速度读数和刻度带在 10,000 m/s 起改用 km/s，1,000,000 m/s 起改用 Mm/s，记录仍用 m/s。
- **舰况与防御**：分区盾环旁对照舰体完整度及总盾量。下方是导弹、受击、接近提示和当前武器预设、可开火数与对抗措施余量。
- **推进与供电**：燃料及加力读弧表，九组供电用图标和 `✓`（已供电）、`!`（未供电）、`—`（未知）区分，不代表组件健康度。
- **航行与任务**：引擎启动和校准进度在量子航行时切换为剩余距离与倒计时；追踪任务显示当前目标、可见进度与截止倒计时。
- **个人与性能**：生命体征、饱食度、水分、犯罪等级、禁火区、环境辐射率和余额，配合客户端、服务器及网络摘要。缺失值显示「—」，局域网副屏仍不共享犯罪等级和余额。
- **底部**：最多八项状态与操控权限。实际操作需进入「操控台」并手动确认可用按键。副屏只展示状态，不能操作游戏。窄屏按宽度改为双列或单列，可纵向滚动。

### 自动跟随游戏追踪任务

综合驾驶舱的「任务导航」固定显示游戏当前追踪的任务名、当前目标、可见目标进度和截止倒计时。在游戏中切换或取消追踪即可，不需要在 VEGA 再选一次；固定工作站也不影响任务更新。点标题进入「05 任务导航」看详情。**查看全部已接任务请使用游戏内的任务列表**：`sc-5.0.4` 只提供一个可选的 [tracked_contract](apps/desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto#L589)，[服务接口](apps/desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/api.proto#L77) 也没有任务列表查询。取消追踪不代表任务已结束，历史追踪记录也无法确认哪些任务仍在进行。VEGA 不改变游戏中的追踪选择。

依据 `sc-5.0.4` 的 `actor.state.tracked_contract`：同一 `revision` 的详情只需发送一次，后续省略时沿用已收到的内容；版本变化立即停用旧详情，等待新 `details`，取消追踪或断流时清空。无截止时间显示「—」。2.1.4 的任务布局不再生效，操控台布局继续沿用。

### 自定义操控台状态栏

点击操控台状态栏右侧的调节图标，也可以在「设置 → 自定义操控台状态栏」中配置，无需先连接游戏。

- 从 20 项飞行开关、供电及对抗措施余量中选 1–8 项，按编号从左到右显示。这里只显示反馈，不会加入快捷键或调整「07 操控台」按船型保存的操作顺序。
- 选择已用项目时两个位置自动互换；选择「不显示」可隐藏该项。点击「保存布局」生效，取消或按 Esc 放弃修改。
- 仅在当前浏览器配置及站点下保存字段标识和顺序，不保存读数或任务文本。副屏可自行排版，仍然只读。网站存储不可用时修改仅本次有效；清除站点数据会重置偏好。

## 进近与着陆

- 驾驶席起落架正在放下或已放下时，驾驶舱显示正视投影；可在本屏切换盾面。地线只表示雷达高度变化，不是航线、停机坪或地形探测。没有高度时不绘制地线。接地只认 `flight.state.is_landed`，不以高度为零推断。
- 离开星球或空间站后，雷达高度没有有效读数时显示「—」，恢复后自动显示。按 [sc-5.0.4 官方字段目录](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/crates/sc-field-catalog/fields.toml#L67-L95)，雷达高度和海拔分别判断：非有限数或绝对值达到 1,000,000 米的占位值不参与显示插值，回放也显示「—」。有效的 0 米保留。
- 依据 `VehicleFlightState.gear`（2、3）、`radar_altitude`（米）和 `vertical_speed_indicator`（米/秒）。近地下降过快是应用提示，不是游戏判定：连续两个有效帧高度 0–30 米且垂速 ≤ −5 m/s，升至 35 米、垂速回到 −3.5 m/s 以上或前提失效即解除。接地事件写入本次时间轴，回放点增加垂速、起落架、接地状态。缺失或旧版未记录字段显示 —。

## 驾驶、工程与切屏

- **切屏**：桌面和平板从顶部选择工作站。窗口宽度不超过 680 px 时，导航固定在底部，可横向滑动。局域网只读副屏不显示操控台和黑匣子。
- **驾驶与防御**：航向带与速度标尺跟随当前读数；盾弧按本帧的盾面数量和比例绘制。低盾用 `!` 和断续弧标明方向，即使降到 0% 也能辨认。蓝色机体符号只标识舰首方向，不代表实际船型或游戏姿态。氢燃料、量子燃料与加力储备各用一只分段弧表，缺失时不绘制弧段。手机竖屏先看对抗措施和盾面，下滑再看武器；告警保留在顶部。
- **量子航行**：对照当前地点、目的地、抵达倒计时和预计抵达的本地时间。定位、航行和目的地图标只示意航段，不代表实时坐标或航行进度；没有目的地时不画连接线。
- **工程**：在「舰船工程」九宫格中点「03 武器」。舰船示意图突出对应回路，下方 WPN 显示实际告警状态。九个编号仅用于对照列表，非安装实位；选择只检查状态，不切换供电。没有有效读数时不标为断电。
- 视觉参考：[RSI StarDeck 按键与触控条](https://developers.robertsspaceindustries.com/resources/streamdeck/features/)、[工程控制台指南](https://robertsspaceindustries.com/en/comm-link/transmission/20935-Engineering-Gameplay-Guide)。工程机体示意图和仪表由本项目绘制。

### 图标来源与使用限制

桌面与浏览器副屏使用 [CIG sc-icons](https://github.com/cig-oss/sc-stardeck-plugin/tree/8e7c47f9f8834e31eb4363d9aff0d7fbd1ffc78b/tools/sc-icons) 中的 40 个功能图标，按界面颜色适配，未使用商标或厂商标志。选用的 SVG 几何图形、来源文件名与[专属许可原文](https://github.com/cig-oss/sc-stardeck-plugin/blob/8e7c47f9f8834e31eb4363d9aff0d7fbd1ffc78b/tools/sc-icons/LICENSE.md) 一并内嵌在 `apps/desktop/web/index.html`，可从「本屏设置 → 星际公民图标 · 来源与许可」查看。无需在线加载，也不改变独立 MK2 配置包。

这些素材版权归 Cloud Imperium Games 所有。仅限依照其许可随相关免费软件使用和分发，须保留声明；不得作为独立素材包分发、用于无关产品或以包含这些素材的功能收费。VEGA 为非官方独立项目，未获 CIG 或 RSI 背书或支持。

## 可选的桌面能力

**连接**：在版本相符、符合并接受[官方条款](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)特别是第 4、5 节后，才由玩家在本机开启 Game Telemetry，保持 Local Only，按需开启 Game Telemetry Debug Info。仅访问 `127.0.0.1` 的指定游戏端口。该接口是未加密的本机 gRPC；不要把游戏服务对外公开。凭据拒绝后停止重试。切换数据源会停止共享和记录并重置当前会话。退出应用释放连接。

**凭据**：默认不保存。选择记住后，口令和端口由 Windows 当前用户 DPAPI 保护，保留在本机应用数据目录 `local.vega.flightdeck/telemetry.dpapi` 直至忘记或失效清除。该文件仅用于本机连接，不写入网页存储、黑匣子或副屏数据。其他能以同一 Windows 账户运行的程序也可能解密它，请勿在共用账户上启用。读取异常时不自动连接，保存失败时不回退为明文。必要时退出 VEGA 后删除此文件；清空黑匣子或浏览器偏好不会清除口令。

**动作**：默认只读。另需玩家在游戏开启 Game Telemetry Actions、在本屏勾选允许并连接。SDK 未返回一个可独立查询的开关状态，不能由列表推断开关已开。发送前复核当前会话、驾驶席、遥测时效及本次 `ListTriggerableActions` 中的动作和保持能力；回执和后续遥测才是实际结果。只有玩家点击才调用一次 `TriggerGameAction`，支持 `holdable` 标记动作的 800 ms 保持。按全局至少 200 ms、保持期间锁定，回执未知不重发。不猜测游戏动作 ID，不发送宏或自动自卫。实体 StarDeck 配置生成器仍是独立工具，见 [MK2 说明](integrations/stream-deck/README.md)。

**本机浏览器副屏**：原来的「开启只读共享」仍只提供随机 `127.0.0.1` 临时地址，适合同一台电脑的其他浏览器，包含本次角色、余额和最近历史。URL 片段含临时授权，不要转发，停止后失效。手机请用上面的「设备管理」，不是这个地址。两种共享都不开放游戏接口。

**记录**：设置 → 开始记录至本机 SQLite，约每秒覆盖当前记录，含本次统计、最近 61 个样点、最近事故和 100 个事件，含开启前已在内存中的缓冲。最多保留 10 条记录，按时间淘汰；并非全帧无限录像。停止记录后重新进入黑匣子选择历史记录。数据库为当前 Windows 用户本地应用数据目录 `local.vega.flightdeck/vega.sqlite3`，版本由 `PRAGMA user_version` 管理，未另加密；仅在受保护的个人账户使用。设置 → 清空已保存记录，可删除所有存档。不要上传或同步该目录。

## 协议依据与边界

[官方入口](https://developers.robertsspaceindustries.com/sc/sdk/5.0.0/) 与 [GitHub 标签](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4)（提交 `6142464dc436238ea2b69ba714de5605272742ea`）。上游 `SDK_VERSION.md` 仍标游戏 Alpha 5.0.0、Rust crates 和 Viewer 0.2.0；本地固定的是 **sc-5.0.4 标签下实际的 `sc.game.telemetry.v1` 文件**，不据此宣称跨补丁兼容。`src-tauri/sdk-5.0.4` 是该标签的未修改 `api.proto`、`types.proto` 与 LICENSE。`build.rs` 生成完整客户端和消息绑定（不生成服务端），并为 IPC 加入 serde；sequence 与 UEC 用十进制字符串避免精度损失。参考上游 `docs/telemetry-service.md`、`docs/telemetry-viewer.md` 及 `sc-telemetry-mock`。升级时逐项比较两个 schema、许可、Viewer、动作表和 Mock，更新标签及锁文件，重新构建并执行下列测试。

| 工作站 | 字段与口径 |
| --- | --- |
| 驾驶 | `vehicle.state.flight.instruments` 速度 m/s、雷达高度/可选海拔 m、垂速 m/s、航向 °、密度 kg/m³、G 表与燃料比值。机体为原有通用示意，不是实际机型资产。 |
| 防御 | `shields.faces` 仅接受 1、2、4 面，顺序前后左右；`health` 是综合完整度，`annunciators` 的 3–6 为告警，关闭/未知不作安全结论。`weapons` 的 `preset_*`、`ready_to_fire`、`is_powered`、`countermeasures` 为原始状态。盾变化率和库存下降为估算，不推断导弹方位、距离或命中时间。 |
| 工程 | `power` 九组开关、`annunciators` 指示，与损伤分开。`force_feedback.angular/linear` 六轴阻力和阻尼；可用设备对 `gunfire` / `stick_shaker` 的上升沿发短振，不是六轴电机驱动。 |
| 量子 | `quantum_travel` 3 对准、4 航行、5 冷却；`remaining_distance_m` 转 km，`eta_seconds` 加帧 UTC 时间显示本地抵达时刻。航段耗量按燃料百分比差估算。 |
| 任务 / 生命 | `actor.state.location` 层级而非完整地图；仅 `tracked_contract`，同 revision 缓存 details，截止为 UTC 毫秒。饱食度与水分用 `actor.vitals.hunger` 和 `thirst` 的有效 Gauge（current/max）转成百分比；余额 `actor.state.uec_balance` 按十进制字符串显示。体温 °C、心率 BPM、重力 G、气压 atm；综合驾驶舱及生命维持页显示 `actor.environment.ambient_radiation_rate`，按官方字段目录保留三位小数，不推定单位或累计剂量。角色信息显示 `actor.state.crime_stat`（当前管辖区的等级，0 表示无）和 `actor.state.location.armistice_zone`（禁火区，是 / 否，不代表开火权限）。无角色、相应子帧缺失或断流时显示 —；局域网副屏仍不共享犯罪等级。 |
| 操控 / 性能 | 只认动态列表与动作状态码。`game.debug` 约 1 Hz，显存 MiB、收发 bit/s、延迟与帧耗时 ms、丢包为百分数；没返回就显示 —。 |
| 黑匣子 | `header.sequence` 去重、`game_time_unix_ms` 计时、`events.events` 顺序处理。按未着陆驾驶帧梯形积分，不跨过断点；燃料消耗按下降量累计。 |

默认游戏流约 20 Hz；连续 1.5 秒无新序号判过期，失败后 1–16 秒退避。采集与显示分离，缓冲约 80 帧，优先保留事件和任务修订，超限/缺序号显式记日志。自 2.0.1 起，新帧唤醒桌面端的单个待处理读取，不再固定等待 75 ms。主驾驶与战斗航向尺、速度、雷达高度、海拔、垂直速度和过载独立跟随新帧，在相邻有效读数间做短时显示插值（桌面最多 75 ms、只读副屏最多 145 ms），目标每秒约 60 次绘制，取决于系统与负载。切换座位或舰船、断流、告警和接地不等待插值；告警、控制校验、共享和黑匣子不会使用插值样本。系统偏好减少动态效果时直接显示新帧。其他信息按需刷新，实时副屏约每 100 ms 拉取一次；游戏 Debug 信息约每秒更新，未连接时不轮询。慢屏或休眠可能遗漏短暂状态，不应当作可靠飞行安全系统。

## 自动构建与正式发布

- [Windows and Stream Deck](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml) 保留 `check / windows` 检查。每个 PR 都跑轻量的 Node、Python、动作目录与版本说明校验；涉及 Rust 主机、嵌入网页或共用场景样本时加跑 Windows `fmt`、`test --locked` 和 Clippy，涉及 MK2 或动作目录时校验生成器。工作流、打包脚本变化或无法取差异时两组都跑。同一 PR 更新会取消旧检查；Rust 调试缓存仅供 PR 使用。Flutter 的分析、组件测试和构建仍按[客户端说明](apps/cockpit/README.md)在本地执行。
- PR 不执行第二次优化编译，不生成发布 ZIP。`main` 推送和手动构建仍走完整测试、打包和校验；主线产物两个 ZIP 和 `SHA256SUMS` 在 Actions 中分别保留 14 天。
- **发布新版本**：同步提高 `apps/desktop/src-tauri/` 下 `Cargo.toml`、`Cargo.lock` 和 `tauri.conf.json` 的应用版本（`X.Y.Z`），并在同一次提交中新增 `releases/vX.Y.Z.md`（[示例](https://github.com/RicardoLSW/vega-cockpit/blob/main/releases/v2.1.7.md)）。用中文说明相对上一版改了什么、对玩家有什么影响、是否需要更新客户端或重新导入 MK2 配置。每行以 `- ` 开头写一条，不加标题或空行。
- **更新说明必填**：构建按完整版本号读取文件，缺失、空白或只有占位符（如 `TODO`）会报错，不沿用上一版。正式版和草稿的正文开头、两个 ZIP 中的 `首次使用.txt` 均显示同一份「本次更新」，后接安装说明。
- 仅当正常推送到 `main` 后的版本高于本次推送前的版本且构建通过，独立的发布任务才会复核校验和，在[正式版下载页](https://github.com/RicardoLSW/vega-cockpit/releases/latest) 公开同一批文件。标签指向通过检查的提交。普通提交、降版、强推、PR 和手动运行都不会自动发版。
- 已发布同版或更高版本、主线已切换版本时，旧任务跳过。同名草稿、预发布版或未关联正式版的标签会阻止发布，需检查后手动处理，不会覆盖。需要草稿时，在 `main` 的 Run workflow 中勾选 `create_draft`；Release 只生成草稿，Actions 仍按主线规则保留构建产物。
- 构建只下载固定版本的 `protoc`、StarDeck 和 Noto Sans CJK SC，校验 SHA-256 后才使用。仅提取生成器所需的动作定义和 MK2 模板，不安装插件，不访问个人配置或游戏。官方插件需单独从 CIG 下载。每次重新生成的配置使用不同 UUID，校验和以当次为准。

在 Windows 仓库根目录复现（Python 3.13、Node 24、Rust 1.97.1 MSVC、Visual Studio C++ 构建工具、CMake、已登录的 GitHub CLI）。`fetch` 和 `build` 都使用新目录；脚本自身不会发布或推送：

```powershell
python -I -m venv .venv
.\.venv\Scripts\python.exe -I -m pip install --only-binary=:all: --no-deps -r integrations/stream-deck/requirements.txt
node --test apps/desktop/*.test.cjs
.\.venv\Scripts\python.exe -I -X utf8 packages/action-catalog/vega_catalog.py
.\.venv\Scripts\python.exe -I -X utf8 -m unittest discover -s packages/action-catalog
.\.venv\Scripts\python.exe -I -X utf8 -m unittest discover -s scripts
.\.venv\Scripts\python.exe -I -X utf8 scripts/release.py fetch --inputs .venv/release-inputs
.\.venv\Scripts\python.exe -I -X utf8 scripts/release.py build --inputs .venv/release-inputs --out dist
```

## 校验和构建

在仓库根目录执行。Windows 需 Rust MSVC、Tauri 2 构建环境、CMake 以及 `protoc`（PATH 或 `PROTOC` 指定可执行文件），首次 Cargo 构建需取得锁定依赖。浏览器测试需 Python Playwright 和 Chromium；`lan_test.py` 另需 NumPy 和 zxing-cpp。测试仅使用合成数据和回环端口，不需游戏或账号。隔离浏览器仅在回环自检中接受临时证书，Rust 测试另行校验签发链、IP 和错误主机拒绝。

```sh
python -I packages/action-catalog/vega_catalog.py
python -I -m unittest discover -s packages/action-catalog
node --test --experimental-test-coverage apps/desktop/*.test.cjs
python -I apps/desktop/mfd_test.py
cargo fmt --check --manifest-path apps/desktop/src-tauri/Cargo.toml
cargo test --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
# 另跑真实时间的 60 秒无桌面读取测试（不需要 Windows，不等于托盘实测）。
cargo test --locked --manifest-path apps/desktop/src-tauri/Cargo.toml --lib headless_minute -- --ignored
cargo clippy --locked --manifest-path apps/desktop/src-tauri/Cargo.toml --all-targets -- -D warnings
cargo build --release --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
# Windows 成品验收：专用官方 Mock，仅随机回环端口，进程内临时合成口令。
cargo build --example desktop_fixture --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
python -I apps/desktop/game_link_test.py
# 用测试虚拟环境（另需 numpy、zxing-cpp）在 127.0.0.1 读取真实二维码并核对双副屏授权。
python -I apps/desktop/lan_test.py
```

### KKPA-586 后台链路复验

`host.rs` 的单一读取任务驱动 `session.rs`，向已开启的两种只读服务发布快照，记录由单个有界 SQLite 写入线程收尾。桌面 `frames` 只取得当前状态，不消耗 SDK 帧。`session_fixture.cjs` 是原版规则的测试参考，不随 WebView 或副屏分发。`headless_host` / `headless_minute` 用官方 Mock、回环 TLS/SSE 和临时数据库验证不读取桌面快照时的更新、事件、失联清屏、重连、恢复和退出。`mfd_test.py` 模拟窗口可见性，不能验证 Windows Shell。

**Windows 手工验收**（使用独立测试账户，勿连游戏）：

1. 构建上述 Windows 程序和 `desktop_fixture`。在终端运行 `apps/desktop/src-tauri/target/debug/examples/desktop_fixture.exe`，第一行输入一次性合成测试串，记下返回的随机端口，再输入 `background`。此模式提供约五分钟合成遥测。
2. 用 `VEGA_DISABLE_SAVED_LINK=1` 环境变量启动 `vega-deck.exe`，仅用测试串和该端口只读连接。开启记录，设备管理选择「仅本机自检」，在隔离的测试浏览器配对并批准。检查告警、当前速度和托盘授权数。
3. 最小化、从任务栏还原，再点 ×，确认首次说明和托盘入口。保持收起至少 60 秒，副屏速度应每秒增加 1 m/s，每 20 秒出现约 3 秒导弹告警。反复还原不应要求配对；Mock 输入 `counts`，应只开启一次遥测流（第一列），零次动作（第三列）。
4. 托盘停止共享，副屏应清屏，旧配对失效，本机接收和记录继续。重新开启、配对，再从托盘退出，确认进程结束、旧地址不能读数。重开应无共享、记录或手动权限，黑匣子能回看一条连续记录。另在托盘不可用环境核对 × 回退到任务栏、设置可退出。最后在 Mock 输入 `quit`。

KKPA-560 测试依据：旧版无 `Session` / `Feed` 且只有三个导航入口；新增测试先复现了缺少接口、跨船断点丢失、重生锁定、冷却帧漏算和事件被普通采样挤出，再以合成帧、官方 Mock、SQLite 内存库和 Playwright 回归。`apps/desktop/telemetry_fixture.cjs` 是 Node 和浏览器测试专用的合成帧输入，位于客户端资源目录之外；Windows 验收使用独立的 `desktop_fixture` 官方 Mock 进程。未完成真实游戏帧率与延迟基准、移动真机、语音输出或实体外设实测。

随独立生成器提供的 Geist Mono Bold 字体版权归 The Geist Project Authors 所有，遵循 [SIL Open Font License 1.1](integrations/stream-deck/fonts/GeistMono-OFL.txt)。该许可仅适用于字体。
