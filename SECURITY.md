# Security

Report vulnerabilities to hi@hloth.dev.

## Protected

| Asset | Protection |
| --- | --- |
| Private keys | Generated in the Secure Enclave (`WhenUnlockedThisDeviceOnly`), not exportable, not synced |
| Each registration and sign-in | Touch ID, Apple Watch or login password; for signatures also enforced by the keys' access control |
| Sites and account names | In the app's keychain group, readable while the Mac is unlocked, never logged |

## Threats

**A website**
- Can use only passkeys of its own domain: the browser enforces it, and each passkey is bound to the domain's hash.
- Controls the account name and the domain shown in the dialog. Both are sanitized. A domain that mixes scripts or contains lookalikes of `.`, `/` or `:` is shown as punycode, and characters no domain contains appear as `?`; similar letters of everyday alphabets, such as ı and i, are not caught.
- Registering the same account again replaces its passkey, and the dialog says so.

**Another process running as you** talks to the key like a browser:
- It can request a signature for any domain; the dialog shows the real domain and account.
- It can check without a dialog whether a passkey ID it knows exists. Listing passkeys needs your approval.
- It can cancel requests or keep the key busy. It can't swap an open dialog: the next one appears 1 second after it is gone, or at once after you approved the use of this security key.
- Malformed data meets bounded, tested and fuzzed parsers.

**Someone at your unlocked Mac** can view and delete passkeys in the window.

**Someone who knows your login password** can use every passkey and add a fingerprint, as with Apple's own passkeys.

**A compromised Native Passkey** would hold the permission macOS requires for any virtual device, which also allows posting input and using the Accessibility API. The App Sandbox blocks the network and your files, but not these. This is the main cost of the approach. The app uses neither, has no dependencies and is small.

## Not protected

- Malware with administrator rights, or a modified macOS
- A compromised browser: it can request one site while displaying another, though the dialog shows the real one
- Loss of the Mac: passkeys can't be recovered
- A dialog you approve without having caused it

## Deviations from CTAP 2.1

- Silent existence checks, which Firefox sends before every request that lists passkeys, get an empty signature. Sites never see it.
- Before a site learns that no passkey exists, you are asked.
- A refusal answers `OPERATION_DENIED`. Firefox repeats refused requests, so the same sign-in or registration within 2 seconds gets `KEEPALIVE_CANCEL` without a dialog.
- A request ends when any client connected at its start disconnects, because browsers may disconnect instead of canceling.
- No PIN, pinUvAuthToken, hmac-secret or credProtect, although FIDO 2.1 is advertised. Every signature requires verification.
