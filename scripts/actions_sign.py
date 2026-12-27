"""Bind the approved signing request, update key and optional release to one build. Never receives the key."""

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


def pinned_key(artifacts, folder):
    """Read the update public key pinned by the build and compare it with the repository variable."""
    raw = os.environ.get("UPDATE_PUBLIC_KEY", "")
    if not raw.strip():
        raise ValueError("Missing VEGA_UPDATE_PUBLIC_KEY repository variable")
    expected = release.update_key_document(raw)
    path = publish.download(artifacts, publish.KEY_ARTIFACT, folder)
    doc = release.read_update_key(path)
    if doc != expected:
        raise ValueError("Build update public key does not match the repository variable")
    return doc


def desktop_manifest(artifacts, folder, version):
    """Return the build's SHA256SUMS bytes after checking they match the immutable artifact digest."""
    path = publish.download(artifacts, "SHA256SUMS", folder)
    data = path.read_bytes()
    if f"sha256:{hashlib.sha256(data).hexdigest()}" != artifacts["SHA256SUMS"]["digest"]:
        raise ValueError("Build checksum manifest changed")
    expected = "".join(f"{artifacts[name]['digest'][7:]}  {name}\n" for name in publish.desktop_names(version))
    if data != expected.encode("ascii"):
        raise ValueError("Windows and MK2 digests differ from the build manifest")
    return data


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
    names = [*publish.desktop_names(version), f"VEGA-{version}-Android-UNSIGNED.apk", "SHA256SUMS", "RELEASE.md",
             publish.KEY_ARTIFACT]
    # Bind approval to immutable IDs and digests, including across build re-runs.
    snapshot = [run_id, sha, mode, version, os.environ["GITHUB_SHA"], requested,
                release.android_version_code(version)]
    for name in names:
        item = artifacts.get(name)
        if not item or not re.fullmatch(r"sha256:[a-f0-9]{64}", item.get("digest") or ""):
            raise ValueError(f"Missing artifact or SHA-256 digest: {name}")
        snapshot.append([name, int(item["id"]), item["digest"]])
    with tempfile.TemporaryDirectory(prefix="vega-source-") as temp:
        folder = Path(temp)
        key = pinned_key(artifacts, folder)
        desktop_manifest(artifacts, folder, version)
    # The canonical key and its fingerprint are approved alongside the artifact digests.
    snapshot.extend([key["public_key"], key["sha256"]])
    return sha, artifacts, hashlib.sha256(json.dumps(snapshot).encode()).hexdigest(), key


def prepare(run_id, work):
    version = release.version()
    sha, artifacts, approval, key = source(run_id, version)
    work.mkdir()
    unsigned = f"VEGA-{version}-Android-UNSIGNED.apk"
    apk = publish.download(artifacts, unsigned, work)
    release.check_unsigned_apk(apk, version)
    # Keep the approved key and desktop manifest beside the unsigned APK for the signing steps.
    (work / publish.KEY_ARTIFACT).write_text(json.dumps(key, sort_keys=True, separators=(",", ":")) + "\n",
                                             encoding="ascii", newline="\n")
    desktop = desktop_manifest(artifacts, work, version)
    (work / "SHA256SUMS.desktop").write_bytes(desktop)
    return sha, artifacts[unsigned], approval, key, desktop, artifacts


def assemble(work, run_id, approval):
    """Reconstruct the four signed rows from independently verified artifacts."""
    version = release.version()
    _, artifacts, current, key = source(run_id, version)
    if approval != current:
        raise ValueError("Build changed after inspection. Start a new signing request")
    if release.read_update_key(work / publish.KEY_ARTIFACT) != key:
        raise ValueError("Pinned update public key changed after approval")
    original = work / "unsigned.apk"
    expected = artifacts[f"VEGA-{version}-Android-UNSIGNED.apk"]["digest"]
    if f"sha256:{hashlib.sha256(original.read_bytes()).hexdigest()}" != expected:
        raise ValueError("Unsigned APK changed after approval")
    desktop = (work / "SHA256SUMS.desktop").read_bytes()
    if f"sha256:{hashlib.sha256(desktop).hexdigest()}" != artifacts["SHA256SUMS"]["digest"]:
        raise ValueError("Build manifest changed after download")
    signed = work / "signed.apk"
    publish.verify_signed(original, signed, version)
    apk_name = f"VEGA-{version}-Android.apk"
    row = f"{hashlib.sha256(signed.read_bytes()).hexdigest()}  {apk_name}\n".encode("ascii")
    return desktop + row, key


