# Security policy

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub: **Security → Report a vulnerability** in this repository. Do not open a public issue, and do not attach recordings of real meetings.

## Supported versions

There is no release yet. Fixes go to the `main` branch.

## Security model

- **No network.** The app has no network entitlements, so the sandbox blocks its connections. `make security` checks the signed entitlements of the Release build, and that no code in it links a networking framework or references a networking symbol.
- **Sandbox and Hardened Runtime** are on in Debug and Release. The only entitlement besides the sandbox is the microphone (`com.apple.security.device.audio-input`).
- **No other processes.** The app starts none, opens no files or links in other apps, and uses no XPC of its own.
- **Recordings are not encrypted by the app.** Other apps need your permission to read its container, which macOS enforces. An app with Full Disk Access can read it.
- **Third-party code:** no packages. Speech recognition follows FluidAudio, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The speech model is data; `make model` checks it against pinned SHA-256 sums.
