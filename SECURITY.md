# Security policy

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub: **Security → Report a vulnerability** in this repository. Do not open a public issue, and do not attach recordings of real meetings.

## Supported versions

There is no release yet. Fixes go to the `main` branch.

## Security model

- **No network in the app.** The app has no network entitlements, so the sandbox blocks its connections. `make security` checks the signed entitlements of the Release build, and that no code of the app links a networking framework or references a networking symbol.
- **One network process.** `ModelDownloader.xpc` inside the app downloads a language model when you ask for it. Its sandbox has `com.apple.security.network.client` and nothing else: no files, no microphone. The app tells it the name of a model from a fixed list and hands it one open file to write to; it answers with a number of bytes. It connects only over HTTPS to huggingface.co and hf.co, and the app uses the file only if its SHA-256 is the pinned one.
- **Sandbox and Hardened Runtime** are on in Debug and Release. Besides the sandbox the app has the microphone (`com.apple.security.device.audio-input`) and the files you pick yourself in a system panel (`com.apple.security.files.user-selected.read-write`, with a bookmark that outlives a relaunch): the language model it reads and the place you export to. It cannot open other files.
- **No other processes.** Besides that one the app starts none (`make security` checks that no code in it references a call that would, or loads libraries by path), opens no files or links in other apps, and talks to no other service over XPC.
- **Recordings are not encrypted by the app.** Other apps need your permission to read its container, which macOS enforces. An app with Full Disk Access can read it.
- **Third-party code:** no packages. The language engine, [llama.cpp](https://github.com/ggml-org/llama.cpp), is compiled from source pinned by its SHA-256 (`scripts/build_engine.py`): only the core, without servers, downloads and remote backends. It runs inside the app, so a damaged model file is read there; the sandbox limits what that could reach. The models are data, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). `make model` checks the weights against pinned SHA-256 sums. The speech model is converted on the developer's Mac from the authors' weights, whose sum is checked before they are read.
