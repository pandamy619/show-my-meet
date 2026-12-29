# Security policy

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub: **Security → Report a vulnerability** in this repository. Do not open a public issue, and do not attach recordings of real meetings.

## Supported versions

There is no release yet. Fixes go to the `main` branch.

## Security model

- **No network.** The app has no network entitlements, so the sandbox blocks its connections. `make security` checks the signed entitlements of the Release build, and that no code in it links a networking framework or references a networking symbol.
- **Sandbox and Hardened Runtime** are on in Debug and Release. Besides the sandbox the app has the microphone (`com.apple.security.device.audio-input`) and the files you pick yourself in a system panel (`com.apple.security.files.user-selected.read-write`, with a bookmark that outlives a relaunch): the language model it reads and the place you export to. It cannot open other files.
- **No other processes.** The app starts none (`make security` checks that no code in it references a call that would, or loads libraries by path), opens no files or links in other apps, and uses no XPC of its own.
- **Recordings are not encrypted by the app.** Other apps need your permission to read its container, which macOS enforces. An app with Full Disk Access can read it.
- **Third-party code:** no packages. The language engine, [llama.cpp](https://github.com/ggml-org/llama.cpp), is compiled from source pinned by its SHA-256 (`scripts/build_engine.py`): only the core, without servers, downloads and remote backends. It runs inside the app, so a damaged model file is read there; the sandbox limits what that could reach. The models are data, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). `make model` checks the weights against pinned SHA-256 sums. The speech model is converted on the developer's Mac from the authors' weights, whose sum is checked before they are read.
