# Privacy

[Русская версия](PRIVACY.ru.md)

This describes what the code does today.

- **Nothing of your meetings leaves your Mac.** The app is sandboxed without network access, so macOS blocks any connection it tries to make. There is no analytics, no crash reporting, no account and no automatic update.
- **The one use of the network.** If you press “Download” for a language model in Settings, a separate process inside the app fetches that file from huggingface.co. It has a sandbox of its own and cannot read meetings or any other file. The site sees what every download shows: your IP address, the name of the app and the file. If you never press it, the process never starts.
- **What is recorded.** The sound of the app you are having a call in, and your microphone, in two files. Sound of other apps is not recorded. In a browser all of its tabs are recorded together, because macOS does not tell them apart.
- **Text.** Speech is turned into text on this Mac by a model inside the app. The transcript is kept with the meeting and deleted with it.
- **Voices.** To tell speakers apart, the app turns each voice into a set of numbers on this Mac. They are kept with the meeting and deleted with it. A project recognizes a voice in other meetings only after you gave the speaker a name and left “Recognize this voice” on. A meeting that lies in the inbox, because its project is not known yet, is compared with the voices of all projects. You can delete one voice or all of them in the project's settings; their numbers are then deleted from its meetings too.
- **When it is recorded.** When a call begins in an app you gave a rule, or when you start a recording yourself. In an app the project does not know, recording starts with the call so its beginning is not lost, and the app asks. If you answer "Do not record", the recording is deleted. If you do not answer, it is kept until you do.
- **Where it is kept.** Only in the app's container on this Mac, unencrypted, like your other documents. FileVault protects it when the Mac is off. Audio is kept until you delete it or the meeting, or for as many days as you choose in Settings. A project can also have a storage limit, beyond which its oldest audio is deleted. The text stays.
- **Deleting.** Deleting a meeting deletes its audio. Deleting a project moves its meetings to the inbox and deletes none of them.
- **Permissions.** macOS asks about the microphone and about recording the sound of other apps the first time a call is recorded. Without the microphone only the other side is recorded.
- **Logs.** The app never logs meeting titles, project names or anything that was said.
