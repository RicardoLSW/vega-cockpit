# VEGA 3.x · 构建与发布

从干净的 Windows x64 检出目录开始。正式入口为 `lib/main.dart`，不要把 `tool/preview.dart` 或测试用例打入安装包。仅开发调试见[客户端手册](../apps/cockpit/README.md)。

## 本机打包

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

## GitHub Release

1. 同步 `apps/desktop/src-tauri/` 的 `Cargo.toml`、`Cargo.lock`、`tauri.conf.json` 和 `apps/cockpit/pubspec.yaml` 的 `X.Y.Z`；递增 `+` 后的 Android 版本码。新增 `releases/vX.Y.Z.md`，每行一条 `- ` 开头的用户可见变更。更新首页的文件名。
2. 仅在已批准托管签名的仓库中，由维护者预先配置 Actions 的 `ANDROID_RELEASE_P12_BASE64`（加密 PKCS#12 单密钥库的 Base64）与 `ANDROID_RELEASE_PASSWORD`（库与密钥使用同一密码）两项 Secrets，并在 Actions Variables 设置 `ANDROID_RELEASE_CERT_SHA256`（独立核对的正式证书公开指纹）。不要使用游戏口令。PR 不打包、不给签名材料。未配置签名时不发布，也不改用 debug 包。
3. [工作流](../.github/workflows/windows.yml)仅在 `main` 正常推送且版本提高时正式发布。手动构建不会公开发布；在 `main` 勾选 `create_draft` 可准备草稿。普通构建验证 APK 编译但不上传未签名包。成品在 Actions 保留 14 天。
4. 发布前检查 Windows 安装器、便携 ZIP、MK2 ZIP、已签名 APK 及 `SHA256SUMS` 五份产物。独立发布任务重新计算哈希、核对主线和目标提交；缺文件、校验失败、同名草稿或孤立标签均不覆盖。正式版需在 Releases 中逐一核对附件，不能以 PR 检查通过代替安装验收。
