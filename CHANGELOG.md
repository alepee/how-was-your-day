# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Entries describe what a user observes. The detailed release notes published on GitHub live in [`docs/releases/`](docs/releases/).

## [Unreleased]

### Added
- Search finds the words displayed in the images of your notes, such as a captured slide, in the library and through the MCP `search` tool. HWYD reads the text on your Mac, in the background and never during a recording. Images of earlier sessions are read after the update.
- The library search also reads timed notes and image captions. Until now it covered only the free-form notes, although the MCP `search` tool found both.
- Right-click an image in the notes to copy its text (« Copier le texte de l’image »).
- Agents that read a session's notes over MCP get the text of each image, marked as read in an image.

### Changed
- The summary agent receives the text of the note images, up to 15,000 characters, including when it cannot read images and for the images past the eight it is sent. It is told that nobody said this text and that it is not evidence. Existing summaries are neither changed nor marked stale.

## [1.6.0] - 2026-12-18

### Added
- Choose a window from the floating recording pill to add a screenshot to your notes. Its timestamp marks the moment HWYD captured the image.

### Fixed
- The recording pill is placed on screen again when a recording starts: it could land just past the right edge of the screen, out of sight unless another screen stood there. Floating alerts are centered again instead of being shifted to the right.
- Hiding HWYD with Cmd-H during a recording no longer hides the recording pill.

## [1.5.0] - 2026-12-12

### Added
- The update notice shows the notes of every version you skipped, not only the latest one.
- Settings › Data lists sessions that still keep their audio past the retention delay (unnamed voices, missing or empty transcript, failed or running transcription, playback, or erasure within the hour), with their size, reason, and direct « Ouvrir » and « Effacer l’audio… » actions.
- HWYD offers to record when another app holds a call: it keeps the microphone open and plays sound for more than 8 seconds, such as a video meeting. Dictation tools (Handy, Superwhisper, MacWhisper, Wispr Flow, VoiceInk) never count. Nothing is recorded without your answer, and HWYD does not open the microphone to find out. One offer per call; Settings › Meetings › « Proposer d’enregistrer les appels » turns it off, and the welcome tour shows the same switch.
- « Ignorer cette app », on the offer to record, never offers that app again. The ignored apps are listed in Settings › Meetings, with « Ne plus ignorer ».
- While calendar meetings are under way, the offer to record lets you choose one of them or « Sans événement »: from the alert's buttons, or in HWYD after a click on it. The session is then named after the meeting, with its participants.
- Settings › Meetings › « Affichage des alertes » chooses how every offer, reminder, « Vous avez fini ? » and microphone change shows: macOS notifications (the default) or a floating alert at the top center of the screen under the pointer, above every app and full-screen calls, with its answers as buttons. The floating alert stays 1 minute without an answer, or the time chosen there, up to « Jusqu’à ma réponse »; leaving unanswered counts as closing it. It needs no permission to notify. HWYD asks macOS to leave it out of screen sharing; this has not been checked with every sharing app.
- During a recording, HWYD asks « Vous avez fini ? » 1 minute after the call ended, once its app released the microphone or stopped its sound, and stops 2 minutes later without an answer. Speech withdraws the question; « Pas encore » keeps recording. Settings › Meetings › « Arrêt automatique » turns it off on its own, apart from the stop after 5 minutes without speech.

### Changed
- HWYD checks for a new version every hour instead of once a day. A notice you close comes back after 24 hours, or at once if a newer version is published. The notice no longer repeats the installation and bug report instructions.
- New recordings are stored as 16-bit audio: open chunks as 16-bit PCM for crash recovery, sealed chunks compressed losslessly as 16-bit FLAC inside CAF, which takes much less disk space than the earlier 32-bit float PCM. A chunk that cannot be compressed as it is sealed (a full disk, for example) is kept as 16-bit PCM and converted later. Chunks of earlier sessions are converted in place in the background; going from 32-bit float to 16-bit is a negligible loss of precision for speech. The conversion only runs while no other processing runs or waits, steps aside as soon as a transcription, a summary, a voice job, a model install or an audio erasure or trim is asked, and is never shown as processing in progress.
- Clicking a source reference in a summary now plays all of its cited passages back to back across both tracks (stopping at the end of the last passage) instead of only moving the playhead. While playing, the button shows the current passage and progress, both waveforms highlight the cited passages in mint, and clicking a highlighted band jumps directly to that passage; hovering a source reference or a topic header previews its passages on the waveforms.
- Replaced the per-track Solo and Mute buttons in the session player with clickable microphone and speaker icons to mute or unmute each track.
- Meeting reminders show the way chosen in Settings › Meetings › « Affichage des alertes », when they are due, instead of being scheduled in advance. They only show while HWYD is open, up to 30 seconds after their time; reminders scheduled by earlier versions are removed. « Tester une notification » becomes « Rappel de test › Afficher ».
- Settings › Calendar becomes Settings › Meetings: followed calendars, meeting reminders, call detection, how alerts show and the automatic stop, which were partly in Settings › Audio & Voice.

