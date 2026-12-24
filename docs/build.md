# VEGA 3.x · 构建与发布

[工作流](../.github/workflows/windows.yml)只读构建，**不保管密钥、不签名、不发布**。正式版只使用同一次成功主线构建的 Windows 成品和 Android 待签包，不能用分支或本地重新编译的 APK 代替。开发调试见[客户端手册](../apps/cockpit/README.md)。

## 正式版：本机离线签名

1. 同步 `apps/desktop/src-tauri/` 的 `Cargo.toml`、`Cargo.lock`、`tauri.conf.json` 与 `apps/cockpit/pubspec.yaml` 的 `X.Y.Z`，递增 `+` 后的版本码，更新首页和 `releases/vX.Y.Z.md`（每行一条 `- ` 开头的更新）。人工合并后，`main` 正常升版推送会准备正式版待签文件。若上一次主线推送构建失败，下一次同版本正常推送可为尚未发布的版本补齐待签材料；请使用**修复后成功的 Run ID**，不要重跑旧代码。PR 仅用临时样本试编译安装模板，不上传成品；在 `main` 手动勾选 `create_draft` 只准备草稿材料。Actions 产物保留 14 天，`UNSIGNED` 不是安装成品。
2. 在与待发布版本一致的检出目录，准备 Python 3.13、已登录的 GitHub CLI、JDK 17+ 和 Android Build Tools 36.0.0。从[构建记录](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml)复制成功运行 URL 中 `runs/` 后的数字。以下以 macOS / Linux 为例，`RUN_ID` 为该数字，`ANDROID_HOME` 为本机 Android SDK 目录。Windows PowerShell 使用 `$env:RUN_ID`、`$env:ANDROID_HOME` 及 `apksigner.bat`。

```sh
python3.13 -I scripts/publish.py prepare --run "$RUN_ID" --out dist/to-sign
```

3. `prepare` 检查工作流、主线提交、版本和 GitHub 产物摘要，输出唯一待签 APK 的路径。用新目录，不能覆盖旧文件。**下面一步可以完全断网**；也可仅将待签 APK 带到离线机器。设置 `UNSIGNED_APK` 为上一步输出路径，`VEGA_KEYSTORE` 为仓库外的专用 PKCS#12 路径。已有正式密钥必须复用。仅在第一次发布且没有密钥时执行生成命令，并安全备份。密码只在工具交互提示中输入，不传给脚本、不进命令行或仓库。

```sh
# 只在首次创建时运行，不要为每次更新换密钥
keytool -genkeypair -alias vega -keyalg RSA -keysize 3072 -validity 10000 -storetype PKCS12 -keystore "$VEGA_KEYSTORE" -dname "CN=VEGA"
# 核对并留存证书的公开 SHA-256 指纹
keytool -list -v -keystore "$VEGA_KEYSTORE" -storetype PKCS12
"$ANDROID_HOME/build-tools/36.0.0/apksigner" sign --ks "$VEGA_KEYSTORE" --ks-type PKCS12 --out signed.apk "$UNSIGNED_APK"
```

4. 只带回 `signed.apk`。在联网发布机把**独立留存的正式证书**公开指纹设为 `ANDROID_RELEASE_CERT_SHA256` 环境变量（可含冒号），不要从待验文件反推信任。先验签，无误再发布：

```sh
python3.13 -I scripts/publish.py verify --run "$RUN_ID" --apk signed.apk
# 以下命令会公开正式版并创建标签，仅在确认发布时运行
python3.13 -I scripts/publish.py publish --run "$RUN_ID" --apk signed.apk
```

`verify` 不写 GitHub。Actions 中的 `SHA256SUMS` 只对应 Windows 和 MK2，待签 APK 单独用 Actions 的 SHA-256 摘要校验。`publish` 重新核对证书、包名、版本码、逐项 APK 内容、同次构建的 Windows 安装器、便携 ZIP、MK2 ZIP、更新说明与摘要，在本机生成含签名 APK 的最终 `SHA256SUMS`，再复核主线和已有标签。缺件、错签、旧版本或已有同版均停止，不覆盖。手动草稿运行只能用 `draft` 代替 `publish`；生成的 Release 草稿不会自动公开。

## 本机打包（仅用于本地验证）

从干净的 Windows x64 检出目录开始。生产入口为 `lib/main.dart`，不要打包 `tool/preview.dart` 或测试入口。

- Flutter 3.50.4（Dart 3.14.4）、可用的 GitHub CLI、Python 3.13、Node 24。
- Windows：Visual Studio 2022「使用 C++ 的桌面开发」、CMake、Rust 1.97.1 MSVC（rustfmt、Clippy）、Inno Setup 6.3+。启用 Flutter 桌面插件所需的符号链接权限。脚本校验并使用固定的 protoc、StarDeck 模板与字体。
- Android：JDK 17 或兼容版本、`ANDROID_HOME` 指向授权的 SDK，安装平台 36、Build Tools 36.0.0、NDK 28.2.13676358。使用专用、已备份的正式签名密钥。**不能用调试密钥或每次重建密钥**，否则无法直接覆盖升级。

在仓库根目录用 PowerShell 运行，每步成功后再继续。`fetch` 的目标及 `dist` 必须是新目录。

```powershell
python -I -m venv .venv
$py = (Resolve-Path .venv\Scripts\python.exe).Path
& $py -I -m pip install --only-binary=:all: --no-deps -r integrations/stream-deck/requirements.txt
node --test (Get-ChildItem apps/desktop/*.test.cjs).FullName
& $py -I -X utf8 packages/action-catalog/vega_catalog.py
& $py -I -X utf8 -m unittest discover -s packages/action-catalog
& $py -I -X utf8 -m unittest discover -s scripts
Push-Location apps/cockpit
flutter pub get --enforce-lockfile
dart run tool/assets.dart
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --no-pub --target lib/main.dart
Pop-Location
& $py -I -X utf8 scripts/release.py fetch --inputs .venv/inputs
& $py -I -X utf8 scripts/release.py build --inputs .venv/inputs --out dist
```

`build` 检查 Rust 后，先生成 `/v3/` 离线网页，再由 Flutter Windows 的 CMake 构建 `vega-host.exe`。同一份运行目录生成当前用户安装器和便携 ZIP；MK2 配置独立打包。不要单独复制 `cockpit.exe`。

上一步生成的是未签名 APK，不能直接安装。用 `apksigner` 在本机交互输入密码；`VEGA_KEYSTORE` 指向仓库外的单密钥 PKCS#12 文件。用 `keytool -list -v -keystore $env:VEGA_KEYSTORE -storetype PKCS12` 在本机核对正式证书，将其公开的 SHA-256 指纹设为 `ANDROID_RELEASE_CERT_SHA256` 环境变量（允许冒号）。不要把密码写进命令、仓库、日志或工单。

```powershell
$signer = "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat"
& $signer sign --ks $env:VEGA_KEYSTORE --ks-type PKCS12 --out .venv/signed.apk apps/cockpit/build/app/outputs/flutter-apk/app-release.apk
& $signer verify --print-certs .venv/signed.apk
& $py -I -X utf8 scripts/release.py add-apk --inputs .venv/signed.apk --out dist
Get-Content dist/SHA256SUMS
Get-FileHash -Algorithm SHA256 dist/*.exe,dist/*.zip,dist/*.apk
```
