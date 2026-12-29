<p align="center">
  <img src="design/AppIcon/icon_256.png" width="128" alt="Show My Meet">
</p>

<h1 align="center">Show My Meet</h1>

<p align="center">A local meeting assistant for macOS.</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-in%20development-orange" alt="In development">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License">
</p>

<p align="center"><a href="README.ru.md">Русская версия</a></p>

## Status

In early development, with nothing to download yet. What the code does today:

- Notices a call in any app: the app uses the microphone and plays sound at the same time.
- Records the app and your microphone to two separate files on the Mac.
- Sorts meetings into projects by app, asks about apps it does not know, and can record two calls at once.
- Has a volume slider for every running call. It changes only what you hear, not the recording.
- Turns speech into text while people speak, on the Mac itself, in Russian and English.
- Tells the speakers on the other side apart. Give one a name, and the project recognizes the voice in its next meetings.
- Sums a meeting up after it ends: the gist, decisions, open questions and tasks, each with the line it comes from. Tasks are collected by project, and everything can be exported to Markdown. This needs a language model: choose one you have, for example from Ollama, or download one in Settings.

Build it with Xcode 27 or later: run `make engine` once to build the language engine (needs CMake and Python 3.12), and `make speech-model model` to get the speech and voice models (255 MB; converting the speech model downloads 1.3 GB), then open `ShowMyMeet.xcodeproj` and run. Requires macOS 15 or later.

## Planned

- Notice a question addressed to you and suggest an answer from the project's documents and past meetings.

The app has no network access: macOS blocks any connection it tries to make. Only a separate process, which cannot see your meetings, can download a language model when you press the button. See [PRIVACY.md](PRIVACY.md). Planned: an optional cloud language model, off by default, that receives text only, never audio.

## Family

[Show My IP](https://github.com/pandamy619/show-my-ip) · [Show My Copy](https://github.com/pandamy619/show-my-copy)

## License

[MIT](LICENSE)
