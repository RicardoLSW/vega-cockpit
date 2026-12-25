# VEGA 3.0 · 连接与 四个工作站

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

不要只复制 `cockpit.exe`。Windows 主程序通过私有标准管道启动一个 `vega-host.exe`，无管理端口；两个 Windows 入口以同一用户的 `session.lock` 文件锁互斥连接，锁中不写数据。沿用主机 DPAPI 口令库，勾选后只在验证首帧成功时保存，忘记不会主动断开当前连接；启动恢复只读，不自动开启共享。前台只取快照。Windows 最小化或 × 首次收起前提示去向，可取消；确认后两者都收至托盘，原 Rust `Host` 继续采集、派生和推送。托盘不可用时保留任务栏入口。点托盘恢复，右键「已连接设备」直接进入设备列表，可逐台断开，不影响其他设备。停止全部共享和彻底退出分开，退出或父进程关闭管道即回收。

## 用官方 Mock 验收，不开放实际局域网

1. `cargo build --locked --manifest-path ../desktop/src-tauri/Cargo.toml --example desktop_fixture --bin vega-host`。在 Windows 终端启动 `..\desktop\src-tauri\target\debug\examples\desktop_fixture.exe`，输入临时合成串，记下随机端口，再输入 `background`。只使用本次合成串，绝不输入实际口令。
2. 另一 PowerShell 先设 `$env:VEGA_DISABLE_SAVED_LINK='1'`，再执行 `flutter run -d windows`。填上述端口和合成串。选 01 固定，按 0 恢复跟随；1–4 或触控切站。模拟速度约每秒增 1 m/s，约每 20 秒有导弹告警。切站或固定不影响告警。
3. Windows 设置选择「仅本机自检」，明确确认再开启共享。**新版网页**为显示的 HTTPS 地址加 `/v3/`，旧版仍为 `/`。浏览器必须已信任对应的证书链；不要跳过错误。自检根为临时证书，不建议为测试改变系统信任，优先用下方临时信任库的自动化测试。Android 模拟器可用 `adb reverse tcp:端口 tcp:端口` 将同一回环端口映射到 PC，测试后 `adb reverse --remove tcp:端口`，不需要真实私网。
4. Android / iPhone / iPad 首次直接导入电脑导出的 `.cer` 连接文件（保留文件名），或粘贴电脑「复制连接信息」的内容。它只含地址和公开证书，不含口令或设备凭据，请只通过可信渠道接收自己电脑的文件。浏览器在已信任该证书的设备打开 `/v3/`，点「连接电脑」。不再手输地址、邀请码或完整指纹。双方六位数字一致时在电脑点一次「确认配对」。真实设备需本人选择可信私网网卡并开启共享，TCP 39421 仅同子网，非默认路径。
5. 最小化、× 收起至少 60 秒，平板固定 01、另一屏跟随；多次还原检查读数持续、无二次配对。Mock 输入 `counts` 应为一次流、零动作。逐台断开，再停共享或退出，检查授权端清屏，重启不恢复共享。Mock 输入 `quit`。Windows 通知区、DPAPI、Android 文件选择和实际网络需在目标设备另验。 另在有连接和共享的情况下，右键「彻底退出 VEGA」，验证图标、主机和窗口均退出，立刻重开确认互斥锁已释放。

### 记住本屏与自动重连 · KKPA-594

- 「记住本屏，下次自动连接」默认开启。只在电脑确认后生效；不勾选时仅本次连接。以后打开应用或同一浏览器的 `/v3/` 页面自动建立新会话，不会代替电脑开启共享或发送游戏操作。网络暂不可用时退避重试。换地址、换证书、清除浏览器数据或信任失效时重新配对。
- 原生端使用 Android 安全存储或 iOS 设备本地钥匙串保存地址、公开根和独立设备凭据。浏览器只用 `Secure; HttpOnly; SameSite=Strict` Cookie 保存凭据（最长一年），偏好设置只存自动连接开关。主机按 TLS 身份分开保存设备凭据摘要、设备类型和显示编号，不存可复用的明文凭据。新会话替换旧屏幕绑定，不恢复旧动作票据或遥测缓存。
- 在电脑「我的设备」点「移除并忘记设备」，或在已连接副屏点「断开并忘记本屏」。如果副屏离线、清空过应用数据或卸载了应用，请在电脑移除原设备。仅在自己的可信设备启用记住，公共浏览器请取消勾选。

