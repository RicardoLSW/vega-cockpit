# VEGA 3.0 · 连接与 01–09 工作站

仅本人本地使用的非官方显示端，不属于 RSI 或 CIG，未获其背书。默认不监听，自动恢复仅查看；手动连接和逐台配对见下文。见[三端安装与支持](../../README.md)和 [2.x 使用手册](../../docs/legacy.md)。保留游戏 **Local Only**，不将游戏接口或口令提供给移动端。仅同一用户可信设备使用；支持或删除问题请在工作区私下联系维护人，不附真实数据或凭据。

## 从源码运行

在 `apps/cockpit` 执行。开发基线 Flutter 3.50.4 / Dart 3.14.4、GitHub CLI、Rust stable、CMake、protoc；Windows x64 还需 VS C++ 桌面工具、Flutter Windows 与 Tauri 2 构建环境。首次解决依赖需联网。`assets.dart` 从旧版页面抽取有许可的 CIG 功能符号和许可原文，使用 gh 获取固定 Noto CJK SC、Arimo（数字）字体及各自 OFL 并校验摘要。`art/` 使用 KKPA-585「天际 R5」交接中的原创插画：星空与行星为单独烘焙的无文字材质，舰影、起落架与补充线性图标为矢量；刻度、数字、盾面、状态和触控均为 Flutter 实时组件，不加载原型页面。图标只随本应用使用，不单独分发。生成物不提交；运行时不访问 CDN。

```sh
flutter pub get --enforce-lockfile
dart run tool/assets.dart
# 不接游戏的画面对照：顶栏选择飞行、进近、对准、跃迁；「更多」包含缺值与断流。
flutter build web --no-web-resources-cdn --target tool/preview.dart --output build/preview --base-href /
python -I -m http.server 8173 --bind 127.0.0.1 --directory build/preview
# 浏览器打开 http://127.0.0.1:8173/，Ctrl+C 停止。
```

停止预览后构建实际程序，**不要将预览入口打入共享包**：

```sh
flutter build web --no-web-resources-cdn --base-href /v3/
# Windows：CMake 也会编译 Rust 并安装同目录 vega-host.exe 和 cockpit-web/
flutter build windows
# Android：在本地已配置 Android SDK 36、JDK 和许可的机器构建调试包
flutter build apk --debug
```

不要只复制 `cockpit.exe`。Windows 主程序通过私有标准管道启动一个 `vega-host.exe`，无管理端口；两个 Windows 入口以同一用户的 `session.lock` 文件锁互斥连接，锁中不写数据。沿用主机 DPAPI 口令库，勾选后只在验证首帧成功时保存，忘记不会主动断开当前连接；启动恢复只读，不自动开启共享。前台只取快照。Windows 最小化或 × 首次收起前提示去向，可取消；确认后两者都收至托盘，原 Rust `Host` 继续采集、派生和推送。托盘不可用时保留任务栏入口。点托盘恢复，右键「已连接设备」直接进入设备列表，可逐台断开，不影响其他设备。停止全部共享和彻底退出分开，退出或父进程关闭管道即回收。记录由同一主机驱动，默认关闭。在 09 启停，断开游戏后仍能从连接页打开「09 · 本机存档」。

## 用官方 Mock 验收，不开放实际局域网

1. `cargo build --locked --manifest-path ../desktop/src-tauri/Cargo.toml --example desktop_fixture --bin vega-host`。在 Windows 终端启动 `..\desktop\src-tauri\target\debug\examples\desktop_fixture.exe`，输入临时合成串，记下随机端口，再输入 `background`。只使用本次合成串，绝不输入实际口令。
2. 另一 PowerShell 先设 `$env:VEGA_DISABLE_SAVED_LINK='1'`，再执行 `flutter run -d windows`。填上述端口和合成串。选 01 固定，按 0 恢复跟随；1–9 或触控切站。模拟速度约每秒增 1 m/s，约每 20 秒有导弹告警。切站或固定不影响告警。
3. Windows 设置选择「仅本机自检」，明确确认再开启共享。**新版网页**为显示的 HTTPS 地址加 `/v3/`，旧版仍为 `/`。浏览器必须已信任对应的证书链；不要跳过错误。自检根为临时证书，不建议为测试改变系统信任，优先用下方临时信任库的自动化测试。Android 模拟器可用 `adb reverse tcp:端口 tcp:端口` 将同一回环端口映射到 PC，测试后 `adb reverse --remove tcp:端口`，不需要真实私网。
4. Android / iPhone / iPad 输入主机地址、选 PC 导出的 `.cer`，核对完整 SHA-256 后再提交 8 位邀请码。应用只在内存中信任该根，不修改系统信任；浏览器由系统验证。比对双方 6 位码，仅 Windows 可确认、拒绝或单独断开。每台设备用新邀请；刷新网页或重启客户端后若需重新配对，先在电脑断开旧设备。导出证书用完可删除。真实设备需本人另行选择可信私网网卡并确认，TCP 39421 仅同子网，非默认路径。
5. 最小化、× 收起至少 60 秒，平板固定 01、另一屏跟随；多次还原检查读数持续、无二次配对。Mock 输入 `counts` 应为一次流、零动作。逐台断开，再停共享或退出，检查授权端清屏，重启不恢复共享。Mock 输入 `quit`。Windows 通知区、DPAPI、Android 文件选择和实际网络需在目标设备另验。

