# Native Passkey

**A virtual security key for macOS.** Passkeys stay in the Secure Enclave, protected by Touch ID, Apple Watch or your login password. Works in every browser that supports security keys, including LibreWolf.

<img src="./docs/native-passkey-light.avif#gh-light-mode-only" alt="The approval dialog of Native Passkey next to a browser that asks for a security key" width="800" />
<img src="./docs/native-passkey-dark.avif#gh-dark-mode-only" alt="The approval dialog of Native Passkey next to a browser that asks for a security key" width="800" />

## Features

- [Reproducible](./REPRODUCIBILITY.md), signed, notarized, free, libre and open source
- Small, auditable codebase, hardened, tested and fuzzed
- Runs in the background after a one-time setup
- No dependencies, only Swift and Apple frameworks

## Download

- [Download zip](https://git.hloth.dev/hloth/native-passkey/releases) → drag to Applications → open

Requires macOS 15 or later on Apple silicon, not in a virtual machine. Tested on macOS 27.

To update or uninstall, first turn off Native Passkey in System Settings → General → Login Items & Extensions (→ Background App Activity on macOS 27) and quit it if its window is open. To update, replace the app, open it and turn it on again. To uninstall, delete your passkeys in the app before you turn it off, then move it to the Trash.

> [!TIP]
> Firefox and Zen show macOS's own passkey sheet first. To skip it, set `security.webauthn.enable_macos_passkeys` to `false` in `about:config` and restart the browser. It then can't use passkeys from iCloud Keychain or a phone.

> [!WARNING]
> Private keys never leave this Mac's Secure Enclave. There is no export, backup or sync, so keep another way to sign in.

<details>
<summary>Why it needs "Device Control and Data Access" ("Accessibility" before macOS 27)</summary>

macOS requires this permission for every app that adds a virtual HID device, even one that can't type or click. It also lets an app control your Mac, which is far more than a security key needs. Native Passkey:

- adds one device with the FIDO usage only, no keyboard or mouse
- runs in the App Sandbox, without network or file access
- contains no code that posts input, reads other apps or uses the Accessibility API

We asked Apple for the `com.apple.developer.usb.host-controller-interface` entitlement, which should make this permission unnecessary.

</details>

<details>
<summary>How it works under the hood</summary>

- A virtual security key (CTAP 2.1 over CTAPHID) made with Apple's CoreHID. macOS doesn't report it as USB, so OpenSSH and other libfido2 programs don't list it
- One P-256 key per passkey, created in the Secure Enclave and never exportable
- The macOS authentication dialog, with the site and the account, for every registration and sign-in

</details>

<details>
<summary>Build from source code (advanced)</summary>

You need Xcode 27, and for a working build a provisioning profile with the HID virtual device capability. Replace the team ID `L3W5ZXTBAF` and the identifier `dev.hloth.nativepasskey` everywhere (`git grep` lists them), including the background agent's file name, and the provisioning profile names with your own. The tests need neither signing nor permissions:

```sh
xcodebuild -project NativePasskey.xcodeproj -scheme NativePasskey -destination platform=macOS CODE_SIGNING_ALLOWED=NO test
scripts/fuzz.sh ctap 60 # needs a swift.org toolchain
```

</details>

## Privacy

Native Passkey does not collect any data.

## License

[MIT](LICENSE)