## 驾驶舱与工作站 · KKPA-598

以下说明适用于当前源码（Flutter Windows、Android、iPhone / iPad 和 `/v3/` 网页），不是已发布版本的变更公告。请配套更新主机与显示端。旧 `/` 仍是独立的只读网页。

| 导航 / 快捷键 | 用途 |
| --- | --- |
| 01 驾驶舱 | 三尺、分区盾、推进与供电、任务和个人状态。进近可切换正视舰影和护盾；量子启动、对准、航行直接替换中央仪表。离座或倒地时改看个人、任务、环境与心率样本，不提供舰船操控。 |
| 02 战斗 | 护盾、舰体、威胁、诱饵和噪声场、事件、预设与逐武器状态。前往驾驶舱只切换显示，不执行动作。 |
| 03 工程 | 保留 SDK 的九组原始回路和索引、十组指示灯、六轴阻力与阻尼、开火与失速反馈。选查回路不切换供电。 |
| 04 性能 | 客户端和服务器 FPS、帧时、显存、网络与分片等调试字段，以及本屏接收状态。游戏网络延迟不是副屏延迟。 |

按 `0` 或点「已固定」恢复跟随。跟随时量子、步行、倒地均在 01 展示，战斗和炮塔可去 02，主菜单可去 04。固定站不被抢走；当前场景不可用时按提示跳转。点告警「查看」按首条告警定位：低血氧、量子抵达或下降过快去 01；诱饵弹余量低去 02；武器系统未供电在驾驶席去 03 选中武器，在炮塔去 02 武器编组。

**服务器与供电**：页头使用 `debug.shard_name`，无名称显示 `—`，不会用分片 ID 或电脑地址替代。长名称可悬停或长按查看。需开启游戏 Debug Info。`#` 是本屏不同时间样本数。驾驶舱回路按武器、引擎、护盾、量子、雷达、牵引（有明确供电数据才显示）、生命维持、冷却排列。雷达对应 `sensors`。护盾发生器、发射器均已知时合并显示，不一致标「部分供电」，缺一则未知。量子参考 `phase` 及 `qdrv` 指示灯：明确关闭优先，待机、对准、航行、冷却或正常指示为供电，其他情况为未知。当前 sc-5.0.4 没有独立牵引供电字段；不从动作、燃料或健康度推断供电。详见 [types.proto](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto)。

**不再提供黑匣子**：本版没有录制、回放或存档管理入口，主机不再提供对应的管道命令和网页接口。更新不会清除旧版已经写入的 `vega.sqlite3`，请按个人隐私数据保管。实时告警、战斗事件和本屏心率样本不等同于航程存档。

## 驾驶舱底部操控台

- 按「天际 R5」交接，**主机确认是一次针对指定设备的明确授权**，不逐键弹窗。应用启动、自动恢复口令、开启共享、兑换邀请码、普通 `approve` 均不授予操控。主动点「连接游戏」或使用已保存的口令手动连接才会建立本次操作通道。电脑自动恢复后，在「我的设备」先点「主动连接游戏」，再生成邀请；如果已忘记口令，需断开后重新输入。
- 在有效驾驶席，点底栏最右侧调节键，按中文名、分类或动作 ID 搜索，依次选 1–8 个动作，点「保存布局」。选满时先取消一项；「清空」只清空本次编辑，可取消。布局只保存本屏、该船型的动作 ID；兼容旧排序的前八项。缺席的收藏保留原位并置灰。窄屏点页码循环换组。
- 轻触主键一次。只有支持保持的动作才有右侧独立保持区；按住或聚焦后按住回车 / 空格，满 0.8 秒松开才提交一次。提前松开、切站或失焦取消。读屏激活保持区后须再确认。回执显示在按键上方；编辑、翻页、跟随和告警不触发动作。
- **回执不更新灯光、供电或起落架**，看游戏或下一帧遥测确认。未知 ID 先核对；弹射、紧急离座、自毁、抛弃易爆货物回游戏操作。超时结果未知，禁止自动补发。无动作时核对有效驾驶席、菜单、遥测与游戏的 Game Telemetry Actions。

