"""Bind the approved signing request and optional release to one build. Never receives the key."""

import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))
import publish
import release


def source(run_id, version):
    if (os.environ.get("GITHUB_EVENT_NAME") != "workflow_dispatch"
            or os.environ.get("GITHUB_REF") != "refs/heads/main"
            or os.environ.get("GITHUB_REPOSITORY", "").lower() != publish.REPO.lower()
            or not re.fullmatch(r"[1-9][0-9]{0,19}", run_id)):
        raise ValueError("Use a manual main dispatch with a numeric build run ID")
    sha, mode, artifacts = publish.handoff(run_id, version)
    requested = os.environ.get("PUBLISH_RELEASE") == "true"
    if requested and mode != "publish":
        raise ValueError("A manual draft build cannot be published as Latest")
    if not publish.available(version, sha, mode):
        raise ValueError("Build is stale, already released or no longer on main")
    names = [*publish.desktop_names(version), f"VEGA-{version}-Android-UNSIGNED.apk", "SHA256SUMS", "RELEASE.md"]
    # Bind approval to immutable IDs and digests, including across build re-runs.
    snapshot = [run_id, sha, mode, version, os.environ["GITHUB_SHA"], requested]
    for name in names:
        item = artifacts.get(name)
        if not item or not re.fullmatch(r"sha256:[a-f0-9]{64}", item.get("digest") or ""):
            raise ValueError(f"Missing artifact or SHA-256 digest: {name}")
        snapshot.append([name, int(item["id"]), item["digest"]])
    return sha, artifacts, hashlib.sha256(json.dumps(snapshot).encode()).hexdigest()


def prepare(run_id, work):
    version = release.version()
    sha, artifacts, approval = source(run_id, version)
    work.mkdir()
    unsigned = f"VEGA-{version}-Android-UNSIGNED.apk"
    apk = publish.download(artifacts, unsigned, work)
    release.check_unsigned_apk(apk, version)
    return sha, artifacts[unsigned], approval


def finish(work, result, run_id, approval):
    version = release.version()
    _, artifacts, current = source(run_id, version)
    if approval != current:
        raise ValueError("Build changed after inspection. Start a new signing request")
    original = work / "unsigned.apk"
    expected = artifacts[f"VEGA-{version}-Android-UNSIGNED.apk"]["digest"]
    if f"sha256:{hashlib.sha256(original.read_bytes()).hexdigest()}" != expected:
        raise ValueError("Unsigned APK changed after approval")
    desktop = "".join(f"{artifacts[name]['digest'][7:]}  {name}\n" for name in publish.desktop_names(version))
    if f"sha256:{hashlib.sha256(desktop.encode('ascii')).hexdigest()}" != artifacts["SHA256SUMS"]["digest"]:
        raise ValueError("Windows and MK2 digests differ from the build manifest")
    signed = work / "signed.apk"
    publish.verify_signed(original, signed, version)
    result.mkdir()
    dest = result / f"VEGA-{version}-Android.apk"
    shutil.copyfile(signed, dest)
    digest = hashlib.sha256(dest.read_bytes()).hexdigest()
    row = f"{digest}  {dest.name}\n".encode("ascii")
    manifest = desktop.encode("ascii") + row
    (result / "SHA256SUMS").write_bytes(manifest)
    return hashlib.sha256(manifest).hexdigest()


def publish_approved(run_id, approval):
    # This job has no signing key. Its only Android inputs are the two raw
    # uploads from the successful, protected sign job in this exact run.
    if (os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("GITHUB_JOB") != "publish"
            or os.environ.get("PUBLISH_RELEASE") != "true"):
        raise ValueError("Publication requires explicit opt-in and approval")
    version = release.version()
    sha, artifacts, current = source(run_id, version)
    if current != approval:
        raise ValueError("Build or release intent changed after approval")
    apk_name = f"VEGA-{version}-Android.apk"
    outputs = {}
    for name, key in [(apk_name, "SIGNED_APK_ID"), ("SHA256SUMS", "SIGNED_SUMS_ID")]:
        artifact_id = int(os.environ[key])
        item = json.loads(publish.fetch(f"actions/artifacts/{artifact_id}"))
        run = item["workflow_run"]
        if (item["id"] != artifact_id or item["name"] != name or item["expired"]
                or str(run["id"]) != os.environ["GITHUB_RUN_ID"] or run["head_sha"] != os.environ["GITHUB_SHA"]):
            raise ValueError(f"Expected {name} from this signing run")
        outputs[name] = item
    if outputs["SHA256SUMS"]["digest"] != "sha256:" + os.environ["VERIFIED_SUMS_SHA256"]:
        raise ValueError("Signing manifest changed after verification")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        signed = publish.download(outputs, apk_name, folder)
        verified_sums = publish.download(outputs, "SHA256SUMS", folder).read_bytes()
        publish.create_release(version, sha, "publish", artifacts, folder, signed, verified_sums=verified_sums)


if __name__ == "__main__":
    work = Path(os.environ["RUNNER_TEMP"]) / "vega-sign"
    if sys.argv[1:] == ["inspect"]:
        run_id = os.environ["BUILD_RUN_ID"]
        version = release.version()
        sha, apk, approval = prepare(run_id, work)
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print(f"approval={approval}\nversion={version}", file=output)
            print(f"apk_id={int(apk['id'])}\napk_sha256={apk['digest'][7:]}", file=output)
        intent = (f"**审批即允许签名并公开发布 `v{version}`（Latest）**：Windows 安装器、便携 ZIP、MK2、签名 APK 和 SHA256SUMS。"
                  if os.environ.get("PUBLISH_RELEASE") == "true" else "**仅签名，不创建标签或 Release。**")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
            print(f"### VEGA {version} · Android\n{intent}\n\n[主线构建 {run_id}](https://github.com/{publish.REPO}/actions/runs/{run_id})"
                  f" · `{sha}`\n\n待签 APK: `{apk['digest']}`", file=summary)
    elif sys.argv[1:] == ["verify"]:
        digest = finish(work, work.parent / "vega-verified", os.environ["BUILD_RUN_ID"], os.environ["APPROVED_INPUT"])
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print(f"sums_sha256={digest}", file=output)
    elif sys.argv[1:] == ["publish"]:
        publish_approved(os.environ["BUILD_RUN_ID"], os.environ["APPROVED_INPUT"])
        tag = f"v{release.version()}"
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
            print(f"已发布 [VEGA {tag}](https://github.com/{publish.REPO}/releases/tag/{tag})", file=summary)
    else:
        raise SystemExit("Expected inspect, verify or publish")
