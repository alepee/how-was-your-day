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

- Record microphone and system audio as synchronized, separate tracks.
- Choose the microphone to record, on the setup screen and during the recording; a new default input (AirPods connecting) is offered by a notification, and an unplugged microphone gives way to the default input.
- Pause and resume a recording without ending the session (button or ⌘⇧P). During a pause the audio device is stopped, so neither the microphone nor system audio is captured; the paused time is left out of the recording timeline, so notes stay aligned with the audio.
- A forgotten recording stops on its own: after 5 minutes without speech on either track, HWYD asks « Vous avez fini ? » (capture screen and notification), then stops 2 minutes later without an answer, keeping audio and notes. Speech is detected on the Mac by the macOS sound classifier; it can be turned off in Settings > Audio & Voice.
- Resume recording in a session that ended (stopped, or interrupted because no microphone was left, the device stopped delivering audio, the Mac went to sleep or HWYD crashed) within 24 hours, from its header or its right-click menu. The new audio follows the earlier audio on the same timeline, the transcript marks where recording resumed, and the whole session is transcribed again when it stops.
- Local transcription with Apple SpeechAnalyzer (SpeechTranscriber), in any language it supports that is installed for HWYD (about 350 MB per language, downloaded once, managed in Settings > Audio & Voice). The language is detected per track (microphone and system) from the start of each track; a session can also be set to one language on the setup screen and reprocessed in another. When a track seems to be in a language that is not installed, HWYD offers to install it and transcribe again. Optional offline speaker diarization with FluidAudio.
- Review waveforms, play both tracks, solo or mute each track, and correct speaker assignments.
- Keep editable notes alongside the transcript and audio. During a capture, paste an image (Cmd+V), add one with the Image button or drop it: it becomes a timed, captioned note entry, stored as PNG without metadata and copied into Markdown exports. Images are not sent to local or hosted providers; an ACP agent that declares it reads images receives up to eight of them.
- Optional summaries: local through an OpenAI-compatible server such as LM Studio, hosted through the Mistral, OpenAI, Anthropic or Google Gemini APIs with your own API key, or written by your own coding agent over the Agent Client Protocol (Claude Code, Codex, Mistral Vibe, Grok, Gemini CLI), which can use what it knows about you in a separate context section. Reports include an overview, key points, decisions, next steps and collapsible topic details; each item links to its source passages in the recording.
- Optional automatic summary (Settings › Summary, off by default): once a session is ready, meaning the transcript is complete and every voice is named, confirmed, ignored or set aside as too brief, and no voice waits for a split answer, its summary starts on its own after 10 seconds, announced by a message with a cancel action. It makes one attempt per transcript version until the session has a summary; sessions that ended before the setting was turned on are not processed. With a hosted provider, this sends the transcript without a further click.
- Corrections keep the summary: after a voice or transcript correction, the summary tab says the transcript changed since the summary; regenerating stays your decision. Exports and MCP mark such a summary stale.
- Calendar context and explicit meeting reminders through macOS accounts, including Google and Microsoft accounts configured in Calendar.
- A welcome tour on first launch presents recording, calendars, transcription, voice separation and agent summaries, and sets each up: calendars to follow and meeting reminders, models to install, an installed agent to connect in one click, the folder holding its context. It opens again from Settings > General or the Help menu.
- Light, dark and system appearance, menu bar access and a floating notepad.
- Optional floating recording pill, above every app and full-screen windows: duration, microphone and call audio levels, pause, resume, notes and a two-click end of session, horizontal or vertical, movable across screens (Settings › General › Recording pill, hidden by default).
- A global shortcut starts or ends a recording from any application, without bringing the window forward (default ⌃⌥⌘R, configurable or removable in Settings > General). It needs no Accessibility permission.
- Versioned Markdown/JSON exports and a standalone stdio MCP server with segment-aware pagination, structured transcripts and time/speaker/track filters.
- Voice tiles in the session view: one per detected voice with its state (unidentified, proposed, confirmed). A click plays only that voice's passages back to back. The tile's button opens a sheet with a search field over the session's voices and known people. Naming a voice applies to the whole session and memorizes it (see below); regrouping duplicates (from the sheet or by drag and drop) never creates a voice fingerprint. Two unnamed voices on different tracks must be named before they can be regrouped. A voice can also be ignored (speaker echo, noise): its passages are hidden from the transcript, the Markdown export, search, MCP and summaries, and can be restored from the tile.
- Voice post-processing after each transcription with voice separation: a microphone voice that is only the call picked up by the microphone is hidden as a probable echo, voices of one track that are the same person are merged, a voice too brief to name keeps its text under « Autre voix » without a naming request, and a voice that seems to hold two people gets a proposal to listen to and accept or dismiss. Every decision can be undone from the voice tiles; none creates a voice fingerprint. Sessions transcribed earlier are unchanged until transcribed again. See [docs/voice-post-processing.md](docs/voice-post-processing.md).
- The transcript follows playback and highlights the passages being heard. Scrolling pauses the follow; « Suivre la lecture » resumes it.
- Local voice memory: naming a voice memorizes it, unless « Nommer sans retenir sa voix » is chosen, the person opposed recognition or the voice has less than 20 seconds of speech. Automatic name suggestions follow diarization. The channel (microphone or call) follows the track; a person known on only one channel can be suggested on the other above a stricter threshold. Settings show what each session added to a voice print and can withdraw it, erase the print, or oppose recognition. Voice vectors stay in the macOS keychain, never in exports.
- Voice corrections can be undone from their notification, and a regrouped voice can be split back later.
- When one detected voice is in fact two people speaking one after the other, « Scinder la voix à partir d’ici… » in a passage's menu cuts it at that passage: you choose which part keeps the current name, and the other becomes a new voice to name. « Nouvelle voix… » gives a single passage a voice of its own. Both are transcript corrections: no voice fingerprint is read or written. Two people who alternate within the same voice still have to be reassigned passage by passage.

