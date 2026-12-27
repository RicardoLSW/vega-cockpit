"""Build VEGA and its MK2 profile from verified inputs. Never publish or install anything."""

import argparse
import base64
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps/desktop/src-tauri"
COCKPIT = ROOT / "apps/cockpit"
DECK = ROOT / "integrations/stream-deck"
SDK_LICENSE = APP / "sdk-5.0.4/LICENSE"
STAR = "cig-oss/sc-stardeck-plugin"
STAR_ZIP = "StarDeck-v1.0.1.zip"
STAR_URL = f"https://github.com/{STAR}/releases/download/v1.0.1/{STAR_ZIP}"
PROTOC = "protoc-32.1-win64.zip"
# notofonts/noto-cjk, Sans/OTF/SimplifiedChinese/NotoSansCJKsc-Bold.otf at f8d15753.
FONT = "NotoSansCJKsc-Bold.otf"
FONT_BLOB = "ff4c0450e8a5bf0290fbb6013a72dc61a10e8e56"
DIGESTS = {
    STAR_ZIP: "b66912631bad9b51225522e3d6600c2a037cb49aded38cdc51a525e31ff0c5a2",
    PROTOC: "69569cbc178cd5785ecb7d93569913110677eafeb4b8f82970c361fad4c7cd66",
    FONT: "b5f0d1a190a7f9b43c310a8850630af12553df32c4c050543f9059732d9b4c0a",
}
SCOPES = {"rust": (PROTOC,), "mk2": (STAR_ZIP, FONT), "both": tuple(DIGESTS)}
# Handoff metadata binding the update public key compiled into Windows and Android.
PUBLIC_KEY_ARTIFACT = "UPDATE-PUBLIC-KEY.json"
ED25519_SPKI_PREFIX = bytes.fromhex("302a300506032b6570032100")


def normalize_public_key(value):
    """Return the canonical standard Base64 of a 32-byte raw Ed25519 public key."""
    if not isinstance(value, str):
        raise ValueError("Expected a 32-byte raw Ed25519 public key in standard Base64")
    text = value.strip()
    if not text or len(text) != 44 or any(ch.isspace() for ch in text) or text.startswith("-----"):
        raise ValueError("Expected a 32-byte raw Ed25519 public key in standard Base64")
    try:
        raw = base64.b64decode(text, validate=True)
    except Exception as error:
        raise ValueError("Expected a 32-byte raw Ed25519 public key in standard Base64") from error
    if len(raw) != 32 or base64.b64encode(raw).decode("ascii") != text:
        raise ValueError("Expected a 32-byte raw Ed25519 public key in standard Base64")
    return text


def public_key_fingerprint(value):
    """SHA-256 of the raw 32-byte key, used to compare keys without trusting the document."""
    raw = base64.b64decode(normalize_public_key(value), validate=True)
    return hashlib.sha256(raw).hexdigest()


def update_key_document(value):
    key = normalize_public_key(value)
    return {"algorithm": "Ed25519", "public_key": key, "sha256": public_key_fingerprint(key)}


def write_update_key(path, value):
    doc = update_key_document(value)
    path.write_text(json.dumps(doc, sort_keys=True, separators=(",", ":")) + "\n", encoding="ascii", newline="\n")
    return doc


