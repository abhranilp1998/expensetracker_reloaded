import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("release", Path(__file__).parents[1] / "release.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.pubspec = self.root / "pubspec.yaml"
        self.pubspec.write_text("name: ledgerly\nversion: 1.0.2-beta.6+2041\n", encoding="utf-8")

    def test_release_tag_and_abi_codes_match_and_ci_never_publishes(self):
        info = release.metadata(self.pubspec, "release", "v1.0.2-beta.6")
        self.assertEqual(info["prerelease"], "true")
        self.assertEqual(int(info["build_number"]) + 2000, int(info["universal_build_number"]))
        self.assertEqual(info["installed_code"], "4041")
        self.assertEqual(release.metadata(self.pubspec, "ci", "feature/branch")["mode"], "ci")
        with self.assertRaisesRegex(ValueError, "Tag must match"):
            release.metadata(self.pubspec, "release", "v1.0.2")

    def test_stable_version_and_invalid_versions(self):
        self.pubspec.write_text("version: '1.0.2+2042' # stable\n", encoding="utf-8")
        self.assertEqual(release.metadata(self.pubspec, "release", "v1.0.2")["prerelease"], "false")
        for version in ("1.0.2", "1.0.2+0", "1.0.2+2100000000", "01.0.2+5", "1.0.2-beta.01+5",
                        "1.0.2+1\nINJECTED=value"):
            # The last case is a separate YAML field, not a version/output value.
            self.pubspec.write_text("version: " + version + "\n", encoding="utf-8")
            if "\n" in version:
                self.assertNotIn("INJECTED", json.dumps(release.metadata(self.pubspec, "ci")))
            else:
                with self.subTest(version=version), self.assertRaises(ValueError):
                    release.metadata(self.pubspec, "ci")

    def test_metadata_and_installed_package_must_match(self):
        good = "package: name='com.abhranil.ledgerly' versionCode='4041' versionName='1.0.2-beta.6'"
        release.verify_badging(good, "1.0.2-beta.6", "4041")
        for changed in (good.replace("4041", "2041"), good.replace("ledgerly", "wrong"),
                        good.replace("beta.6", "beta.5")):
            with self.assertRaises(ValueError):
                release.verify_badging(changed, "1.0.2-beta.6", "4041")

    def test_debug_or_multiple_signers_cannot_be_published(self):
        good = f"Signer #1 certificate SHA-256 digest: {release.SIGNER_SHA256}\n"
        release.verify_signer(good)
        for output in ("", "Signer #1 certificate SHA-256 digest: " + "a" * 64,
                       good + good.replace("#1", "#2")):
            with self.assertRaises(ValueError):
                release.verify_signer(output)

    def test_missing_or_wrong_signing_material_fails_before_build(self):
        with self.assertRaisesRegex(ValueError, "signing secrets"):
            release.prepare_signing(self.root, {})
        self.assertFalse((self.root / "ledgerly-release.jks").exists())
        env = {"ANDROID_KEYSTORE_BASE64": base64.b64encode(b"keystore").decode(),
               "ANDROID_KEYSTORE_PASSWORD": "test-store-pass", "ANDROID_KEY_PASSWORD": "test-key-pass",
               "ANDROID_KEY_ALIAS": "ledgerly"}
        with patch.object(release.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, stdout=b"wrong-cert")) as run:
            with self.assertRaisesRegex(ValueError, "differs"):
                release.prepare_signing(self.root, env)
            self.assertNotIn(env["ANDROID_KEYSTORE_PASSWORD"], run.call_args.args[0])
            self.assertIn("-storepass:env", run.call_args.args[0])

    def test_packaging_validates_both_apks_and_hashes_only_public_artifacts(self):
        info = release.metadata(self.pubspec, "release", "v1.0.2-beta.6")
        apks = self.root / "apks"
        apks.mkdir()
        (apks / "app-arm64-v8a-release.apk").write_bytes(b"arm64")
        (apks / "app-release.apk").write_bytes(b"universal")
        output = self.root / "dist"

        def command(args, **kwargs):
            text = ("package: name='com.abhranil.ledgerly' versionCode='4041' versionName='1.0.2-beta.6'"
                    if "badging" in args else f"Signer #1 certificate SHA-256 digest: {release.SIGNER_SHA256}")
            return subprocess.CompletedProcess(args, 0, stdout=text)

        with patch.object(release.subprocess, "run", side_effect=command):
            release.package_apks(info, apks, output, self.root, "a" * 40)
            with self.assertRaisesRegex(ValueError, "empty"):
                release.package_apks(info, apks, output, self.root, "a" * 40)
        self.assertEqual(len(list(output.glob("*.apk"))), 2)
        for line in (output / "SHA256SUMS").read_text().splitlines():
            checksum, name = line.split("  ")
            self.assertEqual(hashlib.sha256((output / name).read_bytes()).hexdigest(), checksum)
        record = json.loads((output / "release-metadata.json").read_text())
        self.assertEqual(record["source_commit"], "a" * 40)
        self.assertEqual(record["signer_sha256"], release.SIGNER_SHA256)
        self.assertEqual({p.suffix for p in output.iterdir()}, {".apk", ".json", ""})


if __name__ == "__main__":
    unittest.main()
