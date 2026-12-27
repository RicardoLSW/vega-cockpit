"""Update signing key, Ed25519 manifest signature and workflow isolation checks."""

import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import release

ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"
SCRIPTS = ROOT / "scripts"


def find_openssl():
    """Prefer an OpenSSL 3+ CLI; macOS /usr/bin/openssl is LibreSSL and cannot verify Ed25519."""
    candidates = [
        "/opt/homebrew/bin/openssl",
        "/opt/homebrew/opt/openssl@3/bin/openssl",
        "/usr/local/opt/openssl@3/bin/openssl",
        "/usr/local/bin/openssl",
        "/usr/bin/openssl",
    ]
    found = shutil.which("openssl")
    if found:
        candidates.append(found)
    for candidate in candidates:
        if not os.path.isfile(candidate):
            continue
        try:
            version = subprocess.run(
                [candidate, "version"], capture_output=True, text=True, timeout=10
            ).stdout
        except OSError:
            continue
        parts = version.split()
        if len(parts) >= 2 and parts[0] == "OpenSSL":
            try:
                if int(parts[1].split(".")[0]) >= 3:
                    return Path(candidate)
            except ValueError:
                pass
    return None


OPENSSL = find_openssl()
OPENSSL_PATH = (
    f"{OPENSSL.parent}{os.pathsep}{os.environ.get('PATH', '')}" if OPENSSL else os.environ.get("PATH", "")
)


def openssl_run(*args, **kwargs):
    return subprocess.run(
        [str(OPENSSL), *args], check=True, env=dict(os.environ, PATH=OPENSSL_PATH), **kwargs
    )


def make_key(folder):
    """Create a throwaway Ed25519 key pair; return (PKCS#8 DER path, public base64, fingerprint)."""
    Path(folder).mkdir(parents=True, exist_ok=True)
    key = Path(folder) / "update-key.der"
    openssl_run("genpkey", "-algorithm", "ED25519", "-outform", "DER", "-out", str(key))
    spki = subprocess.check_output(
        [str(OPENSSL), "pkey", "-inform", "DER", "-in", str(key), "-passin", "pass:",
         "-pubout", "-outform", "DER"],
        env=dict(os.environ, PATH=OPENSSL_PATH),
    )
    raw = spki[-32:]
    return key, base64.b64encode(raw).decode("ascii"), hashlib.sha256(raw).hexdigest()


def sign_manifest(private_der, manifest, signature):
    Path(manifest).parent.mkdir(parents=True, exist_ok=True)
    openssl_run(
        "pkeyutl", "-sign", "-inkey", str(private_der), "-keyform", "DER",
        "-rawin", "-in", str(manifest), "-out", str(signature),
    )


def section(text, name):
    lines = text.splitlines()
    start = next(i for i, line in enumerate(lines) if line == f"  {name}:")
    end = next(
        (i for i in range(start + 1, len(lines)) if re.match(r"^  [A-Za-z0-9_-]+:$", lines[i])),
        len(lines),
    )
    return "\n".join(lines[start:end])


def step(text, job, name):
    lines = section(text, job).splitlines()
    marker = f"      - name: {name}"
    start = next(i for i, line in enumerate(lines) if line == marker)
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("      - ")), len(lines))
    return "\n".join(lines[start:end])


