# VEGA 3.x · 构建与发布

[主线构建](../.github/workflows/windows.yml)不接触签名密钥。[Android 签名](../.github/workflows/android-sign.yml)独立手动触发，须通过 `android-release` 环境审批。**默认仅签名；勾选「同时发布 Release」并审批，才会公开发布。** Windows 成品和 Android 待签包必须来自同一次成功主线构建。开发调试见[客户端手册](../apps/cockpit/README.md)。

## 首选：Actions 审批后签名

1. 在仓库 **Settings → Environments → android-release** 只允许 `main` 分支，设置 Required reviewers，关闭管理员绕过。只有自己审批时，勿勾选 Prevent self-review。环境 Secrets 为 `ANDROID_RELEASE_P12_BASE64`（单密钥 PKCS#12 的 Base64）、`ANDROID_RELEASE_PASSWORD`（库和密钥用同一密码）；环境 Variable `ANDROID_RELEASE_CERT_SHA256` 是独立核对的正式证书公开 SHA-256 指纹。仅用于这个受保护的环境，勿放入仓库、命令行、日志或工单。保留原密钥的离线备份，以便覆盖升级。
2. 在 [Actions → 主线构建](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml) 找到成功、含 `Android-UNSIGNED.apk` 的 `main` 构建，复制 URL 的 `runs/` 后面的数字，即 **构建 Run ID**。不要用 PR、分支构建、失败记录或签名任务自身的 ID。
3. 打开 [Actions → VEGA · Android 签名（需审批）](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/android-sign.yml)，点 **Run workflow**，选择 `main`，填入 `build_run_id`。要正式发布时勾选 **同时发布 Release**（`publish_release`），只想拿签名 APK 则保持默认不勾选。仅成功的 `main` 推送构建能正式发布，手动草稿构建不能升级为正式版。
4. 在 `inspect` 摘要核对发布选择、版本、原构建提交和 APK 摘要，再点 **Review deployments → android-release → Approve and deploy**。**一次审批放行本次所选操作，勾选发布时不会再弹确认。** 选错请拒绝，重新触发。签名后验证证书、包名、版本码和 APK 内容；只有签名步骤临时还原密钥库，退出即清理。
5. **仅签名**：在签名运行的 Artifacts 下载 `VEGA-<版本>-Android.apk` 和最终 `SHA256SUMS`，Windows 成品仍在原构建运行中，保留 14 天。不创建标签和 Release。若需本机发布，可使用下文第 4 步，指定下载的签名 APK 和原构建 Run ID。
6. **同时发布**：独立的 `publish` 任务不接触签名密钥。只有它获得 `contents: write`，会核对审批记录、签名产物来源和全部文件摘要，使用**原构建提交**创建 `vX.Y.Z` 并设为 [Latest](https://github.com/RicardoLSW/vega-cockpit/releases/latest)。Release 含中文更新与安装说明，Assets 包含 Windows 安装器、便携 ZIP、MK2 ZIP、已签名 APK 和最终 `SHA256SUMS`，不含未签名 APK。缺件、过期、同版或更高版已发布、同名草稿或标签均停止，不覆盖已有版本。

## 主线构建和可选的本机离线签名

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

`verify` 不写 GitHub。原构建运行的 `SHA256SUMS` 只对应 Windows 和 MK2；签名运行的同名清单才包含签名 APK。待签 APK 单独用 Actions 的 SHA-256 摘要校验。`publish` 重新核对证书、包名、版本码、逐项 APK 内容、同次构建的 Windows 安装器、便携 ZIP、MK2 ZIP、更新说明与摘要，在本机生成含签名 APK 的最终 `SHA256SUMS`，再复核主线和已有标签。缺件、错签、旧版本或已有同版均停止，不覆盖。手动草稿运行只能用 `draft` 代替 `publish`；生成的 Release 草稿不会自动公开。

## 更新信任链

**未配置时只能比较版本，不能安装。** 更新验签与 APK 平台签名、Windows Authenticode 是不同机制。现有发布流程不会创建更新私钥或自动附加签名。首次启用须由维护者在受控离线环境保管独立 Ed25519 密钥，另行审核公钥和引导安装包，不能从待更新的 GitHub Release 取公钥。不要把私钥、密码或真实会话信息放入仓库、参数、日志或工单。

1. 将独立核对的 **32 字节原始公钥的标准 Base64** 固定在 `apps/cockpit/lib/update/release.dart` 的 `releaseKey`（正式构建将其作为 `String.fromEnvironment` 的 `defaultValue` 经评审提交；本机验证可在 Flutter 构建时传 `--dart-define=VEGA_UPDATE_PUBLIC_KEY=…`）。引导版与目标版必须保持同一信任根。没有信任根的旧版本须手动安装受信任引导版。更换信任根也要重新引导。
2. 核实审批构建、正式 APK 签名和**最终** `SHA256SUMS` 的四项摘要；勿签未经独立核验的下载清单。对原始文件字节做 Ed25519 分离签名，不改换行、无 BOM、不再编码。授权发布时，在同一 `vX.Y.Z` Release 附加 64 字节的 `SHA256SUMS.sig`。可在离线环境用 OpenSSL 3+ 验证（`update-public.pem` 是独立保存的同一公钥的 PEM）：

   ```sh
   openssl pkeyutl -verify -pubin -inkey update-public.pem -rawin -in SHA256SUMS -sigfile SHA256SUMS.sig
   ```

3. 安装版和便携版标记由打包器分别写入。二者只替换本目录内的运行时，使用同一份经签名清单认证的 `VEGA-X.Y.Z-Windows-x64.zip`，不启动 Setup、不改 Inno 卸载记录或安装方式。安装列表中的版本号可能仍为最初 Setup 的版本，请以应用内版本为准。不要在 `data/` 运行时目录存放个人文件。Android 使用清单中对应版本的签名 APK，并核对本机应用签名和递增版本码。
4. 在 Windows x64 隔离环境用相邻版本分别验证安装版、便携版：校验期间取消，告警中重试，模拟下载中断、签名或摘要错误、空间不足、无写权限、目标主机启动失败和旧版无法启动。独立更新进程由已验证包中的 `cockpit.exe` 以更新模式启动，不运行采集；旧版退出后才切换文件。新版 Flutter 与 Rust 主机版本一致且界面就绪才确认。恢复未证实时保留 `.vega-update-*/previous` 供修复，勿覆盖用户数据目录。用模拟源检查更新启动过程不会自动发送操作，再验证 Android 的拒绝、接受和重新打开。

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
# 将 protoc.exe 所在目录加入 PATH；Flutter 原生构建钩子不会继承 PROTOC
protoc --version
# 为嵌入的直连核心安装交叉编译目标
rustup target add armv7-linux-androideabi aarch64-linux-android x86_64-linux-android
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

`build` 检查 Rust 后，由 Flutter Windows 的 CMake 构建 `vega-host.exe`。同一份运行目录生成当前用户安装器和便携 ZIP；MK2 配置独立打包。不要单独复制 `cockpit.exe`。

上一步生成的是未签名 APK，不能直接安装。用 `apksigner` 在本机交互输入密码；`VEGA_KEYSTORE` 指向仓库外的单密钥 PKCS#12 文件。用 `keytool -list -v -keystore $env:VEGA_KEYSTORE -storetype PKCS12` 在本机核对正式证书，将其公开的 SHA-256 指纹设为 `ANDROID_RELEASE_CERT_SHA256` 环境变量（允许冒号）。不要把密码写进命令、仓库、日志或工单。

```powershell
$signer = "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat"
& $signer sign --ks $env:VEGA_KEYSTORE --ks-type PKCS12 --out .venv/signed.apk apps/cockpit/build/app/outputs/flutter-apk/app-release.apk
& $signer verify --print-certs .venv/signed.apk
& $py -I -X utf8 scripts/release.py add-apk --inputs .venv/signed.apk --out dist
Get-Content dist/SHA256SUMS
Get-FileHash -Algorithm SHA256 dist/*.exe,dist/*.zip,dist/*.apk
```
