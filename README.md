# How Was Your Day

[Website](https://hwyd.lepee.dev/) · [Download](https://github.com/alepee/how-was-your-day/releases/latest) · [Changelog](CHANGELOG.md)

A native macOS app for recording, transcribing and reviewing conversations locally. Built with SwiftUI and Swift Package Manager.

**Experimental, Apple Silicon, macOS 26 or later.** HWYD speaks French or English. Settings > General > HWYD language sets the interface, summaries and their exports, labels given to new voices and the examples; it applies at the next launch. By default HWYD follows the macOS language: English, or French otherwise. Summaries already written keep their language. Session exports (`SessionExporter`), the MCP protocol and validation reasons sent to models are not translated.

## Install

```sh
brew install --cask alepee/tap/how-was-your-day
```

Or download the DMG from [GitHub Releases](https://github.com/alepee/how-was-your-day/releases).

From 0.11.0, the app is signed with a Developer ID certificate and notarized by Apple. Allow microphone and system audio access when you start recording. Calendar access is optional.

```sh
brew upgrade --cask how-was-your-day
```

## Features

- Trim either end of a finished recording with the scissors beside Export, or from the session or waveform context menu. The retained passages keep their corrections and voice names. You can restore the full recording for 24 hours. The summary agent can suggest trimming a clearly unrelated opening or ending.

- Record microphone and system audio as synchronized, separate tracks.
- Choose the microphone to record, on the setup screen and during the recording; a new default input (AirPods connecting) is offered by a notification, and an unplugged microphone gives way to the default input.
- Pause and resume a recording without ending the session (button or ⌘⇧P). During a pause the audio device is stopped, so neither the microphone nor system audio is captured; the paused time is left out of the recording timeline, so notes stay aligned with the audio.
- A forgotten recording stops on its own: after 5 minutes without speech on either track, HWYD asks « Vous avez fini ? » (capture screen and alert), then stops 2 minutes later without an answer, keeping audio and notes. Speech is detected on the Mac by the macOS sound classifier; it can be turned off in Settings › Meetings › Automatic stop.
- HWYD asks the same question when the call it records seems over: 1 minute after the app that held the call (one that kept the microphone and played sound together for more than 8 seconds during the recording) released the microphone or stopped its sound. Speech or the app coming back withdraws the question; « Pas encore » keeps recording. It has its own switch in Settings › Meetings › Automatic stop.
- Resume recording in a session that ended (stopped, or interrupted because no microphone was left, the device stopped delivering audio, the Mac went to sleep or HWYD crashed) within 24 hours, from its header or its right-click menu. The new audio follows the earlier audio on the same timeline, the transcript marks where recording resumed, and the whole session is transcribed again when it stops.
- Local transcription with Apple SpeechAnalyzer (SpeechTranscriber), in any language it supports that is installed for HWYD (about 350 MB per language, downloaded once, managed in Settings > Audio & Voice). The language is detected per track (microphone and system) from the start of each track; a session can also be set to one language on the setup screen and reprocessed in another. When a track seems to be in a language that is not installed, HWYD offers to install it and transcribe again. Optional offline speaker diarization with FluidAudio.
- Review waveforms, play both tracks, mute either track by clicking its icon, and correct speaker assignments.
- Audio is erased 30 days after a session ends (Settings › Data: 1, 7, 30 or 90 days, or never), which also shows how much space audio takes on the Mac, by age. Transcript, notes, summary and waveform stay; the session can no longer be played, transcribed again, resumed, or used to remember a voice. A session without a transcript that heard speech, still being processed or with voices left to name keeps its audio until that is settled. Settings › Data lists the sessions kept past the delay with their size and the reason (voices to name, no transcript, no speech heard, failed or running transcription, playback, or erasure within the hour), and opens a session or erases its audio from there. « Effacer l’audio… » in a session's right-click menu erases it at once. Shortening the delay asks for confirmation when it would erase audio.
- After a recording ends, the session page follows its processing under the player: audio cleanup, transcription with its progress, voice separation, summary, and what is left to do (voices to name before an automatic summary). A failure or a cancellation stays there with the way to start again; the sidebar marks sessions being processed, waiting, failed or with voices to name.
- Keep editable notes alongside the transcript and audio. During a recording, click the window inside the viewfinder on the floating pill and choose a window to add a screenshot to your notes. You can also paste an image (Cmd+V), use the Image button or drop it into the notes. Each image gets a timestamp and an editable caption. HWYD stores it as a PNG without metadata and includes it in Markdown exports. An ACP agent that declares it reads images receives up to eight of them with the summary request.
- Search finds the words displayed in the images of your notes, such as a slide or a shared window, in the library and for agents over MCP. macOS reads the text on the Mac, in the background and never during a recording; images of earlier sessions are read too. The library search also covers your notes, timed notes and image captions. Right-click an image to copy its text. The summary agent receives that text with the notes, also when it cannot read images.
- Optional summaries written by your own coding agent over the Agent Client Protocol (Claude Code, Claude Desktop, Codex, Mistral Vibe, Grok, Gemini CLI), which can use what it knows about you in a separate context section. Claude needs no Node.js: HWYD downloads its adapter. Choose Claude Code for the standalone `claude` command or Claude Desktop for the copy that Desktop downloads. Claude Desktop may ask you to sign in once in the browser with the same account because Desktop does not share its sign-in. The sign-in can be cancelled and offered again from Settings › Summary. Reports include an overview, key points, decisions, next steps and collapsible topic details; each item links to its source passages in the recording.
- Optional automatic summary (Settings › Summary, off by default): once a session is ready, meaning the transcript is complete and every voice is named, confirmed, ignored or set aside as too brief, and no voice waits for a split answer, its summary starts on its own after 10 seconds, announced by a message with a cancel action. It makes one attempt per transcript version until the session has a summary; sessions that ended before the setting was turned on are not processed. The agent then receives the session without a further click.
- Corrections keep the summary: after a voice or transcript correction, the summary tab says the transcript changed since the summary; regenerating stays your decision. Exports and MCP mark such a summary stale.
- Calendar context and explicit meeting reminders through macOS accounts, including Google and Microsoft accounts configured in Calendar (Settings › Meetings). A reminder offers « Rejoindre et enregistrer » and « Enregistrer sans rejoindre » for an online meeting, « Enregistrer la réunion » for a room.
- A welcome tour on first launch presents recording, calendars, transcription, voice separation, agent summaries and agent access, and sets each up: calendars to follow and meeting reminders, models to install, an installed agent to connect in one click, the folder holding its context, read access for Claude Desktop. It opens again from Settings > General or the Help menu.
- Light, dark and system appearance, menu bar access and a floating notepad.
- Optional floating recording pill, above every app and full-screen windows: duration, microphone and call audio levels, pause, resume, notes, window screenshot and a two-click end of session, horizontal or vertical, movable across screens (Settings › General › Recording pill, hidden by default).
- A global shortcut starts or ends a recording from any application, without bringing the window forward (default ⌃⌥⌘R, configurable or removable in Settings > General). It needs no Accessibility permission.
- When another app holds a call, keeping the microphone open and playing sound together for more than 8 seconds (a video meeting, a call), HWYD offers to record (« Enregistrer », « Pas cette fois », « Ignorer cette app »). Dictation tools never count. Nothing is recorded without your answer, and HWYD does not open the microphone to find out: it only looks at which apps use the microphone and the sound. One offer per call; it can be turned off in Settings › Meetings or in the welcome tour. « Ignorer cette app » never offers that app again; the ignored apps are listed in Settings › Meetings, where « Ne plus ignorer » brings one back. « Enregistrer » records in the background; clicking the alert records and shows the capture. While meetings of the followed calendars are under way (or start within 5 minutes), the alert records one of them, named after it and with its participants, or « Sans événement »; clicking it asks in HWYD which one to record among those under way then. A meeting that already has a session gets a new one; one that has ended is not recorded, and the choice is offered again.
- Every offer, reminder, « Vous avez fini ? » and microphone change shows the same way, chosen in Settings › Meetings: macOS notifications (default), or a floating alert at the top center of the screen under the pointer, above every app and full-screen calls, its answers in sight, which leaves after 1 minute without an answer (or the time chosen there, up to « Jusqu’à ma réponse »), as if closed.
- Versioned Markdown/JSON exports and a standalone stdio MCP server with segment-aware pagination, structured transcripts and time/speaker/track filters.
- Agent access (Settings › « Accès des agents »): Claude Desktop (conversations and Cowork tasks, after its own confirmation), Claude Code, Codex and Gemini CLI read your sessions after one click. HWYD runs each agent's own `mcp add` command, shows whether access is given, turned off or set up by an earlier version (« Réparer »), and copies the MCP configuration for other agents. Access is read-only.
- Voice tiles in the session view: one per detected voice with its state (unidentified, proposed, confirmed). A click plays only that voice's passages back to back. The tile's button opens a sheet with a search field over the session's voices and known people. Naming a voice applies to the whole session and memorizes it (see below); regrouping duplicates (from the sheet or by drag and drop) never creates a voice fingerprint. Two unnamed voices on different tracks must be named before they can be regrouped. A voice can also be ignored (speaker echo, noise): its passages are hidden from the transcript, the Markdown export, search, MCP and summaries, and can be restored from the tile.
- Voice post-processing after each transcription with voice separation: a microphone voice that is only the call picked up by the microphone is hidden as a probable echo, voices of one track that are the same person are merged, a voice too brief to name keeps its text under « Autre voix » without a naming request, and a voice that seems to hold two people gets a proposal to listen to and accept or dismiss. Every decision can be undone from the voice tiles; none creates a voice fingerprint. Sessions transcribed earlier are unchanged until transcribed again. See [docs/voice-post-processing.md](docs/voice-post-processing.md).
- The transcript follows playback and highlights the passages being heard. Scrolling pauses the follow; « Suivre la lecture » resumes it.
- Local voice memory: naming a voice memorizes it, unless « Nommer sans retenir sa voix » is chosen, the person opposed recognition or the voice has less than 20 seconds of speech. Automatic name suggestions follow diarization. The channel (microphone or call) follows the track; a person known on only one channel can be suggested on the other above a stricter threshold. Settings show what each session added to a voice print and can withdraw it, erase the print, or oppose recognition. Voice vectors stay in the macOS keychain, never in exports.
- Voice corrections can be undone from their notification, and a regrouped voice can be split back later.
- When one detected voice is in fact two people speaking one after the other, « Scinder la voix à partir d’ici… » in a passage's menu cuts it at that passage: you choose which part keeps the current name, and the other becomes a new voice to name. « Nouvelle voix… » gives a single passage a voice of its own. Both are transcript corrections: no voice fingerprint is read or written. Two people who alternate within the same voice still have to be reassigned passage by passage.

## Current limitations

The recording pill captures one window of another app at a time. macOS may hide protected content. The horizontal pill replaces the meters, Pause and Notes with the window prompt. Cancel to return to the controls, or retry or dismiss an error. On the vertical pill, the capture button alone changes to Cancel, a checkmark or Retry. In the demo, it adds a sample slide.

The text read in note images depends on macOS and can hold errors, mostly accents on capitals, spacing in numbers and very small text; it was only measured on drawn slides and windows, not on photos or handwriting. It is not shown under the image nor correctable, and exports leave it out. An image HWYD failed to read three times is left aside. The first reading can take tens of seconds, while macOS prepares its model.

Capture and speaker identity are experimental. HWYD applies experimental offline acoustic echo cancellation to a temporary microphone copy for dual-track transcriptions before speech recognition and diarization. Original playback audio is unchanged. Residual echo and simultaneous speech still require review. Existing transcripts need reprocessing. Changing the microphone or the output device no longer stops the recording, but these switches have only been tested with simulated devices so far, and each one leaves a short gap (up to a few seconds with a Bluetooth headset) out of the recording. A voice heard through two microphones may come back as two voices, to merge by hand. While a call app uses the Mac's built-in microphone, macOS gives HWYD only its raw capsules, which HWYD raises by a fixed gain measured on one MacBook Pro: the level may differ on other Macs, room noise and the call heard from the speakers come up with it, and joining or leaving the call leaves a short gap out of the recording. The microphone pickers only list inputs with a single input stream of at most 14 channels; multi-stream interfaces and aggregate devices are not offered. With macOS notifications, the permission to show them is asked the first time HWYD has an alert to show; until it is granted, the microphone offer and « Vous avez fini ? » only show in the capture screen, and a forgotten recording still stops after the countdown. With a Bluetooth headset in call mode, the microphone and system audio run on two clocks that HWYD aligns itself; long-session drift has only been measured on synthetic audio. Meeting reminders only show while HWYD is open, up to 30 seconds after their time, and a reminder missed while the Mac slept shows on waking only until a minute after the meeting starts. The floating alert shows even during a Focus mode, and is not kept in the Notification Center once it has left. HWYD asks macOS to leave it out of screen sharing; this has not been checked with every sharing app. It names the app that uses the microphone (a browser, not the meeting service in its tab), offers at most 3 meetings as buttons (all of them once clicked), so ignoring a browser ignores every meeting held in it, and comes for any app that holds the microphone and plays sound for more than 8 seconds, such as a voice recorder that plays back, until that app is ignored; a dictation tool missing from the built-in list counts only if it plays sound the whole time. A FaceTime call is not offered: its audio runs in a system process that HWYD cannot attach to FaceTime. An app that releases the microphone on mute (Gather) seems to leave its call after 1 minute muted: without a capture, the call is offered again on unmute; during a capture, « Vous avez fini ? » comes unless someone speaks. A conversation in a room, without any app using the microphone, is not detected. The end of a call is not seen while its app keeps both the microphone and the sound (a meeting tab left open), nor for an ignored app, nor for a call joined muted in an app that releases the microphone on mute; the stop after 5 minutes without speech still applies. The inactivity stop counts any voice the classifier recognizes, so a video or podcast playing during a forgotten recording keeps it running; the 5-minute delay and the 2-minute countdown are not configurable. Transcription runs after capture. Resuming a session is possible up to 24 hours after it ended; the whole session is then transcribed again, so corrections made to its transcript are lost, and a voice heard with another microphone or in another room may come back as a new voice. Language detection reads only the first 90 seconds of each track: a language change later in the session is not followed, and code-switching inside a track or a sentence is not handled. Portuguese may be suggested as Spanish (the message names both). Korean speech produces no text with French or English models and is treated like silence. Sessions recorded before 0.11.0 keep French unless reprocessed in another language.

The voice post-processing rests on thresholds measured on a small set of real sessions. It can hide a real microphone voice as an echo, merge two people who sound alike, or miss a voice that holds two people; the split of a voice is only ever proposed. Each decision shows on the voice tiles and can be undone there.

Summaries require an installed and signed-in ACP agent. Settings › Summary can choose the model the agent uses for summaries when the agent offers a choice over ACP (Claude and Codex do); otherwise it uses the model of its own configuration. The Claude Desktop option needs a plan that includes Claude Code, and a Claude Desktop that has downloaded its Claude Code; HWYD does not trigger that download. HWYD does not call a language model itself: the local server (LM Studio, Ollama) and hosted API (Mistral, OpenAI, Anthropic, Gemini) options of earlier versions were removed in this version. After the upgrade, summaries that used one of them are turned off until you choose an agent, and the API keys stored in the keychain are deleted. An agent receives the session title, your notes (timed entries, free notes, and up to eight note images, including screenshots, when the agent declares it reads images), the transcript and voice names, reads its own context, and returns the summary through the `submit_summary` tool of a restricted `hwyd-mcp`; HWYD refuses its requests to edit, delete or run commands, but permissions already granted in the agent's own configuration are its own. What the agent sends to its own model provider follows that agent's configuration and terms. Audio and voice fingerprints are never sent. Audio model jobs and summary generation do not run concurrently inside HWYD: a job asked while another runs waits its turn, in the order asked. Erasing a voice print or opposing recognition does not wait for a transcription. A summary can be exported on its own, as PDF or Markdown, from the summary tab: title, date, confirmed participants, then the summary sections chosen before saving. The overview is always included. When an agent wrote the summary with your session notes in mind, the export sheet warns that they were used, so you can check that no point you wanted to keep private shows through. Context notes an agent draws from its own sources are left out unless ticked, since they can hold private information unrelated to the session; the choice is not remembered. Exports to Notion or Google Docs are not available.

An automatic summary refused because no agent is configured is not attempted again until the transcript changes, and a session that was ready when HWYD quit during its 10-second wait is not picked up at the next launch. On a stale summary, some source references may be missing when the passages they pointed to changed.

Structured output and source references do not guarantee accuracy. Models can omit decisions or distort details, and summaries still need review. Summaries are written in French or English, following the language setting. Agent summaries have no benchmark yet; the synthetic [benchmark suite](docs/summary-benchmark.md) measured the removed local pipeline. See [summary workflow](docs/summary-workflow.md).

Trimmed portions expire 24 hours after the first cut or earlier if the session’s audio retention deadline comes first. Erasing session audio also ends the undo window. If HWYD is closed, cleanup runs at the next launch. Resuming recording ends the undo window. Manual exports, agent copies and backups are outside that cleanup.

There is no app-level encryption or login item yet. Audio is erased only while HWYD runs: at launch, then every hour. Deleting a session does not erase manual exports, copies made by agents, backups, or the freed pages of the SQLite file. Uninstalling does not delete recordings or keychain entries. Voice matching thresholds are not calibrated on a representative corpus.

## Data and consent

Data lives in `~/Library/Application Support/HWYD`. Deleting a session removes it from the library and the publication folder, then removes its files from this folder: audio of both tracks, summary checkpoints, waveform cache and leftover job files. A file that cannot be removed is reported and retried on next launch; each launch also removes the files of sessions deleted by an earlier version. Voice fingerprints belong to a person, not to a session, and are forgotten from the voice settings. Recording starts only on an explicit action. Inform participants and obtain the consent required for your use case. The capture screen reminds you to ask each participant for consent at the start. When an ACP summary agent finds explicit agreement from every detected voice in the opening exchange, the session shows a badge that plays the corresponding audio. The badge reflects the agent’s reading of the transcript and can miss unrecorded participants or transcription errors. Past manual declarations and their timestamps remain readable in exports. Naming a voice also adds a local voice fingerprint, unless you choose “Name without remembering the voice”; every other voice correction only changes the transcript. Suggested names require confirmation. Agents consuming your exports or MCP data may send that data elsewhere according to their own configuration. A summary agent receives the transcript only after you choose it in the summary settings; it then also receives your notes and the text read in their images. That text is deleted with its image or its session.

First-run model downloads are explicit. Audio is processed locally.

Release builds include a Sparkle updater. On the second launch, Sparkle asks whether to check for updates automatically; until you accept, HWYD makes no update request. A check downloads the release list from GitHub and sends no system profile. Checks run at most once an hour and are skipped during a recording or a transcription, and a downloaded update never relaunches the app before they end. A new version notice you close comes back after 24 hours, or at once for a newer release. A copy several versions behind updates straight to the latest one, and the notice shows the notes of every version it skipped. "Check for Updates…" is in the app menu, the menu bar and Settings › General. The first version with the updater must be installed manually or through Homebrew; development and CI builds never check. No real recordings or transcripts are included in this repository.

## Build

Install Xcode 27 with Swift 6.4 or later. The pinned Swift Collections dependency requires Swift 6.4; the app deployment target remains macOS 26. No `.xcodeproj` is needed. `make build` wraps the command below.

```sh
SIGN_IDENTITY='Your persistent code signing identity' scripts/build-app.sh debug
open 'build/How Was Your Day.app'
```

The local default is an `Apple Development` identity (a free Apple ID added in Xcode is enough). Its team ID keeps keychain and privacy permissions valid across rebuilds. The build fails if no matching certificate is available. For isolated development or CI only:

```sh
SIGN_IDENTITY=- HWYD_ALLOW_ADHOC=1 scripts/build-app.sh debug
```

Ad hoc signatures can cause repeated macOS permission prompts. An ad hoc signature has no team ID, so an ad hoc build disables library validation to load its embedded Sparkle. Public release packaging refuses them. Never rebuild over an app that is recording. Use a separate output directory:

```sh
HWYD_APP_OUTPUT='build/validation/How Was Your Day.app' scripts/build-app.sh debug
```

## Test

`make help` lists the shortcuts: `make check`, `make test` (no app needed), `make test-app` (synthetic checks against the built app), `make snapshot`, and `make ci` for everything CI runs. The underlying commands:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/HWYDCore
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
scripts/test-realtime.sh
'build/How Was Your Day.app/Contents/MacOS/HWYD' --self-test build/audio-test
'build/How Was Your Day.app/Contents/MacOS/HWYD' --ui-test build/ui-test
python3 scripts/test-mcp.py 'build/How Was Your Day.app/Contents/Helpers/hwyd-mcp' build/ui-test
'build/How Was Your Day.app/Contents/MacOS/HWYD' --snapshot build/screenshots
'build/How Was Your Day.app/Contents/MacOS/HWYD' --snapshot build/screenshots-en -AppleLanguages '(en)'
python3 scripts/l10n.py check
```

`scripts/l10n.py check` fails when a String Catalog entry lacks French or English, or when a French literal in `Sources/HWYDApp` is not localizable. See [localization](docs/localization.md).

Use fresh test directories. Demo, snapshot, self-test and UI-test modes never capture the microphone. Tests using installed speech or diarization models are separate, opt-in checks.

## MCP

After a trim, MCP reads the retained timeline, with passage timestamps measured from its new start.

**Claude Desktop** (conversations and Cowork): Settings › Agent access (« Accès des agents ») › Give access, then confirm in Claude Desktop. It requires the app in `/Applications`. Claude Code, Codex and Gemini CLI get access from the same screen; « Copier la configuration » copies the configuration below for other agents. Claude Desktop warns that Anthropic has not verified the developer, as it does for any extension installed from a file.

The temporary ACP server `hwyd_summary` accepts summaries independently of the read-only `hwyd` server. The handoff also accepts optional transcript references for a spoken recording agreement that the session can replay locally.

Codex and other stdio MCP clients can launch the bundled server. Configure your client with the absolute path to the executable:

```json
{
  "mcpServers": {
    "hwyd": {
      "command": "/Applications/How Was Your Day.app/Contents/Helpers/hwyd-mcp"
    }
  }
}
```

The app does not need to be running. The server only reads: your agents retrieve summaries, decisions and transcripts of past sessions, and never change a session, a note or a voice name.

## Project

| Path | Purpose |
| --- | --- |
| `Sources/HWYDApp` | SwiftUI app, capture and playback |
| `Sources/HWYDRealtime` | Allocation-free C audio callback and SPSC buffer |
| `Sources/HWYDPipeline` | Isolated speech, diarization and identity helper |
| `Sources/HWYDMCP` | Standalone MCP server |
| `Packages/HWYDCore` | Models, store, summaries, exports and tests |
| `docs` | Original French design documents, including planned features |

The [architecture draft](docs/architecture.md) describes the target, not a list of delivered features. See [release instructions](docs/distribution.md) for signing, packaging and Homebrew updates, and [CONTRIBUTING.md](CONTRIBUTING.md) for the contribution workflow.