### R5 交互复验（正式入口，不用预览脚本）

重新编译上述 `desktop_fixture` 与 `vega-host`。第 1 步用 `r5` 代替 `background`，在连接前输入。每段 2 秒，循环顺序为飞行 → NAV 启动 36%（无目标）→ 校准 99.67% / 启动 100% → 校准无效 → 双满 → 航行 → 冷却 → 近地快速下降 → 步行 → 炮塔 → 主菜单。只让主机产生告警；切到 03 固定，核对横幅的 24 m、−6.2 m/s 和减小下降率提示。固定 01 验证离座和炮塔空态；只有点击「查看当前场景」才改选 06 或 02。

在 macOS/Linux 执行 `flutter test --dart-define=VEGA_R5_PROOF=true test/paired_screen_test.dart`，用真实 Rust 主机和官方 Mock 通过回环 TLS 核对并批准测试平板，由正式 `MainApp` 渲染，截图仅写入忽略的 `build/p1-evidence/`。`tray_test.dart` 替换窗口、托盘及本机管道，验证首次取消、再次确认、恢复、直达设备、单台断开和无图标回退。两种测试都不等于 Windows 通知区或移动真机实测。

## 07 手动操控 · KKPA-588

- 按「天际 R5」交接，**主机确认是一次针对指定设备的明确授权**，不逐键弹窗。应用启动、自动恢复口令、开启共享、兑换邀请码、普通 `approve` 均不授予操控。主动点「连接游戏」或使用已保存的口令手动连接才会建立本次操作通道。电脑自动恢复后，在「我的设备」先点「主动连接游戏」，再生成邀请；如果已忘记口令，需断开后重新输入。
- 本人设备在可信 HTTPS 下提交邀请，电脑核对六位码后点「确认配对」，该设备即可使用相同的九个工作站，包括手动操控和黑匣子管理，不影响其他设备。旧版或无操控能力的连接只显示「仅连接查看」，不能用旧票据升级。托盘 → 已连接设备 → 断开设备可逐台撤销；停止共享、切源、退出或满 8 小时失效，不跨进程保存。已提交给游戏的操作不能撤回。
- 按键上区轻触一次；仅支持保持的动作有独立下区。按住下区，或用 Tab 聚焦下区并按住回车 / 空格，满 0.8 秒显示「松开发送」，松开才提交一次。提前松开、失焦或切换场景会取消。读屏用户激活下区后须再确认这次保持。处理中及最终回执都标明动作和方式；原回执在滚动、分屏或键盘弹出后不能完整显示时，导航上方补充当前动作与结果；滚回原回执后收起，只有一处主动播报。
- **回执不更新灯光、供电或起落架**，看游戏或下一帧遥测确认。未知 ID 先核对；弹射、紧急离座、自毁、抛弃易爆货物回游戏操作。超时结果未知，禁止自动补发。无动作时核对有效驾驶席、菜单、遥测与游戏的 Game Telemetry Actions。

| 同一输入 | Windows | Android 平板 / 手机 | 新网页 `/v3/` |
| --- | --- | --- | --- |
| 入口与权限 | 07，主动连接；独有设备授权与撤销 | 07，电脑明确允许该屏 | 同左；只在原配对页面会话中有效 |
| 用户操作 | 实时中文目录、分类、名称 / ID 搜索、按船型换位、状态栏、点按 / 保持 | 共用同一 Flutter 组件，窄屏重排 | 与同尺寸客户端一致；旧 `/` 不变 |
| 反馈 | 本机管道返回状态码或拒绝原因；遥测单列 | 本屏 HTTPS 回执；SSE 给出新读数 | 同左，另校验 Origin、页面绑定和一次性票据 |
| 失效 | 断流、离座、切船等清空操作上下文 | 同左；恢复须新流、新票据，授权失效须重新配对 | 同左；刷新后不凭 Cookie 恢复操控 |

### 协议依据和复验

