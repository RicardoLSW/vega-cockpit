"""Decide in the read-only build job; recheck and publish its exact files in a separate job."""

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

VERSION = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")


def parts(version):
    if not VERSION.fullmatch(version):
        raise ValueError("Expected a stable X.Y.Z version")
    return tuple(map(int, version.split(".")))


def fetch(path, *options):
    return subprocess.check_output(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/{path}", *options])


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
    return "publish" if parts(os.environ["VERSION"]) > version_at(event["before"]) else "skip"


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
                # An interrupted gh release create can leave a partially uploaded draft.
                if tag == f"v{version}":
                    raise RuntimeError(f"Inspect existing draft or prerelease {tag} before retrying")
                continue
            if tag.startswith("v") and VERSION.fullmatch(tag[1:]) and parts(tag[1:]) >= parts(version):
                return False
    refs = json.loads(fetch(f"git/matching-refs/tags/v{version}"))
    if any(ref["ref"] == f"refs/tags/v{version}" for ref in refs):
        raise RuntimeError(f"Inspect existing tag v{version} without a public release before retrying")
    return True


def download(folder, version):
    ids = os.environ["ARTIFACT_IDS"].split(",")
    names = (
        f"VEGA-{version}-Windows-x64-Setup.exe",
        f"VEGA-{version}-Windows-x64.zip",
        f"VEGA-{version}-StreamDeck-MK2.zip",
        f"VEGA-{version}-Android.apk",
        "SHA256SUMS",
    )
    if len(ids) != len(names) or len(set(ids)) != len(names) or not all(re.fullmatch(r"[0-9]+", i) for i in ids):
        raise ValueError("Expected all five distinct build artifact IDs")
    files = []
    for name, artifact in zip(names, ids, strict=True):
        dest = folder / artifact / name
        dest.parent.mkdir()
        # upload-artifact uses archive: false. Preserve the raw bytes, never extract or run them.
        dest.write_bytes(fetch(f"actions/artifacts/{artifact}/zip"))
        files.append(dest)
    sums = files[-1].read_bytes()
    expected = "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in files[:-1])
    if hashlib.sha256(sums).hexdigest() != os.environ["SUMS_DIGEST"] or sums != expected.encode("ascii"):
        raise ValueError("Release assets differ from the verified build")
    return files


def release(mode):
    version, sha = os.environ["VERSION"], os.environ["GITHUB_SHA"]
    parts(version)
    notes = os.environ.get("NOTES", "")
    # Actions can drop a job output. Never publish a blank or stale release body.
    heading, _, body = notes.partition("\n\n")
    changes, _, install = body.partition("\n\n## 下载与安装\n\n")
    if heading != f"## 本次更新（v{version}）" or not re.match(r"- [^\n]*\w", changes) or not install.strip():
        raise ValueError(f"Missing or mismatched release notes for v{version}")
    flag = {"publish": "--latest", "draft": "--draft"}[mode]
    with tempfile.TemporaryDirectory() as tmp:
        files = download(Path(tmp), version)
        if not available(version, sha, mode):
            print(f"Skipping v{version}: stale commit or existing release/tag. Nothing replaced.")
            return
        tag = f"v{version}"
        title = f"VEGA {tag} · Windows x64 + Android + Web"
        command = ["gh", "release", "create", tag, "--repo", os.environ["GITHUB_REPOSITORY"], flag]
        command.extend(["--target", sha, "--title", title, "--notes", notes])
        subprocess.run([*command, *files], check=True)


if __name__ == "__main__":
    decision = plan(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_bytes()))
    if sys.argv[1:] == ["plan"]:
        print(f"mode={decision}")
    elif sys.argv[1:] == ["release"] and decision == os.environ["MODE"] and decision != "skip":
        release(decision)
    else:
        raise SystemExit("No matching release decision")
