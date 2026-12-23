# VEGA 3.0 · 连接与 01 综合驾驶舱（KKPA-587）

仅本人本地使用的非官方显示端，不属于 RSI 或 CIG，未获其背书。此阶段只读，不分发或部署。原有 [Windows 客户端、只读网页、Stream Deck、支持与隐私说明](../../README.md) 继续适用。保留游戏 **Local Only**，不将游戏接口或口令提供给移动端。仅同一用户可信设备使用；支持或删除问题请在工作区私下联系维护人，不附真实数据或凭据。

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

不要只复制 `cockpit.exe`。Windows 主程序通过私有标准管道启动一个 `vega-host.exe`，无管理端口；两个 Windows 入口以同一用户的 `session.lock` 文件锁互斥连接，锁中不写数据。沿用主机 DPAPI 口令库，勾选后只在验证首帧成功时保存，忘记不会主动断开当前连接；启动恢复只读，不自动开启共享。前台只取快照。Windows 最小化或 × 首次收起前提示去向，可取消；确认后两者都收至托盘，原 Rust `Host` 继续采集、派生和推送。托盘不可用时保留任务栏入口。点托盘恢复，右键「已连接设备」直接进入设备列表，可逐台断开，不影响其他设备。停止全部共享和彻底退出分开，退出或父进程关闭管道即回收。此 Flutter 入口未接入存档管理，请用旧版执行记录任务。

## 用官方 Mock 验收，不开放实际局域网

1. `cargo build --locked --manifest-path ../desktop/src-tauri/Cargo.toml --example desktop_fixture --bin vega-host`。在 Windows 终端启动 `..\desktop\src-tauri\target\debug\examples\desktop_fixture.exe`，输入临时合成串，记下随机端口，再输入 `background`。只使用本次合成串，绝不输入实际口令。
2. 另一 PowerShell 先设 `$env:VEGA_DISABLE_SAVED_LINK='1'`，再执行 `flutter run -d windows`。填上述端口和合成串。选 01 固定，按 0 恢复跟随；1–9 或触控切站。模拟速度约每秒增 1 m/s，约每 20 秒有导弹告警。切站或固定不影响告警。
3. Windows 设置选择「仅本机自检」，明确确认再开启共享。**新版网页**为显示的 HTTPS 地址加 `/v3/`，旧版仍为 `/`。浏览器必须已信任对应的证书链；不要跳过错误。自检根为临时证书，不建议为测试改变系统信任，优先用下方临时信任库的自动化测试。Android 模拟器可用 `adb reverse tcp:端口 tcp:端口` 将同一回环端口映射到 PC，测试后 `adb reverse --remove tcp:端口`，不需要真实私网。
4. Android 输入主机地址、选 PC 导出的 `.cer`，核对完整 SHA-256 后再提交 8 位邀请码。应用只在内存中信任该根，不修改系统信任；浏览器由系统验证。比对双方 6 位码，仅 Windows 可确认、拒绝或单独断开。每台设备用新邀请；刷新网页或重启客户端后若需重新配对，先在电脑断开旧设备。导出证书用完可删除。真实设备需本人另行选择可信私网网卡并确认，TCP 39421 仅同子网，非默认路径。
5. 最小化、× 收起至少 60 秒，平板固定 01、另一屏跟随；多次还原检查读数持续、无二次配对。Mock 输入 `counts` 应为一次流、零动作。逐台断开，再停共享或退出，检查授权端清屏，重启不恢复共享。Mock 输入 `quit`。Windows 通知区、DPAPI、Android 文件选择和实际网络需在目标设备另验。

### R5 交互复验（正式入口，不用预览脚本）

重新编译上述 `desktop_fixture` 与 `vega-host`。第 1 步用 `r5` 代替 `background`，在连接前输入。每段 2 秒，循环顺序为飞行 → 校准 99.67% / 启动 100% → 校准无效 → 双满 → 航行 → 冷却 → 近地快速下降 → 步行 → 炮塔 → 主菜单。只让主机产生告警；切到 03 固定，核对横幅的 24 m、−6.2 m/s 和减小下降率提示。固定 01 验证离座和炮塔空态；只有点击「查看当前场景」才改选 06 或 02。

