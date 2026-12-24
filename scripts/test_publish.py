"""Exercise the release decision and GitHub CLI boundary without making network requests."""

import hashlib
import json
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import publish
import release

BEFORE = "a" * 40
SHA = "b" * 40
PUSH = dict(before=BEFORE, after=SHA, forced=False, deleted=False, created=False)
MAIN = "refs/heads/main"


class PullRequestChecks(unittest.TestCase):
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
        for name in ("cockpit.exe", "vega-host.exe", "cockpit-web/index.html", "data/app.so"):
            (runtime / name).parent.mkdir(exist_ok=True)
            (runtime / name).write_bytes(b"fixture")
        self.enterContext(patch.object(release, "checked_inputs", return_value=(None, None, None)))
        self.enterContext(patch.object(release, "build_windows", return_value=runtime))
        def installer(bundle, target, ver):
            self.assertTrue((bundle / "SDK-LICENSE.txt").is_file())
            (target / f"VEGA-{ver}-Windows-x64-Setup.exe").write_bytes(b"installer")
        self.enterContext(patch.object(release, "build_installer", side_effect=installer))
        self.enterContext(patch.object(release, "build_mk2", return_value=(folder, b"notice")))
        release.build(folder, out)
        notes = (out / "RELEASE.md").read_text(encoding="utf8")
        self.assertTrue(notes.startswith(f"## 本次更新（v{version}）\n\n- "))
        changes = (release.ROOT / "releases" / f"v{version}.md").read_text(encoding="utf-8-sig").strip()
        self.assertIn(f"\n\n{changes}\n\n## 下载与安装", notes)
        for package in ("Windows-x64", "StreamDeck-MK2"):
            name = f"VEGA-{version}-{package}.zip"
            self.assertIn(name, notes)
            with zipfile.ZipFile(out / name) as archive:
                self.assertEqual(archive.read("首次使用.txt").decode("utf-8-sig"), notes)

        with zipfile.ZipFile(out / f"VEGA-{version}-Windows-x64.zip") as archive:
            self.assertTrue({"cockpit.exe", "vega-host.exe", "cockpit-web/index.html"} <= set(archive.namelist()))
            self.assertNotIn("VEGA.exe", archive.namelist())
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
        self.files = {
            "VEGA-2.1.10-Windows-x64-Setup.exe": b"installer",
            "VEGA-2.1.10-Windows-x64.zip": b"windows",
            "VEGA-2.1.10-StreamDeck-MK2.zip": b"deck",
            "VEGA-2.1.10-Android.apk": b"android",
        }
        sums = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in self.files.items())
        self.files["SHA256SUMS"] = sums.encode()
        self.outputs = dict(zip(("11", "12", "13", "14", "15"), self.files.values(), strict=True))
        env = {
            "GITHUB_REPOSITORY": "owner/project",
            "GITHUB_SHA": SHA,
            "GITHUB_REF": MAIN,
            "GITHUB_EVENT_NAME": "push",
            "VERSION": "2.1.10",
            "ARTIFACT_IDS": ",".join(self.outputs),
            "SUMS_DIGEST": hashlib.sha256(sums.encode()).hexdigest(),
            "NOTES": "## 本次更新（v2.1.10）\n\n- 修复告警\n- 改进仪表\n\n## 下载与安装\n\n说明",
        }
        self.enterContext(patch.dict(os.environ, env))
        self.previous = "2.1.9"
        self.head = SHA
        self.current = "2.1.10"
        self.relation = "ahead"
        self.releases = [[{"tag_name": "v2.1.9", "draft": False, "prerelease": False}]]
        self.tags = []
        self.created = []
        self.enterContext(patch("subprocess.check_output", side_effect=self.read))
        self.enterContext(patch("subprocess.run", side_effect=self.create))

    def read(self, command):
        self.assertEqual(command[:2], ["gh", "api"])
        path = command[2].removeprefix("repos/owner/project/")
        if path.startswith("actions/artifacts/"):
            return self.outputs[path.split("/")[2]]
        if path.startswith("contents/"):
            ref = path.split("?ref=")[1]
            version = {BEFORE: self.previous, self.head: self.current}[ref]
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
        self.assertEqual(command[:4], ["gh", "release", "create", "v2.1.10"])
        self.assertEqual(command[command.index("--target") + 1], SHA)
        self.assertEqual(command[command.index("--notes") + 1], os.environ["NOTES"])
        self.assertEqual({Path(p).name: Path(p).read_bytes() for p in command[-len(self.files):]}, self.files)
        self.created.append(command)

    def test_numeric_increase_across_whole_push(self):
        for old in ("2.1.9", "2.0.99", "1.9.99"):
            self.previous = old
            self.assertEqual(publish.plan(PUSH), "publish")
        for old in ("2.1.10", "2.1.11", "2.2.0"):
            self.previous = old
            self.assertEqual(publish.plan(PUSH), "skip")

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

    def test_exact_assets_and_original_commit_even_after_docs_push(self):
        self.head = "c" * 40
        self.tags = [{"ref": "refs/tags/v2.1.100"}]
        publish.release("publish")
        self.assertIn("--latest", self.created[0])
        self.assertNotIn("--draft", self.created[0])

    def test_manual_draft_stays_private(self):
        with patch.dict(os.environ, GITHUB_EVENT_NAME="workflow_dispatch"):
            mode = publish.plan({"inputs": {"create_draft": "true"}})
            self.assertEqual(mode, "draft")
            publish.release(mode)
        self.assertIn("--draft", self.created[0])
        self.assertNotIn("--latest", self.created[0])

    def test_no_replacement_or_older_latest(self):
        for tag in ("v2.1.10", "v2.1.11"):
            self.releases[1:] = [[{"tag_name": tag, "draft": False, "prerelease": False}]]
            publish.release("publish")
        self.assertFalse(self.created)

    def test_unfinished_release_or_tag_requires_manual_review(self):
        for draft in (True, False):
            self.releases[1:] = [[{"tag_name": "v2.1.10", "draft": draft, "prerelease": not draft}]]
            with self.assertRaisesRegex(RuntimeError, "v2.1.10"):
                publish.release("publish")
        self.releases = [[]]
        self.tags = [{"ref": "refs/tags/v2.1.10"}]
        with self.assertRaisesRegex(RuntimeError, "v2.1.10"):
            publish.release("publish")
        self.assertFalse(self.created)

    def test_newer_or_rewritten_main_blocks_stale_job(self):
        self.head = "c" * 40
        self.current = "2.1.11"
        publish.release("publish")
        self.current = "2.1.10"
        self.relation = "diverged"
        publish.release("publish")
        self.assertFalse(self.created)

    def test_missing_or_mismatched_updates_never_reach_github(self):
        notes = os.environ["NOTES"]
        for body in (
            "", "安装说明", notes.replace("v2.1.10", "v2.1.1"),
            notes.replace("- 修复告警\n- 改进仪表", ""), notes.replace("- 修复告警\n- 改进仪表", "- "),
            notes.split("\n\n## 下载与安装")[0],
        ):
            with self.subTest(body=body), patch.dict(os.environ, NOTES=body), self.assertRaises(ValueError):
                publish.release("publish")
        self.assertEqual(len(self.created), 0)

    def test_wrong_or_missing_assets_fail_before_creation(self):
        for artifact in self.outputs:
            with patch.dict(self.outputs, {artifact: b"wrong"}), self.assertRaises(ValueError):
                publish.release("publish")
        with patch.dict(os.environ, ARTIFACT_IDS="11,12,"), self.assertRaises(ValueError):
            publish.release("publish")
        self.assertFalse(self.created)
