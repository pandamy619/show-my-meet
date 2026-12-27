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

It does not turn speech into text yet. The windows are plain until the design is ready.

Build it with Xcode 27 or later: open `ShowMyMeet.xcodeproj` and run. Requires macOS 15 or later.

## Planned

- Turn speech into text on the Mac, in Russian with English terms, and tell the speakers apart.
- Summaries, decisions and tasks after a meeting.
- Notice a question addressed to you and suggest an answer from the project's documents and past meetings.

The app has no network access: macOS blocks any connection it tries to make. See [PRIVACY.md](PRIVACY.md). Planned: an optional cloud language model, off by default, that receives text only, never audio.

## Family

[Show My IP](https://github.com/pandamy619/show-my-ip) · [Show My Copy](https://github.com/pandamy619/show-my-copy)

## License

[MIT](LICENSE)
