# Security

## What is protected

| Asset | Protection |
| --- | --- |
| Private keys | Created in the Secure Enclave with `WhenUnlockedThisDeviceOnly`, not exportable, not synced |
| Use of a key | Touch ID, Apple Watch or the login password for every signature. The check is part of the key's access control, not only of the app |
| Which sites and accounts have passkeys | Stored in the app's keychain group, readable while the Mac is unlocked. Never written to the app's logs |

## Who might attack

**A website.** It can only use passkeys for its own domain; the browser enforces that, and the key binds each passkey to the domain's hash. It can't learn without your approval that a passkey is missing. It controls the account name and can choose a misleading domain. Both are sanitized before they are shown. A domain appears as punycode if it mixes scripts or uses lookalikes of dots, slashes or colons. Similar letters of everyday alphabets, such as ı and i, stay as they are. If it registers a passkey for the same account again, the old one is deleted, and the dialog says so.

**Another process running as you.** It can talk to the virtual device as any browser can:

- It can ask for a signature for any domain. You see the domain and account in the macOS dialog. If you approve, it gets the signature. Approve only what you started yourself.
- It can ask whether a passkey ID it already knows exists, without a dialog. It can't list passkeys without your approval.
- It can end a request or keep the device busy. It can't replace an open dialog with another one at once: the next dialog waits until the first is gone, and then at least one second. Only a dialog that follows your choice of this security key comes at once.
- It can send malformed data. The parsers are bounded, tested with malformed input and fuzzed.

**Someone with your unlocked Mac.** They need your finger, watch or login password to use a passkey. They can see and delete passkeys in the window.

**Someone who knows your login password.** They can use every passkey on this Mac, and can add their own fingerprint. This matches Apple's own passkeys.

**A compromised Native Passkey.** The permission macOS demands would let it post input and use the Accessibility API. The App Sandbox keeps it from the network and your files, but not from that. This is the main cost of the approach. To keep the risk small, the app has no dependencies, little code, no use of the Accessibility API, and no feature that needs the permission.

## What is not protected

- Malware with administrator rights or a modified macOS
- A browser that is itself compromised: it can ask for a signature for one site while showing another, but the dialog shows the real one
- Loss of the Mac: passkeys can't be recovered
- Approving a dialog you didn't cause

## Deliberate deviations from CTAP 2.1

- **Silent existence checks get no signature.** Firefox asks whether a passkey exists before every sign-in and expects a signed answer. Nothing is signed here without verification, so the answer carries an empty signature. Sites never see it.
- **A refusal repeated at once is answered as cancelled.** A refusal answers "operation denied". Firefox takes that for a wrong finger and repeats the request, so the same registration or sign-in request within 2 seconds is answered as cancelled without a new dialog.
- **A missing passkey is confirmed first.** Before a site learns that it has no passkey here, you are asked, so it can't test silently which passkeys you have.
- **A request ends when any program connected at its start disconnects.** A browser may close the connection instead of cancelling.
- **No PIN, pinUvAuthToken, hmac-secret or credProtect,** although FIDO 2.1 is advertised. Every signature needs verification.

## Reporting a vulnerability

Write to hi@hloth.dev.