## Current limitations

Capture and speaker identity are experimental. HWYD applies experimental offline acoustic echo cancellation to a temporary microphone copy for dual-track transcriptions before speech recognition and diarization. Original playback audio is unchanged. Residual echo and simultaneous speech still require review. Existing transcripts need reprocessing. Changing the microphone or the output device no longer stops the recording, but these switches have only been tested with simulated devices so far, and each one leaves a short gap (up to a few seconds with a Bluetooth headset) out of the recording. A voice heard through two microphones may come back as two voices, to merge by hand. While a call app uses the Mac's built-in microphone, macOS gives HWYD only its raw capsules, which HWYD raises by a fixed gain measured on one MacBook Pro: the level may differ on other Macs, room noise and the call heard from the speakers come up with it, and joining or leaving the call leaves a short gap out of the recording. The microphone pickers only list inputs with a single input stream of at most 14 channels; multi-stream interfaces and aggregate devices are not offered. The permission to show notifications is asked the first time HWYD has a microphone or inactivity notice to show; until it is granted, the offer and « Vous avez fini ? » only show in the capture screen, and a forgotten recording still stops after the countdown. With a Bluetooth headset in call mode, the microphone and system audio run on two clocks that HWYD aligns itself; long-session drift has only been measured on synthetic audio. The inactivity stop counts any voice the classifier recognizes, so a video or podcast playing during a forgotten recording keeps it running; the 5-minute delay and the 2-minute countdown are not configurable. Transcription runs after capture. Resuming a session is possible up to 24 hours after it ended; the whole session is then transcribed again, so corrections made to its transcript are lost, and a voice heard with another microphone or in another room may come back as a new voice. Language detection reads only the first 90 seconds of each track: a language change later in the session is not followed, and code-switching inside a track or a sentence is not handled. Portuguese may be suggested as Spanish (the message names both). Korean speech produces no text with French or English models and is treated like silence. Sessions recorded before 0.11.0 keep French unless reprocessed in another language.

The voice post-processing rests on thresholds measured on a small set of real sessions. It can hide a real microphone voice as an echo, merge two people who sound alike, or miss a voice that holds two people; the split of a voice is only ever proposed. Each decision shows on the voice tiles and can be undone there.