在 macOS/Linux 执行 `flutter test --dart-define=VEGA_R5_PROOF=true test/paired_screen_test.dart`，用真实 Rust 主机和官方 Mock 通过回环 TLS 核对并批准测试平板，由正式 `MainApp` 渲染，截图仅写入忽略的 `build/p1-evidence/`。`tray_test.dart` 替换窗口、托盘及本机管道，验证首次取消、再次确认、恢复、直达设备、单台断开和无图标回退。两种测试都不等于 Windows 通知区或移动真机实测。

## 数据与界面对照

以 [sc-5.0.4](https://github.com/cig-oss/starcitizen-sdk/tree/sc-5.0.4) 的 `6142464d`、[本地 API 和类型](../desktop/src-tauri/sdk-5.0.4/sc/game/telemetry/v1/)、[许可 §§4–5](../desktop/src-tauri/sdk-5.0.4/LICENSE) 为准。沿用 `session.rs` 和既有 LAN 白名单，不改 schema 或采样。V3 先 GET `/api/v3/protocol`，随后请求显式带版本 3；同源 POST `pair`、SSE `live` 和 POST `leave`。`__Host-vega3` 与旧票据在服务端分开核对，均无游戏操作权限。授权仅在本次共享有效，告警不触发动作。不持久化移动端数据；远端不发玩家、余额、犯罪等级、历史、口令和动作列表。离座清舰船，失联、断开或撤销清屏；新流不重放旧值。

| 同一合成输入 | Windows 宽屏 / 平板横屏 | 平板竖屏 / 手机 | 新网页 |
| --- | --- | --- | --- |
| 航向 247°、速度 286 m/s、雷达高度 1240 m | 1020 起三栏：左推进供电、中三尺和分区盾、右任务和个人 | 681–1019 上仪表、下双栏；≤680 仪表后先个人，底部两行导航 | 同宽度复用同一组件；远端隐私项标「未共享」 |
| 进近 / 量子 | 进近看垂速、接地和正视舰影，可切回护盾。对准和航行替换整个中央仪表，保留两翼 | 进近保留左右尺，量子态只显示行星仪表 | 左校准右启动，各自 100%；阶段 4 才显示 SDK ETA 和由帧时间推算的本地抵达时间 |
| 离座、断流、撤销 | 不补 0；告警和进近由主机判断 | 当前帧替换；恢复等待新数据 | 同规则，过北最短弧、未知撤尺 |

跟随模式中，量子阶段在 01 内换表，点量子标题或导航可固定 04；进近时可在护盾和正视舰影间切换。右下调节键按点击顺序选择本屏 1–8 项状态，只在本次运行生效，不发动作。页头 `#` 统计本屏不同时间样本，非 SDK 序号或 FPS。设置内可选完整动效、仅仪表或关闭动效；系统减动效优先。星空为装饰，不表示姿态或位置。截止倒计时为任务时间减帧时间的推算，生命等为 Gauge 比值，供电不是健康度。九站入口相同，02–06、08 本期仅复用实时摘要；07 仅状态、09 仅说明，完整功能分别由 KKPA-588/589/590 实现。R5 的操控确认不在本次授权内，不承诺已可操控。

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

先构建上方两个 debug 二进制。`link_test.dart` 在隔离 HOME 的 Unix 机上启动这两个进程，以官方 Mock + 回环 HTTPS 验证未信任失败、双端审批、隐私过滤、暂停读取、单流恢复、撤销及释放；Windows 或缺二进制时明确跳过该项。`cockpit_test.dart` 和 `journey_test.dart` 验证零与缺失、换船、断流、权限文案、设置与多尺寸。旧版命令见根 README。上述均不替代真实 Windows/Android 验收。