def finish(work, result, run_id, approval):
    """Export only after rechecking the exact APK, approved manifest and signature."""
    manifest, key = assemble(work, run_id, approval)
    if (work / "SHA256SUMS").read_bytes() != manifest:
        raise ValueError("Signed manifest differs from the verified four-item build")
    signature = (work / "SHA256SUMS.sig").read_bytes()
    if len(signature) != 64:
        raise ValueError("Expected a 64-byte SHA256SUMS.sig")
    release.verify_manifest_signature(key["public_key"], manifest, signature)
    result.mkdir()
    dest = result / f"VEGA-{release.version()}-Android.apk"
    shutil.copyfile(work / "signed.apk", dest)
    (result / "SHA256SUMS").write_bytes(manifest)
    (result / "SHA256SUMS.sig").write_bytes(signature)
    return hashlib.sha256(manifest).hexdigest(), hashlib.sha256(signature).hexdigest()


def publish_approved(run_id, approval):
    # This job has no signing key. Its only Android inputs are the three raw
    # uploads from the successful, protected sign job in this exact run.
    if (os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("GITHUB_JOB") != "publish"
            or os.environ.get("PUBLISH_RELEASE") != "true"):
        raise ValueError("Publication requires explicit opt-in and approval")
    version = release.version()
    sha, artifacts, current, _ = source(run_id, version)
    if current != approval:
        raise ValueError("Build or release intent changed after approval")
    apk_name = f"VEGA-{version}-Android.apk"
    outputs = {}
    for name, key_env in [(apk_name, "SIGNED_APK_ID"), ("SHA256SUMS", "SIGNED_SUMS_ID"),
                          ("SHA256SUMS.sig", "SIGNED_SIG_ID")]:
        artifact_id = int(os.environ[key_env])
        item = json.loads(publish.fetch(f"actions/artifacts/{artifact_id}"))
        run = item["workflow_run"]
        if (item["id"] != artifact_id or item["name"] != name or item["expired"]
                or str(run["id"]) != os.environ["GITHUB_RUN_ID"] or run["head_sha"] != os.environ["GITHUB_SHA"]):
            raise ValueError(f"Expected {name} from this signing run")
        outputs[name] = item
    if outputs["SHA256SUMS"]["digest"] != "sha256:" + os.environ["VERIFIED_SUMS_SHA256"]:
        raise ValueError("Signing manifest changed after verification")
    if outputs["SHA256SUMS.sig"]["digest"] != "sha256:" + os.environ["VERIFIED_SIG_SHA256"]:
        raise ValueError("Update signature changed after verification")
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        signed = publish.download(outputs, apk_name, folder)
        verified_sums = publish.download(outputs, "SHA256SUMS", folder).read_bytes()
        signature = publish.download(outputs, "SHA256SUMS.sig", folder).read_bytes()
        publish.create_release(version, sha, "publish", artifacts, folder, signed,
                               verified_sums=verified_sums, signature=signature)


if __name__ == "__main__":
    work = Path(os.environ["RUNNER_TEMP"]) / "vega-sign"
    if sys.argv[1:] == ["inspect"]:
        run_id = os.environ["BUILD_RUN_ID"]
        version = release.version()
        sha, apk, approval, key, _, artifacts = prepare(run_id, work)
        key_item = artifacts[publish.KEY_ARTIFACT]
        sum_item = artifacts["SHA256SUMS"]
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print(f"approval={approval}\nversion={version}", file=output)
            print(f"apk_id={int(apk['id'])}\napk_sha256={apk['digest'][7:]}", file=output)
            print(f"update_key={key['public_key']}\nupdate_key_fingerprint={key['sha256']}", file=output)
            print(f"update_key_id={int(key_item['id'])}\nupdate_key_sha256={key_item['digest'][7:]}", file=output)
            print(f"sums_id={int(sum_item['id'])}\nsums_sha256={sum_item['digest'][7:]}", file=output)
            print(f"version_code={release.android_version_code(version)}", file=output)
        intent = (f"**审批即允许签名并公开发布 `v{version}`（Latest）**：Windows 安装器、便携 ZIP、MK2、签名 APK、SHA256SUMS 和 SHA256SUMS.sig。"
                  if os.environ.get("PUBLISH_RELEASE") == "true" else "**仅签名，不创建标签或 Release。**")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
            print(f"### VEGA {version} · Android\n{intent}\n\n[主线构建 {run_id}](https://github.com/{publish.REPO}/actions/runs/{run_id})"
                  f" · `{sha}`\n\n待签 APK: `{apk['digest']}`\n\n更新公钥: `{key['public_key']}`"
                  f"（SHA-256 `{key['sha256']}`）", file=summary)
    elif sys.argv[1:] == ["verify"]:
        sums_digest, sig_digest = finish(work, work.parent / "vega-verified",
                                         os.environ["BUILD_RUN_ID"], os.environ["APPROVED_INPUT"])
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print(f"sums_sha256={sums_digest}\nsig_sha256={sig_digest}", file=output)
    elif sys.argv[1:] == ["publish"]:
        publish_approved(os.environ["BUILD_RUN_ID"], os.environ["APPROVED_INPUT"])
        tag = f"v{release.version()}"
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
            print(f"已发布 [VEGA {tag}](https://github.com/{publish.REPO}/releases/tag/{tag})", file=summary)
    else:
        raise SystemExit("Expected inspect, verify or publish")
