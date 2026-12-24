# Reproducibility

Releases are reproduced and attested by [GitHub Actions](https://github.com/VityaSchel/native-passkey/attestations).

## Verifying a release

Needs an Apple silicon Mac with Xcode 27.0 (27A266a) and GnuPG, no certificate or Apple account. If that Xcode isn't `/Applications/Xcode.app`, set `DEVELOPER_DIR` to its `Contents/Developer` folder.

```sh
curl https://git.hloth.dev/hloth.gpg | gpg --import
git verify-tag refs/tags/v1.0.2
git checkout refs/tags/v1.0.2
scripts/verify.sh /path/to/native-passkey-v1.0.2-macos.zip
```

Tags and the block in each release's notes are signed with the key 036F7D224297D873A4FCE9DA299E9A450132A28C (`gpg --verify`). The version, commit and SHA-256 that `verify.sh` prints must match that block. `verify.sh` rebuilds the commit and:

1. requires the app and its helper to carry this build's identifiers and entitlements (plus the team's app ID), the hardened runtime and the default Developer ID requirement of the maintainer's team
2. copies the published signatures, provisioning profile and notarization ticket onto the rebuild, without comparing the profile's and ticket's content
3. compares `Assets.car` by its renditions, ignoring the random file names `actool` writes into it and the bytes between renditions
4. requires every other file, every mode and the zip itself to match byte for byte
5. requires notarization under the maintainer's team, with a valid ticket in the app

## Pinned inputs

| Input | Pinned by |
| --- | --- |
| Compiler, linker, SDK, `actool` | Xcode build 27A266a, checked by the scripts |
| Source | `git archive` of the commit, without global or system Git config and attributes |
| Dependencies | none |
| Build path | `/private/tmp/native-passkey-release` |
| `BuildMachineOSBuild` | the SDK build |
| Tools and environment | `PATH` of `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`; `env -i` with `TZ=UTC`, `LC_ALL=C` and, for `xcodebuild`, `HOME`, `DEVELOPER_DIR` and `SOURCE_DATE_EPOCH` |
| Timestamps | the commit time |
| File modes | `755` for folders and executables, `644` otherwise |
| Zip | sorted entries, no extra fields (`zip -X -y -9`) |

The zip holds nothing about whoever built it, such as a user name, home path, host name or hardware ID; `release.sh` refuses to produce one that does. Only the copyright, the bundle ID, the team ID, the repository link, the signature and the profile name the maintainer.

## Building a release

Needs a clean working tree, Xcode 27.0 (27A266a), a Developer ID Application certificate in the keychain, a Developer ID provisioning profile with the HID virtual device capability downloaded in Xcode, and notarytool credentials saved as the keychain profile `native-passkey`.

```sh
scripts/release.sh [commit or tag]
```

It runs the tests, builds, scans for identifying data, signs, notarizes, staples and writes the zip to `releases/`. `--app-store` writes a Mac App Store `.pkg` instead, with Apple Distribution and Mac Installer Distribution certificates and a Mac App Store profile. Apple signs it again, so it can't be verified.

Push the tag and wait until GitHub has built it. `scripts/release-notes.sh <tag>` then checks that `release.sh` made the zip from that tag and, with `gh`, that GitHub built the same app. Only then it signs the zip's SHA-256 with GnuPG and writes the part of the release notes below the changelog to `releases/`. GitHub waits up to 5 hours for the published release, compares its zip with the build and attests it. If you publish later, re-run its failed jobs.

## Limits

- `codesign`, `zip`, `ditto` and `assetutil` come with macOS and can't be pinned, so `verify.sh` may reject a correct release on a macOS other than 27.
- `release.sh` and `verify.sh` share `/private/tmp/native-passkey-release`, so run one at a time. Remove a stale `/private/tmp/native-passkey-release.lock` with `rmdir`.
