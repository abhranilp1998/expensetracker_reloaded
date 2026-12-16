# GitHub Android CI/CD

The Flutter CI workflow runs analysis, Flutter tests, release-tooling tests and
Android release-mode APK builds for PRs, pushes to master and manual runs.
Download test APKs from the `android-<commit>` workflow artifact. These use a CI
debug key, are labelled `ci-...`, and are for testing on a separate install/device;
they cannot update a phone installation signed with the production key.

Pushing a `v...` tag runs the same checks, builds signed ARM64 and universal APKs,
verifies their package/version/certificate, and publishes a GitHub Release with
SHA256SUMS and source/version metadata. A prerelease version such as beta.6 is
marked prerelease and does not replace the latest stable release. Existing
published releases are never overwritten. Workflow actions and Flutter are pinned.

## One-time signing setup

No repository signing secrets were configured when this workflow was added.
In GitHub repository Settings → Secrets and variables → Actions, add:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64 of the **existing** Ledgerly release keystore |
| `ANDROID_KEYSTORE_PASSWORD` | Its store password |
| `ANDROID_KEY_ALIAS` | Its signing alias |
| `ANDROID_KEY_PASSWORD` | Its key password |

Use the original key, not a newly generated key. The workflow verifies certificate
SHA-256 `cff87aada124a09643fa8c690ab4f98768c9ede6d0286b319c066f81a1a051e0`,
checked against the published v1.0.2-beta.5 ARM64 APK. A missing or different
keystore blocks publishing. Signing material is decoded into the runner's temporary
directory, removed even when the build fails, and never uploaded in artifacts.
Passwords are passed via environment variables, not command-line arguments.

Do not put signing files/passwords into Git. Back up the original keystore securely.
The existing ignored `android/key.properties` still supports local release builds.
CI sets `LEDGERLY_REQUIRE_RELEASE_SIGNING=true` on tag builds so publishing cannot
silently fall back to the debug key.

## Cut a release

1. Merge the tested code and workflow through the existing PR stack into master.
   The release workflow can also run from an explicitly tagged feature commit;
   tag only the reviewed commit you intend to distribute.
2. Update `pubspec.yaml` and CHANGELOG. Use a new version and increase the build
   number. For example, after `1.0.2-beta.5+2040`, use `1.0.2-beta.6+2041`.
3. Commit/push and wait for CI and phone acceptance checks.
4. Push an annotated tag matching the version name exactly:

   ```powershell
   git tag -a v1.0.2-beta.6 -m 'Ledgerly 1.0.2-beta.6'
   git push origin v1.0.2-beta.6
   ```

5. Watch Flutter CI in Actions. Once its checks, signed builds and verification
   pass, the publish job creates the Release. Check `SHA256SUMS`, source commit
   and signer in `release-metadata.json`, then verify an in-place phone upgrade.

The tag must match pubspec; manually dispatching a workflow builds test APKs only.
The workflow is not automatically installed on master by opening a draft PR.
No release tag is created merely by pushing the implementation branch.

## Version code compatibility

Flutter adds 2000 to the pubspec build number for an ARM64 split APK. The workflow
builds the universal APK with that same effective number. Both APKs therefore
report `pubspec build + 2000`, and can replace each other on compatible devices.
The verifier rejects a mismatched package, name or installed code. Keep increasing
the pubspec build number across beta and stable versions; do not reset it to 1.

Android's version-code limit is checked before building. Existing beta.5 APKs used
different numbers for universal and ARM64; future numbers must exceed whichever
version is installed. The helper's example beta.6 code is 4041 for both artifacts.

## Local checks and failure recovery

```powershell
python -m unittest discover -s tool/tests -v
python tool/release.py metadata
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub --reporter expanded
```

If signing fails, fix the original-keystore secrets and rerun the failed workflow.
If a release was already published, cut a new version instead of replacing its
assets. Never uninstall or clear application data to work around a signature or
version mismatch. Physical-phone upgrade/notifications acceptance remains a
separate check from hosted CI. There is no Play Store upload in this pipeline.