### 协议依据和复验

以 [sc-5.0.4 服务文档](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/docs/telemetry-service.md#trigger-game-actions)、[api.proto:30–80](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/api.proto#L30-L80) 和 [LICENSE §§4–5](../desktop/src-tauri/sdk-5.0.4/LICENSE#L33-L55) 为准。本地 `api.proto`、`types.proto`、许可与该标签的 Git blob 相同。只在游戏主机上通过 `127.0.0.1` 调用官方接口；只面向玩家自己的本地外设，限定所需数据，界面刷新、告警和配对不触发游戏操作。参考 [Viewer 动作页](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/actions/actions.ts) 的动态清单和状态码；保持按协议的 `holdable` 与 `hold_ms`，不是模拟键盘。游戏上限 10 秒、同动作 200 ms 内或保持未结束限频；本应用更严，统一为点按或 800 ms 保持，所有屏幕共用至少 200 ms 间隔和单一在途锁。

SDK 没有独立读取 Actions 开关的 RPC。每次提交都要重新 `ListTriggerableActions`，在等待后再验实时上下文和权限。能列出不等于开关已开启，最终由游戏校验并返回 `TriggerGameAction` 状态或拒绝。设备不持有游戏口令。逐屏随机绑定与 `HttpOnly; Secure; SameSite=Strict` Cookie 一同校验；仅批准的实时流获得内存票据，绑定当前清单版本，800 ms 内单次使用。操控台不接受管理命令、批量或历史帧。主机凭据、设备信任和授权只通过本机管道管理。

构建上方两个调试二进制，按 `r5` 启动。收起主机，在两台已授权设备的驾驶舱各点一次外部灯光，间隔大于 200 ms。Mock `counts` 的第一列应为 1、第三列为 2；灯光仍显示关闭。再断开一台，另一台应持续更新。`flutter test test/link_test.dart` 先验证两端共两次、第三屏和重复请求零次，再还原主机手动点一次，共三次。`VEGA_R5_PROOF` 用例额外生成 `deck.png` 和 `deck-receipt.png`；这里是正式组件与合成数据，不是设备实拍。`cargo test` 覆盖清单变化、并发、超时未知、旧票据、同源与页面绑定。

## 数据与界面对照

V3 先 GET `/api/v3/protocol` 校验版本、`unified` 和操控通道，快速配对还需要 `quick`。再同源 POST `connect`（旧邀请用 `pair`）或 `resume`、SSE `live`、POST `action` 与 POST `leave`。`__Host-vega3` 与旧票据在服务端分开核对。操控清单通过已授权流的单独 `deck` 事件传送。配对后的实时帧包含身份、余额（十进制字符串）、犯罪等级和分片，不传游戏口令。断流、撤权或切源清屏，重连等待新数据。

| 同一合成输入 | Windows 宽屏 / 平板横屏 | 平板竖屏 / 手机 | 新网页 |
| --- | --- | --- | --- |
| 航向 247°、速度 286 m/s、雷达高度 1240 m | 1020 起三栏：左推进供电、中三尺和分区盾、右任务和个人 | 681–1019 上仪表、下双栏；≤680 仪表后先个人，底部单行导航 | 同宽度复用同一组件；缺值统一显示「—」 |
| 进近 / 量子 | 进近看垂速、接地和正视舰影，可切回护盾。启动、对准和航行替换整个中央仪表，保留两翼 | 进近保留左右尺，量子态只显示行星仪表 | 左校准右启动，各自 100%；阶段 4 才显示 SDK ETA 和剩余距离，按千进制在 Km、Mm、Gm 间切换 |
| 离座、断流、撤销 | 不补 0；告警和进近由主机判断 | 当前帧替换；恢复等待新数据 | 同规则，过北最短弧、未知撤尺 |

### 量子启动和读数口径 · KKPA-594

对照 sc-5.0.4 的 [Viewer 量子面板](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules/vehicle-quantum.ts) 和 `types.proto:462–474`。`IDLE` 包括未选目标的启动；在 SCM、隐身下只是待机。座位明确进入量子导航（`operator_mode=8`）也可显示启动，不等校准、目的地或航行。明确关闭、冷却则退出。`quantumActive` 是主机按当前帧做的界面选择，不是新增 SDK 阶段，不复用低盾告警的短时暂停。固定 01 与跟随 01 都保留两翼，其他固定站不被抢走。


字段按 `sc-5.0.4` [types.proto](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto) 187–257、321–413、463–604、633–701 行，核对 [Viewer 模块](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules) 和同标签官方 Mock。任务仅按 `tracked_contract.revision` 沿用同版详情；变更等待新详情，取消追踪即清除。未给截止时间时显示「无时限」。生命量按有效 Gauge，辐射率无自造单位。倒地/死亡来自角色事件，步行或舱外恢复只按旧版体征规则提示「推断」5 秒，不解锁操控。调试帧约 1 Hz，需开启 Game Telemetry Debug Info；缺帧、无服务器或渲染器无报告时用 `—`，零值保留。

- Rust 主机不依赖窗口采样。低盾连续两帧低于 20% 才触发，25% 解除；NAV、座位量子导航、对准或航行暂停低盾告警，连续场景短暂缺阶段最多保留暂停 1 秒，不压制导弹、受击、接近。相同告警 8 秒内不重复产生播报事件。没有游戏动作订阅这些事件。
- 实时推送只发送当前 `notices`（帧时间、主机生成的告警/防御文字、是否告警），不读取或分享历史库。远端事件及时走 SSE，慢读断流清屏；本机读取可合并，最多暂存 64 条，超限提示缺口，托盘恢复不补播。每屏仅在内存保留本场景最近 24 条、至多 60 个心率样本（约每秒一次；缺值断线），不跨断流、换船、离座或撤权。起读时间不同，样本窗口可以不同。
- 设置中分别开启本屏中文语音、支持设备的开火/失速振动（默认关闭）。仅选 Windows 本机普通话 SAPI、Android 已安装非网络中文语音、iOS 已安装的 Apple 普通话语音、浏览器 `localService` 中文语音；无可用输出保留文字。只播仍有效的最高优先级新告警，解除/失联/隐藏即取消。振动取反馈较强者上穿 0.15 的边沿，最长 160 ms；iOS 在支持触感的设备上改为一次强度对应的轻触反馈，不是操控回执。

### 复验

用 `r5` 代替上文 `background`：飞行 → NAV 启动 → 校准 → 航行 → 冷却 → 近地下降 → 步行 → 炮塔 → 主菜单。核对 01 量子仪表、左右翼和底栏，固定 03 验证下降提示；手动点「查看」，确认只切站。正式 `MainApp` 回环测试使用临时根证书与官方 Mock，不代替 Windows、Android 或 iOS 真机验证。

先按上文构建两个 debug 二进制和资源。在 `apps/cockpit` 运行：

```sh
node --test ../desktop/session.test.cjs
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml shared_cockpit_trace
flutter test --dart-define=VEGA_R5_PROOF=true test/paired_screen_test.dart
flutter test --dart-define=VEGA_STATION_BENCH=true -r expanded test/stations_test.dart
flutter test --dart-define=VEGA_R5_PROOF=true test/preview_test.dart
```

配对与合成布局截图分别写到 `build/p1-evidence/` 和 `build/deck-screens/`。测试使用同一组件，覆盖 320 宽手机到 1440 宽桌面、分屏和输入法、权限失效、键盘及读屏确认、换船、按键回执和撤权。`tray_test.dart` 模拟窗口和托盘。Chrome 组件测试不挂载正式资源目录，操控台测试需另外传入生成的目录：

```sh
flutter test --platform chrome --wasm --no-dds \
  --dart-define="VEGA_TEST_CATALOG=$(base64 < assets/catalog.json | tr -d '\n')" \
  -r expanded test/stations_test.dart test/cockpit_test.dart test/deck_test.dart
```

## iPhone / iPad · KKPA-591

iOS / iPadOS 15 起，在 macOS + Xcode 编译。复用 Windows 的 V3 协议、R5 一次配对确认、四站共用本次配对及上述 `sc-5.0.4` 字段和许可边界。没有第二个游戏连接或后台保活。原生应用和浏览器的信任方式不同：

- 打开 VEGA → 连接到 Windows，从「文件」导入电脑导出的 `.cer` 连接文件或粘贴连接信息，**不安装系统描述文件**。核对六位数字后在电脑确认。证书仅加入应用的独立信任库，仍校验链与地址，不接受证书错误。
- 真实私网首次连接须允许「本地网络」。拒绝后去「设置 → 隐私与安全性 → 本地网络」允许 VEGA，再手动配对；地址不可达也要检查 Windows 是否仍在共享。只连指定地址，不扫描网络。首次授权弹窗和选证书流程不等同于回环自检。
- 失焦立即遮住应用切换器快照、清读数和回执、停止本屏提醒，关闭实时流和在途客户端请求。恢复前台只重新订阅，等主机验证和新帧；不重试操控动作。已被主机接收的操作无法撤回。若进程被回收，记住的设备可建立新会话；未记住或已移除的设备须重新配对。Windows 采集不受影响。
- iPad 允许四向和单窗口分屏。以安全区内窗口宽度决定列数，不把分屏当作新设备。正文与设置跟随动态字号；固定顶栏最高 1.5 倍，操控台最高 1.3 倍，刻度和按钮内文字按可用空间适配。系统减动效优先；语音尊重系统音量与静音，设备不支持时使用文字告警。

### 只用回环的复验

先在本目录按开头步骤准备锁定依赖、资源及两个 debug 二进制。`flutter test --coverage` 包括 `apple_test.dart`，但不会自动启动模拟器。下面的额外用例只在**空白专用模拟器**运行，避免替换任何现有应用。给每台已启动的 iPhone / iPad 模拟器分别设置 `UDID`，可用 `xcrun simctl list devices available` 查看。请串行执行；测试端口、临时 CA、邀请和测试目录均为当次合成，勿使用真实口令。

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

需在目标设备验证本地网络弹窗与授权、分屏、触控、语音、触感、后台恢复及设备间时延。无签名的模拟器构建不能安装到真机。

## 回归

```sh
cargo fmt --manifest-path ../desktop/src-tauri/Cargo.toml --check
cargo clippy --locked --manifest-path ../desktop/src-tauri/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml headless_minute -- --ignored
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test --coverage --no-dds
```

先构建上方两个 debug 二进制。`link_test.dart` 在隔离 HOME 的 Unix 机上启动这两个进程，以官方 Mock + 回环 HTTPS 验证未信任失败、逐屏确认、字段一致性与白名单过滤、暂停读取、单流恢复、撤销及释放；Windows 或缺二进制时明确跳过该项。`cockpit_test.dart` 和 `journey_test.dart` 验证零与缺失、换船、断流、配对文案、设置与多尺寸。旧版命令见 [2.x 手册](../../docs/legacy.md)，安装包见[发布流程](../../docs/build.md)。上述均不替代真实 Windows/Android 验收。
