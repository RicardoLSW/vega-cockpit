# VEGA · 原生直连与工作站

Windows、Android、iPhone、iPad 均通过官方 `sc.game.telemetry.v1.GameTelemetryService` 直接读取游戏，不需要任何 VEGA 中转。Windows 的 `vega-host.exe` 是同机 Flutter 的私有标准管道子进程，移动端以嵌入式 Rust 动态库工作，不启动本地服务。两条路径共用 `sdk-5.0.4`、`schema.rs`、`telemetry.rs`、`session.rs` 和 `telemetry/deck.rs`。仅本人使用的非官方应用，不受 RSI / CIG 背书。

## 连接与记住口令

见[首次连接](../../README.md#连接游戏)与 [官方设置及风险说明](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/docs/telemetry-service.md#L55-L69)。每台设备单独建立 `TelemetryStream`，默认约 20 Hz。移动端只连接本人输入的私网 IPv4 或测试用 `127.0.0.1`，端口 1024–65535。不扫描、不接受配对链接，旧设备票据不会用于游戏认证。

- 未勾选时仅本次使用；勾选后首帧通过才保存一组端点和遥测口令。Windows 继续使用当前用户 DPAPI，Android 使用 Flutter Secure Storage，iOS 使用仅本机解锁期间可用的钥匙串。不会把口令打进安装包或写入普通偏好、URL、日志。
- 「断开游戏」只停止当次连接；「忘记遥测口令」取消记忆，不中断当前正常会话。口令被游戏拒绝时停止重试，失效的已保存凭据会清除；存储失败会提示。游戏离线时重试间隔逐步增加至 16 秒。
- Windows 最小化或 × 可收至托盘，采集继续；托盘菜单只负责还原和退出。移动端隐藏时清理显示、停止提醒并关闭连接，回前台重建连接、等新帧，不重放按键或旧事件。iOS / iPadOS 15 起支持；首次私网连接需允许「本地网络」，可在系统隐私设置更改。
- iPad 允许四向和单窗口分屏。以安全区内窗口宽度决定列数，不把分屏当作新设备。正文与设置跟随动态字号；固定顶栏最高 1.5 倍，操控台最高 1.3 倍，刻度和按钮内文字按可用空间适配。系统减动效优先；语音尊重系统音量与静音，设备不支持时使用文字告警。

### 手机或平板一直重连

- **端口拒绝连接、超时或无法连接电脑**：在游戏电脑确认 Game Telemetry 已开启、Local Services Access 为 External。核对当前私网 IPv4 和游戏 TCP 端口（默认 `2942`）；手机上的 `127.0.0.1` 指向手机自己。检查本地网络权限、访客 Wi-Fi 隔离和 Windows 专用网络防火墙。不要关闭防火墙或转发公网端口。若地址变了，点设置 → 断开游戏，再重新填写。
- **端口已连通，等待首帧**：不等于口令已通过。[官方 Viewer](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src-tauri/src/grpc.rs#L105-L135) 指出主菜单可能等到首帧才返回响应头。请进入游戏；若一直提示服务不可用，核对该端口确为游戏遥测端口，且游戏已生成口令。
- **遥测断流**：已收到过有效帧，但约 1.5 秒没有新序号。旧读数会清除，操控保持锁定，等新帧自动恢复。

TCP 建连上限与 [sc-5.0.4 客户端](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/crates/sc-telemetry-client/src/conn.rs#L13-L24) 一致，为 5 秒。建连后，VEGA 给响应头和首帧合计 30 秒，超时后自动退避重试。排查时只需记录提示类别，不要分享口令、真实遥测或个人网络配置。

## 从源码运行

使用 Flutter 3.50.4 / Dart 3.14.4、Rust stable、protoc、GitHub CLI。`tool/assets.dart` 从旧 Tauri 窗口资源中提取许可、图标和动作目录，并校验 Inconsolata、Noto Sans Mono CJK SC Bold 及各自 OFL 许可的固定摘要。界面和仪表共用内置等宽字体，半角字母、数字、标点与 `°`、`−`、`—` 等符号占一格，中文全角字符占两格。由旧版升级源码时，可先移走原先生成的 `assets/` 再运行下列命令，避免把旧字体一并打包。首次获取依赖、构建目标及字体需网络。构建入口为 `lib/main.dart`；`tool/preview.dart` 仅用于合成演示。

```sh
cd apps/cockpit
flutter pub get --enforce-lockfile
dart run tool/assets.dart
# Windows x64：VS 2022 C++、CMake、Rust MSVC 与 Tauri 2 环境
flutter build windows --release
# Android：JDK、SDK 36、NDK 28.2.13676358
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter build apk --release
# macOS + Xcode：真机和模拟器，安装时自行签名
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
flutter build ios --release --no-codesign
```

`hook/build.dart` 按目标 ABI 用 Cargo 的锁文件生成 `libvega_direct`，Flutter 将其打进 APK 或 iOS Frameworks。请在运行 Flutter 的同一终端确认 `cargo --version` 和 `protoc --version` 都可用。Flutter 3.50.4 的原生构建钩子会保留 `PATH`，但会过滤 `PROTOC`；只设置 `PROTOC` 无法完成移动端构建。[打包和签名](../../docs/build.md)。

## 驾驶舱与工作站 · KKPA-598

| 导航 / 快捷键 | 用途 |
| --- | --- |
| 01 驾驶舱 | 三尺、分区盾、推进与供电、任务和个人状态。进近可切换正视舰影和护盾；量子启动、对准、航行直接替换中央仪表。离座或倒地时改看个人、任务、环境与心率样本，不提供舰船操控。 |
| 02 战斗 | 护盾、舰体、威胁、诱饵和噪声场、事件、预设与逐武器状态。前往驾驶舱只切换显示，不执行动作。 |
| 03 工程 | 保留 SDK 的九组原始回路和索引、十组指示灯、六轴阻力与阻尼、开火与失速反馈。选查回路不切换供电。 |
| 04 性能 | 客户端和服务器 FPS、帧时、显存、网络与分片等调试字段，以及本屏接收状态。游戏网络延迟不是设备接收延迟。 |

按 `0` 或点「已固定」恢复跟随。跟随时量子、步行、倒地均在 01 展示，战斗和炮塔可去 02，主菜单可去 04。固定站不被抢走；当前场景不可用时按提示跳转。点告警「查看」按首条告警定位：低血氧、量子抵达或下降过快去 01；诱饵弹余量低去 02；武器系统未供电在驾驶席去 03 选中武器，在炮塔去 02 武器编组。

**分片**：驾驶舱页头和性能页都优先显示当前帧的 `debug.shard_name`，名称缺失或空白时显示 `debug.shard_id`，两者均不可用时显示 `—`，断流清除。悬停或长按页头可查看完整名称或 ID。两个字段均为可选，需开启游戏 Debug Info（sc-5.0.4 `types.proto:684–687`、[官方 Viewer](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules/game-debug.ts#L186-L188)）。`#` 是本屏不同时间样本数。

**供电**：驾驶舱回路按武器、引擎、护盾、量子、雷达、牵引（有明确供电数据才显示）、生命维持、冷却排列。雷达对应 `sensors`。护盾发生器、发射器均已知时合并显示，不一致标「部分供电」，缺一则未知。量子参考 `phase` 及 `qdrv` 指示灯：明确关闭优先，待机、对准、航行、冷却或正常指示为供电，其他情况为未知。当前 sc-5.0.4 没有独立牵引供电字段；不从动作、燃料或健康度推断供电。详见 [types.proto](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto)。

**不再提供黑匣子**：本版没有录制、回放或存档管理入口，不再提供对应接口。更新不会清除旧版已经写入的 `vega.sqlite3`，请按个人隐私数据保管。实时告警、战斗事件和本屏心率样本不等同于航程存档。

## 驾驶舱底部操控台

- 首次连接和自动连接的功能一致，无需额外授权。连接只会订阅遥测并获取可用动作，不会发送游戏操作。
- 在驾驶席，底栏双箭头下显示当前方案。点它在「本船方案」和「通用方案」间切换。每次启动默认本船；切到通用后，换船或切换工作站仍使用通用。切换会取消按住操作并返回第一组，不会发送游戏操作。
- 点最右侧调节键编辑当前方案。按中文名、分类或动作 ID 搜索，依次选 1–8 个动作，点「保存布局」。选满时先取消一项；「清空」只清空本次编辑，可取消。本船按船型保存，兼容旧排序的前八项；通用保存一次即可在本机各船型复用，不覆盖本船。两者只保存动作 ID。当前船型不支持的收藏保留原位并置灰。窄屏点页码循环换组。
- 轻触主键一次。只有支持保持的动作才有右侧独立保持区；按住或聚焦后按住回车 / 空格，满 0.8 秒松开才提交一次。提前松开、切站或失焦取消。读屏激活保持区后须再确认。回执显示在按键上方；编辑、翻页、跟随和告警不触发动作。
- **回执不更新灯光、供电或起落架**，看游戏或下一帧遥测确认。未知 ID 先核对；弹射、紧急离座、自毁、抛弃易爆货物回游戏操作。超时结果未知，禁止自动补发。无动作时核对有效驾驶席、菜单、遥测与游戏的 Game Telemetry Actions。

### 协议依据和复验

以 [sc-5.0.4 服务文档](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/docs/telemetry-service.md#trigger-game-actions)、[api.proto:30–80](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/api.proto#L30-L80) 和 [LICENSE §§4–5](../desktop/src-tauri/sdk-5.0.4/LICENSE#L33-L55) 为准。本地 `api.proto`、`types.proto`、许可与该标签的 Git blob 相同。只面向玩家自己的本地外设，限定所需数据，界面刷新、告警和重连不触发游戏操作。参考 [Viewer 动作页](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/actions/actions.ts) 的动态清单和状态码；保持按协议的 `holdable` 与 `hold_ms`，不是模拟键盘。游戏上限 10 秒、同动作 200 ms 内或保持未结束限频；本应用更严，统一为点按或 800 ms 保持，每台设备各自保持至少 200 ms 间隔和单一在途锁。

SDK 没有独立读取 Actions 开关的 RPC。每次提交都要重新 `ListTriggerableActions`，在等待后再验实时上下文和权限。能列出不等于开关已开启，最终由游戏校验并返回 `TriggerGameAction` 状态或拒绝。本机票据绑定当前清单与会话、800 ms 内单次使用。不同设备不共享限频锁，冲突以游戏回执为准。

## 数据与界面对照

| 同一合成输入 | Windows 宽屏 / 平板横屏 | 平板竖屏 / 手机 | 共同规则 |
| --- | --- | --- | --- |
| 航向 247°、速度 286 m/s、雷达高度 1240 m | 1020 起三栏：左个人状态，中间飞行仪表下方合排推进与供电，右侧追踪任务 | 681–1019 上仪表和状态栏、下双栏；≤680 仪表后依次为推进、供电、任务和个人状态 | 推进依次为氢燃料、量子燃料和加力余量，缺值显示「—」，真实零值显示 0% |
| 供电回路 | 绿色为已供电，红色 × 为未供电，琥珀色半圆为部分供电，灰色 ? 为未知 | 窄屏供电图标另起一行，顺序一致 | 点按、悬停或聚焦后按回车查看名称与状态；点最右侧箭头进入工程页，不发送游戏操作 |
| 进近 / 量子 | 进近看垂速、接地和正视舰影，可切回护盾。启动、对准和航行替换整个中央仪表，保留两翼 | 进近保留左右尺，量子态只显示行星仪表 | 左校准右启动，各自 100%；阶段 4 才显示 SDK ETA 和剩余距离，按千进制在 Km、Mm、Gm 间切换，固定一位小数，舍入到 1000.0 时升至下一单位（上限 Gm） |
| 步行 / 舱外活动 | 左侧个人状态，中间先任务后心率趋势，右侧外部环境与所在区域 | 平板双栏；手机先体征和任务，再看环境、区域与趋势 | 倒地、不可呼吸优先提示。回看历史样本时，个人状态里的心率仍随遥测更新。 |
| 离座、断流、切船 | 不补 0；告警和进近由本机判断 | 当前帧替换；恢复等待新数据 | 同规则，过北最短弧、未知撤尺 |

### 量子启动和读数口径 · KKPA-594

对照 sc-5.0.4 的 [Viewer 量子面板](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules/vehicle-quantum.ts) 和 `types.proto:462–474`。`IDLE` 包括未选目标的启动；在 SCM、隐身下只是待机。座位明确进入量子导航（`operator_mode=8`）也可显示启动，不等校准、目的地或航行。明确关闭、冷却则退出。`quantumActive` 是本机按当前帧做的界面选择，不是新增 SDK 阶段，不复用低盾告警的短时暂停。固定 01 与跟随 01 都保留两翼，其他固定站不被抢走。


字段按 `sc-5.0.4` [types.proto](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/types.proto) 187–257、321–413、463–604、633–701 行，核对 [Viewer 模块](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4/tools/telemetry-viewer/src/dashboard/modules) 和同标签官方 Mock。任务仅按 `tracked_contract.revision` 沿用同版详情；变更等待新详情，取消追踪即清除。未给截止时间时显示「无时限」。生命量按有效 Gauge，辐射率无自造单位。调试帧约 1 Hz，需开启 Game Telemetry Debug Info；缺帧、无服务器或渲染器无报告时用 `—`，零值保留。

**重生后的告警**：收到 `ACTOR_SPAWN` 或 `ACTOR_RESPAWN` 时立即解除此前的倒地或死亡提示，同帧事件按顺序处理。若死亡后未收到这两个事件，VEGA 在游戏内、菜单关闭时，需连续至少 5 秒观察到生命值和血氧均不低于 90%、心率为正且未过量用药，才清除死亡告警。仅步行、舱外活动或死亡后有新入座事件且确认在座时参与判断。缺帧、体征不满足条件或再次倒地、死亡会重新计时。

原地救起仍按较宽松的 1 秒体征规则判断。体征推断只改变显示，步行页会短暂提示「恢复行动能力（推断）」。这不等于游戏确认重生，不解锁操控。

- Rust 核心不依赖窗口采样。低盾连续两帧低于 20% 才触发，25% 解除；NAV、座位量子导航、对准或航行暂停低盾告警，连续场景短暂缺阶段最多保留暂停 1 秒，不压制导弹、受击、接近。相同告警 8 秒内不重复产生播报事件。没有游戏动作订阅这些事件。
- `notices` 包含当前告警与防御事件。高频样本可合并，事件队列有界，丢失时标记缺口。每屏仅在内存保留本场景最近 24 条事件、至多 60 个心率样本。
- 设置中分别开启本屏中文语音、支持设备的开火/失速振动（默认关闭）。仅选 Windows 本机普通话 SAPI、Android 已安装非网络中文语音、iOS 已安装的 Apple 普通话语音；无可用输出保留文字。只播仍有效的最高优先级新告警，解除/失联/隐藏即取消。振动取反馈较强者上穿 0.15 的边沿，最长 160 ms；iOS 在支持触感的设备上改为一次强度对应的轻触反馈，不是操控回执。

## 回归（不连接真实游戏）

在 `apps/cockpit` 准备好资源后执行。`core/tests/direct.rs` 使用官方 `sc-telemetry-mock` 和合成口令，经 FFI 校验自动连接零动作、一次点击一次提交、拒绝过期票据和凭据失效。`link_test.dart` 使用模拟安全存储，覆盖首帧后保存、自动恢复、前后台、主动忘记与错误地址；最后一项按下列二进制条件执行。

```sh
cargo test --locked --manifest-path core/Cargo.toml
cargo clippy --locked --manifest-path core/Cargo.toml --all-targets -- -D warnings
cargo test --locked --manifest-path ../desktop/src-tauri/Cargo.toml
flutter analyze --no-pub
# 验证 Windows 共用的管道路径
cargo build --locked --manifest-path ../desktop/src-tauri/Cargo.toml --example desktop_fixture --bin vega-host
flutter test --no-pub
# macOS: 让 Flutter 测试进程直接加载同源 FFI 库，模拟冷启动并验证手动按键
cargo build --locked --manifest-path core/Cargo.toml --lib --example game_fixture
VEGA_DIRECT_TEST=1 flutter test --no-pub test/link_test.dart
```

以上只使用回环和合成帧。真机另验本地网络权限、重启后系统凭据读取、游戏不可达、口令轮换、后台恢复和多台设备各自断开。不要提供口令、真实遥测或本地配置作为调试材料。
