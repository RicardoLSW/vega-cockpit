"""Read-only handoff checks around the approved signing step. Never receives the key."""

import hashlib
import json
import os
import re
import shutil
import sys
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
    if not publish.available(version, sha, mode):
        raise ValueError("Build is stale, already released or no longer on main")
    names = [*publish.desktop_names(version), f"VEGA-{version}-Android-UNSIGNED.apk", "SHA256SUMS", "RELEASE.md"]
    # Bind approval to immutable IDs and digests, including across build re-runs.
    snapshot = [run_id, sha, mode, version, os.environ["GITHUB_SHA"]]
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
    (result / "SHA256SUMS").write_bytes(desktop.encode("ascii") + row)


if __name__ == "__main__":
    work = Path(os.environ["RUNNER_TEMP"]) / "vega-sign"
    if sys.argv[1:] == ["inspect"]:
        run_id = os.environ["BUILD_RUN_ID"]
        version = release.version()
        sha, apk, approval = prepare(run_id, work)
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print(f"approval={approval}\nversion={version}", file=output)
            print(f"apk_id={int(apk['id'])}\napk_sha256={apk['digest'][7:]}", file=output)
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf8") as summary:
            print(f"### VEGA {version} · Android\n[Source run {run_id}](https://github.com/{publish.REPO}/actions/runs/{run_id})"
                  f" · `{sha}`\n\nUnsigned APK: `{apk['digest']}`\n\nSigning only. No tag or Release.", file=summary)
    elif sys.argv[1:] == ["verify"]:
        finish(work, work.parent / "vega-verified", os.environ["BUILD_RUN_ID"], os.environ["APPROVED_INPUT"])
    else:
        raise SystemExit("Expected inspect or verify")
