"""Exercise the release decision and GitHub CLI boundary without making network requests."""

import base64
import hashlib
import json
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import actions_sign
import publish
import release

BEFORE = "a" * 40
SHA = "b" * 40
PUSH = dict(before=BEFORE, after=SHA, forced=False, deleted=False, created=False)
MAIN = "refs/heads/main"


class PullRequestChecks(unittest.TestCase):
    @unittest.skipUnless(os.name == "nt", "Requires Windows Inno Setup")
    def test_compile_real_installer_template_with_tiny_fixture(self):
        # Run on PRs too, before expensive builds. Never run or upload the fixture.
        root = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="vega installer ")))
        runtime = root / "runtime"
        runtime.mkdir()
        (runtime / "cockpit.exe").write_bytes(b"test fixture only")
        release.build_installer(runtime, root, "3.0.0")
        self.assertGreater((root / "VEGA-3.0.0-Windows-x64-Setup.exe").stat().st_size, 0)

    def test_iscc_lookup_accepts_path_and_both_program_files_locations(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.dict(os.environ, {
            "ProgramFiles(x86)": str(root / "x86"),
            "ProgramFiles": str(root / "x64"),
            "LOCALAPPDATA": str(root / "user"),
        }))
        with patch("shutil.which", return_value=None):
            with self.assertRaisesRegex(FileNotFoundError, "ISCC.exe"):
                release.installer_compiler()
            for location in ("x64", "x86", "user/Programs"):
                exe = root / location / "Inno Setup 6/ISCC.exe"
                exe.parent.mkdir(parents=True)
                exe.touch()
                self.assertEqual(release.installer_compiler(), exe)
                exe.unlink()
        with patch("shutil.which", return_value=str(root / "ISCC.exe")):
            self.assertEqual(release.installer_compiler(), root / "ISCC.exe")

    def test_only_needed_inputs_and_checks_without_release_build(self):
        for scope, rust, mk2 in [("rust", True, False), ("mk2", False, True), ("both", True, True)]:
            with (
                self.subTest(scope=scope),
                tempfile.TemporaryDirectory() as temp,
                patch.object(release, "checked_inputs", return_value=("star", "proto", "font")) as verify,
                patch.object(release, "check_windows") as test,
                patch.object(release, "build_windows") as build,
                patch.object(release, "build_mk2") as deck,
                patch("subprocess.run") as download,
                patch("subprocess.check_output", return_value=b"") as font,
            ):
                inputs = Path(temp) / "inputs"
                release.fetch(inputs, scope)
                downloads = [call.args[0][call.args[0].index("--pattern") + 1] for call in download.call_args_list]
                self.assertEqual(release.PROTOC in downloads, rust)
                self.assertEqual(release.STAR_ZIP in downloads, mk2)
                self.assertEqual(font.called, mk2)
                release.check(inputs, scope)
                self.assertEqual(verify.call_count, 2)
                self.assertEqual(verify.call_args.args, (inputs, scope))
                self.assertEqual(test.called, rust)
                self.assertEqual(deck.called, mk2)
                build.assert_not_called()

    def test_windows_bundle_builds_only_windows_without_web_client(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        cockpit = root / "cockpit"
        source = cockpit / "build/windows/x64/runner/Release"
        (source / "data/flutter_assets/assets").mkdir(parents=True)
        pe = bytearray(0x100)
        pe[0:2] = b"MZ"
        pe[0x3C:0x40] = (0x80).to_bytes(4, "little")
        pe[0x80:0x86] = b"PE\x00\x00\x64\x86"
        for name in ("cockpit.exe", "vega-host.exe"):
            (source / name).write_bytes(bytes(pe))
        (source / "flutter_windows.dll").write_bytes(b"dll")
        (source / "data/app.so").write_bytes(b"aot")
        (source / "data/icudtl.dat").write_bytes(b"icu")
        (source / "data/flutter_assets/assets/SDK-LICENSE.txt").write_text("license", encoding="utf8")
        work = root / "work"
        work.mkdir()
        calls = []
        with (
            patch.object(release, "COCKPIT", cockpit),
            patch.object(release, "check_windows", return_value={}),
            patch("shutil.which", return_value="/fake/flutter"),
            patch("subprocess.run", side_effect=lambda command, **_: calls.append(command)),
        ):
            bundle = release.build_windows(root / "protoc.zip", work)
        self.assertEqual(calls, [[
            "/fake/flutter", "build", "windows", "--release", "--no-pub", "--target", "lib/main.dart",
        ]])
        self.assertTrue((bundle / "cockpit.exe").is_file())
        self.assertTrue((bundle / "vega-host.exe").is_file())
        self.assertTrue((bundle / "data/app.so").is_file())
        self.assertFalse((bundle / "cockpit-web").exists())

    def test_full_build_and_mk2_check_reject_each_tampered_input(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        digests = {}
        for name in release.DIGESTS:
            path = root / Path(name).stem / name
            path.parent.mkdir()
            path.write_bytes(name.encode())
            digests[name] = hashlib.sha256(path.read_bytes()).hexdigest()
        with patch.dict(release.DIGESTS, digests):
            self.assertEqual([p.name for p in release.checked_inputs(root)],
                             [release.STAR_ZIP, release.PROTOC, release.FONT])
            for name in digests:
                with self.subTest(name=name), patch.dict(release.DIGESTS, {name: "0" * 64}):
                    with self.assertRaisesRegex(ValueError, "Unexpected SHA-256"):
                        release.checked_inputs(root)
                    if name != release.PROTOC:
                        with self.assertRaisesRegex(ValueError, "Unexpected SHA-256"):
                            release.check(root, "mk2")

    def test_pr_rust_still_enforces_checksums_and_locked_checks(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            archive = root / Path(release.PROTOC).stem / release.PROTOC
            archive.parent.mkdir()
            with zipfile.ZipFile(archive, "w") as z:
                z.writestr("bin/protoc.exe", b"fixture")
            with self.assertRaisesRegex(ValueError, "Unexpected SHA-256"):
                release.check(root, "rust")
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            with patch.dict(release.DIGESTS, {release.PROTOC: digest}), patch("subprocess.run") as run:
                release.check(root, "rust")
            self.assertEqual([c.args[0] for c in run.call_args_list], [
                ["cargo", "fmt", "--check"],
                ["cargo", "test", "--locked"],
                ["cargo", "clippy", "--locked", "--all-targets", "--", "-D", "warnings"],
            ])


class PackageNotesTests(unittest.TestCase):
    def test_current_version_leads_release_and_both_archives(self):
        version = release.version()
        folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        out = folder / "dist"
        # Exercise the actual packager, substituting only the external build inputs.
        runtime = folder / "runtime"
        runtime.mkdir()
        for name in ("StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile", "StarDeck-MK2-ZH-Guide.png"):
            (folder / name).write_bytes(b"fixture")
        for name in ("cockpit.exe", "vega-host.exe", "data/app.so"):
            (runtime / name).parent.mkdir(exist_ok=True)
            (runtime / name).write_bytes(b"fixture")
        self.enterContext(patch.object(release, "checked_inputs", return_value=(None, None, None)))
        self.enterContext(patch.object(release, "build_windows", return_value=runtime))
        def installer(bundle, target, ver):
            self.assertTrue((bundle / "SDK-LICENSE.txt").is_file())
            self.assertEqual((bundle / "vega-edition.txt").read_bytes(), b"installed-x64")
            (target / f"VEGA-{ver}-Windows-x64-Setup.exe").write_bytes(b"installer")
        self.enterContext(patch.object(release, "build_installer", side_effect=installer))
        self.enterContext(patch.object(release, "build_mk2", return_value=(folder, b"notice")))
        release.build(folder, out, update_key=base64.b64encode(bytes(range(32))).decode('ascii'))
        notes = (out / "RELEASE.md").read_text(encoding="utf8")
        self.assertTrue(notes.startswith(f"## 本次更新（v{version}）\n\n- "))
        changes = (release.ROOT / "releases" / f"v{version}.md").read_text(encoding="utf-8-sig").strip()
        self.assertIn(f"\n\n{changes}\n\n## 下载与安装", notes)
        for expected in ("Windows", "Android", "iOS", "直接连接游戏遥测", "记住口令"):
            self.assertIn(expected, notes)
        for removed in ("Web", "浏览器", "/v3/", "共享", "副屏"):
            self.assertNotIn(removed, notes.split("## 下载与安装", 1)[1])
        for package in ("Windows-x64", "StreamDeck-MK2"):
            name = f"VEGA-{version}-{package}.zip"
            self.assertIn(name, notes)
            with zipfile.ZipFile(out / name) as archive:
                self.assertEqual(archive.read("首次使用.txt").decode("utf-8-sig"), notes)

        with zipfile.ZipFile(out / f"VEGA-{version}-Windows-x64.zip") as archive:
            self.assertTrue({"cockpit.exe", "vega-host.exe"} <= set(archive.namelist()))
            self.assertNotIn("VEGA.exe", archive.namelist())
            self.assertFalse(any(name.startswith("cockpit-web") for name in archive.namelist()))
            self.assertEqual(archive.read("vega-edition.txt"), b"portable-x64")
        for name in (f"VEGA-{version}-Windows-x64-Setup.exe", f"VEGA-{version}-Android.apk"):
            self.assertIn(name, notes)
        apk = folder / "signed.apk"
        apk.write_bytes(b"signed Android")
        with patch.object(release, "verify_apk") as verify:
            release.add_apk(apk, out)
            verify.assert_called_once_with(apk, version)
        rows = (out / "SHA256SUMS").read_text().splitlines()
        self.assertEqual(len(rows), 4)
        for row in rows:
            digest, name = row.split("  ")
            self.assertEqual(hashlib.sha256((out / name).read_bytes()).hexdigest(), digest)
        self.assertEqual((out / f"VEGA-{version}-Android.apk").read_bytes(), apk.read_bytes())

    def test_apk_requires_exact_release_signer_and_manifest(self):
        apk = Path("test.apk")
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "pubspec.yaml").write_text("version: 3.0.0+30000\n", encoding="utf8")
        self.enterContext(patch.object(release, "COCKPIT", root))
        self.enterContext(patch.dict(os.environ, ANDROID_HOME="sdk", ANDROID_RELEASE_CERT_SHA256=":".join(["AB"] * 32)))
        cert = b"Signer #1 certificate DN: CN=VEGA\nSigner #1 certificate SHA-256 digest: " + b"ab" * 32 + b"\n"
        good = b"package: name='local.vega.cockpit' versionCode='30000' versionName='3.0.0'\n"
        with patch("subprocess.check_output", side_effect=[cert, good]) as run:
            release.verify_apk(apk, "3.0.0")
            commands = [call.args[0] for call in run.call_args_list]
            self.assertEqual([cmd[0].stem for cmd in commands], ["apksigner", "aapt"])
            self.assertEqual([cmd[1:] for cmd in commands], [["verify", "--print-certs", apk], ["dump", "badging", apk]])
        for identity, manifest in [
            (cert.replace(b"VEGA", b"Android Debug"), good), (cert, good + b"application-debuggable\n"),
            (cert.replace(b"ab" * 32, b"cd" * 32), good), (cert + cert.replace(b"#1", b"#2"), good),
            (cert, good.replace(b"cockpit", b"other")), (cert, good.replace(b"3.0.0", b"3.0.1")),
            (cert, good.replace(b"30000", b"29999")), (b"", good),
        ]:
            with (
                self.subTest(identity=identity, manifest=manifest),
                patch("subprocess.check_output", side_effect=[identity, manifest]),
                self.assertRaises(ValueError),
            ):
                release.verify_apk(apk, "3.0.0")

    def test_unsigned_input_is_not_a_signed_package_or_an_arbitrary_tool_failure(self):
        self.enterContext(patch.dict(os.environ, ANDROID_HOME="sdk"))
        self.enterContext(patch.object(release, "android_version_code", return_value="30000"))
        manifest = b"package: name='local.vega.cockpit' versionCode='30000' versionName='3.0.0'\n"
        self.enterContext(patch("subprocess.check_output", return_value=manifest))
        run = self.enterContext(patch("subprocess.run"))
        run.return_value.stdout = b""
        run.return_value.stderr = b"DOES NOT VERIFY\nERROR: Missing META-INF/MANIFEST.MF\n"
        run.return_value.returncode = 1
        release.check_unsigned_apk(Path("unsigned.apk"), "3.0.0")
        for code, error in [(0, b""), (1, b"Java error"), (1, b"DOES NOT VERIFY\nERROR: Broken signature\n")]:
            run.return_value.returncode = code
            run.return_value.stderr = error
            with self.subTest(code=code, error=error), self.assertRaises(ValueError):
                release.check_unsigned_apk(Path("unsigned.apk"), "3.0.0")

    def test_windows_notes_are_normalized(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(release, "ROOT", root))
        (root / "releases").mkdir()
        path = root / "releases/v2.1.10.md"
        path.write_bytes("- 修复告警\r\n- 改进仪表\r\n".encode("utf-8-sig"))
        self.assertEqual(release.release_changes("2.1.10"), "- 修复告警\n- 改进仪表")

    def test_no_fallback_to_old_notes_or_empty_placeholders(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(release, "ROOT", root))
        self.enterContext(patch.object(release, "version", return_value="2.1.10"))
        inputs = self.enterContext(patch.object(release, "checked_inputs"))
        (root / "releases").mkdir()
        (root / "releases/v2.1.1.md").write_text("- 上一版的修复", encoding="utf8")
        for text in (
            None, "  ", "- ", "- TODO", "- TODO: 补充说明", "- 待补充。", "- TBD 修复护盾告警",
            "- 修复告警\nEND_OF_NOTES\nversion=0",
        ):
            with self.subTest(text=text):
                if text is not None:
                    (root / "releases/v2.1.10.md").write_text(text, encoding="utf8")
                with self.assertRaisesRegex(ValueError, r"v2\.1\.10\.md"):
                    release.build(root, root / "out")
        inputs.assert_not_called()


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.version = "2.1.10"
        self.public_key = base64.b64encode(bytes(range(32))).decode("ascii")
        self.key_doc = json.dumps(
            {"algorithm": "Ed25519", "public_key": self.public_key,
             "sha256": hashlib.sha256(bytes(range(32))).hexdigest()},
            sort_keys=True, separators=(",", ":")).encode("ascii") + b"\n"
        self.enterContext(patch.object(release, "version", return_value=self.version))
        self.enterContext(patch.object(release, "release_changes", return_value="- 修复告警"))
        self.enterContext(patch.object(release, "android_version_code", return_value="30000"))
        self.verify = self.enterContext(patch.object(release, "verify_apk"))
        self.signature_calls = []

        def manifest_signature(manifest):
            return (hashlib.sha256(b"one" + bytes(manifest)).digest()
                    + hashlib.sha256(b"two" + bytes(manifest)).digest())

        def check_signature(public_key, manifest, signature):
            self.signature_calls.append((public_key, bytes(manifest), bytes(signature)))
            self.assertEqual(public_key, self.public_key)
            if bytes(signature) != manifest_signature(manifest):
                raise ValueError("SHA256SUMS signature does not match the pinned update public key")
            return True

        self.manifest_signature = manifest_signature
        self.enterContext(patch.object(release, "verify_manifest_signature", side_effect=check_signature))
        self.enterContext(patch.dict(os.environ, GITHUB_ACTIONS="", GITHUB_SHA=SHA, GITHUB_REF=MAIN,
                                     GITHUB_EVENT_NAME="push", VERSION=self.version,
                                     UPDATE_PUBLIC_KEY=self.public_key, VEGA_UPDATE_PUBLIC_KEY=self.public_key))
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.unsigned = "VEGA-2.1.10-Android-UNSIGNED.apk"
        self.apk = self.root / "signed.apk"
        self.notes = "## 本次更新（v2.1.10）\n\n- 修复告警\n\n## 下载与安装\n\n说明"
        files = {
            "VEGA-2.1.10-Windows-x64-Setup.exe": b"installer",
            "VEGA-2.1.10-Windows-x64.zip": b"windows",
            "VEGA-2.1.10-StreamDeck-MK2.zip": b"deck",
        }
        sums = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in files.items())
        files["SHA256SUMS"] = sums.encode()
        with zipfile.ZipFile(self.apk, "w") as apk:
            apk.writestr("classes.dex", b"fixture")
        files[self.unsigned] = self.apk.read_bytes()
        with zipfile.ZipFile(self.apk, "a") as apk:
            apk.writestr("META-INF/CERT.SF", b"fixture signature")
        files["RELEASE.md"] = self.notes.encode()
        files[publish.KEY_ARTIFACT] = self.key_doc
        self.files = files
        self.final_manifest = sums.encode() + (
            f"{hashlib.sha256(self.apk.read_bytes()).hexdigest()}  VEGA-2.1.10-Android.apk\n").encode("ascii")
        self.sig = self.root / "SHA256SUMS.sig"
        self.sig.write_bytes(manifest_signature(self.final_manifest))
        self.assets = [{"name": name, "id": i, "expired": False, "digest": "sha256:" + hashlib.sha256(data).hexdigest()}
                       for i, (name, data) in enumerate(files.items(), 1)]
        self.signed_assets = {}
        self.signed_files = {}
        self.run = dict(head_sha=SHA, head_branch="main", head_repository={"full_name": publish.REPO},
                        path=".github/workflows/windows.yml", event="push", conclusion="success")
        self.previous = "2.1.9"
        self.previous_runs = []
        self.head = SHA
        self.current = self.version
        self.relation = "ahead"
        self.releases = [[{"tag_name": "v2.1.9", "draft": False, "prerelease": False}]]
        self.tags = []
        self.created = []
        self.enterContext(patch("subprocess.check_output", side_effect=self.read))
        self.enterContext(patch("subprocess.run", side_effect=self.create))

    def read(self, command):
        self.assertEqual(command[:2], [publish.GH, "api"])
        path = command[2].removeprefix(f"repos/{publish.REPO}/")
        if path == f"actions/workflows/windows.yml/runs?branch=main&event=push&head_sha={BEFORE}&per_page=1":
            return json.dumps({"workflow_runs": self.previous_runs}).encode()
        if path == "actions/runs/42":
            return json.dumps(self.run).encode()
        if path == "actions/runs/42/artifacts?per_page=100":
            return json.dumps({"artifacts": self.assets}).encode()
        if path.startswith("actions/artifacts/"):
            artifact_id = int(path.split("/")[2])
            if artifact_id in self.signed_assets:
                if path.endswith("/zip"):
                    return self.signed_files[artifact_id]
                return json.dumps(self.signed_assets[artifact_id]).encode()
            match = [item for item in self.assets if item["id"] == artifact_id]
            if len(match) != 1:
                raise ValueError(f"No such artifact: {artifact_id}")
            return self.files[match[0]["name"]]
        if path.startswith("contents/"):
            ref = path.split("?ref=")[1]
            version = {BEFORE: self.previous, SHA: self.version, self.head: self.current}[ref]
            return json.dumps({"version": version}).encode()
        if path.startswith("releases"):
            self.assertIn("--paginate", command)
            return json.dumps(self.releases).encode()
        if path == "git/matching-refs/tags/v2.1.10":
            return json.dumps(self.tags).encode()
        if path == "branches/main":
            return json.dumps({"commit": {"sha": self.head}}).encode()
        if path == f"compare/{SHA}...{self.head}":
            return json.dumps({"status": self.relation}).encode()
        self.fail(f"Unexpected API call: {path}")

    def create(self, command, *, check):
        self.assertTrue(check)
        self.assertEqual(command[:4], [publish.GH, "release", "create", "v2.1.10"])
        self.assertEqual(command[command.index("--target") + 1], SHA)
        self.assertEqual(command[command.index("--notes") + 1], self.notes)
        title = command[command.index("--title") + 1]
        self.assertIn("Windows x64 + Android", title)
        self.assertNotIn("Web", title)
        assets = {p.name: p.read_bytes() for p in command if isinstance(p, Path)}
        self.assertEqual(len(assets), 6)
        self.assertNotIn(self.unsigned, assets)
        self.assertEqual(assets["VEGA-2.1.10-Android.apk"], self.apk.read_bytes())
        self.assertEqual(assets.pop("SHA256SUMS.sig"), self.manifest_signature(self.final_manifest))
        sums = assets.pop("SHA256SUMS").decode().splitlines()
        self.assertEqual(sums, [f"{hashlib.sha256(data).hexdigest()}  {name}" for name, data in assets.items()])
        self.created.append(command)

    def finalize(self, command="publish"):
        publish.release(command, 42, apk=self.apk, sig=self.sig)

    def test_numeric_increase_across_whole_push(self):
        for old in ("2.1.9", "2.0.99", "1.9.99"):
            self.previous = old
            self.assertEqual(publish.plan(PUSH), "publish")
        for old in ("2.1.10", "2.1.11", "2.2.0"):
            self.previous = old
            self.assertEqual(publish.plan(PUSH), "skip")

    def test_same_version_recovers_only_a_failed_main_push_before_release(self):
        self.previous = self.version
        failed = dict(self.run, head_sha=BEFORE, conclusion="failure")
        self.previous_runs = [failed]
        for reason in ("failure", "timed_out", "startup_failure"):
            with self.subTest(reason=reason), patch.dict(failed, conclusion=reason):
                self.assertEqual(publish.plan(PUSH), "publish")
        self.tags = [{"ref": "refs/tags/v2.1.10"}]
        with self.assertRaisesRegex(RuntimeError, "existing tag"):
            publish.plan(PUSH)
        self.tags = []
        for key, value in [("conclusion", "success"), ("conclusion", None), ("conclusion", "cancelled"),
                           ("event", "workflow_dispatch"), ("head_branch", "topic"), ("head_sha", SHA)]:
            with self.subTest(key=key, value=value), patch.dict(failed, {key: value}):
                self.assertEqual(publish.plan(PUSH), "skip")
        self.releases[0].append({"tag_name": "v2.1.10", "draft": False, "prerelease": False})
        self.assertEqual(publish.plan(PUSH), "skip")
        self.assertFalse(self.created)

    def test_invalid_baseline_never_publishes(self):
        for before in ("", "0" * 40, "main"):
            with self.assertRaises(ValueError):
                publish.plan(dict(PUSH, before=before))
        for old in ("2.1", "2.1.9-rc1", "2.01.9"):
            self.previous = old
            with self.assertRaises(ValueError):
                publish.plan(PUSH)

    def test_only_normal_main_push_can_publish(self):
        for flag in ("created", "deleted", "forced"):
            self.assertEqual(publish.plan({**PUSH, flag: True}), "skip")
        with patch.dict(os.environ, GITHUB_REF="refs/heads/topic"):
            self.assertEqual(publish.plan(PUSH), "skip")
        for event in ("pull_request", "workflow_dispatch"):
            with patch.dict(os.environ, GITHUB_EVENT_NAME=event):
                self.assertEqual(publish.plan({"inputs": {"create_draft": "false"}}), "skip")

    def signing_environment(self):
        self.enterContext(patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_EVENT_NAME="workflow_dispatch",
                                     GITHUB_REPOSITORY=publish.REPO, GITHUB_REF=MAIN, GITHUB_SHA=self.head,
                                     PUBLISH_RELEASE="false", GITHUB_JOB="sign"))
        self.enterContext(patch.object(release, "check_unsigned_apk"))

    def test_actions_signing_verifies_same_run_without_publishing(self):
        self.signing_environment()
        work, result = self.root / "stage", self.root / "out"
        _, artifact, approval, key, desktop, _ = actions_sign.prepare("42", self.root / "inspect")
        self.assertEqual(key, {"algorithm": "Ed25519", "public_key": self.public_key,
                               "sha256": hashlib.sha256(bytes(range(32))).hexdigest()})
        self.assertEqual((self.root / "inspect" / publish.KEY_ARTIFACT).read_bytes(), self.key_doc)
        self.assertEqual((self.root / "inspect" / "SHA256SUMS.desktop").read_bytes(), self.files["SHA256SUMS"])
        work.mkdir()
        (work / "unsigned.apk").write_bytes(self.files[artifact["name"]])
        (work / publish.KEY_ARTIFACT).write_bytes(self.key_doc)
        (work / "SHA256SUMS.desktop").write_bytes(desktop)
        self.assertEqual((work / "unsigned.apk").read_bytes(), self.files[self.unsigned])
        (work / "signed.apk").write_bytes(self.apk.read_bytes())
        # Signing steps use only the runner tools, before project checkout.
        (work / "SHA256SUMS").write_bytes(self.final_manifest)
        (work / "SHA256SUMS.sig").write_bytes(self.manifest_signature(self.final_manifest))
        sums_digest, sig_digest = actions_sign.finish(work, result, "42", approval)
        self.verify.assert_called_once()
        signed = "VEGA-2.1.10-Android.apk"
        self.assertEqual({p.name for p in result.iterdir()}, {signed, "SHA256SUMS", "SHA256SUMS.sig"})
        self.assertEqual((result / signed).read_bytes(), self.apk.read_bytes())
        self.assertEqual((result / "SHA256SUMS").read_bytes(), self.final_manifest)
        self.assertEqual((result / "SHA256SUMS.sig").read_bytes(), self.manifest_signature(self.final_manifest))
        self.assertEqual(hashlib.sha256(self.final_manifest).hexdigest(), sums_digest)
        self.assertEqual(hashlib.sha256(self.manifest_signature(self.final_manifest)).hexdigest(), sig_digest)
        self.assertTrue(self.signature_calls)
        self.assertFalse(self.created)

    def test_signing_refuses_untrusted_dispatch_or_source(self):
        self.signing_environment()
        for env in (dict(GITHUB_REF="refs/heads/topic"), dict(GITHUB_EVENT_NAME="pull_request"),
                    dict(GITHUB_EVENT_NAME="push"), dict(GITHUB_REPOSITORY="fork/project")):
            with patch.dict(os.environ, env), self.assertRaises(ValueError):
                actions_sign.source("42", self.version)
        for value in ("42;echo", "42\n", "-1", "0", ""):
            with self.assertRaises(ValueError):
                actions_sign.source(value, self.version)
        for override in (dict(conclusion="failure"), dict(event="pull_request"), dict(head_branch="topic"),
                         dict(path=".github/workflows/other.yml"), dict(head_repository={"full_name": "fork/repo"})):
            with patch.dict(self.run, override), self.assertRaises(ValueError):
                actions_sign.source("42", self.version)
        # The repository variable and the pinned key artifact must agree.
        for value in ("", "not-base64!", base64.b64encode(b"\x01" * 32).decode("ascii")):
            with patch.dict(os.environ, UPDATE_PUBLIC_KEY=value), self.assertRaises(ValueError):
                actions_sign.source("42", self.version)
        key_item = next(item for item in self.assets if item["name"] == publish.KEY_ARTIFACT)
        swapped = {publish.KEY_ARTIFACT: b'{"algorithm":"Ed25519","public_key":"' + base64.b64encode(b"\x02" * 32)
                   + b'","sha256":"' + hashlib.sha256(b"\x02" * 32).hexdigest().encode() + b'"}\n'}
        with (patch.dict(self.files, swapped), patch.dict(key_item, digest="sha256:" + hashlib.sha256(
                swapped[publish.KEY_ARTIFACT]).hexdigest()), self.assertRaisesRegex(ValueError, "repository variable")):
            actions_sign.source("42", self.version)
        with patch.dict(self.files, {publish.KEY_ARTIFACT: self.key_doc.replace(b"Ed25519", b"RSA  ")}) as _:
            key_item["digest"] = "sha256:" + hashlib.sha256(self.files[publish.KEY_ARTIFACT]).hexdigest()
            with self.assertRaises(ValueError):
                actions_sign.source("42", self.version)
        self.assets.pop()
        with self.assertRaises(ValueError):
            actions_sign.source("42", self.version)

    def staging(self, approval, signed_bytes=None, name="stage"):
        work = self.root / name
        work.mkdir()
        (work / "unsigned.apk").write_bytes(self.files[self.unsigned])
        (work / publish.KEY_ARTIFACT).write_bytes(self.key_doc)
        (work / "SHA256SUMS.desktop").write_bytes(self.files["SHA256SUMS"])
        (work / "signed.apk").write_bytes(self.apk.read_bytes() if signed_bytes is None else signed_bytes)
        manifest, _ = actions_sign.assemble(work, "42", approval)
        (work / "SHA256SUMS").write_bytes(manifest)
        return work

    def test_signing_rechecks_approved_artifacts_before_export(self):
        self.signing_environment()
        _, _, approval, _, _, _ = actions_sign.prepare("42", self.root / "inspect")
        for index in (4, 6):  # unsigned APK and pinned update key artifacts
            with patch.dict(self.assets[index], id=77):
                self.assertNotEqual(actions_sign.source("42", self.version)[2], approval)
            with patch.dict(self.assets[index], digest="sha256:" + "1" * 64), self.assertRaises(ValueError):
                actions_sign.assemble(self.staging(approval, name=f"stage-tamper-{index}"), "42", approval)
            with patch.dict(self.assets[index], expired=True), self.assertRaises(ValueError):
                actions_sign.source("42", self.version)
        with patch.dict(self.files, {self.unsigned: b"changed"}), self.assertRaisesRegex(ValueError, "digest"):
            actions_sign.prepare("42", self.root / "bad")
        work = self.root / "stage"
        work.mkdir()
        (work / "unsigned.apk").write_bytes(b"swapped")
        (work / publish.KEY_ARTIFACT).write_bytes(self.key_doc)
        (work / "SHA256SUMS.desktop").write_bytes(self.files["SHA256SUMS"])
        (work / "signed.apk").write_bytes(self.apk.read_bytes())
        with self.assertRaisesRegex(ValueError, "changed after approval"):
            actions_sign.assemble(work, "42", approval)
        (work / "unsigned.apk").write_bytes(self.files[self.unsigned])
        other_key = json.dumps(
            {"algorithm": "Ed25519", "public_key": base64.b64encode(b"\x02" * 32).decode("ascii"),
             "sha256": hashlib.sha256(b"\x02" * 32).hexdigest()}, sort_keys=True, separators=(",", ":")).encode() + b"\n"
        (work / publish.KEY_ARTIFACT).write_bytes(other_key)
        with self.assertRaisesRegex(ValueError, "Pinned update public key changed"):
            actions_sign.assemble(work, "42", approval)
        (work / publish.KEY_ARTIFACT).write_bytes(self.key_doc)
        (work / "SHA256SUMS.desktop").write_bytes(self.files["SHA256SUMS"].replace(b"Setup.exe", b"Setup.EXE"))
        with self.assertRaisesRegex(ValueError, "manifest"):
            actions_sign.assemble(work, "42", approval)
        result = self.root / "out"
        self.assertFalse(result.exists())
        self.verify.assert_not_called()
        self.assertFalse(self.created)

    def test_signing_never_exports_bad_signature_or_changed_payload(self):
        self.signing_environment()
        _, _, approval, _, _, _ = actions_sign.prepare("42", self.root / "inspect")
        result = self.root / "out"
        bad_signed = self.root / "different.apk"
        with zipfile.ZipFile(bad_signed, "w") as apk:
            apk.writestr("classes.dex", b"different")
        with self.assertRaisesRegex(ValueError, "payload"):
            self.staging(approval, signed_bytes=bad_signed.read_bytes(), name="stage-payload")
        self.verify.side_effect = ValueError("wrong certificate")
        with self.assertRaisesRegex(ValueError, "certificate"):
            self.staging(approval, name="stage-cert")
        self.verify.side_effect = None
        work = self.staging(approval)
        (work / "SHA256SUMS.sig").write_bytes(b"x" * 64)
        with self.assertRaisesRegex(ValueError, "signature"):
            actions_sign.finish(work, result, "42", approval)
        (work / "SHA256SUMS.sig").write_bytes(self.manifest_signature(self.final_manifest))
        (work / "SHA256SUMS").write_bytes(self.final_manifest + b"tampered\n")
        with self.assertRaisesRegex(ValueError, "four-item"):
            actions_sign.finish(work, result, "42", approval)
        self.assertFalse(result.exists())
        self.assertFalse(self.created)

    def approved_release(self):
        self.signing_environment()
        self.enterContext(patch.dict(os.environ, PUBLISH_RELEASE="true", GITHUB_RUN_ID="99", GITHUB_JOB="publish",
                                     SIGNED_APK_ID="71", SIGNED_SUMS_ID="72", SIGNED_SIG_ID="73"))
        _, _, approval, _, _, _ = actions_sign.prepare("42", self.root / "inspect")
        output = self.root / "verified"
        work = self.staging(approval)
        (work / "SHA256SUMS.sig").write_bytes(self.manifest_signature(self.final_manifest))
        manifest_digest, sig_digest = actions_sign.finish(work, output, "42", approval)
        for artifact_id, name in [(71, "VEGA-2.1.10-Android.apk"), (72, "SHA256SUMS"), (73, "SHA256SUMS.sig")]:
            data = (output / name).read_bytes()
            self.signed_files[artifact_id] = data
            self.signed_assets[artifact_id] = dict(
                id=artifact_id, name=name, expired=False, workflow_run=dict(id=99, head_sha=os.environ["GITHUB_SHA"]),
                digest="sha256:" + hashlib.sha256(data).hexdigest(),
            )
        os.environ["VERIFIED_SUMS_SHA256"] = manifest_digest
        os.environ["VERIFIED_SIG_SHA256"] = sig_digest
        return approval

    def test_approved_actions_release_uses_original_build_and_verified_files(self):
        self.head = "c" * 40  # Workflow update after the original main build.
        approval = self.approved_release()
        actions_sign.publish_approved("42", approval)
        self.assertEqual(len(self.created), 1)
        self.assertIn("--latest", self.created[0])
        self.assertNotIn("--draft", self.created[0])

    def test_publish_requires_opt_in_before_approval_and_successful_main_push(self):
        self.signing_environment()
        signing_only = actions_sign.source("42", self.version)[2]
        with patch.dict(os.environ, GITHUB_JOB="publish"), self.assertRaisesRegex(ValueError, "opt-in"):
            actions_sign.publish_approved("42", signing_only)
        with patch.dict(os.environ, PUBLISH_RELEASE="true"), self.assertRaisesRegex(ValueError, "opt-in"):
            actions_sign.publish_approved("42", signing_only)
        with patch.dict(os.environ, PUBLISH_RELEASE="true", GITHUB_JOB="publish"):
            with self.assertRaisesRegex(ValueError, "approval"):
                actions_sign.publish_approved("42", signing_only)
            with patch.dict(self.run, event="workflow_dispatch"), self.assertRaisesRegex(ValueError, "draft"):
                actions_sign.source("42", self.version)
        self.assertFalse(self.created)

    def test_actions_release_refuses_swapped_expired_or_cross_run_files(self):
        approval = self.approved_release()
        for artifact_id in (71, 72, 73):
            for change in (dict(workflow_run=dict(id=98, head_sha=SHA)), dict(expired=True),
                           dict(name=self.unsigned), dict(workflow_run=dict(id=99, head_sha=BEFORE))):
                with patch.dict(self.signed_assets[artifact_id], change), self.assertRaises(ValueError):
                    actions_sign.publish_approved("42", approval)
        with patch.dict(os.environ, VERIFIED_SUMS_SHA256="0" * 64), self.assertRaises(ValueError):
            actions_sign.publish_approved("42", approval)
        with patch.dict(os.environ, VERIFIED_SIG_SHA256="0" * 64), self.assertRaises(ValueError):
            actions_sign.publish_approved("42", approval)
        for artifact_id in (71, 72, 73):
            with (patch.dict(self.signed_files, {artifact_id: b"tampered"}),
                  patch.dict(self.signed_assets[artifact_id], digest="sha256:" + hashlib.sha256(b"tampered").hexdigest()),
                  self.assertRaises(ValueError)):
                actions_sign.publish_approved("42", approval)
        bad_sig = b"z" * 64
        with (patch.dict(self.signed_files, {73: bad_sig}),
              patch.dict(self.signed_assets[73], digest="sha256:" + hashlib.sha256(bad_sig).hexdigest()),
              patch.dict(os.environ, VERIFIED_SIG_SHA256=hashlib.sha256(bad_sig).hexdigest()),
              self.assertRaisesRegex(ValueError, "signature")):
            actions_sign.publish_approved("42", approval)
        with patch.dict(self.files, {"VEGA-2.1.10-Windows-x64-Setup.exe": b"bad"}), self.assertRaises(ValueError):
            actions_sign.publish_approved("42", approval)
        self.tags = [{"ref": "refs/tags/v2.1.10"}]
        with self.assertRaises(RuntimeError):
            actions_sign.publish_approved("42", approval)
        self.assertFalse(self.created)

    def test_prepare_and_verify_never_publish(self):
        out = self.root / "input"
        publish.release("prepare", 42, out=out)
        (downloaded,) = out.glob(f"*/{self.unsigned}")
        self.assertEqual(downloaded.read_bytes(), self.files[self.unsigned])
        # The pinned key and build manifest are also staged for the offline signer.
        self.assertTrue(list(out.glob(f"*/{publish.KEY_ARTIFACT}")))
        self.assertTrue(list(out.glob("*/SHA256SUMS")))
        with self.assertRaises(FileExistsError):
            publish.release("prepare", 42, out=out)
        self.finalize("verify")
        self.verify.assert_called_once()
        self.assertFalse(self.created)

    def test_local_publisher_requires_independent_matching_update_key(self):
        for value in ('', base64.b64encode(b'a' * 32).decode('ascii')):
            with patch.dict(os.environ, VEGA_UPDATE_PUBLIC_KEY=value):
                for command in ('prepare', 'verify', 'publish'):
                    with self.subTest(command=command), self.assertRaisesRegex(ValueError, 'VEGA_UPDATE_PUBLIC_KEY'):
                        if command == 'prepare':
                            publish.release(command, 42, out=self.root / ('prep' + value[:1]))
                        else:
                            self.finalize(command)
        self.assertFalse(self.created)

    def test_legacy_build_without_pinned_key_can_only_verify(self):
        self.files.pop(publish.KEY_ARTIFACT)
        self.assets = [item for item in self.assets if item["name"] != publish.KEY_ARTIFACT]
        with patch.dict(os.environ, UPDATE_PUBLIC_KEY=""):
            publish.release("verify", 42, apk=self.apk)
            with self.assertRaisesRegex(ValueError, "--sig"):
                publish.release("publish", 42, apk=self.apk)
            with self.assertRaisesRegex(ValueError, "pinned update public key"):
                publish.release("publish", 42, apk=self.apk, sig=self.sig)
        self.assertFalse(self.created)

    def test_pinned_key_build_verify_requires_a_matching_signature(self):
        with self.assertRaisesRegex(ValueError, "--sig"):
            publish.release("verify", 42, apk=self.apk)
        with patch.object(release, "verify_manifest_signature", side_effect=ValueError("signature mismatch")):
            with self.assertRaisesRegex(ValueError, "signature mismatch"):
                publish.release("verify", 42, apk=self.apk, sig=self.sig)
        self.assertFalse(self.created)

    def test_exact_assets_and_original_commit_even_after_docs_push(self):
        self.head = "c" * 40
        self.tags = [{"ref": "refs/tags/v2.1.100"}]
        self.finalize()
        self.assertIn("--latest", self.created[0])
        self.assertNotIn("--draft", self.created[0])

    def test_manual_draft_stays_private(self):
        with patch.dict(os.environ, GITHUB_EVENT_NAME="workflow_dispatch"):
            self.assertEqual(publish.plan({"inputs": {"create_draft": "true"}}), "draft")
        self.run["event"] = "workflow_dispatch"
        with self.assertRaises(ValueError):
            self.finalize()
        self.finalize("draft")
        self.assertIn("--draft", self.created[0])
        self.assertNotIn("--latest", self.created[0])

    def test_wrong_run_or_remote_execution_fails_closed(self):
        for key, value in [("head_branch", "feature"), ("event", "pull_request"), ("path", "other.yml"),
                           ("conclusion", "failure"), ("head_repository", {"full_name": "elsewhere/fork"})]:
            with patch.dict(self.run, {key: value}), self.assertRaises(ValueError):
                self.finalize()
        with patch.dict(os.environ, GITHUB_ACTIONS="true"), self.assertRaises(RuntimeError):
            self.finalize()
        self.assertFalse(self.created)

    def test_wrong_signed_payload_or_signer_never_reaches_github(self):
        self.verify.side_effect = ValueError("wrong signer")
        with self.assertRaisesRegex(ValueError, "wrong signer"):
            self.finalize()
        self.verify.side_effect = None
        with zipfile.ZipFile(self.apk, "w") as apk:
            apk.writestr("classes.dex", b"different build, same version")
        with self.assertRaisesRegex(ValueError, "payload"):
            self.finalize()
        self.assertFalse(self.created)

    def test_no_replacement_or_older_latest(self):
        for tag in ("v2.1.10", "v2.1.11"):
            self.releases[1:] = [[{"tag_name": tag, "draft": False, "prerelease": False}]]
            with self.assertRaises(RuntimeError):
                self.finalize()
        self.assertFalse(self.created)

    def test_unfinished_release_or_tag_requires_manual_review(self):
        for draft in (True, False):
            self.releases[1:] = [[{"tag_name": "v2.1.10", "draft": draft, "prerelease": not draft}]]
            with self.assertRaisesRegex(RuntimeError, "v2.1.10"):
                self.finalize()
        self.releases = [[]]
        self.tags = [{"ref": "refs/tags/v2.1.10"}]
        with self.assertRaisesRegex(RuntimeError, "v2.1.10"):
            self.finalize()
        self.assertFalse(self.created)

    def test_newer_or_rewritten_main_blocks_stale_job(self):
        self.head = "c" * 40
        self.current = "2.1.11"
        with self.assertRaises(RuntimeError):
            self.finalize()
        self.current = "2.1.10"
        self.relation = "diverged"
        with self.assertRaises(RuntimeError):
            self.finalize()
        self.assertFalse(self.created)

    def test_wrong_notes_or_windows_manifest_block_publication(self):
        for item in self.assets:
            name = item["name"]
            if name in ("SHA256SUMS", "RELEASE.md"):
                wrong = b"wrong"
                with (patch.dict(item, digest="sha256:" + hashlib.sha256(wrong).hexdigest()),
                      patch.dict(self.files, {name: wrong}), self.assertRaises(ValueError)):
                    self.finalize()
        self.assertFalse(self.created)

    def test_wrong_or_missing_assets_fail_before_creation(self):
        for name in self.files:
            with patch.dict(self.files, {name: b"wrong"}), self.assertRaises(ValueError):
                self.finalize()
        with patch.dict(self.assets[0], expired=True), self.assertRaises(ValueError):
            self.finalize()
        self.assets.pop()
        with self.assertRaises(ValueError):
            self.finalize()
        self.assertFalse(self.created)