Summaries require a separately running local server, a hosted provider API key, or an installed and signed-in ACP agent. An agent receives the session title, your notes (timed entries, free notes, and up to eight pasted images when the agent declares it reads images), the transcript and voice names, reads its own context, and returns the summary through the `submit_summary` tool of a restricted `hwyd-mcp`; HWYD refuses its requests to edit, delete or run commands, but permissions already granted in the agent's own configuration are its own. Embedded MLX inference is not implemented. With a hosted provider, the session title, transcript and voice names are sent to that provider on each summary, under its own data terms. Selecting a hosted provider and saving its key is the opt-in: the key is checked by listing the provider's models, which the settings then offer as a list and as completions. Notes are never sent to a hosted provider; audio and voice fingerprints are never sent to anyone. API keys are stored in the macOS keychain. Hosted models read much larger portions per request, so a typical session needs only a few requests; costs are billed to your provider account. Hosted structured-output support varies by model: a model that rejects the schema reports the provider's error. The workflow extracts evidence from bounded portions, writes from the original words and checks proposed commitments. Short sessions avoid unnecessary topic routing. Requests run sequentially, with local checkpoints and stage progress. Audio model jobs and summary generation do not run concurrently inside HWYD: a job asked while another runs waits its turn, in the order asked. Erasing a voice print or opposing recognition does not wait for a transcription. A summary can be exported on its own, as PDF or Markdown, from the summary tab: title, date, confirmed participants, then the summary sections chosen before saving. The overview is always included. When an agent wrote the summary with your session notes in mind, the export sheet warns that they were used, so you can check that no point you wanted to keep private shows through. Context notes an agent draws from its own sources are left out unless ticked, since they can hold private information unrelated to the session; the choice is not remembered. Exports to Notion or Google Docs are not available.

An automatic summary refused because the provider is not configured is not attempted again until the transcript changes, and a session that was ready when HWYD quit during its 10-second wait is not picked up at the next launch. On a stale summary, some source references may be missing when the passages they pointed to changed.

Structured output and source references do not guarantee accuracy. Models can omit decisions or distort details, and summaries still need review. French, English and mixed transcripts have a synthetic [benchmark suite](docs/summary-benchmark.md); summaries are written in French or English, following the language setting. English summaries use English prompts at every stage; the benchmark suite only measures French output so far. Input budgets limit each request, not the external server's memory allocation or model cache. With a local server, verify the context it actually reports. The optional reasoning toggle helps models that otherwise return no final JSON. See [summary workflow](docs/summary-workflow.md).

There is no automatic audio purge, app-level encryption or login item yet. Deleting a session does not erase manual exports, copies made by agents, backups, or the freed pages of the SQLite file. Uninstalling does not delete recordings or keychain entries. Voice matching thresholds are not calibrated on a representative corpus.

## Data and consent

Data lives in `~/Library/Application Support/HWYD`. Deleting a session removes it from the library and the publication folder, then removes its files from this folder: audio of both tracks, summary checkpoints, waveform cache and leftover job files. A file that cannot be removed is reported and retried on next launch; each launch also removes the files of sessions deleted by an earlier version. Voice fingerprints belong to a person, not to a session, and are forgotten from the voice settings. Recording starts only on an explicit action. Inform participants and obtain the consent required for your use case. The capture screen reminds you to ask each participant for consent at the start. When an ACP summary agent finds explicit agreement from every detected voice in the opening exchange, the session shows a badge that plays the corresponding audio. The badge reflects the agent’s reading of the transcript and can miss unrecorded participants or transcription errors. Past manual declarations and their timestamps remain readable in exports. Naming a voice also adds a local voice fingerprint, unless you choose “Name without remembering the voice”; every other voice correction only changes the transcript. Suggested names require confirmation. Agents consuming your exports or MCP data may send that data elsewhere according to their own configuration. A hosted summary provider receives the transcript only after you enable it.

First-run model downloads are explicit. Audio is processed locally.

Release builds include a Sparkle updater. On the second launch, Sparkle asks whether to check for updates automatically; until you accept, HWYD makes no update request. A check downloads the release list from GitHub and sends no system profile. Scheduled checks are skipped during a recording or a transcription, and a downloaded update never relaunches the app before they end. "Check for Updates…" is in the app menu, the menu bar and Settings › General. The first version with the updater must be installed manually or through Homebrew; development and CI builds never check. No real recordings or transcripts are included in this repository.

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
python3 scripts/test-summary.py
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

The restricted ACP summary handoff also accepts optional transcript references for a spoken recording agreement. The session can replay the corresponding excerpt locally.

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
