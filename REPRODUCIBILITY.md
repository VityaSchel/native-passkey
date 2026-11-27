# Native Passkey Reproducibility

Reproducibility verifies that a released artifact was built from a given source code snapshot. Anyone with the pinned Xcode on an Apple silicon Mac can rebuild a release from its commit and compare it with the published zip, so you trust the code rather than whoever built it.

## What is reproducible

- **Canonical builder:** macOS 27 on Apple silicon with Xcode 27.0 (27A266a)
- **Official releases:** built locally by the maintainer with `scripts/release.sh`, not attested
- **Artifact:** `native-passkey-v<version>-macos.zip`, Apple silicon only, signed with the maintainer's Developer ID and the hardened runtime, notarized, with the ticket stapled

Apart from the signature, the provisioning profile, the ticket and the icon catalog's random names, the zip does not depend on where the repository is cloned or who builds it. The build contains nothing about the person who built it, such as a user name, home path, host name or hardware ID, and `scripts/release.sh` refuses to produce a zip that does. The copyright line, the bundle ID and the identifiers derived from it, the repository link, the Developer ID signature and the profile are the only parts that name the maintainer or their team.

## Pinned inputs

| Input | Where it's pinned |
| --- | --- |
| Swift compiler, linker, macOS SDK, `actool` | Xcode build `27A266a`, checked by `scripts/release.sh` |
| Source tree | the commit, exported with `git archive` without your global and system Git config |
| Dependencies | none |
| Build path | `/private/tmp/native-passkey-release` |
| `BuildMachineOSBuild` in `Info.plist` | the SDK build instead of the builder's macOS build |
| Command line tools | `/usr/bin`, `/bin`, `/usr/sbin` and `/sbin` only |
| Environment of `xcodebuild` and `zip` | reset with `env -i` to `PATH`, `TZ=UTC` and `LC_ALL=C`, for `xcodebuild` also `HOME`, `DEVELOPER_DIR` and `SOURCE_DATE_EPOCH` |
| Timestamps | the commit time |
| File modes | `755` for folders and executables, `644` for the rest |
| Zip layout | sorted entries, no extra fields (`zip -X -y -9`) |

`codesign`, `zip`, `ditto` and `assetutil` come from macOS itself and cannot be pinned, so a later macOS can make a correct release fail. The build always runs at the same absolute path, because Swift and the linker record it.

## Building a release

You need a clean working tree, Xcode 27A266a, and once:

1. a Developer ID Application certificate in the login keychain (for the App Store: Apple Distribution and Mac Installer Distribution)
2. a Developer ID (or Mac App Store) provisioning profile for the app with the HID virtual device capability, downloaded in Xcode
3. notary credentials: `xcrun notarytool store-credentials native-passkey`

```sh
scripts/release.sh # or scripts/release.sh <commit or tag>
```

The script exports the commit, runs the tests, archives the Release build, signs it ad hoc, zips it and scans it for identifying data. It then signs the app with Developer ID, notarizes it, staples the ticket and zips it again the same way. The zip is copied to `releases/`.

`scripts/release.sh --app-store` signs the same build for the Mac App Store instead and writes a `.pkg`. Apple signs it again, so it can't be verified like the zip.

## Verifying a release

```sh
git verify-tag v1.0.0
git checkout v1.0.0
scripts/verify.sh /path/to/native-passkey-v1.0.0-macos.zip
```

The tag must be signed with the key 036F7D224297D873A4FCE9DA299E9A450132A28C.

`verify.sh` needs neither the certificate nor an Apple account. It rebuilds the commit, unpacks both zips and:

1. requires the published app and its helper to be signed with the identifiers of this build, the default Developer ID requirement of the maintainer's team, the hardened runtime and the rebuild's entitlements, plus only the maintainer's team and app
2. copies the published signature, provisioning profile and ticket onto the rebuild, at the place where the rebuild's code ends, and sets the signature segment's size to its file size rounded up to a page, because `codesign_allocate` and `codesign` round it differently. The content of the profile and the ticket is not compared
3. compares `Assets.car` by size and content
4. requires every other file and mode to match byte for byte, and the published signature to be valid
5. zips the rebuild and requires the published zip to match it byte for byte
6. requires the published app to be notarized under the maintainer's team

## Known limits

- Only Xcode 27A266a reproduces the release.
- `actool` writes a different `Assets.car` on every build, because it names the icon's fallback image after a random temporary file. `verify.sh` compares the list of renditions and a hash of each, with the random names blanked, but not the bytes between them.
- The scripts wipe and reuse `/private/tmp/native-passkey-release`, so only one runs at a time. A killed run can leave `/private/tmp/native-passkey-release.lock` behind; remove it with `rmdir`.