@unittest.skipUnless(OPENSSL, "Requires OpenSSL 3+ for Ed25519 signing and verification")
class UpdateKeyTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, PATH=OPENSSL_PATH))
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.private, self.public, self.fingerprint = make_key(self.root)

    def test_public_key_must_be_32_raw_ed25519_bytes_in_standard_base64(self):
        self.assertEqual(release.normalize_public_key(f"  {self.public}\n"), self.public)
        self.assertEqual(release.public_key_fingerprint(self.public), self.fingerprint)
        raw = b"\xfb" * 32
        url_safe = base64.urlsafe_b64encode(raw).decode("ascii").rstrip("=")
        for bad in (
            "", "  ", self.public[:-2], self.public + "AAAA",
            "-----BEGIN PUBLIC KEY-----\n" + self.public + "\n-----END PUBLIC KEY-----",
            url_safe, self.public[:10] + " " + self.public[10:],
            base64.b64encode(b"\0" * 31).decode("ascii"), base64.b64encode(b"\0" * 33).decode("ascii"),
            base64.b64encode(b"\0" * 32).decode("ascii")[:-2] + "==",  # non-canonical trailing bits
            None, 123,
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                release.normalize_public_key(bad)

    def test_public_key_artifact_round_trip_and_tamper_rejection(self):
        path = self.root / release.PUBLIC_KEY_ARTIFACT
        doc = release.write_update_key(path, self.public)
        self.assertEqual(path.read_bytes().decode("ascii").strip(), json.dumps(doc, sort_keys=True, separators=(",", ":")))
        self.assertEqual(doc, {"algorithm": "Ed25519", "public_key": self.public, "sha256": self.fingerprint})
        self.assertEqual(release.read_update_key(path), doc)
        for change in (dict(sha256="0" * 64), dict(algorithm="RSA"), dict(public_key="A" * 44),
                       dict(public_key=base64.b64encode(b"\0" * 32).decode("ascii"))):
            with self.subTest(change=change):
                path.write_text(json.dumps(dict(doc, **change)), encoding="ascii")
                with self.assertRaises(ValueError):
                    release.read_update_key(path)
        path.write_text(json.dumps(dict(doc, extra=True)), encoding="ascii")
        with self.assertRaises(ValueError):
            release.read_update_key(path)

    def test_missing_openssl_explains_local_prerequisite(self):
        with patch.dict(os.environ, PATH=str(self.root)), self.assertRaisesRegex(ValueError, 'OpenSSL 3'):
            release.verify_manifest_signature(self.public, b'fixture', bytes(64))

    def test_manifest_signature_verifies_only_exact_bytes_and_64_byte_signatures(self):
        manifest = b"a" * 64 + b"  VEGA-2.1.10-Windows-x64.zip\n"
        msg = self.root / "SHA256SUMS"
        msg.write_bytes(manifest)
        sig = self.root / "SHA256SUMS.sig"
        sign_manifest(self.private, msg, sig)
        signature = sig.read_bytes()
        self.assertEqual(len(signature), 64)
        self.assertTrue(release.verify_manifest_signature(self.public, manifest, signature))
        for changed in (manifest + b"\n", manifest[:-1], manifest.replace(b"\n", b"\r\n")):
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                release.verify_manifest_signature(self.public, changed, signature)
        for bad_sig in (signature[:-1], signature + b"\0", b"", b"x" * 64):
            with self.subTest(length=len(bad_sig)), self.assertRaises(ValueError):
                release.verify_manifest_signature(self.public, manifest, bad_sig)
        other = self.root / "other.der"
        openssl_run("genpkey", "-algorithm", "ED25519", "-outform", "DER", "-out", str(other))
        raw = subprocess.check_output(
            [str(OPENSSL), "pkey", "-inform", "DER", "-in", str(other), "-passin", "pass:",
             "-pubout", "-outform", "DER"], env=dict(os.environ, PATH=OPENSSL_PATH)
        )[-32:]
        with self.assertRaises(ValueError):
            release.verify_manifest_signature(base64.b64encode(raw).decode("ascii"), manifest, signature)


def workflow_signing_script():
    """Return the exact hardened shell step, bound to the detected OpenSSL for local runs."""
    text = (WORKFLOWS / "android-sign.yml").read_text(encoding="utf8")
    body = step(text, "sign", "Sign the verified SHA256SUMS with the update key")
    script = body.split("        run: |\n", 1)[1]
    lines = [line[10:] if line.startswith("          ") else line for line in script.splitlines()]
    return "\n".join(lines).replace("/usr/bin/openssl", str(OPENSSL)) + "\n"


@unittest.skipUnless(OPENSSL and os.path.isfile("/bin/bash"), "Requires OpenSSL 3+ and bash")
class SigningStepScriptTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, PATH=OPENSSL_PATH))

    def run_step(self, secret, approved, manifest=b"a" * 64 + b"  VEGA-2.1.10-Android.apk\n"):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "vega-sign").mkdir()
        (root / "vega-sign/SHA256SUMS").write_bytes(manifest)
        env = {
            "PATH": "/usr/bin:/bin", "RUNNER_TEMP": str(root),
            "UPDATE_KEY_BASE64": secret, "APPROVED_UPDATE_KEY": approved,
        }
        result = subprocess.run(
            ["/bin/bash", "-c", workflow_signing_script()], env=env, capture_output=True, text=True,
        )
        return root, result

    @unittest.skipUnless(shutil.which('sha256sum'), 'Requires sha256sum')
    def test_workflow_appends_only_the_verified_apk_to_the_approved_three_rows(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        workspace = root / 'vega-sign'
        workspace.mkdir()
        # Substitute only the Android SDK executable. Run the actual assembly step.
        tool = root / 'build-tools/36.0.0/apksigner'
        tool.parent.mkdir(parents=True)
        cert = 'ab' * 32
        tool.write_text(f'#!/bin/sh\nprintf "%s\\n" "Signer #1 certificate SHA-256 digest: {cert}"\n')
        tool.chmod(0o700)
        checksums = b''.join(hashlib.sha256(bytes([i])).hexdigest().encode() + b'  file-' + str(i).encode() + b'\n'
                             for i in range(3))
        (workspace / 'SHA256SUMS.desktop').write_bytes(checksums)
        (workspace / 'signed.apk').write_bytes(b'fixture')
        env = dict(RUNNER_TEMP=str(root), ANDROID_HOME=str(root), VERSION='3.2.1',
                   SUMS_SHA256=hashlib.sha256(checksums).hexdigest(), CERT_SHA256=cert.upper(), PATH=os.environ['PATH'])
        text = (WORKFLOWS / 'android-sign.yml').read_text(encoding='utf8')
        body = step(text, 'sign', 'Verify the approved build and generate the final SHA256SUMS')
        script = body.split('        run: |\n', 1)[1]
        for change in ({'CERT_SHA256': '0' * 64}, {'SUMS_SHA256': '0' * 64}):
            result = subprocess.run(['/bin/bash', '-c', script], env={**env, **change}, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((workspace / 'SHA256SUMS').exists())
        result = subprocess.run(['/bin/bash', '-c', script], env=env, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        expected = checksums + hashlib.sha256(b'fixture').hexdigest().encode() + b'  VEGA-3.2.1-Android.apk\n'
        self.assertEqual((workspace / 'SHA256SUMS').read_bytes(), expected)

    def test_workflow_step_signs_the_manifest_with_a_real_ed25519_key(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        private, public, _ = make_key(root)
        secret = base64.b64encode(private.read_bytes()).decode("ascii")
        manifest = b"b" * 64 + b"  VEGA-2.1.10-Windows-x64.zip\r\n"
        run_root, result = self.run_step(secret, public, manifest)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(secret, result.stdout + result.stderr)
        signature = (run_root / "vega-sign/SHA256SUMS.sig").read_bytes()
        self.assertEqual(len(signature), 64)
        self.assertTrue(release.verify_manifest_signature(public, manifest, signature))
        # The temporary key directory and private material are removed on exit.
        self.assertEqual(sorted(p.name for p in run_root.iterdir()), ["vega-sign"])
        self.assertFalse(any("key" in p.name for p in run_root.rglob("*")))

    def test_workflow_step_rejects_a_key_that_differs_from_the_approved_public_key(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        private, _, _ = make_key(root)
        _, other_public, _ = make_key(root / "other")
        secret = base64.b64encode(private.read_bytes()).decode("ascii")
        for bad_secret, bad_public in [
            (secret, other_public),
            ("", other_public),
            ("not base64", other_public),
            (base64.b64encode(b"\0" * 32).decode("ascii"), other_public),
        ]:
            with self.subTest(bad=bad_secret[:8]):
                run_root, result = self.run_step(bad_secret, bad_public)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse((run_root / "vega-sign/SHA256SUMS.sig").exists())
                self.assertNotIn(bad_secret or "x", result.stdout + result.stderr)
                self.assertFalse(any("key" in p.name for p in run_root.rglob("*")))


class BuildKeyInjectionTests(unittest.TestCase):
    KEY = base64.b64encode(bytes(range(32))).decode("ascii")
    FINGERPRINT = hashlib.sha256(bytes(range(32))).hexdigest()

    def fake_cockpit(self, root):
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
        return cockpit, work

    def test_windows_flutter_build_gets_the_pinned_key_define(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        cockpit, work = self.fake_cockpit(root)
        calls = []
        with (
            patch.object(release, "COCKPIT", cockpit),
            patch.object(release, "check_windows", return_value={}),
            patch("shutil.which", return_value="/fake/flutter"),
            patch("subprocess.run", side_effect=lambda command, **_: calls.append(command)),
        ):
            release.build_windows(Path("protoc.zip"), work, self.KEY)
            work2 = root / "work2"
            work2.mkdir()
            release.build_windows(Path("protoc.zip"), work2)
        self.assertEqual(calls, [
            ["/fake/flutter", "build", "windows", "--release", "--no-pub", "--target", "lib/main.dart",
             f"--dart-define=VEGA_UPDATE_PUBLIC_KEY={self.KEY}"],
            ["/fake/flutter", "build", "windows", "--release", "--no-pub", "--target", "lib/main.dart"],
        ])

    def fake_package_inputs(self, root):
        runtime = root / "runtime"
        runtime.mkdir()
        for name in ("StarDeck-MK2-ZH-Yellow-v1.1.streamDeckProfile", "StarDeck-MK2-ZH-Guide.png"):
            (root / name).write_bytes(b"fixture")
        for name in ("cockpit.exe", "vega-host.exe", "data/app.so"):
            (runtime / name).parent.mkdir(exist_ok=True)
            (runtime / name).write_bytes(b"fixture")
        return runtime

    def test_release_build_pins_the_key_in_the_handoff_and_requires_it_in_actions(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        runtime = self.fake_package_inputs(root)
        version = release.version()
        patched = [
            patch.object(release, "checked_inputs", return_value=(None, None, None)),
            patch.object(release, "build_windows", return_value=runtime),
            patch.object(release, "build_mk2", return_value=(root, b"notice")),
            patch.object(release, "build_installer", side_effect=lambda bundle, target, ver: (
                target / f"VEGA-{ver}-Windows-x64-Setup.exe").write_bytes(b"installer")),
            patch.dict(os.environ, GITHUB_ACTIONS=""),
        ]
        for context in patched:
            self.enterContext(context)
        out = root / "dist-keyed"
        release.build(root, out, update_key=self.KEY)
        self.assertEqual(release.read_update_key(out / release.PUBLIC_KEY_ARTIFACT),
                         {"algorithm": "Ed25519", "public_key": self.KEY, "sha256": self.FINGERPRINT})
        local = root / "dist-local"
        release.build(root, local)
        self.assertFalse((local / release.PUBLIC_KEY_ARTIFACT).exists())
        with patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_REF="refs/heads/main"):
            with self.assertRaisesRegex(ValueError, "VEGA_UPDATE_PUBLIC_KEY"):
                release.build(root, root / "dist-ci")
        with (patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_REF="refs/heads/topic"),
              patch.object(release, "write_update_key", wraps=release.write_update_key) as write_key):
            branch = root / "dist-branch"
            release.build(root, branch)
            write_key.assert_not_called()
        self.assertFalse((branch / release.PUBLIC_KEY_ARTIFACT).exists())
        with self.assertRaisesRegex(ValueError, "Ed25519"):
            release.build(root, root / "dist-bad", update_key="not-a-key")

    def test_update_key_command_outputs_normalized_key_and_fingerprint(self):
        env = dict(os.environ, VEGA_UPDATE_PUBLIC_KEY=f" {self.KEY}\n", PATH=OPENSSL_PATH)
        result = subprocess.run(
            [sys.executable, "-I", "-X", "utf8", str(SCRIPTS / "release.py"), "update-key"],
            capture_output=True, text=True, env=env,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [f"key={self.KEY}", f"fingerprint={self.FINGERPRINT}"])
        missing = subprocess.run(
            [sys.executable, "-I", "-X", "utf8", str(SCRIPTS / "release.py"), "update-key"],
            capture_output=True, text=True, env=dict(os.environ, PATH=OPENSSL_PATH, VEGA_UPDATE_PUBLIC_KEY=""),
        )
        self.assertNotEqual(missing.returncode, 0)


class WorkflowBoundaryTests(unittest.TestCase):
    def setUp(self):
        self.build = (WORKFLOWS / "build.yml").read_text(encoding="utf8")
        self.sign = (WORKFLOWS / "android-sign.yml").read_text(encoding="utf8")
        self.windows = (WORKFLOWS / "windows.yml").read_text(encoding="utf8")

    def test_main_build_injects_one_repository_key_into_windows_and_android(self):
        key_step = step(self.build, "windows", "Check the pinned update public key")
        self.assertIn("if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'", key_step)
        self.assertIn("VEGA_UPDATE_PUBLIC_KEY: ${{ vars.VEGA_UPDATE_PUBLIC_KEY }}", key_step)
        self.assertIn("scripts/release.py update-key", key_step)
        apk_step = step(self.build, "windows", "Verify Flutter and build unsigned release APK (no signing material)")
        self.assertIn("UPDATE_PUBLIC_KEY: ${{ steps.update_key.outputs.key }}", apk_step)
        self.assertIn('--dart-define=VEGA_UPDATE_PUBLIC_KEY=$env:UPDATE_PUBLIC_KEY', apk_step)
        package_step = step(self.build, "windows", "Test Rust and build Windows x64 and MK2 packages")
        self.assertIn("VEGA_UPDATE_PUBLIC_KEY: ${{ steps.update_key.outputs.key }}", package_step)
        windows_job = section(self.build, "windows")
        self.assertIn("path: dist/UPDATE-PUBLIC-KEY.json", windows_job)
        self.assertNotIn("VEGA_UPDATE_PRIVATE_KEY_BASE64", self.build)
        self.assertNotIn("VEGA_UPDATE_PRIVATE_KEY_BASE64", self.windows)
        self.assertNotIn("secrets.", self.build)
        self.assertNotIn("secrets.", self.windows)

    def test_update_private_key_only_in_one_protected_step_before_any_project_code(self):
        self.assertNotIn("VEGA_UPDATE_PRIVATE_KEY_BASE64", self.sign.split("\njobs:\n", 1)[0])
        inspect = section(self.sign, "inspect")
        sign = section(self.sign, "sign")
        publish = section(self.sign, "publish")
        self.assertNotIn("VEGA_UPDATE_PRIVATE_KEY_BASE64", inspect)
        self.assertNotIn("VEGA_UPDATE_PRIVATE_KEY_BASE64", publish)
        self.assertEqual(self.sign.count("secrets.VEGA_UPDATE_PRIVATE_KEY_BASE64"), 1)
        self.assertEqual(self.sign.count("secrets.ANDROID_RELEASE_P12_BASE64"), 1)
        self.assertEqual(self.sign.count("secrets.ANDROID_RELEASE_PASSWORD"), 1)
        self.assertEqual(self.sign.count("environment: android-release"), 1)
        self.assertIn("environment: android-release", sign)
        self.assertNotIn("environment:", publish)
        update = step(self.sign, "sign", "Sign the verified SHA256SUMS with the update key")
        self.assertIn("UPDATE_KEY_BASE64: ${{ secrets.VEGA_UPDATE_PRIVATE_KEY_BASE64 }}", update)
        self.assertIn("PATH: /usr/bin:/bin", update)
        self.assertIn('BASH_ENV: ""', update)
        self.assertIn('LD_PRELOAD: ""', update)
        self.assertIn('OPENSSL_CONF: ""', update)
        self.assertIn("/usr/bin/openssl", update)
        self.assertIn("env -i PATH=/usr/bin:/bin HOME=\"$home\" LC_ALL=C /usr/bin/openssl", update)
        self.assertIn("op pkeyutl -sign", update)
        self.assertIn('-inkey "$key"', update)
        self.assertIn('-keyform DER', update)
        self.assertIn('-rawin', update)
        self.assertIn("umask 077", update)
        self.assertIn("unset UPDATE_KEY_BASE64", update)
        self.assertIn("rm -rf -- \"$dir\"", update)
        self.assertIn('!= "$APPROVED_UPDATE_KEY"', update)
        self.assertNotIn("python", update)
        self.assertNotIn("scripts/", update)
        self.assertNotIn("actions/checkout@", update)
        self.assertNotIn("GITHUB_ENV", update)
        self.assertNotIn("set -x", update)
        # Neither key may be present after the first project checkout.
        assemble = sign.index("- name: Verify the approved build and generate the final SHA256SUMS")
        signing = sign.index("- name: Sign the verified SHA256SUMS with the update key")
        self.assertLess(assemble, signing)
        self.assertLess(signing, sign.index("actions/checkout@"))
        self.assertNotIn("scripts/", sign[:signing])
        self.assertLess(signing, sign.index("scripts/actions_sign.py verify"))
        self.assertIn("vega-verified/SHA256SUMS.sig", sign)
        self.assertIn("sig_id: ${{ steps.upload_sig.outputs.artifact-id }}", sign)
        self.assertIn("sig_sha256: ${{ steps.verify.outputs.sig_sha256 }}", sign)

    def test_publish_job_rechecks_the_signature_without_touching_the_private_key(self):
        publish = section(self.sign, "publish")
        self.assertIn("SIGNED_SIG_ID: ${{ needs.sign.outputs.sig_id }}", publish)
        self.assertIn("VERIFIED_SIG_SHA256: ${{ needs.sign.outputs.sig_sha256 }}", publish)
        self.assertIn("scripts/actions_sign.py publish", publish)
        self.assertNotIn("secrets.", publish)
        self.assertIn("SIGNED_SIG_ID", section(self.sign, "sign") + publish)
        # Default remains sign-only unless publish_release is explicitly enabled.
        self.assertRegex(self.sign, r"publish_release:[\s\S]*?default: false")

    def test_inspect_job_binds_the_key_artifact_and_repository_variable(self):
        inspect = section(self.sign, "inspect")
        self.assertIn("UPDATE_PUBLIC_KEY: ${{ vars.VEGA_UPDATE_PUBLIC_KEY }}", inspect)
        for name in ("update_key:", "update_key_fingerprint:", "update_key_id:", "update_key_sha256:",
                     "sums_id:", "sums_sha256:", "version_code:"):
            self.assertIn(name, inspect)


if __name__ == "__main__":
    unittest.main()
