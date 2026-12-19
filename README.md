# VEGA 2.0 · 星际公民智能辅助座舱

面向《星际公民》的非官方中文座舱与 Stream Deck 工具。本项目独立开发，不隶属于 RSI、Cloud Imperium Games 或 Elgato，也未获其背书或支持。

**当前阶段：两套现有工具的代码基线，尚未接通游戏或实现两端联动。** 网页内的告警、库存、控制和统计均来自本地合成数据。仓库不包含游戏凭据、真实遥测、官方插件或游戏素材。

## 离线体验

用现代桌面浏览器直接打开 [`apps/desktop/web/index.html`](apps/desktop/web/index.html) 的本地副本。选择「来袭演练」查看导弹告警；手动点击一个对抗措施可观察模拟库存、航行统计和日志的变化。告警不会触发游戏操作。刷新页面会重置本次演练。

- [`apps/desktop/`](apps/desktop/)：VEGA 0.1.0。单页响应式 UI、Tauri 2 桌面和移动端共用入口、模型测试。Windows x64 完成原型验证；Android 与 iOS 尚未完成原生打包和真机测试。移动端和桌面端不共享实时会话。
- [`integrations/stream-deck/`](integrations/stream-deck/)：MK2 中文黄版 v1.1，15 键配置与图标生成器，含 29 个菜单模板和 175 个动作定义。**不是官方插件本体**，需另行安装兼容的 StarDeck。定义数量不代表当前游戏场景允许的动作数量。详见[使用说明](integrations/stream-deck/README.md)。

## 校验与构建

以下命令从仓库根目录执行。网页无需安装依赖，模型测试使用 Node.js，Windows 原生构建需 Rust MSVC 和 [Tauri 2 环境](https://v2.tauri.app/start/prerequisites/)。

```sh
node --test apps/desktop/flight.test.cjs
cargo check --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
cargo build --release --locked --manifest-path apps/desktop/src-tauri/Cargo.toml
```

## 集成边界

后续以目标游戏构建对应的[官方 SDK](https://github.com/cig-oss/starcitizen-sdk) 和[开发者条款](https://github.com/cig-oss/starcitizen-sdk/blob/sc-5.0.4/LICENSE)为准。显示和告警可以随遥测更新，游戏操作必须由玩家明确发起，遵守可用动作列表、开关、限频和回执。默认使用模拟源，不在仓库提交玩家配置、凭据、实机记录或生成的配置包。

随生成器提供的 Geist Mono Bold 字体版权归 The Geist Project Authors 所有，遵循 [SIL Open Font License 1.1](integrations/stream-deck/fonts/GeistMono-OFL.txt)。该许可仅适用于字体，不是整个仓库的许可。
