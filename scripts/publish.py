"""Shared release checks for local publication and the opt-in Actions release job."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

# -I omits the script directory. Never import from the downloaded artifacts.
if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import release as packager

REPO = "RicardoLSW/vega-cockpit"
GH = os.environ.get("MULTICA_GH_PATH") or "gh"
KEY_ARTIFACT = packager.PUBLIC_KEY_ARTIFACT
VERSION = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")


def parts(version):
    if not VERSION.fullmatch(version):
        raise ValueError("Expected a stable X.Y.Z version")
    return tuple(map(int, version.split(".")))


def fetch(path, *options):
    return subprocess.check_output([GH, "api", f"repos/{REPO}/{path}", *options])


def version_at(sha):
    if not re.fullmatch(r"[0-9a-f]{40}", sha) or sha == "0" * 40:
        raise ValueError("Expected an existing main commit")
    path = f"contents/apps/desktop/src-tauri/tauri.conf.json?ref={sha}"
    return parts(json.loads(fetch(path, "-H", "Accept: application/vnd.github.raw+json"))["version"])


def plan(event):
    if os.environ["GITHUB_REF"] != "refs/heads/main":
        return "skip"
    trigger = os.environ["GITHUB_EVENT_NAME"]
    if trigger == "workflow_dispatch":
        return "draft" if event["inputs"].get("create_draft") == "true" else "skip"
    if trigger != "push" or any(event[key] for key in ("created", "deleted", "forced")):
        return "skip"
    if event["after"] != os.environ["GITHUB_SHA"]:
        raise ValueError("Build SHA does not match the push")
    # A push can contain multiple commits; HEAD^ may already have the new version.
    version = os.environ["VERSION"]
    before = event["before"]
    previous = version_at(before)
    current = parts(version)
    if current > previous:
        return "publish"
    if current < previous:
        return "skip"
    # Re-running the broken workflow would use the old code. Let the next normal
    # main push repair the offline handoff without inventing a new app version.
    runs = json.loads(fetch(
        f"actions/workflows/windows.yml/runs?branch=main&event=push&head_sha={before}&per_page=1"
    ))["workflow_runs"]
    if not runs:
        return "skip"
    last = runs[0]
    if (last["head_sha"] != before or last["head_branch"] != "main"
            or last["event"] != "push" or last["conclusion"] not in ("failure", "timed_out", "startup_failure")):
        return "skip"
    return "publish" if available(version, event["after"], "publish") else "skip"


def available(version, sha, mode):
    head = json.loads(fetch("branches/main"))["commit"]["sha"]
    if head != sha:
        # A later ordinary push should not silently cancel the only version-bump build.
        if mode == "draft" or version_at(head) != parts(version):
            return False
        if json.loads(fetch(f"compare/{sha}...{head}"))["status"] != "ahead":
            return False
    pages = json.loads(fetch("releases?per_page=100", "--paginate", "--slurp"))
    for page in pages:
        for item in page:
            tag = item["tag_name"]
            if item["draft"] or item["prerelease"]:
                if tag == f"v{version}":
                    raise RuntimeError(f"Inspect existing draft or prerelease {tag} before retrying")
                continue
            if tag.startswith("v") and VERSION.fullmatch(tag[1:]) and parts(tag[1:]) >= parts(version):
                return False
    refs = json.loads(fetch(f"git/matching-refs/tags/v{version}"))
    if any(ref["ref"] == f"refs/tags/v{version}" for ref in refs):
        raise RuntimeError(f"Inspect existing tag v{version} without a public release before retrying")
    return True


def handoff(run_id, version):
    path = f"actions/runs/{int(run_id)}"
    run = json.loads(fetch(path))
    modes = {"push": "publish", "workflow_dispatch": "draft"}
    if (run["path"] != ".github/workflows/windows.yml" or run["head_branch"] != "main"
            or run["event"] not in modes or run["conclusion"] != "success"
            or run["head_repository"]["full_name"].lower() != REPO.lower()
            or version_at(run["head_sha"]) != parts(version)):
        raise ValueError("Expected a successful matching main build")
    assets = json.loads(fetch(f"{path}/artifacts?per_page=100"))["artifacts"]
    artifacts = {a["name"]: a for a in assets if not a["expired"]}
    if len(artifacts) != len(assets) or len({a["id"] for a in assets}) != len(assets):
        raise ValueError("Expired or duplicate build artifacts")
    return run["head_sha"], modes[run["event"]], artifacts


def download(artifacts, name, folder):
    # Only the main version bump and explicit draft builds produce an UNSIGNED APK.
    if name not in artifacts:
        raise ValueError(f"Missing signing handoff file: {name}")
    item = artifacts[name]
    data = fetch(f"actions/artifacts/{int(item['id'])}/zip")  # archive: false, raw bytes
    if not data or item["digest"] != f"sha256:{hashlib.sha256(data).hexdigest()}":
        raise ValueError(f"Artifact digest mismatch: {name}")
    # Give each untrusted artifact its own fresh directory; never extract it.
    dest = folder / str(int(item["id"])) / name
    dest.parent.mkdir()
    with dest.open("xb") as target:
        target.write(data)
    return dest


def apk_payload(path):
    # Signing changes the APK signing block and can add JAR signatures, not app files.
    entries = {}
    with zipfile.ZipFile(path) as apk:
        for entry in apk.infolist():
            if re.fullmatch(r"META-INF/(MANIFEST\.MF|[A-Za-z0-9_-]+\.(SF|RSA|DSA|EC))", entry.filename):
                continue
            if entry.filename in entries:
                raise ValueError("Duplicate APK entry")
            with apk.open(entry) as content:
                entries[entry.filename] = hashlib.file_digest(content, "sha256").digest()
    return entries


def verify_signed(original, signed, version):
    packager.verify_apk(signed, version)
    if apk_payload(original) != apk_payload(signed):
        raise ValueError("Signed APK does not match this build's unsigned payload")


def desktop_names(version):
    return [f"VEGA-{version}-{suffix}" for suffix in
            ("Windows-x64-Setup.exe", "Windows-x64.zip", "StreamDeck-MK2.zip")]


def pinned_key(artifacts, folder):
    """Read the update public key pinned by the approved build; never fetch a key from a Release."""
    if KEY_ARTIFACT not in artifacts:
        raise ValueError(f"Missing pinned update public key artifact: {KEY_ARTIFACT}. Rebuild from main first")
    doc = packager.read_update_key(download(artifacts, KEY_ARTIFACT, folder))
    variable = "UPDATE_PUBLIC_KEY" if os.environ.get("GITHUB_ACTIONS") else "VEGA_UPDATE_PUBLIC_KEY"
    if doc["public_key"] != os.environ.get(variable, "").strip():
        raise ValueError("Missing or mismatched VEGA_UPDATE_PUBLIC_KEY for this build")
    return doc


def manifest_files(artifacts, folder, signed, version):
    """Verify the build manifest and return the exact four-item SHA256SUMS bytes."""
    files = [download(artifacts, name, folder) for name in desktop_names(version)]
    sums = download(artifacts, "SHA256SUMS", folder)
    expected = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in files)
    if sums.read_bytes() != expected.encode("ascii"):
        raise ValueError("Release assets differ from the verified build")
    if signed.name != f"VEGA-{version}-Android.apk":
        raise ValueError("Signed APK name does not match this version")
    manifest = expected.encode("ascii") + f"{hashlib.sha256(signed.read_bytes()).hexdigest()}  {signed.name}\n".encode("ascii")
    return manifest, files


def release(command, run_id, *, apk=None, out=None, sig=None):
    if os.environ.get("GITHUB_ACTIONS"):
        raise RuntimeError("Offline handoff commands must run locally")
    version = packager.version()
    sha, mode, artifacts = handoff(run_id, version)
    unsigned = f"VEGA-{version}-Android-UNSIGNED.apk"
    if command == "prepare":
        out.mkdir(parents=True)  # Require a new directory, never overwrite a signed APK.
        print(download(artifacts, unsigned, out))
        if KEY_ARTIFACT in artifacts:
            # The offline signer needs the build manifest and the pinned key fingerprint for SHA256SUMS.sig.
            key = pinned_key(artifacts, out)
            print(download(artifacts, "SHA256SUMS", out))
            print(f"update key SHA-256: {key['sha256']}")
        return
    if command not in (mode, "verify"):
        raise ValueError("A manual build cannot publish a public release")
    if command in ("publish", "draft") and sig is None:
        raise ValueError("Creating a release requires --sig SHA256SUMS.sig from the pinned update key")
    if command == "verify" and sig is None and KEY_ARTIFACT in artifacts:
        raise ValueError("This build pins an update public key; --sig SHA256SUMS.sig is required")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        original = download(artifacts, unsigned, folder)
        signed = folder / f"VEGA-{version}-Android.apk"
        shutil.copyfile(apk, signed)
        verify_signed(original, signed, version)
        if command == "verify":
            if sig is not None:
                manifest, _ = manifest_files(artifacts, folder, signed, version)
                key = pinned_key(artifacts, folder)
                packager.verify_manifest_signature(key["public_key"], manifest, Path(sig).read_bytes())
                print(f"Verified v{version} Android signature, payload and SHA256SUMS signature from {sha}")
            else:
                print(f"Verified v{version} Android signature and payload from {sha}")
            return
        signature = Path(sig).read_bytes()
        create_release(version, sha, mode, artifacts, folder, signed, signature=signature)


def create_release(version, sha, mode, artifacts, folder, signed, *, verified_sums=None, signature=None):
    """Only attach the four checked packages, their exact manifest and update signature."""
    if os.environ.get("GITHUB_ACTIONS") and (verified_sums is None or signature is None):
        raise ValueError("Actions publication requires the approved signing manifest and update signature")
    notes = download(artifacts, "RELEASE.md", folder).read_text(encoding="utf8")
    prefix = f"## 本次更新（v{version}）\n\n{packager.release_changes(version)}\n\n## 下载与安装\n\n"
    if not notes.startswith(prefix) or not notes[len(prefix):].strip():
        raise ValueError(f"Missing or mismatched release notes for v{version}")
    manifest, files = manifest_files(artifacts, folder, signed, version)
    key = pinned_key(artifacts, folder)
    if verified_sums is not None and manifest != verified_sums:
        raise ValueError("Release assets differ from the approved signing manifest")
    if signature is None:
        raise ValueError("Creating a release requires the SHA256SUMS.sig update signature")
    signature = bytes(signature)
    packager.verify_manifest_signature(key["public_key"], manifest, signature)
    sums = folder / "SHA256SUMS"
    with sums.open("xb") as manifest_file:
        manifest_file.write(manifest)
    sig = folder / "SHA256SUMS.sig"
    with sig.open("xb") as signature_file:
        signature_file.write(signature)
    if not available(version, sha, mode):
        raise RuntimeError(f"Not publishing v{version}: stale commit or existing release")
    tag = f"v{version}"
    flag = "--latest" if mode == "publish" else "--draft"
    title = f"VEGA {tag} · Windows x64 + Android"
    subprocess.run([GH, "release", "create", tag, "--repo", REPO, flag, "--target", sha,
                    "--title", title, "--notes", notes, *files, signed, sums, sig], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("plan")
    for name in ("prepare", "verify", "draft", "publish"):
        sub = commands.add_parser(name)
        sub.add_argument("--run", required=True, type=int, help="Successful main Actions run ID")
        sub.add_argument("--out" if name == "prepare" else "--apk", required=True, type=Path)
        if name != "prepare":
            sub.add_argument("--sig", required=name != "verify", type=Path,
                             help="SHA256SUMS.sig signed by the build's pinned update key")
    args = parser.parse_args()
    if args.command == "plan":
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes())
        print(f"mode={plan(event)}")
    else:
        release(args.command, args.run, apk=getattr(args, "apk", None), out=getattr(args, "out", None),
                sig=getattr(args, "sig", None))