### Fixed
- The consent badge now appears when the people present agree to the recording at the start of a session. It was dropped whenever any passage of the session had no identified voice, which happens in almost every real session, and a short reply such as « Oui, vas-y » never had one. Only the opening exchange is checked now, a short reply from the far end of a call where one voice speaks counts as that person's, a murmur no voice was found for no longer blocks the badge unless it may be an objection or another person, and an announcement followed by an agreement is enough. The badge comes with the next summary of a session.
- Audio disk usage in Settings › Data now updates when recordings finish and when sessions are deleted or trimmed.

## [1.4.0] - 2026-12-10

### Added
- Audio is erased 30 days after a session ends. Settings › Data sets the delay (1, 7, 30 or 90 days, or never) and shows how much space audio takes, by age. Transcript, notes, summary and waveform stay. A session without a transcript that heard speech, still being processed or with voices to name keeps its audio until that is settled.
- « Effacer l’audio… » in a session's right-click menu erases its audio at once, after confirmation.
- A session whose audio was erased shows « Audio effacé le … » over its dimmed waveform; it can no longer be played, transcribed again, resumed or used to remember a voice. JSON exports mark its audio `purged`, with `purged_at`.
- Trim the beginning or end of a finished recording, keep transcript corrections and restore the original for up to 24 hours, within the session’s audio retention period. Summary agents can suggest removing a long off-topic conversation.

## [1.3.1] - 2026-12-09

### Fixed
- Codex can submit summaries when it already has read access to HWYD sessions.

## [1.3.0] - 2026-12-09

### Added
- Settings › Summary and the welcome tour offer separate Claude Code and Claude Desktop choices. Each uses its own installation when writing summaries.
- Settings › Summary lets you choose the model the agent writes summaries with, among those it offers, without changing the agent's own default. A lighter model costs less and is often enough for a summary. The choice is kept for each agent; summaries name the model in their provenance and exports. When the agent no longer offers the chosen model, the summary is written with the agent's own default and a notice says so, with a shortcut to the settings.

### Changed
- While voices named with their voice kept are memorized, or voices are recognized, the band under the player says so (« Mémorisation de la voix de … ») and its voice step runs again, before the summary. The sidebar shows the session at work instead of waiting, and « Traitement local… » beside « Voix » gives way to the same words.
- A processing step with no percentage, such as the summary being written, shows a mark sweeping across its bar instead of a still segment. It stays still with Reduce Motion on.

## [1.2.0] - 2026-12-07

### Added
- After a recording ends, the session page shows what the Mac is doing under the player, on every tab: cleaning up the audio, transcribing (with the share done), separating voices, writing the summary, with the steps left. It says when the processing waits behind another session, offers « Annuler », and steps aside once nothing is left to follow. When the automatic summary waits for voices to be named, it says so.
- A failed or cancelled processing stays on the page with « Réessayer » or « Reprendre le traitement », and the cause behind (?). The recording is said to be intact.
- The sidebar marks each recent session: a ring that fills while it is transcribed, a dotted circle while it waits, a dot when voices are left to name, a warning when processing stopped.
- The Transcript tab shows the transcription's share, and the Summary tab marks a new summary until it is opened.

### Changed
- The « Voix » section appears once there are voices, instead of an empty heading while the session is processed.
- The transcript ready and transcription failure toasts no longer show for the session on screen: the page says it. They still show when you are elsewhere.

## [1.1.0] - 2026-12-04

### Added
- Claude writes summaries on a Mac with only Claude Desktop, and no longer needs Node.js: « Installer et connecter » downloads the Claude adapter instead of installing it with npm, also for the `claude` command line tool. The adapter is checked, then runs on your `claude` command, or on the Claude Code that Claude Desktop keeps; when Claude is not signed in, the browser opens so you sign in once with the same account, since Claude Desktop does not share its sign-in. Requires a plan that includes Claude Code.
- Réglages › Synthèse checks the chosen agent while summaries are on, and says when it cannot write a summary: « Installer et connecter » when its adapter is missing, « Se connecter » when Claude is not signed in, or a message with « Utiliser <agent> » for another agent found on this Mac. Before, turning summaries on with an agent missing from the Mac showed no warning.

