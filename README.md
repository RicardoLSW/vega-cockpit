# VEGA 3.0 · 星际公民多屏座舱

Windows 只连接一次游戏，副屏各看各的。你可以在电脑上看飞行仪表，让平板固定显示护盾，在浏览器里看量子航行倒计时。

**[下载安装包与 SHA256SUMS](https://github.com/RicardoLSW/vega-cockpit/releases) · [3.0.1 更新说明](releases/v3.0.1.md) · [源码版工作站与配对指南](apps/cockpit/README.md)**

在 **v3.0.1** 的 Assets 中下载安装包和 `SHA256SUMS`，不要下载 Source code。若尚未列出该版本，请等待正式发布。下图为已发布版本的 Flutter 合成预览，不是真实游戏遥测或设备实拍。

## Windows · 主机

运行 `VEGA-3.0.1-Windows-x64-Setup.exe`，或解压便携版后运行 `cockpit.exe`。需 [Visual C++ x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)，Windows 程序未签名。升级时先退出旧主机。

在游戏中开启 **Game Telemetry**，保持 **Local Only**。仅在同机 VEGA 输入遥测口令（不是 RSI 密码），默认端口 `2942`。要连接副屏时，在「我的设备」选择自己的可信私网并开启共享。收至托盘后，副屏仍能更新。

![Windows 综合驾驶舱：两侧显示燃料、供电和任务，中间显示速度、方向、高度与四面护盾](docs/images/windows.webp)

| Android · 手机与平板 | Web · 浏览器副屏 |
| --- | --- |
| ![平板战斗站，显示护盾分区、对抗措施余量和武器编组](docs/images/tablet.webp) | ![浏览器中的量子航行仪表，显示目的地、剩余距离和倒计时](docs/images/web.webp) |
| 安装 `VEGA-3.0.1-Android.apk`。新版首次连接直接导入电脑导出的 `.cer` 连接文件，或粘贴「复制连接信息」的内容。无需手输地址、邀请码或安装系统证书。 | 无需另装应用。在已信任主机证书的浏览器打开电脑显示的 HTTPS 地址加 `/v3/`。不要跳过证书警告。旧版 `/` 仍为只读。 |

**新版主机与副屏须配套更新**。首次连接核对双方显示的六位数字，在电脑点一次「确认配对」。默认勾选「记住本屏」，下次打开应用或刷新同一浏览器页面自动重连。电脑须已主动连接游戏并开启共享，随时可在「我的设备」移除并忘记。iPhone / iPad 可用网页，也可[自行构建原生端](apps/cockpit/README.md#iphone--ipad--kkpa-591)，本版不提供 IPA。

**当前源码（尚未发布）**：导航精简为驾驶舱、战斗、工程、性能。量子、任务、生命信息在驾驶舱内显示；底部可按船型自选 1–8 个手动动作。服务器名称需游戏提供分片名。已移除黑匣子，不自动删除旧版存档。详见[驾驶舱与工作站](apps/cockpit/README.md#驾驶舱与工作站--kkpa-598)。

**配对与隐私**：默认不共享，仅配对自己的可信外设。确认后可查看身份、犯罪等级、余额和分片。操控须本人主动发起；断流清除过期读数并锁定操控。Windows 可忘记已保存的口令。已发布版本的功能与隐私范围请查阅对应标签的说明。

## 版本与更新

**从 v3.0.0 升级需手动安装**。旧版没有更新器。请先退出旧主机，按上方说明更新 Windows 和 Android，刷新网页副屏并重新配对。

v3.0.1 可在连接页或设置标题旁打开「版本与更新」。进入页面只读取本机版本；主动检查时才访问 GitHub 最新正式版，不发送遥测、口令或配对信息。**本版只能检查版本**：未内置独立更新验签公钥，不能仅凭同页的 `SHA256SUMS` 在应用内安装更新。详见[签名与验证](docs/build.md#更新信任链)。

启用签名后，Windows x64 的「检查并更新」或「更新并重启 VEGA」只授权本次操作。下载和校验可取消。告警或会话变化会阻止安装，请处理后主动重试。安装会断开遥测和副屏，只重启 VEGA；成功后手动连接并重新开启共享。Android 由系统确认安装；iOS 自建端使用对应源码；Web 随主机更新，刷新重连即可。

## 从源码打包

使用 Flutter 3.50.4、GitHub CLI。在 `apps/cockpit` 执行，按需选择目标：

```sh
flutter pub get --enforce-lockfile
dart run tool/assets.dart
flutter build web --release --no-web-resources-cdn --base-href /v3/  # Windows 打包前必做
flutter build windows --release   # Windows x64，含 Rust 主机和网页
flutter build apk --release       # Android，未签名，安装前须用 apksigner 签名
```

Windows 还需要 VS 2022 C++、CMake、Rust MSVC 与 protoc；Android 需要 JDK、SDK 36 和 NDK。制作安装器、Android 审批签名与可选的「同时发布 Release」见[发布流程](docs/build.md)。[旧版手册](docs/legacy.md) · [可选 Stream Deck MK2](integrations/stream-deck/README.md)

非官方免费项目，与 RSI、Cloud Imperium Games 和 Elgato 无隶属关系，未获其背书或支持。基于 [SDK sc-5.0.4 与许可](apps/desktop/src-tauri/sdk-5.0.4/LICENSE)，读数受版本、场景及座位限制。[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)请只描述问题，不要附口令、配对信息、真实帧或记录库。