def read_update_key(path):
    try:
        doc = json.loads(path.read_text(encoding="ascii"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError("Invalid pinned update public key document") from error
    if not isinstance(doc, dict) or set(doc) != {"algorithm", "public_key", "sha256"} or doc["algorithm"] != "Ed25519":
        raise ValueError("Expected an Ed25519 pinned update public key document")
    key = normalize_public_key(doc["public_key"])  # canonical form, so non-canonical encodings are rejected
    if doc["public_key"] != key or doc["sha256"] != public_key_fingerprint(key):
        raise ValueError("Pinned update public key fingerprint mismatch")
    return doc


def verify_manifest_signature(public_key, manifest, signature):
    """Check a detached 64-byte Ed25519 signature over the exact SHA256SUMS bytes with OpenSSL 3+."""
    key = normalize_public_key(public_key)
    if not isinstance(signature, (bytes, bytearray)) or len(signature) != 64:
        raise ValueError("Expected a 64-byte Ed25519 signature for SHA256SUMS")
    if not isinstance(manifest, (bytes, bytearray)) or not manifest:
        raise ValueError("Missing SHA256SUMS bytes")
    with tempfile.TemporaryDirectory(prefix="vega-verify-") as temp:
        folder = Path(temp)
        public = folder / "update-public.der"
        public.write_bytes(ED25519_SPKI_PREFIX + base64.b64decode(key))
        message = folder / "SHA256SUMS"
        message.write_bytes(bytes(manifest))
        sig = folder / "SHA256SUMS.sig"
        sig.write_bytes(bytes(signature))
        openssl = shutil.which("openssl")
        if not openssl:
            raise ValueError("Install OpenSSL 3+ on PATH to verify SHA256SUMS.sig")
        result = subprocess.run(
            [openssl, "pkeyutl", "-verify", "-pubin", "-inkey", str(public), "-keyform", "DER",
             "-rawin", "-in", str(message), "-sigfile", str(sig)],
            capture_output=True,
        )
    if result.returncode != 0:
        raise ValueError("SHA256SUMS signature does not match the pinned update public key (OpenSSL 3+ required)")
    return True


def checked_inputs(folder, scope="both"):
    paths = {}
    for name in SCOPES[scope]:
        path = folder / Path(name).stem / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != DIGESTS[name]:
            raise ValueError(f"Unexpected SHA-256: {name}")
        paths[name] = path
    return paths.get(STAR_ZIP), paths.get(PROTOC), paths.get(FONT)


def fetch(folder, scope="both"):
    folder.mkdir(parents=True)
    for repo, tag, name in [(STAR, "v1.0.1", STAR_ZIP), ("protocolbuffers/protobuf", "v32.1", PROTOC)]:
        if name not in SCOPES[scope]:
            continue
        dest = folder / Path(name).stem
        dest.mkdir()
        subprocess.run(
            ["gh", "release", "download", tag, "--repo", repo, "--pattern", name, "--dir", dest], check=True
        )
    if FONT in SCOPES[scope]:
        # Binary gh output can be transformed by terminal filters. Use the base64 blob API.
        data = subprocess.check_output(
            ["gh", "api", f"repos/notofonts/noto-cjk/git/blobs/{FONT_BLOB}", "--jq", ".content"]
        )
        font_dir = folder / Path(FONT).stem
        font_dir.mkdir()
        (font_dir / FONT).write_bytes(base64.b64decode(data))
    checked_inputs(folder, scope)


def version():
    cargo = tomllib.loads((APP / "Cargo.toml").read_text(encoding="utf8"))["package"]["version"]
    tauri = json.loads((APP / "tauri.conf.json").read_bytes())["version"]
    lock = tomllib.loads((APP / "Cargo.lock").read_text(encoding="utf8"))
    locked = [p["version"] for p in lock["package"] if p["name"] == "vega-deck"]
    if cargo != tauri or locked != [cargo] or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", cargo):
        raise ValueError("Expected matching Cargo and Tauri versions in X.Y.Z format")
    android_version_code(cargo)
    return cargo


def android_version_code(ver):
    mobile = (COCKPIT / "pubspec.yaml").read_text(encoding="utf8")
    match = re.search(rf"^version: {re.escape(ver)}\+([1-9][0-9]*)$", mobile, re.MULTILINE)
    if not match:
        raise ValueError("Expected matching Flutter version with a positive build number")
    return match[1]


def release_changes(ver):
    path = ROOT / "releases" / f"v{ver}.md"
    if not path.is_file():
        raise ValueError(f"Missing release notes: {path}")
    changes = path.read_text(encoding="utf-8-sig").strip()
    # Requiring a bullet on every line also prevents an Actions output delimiter in the text.
    placeholders = ("todo", "tbd", "待补充", "待填写")
    for line in changes.split("\n"):
        text = line.removeprefix("- ").strip()
        if (
            not line.startswith("- ")
            or not any(c.isalnum() for c in text)
            or text.casefold().startswith(placeholders)
        ):
            raise ValueError(f"Expected a list of actual changes in {path} (one '- ' bullet per line)")
    return changes


def build_mk2(archive, font, work):
    # Read only the generator's three inputs. No plugin binary or official icons are installed or shipped.
    metadata = work / "metadata"
    with zipfile.ZipFile(archive) as outer:
        notice = outer.read("NOTICE")
        with zipfile.ZipFile(io.BytesIO(outer.read("StarDeck.streamDeckPlugin"))) as plugin:
            for name in (
                "assistant/trigger.json",
                "propertyinspector/actions.js",
                "profiles/StarDeck MK2.streamDeckProfile",
            ):
                dest = metadata / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(plugin.read("com.cloudimperiumgames.stardeck.sdPlugin/" + name))
    profile = work / "profile"
    subprocess.run(
        [
            sys.executable,
            "-I",
            "-X",
            "utf8",
            DECK / "stardeck.py",
            profile,
            "--plugin-dir",
            metadata,
            "--cjk-font",
            font,
        ],
        check=True,
        cwd=ROOT,
    )
    return profile, notice


def check_windows(protoc, work):
    compiler = work / "tools" / "protoc.exe"
    compiler.parent.mkdir()
    with zipfile.ZipFile(protoc) as z:
        compiler.write_bytes(z.read("bin/protoc.exe"))
    env = dict(os.environ, PROTOC=str(compiler))
    for args in [
        ("fmt", "--check"),
        ("test", "--locked"),
        ("clippy", "--locked", "--all-targets", "--", "-D", "warnings"),
    ]:
        subprocess.run(["cargo", *args], cwd=APP, check=True, env=env)
    return env


def check(inputs, scope="both"):
    """PR validation uses the same checks as packaging, without a second optimized Rust build."""
    archive, protoc, font = checked_inputs(inputs, scope)
    with tempfile.TemporaryDirectory(prefix="vega-check-") as temp:
        work = Path(temp)
        if STAR_ZIP in SCOPES[scope]:
            build_mk2(archive, font, work)
        if PROTOC in SCOPES[scope]:
            check_windows(protoc, work)


def build_windows(protoc, work, update_key=None):
    env = check_windows(protoc, work)
    flutter = shutil.which("flutter")
    if not flutter:
        raise RuntimeError("Flutter is required for the 3.x cockpit")
    command = [flutter, "build", "windows", "--release", "--no-pub", "--target", "lib/main.dart"]
    if update_key is not None:
        command.append(f"--dart-define=VEGA_UPDATE_PUBLIC_KEY={normalize_public_key(update_key)}")
    subprocess.run(command, cwd=COCKPIT, env=env, check=True)
    source = COCKPIT / "build/windows/x64/runner/Release"
    bundle = work / "runtime"
    bundle.mkdir()
    for name in ("cockpit.exe", "vega-host.exe"):
        with (source / name).open("rb") as f:
            f.seek(0x3C)
            f.seek(int.from_bytes(f.read(4), "little"))
            if f.read(6) != b"PE\x00\x00\x64\x86":
                raise ValueError(f"Expected an x64 Windows executable: {name}")
        shutil.copyfile(source / name, bundle / name)
    for dll in source.glob("*.dll"):
        shutil.copyfile(dll, bundle / dll.name)
    shutil.copytree(source / "data", bundle / "data")
    for path in ("flutter_windows.dll", "data/app.so", "data/icudtl.dat", "data/flutter_assets/assets/SDK-LICENSE.txt"):
        if not (bundle / path).is_file():
            raise ValueError(f"Missing runtime file: {path}")
    return bundle


def installer_compiler():
    if exe := shutil.which("ISCC.exe"):
        return Path(exe)
    for key in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"):
        if root := os.environ.get(key):
            base = Path(root) / "Programs" if key == "LOCALAPPDATA" else Path(root)
            exe = base / "Inno Setup 6/ISCC.exe"
            if exe.is_file():
                return exe
    raise FileNotFoundError("Install Inno Setup 6.3+ or add ISCC.exe to PATH")


def build_installer(bundle, out, ver):
    subprocess.run([installer_compiler(), "/Qp", f"/DVersion={ver}", f"/DBundle={bundle}", f"/O{out}",
                    ROOT / "scripts/vega.iss"], check=True)


def android_tool(name):
    if os.name == "nt":
        name += ".bat" if name == "apksigner" else ".exe"
    return Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0" / name


def check_apk_manifest(apk, ver):
    manifest = subprocess.check_output([android_tool("aapt"), "dump", "badging", apk])
    code = android_version_code(ver)
    package = f"package: name='local.vega.cockpit' versionCode='{code}' versionName='{ver}'"
    if b"application-debuggable" in manifest or not manifest.startswith(package.encode()):
        raise ValueError("Expected a non-debug VEGA APK with the matching version and build number")


def check_unsigned_apk(apk, ver):
    check_apk_manifest(apk, ver)
    result = subprocess.run([android_tool("apksigner"), "verify", apk], capture_output=True)
    # Build Tools 36.0.0 reports this specific error for our unsigned Gradle APK.
    # A broken signature also exits 1 and must never be treated as unsigned.
    lines = (result.stderr + result.stdout).splitlines()
    errors = [line for line in lines if line.startswith(b"ERROR:")]
    if result.returncode != 1 or b"DOES NOT VERIFY" not in lines or errors != [b"ERROR: Missing META-INF/MANIFEST.MF"]:
        raise ValueError("Expected an unsigned APK, not a signed package or tool error")


def verify_apk(apk, ver):
    cert = subprocess.check_output([android_tool("apksigner"), "verify", "--print-certs", apk])
    if not cert or b"android debug" in cert.lower():
        raise ValueError("Refusing a debug signing certificate")
    expected = os.environ.get("ANDROID_RELEASE_CERT_SHA256", "").replace(":", "").strip().lower()
    digests = re.findall(rb"^Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]{64})\r?$", cert, re.MULTILINE)
    if len(digests) != 1 or digests[0].decode().lower() != expected:
        raise ValueError("Missing or mismatched Android release certificate fingerprint")
    check_apk_manifest(apk, ver)


def add_apk(apk, out):
    ver = version()
    if (out / "VERSION").read_text(encoding="ascii") != ver:
        raise ValueError("Wrong Windows build version")
    verify_apk(apk, ver)
    dest = out / f"VEGA-{ver}-Android.apk"
    with dest.open("xb") as target, apk.open("rb") as source:
        shutil.copyfileobj(source, target)
    with (out / "SHA256SUMS").open("a", encoding="ascii", newline="\n") as sums:
        sums.write(f"{hashlib.sha256(dest.read_bytes()).hexdigest()}  {dest.name}\n")


def build(inputs, out, update_key=None):
    if out.exists():
        raise FileExistsError(f"Choose a new output folder: {out}")
    ver = version()
    changes = release_changes(ver)
    if update_key is not None:
        update_key = normalize_public_key(update_key)
    elif (os.environ.get("GITHUB_ACTIONS", "").lower() == "true"
          and os.environ.get("GITHUB_REF") == "refs/heads/main"):
        raise ValueError("VEGA_UPDATE_PUBLIC_KEY is required for main Actions builds")
    archive, protoc, font = checked_inputs(inputs)
    with tempfile.TemporaryDirectory(prefix="vega-build-") as temp:
        work = Path(temp)
        profile, notice = build_mk2(archive, font, work)
        bundle = build_windows(protoc, work, update_key)
        installer = f"VEGA-{ver}-Windows-x64-Setup.exe"
        desktop = f"VEGA-{ver}-Windows-x64.zip"
        mk2 = f"VEGA-{ver}-StreamDeck-MK2.zip"
        notes = f"""## 本次更新（v{ver}）

{changes}

## 下载与安装

VEGA {ver} · 非官方、仅供个人使用，不隶属于 RSI / CIG / Elgato，也未获其背书或支持。

1. **Windows x64**：运行 `{installer}`，或完整解压 `{desktop}` 后运行 `cockpit.exe`。Windows 程序未做代码签名，需要 Visual C++ x64 运行库。仅在本机使用时保持 Local Only。
2. **Android**：安装 `VEGA-{ver}-Android.apk`，iOS 使用源码自建。各端直接连接游戏遥测。跨设备时游戏需开启 External，在设备上填写游戏电脑私网 IPv4、游戏端口（默认 2942）及遥测口令；只在可信私网使用，链路不加密。选择记住口令后再次打开自动连接。手动操控需开启 Game Telemetry Actions。
3. **Stream Deck MK2（15 键，可选）**：先安装 [CIG 官方 StarDeck v1.0.1 插件]({STAR_URL})，再解压 `{mk2}` 导入 `.streamDeckProfile`。不含官方插件程序或图标。
4. 安装前用 `SHA256SUMS` 校验。仪表取决于游戏版本、场景和座位。可在各设备分别忘记遥测口令。详见[安装与隐私说明](https://github.com/RicardoLSW/vega-cockpit/blob/v{ver}/README.md)。

[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)：请只描述问题，不要公开口令、个人信息、真实遥测或记录库。
"""
        out.mkdir(parents=True)
        if update_key is not None:
            write_update_key(out / PUBLIC_KEY_ARTIFACT, update_key)
        shutil.copyfile(SDK_LICENSE, bundle / "SDK-LICENSE.txt")
        (bundle / "首次使用.txt").write_bytes(notes.encode("utf-8-sig"))
        # Both editions ship the same runtime. Never infer a portable install
        # from a missing uninstaller or change the edition during an update.
        edition = bundle / "vega-edition.txt"
        edition.write_bytes(b"installed-x64")
        build_installer(bundle, out, ver)
        edition.write_bytes(b"portable-x64")
        with zipfile.ZipFile(out / desktop, "x", zipfile.ZIP_DEFLATED) as z:
            for path in sorted(bundle.rglob("*")):
                if path.is_file():
                    z.write(path, path.relative_to(bundle))
        with zipfile.ZipFile(out / mk2, "x", zipfile.ZIP_DEFLATED) as z:
            for name in ("StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile", "StarDeck-MK2-ZH-Guide.png"):
                z.write(profile / name, name)
            z.write(DECK / "README.md", "README.md")
            z.write(DECK / "fonts/GeistMono-OFL.txt", "GeistMono-OFL.txt")
            z.write(SDK_LICENSE, "LICENSE")
            z.writestr("StarDeck-NOTICE.txt", notice)
            z.writestr("首次使用.txt", notes.encode("utf-8-sig"))
        sums = [f"{hashlib.sha256((out / installer).read_bytes()).hexdigest()}  {installer}\n"]
        for name in (desktop, mk2):
            with zipfile.ZipFile(out / name) as z:
                if z.testzip() is not None:
                    raise ValueError(f"Corrupt archive: {name}")
            sums.append(f"{hashlib.sha256((out / name).read_bytes()).hexdigest()}  {name}\n")
        (out / "SHA256SUMS").write_text("".join(sums), encoding="ascii", newline="\n")
        (out / "RELEASE.md").write_text(notes, encoding="utf8", newline="\n")
        (out / "VERSION").write_text(ver, encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "check", "build", "add-apk", "update-key"])
    parser.add_argument("--scope", choices=SCOPES, default="both", help="Only for fetch/check; build requires all inputs")
    parser.add_argument(
        "--inputs", type=Path, help="Pinned input folder, or a signed APK for add-apk"
    )
    parser.add_argument("--out", type=Path, default=ROOT / "dist", help="New package directory")
    args = parser.parse_args()
    if args.command == "update-key":
        # Validate the repository variable for both Flutter builds and print canonical outputs.
        key = normalize_public_key(os.environ.get("VEGA_UPDATE_PUBLIC_KEY", ""))
        doc = update_key_document(key)
        print(f"key={key}")
        print(f"fingerprint={doc['sha256']}")
        raise SystemExit(0)
    if args.inputs is None:
        parser.error(f"--inputs is required for {args.command}")
    if args.command == "add-apk":
        add_apk(args.inputs.resolve(), args.out.resolve())
    elif args.command == "fetch":
        fetch(args.inputs.resolve(), args.scope)
    elif args.command == "check":
        check(args.inputs.resolve(), args.scope)
    elif args.scope != "both":
        parser.error("build requires both Rust and MK2 inputs")
    else:
        raw_key = os.environ.get("VEGA_UPDATE_PUBLIC_KEY", "").strip()
        build(args.inputs.resolve(), args.out.resolve(), update_key=normalize_public_key(raw_key) if raw_key else None)