### Changed
- The summary agent is named « Claude » instead of « Claude Code » in the welcome tour and the settings: it is the same Claude, whether it runs through Claude Desktop or Claude Code.
- Réglages › Synthèse no longer shows the agent's command for the agents HWYD knows: choosing one fills it. « Autre agent… » in the agent menu shows the command field, for any other ACP agent.

## [1.0.1] - 2026-12-03

### Fixed
- The detached session notes window stays above every app, on every desktop and over full-screen apps, instead of hiding when HWYD loses focus. It closes only when you close it.
- The recording pill no longer stays out of sight after a screen is unplugged or rearranged: it moves back onto a connected screen, at the top right of the main screen when its own screen is gone.
- A voice recognized as a known person is again confirmed in one click from its tile: « Confirmer » names it after that person and retains the voice, as naming from the sheet does. The chevron next to it opens « Qui parle ici ? » to choose someone else.

## [1.0.0] - 2026-12-03

### Added
- In meetings and exchanges, the summary agent can flag a spoken recording agreement. The stamp on the player replays the original opening exchange.
- HWYD can be added to Claude Desktop as an extension, for conversations and Cowork tasks: Réglages › Accès des agents › « Donner accès », then confirm in Claude Desktop. Claude Code, Codex and Gemini CLI get access from the same screen in one click: HWYD runs their own `mcp add` command, and « Réparer » updates an entry left by an earlier version (with `--read-only`, which no longer starts). The screen shows whether access is given or turned off, and copies the MCP configuration for other agents (« Copier la configuration »). The welcome tour ends with this step. « Données et agents » is now « Données ». Claude then reads your sessions' summaries, decisions and transcripts. The app must be in `/Applications`, and Claude Desktop warns that Anthropic has not verified the developer, as for any extension installed from a file.
- An optional floating pill shows the running recording above every app, including full screen: a copper dot and the duration, whether your microphone and the call audio pick up sound, then Pause (Resume while paused), Notes and End. Ending takes two clicks: the first turns the button into « Terminer », the second within 4 s ends the session, otherwise it reverts. The pill dims slightly until the pointer comes near, does not take focus from your call, moves by any part that is not a button, from one screen to another, keeps its place and always stays fully on screen. Choose Horizontal or Vertical in Settings › General › Recording pill; it is hidden by default.

### Changed
- Naming a voice now goes through one sheet, « Qui parle ici ? », opened from the tile's button. The search field is ready to type and ignores case, accents and word order. The list shows the session's voices that can be regrouped, then known people in alphabetical order with their status. The arrow keys choose a result and Return confirms. A new name can be typed in the same field. Settings › Audio & Voice also lists people alphabetically.
- Naming a voice now memorizes it. « Nommer sans retenir sa voix », in the chevron of the « Nommer » button, names it for the session only. Nothing is memorized for a person who opposed recognition or a voice with less than 20 seconds of speech, and the sheet says why.
- Regrouping, separating and ignoring a voice move into the naming sheet. The tile menu and the separate « Mémoriser cette voix… » confirmation are gone.
- A reminder to ask participants for consent during capture replaces the manual declaration step.

### Removed
- **Breaking.** The MCP server only reads. Your agents retrieve summaries, decisions and transcripts of past sessions; they no longer change notes or voice names. The `set_notes` and `rename_speaker` tools, the `--allow-write` and `--read-only` arguments and the « Autoriser les agents à modifier notes et noms » setting are gone. An MCP configuration that still passes `--read-only` or `--allow-write` fails to start: remove the argument. The settings section that held the publication folder is now called « Publication ».
- **Breaking:** summaries are now written only by an ACP agent you install and sign in to (Claude Code, Codex, Mistral Vibe, Grok, Gemini CLI). The local server option (LM Studio, Ollama, any OpenAI-compatible endpoint) and the hosted providers (Mistral, OpenAI, Anthropic, Google Gemini with your own API key) are gone, with their settings: server address, model, loaded context, reasoning toggle, API key and model list. If your summaries used one of them, they are turned off after the update, automatic summaries included: choose an agent in the summary settings to turn them back on. No session is sent to an agent you did not choose. The API keys HWYD stored in the keychain for these providers are deleted on the first launch. Summaries already written stay as they are.

### Fixed
- Codex can connect to the MCP server when it advertises experimental client capabilities.

## [0.19.0] - 2026-11-28

### Added
- The type of a finished session can be changed from the label above its title (« Mémo », « Échange », « Réunion »), without resuming the recording. A voice memo turned into a meeting does not gain a consent declaration: its export still records that none was made.

