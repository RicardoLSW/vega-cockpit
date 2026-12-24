"""Build VEGA and its MK2 profile from verified inputs. Never publish or install anything."""

import argparse
import base64
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "apps/desktop/src-tauri"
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
    if cargo != tauri or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", cargo):
        raise ValueError("Expected matching Cargo and Tauri versions in X.Y.Z format")
    return cargo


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


def build_windows(protoc, work):
    env = check_windows(protoc, work)
    # Cargo may have a custom target directory. Never pick up an old EXE by guessing its path.
    output = subprocess.check_output(
        [
            "cargo",
            "build",
            "--release",
            "--locked",
            "--bin",
            "vega-deck",
            "--message-format=json-render-diagnostics",
        ],
        cwd=APP,
        env=env,
    )
    (exe,) = (
        Path(msg["executable"])
        for msg in map(json.loads, output.splitlines())
        if msg.get("executable") and msg["target"]["name"] == "vega-deck"
    )
    with exe.open("rb") as f:
        f.seek(0x3C)
        f.seek(int.from_bytes(f.read(4), "little"))
        if f.read(6) != b"PE\x00\x00\x64\x86":
            raise ValueError("Expected an x64 Windows executable")
    return exe


def build(inputs, out):
    if out.exists():
        raise FileExistsError(f"Choose a new output folder: {out}")
    ver = version()
    changes = release_changes(ver)
    archive, protoc, font = checked_inputs(inputs)
    with tempfile.TemporaryDirectory(prefix="vega-build-") as temp:
        work = Path(temp)
        profile, notice = build_mk2(archive, font, work)
        exe = build_windows(protoc, work)
        desktop = f"VEGA-{ver}-Windows-x64.zip"
        mk2 = f"VEGA-{ver}-StreamDeck-MK2.zip"
        notes = f"""## 本次更新（v{ver}）

{changes}

## 下载与安装

VEGA {ver} · 非官方、仅供个人使用，不隶属于 RSI / CIG / Elgato，也未获其背书或支持。

1. **Windows x64**：解压 `{desktop}`，阅读 `README.md` 后运行 `VEGA.exe`（未签名，需要 WebView2）。默认手动连接。选择记住口令后，下次启动只读连接本机游戏，不自动共享或记录。遥测留在本机和主动配对的只读副屏。
2. **Stream Deck MK2（15 键，可选）**：先下载 [CIG 官方 StarDeck v1.0.1 插件 ZIP]({STAR_URL})，解压并打开 `StarDeck.streamDeckPlugin`。再解压 `{mk2}`，双击其中的 `.streamDeckProfile` 导入 VEGA 中文键位。配置包不含官方插件程序或图标，静态按键图不是实时状态。
3. `SHA256SUMS` 可校验两份 ZIP。仪表数据取决于游戏版本、场景和座位。可选黑匣子在本机最多保留 10 条会话记录，可在设置中清除。详见随包说明。

[支持与隐私问题](https://github.com/RicardoLSW/vega-cockpit/issues/new)：请只描述问题，不要公开口令、个人信息、真实遥测、配对信息或记录库。
"""
        out.mkdir(parents=True)
        with zipfile.ZipFile(out / desktop, "x", zipfile.ZIP_DEFLATED) as z:
            z.write(exe, "VEGA.exe")
            z.write(ROOT / "README.md", "README.md")
            z.write(SDK_LICENSE, "SDK-LICENSE.txt")
            z.writestr("首次使用.txt", notes.encode("utf-8-sig"))
        with zipfile.ZipFile(out / mk2, "x", zipfile.ZIP_DEFLATED) as z:
            for name in ("StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile", "StarDeck-MK2-ZH-Guide.png"):
                z.write(profile / name, name)
            z.write(DECK / "README.md", "README.md")
            z.write(DECK / "fonts/GeistMono-OFL.txt", "GeistMono-OFL.txt")
            z.write(SDK_LICENSE, "LICENSE")
            z.writestr("StarDeck-NOTICE.txt", notice)
            z.writestr("首次使用.txt", notes.encode("utf-8-sig"))
        sums = []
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
    parser.add_argument("command", choices=["fetch", "check", "build"])
    parser.add_argument("--scope", choices=SCOPES, default="both", help="Only for fetch/check; build requires all inputs")
    parser.add_argument(
        "--inputs", type=Path, required=True, help="Pinned downloads; use an absent directory for fetch"
    )
    parser.add_argument("--out", type=Path, default=ROOT / "dist", help="New package directory")
    args = parser.parse_args()
    if args.command == "fetch":
        fetch(args.inputs.resolve(), args.scope)
    elif args.command == "check":
        check(args.inputs.resolve(), args.scope)
    elif args.scope != "both":
        parser.error("build requires both Rust and MK2 inputs")
    else:
        build(args.inputs.resolve(), args.out.resolve())
