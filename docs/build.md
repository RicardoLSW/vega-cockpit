# VEGA 3.x · 构建与发布

[主线构建](../.github/workflows/windows.yml)不接触签名密钥。[Android 签名](../.github/workflows/android-sign.yml)独立手动触发，须通过 `android-release` 环境审批。**默认仅签名；勾选「同时发布 Release」并审批，才会公开发布。** Windows 成品和 Android 待签包必须来自同一次成功主线构建。开发调试见[客户端手册](../apps/cockpit/README.md)。

正式主线构建把同一个**更新验签公钥**编入 Windows 和 Android 客户端，并随构建交接产物 `UPDATE-PUBLIC-KEY.json` 绑定到审批与签名。正式发版**禁止无公钥或无签名降级**：未配置公钥的 `main` 构建会失败；没有 `SHA256SUMS.sig` 不会创建 Release。PR 构建保持无公钥，不发布。公钥和私钥的生成、配置见下文「更新签名密钥（Ed25519）」。

## 首选：Actions 审批后签名

1. 在仓库 **Settings → Environments → android-release** 只允许 `main` 分支，设置 Required reviewers，关闭管理员绕过。只有自己审批时，勿勾选 Prevent self-review。环境 Secrets 为 `ANDROID_RELEASE_P12_BASE64`（单密钥 PKCS#12 的 Base64）、`ANDROID_RELEASE_PASSWORD`（库和密钥用同一密码）、`VEGA_UPDATE_PRIVATE_KEY_BASE64`（更新私钥，PKCS#8 DER Ed25519 的标准 Base64，**绝不复用 APK 密钥**）；环境 Variable `ANDROID_RELEASE_CERT_SHA256` 是独立核对的正式证书公开 SHA-256 指纹。仓库 Variable `VEGA_UPDATE_PUBLIC_KEY`（**非机密**，32 字节 raw Ed25519 公钥的标准 Base64）供主线构建与签名审批共同核对，见下文「更新签名密钥（Ed25519）」。这些值仅用于受保护环境，勿放入仓库、命令行、日志或工单。保留原密钥的离线备份，以便覆盖升级。
2. 在 [Actions → 主线构建](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml) 找到成功、含 `Android-UNSIGNED.apk` 与 `UPDATE-PUBLIC-KEY.json` 的 `main` 构建，复制 URL 的 `runs/` 后面的数字，即 **构建 Run ID**。不要用 PR、分支构建、失败记录或签名任务自身的 ID。
3. 打开 [Actions → VEGA · Android 签名（需审批）](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/android-sign.yml)，点 **Run workflow**，选择 `main`，填入 `build_run_id`。要正式发布时勾选 **同时发布 Release**（`publish_release`），只想拿签名 APK 则保持默认不勾选。仅成功的 `main` 推送构建能正式发布，手动草稿构建不能升级为正式版。
4. 在 `inspect` 摘要核对发布选择、版本、原构建提交、APK 摘要，以及**更新公钥及其 SHA-256 指纹**，再点 **Review deployments → android-release → Approve and deploy**。审批快照绑定构建产物 ID/摘要（含 `UPDATE-PUBLIC-KEY.json`）与审批时的 `VEGA_UPDATE_PUBLIC_KEY`，签名前会再次核对。**一次审批放行本次所选操作，勾选发布时不会再弹确认。** 选错请拒绝，重新触发。签名后验证证书、包名、版本码和 APK 内容；只有签名步骤临时还原密钥库，退出即清理。
5. **仅签名**：受保护的签名步骤先核对构建的最终四项 `SHA256SUMS`（Windows 安装器、便携 ZIP、MK2 ZIP、已签名 APK），再用独立更新私钥对**原始字节**生成 64 字节 `SHA256SUMS.sig`；签名步骤使用绝对路径 OpenSSL 与固定 `PATH`，不运行仓库代码，私钥和临时目录退出即清理，也不进入日志或制品。之后在签名运行的 Artifacts 下载 `VEGA-<版本>-Android.apk`、最终 `SHA256SUMS` 和 `SHA256SUMS.sig`，Windows 成品仍在原构建运行中，保留 14 天。不创建标签和 Release。若需本机发布，可使用下文第 4 步，指定下载的签名 APK、`SHA256SUMS.sig` 和原构建 Run ID。
6. **同时发布**：独立的 `publish` 任务不接触签名密钥。只有它获得 `contents: write`，会核对审批记录、签名产物来源（APK、`SHA256SUMS`、`SHA256SUMS.sig` 三个本运行产物）、全部文件摘要，并复验 `SHA256SUMS.sig` 与构建固定公钥匹配，使用**原构建提交**创建 `vX.Y.Z` 并设为 [Latest](https://github.com/RicardoLSW/vega-cockpit/releases/latest)。Release 含中文更新与安装说明，Assets 包含 Windows 安装器、便携 ZIP、MK2 ZIP、已签名 APK、最终 `SHA256SUMS` 和 `SHA256SUMS.sig`，不含未签名 APK 或 `UPDATE-PUBLIC-KEY.json`。缺件、过期、同版或更高版已发布、同名草稿或标签、签名不匹配均停止，不覆盖已有版本。

## 主线构建和可选的本机离线签名

1. 同步 `apps/desktop/src-tauri/` 的 `Cargo.toml`、`Cargo.lock`、`tauri.conf.json` 与 `apps/cockpit/pubspec.yaml` 的 `X.Y.Z`，递增 `+` 后的版本码，更新首页和 `releases/vX.Y.Z.md`（每行一条 `- ` 开头的更新）。人工合并后，`main` 正常升版推送会准备正式版待签文件。若上一次主线推送构建失败，下一次同版本正常推送可为尚未发布的版本补齐待签材料；请使用**修复后成功的 Run ID**，不要重跑旧代码。PR 仅用临时样本试编译安装模板，不上传成品；在 `main` 手动勾选 `create_draft` 只准备草稿材料。Actions 产物保留 14 天，`UNSIGNED` 不是安装成品。
2. 在与待发布版本一致的检出目录，准备 Python 3.13、已登录的 GitHub CLI、JDK 17+、Android Build Tools 36.0.0 和 PATH 上的 OpenSSL 3+。先将独立保管的原始公钥 Base64 设为 `VEGA_UPDATE_PUBLIC_KEY` 环境变量。从[构建记录](https://github.com/RicardoLSW/vega-cockpit/actions/workflows/windows.yml)复制成功运行 URL 中 `runs/` 后的数字。以下以 macOS / Linux 为例，`RUN_ID` 为该数字，`ANDROID_HOME` 为本机 Android SDK 目录。Windows PowerShell 使用 `$env:RUN_ID`、`$env:ANDROID_HOME` 及 `apksigner.bat`。

```sh
python3.13 -I scripts/publish.py prepare --run "$RUN_ID" --out dist/to-sign
```

3. `prepare` 检查工作流、主线提交、版本和 GitHub 产物摘要，输出唯一待签 APK 的路径；对固定了公钥的构建，还会核对更新公钥与 `VEGA_UPDATE_PUBLIC_KEY` 一致，同时输出原构建的 `SHA256SUMS` 并打印更新公钥 SHA-256 指纹。用新目录，不能覆盖旧文件。**下面一步可以完全断网**；也可仅将待签 APK 带到离线机器。设置 `UNSIGNED_APK` 为上一步输出路径，`VEGA_KEYSTORE` 为仓库外的专用 PKCS#12 路径。已有正式密钥必须复用。仅在第一次发布且没有密钥时执行生成命令，并安全备份。密码只在工具交互提示中输入，不传给脚本、不进命令行或仓库。

```sh
# 只在首次创建时运行，不要为每次更新换密钥
keytool -genkeypair -alias vega -keyalg RSA -keysize 3072 -validity 10000 -storetype PKCS12 -keystore "$VEGA_KEYSTORE" -dname "CN=VEGA"
# 核对并留存证书的公开 SHA-256 指纹
keytool -list -v -keystore "$VEGA_KEYSTORE" -storetype PKCS12
"$ANDROID_HOME/build-tools/36.0.0/apksigner" sign --ks "$VEGA_KEYSTORE" --ks-type PKCS12 --out signed.apk "$UNSIGNED_APK"
```

   正式版还必须对**最终四项 `SHA256SUMS` 的原始字节**做 Ed25519 分离签名。在签名机核对 step 2 输出的更新公钥指纹后，用离线保管的更新私钥（PKCS#8 DER）与 OpenSSL 3+ 签名，得到 64 字节 `SHA256SUMS.sig`：

   ```sh
   # BUILD_SUMS 指向经独立核对的三项原构建清单，VERSION 为不带 v 的版本号。
   cp "${BUILD_SUMS:?}" final-SHA256SUMS
   printf '%s  %s\n' "$(openssl dgst -sha256 -r signed.apk | cut -d' ' -f1)" "VEGA-${VERSION:?}-Android.apk" >> final-SHA256SUMS
   openssl pkeyutl -sign -inkey update-private.pem -rawin -in final-SHA256SUMS -out SHA256SUMS.sig
   ```

4. 只带回 `signed.apk` 和 `SHA256SUMS.sig`（`final-SHA256SUMS` 由 `verify`/`publish` 用原构建清单与签名 APK 重新生成并核验，无需带回）。在联网发布机把**独立留存的正式证书**公开指纹设为 `ANDROID_RELEASE_CERT_SHA256` 环境变量（可含冒号），并设置 `VEGA_UPDATE_PUBLIC_KEY` 为仓库 Variable 的同一值；不要从待验文件反推信任。先验签，无误再发布：

```sh
python3.13 -I scripts/publish.py verify --run "$RUN_ID" --apk signed.apk --sig SHA256SUMS.sig
# 以下命令会公开正式版并创建标签，仅在确认发布时运行
python3.13 -I scripts/publish.py publish --run "$RUN_ID" --apk signed.apk --sig SHA256SUMS.sig
```

`verify` 不写 GitHub。原构建运行的 `SHA256SUMS` 只对应 Windows 和 MK2；签名运行的同名清单才包含签名 APK。待签 APK 单独用 Actions 的 SHA-256 摘要校验。`publish` 重新核对证书、包名、版本码、逐项 APK 内容、同次构建的 Windows 安装器、便携 ZIP、MK2 ZIP、更新说明与摘要，在本机生成含签名 APK 的最终 `SHA256SUMS`，再用构建固定公钥复验 `SHA256SUMS.sig`（与最终四项清单逐字节匹配），并复核主线和已有标签。缺件、错签、缺签名、旧版本或已有同版均停止，不覆盖。手动草稿运行只能用 `draft` 代替 `publish`；生成的 Release 草稿不会自动公开。没有固定公钥的旧构建只能 `verify`，不能创建正式 Release（禁止无签名降级），请从新构建交接。

## 更新签名密钥（Ed25519）

更新验签与 APK 平台签名、Windows Authenticode 是不同机制。客户端只信任构建时编入的 `VEGA_UPDATE_PUBLIC_KEY`（Dart 编译参数，32 字节 raw Ed25519 公钥的标准 Base64），不会从 Release 或网络取公钥。签名资产固定为 `SHA256SUMS.sig`（64 字节原始 Ed25519 签名，覆盖 `SHA256SUMS` 原始字节）。**不要用 APK 密钥库或 `ANDROID_RELEASE_*` 生成更新密钥。**

下面只在首次启用或经审核更换信任根时在本机离线执行；工具需要 OpenSSL 3+（macOS 自带的 `/usr/bin/openssl` 是 LibreSSL，不支持 Ed25519 `-rawin`，请用 `brew install openssl@3` 后的 `/opt/homebrew/opt/openssl@3/bin/openssl` 或 Linux 的 OpenSSL 3+）：

```sh
# 在仓库外、受保护的离线目录执行；确认 PATH 上的 openssl 为 3+。
set -euo pipefail
umask 077
mkdir vega-update-keys
cd vega-update-keys
# 1) 仅首次生成。备份此加密 PEM，勿在脚本中填写密码。
openssl genpkey -algorithm ED25519 -aes-256-cbc -out update-private.pem
openssl pkey -in update-private.pem -pubout -out update-public.pem
# 2) 在本机安全配置界面使用临时文件内容，不要将私钥输出到终端。
openssl pkcs8 -topk8 -nocrypt -in update-private.pem -outform DER | openssl base64 -A > update-secret.b64
# 3) 仓库变量用 32 字节原始公钥的标准 Base64。
openssl pkey -pubin -in update-public.pem -outform DER | tail -c 32 | openssl base64 -A > update-public.b64
# 4) 独立记录公钥指纹，以便核对构建与审批摘要。
openssl base64 -d -A -in update-public.b64 | openssl dgst -sha256 -r
```

- **仓库 Variable**（Settings → Secrets and variables → Actions → Variables）新增 `VEGA_UPDATE_PUBLIC_KEY`，填入 `update-public.b64` 的内容。仅用于编译固定公钥和核对审批指纹。
- **环境 Secret**（Settings → Environments → android-release → Environment secrets）新增 `VEGA_UPDATE_PRIVATE_KEY_BASE64`，填入 `update-secret.b64` 的内容，配置后清除临时文件与剪贴板。不要放在仓库级 Secrets。只有受保护的 `sign` 任务的更新签名步骤接触它；主线构建、`inspect`、`publish` 均不接触。
- 离线备份加密的 `update-private.pem` 和 `update-public.pem`，与 APK 密钥库分开保管。不要把私钥、私钥 Base64 或密码写入仓库、命令行参数、日志、制品或工单。
- 更换此 public key 变量会使旧的构建交接与审批失效（审批快照含该值），必须从新的 `main` 构建重新出包；信任根变更还要求客户端引导升级。

## 更新信任链

**未配置公钥时只能比较版本，不能安装。** 维护者独立核对首次安装包和公钥，客户端不从待更新的 Release 取公钥。Actions 不生成正式密钥，审批后才自动签署本次最终清单。不要把私钥、密码或真实会话信息放入仓库、参数、日志或工单。

1. 正式 `main` 构建由仓库 Variable `VEGA_UPDATE_PUBLIC_KEY` 注入 Windows 与 Android 的编译参数，并在构建目录写出 `UPDATE-PUBLIC-KEY.json`（规范化公钥与指纹）。`main` 构建缺少该变量或格式非法会直接失败；PR 构建保持无公钥。本机验证可在 Flutter 构建时传 `--dart-define=VEGA_UPDATE_PUBLIC_KEY=…`；`scripts/release.py build` 在设置了 `VEGA_UPDATE_PUBLIC_KEY` 环境变量时同样固定公钥并写出交接文件，未设置时保留无公钥的本地验证路径。引导版与目标版必须保持同一信任根。
2. **旧版一次手动升级**：v3.0.1–v3.0.4 等未内置公钥的版本不能自动更新，可能提示「未配置信任公钥」。用户需在对应 Release 手动下载安装包，用下文命令核验 `SHA256SUMS` 与 `SHA256SUMS.sig` 后**手动安装一次**带公钥的引导版；此后同信任根的新版才可在启动时自动下载、校验，等用户确认后安装。引导版与目标版公钥必须一致；更换信任根也要重新引导。
3. 审批前由 `inspect` 对照构建产物摘要检查前三项。审批后在全新运行器上签署 APK、验证正式证书并追加 APK 摘要，再签署**最终**四项 `SHA256SUMS`，两把密钥清理后才检出项目代码。`verify`/`publish` 分别重建清单并用构建固定公钥复验 64 字节 `SHA256SUMS.sig`，核对签名运行三个制品的摘要与审批记录。勿签未经独立核验的下载清单；对原始文件字节做 Ed25519 分离签名，不改换行、无 BOM、不再编码。可在离线环境用 OpenSSL 3+ 验证（`update-public.pem` 是独立保存的同一公钥的 PEM）：

   ```sh
   openssl pkeyutl -verify -pubin -inkey update-public.pem -rawin -in SHA256SUMS -sigfile SHA256SUMS.sig
   ```

4. 安装版和便携版标记由打包器分别写入。二者只替换本目录内的运行时，使用同一份经签名清单认证的 `VEGA-X.Y.Z-Windows-x64.zip`，不启动 Setup、不改 Inno 卸载记录或安装方式。安装列表中的版本号可能仍为最初 Setup 的版本，请以应用内版本为准。不要在 `data/` 运行时目录存放个人文件。Android 使用清单中对应版本的签名 APK，并核对本机应用签名和递增版本码。
5. 在 Windows x64 隔离环境用相邻版本分别验证安装版、便携版：校验期间取消，告警中重试，模拟下载中断、签名或摘要错误、空间不足、无写权限、目标主机启动失败和旧版无法启动。独立更新进程由已验证包中的 `cockpit.exe` 以更新模式启动，不运行采集；旧版退出后才切换文件。新版 Flutter 与 Rust 主机版本一致且界面就绪才确认。恢复未证实时保留 `.vega-update-*/previous` 供修复，勿覆盖用户数据目录。用模拟源检查更新启动过程不会自动发送操作，再验证 Android 的拒绝、接受和重新打开。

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

本地验证更新验签时，给上述 `release.py build` 与 `flutter build apk` 设置同一个 `VEGA_UPDATE_PUBLIC_KEY` 环境变量/`--dart-define=VEGA_UPDATE_PUBLIC_KEY=…`（值取上文生成的 32 字节公钥 Base64）。设置了变量时 `release.py build` 会在 `dist/` 写出 `UPDATE-PUBLIC-KEY.json` 供交接核对；未设置则得到无公钥的本地验证包（只能检查版本，不能在本机 `publish` 发布）。

上一步生成的是未签名 APK，不能直接安装。用 `apksigner` 在本机交互输入密码；`VEGA_KEYSTORE` 指向仓库外的单密钥 PKCS#12 文件。用 `keytool -list -v -keystore $env:VEGA_KEYSTORE -storetype PKCS12` 在本机核对正式证书，将其公开的 SHA-256 指纹设为 `ANDROID_RELEASE_CERT_SHA256` 环境变量（允许冒号）。不要把密码写进命令、仓库、日志或工单。

```powershell
$signer = "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat"
& $signer sign --ks $env:VEGA_KEYSTORE --ks-type PKCS12 --out .venv/signed.apk apps/cockpit/build/app/outputs/flutter-apk/app-release.apk
& $signer verify --print-certs .venv/signed.apk
& $py -I -X utf8 scripts/release.py add-apk --inputs .venv/signed.apk --out dist
Get-Content dist/SHA256SUMS
Get-FileHash -Algorithm SHA256 dist/*.exe,dist/*.zip,dist/*.apk
```