### Changed
- A person who opposed voice recognition can still be chosen by hand to name a voice, from « Personnes connues » in the voice menu or through the MCP tool `rename_speaker`, and `get_participants` lists them. Opposition keeps blocking their voice print, enrollment and recognition; naming reads and writes no print.
- The transcript stays the basis of a summary written by your agent, and your notes now complement it. Timed notes, free notes and the images pasted during the session (up to eight, when the agent reads images) go with the transcript, each timed note tied to the passage under way when it was taken. The agent uses them to confirm and complete what it hears (who speaks, the right names, what you found important) without copying them, and the transcript prevails when a note says otherwise: the contradiction is pointed out in the context section. The summary export then warns that your notes were used, so you can check that nothing you wanted to keep private shows through. Hosted providers still receive no notes.
- The summary agent now receives its instructions in English whatever the summary language, which the prompt states once. The summary keeps the language you chose; only the prompt sent to the agent changes, under a new prompt version.

### Fixed
- Recording with the Mac's built-in microphone during a call (FaceTime, Google Meet in Chrome, Safari or Firefox) now keeps your voice at its usual level. While a call app uses the built-in microphone, macOS gives other apps only its raw capsules, about 35 dB quieter: HWYD now averages them and raises them, whether the call was already running when the recording started or begins later. Joining or leaving a call no longer stops the recording with « La capture a perdu des buffers audio »: the capture starts again on the new format, and the gap of a fraction of a second is left out of the recording. External microphones are unchanged.
- Next steps no longer list an offer the other person declined (« je t'envoie l'artefact », « non non, c'était juste curiosité »), a joke, or a reply to a suggestion made outside the recording, such as in the call chat. When in doubt about whether a commitment is serious, the summary leaves it out. Existing summaries are unchanged until generated again.
- The README no longer says images are never sent to the summarizer: an ACP agent that reads images receives up to eight of them.
- The welcome tour now finds Claude Code, Codex and their npm adapter when their directory is added to the `PATH` in `~/.zshrc` (Claude Code's own installer, nvm, fnm, Volta), so « Installer et connecter » shows as soon as the `claude` command is installed. HWYD asks your shell for its `PATH` once per launch and also looks in the usual install locations; agents start with that same `PATH`. When npm cannot write to its global folder, the adapter is installed under `~/.local` instead, and when npm is missing the message asks for Node.js.

## [0.18.0] - 2026-11-21

### Added
- Voices are tidied up after each transcription with voice separation. A microphone voice that is only the call picked up by the microphone is hidden as « écho probable ». Voices of the same track that are one person are merged, and « Séparer » in the tile menu undoes it. A voice too brief to name keeps its passages in the transcript under « Autre voix », is not counted among the voices to name and does not hold back the automatic summary. When a voice seems to hold two people, a line under the tiles says so: listen to the passages concerned, then « Séparer » or « Une seule personne ». Sessions already transcribed are unchanged until transcribed again.
- A forgotten recording stops on its own. When nobody has spoken for 5 minutes, on the microphone or in the call audio, HWYD asks « Vous avez fini ? » in the capture screen and as a notification, with « Pas encore » and « Arrêter ». Without an answer, the recording stops 2 minutes later, keeps its audio and notes, and a notification says so. Speech coming back withdraws the question. Speech is detected on the Mac by the macOS sound classifier, so a fan, typing or music without voices does not keep a recording alive; nothing it hears is stored. It can be turned off in Settings › Audio & Voice.

### Changed
- Recognizing voices no longer reads the audio again after a transcription: it reuses what voice separation computed, and a brief voice is now recognized from 20 seconds of speech spread over the session.
- Memorizing a voice samples its speech across the whole session instead of its first minute. A voice that mixed two people could otherwise be memorized from the wrong person's passages.
- Asking for work while a transcription runs no longer greys out the controls or refuses the request: memorizing a voice, recognizing voices, a summary or a model install waits its turn and starts after the work in progress, in the order asked. A notice says so, and the voice tiles show « En attente… » with a cancel action. A waiting enrollment reads the voice again when it starts: if it was renamed meanwhile or the person opposed recognition, nothing is memorized.
- Erasing a voice print, withdrawing a session from it, opposing recognition or lifting an opposition now runs at once, even during a transcription. It cancels the person's enrollments still to come, and a transcription that read the print before it was erased no longer proposes that person.

### Fixed
- The update prompt showed the GitHub release page, with its header and menus, in its small notes pane. It now shows the release notes text, with a link to the full page. This applies from the next published release, whatever version is installed.

## [0.17.0] - 2026-11-19

### Added
- « Scinder la voix à partir d’ici… » in a transcript passage's menu, for one voice that was in fact two people speaking one after the other. It shows how many passages fall on each side of the cut with a way to listen to them, lets you choose which part keeps the current name, turns the other into a new voice and opens its name editor. « Nouvelle voix… » gives a single passage a voice of its own. Both can be undone from their notification and never touch a voice fingerprint.
- Images in the capture notes: paste one with Cmd+V (capture screen or detached notepad), add it with the « Image » button next to « Horodatage », or drop it. Each image is a timed note entry with an editable caption and a remove button, and shows in the review. Images are stored as PNG without metadata, at most 4096 px, next to the session's data, never in SQLite. Markdown exports copy them to `attachments/<id>/` and link them; JSON entries carry an `image` key. Search and `hwyd-mcp` name the image without a link. Images are added during a capture only and are not sent to the summarizer.
- A welcome tour opens over the app on the first launch, when the library is empty. Six steps present recording, calendars, transcription, voice separation, summaries by your agent and the agent's context folder, and each offers its setup: allow calendar access (which turns meeting reminders on the first time, and asks for notifications), pick the calendars to follow, install the transcription model of the Mac's language, install the voice model, connect an installed agent in one click (installing the Claude Code or Codex ACP adapter with npm when it is missing), which also turns on automatic summaries for the sessions recorded from then on, choose the folder where it keeps your context. Each step has an animated banner, which stands still with Reduce Motion. Users who already have sessions are not interrupted. It opens again from Settings › General or the Help menu.

### Changed
- Calendar exclusions start empty instead of « RH, entretien, médical »: no meeting is left out of reminders until you add keywords in Settings › Calendar. This applies to anyone who never edited them.
- Three session kinds instead of five: « Mémo » (`voice-memo`, alone), « Échange » (`exchange`, with others) and « Réunion » (`meeting`). Calls, conversations and free sessions recorded before become exchanges, in the app, its filter, `hwyd-mcp` and the next export of each session; files already exported keep their old value until then. A new session is an exchange by default, titled « Échange du … ».
- Declaring the people present informed and agreeing no longer takes a switch before a disabled « Démarrer »: for an exchange or a meeting, the start button works in two steps. It first reads « Consentement recueilli » and lands the dated stamp, then becomes « Démarrer l’enregistrement ». The declaration and its time are recorded as before. The menu bar follows the same two steps, without the stamp.
- Recording a calendar meeting preselects « Réunion » instead of imposing it: the kind can be changed while recording, like any other session.

### Fixed
- Settings › General › « Mises à jour » showed the placeholder version 0.4.0 in development builds. It now shows the same version as the sidebar: the release number, or `<commit>-dev` for a local build.

## [0.16.0] - 2026-11-16

### Added
- Settings › General › « Langue de HWYD » (system language, Français, English) sets the interface, summaries and their exports, labels given to new voices and the examples. It applies at the next launch; Settings offer to relaunch. English summaries use English prompts at every stage and record their language; summaries already written keep theirs. Session exports, the MCP protocol and validation reasons sent to models are not translated. English summary quality is not benchmarked yet.
- Before recording a session with other people (any kind but a voice memo), the new session screen asks you to declare them informed and agreeing; « Démarrer » stays disabled until you do, and a dated stamp marks the declaration. The menu bar applies the same rule. The session and its JSON export record the declaration and its time (`consent_announced_at`). HWYD records your declaration, it does not collect consent from the participants, and the declaration is not consent to voice enrollment. The global shortcut and meeting reminders still start directly.

### Changed
- The new session screen is a centred card: name as title, kind as chips, microphone and language as menus, and its own actions.

## [0.15.0] - 2026-11-15

### Added
- Choose the microphone a session records, on the setup screen and while recording. HWYD remembers your last choice and uses the Mac's default input when that microphone is not connected. When macOS switches its default input during a recording (AirPods connecting, for example), HWYD asks first, with a notification offering « Basculer » or « Garder … » and the same question in the capture screen; not answering keeps the current microphone. For a Bluetooth headset, it warns that its microphone switches it to call mode. The permission to show notifications is asked the first time there is one to show, and no banner repeats a question already shown in the capture screen. If the microphone in use is unplugged, recording continues on the default input and HWYD tells you; with no microphone left, the session stops as interrupted and can be resumed. Exports and `hwyd-mcp` give the session's first microphone and each change. Switching has been checked with simulated devices; its behaviour with AirPods, Bluetooth headsets and USB interfaces is still to be confirmed on real hardware.
- « Reprendre l’enregistrement », in a session's header and its right-click menu, records the rest of a session you stopped or that was interrupted, up to 24 hours after it ended. The new audio follows the earlier audio, notes taken now follow the earlier ones, and the transcript marks « Reprise à … » where recording resumed. When recording stops, the whole session is transcribed again: corrections to its transcript are lost (you are asked to confirm first), and an existing summary is kept and marked as made from an earlier transcript. JSON exports and `hwyd-mcp` give where and when recording resumed.
- Exporting a summary (PDF or Markdown) first asks which sections to include, among those the summary has. « Résumé » is always included. « Contexte » starts unticked on every export, since its notes come from a coding agent's own sources and can be private; when ticked, its sources are exported with it. The PDF counts only the exported sections. Nothing is remembered between exports.
- Right-clicking a session, in the library or among the recent sessions of the sidebar, opens it, generates or regenerates its summary without opening it (or cancels a summary running or waiting), and deletes it. Deleting is unavailable while work runs or waits on the session.

### Changed
- Changing the audio output device during a recording no longer stops the session.

## [0.14.0] - 2026-11-14

### Added
- « Générer automatiquement » in Settings › Summary (off by default) starts a session's summary on its own, 10 seconds after the session is ready: transcript complete and every voice named, confirmed or ignored. A message announces each automatic summary and lets you cancel it. It makes one attempt per transcript version until the session has a summary, waits for other processing to end, and never processes sessions that ended before you turned it on. Turning it off drops the automatic summaries still waiting. When the summary cannot run (provider not configured), nothing is sent and the line under the Generate button says why. Known limits: a refused attempt is not retried until the transcript changes, and a session that was ready when you quit HWYD during its 10 seconds is not picked up at the next launch.
- The summary tab says when some voices are not identified yet, since the summary then refers to them generically.

### Changed
- The window no longer freezes for about a second when a meeting app takes the microphone during a capture: the capture now runs off the interface.
- Correcting voices or the transcript, or transcribing again, no longer deletes the summary. The summary tab says the transcript has changed since the summary; Regenerate refreshes it. Exports and MCP keep the summary and mark it stale, and its source references may point to passages that no longer exist.
- When a capture ends while other processing runs (a summary, a voice job, a model install), its transcription now waits its turn and starts on its own, instead of having to be started by hand. The transcript says it is waiting and can be cancelled.
- A processing request that cannot start now (another one runs, the session has no audio, the examples are open) says why in a message instead of doing nothing.
- A session being processed, voice recognition included, cannot be deleted until the processing ends or is cancelled; a message says so.
- When a summary cannot be generated (no API key, no model, no local server address, no agent command), a line under the Generate button says why.
- Notes or voice names written by an MCP client now show in the open app within a few seconds, even while you are editing or a processing runs, and are published to the export folder as soon as the app sees them.

### Fixed
- The summary tab no longer calls every draft local: with a hosted provider it names the provider the transcript is sent to, with an ACP agent it says the draft comes from the agent.
- English messages about a missing API key or model no longer read "a Anthropic" or "a OpenAI".
- When the local data cannot be opened at launch, the app now says so in a message instead of staying silent.
- Settings › Audio and voice now shows the voice separation models as installed only when they are on disk, instead of guessing from earlier sessions.
- Lifting an exclusion shows one message instead of two.
- An edit made in the app while an MCP client changed the same session is no longer stuck as unsaved: both changes are kept, and when both touched the same part (the notes, for instance) the app keeps yours and says so.
- A session an MCP client deletes while the app holds unsaved edits on it is no longer created again by the app: the edits are dropped and a message says so.

### Security
- **Deleting a session now deletes its audio.** Its audio files (both tracks), summary checkpoints, waveform cache and leftover job files are removed from the data folder, not only its notes and transcript. A file that cannot be removed is reported and retried on next launch. The first launch also removes the files left by sessions deleted with an earlier version. A session that is recording, transcribing or summarizing cannot be deleted. Voice fingerprints are unchanged: they belong to a person and are forgotten from the voice settings.

## [0.13.0] - 2026-11-13

### Added
- **In-app updates** with Sparkle: **Check for Updates…** in the app menu and the menu bar, and an Updates section in Settings › General. Automatic checks stay off until you accept the prompt shown on the second launch, no system profile is sent, and scheduled checks and relaunches wait until a capture or processing ends ([#21](https://github.com/alepee/how-was-your-day/pull/21)).
- **Summary export.** The summary tab has an export menu: PDF (A4, following the summary layout, every topic expanded) or Markdown (title, date and confirmed participants before the summary). Context notes from a coding agent stay out of both exports, since they can hold private information unrelated to the session.

### Changed
- Session tabs are ordered Summary, Transcript, Notes. A session opens on its summary when one exists, otherwise on its transcript.

### Fixed
- The microphone level no longer drops by about 30 dB when a meeting app opens the microphone after the capture started and switches on voice processing. The capture watches the processes reading audio input and restarts its stream once a newcomer has settled.

## [0.12.1] - 2026-11-13

### Fixed
- Recording now starts with audio interfaces that also have outputs (for example the Native Instruments Komplete Audio 6). macOS can leave a gap in channel numbers between the microphone and system audio; the check now only requires the microphone to come first. Channel counts, sample format and sample rate are still verified before recording starts.

## [0.12.0] - 2026-11-13

### Added
- Context notes written by a coding agent are shown in their own collapsible **Context** section, with their sources and a help button explaining that they do not come from the conversation.
- On wide windows (942 pt and more), an outline next to the summary lists sections and topics, highlights the one on screen and jumps to it.

### Changed
- **The summary tab is laid out for reading**: a column of bounded width, the overview first, then counters for decisions, next steps, topics and context notes that jump to their section. Key points appear as cards, decisions get an accent bar, and each next step is one row with its owner, action and due date.
- Source references are one compact button per item (`▸ 29:13 +2`): hovering lists every passage, clicking moves playback to the first one.
- Topics in Details can be collapsed; with more than three topics they start collapsed and **Expand all** opens them.

## [0.11.0] - 2026-11-10

### Added
- The interface is available in French and English, following the macOS language order or the per-app language.
- Transcription detects the language of each track (microphone and system) from its first 90 seconds, among the Apple Speech languages installed for HWYD. The setup screen can force one language, and a transcribed session can be transcribed again in another language.
- A notification offers to install a missing language and transcribe again. Settings › Audio & Voice lists and installs languages.
- Global shortcut to start or end a recording (default ⌃⌥⌘R), configurable in Settings › General.
- Exports add `track_locales`. `hwyd-pipeline languages` prints the installed and supported speech locales as JSON.

### Changed
- Releases are signed with a Developer ID certificate and notarized by Apple. macOS treats the app as new once: permissions and keychain access may be asked again.

### Removed
- The default transcription language setting.

### Fixed
- Retrying a failed transcription keeps the requested language.
- Chinese and Cantonese are recognized by language detection.

## [0.10.0] - 2026-11-10

### Added
- Recording works with a Bluetooth headset microphone: microphone and system audio run on separate device clocks, aligned on host time with drift compensation beyond 2 ms.

### Changed
- When buffers are lost, the error gives the cause counters.

## [0.9.1] - 2026-11-10

### Changed
- When a recording cannot start because of the audio layout, the message names the check that failed and the values read (channel count, stream order, sample format, sample rates).

## [0.9.0] - 2026-11-10

### Added
- **Nouvelle session** opens a setup screen; nothing is captured before recording starts.
- Stacked notifications in the corner of the window, with buttons when a decision is needed.
- Voice corrections can be undone from their notification, and a merged voice can be split back with **Séparer**.
- Each voice sample remembers its session. A person's samples can be withdrawn per session, the print erased, or the person excluded and later restored.

### Changed
- Voice enrollment happens on the voice tiles; the « Identité des voix » panel is gone.
- Voice prints have two channels, microphone and call, deduced from the track. Former « Proche » and « Salle » samples are merged into the microphone channel. Cross-channel suggestions use a stricter threshold (0.85).

## [0.8.0] - 2026-11-10

### Added
- **Agent (ACP)** summary provider: a local coding agent (Claude Code, Codex, Mistral Vibe, Grok, Gemini CLI or any ACP command) writes the summary, with a separate **Contexte** section for what it brings from its own context. The agent submits through a session-scoped `submit_summary` MCP tool; HWYD refuses edits, deletions and commands.
- Hosted providers list the provider's models after a key is saved; a rejected key is not stored.
- Meeting reminders offer « Rejoindre et enregistrer » and « Enregistrer ».

### Changed
- Choosing a hosted provider and saving its key is the opt-in; the separate "send transcripts" switch is gone.
- Hosted providers retry a stage once on invalid output, and errors name the failed rule.

## [0.7.0] - 2026-11-10

### Added
- Hosted summary providers: Mistral, OpenAI, Anthropic and Google Gemini, with your own API key stored in the macOS keychain. Hosted models read up to 200,000 characters per request.

### Changed
- Provider errors show the provider's own message.

## [0.6.0] - 2026-11-09

### Changed
- Quieter Studio interface: one name and icon for starting a session, a player half as tall, voice tiles on every tab, a single menu button per transcript line, explanations moved to tooltips and help buttons, four text sizes.
- Settings apply immediately, one per line, and show whether models are installed. « Données locales » and « Agents et exports » are merged.
- The example voice "Speaker 3" is renamed "Voix 3".

### Removed
- The audio retention preference, which never deleted anything (the stored value is kept).

## [0.5.0] - 2026-11-06

### Added
- Voice tiles: play one voice's passages, name it once for the recording, drag one voice onto another to merge them.
- Ignore a voice (typically a speaker echo): its passages are hidden from the transcript, exports, MCP and summaries, and can be restored.
- The active transcript line follows playback.
- Pause and resume a recording (⌘⇧P).
- `hwyd://session/<id>` links, exposed by MCP as `source`.

### Changed
- Releases are signed with an `Apple Development` identity instead of a self-signed certificate.

### Fixed
- Exports and MCP no longer promise a summary that was not generated.

## [0.4.0] - 2026-10-26

### Added
- Option to disable extended reasoning on compatible local servers.

### Changed
- Local summaries use bounded requests: short transcripts take two calls, longer ones are organized by topic and written from their original passages, with commitment checks before drafting.
- Audio model jobs and summary generation no longer run concurrently. Checkpoints stay resumable, and oversized inputs are rejected instead of truncated.

### Fixed
- A summary verification step is validated before being cached, and retried once when invalid.
- Pending edits are saved before the summary snapshot, cancellation is handled cleanly, and progress no longer shows a premature 100%.

## [0.3.0] - 2026-10-26

### Added
- Conservative "possible echo" markers on microphone fragments that match nearby system speech.
- MCP structured reads filter by time, track, speaker and attribution/echo.
- Summary stage progress and a context setting matching the loaded local model.

### Changed
- Stronger offline residual echo suppression before transcription.
- MCP transcript pages keep segment boundaries and default to 30,000 characters.
- Summaries map topics before writing from the original transcript, with local checkpoints.

## [0.2.1] - 2026-10-26

### Fixed
- Each confirmed person is listed once in session labels, MCP metadata and exports when several voice clusters link to them.

## [0.2.0] - 2026-10-26

### Added
- Voice memory: **Nommer et mémoriser** saves a local voice print; new diarized transcripts suggest remembered voices to confirm. Voice prints stay in the macOS keychain.

## [0.1.1] - 2026-10-26

### Added
- Offline echo cancellation before transcription and diarization; original audio is kept.
- Product page on GitHub Pages.

### Fixed
- Responsiveness on long transcripts (lazy rows, local speaker-name editing, cached waveforms).
- Calendar reminders stay active after opening or recording an event.

## [0.1.0] - 2026-10-25

### Added
- First experimental release for Apple Silicon and macOS 26+: separate microphone and system audio recording, local French transcription, optional diarization, notes and speaker corrections, optional local summaries, calendar reminders, Markdown/JSON exports and a standalone MCP server.

[Unreleased]: https://github.com/alepee/how-was-your-day/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/alepee/how-was-your-day/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/alepee/how-was-your-day/compare/v1.4.0...v1.5.0
[1.4.0]: https://github.com/alepee/how-was-your-day/compare/v1.3.1...v1.4.0
[1.3.1]: https://github.com/alepee/how-was-your-day/compare/v1.3.0...v1.3.1
[1.3.0]: https://github.com/alepee/how-was-your-day/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/alepee/how-was-your-day/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/alepee/how-was-your-day/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/alepee/how-was-your-day/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/alepee/how-was-your-day/compare/v0.19.0...v1.0.0
[0.19.0]: https://github.com/alepee/how-was-your-day/compare/v0.18.0...v0.19.0
[0.18.0]: https://github.com/alepee/how-was-your-day/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/alepee/how-was-your-day/compare/v0.16.0...v0.17.0
[0.16.0]: https://github.com/alepee/how-was-your-day/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/alepee/how-was-your-day/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/alepee/how-was-your-day/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/alepee/how-was-your-day/compare/v0.12.1...v0.13.0
[0.12.1]: https://github.com/alepee/how-was-your-day/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/alepee/how-was-your-day/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/alepee/how-was-your-day/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/alepee/how-was-your-day/compare/v0.9.1...v0.10.0
[0.9.1]: https://github.com/alepee/how-was-your-day/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/alepee/how-was-your-day/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/alepee/how-was-your-day/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/alepee/how-was-your-day/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/alepee/how-was-your-day/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/alepee/how-was-your-day/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/alepee/how-was-your-day/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/alepee/how-was-your-day/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/alepee/how-was-your-day/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/alepee/how-was-your-day/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/alepee/how-was-your-day/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/alepee/how-was-your-day/releases/tag/v0.1.0
