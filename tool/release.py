"""Release metadata, signer checks and packaging; Python standard library only."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess


# Verified against the published v1.0.2-beta.5 ARM64 APK (not a private key).
SIGNER_SHA256 = "cff87aada124a09643fa8c690ab4f98768c9ede6d0286b319c066f81a1a051e0"
APPLICATION_ID = "com.abhranil.ledgerly"
ABI_OFFSET = 2000


def metadata(pubspec: Path, mode: str, ref: str = "") -> dict:
    text = pubspec.read_text(encoding="utf-8")
    match = re.search(r"^version:\s*([^\s#]+)\s*(?:#.*)?$", text, re.MULTILINE)
    version = match[1].strip("\"'") if match else ""
    parsed = re.fullmatch(
        r"((?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)"
        r"(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?)\+([1-9]\d*)", version
    )
    if not parsed or any(p.isdigit() and len(p) > 1 and p[0] == "0"
                         for p in (parsed[2] or "").split(".")):
        raise ValueError("pubspec.yaml must contain SemVer+positiveBuildNumber")
    name, prerelease, number = parsed.groups()
    number = int(number)
    if number + ABI_OFFSET > 2100000000:
        raise ValueError("Build number plus ARM64 offset exceeds Android's limit")
    tag = f"v{name}"
    if mode == "release" and ref != tag:
        raise ValueError(f"Tag must match pubspec.yaml exactly: {tag}")
    return {"name": name, "tag": tag, "build_number": str(number),
            "universal_build_number": str(number + ABI_OFFSET),
            "installed_code": str(number + ABI_OFFSET),
            "prerelease": str(bool(prerelease)).lower(), "mode": mode}


def github_output(values: dict, filename: str | None) -> None:
    if filename:
        with open(filename, "a", encoding="utf-8") as output:
            output.writelines(f"{key}={value}\n" for key, value in values.items())


def prepare_signing(directory: Path, env: dict) -> Path:
    names = ("ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD",
             "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD")
    missing = [name for name in names if not env.get(name)]
    if missing:
        raise ValueError("Configure repository signing secrets: " + ", ".join(missing))
    key = directory / "ledgerly-release.jks"
    key.write_bytes(base64.b64decode(env[names[0]], validate=True))
    key.chmod(0o600)
    # Password is read from the environment, never passed in the argument list.
    certificate = subprocess.run(
        ["keytool", "-exportcert", "-keystore", str(key), "-alias", env["ANDROID_KEY_ALIAS"],
         "-storepass:env", "ANDROID_KEYSTORE_PASSWORD"],
        check=True, capture_output=True, env=env,
    ).stdout
    if hashlib.sha256(certificate).hexdigest() != SIGNER_SHA256:
        raise ValueError("Keystore certificate differs from the published Ledgerly APK")
    return key


def verify_badging(output: str, version: str, code: str) -> None:
    package = re.search(r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'",
                        output, re.MULTILINE)
    if not package or package.groups() != (APPLICATION_ID, code, version):
        raise ValueError("APK package, version name or installed version code is incorrect")


def verify_signer(output: str) -> None:
    certificates = re.findall(r"Signer #\d+ certificate SHA-256 digest: ([0-9a-fA-F]+)", output)
    if [c.lower() for c in certificates] != [SIGNER_SHA256]:
        raise ValueError("APK is not signed with the published Ledgerly release certificate")


def file_sha256(path: Path) -> str:
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def package_apks(info: dict, apk_dir: Path, output: Path, tools: Path, commit: str) -> None:
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Expected a full source commit SHA")
    # Refuse stale outputs: no accidental mixing of a previous build's assets.
    if output.exists() and any(output.iterdir()):
        raise ValueError("Package output directory must be empty")
    output.mkdir(parents=True, exist_ok=True)
    stem = info["tag"] if info["mode"] == "release" else f"ci-{commit[:12]}"
    suffix = ".bat" if os.name == "nt" else ""
    files = []
    for filename, label in (("app-arm64-v8a-release.apk", "arm64"),
                            ("app-release.apk", "universal")):
        apk = apk_dir / filename
        badging = subprocess.run([str(tools / ("aapt.exe" if os.name == "nt" else "aapt")),
                                  "dump", "badging", str(apk)],
                                 check=True, capture_output=True, text=True).stdout
        verify_badging(badging, info["name"], info["installed_code"])
        signed = subprocess.run([str(tools / f"apksigner{suffix}"), "verify", "--print-certs", str(apk)],
                                check=True, capture_output=True, text=True).stdout
        if info["mode"] == "release":
            verify_signer(signed)
        target = output / f"ledgerly-{stem}-{label}.apk"
        shutil.copyfile(apk, target)
        files.append(target)
    record = {**info, "source_commit": commit, "application_id": APPLICATION_ID,
              "signer_sha256": SIGNER_SHA256 if info["mode"] == "release" else "CI debug key; testing only"}
    manifest = output / "release-metadata.json"
    manifest.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    files.append(manifest)
    (output / "SHA256SUMS").write_text("".join(
        f"{file_sha256(path)}  {path.name}\n"
        for path in files
    ), encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["metadata", "prepare-signing", "build", "package", "clean-signing"])
    parser.add_argument("--mode", choices=["ci", "release"], default="ci")
    parser.add_argument("--pubspec", type=Path, default=Path("pubspec.yaml"))
    args = parser.parse_args()
    if args.command == "clean-signing":
        (Path(os.environ["RUNNER_TEMP"]) / "ledgerly-release.jks").unlink(missing_ok=True)
        return
    info = metadata(args.pubspec, args.mode, os.environ.get("GITHUB_REF_NAME", ""))
    if args.command == "metadata":
        github_output(info, os.environ.get("GITHUB_OUTPUT"))
        print(json.dumps(info))
    elif args.command == "prepare-signing":
        key = prepare_signing(Path(os.environ["RUNNER_TEMP"]), dict(os.environ))
        github_output({"ANDROID_KEYSTORE_PATH": str(key)}, os.environ["GITHUB_ENV"])
    elif args.command == "build":
        if args.mode == "release" and os.environ.get("LEDGERLY_REQUIRE_RELEASE_SIGNING") != "true":
            raise ValueError("Signed builds require LEDGERLY_REQUIRE_RELEASE_SIGNING=true")
        flutter = "flutter.bat" if os.name == "nt" else "flutter"
        common = [flutter, "build", "apk", "--release", "--no-pub", "--build-name", info["name"]]
        subprocess.run([*common, "--split-per-abi", "--target-platform", "android-arm64",
                        "--build-number", info["build_number"]], check=True)
        subprocess.run([*common, "--build-number", info["universal_build_number"]], check=True)
    elif args.command == "package":
        package_apks(info, Path("build/app/outputs/flutter-apk"), Path("dist"),
                     Path(os.environ["ANDROID_HOME"]) / "build-tools/36.0.0", os.environ["GITHUB_SHA"])


if __name__ == "__main__":
    try:
        main()
    except (ValueError, subprocess.CalledProcessError) as error:
        # No stdout/stderr from keytool: it may contain sensitive input metadata.
        raise SystemExit(str(error)) from None
