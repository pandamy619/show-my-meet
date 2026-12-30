# Changelog

## Unreleased

### Added

- Notices calls in any app and records the app and the microphone to two aligned files.
- Projects, rules that send an app's calls to a project, and an inbox for the rest.
- Asks about calls in apps without a rule; two calls can be recorded at once.
- A volume slider and a mute button for every running call. The recording keeps its full volume.
- Menu bar panel, main window with a strip of who spoke when, project settings and app settings, in English and Russian, light and dark.
- Start mode per app, apps whose calls are not noticed, and how long a silence ends a meeting.
- Audio sizes by project, and deleting the audio of a project without its meetings.
- Live transcript on the Mac with GigaAM v4, carried inside the app. Meetings the app could not finish are transcribed at the next launch.
- Meetings an earlier speech model transcribed are transcribed again at launch while their sound is there. Names the owner gave stay.
- Recognizes a named speaker in later meetings of the project by a trained voice comparison, and offers the people of the project when a name is given, whom the voice is like first.
- A name can be removed together with what the project learned of the voice, and the app asks before it gives a known name to quite another voice.
- A speaker can be named while the call runs: click the name beside a line. The name stays with the voice and is kept when the call ends.
- Runs a language model of a GGUF file inside the app with llama.cpp, without a network. The model, a file or one of Ollama's, is chosen in Settings and can be changed at any time.
- Sums a meeting up after it ends: the gist, decisions, open questions and tasks, each with the line it comes from. It never runs while a call is recorded, long meetings are read in parts, and a summary can be made again.
- Tasks can be changed, closed and dismissed, and every project has a list of the tasks of all its meetings, and one list has the tasks of all projects. A closed task is crossed out, then moves to the closed ones. A new summary leaves the tasks you touched alone.
- A meeting can be dragged onto a project in the sidebar, also while it is being recorded.
- Recording an app by hand asks for the project, and the question about a new call has a field for the name of the meeting.
- The name of a meeting or a project is changed by a click on it at the top of the page.
- Exports a meeting or the tasks of a project to Markdown.
- Downloads a language model with a button in Settings, stops and goes on where it stopped, and checks the file. Only a separate process has the network for this; the app has none.
- Recognizes speakers of a call before its project is chosen, by the voices of all projects.
- Asks when a voice the app knows is given another name, and offers to join two names of one voice.
- A voice from the background that was taken for a speaker can be deleted with everything it said.
- A recorded meeting can be listened to: from any place of its strip, from any line, or one line alone, to hear whose voice it is.
- The sound of meetings can be deleted by itself after a number of days. The text, speakers and tasks stay.
- Finds words in the transcript of a meeting, in any of their forms: ⌘F, then Return for the next line.
- Who does a task is chosen from a menu in its row, in the lists and in the summary.
- A storage limit for the sound of a project, set for several projects at once. Beyond it the oldest sound is deleted; without a limit nothing is.

### Changed

- A summary leaves out what was done, told or only thought aloud in the call itself, and the same work in other words. It asks separately what you were asked to do, says when nobody was named for a task, and does not take a task for a decision.
- What someone asked you to do is no longer marked as uncertain, and a time that is part of a task's name counts as its date.

### Fixed

- The "Move to" menu of a meeting stays open and keeps its selection while the meeting is being recorded.
- The question about a new call offers the project the meeting is in. "Keep" no longer moves it back to the inbox.
- Meetings in the sidebar are indented under their project.
- Libraries written by earlier builds open again.
- The transcript of a finished meeting opens at its beginning, not at its end.
