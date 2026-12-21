"""Exercise the release decision and GitHub CLI boundary without making network requests."""

import hashlib
import json
import os
import unittest
from pathlib import Path
from unittest.mock import patch

import publish

BEFORE = "a" * 40
SHA = "b" * 40
PUSH = dict(before=BEFORE, after=SHA, forced=False, deleted=False, created=False)
MAIN = "refs/heads/main"


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.files = {"VEGA-2.1.10-Windows-x64.zip": b"windows", "VEGA-2.1.10-StreamDeck-MK2.zip": b"deck"}
        sums = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in self.files.items())
        self.files["SHA256SUMS"] = sums.encode()
        self.outputs = dict(zip(("11", "12", "13"), self.files.values()))
        env = {
            "GITHUB_REPOSITORY": "owner/project",
            "GITHUB_SHA": SHA,
            "GITHUB_REF": MAIN,
            "GITHUB_EVENT_NAME": "push",
            "VERSION": "2.1.10",
            "ARTIFACT_IDS": "11,12,13",
            "SUMS_DIGEST": hashlib.sha256(sums.encode()).hexdigest(),
            "NOTES": "Release notes",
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
        self.assertEqual({Path(p).name: Path(p).read_bytes() for p in command[-3:]}, self.files)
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

    def test_wrong_or_missing_assets_fail_before_creation(self):
        for artifact in self.outputs:
            with patch.dict(self.outputs, {artifact: b"wrong"}), self.assertRaises(ValueError):
                publish.release("publish")
        with patch.dict(os.environ, ARTIFACT_IDS="11,12,"), self.assertRaises(ValueError):
            publish.release("publish")
        self.assertFalse(self.created)