以 [sc-5.0.4 服务文档](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/docs/telemetry-service.md#trigger-game-actions)、[api.proto:30–80](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/api.proto#L30-L80) 和 [LICENSE §§4–5](../desktop/src-tauri/sdk-5.0.4/LICENSE#L33-L55) 为准。本地 `api.proto`、`types.proto`、许可与该标签的 Git blob 相同。只在游戏主机上通过 `127.0.0.1` 调用官方接口；只面向玩家自己的本地外设，限定所需数据，界面刷新、告警、配对和回放不触发游戏操作。参考 [Viewer 动作页](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/actions/actions.ts) 的动态清单和状态码；保持按协议的 `holdable` 与 `hold_ms`，不是模拟键盘。游戏上限 10 秒、同动作 200 ms 内或保持未结束限频；本应用更严，统一为点按或 800 ms 保持，所有屏幕共用至少 200 ms 间隔和单一在途锁。

SDK 没有独立读取 Actions 开关的 RPC。每次提交都要重新 `ListTriggerableActions`，在等待后再验实时上下文和权限。能列出不等于开关已开启，最终由游戏校验并返回 `TriggerGameAction` 状态或拒绝。设备不持有游戏口令。逐屏随机绑定与 `HttpOnly; Secure; SameSite=Strict` Cookie 一同校验；仅批准的实时流获得内存票据，绑定当前清单版本，800 ms 内单次使用。07 不接受管理命令、批量或历史帧。主机凭据、设备信任和授权只通过本机管道管理。

构建上方两个调试二进制，按 `r5` 启动。收起主机，在两台已授权设备的 07 各点一次外部灯光，间隔大于 200 ms。Mock `counts` 的第一列应为 1、第三列为 2；灯光仍显示关闭。再断开一台，另一台应持续更新。`flutter test test/link_test.dart` 先验证两端共两次、第三屏和重复请求零次，再还原主机手动点一次，共三次。`VEGA_R5_PROOF` 用例额外生成 `deck.png` 和 `deck-receipt.png`；这里是正式组件与合成数据，不是设备实拍。`cargo test` 覆盖清单变化、并发、超时未知、旧票据、同源与页面绑定。

## 数据与界面对照

以 [sc-5.0.4](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4) 的 `6142464d`、[本地 API 和类型](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/)、[许可 §§4–5](../desktop/src-tauri/sdk-5.0.4/LICENSE) 为准。沿用 `session.rs` 和既有 LAN 白名单，不改 schema 或采样。V3 先 GET `/api/v3/protocol`，核对 `unified` 及操控、黑匣子通道再提交邀请码，随后请求显式带版本 3；同源 POST `pair`、SSE `live`、POST `action`、POST `archive` 与 POST `leave`。`__Host-vega3` 与旧票据在服务端分开核对。普通共享帧不带动作表，清单通过已授权流的单独 `deck` 事件传送。仅保存布局偏好，不保存移动端遥测；新版确认配对后实时帧包含身份、余额（十进制字符串）、犯罪等级和分片；不传游戏口令。普通流不带历史内容。离座清舰船，失联、断开或撤销清屏；新流不重放旧值。

| 同一合成输入 | Windows 宽屏 / 平板横屏 | 平板竖屏 / 手机 | 新网页 |
| --- | --- | --- | --- |
| 航向 247°、速度 286 m/s、雷达高度 1240 m | 1020 起三栏：左推进供电、中三尺和分区盾、右任务和个人 | 681–1019 上仪表、下双栏；≤680 仪表后先个人，底部两行导航 | 同宽度复用同一组件；缺值统一显示「—」 |
| 进近 / 量子 | 进近看垂速、接地和正视舰影，可切回护盾。启动、对准和航行替换整个中央仪表，保留两翼 | 进近保留左右尺，量子态只显示行星仪表 | 左校准右启动，各自 100%；阶段 4 才显示 SDK ETA 和剩余距离 |
| 离座、断流、撤销 | 不补 0；告警和进近由主机判断 | 当前帧替换；恢复等待新数据 | 同规则，过北最短弧、未知撤尺 |

跟随模式中，量子阶段在 01 内换表，点量子标题或导航可固定 04；进近时可在护盾和正视舰影间切换。右下调节键按点击顺序选择本屏 1–8 项状态，只在本次运行生效，不发动作。页头 `#` 统计本屏不同时间样本，非 SDK 序号或 FPS。设置内可选完整动效、仅仪表或关闭动效；系统减动效优先。星空为装饰，不表示姿态或位置。任务截止按 SDK 时间戳转为本地时间，生命等为 Gauge 比值，供电不是健康度。九站入口相同，黑匣子无需二次授权。请配套更新主机和显示端；旧主机或旧客户端不具备完整的新配对功能。

### 量子启动和读数口径 · KKPA-594

对照 sc-5.0.4 的 [Viewer 量子面板](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules/vehicle-quantum.ts) 和 `types.proto:462–474`。`IDLE` 包括未选目标的启动；在 SCM、隐身下只是待机。座位明确进入量子导航（`operator_mode=8`）也可显示启动，不等校准、目的地或航行。明确关闭、冷却则退出。`quantumActive` 是主机按当前帧做的界面选择，不是新增 SDK 阶段，不复用低盾告警的短时暂停。固定 01 与跟随 01 都保留两翼，其他固定站不被抢走。

不再估算总盾变化率、航段耗量、本地抵达时刻、任务剩余时间、积分航程、驾驶时长或累计消耗。旧存档只过滤展示，不改写数据库。保留游戏直接提供的 ETA、剩余距离、当前余量，以及由真实读数记录的峰值、事件和 UEC 差额。

### 九站逐端矩阵 · KKPA-590 / KKPA-591

各端使用同一套 Flutter 组件；下表说明功能和设备差异，不代表已经实机验收。宽屏并排，平板竖屏突出主要仪表，手机纵向滚动。选站即固定本屏；按 `0` 或点「已固定」恢复跟随。跟随时导弹/低盾进入 02，倒地优先进入 06，任何站都保留主机排序的告警栏。

| 站点 | Windows 本机 | 已配对 Android | 已配对网页 `/v3/` | iPhone / iPad（本次适配） |
|---|---|---|---|---|
| 入口与设置 | 私有管道、连接/记住/忘记、选择网卡、核对配对、确认及断开设备、托盘；每屏可选页、调状态栏/动效/提醒 | 证书+指纹、邀请码、本屏设置/断开；信任与口令须回电脑管理 | 同 Android，浏览器用系统信任；旧 `/` 仍是独立只读版，不能用原 Cookie 升级 | 同 Android；用「文件」选 .cer，手动核对指纹，按需允许本地网络 |
| 01 驾驶舱 | 三尺、分区盾、推进供电、进近/量子切换、任务、生命摘要和告警跳转 | 同左 | 同 Android；无驾驶席保留入口，按提示去 02/06/08 | 同 Android；按安全区可用宽度重排 |
| 02 战斗 | 全向、前后或四面盾弧，舰体、威胁、首屏并列诱饵/噪声余量、消耗事件与只跳转 07 的动作清单入口，预设、逐武器供电/编入/可开火、炮塔夜视 | 同左，手机先威胁与护盾；仅本屏实时事件 | 同 Android | 同 Android；长事件换行，点击只选站 |
| 03 工程 | 九组回路与舰影 01–09 索引双向选查、十组指示灯（异常优先，其余可展开）、六轴阻力/阻尼、开火与失速反馈；供电不是健康度，不可点击切电 | 同左 | 同左 | 同 Android；索引触控选查，不操作供电 |
| 04 量子 | 分立校准与启动半环、阶段、起讫点、量子燃料、辖区、任务摘要，直达 01 / 05；仅航行有 SDK 剩余距离和 ETA | 同左 | 同左 | 同 Android；窄窗仍保留双半环和目标 |
| 05 导航 | 当前追踪任务、委托方、可见目标进度、本地截止时间、位置层级、管辖与禁火区、身份、活动、座位、职责、犯罪等级、余额 | 同左 | 同 Android | 同 Android；同样显示身份和余额 |
| 06 生命 | 体征、饱食水分、药物、环境、辖区与禁火区、行动与救援、直达 05 的任务摘要；可拖动检查心率并展开样本表，检查时冻结图表而非实时值 | 同左 | 同 Android | 同 Android；可拖动查样点，支持放大刻度 |
| 07 操控台 | 主动连接、动态清单、搜索与按船型排序、点按/支持的长按、限频与回执 | 同左，须本机明确确认这台设备；旧连接请重新配对 | 同 Android；离座、断流或无可用清单时锁定。回执不是遥测 | 同 Android；失焦取消待处理交互，前台重验，不补发 |
| 08 性能 | 客户端/服务器 FPS、帧时、CPU 线程、GPU、显存预算、卡顿、分片、游戏网络延迟、上下行和丢包，单列本屏接收状态；箭头比较本屏上一秒，未提供预算不画比例 | 同左 | 同 Android | 同 Android |
| 09 查看与回放 | 本次缓冲、已存目录、事件时间轴、实测峰值、导弹告警次数与 UEC 变化、冻结/拖动/事故片段/末帧/返回实时；支持离线查看 | 配对后同左，断开设备清屏 | 同 Android；刷新页面须重新配对，不建立本地历史库 | 同 Android；回放标识和返回键固定，失焦丢弃历史视图 |
| 09 管理 | 开始/停止、保留最近 3 条、清空，删除前必须确认 | 配对后同左 | 同 Android；断开设备后 07 与 09 同时失效 | 同 Android；不在本屏落库 |

以上为功能对照，不是各端实机通过证明。移动和网页没有本机管理入口；没有设备语音或振动能力时保留文字。无游戏数据时不能开始记录，08 缺值请核对 Debug Info。回放不改变其他屏的站点或共享状态。

字段按 `sc-5.0.4` [types.proto](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto) 187–257、321–413、463–604、633–701 行，核对 [Viewer 模块](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules) 和同标签官方 Mock。任务仅按 `tracked_contract.revision` 沿用同版详情；变更等待新详情，取消追踪即清除。未给截止时间时显示「无时限」。生命量按有效 Gauge，辐射率无自造单位。倒地/死亡来自角色事件，步行或舱外恢复只按旧版体征规则提示「推断」5 秒，不解锁操控。调试帧约 1 Hz，需开启 Game Telemetry Debug Info；缺帧、无服务器或渲染器无报告时用 `—`，零值保留。

- Rust 主机不依赖窗口采样。低盾连续两帧低于 20% 才触发，25% 解除；NAV、座位量子导航、对准或航行暂停低盾告警，连续场景短暂缺阶段最多保留暂停 1 秒，不压制导弹、受击、接近。相同告警 8 秒内不重复产生播报事件。没有游戏动作订阅这些事件。
- 实时推送只发送当前 `notices`（帧时间、主机生成的告警/防御文字、是否告警），不读取或分享历史库。远端事件及时走 SSE，慢读断流清屏；本机读取可合并，最多暂存 64 条，超限提示缺口，托盘恢复不补播。每屏仅在内存保留本场景最近 24 条、至多 60 个心率样本（约每秒一次；缺值断线），不跨断流、换船、离座或撤权。起读时间不同，样本窗口可以不同。
- 设置中分别开启本屏中文语音、支持设备的开火/失速振动（默认关闭）。仅选 Windows 本机普通话 SAPI、Android 已安装非网络中文语音、iOS 已安装的 Apple 普通话语音、浏览器 `localService` 中文语音；无可用输出保留文字。只播仍有效的最高优先级新告警，解除/失联/隐藏即取消。振动取反馈较强者上穿 0.15 的边沿，最长 160 ms；iOS 在支持触感的设备上改为一次强度对应的轻触反馈，不是操控回执。

### 天际 R5 交互复验 · KKPA-589

- **固定站不被抢走**：03 固定后步行或转炮塔，保留 03 和原因，点击「查看当前场景」才去 06 或 02，回到原场景自动恢复读数。炮塔的 02 仍显示武器；主菜单、加载或无角色时，01–06 给出 08 入口。单一读数缺失不替换整页。
- **首条告警决定详情，不决定跟随站**：在 `r5` 的冷却段，主机建议 01，唯一告警是诱饵弹余量低。固定 05 后点「查看」应到 02 的余量区，再点「查看动作清单」到 07。Mock `counts` 第三列仍为 0。「武器系统未供电」在驾驶席进入 03 并选中武器回路，在炮塔席进入 02 的「武器编组」，窄屏点「查看」后应直接看到该区域。切站不操作武器。低血氧去 06，即将抵达去 04，近地下降过快去 01。
- **工程只查不切**：选引擎或点 02 索引，连线、图标、编号和供电读数应同步。索引位置不代表真实安装位置。缺供电显示「— 未提供」。
- **任务与生命**：04 和 06 点「追踪任务」或任务名去 05。完成数与当前目标分行，切换任务等待详情时不沿用前单，未给截止时间显示「无时限」。06 把实时心率和最近采样分开，检查时显示相对冻结末帧的时间。08 游戏 ping 不是本屏传输耗时。

### 可复验的对照与采样

先按上文构建两个 debug 二进制和资源。在 `apps/cockpit` 运行：

```sh
node --test ../desktop/session.test.cjs
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml shared_cockpit_trace
flutter test --dart-define=VEGA_R5_PROOF=true test/paired_screen_test.dart
flutter test --dart-define=VEGA_STATION_BENCH=true -r expanded test/stations_test.dart
flutter test --platform chrome --dart-define=VEGA_STATION_BENCH=true -r expanded test/stations_test.dart
```

`../desktop/stations.json` 的每行依次是量子阶段、后盾百分比、导弹、预期跟随站、当前告警和本次新事件。旧 JS 与 Rust 共用这条轨迹，核对进入量子、导弹优先级、退出后重新采样、迟滞和冷却。组件测试用同一组合成包切换本机/远端、五种尺寸，检查空值、读数、配对一致性、换船、离座、倒地与恢复、断流和重连。正式配对测试在本机暂停前台读取后，从官方 Mock 经 Rust 回环 TLS 取数，输出六站横屏、02 手机、06 平板竖屏、单告警跳转、回路选中与固定页不可用图到 `build/p1-evidence/`。

性能命令固定 1280×800、关动效、合成时间戳间隔 50 ms，每站预热 10 帧后取 100 次 `receive` 到测试 `pump` 返回的墙钟时间。macOS / Flutter 3.50.4 一次采样（各列按 02 / 03 / 04 / 05 / 06 / 08 顺序，单位 ms）：

| 测试环境 | P50 | P95 |
|---|---|---|
| Flutter VM | 4.00 / 5.20 / 2.75 / 2.23 / 3.19 / 2.12 | 5.56 / 6.59 / 4.09 / 2.96 / 3.95 / 3.18 |
| Chrome 组件测试 | 7.40 / 13.20 / 7.60 / 6.70 / 9.50 / 7.60 | 8.50 / 15.20 / 9.60 / 7.90 / 10.80 / 10.10 |

VM 测试进程各站结束时 RSS 约 407–410 MiB，含测试框架与缓存。非实时调度、非生产 GPU 帧时间、非端到端延时。仍需 Windows、Android 实机核对托盘、语音、振动、触控及实际负载。

## 09 日志与黑匣子 · KKPA-590

1. Windows 连接后进入 09。**记录默认关闭**，未开始时只保留本次会话的内存缓冲。开始会包含已有缓冲，最小化或 × 收起不改变选择。停止记录会等待最后一次写入；停共享不等于停止记录。游戏流失效不补帧，重连后在新记录继续，不拼接时钟、统计或事故；主动断开、切源或真正退出停止记录。
2. 在配对平板或 `/v3/` 上进入 09，即可查看回放、启停记录和清理存档。**清理作用于电脑上的记录，仍需在发起端明确确认删除范围**。在电脑「我的设备」断开该屏即可结束本次配对，最长 8 小时。已接受的启停不因断开逆转；删除还会在事务提交前复核会话。未收到回执时不重试，请在主机核对结果。
3. 选择「查看存档」中的单条记录，或在本次采样上冻结/拖动。橙色「历史回放」只更新样点详情，样本表从旧到新，事件最新在上；「回到末帧」不退出回放。「返回实时」重新取主机缓冲；顶栏告警始终来自实时流。航段切换、序号丢失、断流和缺速不跨段连线。对照 [Viewer 事件日志](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/eventlog.ts)，沿用 VEGA 的 100 条上限。计时、去重、事故触发分别来自 `header.game_time_unix_ms`、`header.sequence`、角色事件或同船舰体降至 0。非 SDK 回放服务，不调用游戏动作。
4. 继续使用 Windows 当前用户 `local.vega.flightdeck/vega.sqlite3`（SQLite v1，不迁移、不复制、未另加密，仅在受保护的个人账户使用）。约每秒覆盖当前记录，最多 10 条，最旧自动淘汰。每条最多 61 个最近样点、最近一次事故约前 60 秒和后 10 秒（最多 72 点）、100 个事件；历史不足不补齐。原有合成存档不列为真实航程，未知库版本拒绝写入。清理会停止记录，不会清除游戏口令或当前内存缓冲。仅在隔离测试目录验证删除。
5. 按 SDK 5.0.4 许可 §§4–5，仅本人本机或本人已连接外设使用。`POST /api/v3/archive` 逐次校验同源、版本、V3 会话、屏幕与配对代次。SSE 仅通知通道状态；实际访问按需取目录时间戳、当前窗口或一条白名单投影，包含 UEC 变化和带时间戳的操控回执，事件只取时间、类别和显示文本，不提供数据库文件、操作票据或原始帧。TLS 响应 `no-store`；离开 09、隐藏或撤权丢弃本屏回放和迟到响应。旧 Tauri 共享不挂载历史管理能力。

### R5 复验 · 如何确认删除范围

- **保留最近 3 条**按目录中从新到旧的可见航程计算，少于 4 条时不可用；只删目录里第 4 条起的航程。旧版模拟记录和无法列出的行不占名额，也不参与这次删除。若异常旧库有超过 10 条可见航程，禁用部分清理，避免在目录不完整时操作。**清空记录**才会删除包括旧模拟记录在内的全部行。两者都先显示将保留和删除的数量，必须主动确认。
- 两种清理都以同一次目录响应的录制状态、数量和版本为准。另一屏在采样与读目录之间开录时，应立即看到「主机正在记录」和「停止记录并删除」，而不是「确认删除」。待确认时样点继续刷新，不能切换清理范围或启停记录。取消立即重读；目录读取失败、切回实时、授权、录制状态或清理范围变化都会关闭原确认。主机按记录 ID、可见性及是否在录生成目录版本；停录前及删除事务内都检查版本，提交前复查权限。当前记录更新样点不算新增航程。请同时更新主机和客户端，缺少版本的清理请求不执行。
- **历史回放**、样点时间和返回实时键固定在实时告警下方。建档时间是主机记录 ID 对应的时间；距末帧按有序样点的时间戳差计算，不按序号推算。展开样本表会冻结当前片段，选中行下方显示详情，历史事件区区分存档与冻结。断开或配对过期后清空回放，迟到的请求结果不会恢复画面。

### 首期复验与证据（macOS，非目标设备；记录的是 KKPA-594 之前的授权流程）

先按上文构建 Mock、主机和资源，进入 `apps/cockpit`。测试使用临时数据目录，勿对真实目录执行清理。初始回归：09 无 `archive` / `setHistory`，`headless_host` 期望重连前后两条却只写一条；实现后同组断言通过。

| 证据 | 实际覆盖 | 不能证明 |
|---|---|---|
| `tray_test.dart` | 模拟窗口首次取消、最小化、×、还原、设备列表、查看/管理确认、降权/撤权、断开与无图标回退 | Windows Explorer 通知区 |
| `link_test.dart` | 官方 Mock → Rust → 临时 CA 回环 TLS；平板、浏览器角色各主动点一次并获受理，第三屏及重复票据无额外调用；主机暂停读取时帧推进、平板启停、两屏查同一存档、撤权/清理、恢复后本机再点一次，共 1 条游戏流、3 次动作，退出端口释放 | 浏览器真实 Cookie 环境、物理网络与 Android 设备 |
| `paired_screen_test.dart` | 正式 MainApp 在主机暂停前台读取时切换九站，收到新帧和告警，点灯一次、查档回放、撤销历史仍保留 07，移除设备清屏。Mock 合计仅 1 次动作。带 `VEGA_R5_PROOF` 生成 `archive-cleanup.png`、`archive-replay.png`、`archive-portrait.png`、`archive-scrolled.png` 和 `archive-revoked.png` | Windows 和 Android 原生渲染 |
| `archive_test.dart`、Rust `archive` / `lan` | 360×740、800×1280 长表与 100 事件滚动，确认中持续 5 秒、断流和取消；模拟记录放最新/中间/最旧、0–3 条保护、同数量换记录、撤权回滚与超限库保护 | 真实玩家数据库、游戏行为 |
| `headless_minute` | 连续至少 60 秒无前台快照读取，回环 SSE/顺序事件、失联清屏、重连分档、退出释放 | Windows 电源管理与托盘实测 |

```sh
flutter test --dart-define=VEGA_STATION_BENCH=true -r expanded test/archive_test.dart test/link_test.dart
# Chrome 组件运行器不挂载正式包的资源目录。07 使用刚生成的原目录；写 PNG 的 dart:io 用例只跑 VM。
flutter test --platform chrome --dart-define=VEGA_STATION_BENCH=true \
  --dart-define="VEGA_TEST_CATALOG=$(base64 < assets/catalog.json | tr -d '\n')" \
  -r expanded test/archive_test.dart test/stations_test.dart test/cockpit_test.dart test/deck_test.dart
```

一次 macOS arm64 测量：09 在 1280×800、关闭动效、61 点和 100 事件、合成 20 Hz 时间戳下，预热 10 次后 100 次 `receive → pump` 墙钟 P50/P95：VM 2.91/6.54 ms，Chrome 5.90/8.10 ms。回环平板查单条短存档，含新 TLS 连接与 JSON 解码，预热 2 次后 20 次 P50/P95 为 2.80/3.87 ms。用 `/usr/bin/time -l` 直接运行已编译的 Rust lib 测试二进制 `headless_minute --ignored`：墙钟 63.94 s、用户/系统 CPU 0.86/0.11 s（合计约单核 1.5%）、最大 RSS 24.2 MiB，含 debug 主机、Mock、SQLite 和 TLS 测试客户端。不是生产 GPU 帧时、游戏到屏幕的时延或游戏帧率影响。

**待目标设备验收**：用上文回环步骤在 Windows 实际收起/恢复，Android 平板和系统信任的浏览器各按表核对九站与授权，复测触控、证书、语音/振动、退出后清屏、重启无高权限及负载。未构建 Windows/Android 安装包，未连接真实游戏或开放实际局域网；不据此认定首期实机验收通过。

## iPhone / iPad · KKPA-591

iOS / iPadOS 15 起，在 macOS + Xcode 编译。复用 Windows 的 V3 协议、R5 一次配对确认、九站共用本次配对及上述 `sc-5.0.4` 字段和许可边界。没有第二个游戏连接、后台保活或跨启动的设备授权。原生应用和浏览器的信任方式不同：

- 打开 VEGA → 连接到 Windows，填电脑显示的 HTTPS 地址。从「文件」选电脑导出的公开 `.cer`，**不安装系统描述文件**。核对完整 SHA-256 一致后勾选、提交本次邀请码，在电脑核对六位码和设备再确认。临时根仅加入本次连接的独立信任库，仍校验链与地址，不接受证书错误。Dart 3.14.4 的 iOS 模拟器直接载入 DER 报 TLS 错误，和 Android 一样把同一份 DER 包成 PEM 后验证成功。
- 真实私网首次连接须允许「本地网络」。拒绝后去「设置 → 隐私与安全性 → 本地网络」允许 VEGA，再手动配对；地址不可达也要检查 Windows 是否仍在共享。只连指定地址，不扫描网络。首次授权弹窗和选证书流程不等同于回环自检。
- 失焦立即遮住应用切换器快照、清读数和回执、停止本屏提醒，关闭实时流和在途客户端请求。恢复前台只重新订阅，等主机验证和新帧；不重试 07、不重放 09 写入。已被主机接收的操作无法撤回。若进程被回收、配对过期或设备被移除，须重新配对。Windows 采集和记录选择不受影响。
- iPad 允许四向和单窗口分屏。以安全区内窗口宽度决定列数，不把分屏当作新设备。正文与设置跟随动态字号；固定顶栏和回放条最高 1.5 倍，07 工具条窄屏 1.3 倍、宽屏 2 倍，刻度和按钮内文字按可用空间适配。系统减动效优先；语音尊重系统音量与静音，设备不支持时使用文字告警。

### R5 触控复验

在本目录运行 `flutter test test/deck_test.dart test/archive_test.dart`。使用与各端相同的 `Panel`，模拟屏幕与手势，不代表物理键盘或真机验证。

- **07 回执**：800×720、上/下安全区 24/20、12 键、1× 和 1.6× 字号。首排不滚动、末排滚动后，逐次核对受理、游戏阻止、限频、未知。只点一次，无自动补发；确认当前操作和结果可见、键位未移动。另测 800×680 无安全区和上述 800×720 默认字号：首排外部灯光限频时，第三排过载保护、舱门、引擎状态仍在回执上方，保持区高度不小于 48。默认字号截图见 `build/deck-screens/` 中的 `split-680.png`、`split-first.png` 和 `split-last.png`。
- **07 搜索**：1180×820，键盘底部占用 0 → 320 → 0，输入「外部灯光」期间将窗口改为 800、507 再恢复。检查组合输入范围、焦点、结果与发送次数（0）。
- **09 曲线**：实时和已冻结时，在速度曲线上停 150 ms 后向上滑 100 pt，只滚页面；取消触摸或打断横拖不改变原模式与样点。点按抬手或确认横拖才选样；查看回放条、样点详情和撤权清屏。绿色「主机正在记录」表示 Windows 仍在记录，不是回放进度。

### 只用回环的复验

先在本目录按开头步骤准备锁定依赖、资源及两个 debug 二进制。`flutter test --coverage` 包括 `apple_test.dart`，但不会自动启动模拟器。下面的额外用例只在**空白专用模拟器**运行，避免替换任何现有应用。给每台已启动的 iPhone / iPad 模拟器分别设置 `UDID`，可用 `xcrun simctl list devices available` 查看。请串行执行；测试端口、临时 CA、邀请和数据库均为当次合成，勿使用真实口令。

```sh
# 仅测试：Mac 端和模拟器端共用此专用入口，绝不作为正式入口
flutter build ios --simulator --debug --no-codesign --target=test/ios_loopback.dart
xcrun simctl install "$UDID" build/ios/iphonesimulator/Runner.app
flutter test --dart-define="VEGA_SIMULATOR=$UDID" --dart-define=VEGA_R5_PROOF=true test/ios_loopback.dart
# 截图在 build/ios-evidence/；测试下一台前另存。以下恢复正式入口
flutter build ios --simulator --debug --no-codesign --target=lib/main.dart
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO test
flutter build ios --release --no-codesign --target=lib/main.dart
```

| 证据 | 范围和结果 |
|---|---|
| `apple_test.dart` | 初始缺本地网络引导、失焦保留读数、字号放大后布局溢出。修复后覆盖失焦期间迟到回执、恢复不重发；以与首期相同的合成包触控九站与设置。393×852、852×393、820×1180、1180×820、507×694、320×720，含安全区和 2 / 3.1 倍字号。 |
| `ios_loopback.dart` | iPhone 17（iOS 27.2）、iPad Air 11 英寸 M2（iPadOS 27.0）模拟器分别通过。用 `link_test.dart` 的官方 Mock 与 Rust 主机，暂停 PC 前台读取。测试程序在内存交接合成邀请和公开根，核对指纹与配对码；不受信根拒绝，授权前无数据，授权后速度推进。实际 `MainApp` 切遍九站、点灯收到受理、切至系统设置再返回、申请查看历史、打开单条记录、撤销后清回放保留 07，主机退出清屏。每轮 Mock 计数为 1 条游戏流、1 次动作。 |
| `RunnerTests` / 正式构建 | 核对本地网络说明、无 ATS 例外 / 后台模式、iPad 四向与非强制全屏。Flutter 3.50.4、Xcode 27.3；模拟器 debug 与 iOS arm64 release 均用 `--no-codesign`，未生成可安装到真机的签名包。 |

**仍待实机**：Windows 真实托盘、证书跨设备传送与「文件」选择器、首次本地网络弹窗和拒绝恢复、物理触控、旋转与系统分屏、语音与触感、系统回收和端到端时延。模拟器在竖屏运行，其他窗口尺寸由组件测试覆盖。没有使用个人签名、接入真实游戏、开放实际局域网或发布。

## 回归

```sh
cargo fmt --manifest-path ../desktop/src-tauri/Cargo.toml --check
cargo clippy --locked --manifest-path ../desktop/src-tauri/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml headless_minute -- --ignored
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test --coverage
```

先构建上方两个 debug 二进制。`link_test.dart` 在隔离 HOME 的 Unix 机上启动这两个进程，以官方 Mock + 回环 HTTPS 验证未信任失败、逐屏确认、字段一致性与白名单过滤、暂停读取、单流恢复、撤销及释放；Windows 或缺二进制时明确跳过该项。`cockpit_test.dart` 和 `journey_test.dart` 验证零与缺失、换船、断流、配对文案、设置与多尺寸。旧版命令见 [2.x 手册](../../docs/legacy.md)，安装包见[发布流程](../../docs/build.md)。上述均不替代真实 Windows/Android 验收。
