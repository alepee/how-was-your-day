import AppKit
import SwiftUI
import HWYDCore
/// The shared manual clock, named apart from the snapshots' capture clock below.
private typealias StillClock = ManualClock

@MainActor enum Snapshotter {
    static func run(into directory: URL) {
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { print(error); return }
        for preference in [AppearancePreference.light, .dark] {
            let destination = directory.appendingPathComponent(preference.rawValue)
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            runTheme(into: destination, preference: preference)
        }
    }
    /// A session of the user's, ended an hour ago, where recording resumed once: the header offers
    /// to resume again and the transcript marks where it did. No capture can start.
    private static func renderResumedSession(preferences: SettingsStore, to url: URL) {
        let alice = Speaker(label: "Alice", confirmed: true), you = Speaker(label: "Vous", confirmed: true) // l10n:ignore
        var item = Recording(title: "Point d’équipe", kind: .meeting, startedAt: Date().addingTimeInterval(-5400), duration: 1260, speakers: [alice, you], segments: [ // l10n:ignore
            .init(start: 14, end: 22, speakerID: alice.id, source: .system, text: "On fait le point sur la livraison de jeudi."), // l10n:ignore
            .init(start: 25, end: 31, speakerID: you.id, source: .mic, text: "Il reste la relecture des textes."), // l10n:ignore
            .init(start: 742, end: 750, speakerID: you.id, source: .mic, text: "On reprend : la relecture est faite."), // l10n:ignore
            .init(start: 753, end: 760, speakerID: alice.id, source: .system, text: "Parfait, je prépare l’annonce.")]) // l10n:ignore
        item.audioChunks = [.init(source: .mic, relativePath: "preview-mic.caf", start: 0, duration: 1260)]
        item.endedAt = Date().addingTimeInterval(-3600)
        item.boundaries = [CaptureBoundary(offset: 735, at: Date().addingTimeInterval(-4200), reason: .resumed, microphone: "MacBook Pro Microphone")]
        let model = AppModel(environment: .preview(recordings: [item], preferences: preferences, capture: .unavailable("Snapshots never record."))) // l10n:ignore
        model.select(item); model.activeTab = .transcript
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: url)
        do {
            let audio = try TemporaryAudioLocator()
            let folder = try audio.sessionFolder(for: item.id)
            item.audioChunks = try [AudioSource.mic, .system].map { source in
                let name = source.rawValue + ".caf"
                let phase = source == .mic ? 0.0 : 1.4
                let rate = 100.0
                let samples = (0..<Int(item.duration * rate)).map { frame in
                    let t = Double(frame) / rate
                    return Float(max(0, sin(t * 0.22 + phase)) * abs(sin(t * 0.73 + phase)) * sin(t * 21))
                }
                try Synthesis.write(samples, rate: rate, to: folder.url.appendingPathComponent(name))
                return AudioChunk(source: source, relativePath: folder.chunkPath(name), start: 0, duration: item.duration)
            }
            var environment = AppEnvironment.preview(recordings: [item], preferences: preferences, capture: .unavailable("Snapshots never record.")) // l10n:ignore
            environment.user.audio = audio
            let model = AppModel(environment: environment)
            model.select(item)
            model.beginTrim(item)
            model.trimStart = 25
            model.trimEnd = 750
            if let selection = RecordingTrim(start: model.trimStart, end: model.trimEnd, in: item) {
                render(TrimConfirmation(recording: item, selection: selection, close: {}).environmentObject(model),
                       size: .init(width: 560, height: 640), to: url.deletingLastPathComponent().appendingPathComponent("recording-trim-confirmation.png"))
            }
            render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: url.deletingLastPathComponent().appendingPathComponent("recording-trim.png"))
        } catch { print(error) }
    }
    /// The « Qui parle ici ? » sheet on a session of the user's: an unnamed voice long enough to be
    /// retained, other voices of the session, and known people with and without a print.
    private static func renderSpeakerEditor(preferences: SettingsStore, into directory: URL) {
        let you = Speaker(label: "Vous", confirmed: true), camille = Speaker(label: "Camille", confirmed: true), unknown = Speaker(label: "Voix 3") // l10n:ignore
        let item = Recording(title: "Point d’équipe", kind: .meeting, startedAt: Date().addingTimeInterval(-5400), duration: 1260, speakers: [you, camille, unknown], segments: [ // l10n:ignore
            .init(start: 10, end: 22, speakerID: camille.id, source: .system, text: "On fait le point sur la livraison de jeudi."), // l10n:ignore
            .init(start: 25, end: 31, speakerID: you.id, source: .mic, text: "Il reste la relecture des textes."), // l10n:ignore
            .init(start: 40, end: 70, speakerID: unknown.id, source: .system, text: "Je peux m’en charger demain matin, si tout le monde est d’accord."), // l10n:ignore
            .init(start: 72, end: 80, speakerID: camille.id, source: .system, text: "Parfait, merci.")]) // l10n:ignore
        let model = AppModel(environment: .preview(recordings: [item], preferences: preferences, capture: .unavailable("Snapshots never record."))) // l10n:ignore
        model.select(item)
        var jordan = VoicePerson(name: "Jordan Marchal"); jordan.opposed = true // l10n:ignore
        model.people = ["Zoé Martin", "Émile Durand", "Léa Moreau", "Alice Bernard", "Marc Léandri", "Camille Marty", "Brice Amar"].map { name in // l10n:ignore
            var person = VoicePerson(name: name)
            if name.hasPrefix("L") || name.hasPrefix("É") { person.enrollmentRequestedAt = Date() } // l10n:ignore
            return person
        } + [jordan]
        model.editingSpeakerID = unknown.id
        render(SpeakerEditor().environmentObject(model), size: .init(width: 520, height: 470), to: directory.appendingPathComponent("studio-speaker.png"))
        // Dozens of known people: the field filters them as the name is typed.
        model.speakerName = "lea" // l10n:ignore
        render(SpeakerEditor().environmentObject(model), size: .init(width: 520, height: 470), to: directory.appendingPathComponent("studio-speaker-search.png"))
    }
    /// A capture clock the snapshots set by hand.
    @MainActor private final class ManualClock { var time: TimeInterval = 0 }
    /// Lets the tasks of the main actor run until `condition` holds, at most five seconds.
    private static func settle(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    /// Every scene gets its own preview model: fictional sessions, simulated capture, in-memory
    /// preferences holding the theme. Nothing real is read or written, and no state is forced
    /// into a model: each one reaches its state through its own requests and doubles.
    private static func runTheme(into directory: URL, preference: AppearancePreference) {
        let preferences = InMemorySettings()
        preferences.set(preference.rawValue, for: .appearance)
        let model = AppModel(environment: .preview(preferences: preferences))
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 770), to: directory.appendingPathComponent("studio-library.png"))
        var playerExample = Recording(title: "Aperçu synthétique du lecteur") // l10n:ignore
        playerExample.duration = 120
        playerExample.audioChunks = [.init(source: .mic, relativePath: "preview-mic.caf", start: 0, duration: 120), .init(source: .system, relativePath: "preview-system.caf", start: 0, duration: 120)]
        model.playbackTime = 43
        for (source, shift) in [(AudioSource.mic, 0), (.system, 37)] {
            model.trackEnvelopes[source] = TrackEnvelope(peaks: (0..<600).map { index in
                let phrase = (index + shift) % 140
                return phrase < 85 ? Float(abs(sin(Double(index + shift) * 0.21)) * 0.5 + 0.02) : 0
            }, available: true)
        }
        render(SessionPlayerView(recording: playerExample).environmentObject(model), size: .init(width: 730, height: 220), to: directory.appendingPathComponent("studio-player.png"))
        model.toggleMute(.system)
        render(SessionPlayerView(recording: playerExample).environmentObject(model), size: .init(width: 730, height: 220), to: directory.appendingPathComponent("studio-player-muted.png"))
        model.toggleMute(.system)
        // The same session once its audio was erased: the waveform stays, dimmed, with the date.
        var erasedExample = playerExample; erasedExample.audioErasedAt = Date(timeIntervalSince1970: 1_794_960_000)
        render(SessionPlayerView(recording: erasedExample).environmentObject(model), size: .init(width: 730, height: 220), to: directory.appendingPathComponent("studio-player-erased.png"))
        model.trackEnvelopes = [:]; model.playbackTime = 0
        model.selectedID = model.recordings.first?.id
        model.activeTab = .transcript
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-transcript.png"))
        // Playback follow: the passage heard at 0:25 is highlighted. No audio is played.
        model.playbackTime = 25; model.updatePlaybackFocus()
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-transcript-follow.png"))
        model.playbackTime = 0; model.playback.activeSegmentIDs = []
        renderResumedSession(preferences: preferences, to: directory.appendingPathComponent("studio-transcript-resumed.png"))
        renderVoiceTiles(preferences: preferences, to: directory.appendingPathComponent("studio-voices.png"))
        renderVoiceTiles(preferences: preferences, to: directory.appendingPathComponent("studio-voices-queued.png"), queued: true)
        renderVoiceProcessing(preferences: preferences, to: directory.appendingPathComponent("studio-voices-processed.png"))
        var splitExample = TranscriptSegment(start: 12, end: 16, speakerID: nil, source: .mic, text: "Oui. Bonjour à tous.") // l10n:ignore
        splitExample.words = [.init(text: "Oui.", start: 12, end: 12.5), .init(text: " Bonjour", start: 13, end: 14), .init(text: " à", start: 14, end: 14.5), .init(text: " tous.", start: 14.5, end: 16)] // l10n:ignore
        render(SegmentSplitView(recordingID: model.selectedID!, segment: splitExample).environmentObject(model), size: .init(width: 580, height: 490), to: directory.appendingPathComponent("studio-split.png"))
        if let example = model.selected,
           let pivot = example.segments.last(where: { segment in example.speakers.first { $0.id == segment.speakerID }?.confirmed == true && example.voiceSplit(at: segment.id)?.before.isEmpty == false }) {
            render(VoiceSplitSheet(recording: example, segment: pivot) { _ in }.environmentObject(model), size: .init(width: 600, height: 470), to: directory.appendingPathComponent("studio-voice-split.png"))
        }
        model.activeTab = .notes
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-notes.png"))
        model.activeTab = .summary
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-summary.png"))
        // Summary with an active multi-passage evidence playback highlighted on both waveforms (realistic 48 min meeting).
        if var evidenceItem = model.recordings.first {
            evidenceItem.duration = 2880
            evidenceItem.audioChunks = [
                .init(source: .mic, relativePath: "preview-mic.caf", start: 0, duration: 2880),
                .init(source: .system, relativePath: "preview-system.caf", start: 0, duration: 2880)
            ]
            if evidenceItem.segments.count >= 5 {
                evidenceItem.segments[0].start = 510; evidenceItem.segments[0].end = 522
                evidenceItem.segments[1].start = 1448; evidenceItem.segments[1].end = 1462
                evidenceItem.segments[2].start = 2627; evidenceItem.segments[2].end = 2638
                evidenceItem.segments[3].start = 2660; evidenceItem.segments[3].end = 2675
                evidenceItem.segments[4].start = 2700; evidenceItem.segments[4].end = 2714
                if var prov = evidenceItem.summaryProvenance, !prov.structured.decisions.isEmpty {
                    prov.structured.decisions[0].evidence_segment_ids = [evidenceItem.segments[0].id, evidenceItem.segments[1].id, evidenceItem.segments[2].id]
                    evidenceItem.summaryProvenance = prov
                }
            }
            let evidenceModel = AppModel(environment: .preview(recordings: [evidenceItem], preferences: preferences))
            evidenceModel.selectedID = evidenceItem.id
            evidenceModel.activeTab = .summary
            for (source, shift) in [(AudioSource.mic, 0), (.system, 37)] {
                evidenceModel.trackEnvelopes[source] = TrackEnvelope(peaks: (0..<600).map { index in
                    let phrase = (index + shift) % 140
                    return phrase < 85 ? Float(abs(sin(Double(index + shift) * 0.21)) * 0.5 + 0.02) : 0
                }, available: true)
            }
            let cited = Array(evidenceItem.segments.prefix(3))
            let playlist = AppModel.evidencePlaylist(for: cited, duration: evidenceItem.duration)
            evidenceModel.playback.evidence = EvidencePlayback(key: "decision-0", recordingID: evidenceItem.id, playlist: playlist, startIndex: 0, currentIndex: 1)
            evidenceModel.playback.isPlaying = true
            evidenceModel.playbackTime = 1455
            render(RootView().environmentObject(evidenceModel), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-summary-evidence.png"))
        }
        // Summary export of the demo session, laid out as the user would receive it. No real data.
        if let item = model.selected, item.summary != nil {
            try? SummaryPDF.write(item, to: directory.appendingPathComponent("summary-export.pdf"))
            // A long synthetic summary checks pagination, assignees and due dates.
            if var long = item.summaryProvenance, let firstAction = long.structured.action_items.first {
                let sample = long.structured
                long.structured.decisions = Array(repeating: sample.decisions, count: 6).flatMap { $0 }
                long.structured.action_items = (0..<6).map { index in
                    var action = firstAction
                    action.assignee_name = ["Camille Durand", nil, "Léa"][index % 3]; action.due_date = index.isMultiple(of: 2) ? "vendredi" : nil // l10n:ignore
                    return action
                }
                long.structured.details = (0..<9).compactMap { index in
                    guard var topic = sample.details?[index % (sample.details?.count ?? 1)] else { return nil }
                    topic.text = Array(repeating: topic.text, count: index == 4 ? 40 : 1 + index % 3).joined(separator: "\n")
                    return topic
                }
                var copy = item; copy.summaryProvenance = long
                try? SummaryPDF.write(copy, to: directory.appendingPathComponent("summary-export-long.pdf"))
            }
            try? SummaryExport.markdown(item)?.write(to: directory.appendingPathComponent("summary-export.md"), atomically: true, encoding: .utf8)
            // Agent summary written with notes, with a synthetic context note: the export sheet and its notes warning,
            // and an export that keeps the note but not the details.
            if var agent = item.summaryProvenance {
                agent.usedNotes = true
                agent.structured.context = [SummaryContextNote(title: "Projet exemple", text: "Prolonge une décision fictive du mois précédent.", sources: ["notes/exemple.md"])] // l10n:ignore
                var copy = item; copy.summaryProvenance = agent; copy.summary = agent.markdown
                render(SummaryExportSheet(recording: copy, format: .pdf) { _ in }, size: .init(width: 440, height: 480), to: directory.appendingPathComponent("studio-summary-export-sheet.png"))
                let chosen = SummarySection.exportDefault.union([.context]).subtracting([.details])
                try? SummaryPDF.write(copy, sections: chosen, to: directory.appendingPathComponent("summary-export-context.pdf"))
                try? SummaryExport.markdown(copy, sections: chosen)?.write(to: directory.appendingPathComponent("summary-export-context.md"), atomically: true, encoding: .utf8)
            }
        }
        // Toasts come from their own model, so the other scenes show none.
        let toasts = AppModel(environment: .preview(preferences: preferences))
        toasts.selectedID = toasts.recordings.first?.id; toasts.activeTab = .summary
        toasts.notifier.notify(.error(String(localized: "Synthèse : \(AgentSummaryFailure.timedOut.localizedDescription)"),
                                      actions: [.perform(String(localized: "Réessayer")) {}, .navigate(String(localized: "Réglages"), to: .summarySettings)]))
        let sampleTitle = "Point produit" // l10n:ignore
        toasts.notifier.notify(.success(String(localized: "Synthèse prête : \(sampleTitle)"), actions: [.perform(String(localized: "Afficher")) {}]))
        let sampleName = "Camille"
        toasts.notifier.notify(.info(String(localized: "Voix nommée \(sampleName) dans toute cette session.") + " " + String(localized: "Nommer une voix ne crée pas d’empreinte vocale.")))
        render(RootView().environmentObject(toasts), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-toasts.png"))
        let previousSelection = model.selectedID
        if let consentExample = model.recordings.first(where: { $0.recordingConsentExcerpt != nil }) {
            _ = model.markConsentStampSeen(consentExample.id)
            model.select(consentExample)
            render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-recording-consent.png"))
            model.playback.consentID = consentExample.id
            model.playbackTime = 6.5
            render(RootView().environmentObject(model), size: .init(width: 860, height: 720), to: directory.appendingPathComponent("studio-recording-consent-playing.png"))
            model.playback.consentID = nil
            model.playbackTime = 0
        }
        model.requestNewSession(); model.newSessionKind = .meeting
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-new-session.png"))
        model.showNewSession = false
        let hour = Calendar.current.dateInterval(of: .hour, for: Date())?.start ?? Date()
        model.proposedMeetings = [.init(id: "preview-product", title: "Point produit", start: hour, end: hour.addingTimeInterval(3600), calendarTitle: "Travail"),
                                  .init(id: "preview-one-one", title: "1:1 Camille", start: hour.addingTimeInterval(1800), end: hour.addingTimeInterval(3600), calendarTitle: "Perso")] // l10n:ignore
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-proposed-meeting.png"))
        let alerts = model.proposedMeetings ?? []
        model.proposedMeetings = nil; model.selectedID = previousSelection
        let meet = ConversationApp(id: "com.google.Chrome", name: "Google Chrome")
        for (name, meetings) in [("floating-proposal-meetings", alerts), ("floating-proposal", [])] {
            render(FloatingAlertCard(alert: ConversationAlerts.alert(meet, meetings: meetings) { _ in }) { _ in }.padding(20).background(Studio.background),
                   size: .init(width: 420, height: meetings.isEmpty ? 190 : 260), to: directory.appendingPathComponent("\(name).png"))
        }
        let reminders = FloatingAlertCenter(lifetime: FloatingAlertLifetime(seconds: 0))
        CalendarReminders(alerts: reminders) { _, _ in } open: {}.update([
            .init(id: "preview-online", title: "Point produit", start: hour.addingTimeInterval(3600), end: hour.addingTimeInterval(5400), calendarTitle: "Travail", meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")),
            .init(id: "preview-room", title: "Atelier en salle", start: hour.addingTimeInterval(3600), end: hour.addingTimeInterval(5400), calendarTitle: "Travail")
        ], minutes: 5, now: hour.addingTimeInterval(3400)) // l10n:ignore
        render(FloatingAlertStack(center: reminders).background(Studio.background), size: .init(width: 420, height: 330), to: directory.appendingPathComponent("floating-reminders.png"))
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 1500), to: directory.appendingPathComponent("studio-summary-full.png"))
        // Wide window: the outline appears beside the reading column.
        render(RootView().environmentObject(model), size: .init(width: 1440, height: 1500), to: directory.appendingPathComponent("studio-summary-wide.png"))
        renderCapture(of: model.selected, preferences: preferences, into: directory)
        // Processing: a transcription runs, held by its job, then waits behind a summary.
        var pending = Recording(title: "Préparer le prototype") // l10n:ignore
        pending.transcriptState = .pending
        let running = WorkCoordinator()
        // Beside it in the sidebar, a session with voices left to name.
        var toName = DemoContent.recordings()[0]; toName.isDemo = false; toName.state = .sealed; toName.startedAt = pending.startedAt.addingTimeInterval(-3600)
        let processing = AppModel(environment: .preview(recordings: [pending, toName], preferences: preferences, coordinator: running))
        processing.selectedID = pending.id; processing.activeTab = .transcript
        hold(.transcription(session: pending.id), on: running)
        settle { processing.processingID == pending.id }
        render(RootView().environmentObject(processing), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-processing.png"))
        // Once the recording ends the user lands on the notes; the guide under the player says the step and its share.
        processing.showPostRecording(pending.id, progress: .init(step: .transcription, fraction: 0.42))
        processing.activeTab = .notes
        render(RootView().environmentObject(processing), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-post-recording.png"))
        // A failure stays under the player with its cause and one way out.
        var failed = pending; failed.transcriptState = .failed
        let stopped = AppModel(environment: .preview(recordings: [failed], preferences: preferences))
        stopped.selectedID = failed.id; stopped.activeTab = .notes
        stopped.showPostRecording(failed.id, stop: .failed(at: .transcription, detail: "Le helper a échoué.")) // l10n:ignore
        render(RootView().environmentObject(stopped), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-post-recording-failed.png"))
        // A fresh transcript with voices to name: the automatic summary waits for them.
        var fresh = DemoContent.recordings()[0]; fresh.isDemo = false; fresh.state = .sealed; fresh.summary = nil; fresh.summaryProvenance = nil
        let ready = AppModel(environment: .preview(recordings: [fresh], preferences: preferences))
        ready.summarySettings.enabled = true; ready.summarySettings.automatic = true
        ready.selectedID = fresh.id; ready.activeTab = .notes
        ready.showPostRecording(fresh.id, fresh: true)
        render(RootView().environmentObject(ready), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-post-recording-ready.png"))
        // Voices named with their voice kept: the voice step runs again while they are memorized.
        var named = fresh; named.speakers = named.speakers.map { var voice = $0; voice.confirmed = true; return voice }
        let romain = VoicePerson(name: "Romain") // l10n:ignore
        let memorizing = WorkCoordinator()
        let enrolling = AppModel(environment: .preview(recordings: [named], preferences: preferences, coordinator: memorizing))
        enrolling.summarySettings.enabled = true; enrolling.summarySettings.automatic = true
        enrolling.people = [romain]; enrolling.selectedID = named.id; enrolling.activeTab = .notes
        enrolling.showPostRecording(named.id, fresh: true)
        hold(.enrollment(session: named.id, person: romain.id), on: memorizing)
        settle { enrolling.voiceWork(of: named.id) != nil }
        render(RootView().environmentObject(enrolling), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-post-recording-voices.png"))
        // A transcription requested while other work runs says it waits its turn.
        var waiting = pending; waiting.transcriptState = .unavailable
        let busy = WorkCoordinator()
        let queued = AppModel(environment: .preview(recordings: [waiting], preferences: preferences, coordinator: busy))
        queued.selectedID = waiting.id; queued.activeTab = .transcript
        hold(.summary(session: UUID()), on: busy); hold(.transcription(session: pending.id), on: busy)
        settle { queued.work.isQueued(.transcription(session: pending.id)) }
        render(RootView().environmentObject(queued), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-processing-queued.png"))
        pending.transcriptState = .ready
        pending.segments = [.init(start: 0.12, end: 6.17, speakerID: nil, source: .mic, text: "Bonjour Antoine, la réunion commence à 9h. Nous devons préparer le prototype pour vendredi.")] // l10n:ignore
        pending.transcriptVersion = 1
        let transcribed = AppModel(environment: .preview(recordings: [pending], preferences: preferences))
        transcribed.selectedID = pending.id; transcribed.activeTab = .transcript
        render(RootView().environmentObject(transcribed), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-asr.png"))
        // The summary button explains why it is unavailable: summaries are off.
        transcribed.activeTab = .summary
        render(RootView().environmentObject(transcribed), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-summary-unavailable.png"))
        // Summary tab of the user's own session with a voice left unidentified: before a summary,
        // then above an existing one; then a summary the transcript outgrew after a correction.
        var reviewed = DemoContent.recordings()[0]; reviewed.isDemo = false; reviewed.state = .sealed
        var unsummarized = reviewed; unsummarized.summary = nil; unsummarized.summaryProvenance = nil
        var corrected = reviewed
        if let unknown = corrected.speakers.first(where: { !$0.confirmed }) { try? corrected.renameSpeaker(unknown.id, to: "Léa") } // l10n:ignore
        for (item, name) in [(unsummarized, "studio-summary-voices-pending"), (reviewed, "studio-summary-voices"), (corrected, "studio-summary-stale")] {
            let summary = AppModel(environment: .preview(recordings: [item], preferences: preferences))
            summary.summarySettings.enabled = true
            summary.selectedID = item.id; summary.activeTab = .summary
            render(RootView().environmentObject(summary), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent(name + ".png"))
        }
        let empty = AppModel(environment: .preview(recordings: [], preferences: preferences))
        render(RootView().environmentObject(empty), size: .init(width: 900, height: 700), to: directory.appendingPathComponent("studio-empty.png"))
        // The welcome tour of a first launch: nothing installed, every agent found, Claude Code missing its adapter.
        var firstEnvironment = AppEnvironment.preview(recordings: [], preferences: InMemorySettings([SettingKey<String?>.appearance.name: preference.rawValue]))
        firstEnvironment.initialLocales = SpeechLocales(installed: [], supported: ["de-DE", "en-US", "es-ES", "fr-FR"])
        firstEnvironment.agentDiscovery = FixedAgentDiscovery(["codex-acp", "vibe-acp", "grok agent stdio", "gemini --experimental-acp"],
                                                              installable: [ACPAgentPreset.claudeCode.command, ACPAgentPreset.claudeDesktop.command])
        let firstLaunch = AppModel(environment: firstEnvironment)
        firstLaunch.summarySettings.detectAgents()
        settle { !firstLaunch.summarySettings.installableAgents.isEmpty }
        // Calendar access granted, one of five calendars followed (fictional, no system calendar is read).
        firstLaunch.calendar.enabled = true
        firstLaunch.calendar.calendars = [.init(id: "work", title: "Travail", account: "Google"), // l10n:ignore
                                          .init(id: "team", title: "Équipe produit", account: "Google"), // l10n:ignore
                                          .init(id: "home", title: "Famille", account: "iCloud"), // l10n:ignore
                                          .init(id: "birthdays", title: "Anniversaires", account: "Autre"), // l10n:ignore
                                          .init(id: "holidays", title: "Fêtes (France)", account: "Abonnements")] // l10n:ignore
        firstLaunch.calendar.selectedCalendars = ["work"]
        for step in OnboardingStep.allCases {
            firstLaunch.onboarding.present(at: step)
            let tour = OnboardingView(guide: firstLaunch.onboarding).environmentObject(firstLaunch)
            render(tour, size: .init(width: 560, height: NSHostingView(rootView: tour).fittingSize.height),
                   to: directory.appendingPathComponent("studio-onboarding-\(step.rawValue + 1)-\(step).png"))
        }
        // Summaries turned on with the default agent, which this Mac lacks: installable, then missing
        // with another agent found, then missing with none.
        for (name, discovery) in [("installable", FixedAgentDiscovery(["codex-acp"], installable: [ACPAgentPreset.claudeCode.command])),
                                  ("missing", FixedAgentDiscovery(["codex-acp"])), ("none", FixedAgentDiscovery())] {
            var environment = AppEnvironment.preview(recordings: [], preferences: InMemorySettings([SettingKey<String?>.appearance.name: preference.rawValue]))
            environment.agentDiscovery = discovery
            let setup = AppModel(environment: environment)
            setup.summarySettings.enabled = true
            setup.summarySettings.checkAgent()
            settle { setup.summarySettings.agentReadiness != .unknown }
            setup.showSettings = true; setup.settingsCategory = .summary
            render(RootView().environmentObject(setup), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-settings-summary-agent-\(name).png"))
        }
        // A ready agent that offers its models, with a lighter one chosen for summaries.
        var modelEnvironment = AppEnvironment.preview(recordings: [], preferences: InMemorySettings([SettingKey<String?>.appearance.name: preference.rawValue]))
        modelEnvironment.agentDiscovery = FixedAgentDiscovery([ACPAgentPreset.claudeDesktop.command])
        modelEnvironment.agentModels = FixedAgentModelCatalog([ACPAgentPreset.claudeDesktop.command: AgentModels(models: [
            AgentModel(id: "default", name: "Default (recommended)", detail: "Opus 5.5"), AgentModel(id: "opus", name: "Opus 5.5"), // l10n:ignore
            AgentModel(id: "sonnet", name: "Sonnet 5.5"), AgentModel(id: "haiku", name: "Haiku 5.5")], current: "opus")]) // l10n:ignore
        let withModel = AppModel(environment: modelEnvironment)
        withModel.summarySettings.enabled = true
        withModel.summarySettings.agentCommand = ACPAgentPreset.claudeDesktop.command
        withModel.summarySettings.chooseModel("sonnet")
        withModel.summarySettings.checkAgent()
        settle { if case .offered = withModel.summarySettings.modelOffer { true } else { false } }
        withModel.showSettings = true; withModel.settingsCategory = .summary
        render(RootView().environmentObject(withModel), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-settings-summary-agent-model.png"))
        // An agent HWYD does not know, given by its command.
        let custom = AppModel(environment: .preview(recordings: [], preferences: InMemorySettings([SettingKey<String?>.appearance.name: preference.rawValue])))
        custom.summarySettings.enabled = true
        custom.summarySettings.agentCommand = "opencode acp" // l10n:ignore
        custom.showSettings = true; custom.settingsCategory = .summary
        render(RootView().environmentObject(custom), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-settings-summary-agent-custom.png"))
        print("Snapshots: \(directory.path)")
    }
    /// Starts a job on the coordinator that runs until the process ends: the views show what the
    /// coordinator reports, as they do for real work.
    private static func hold(_ job: WorkJob, on coordinator: WorkCoordinator) {
        Task { await coordinator.request(job) { try? await Task.sleep(for: .seconds(3600)) } }
    }
    /// A simulated capture of the example `shown`, at 18:42 on a clock the snapshot sets, with
    /// fixed levels, then paused; the settings and the menu are rendered while it runs.
    private static func renderCapture(of shown: Recording?, preferences: InMemorySettings, into directory: URL) {
        guard let shown else { return }
        let clock = ManualClock(), capture = SimulatedCapture(animatesLevels: false)
        // The example being recorded is not listed among the recent sessions.
        let model = AppModel(environment: .preview(examples: DemoContent.recordings().filter { $0.title != shown.title }, preferences: preferences,
                                                   capture: .simulated { capture }, clock: { clock.time }))
        model.startCapture(kind: shown.kind, title: shown.title)
        settle { model.activeCaptureID != nil }
        guard let id = model.activeCaptureID else { return }
        model.update(id) { $0.notes = shown.notes; $0.noteEntries = shown.noteEntries; $0.consentAnnounced = shown.consentAnnounced }
        clock.time = 1122; capture.emit(.levels(mic: 0.65, system: 0.35))
        settle { model.elapsed == 1122 && model.micLevel == 0.65 }
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 850), to: directory.appendingPathComponent("studio-capture.png"))
        func renderOverlay(_ name: String, _ layout: RecordingOverlayLayout, _ end: EndConfirmation, using model: AppModel = model) {
            let saved = model.recordingOverlay
            model.recordingOverlay = layout
            render(RecordingOverlayView(end: end).environmentObject(model), size: layout == .vertical ? .init(width: 120, height: 360) : .init(width: 400, height: 80),
                   to: directory.appendingPathComponent(name))
            model.recordingOverlay = saved
        }
        renderOverlay("studio-overlay.png", .horizontal, EndConfirmation())
        renderOverlay("studio-overlay-vertical.png", .vertical, EndConfirmation())
        let armed = EndConfirmation(clock: StillClock()) // never advanced: End stays armed
        _ = armed.press()
        renderOverlay("studio-overlay-end-armed.png", .horizontal, armed)
        renderOverlay("studio-overlay-vertical-end-armed.png", .vertical, armed)
        model.toggleCapturePause()
        settle { model.isCapturePaused }
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 850), to: directory.appendingPathComponent("studio-capture-paused.png"))
        renderOverlay("studio-overlay-paused.png", .horizontal, EndConfirmation())
        renderOverlay("studio-overlay-vertical-paused.png", .vertical, EndConfirmation())
        model.toggleCapturePause()
        settle { !model.isCapturePaused }
        render(NotepadWindow().environmentObject(model), size: .init(width: 500, height: 650), to: directory.appendingPathComponent("studio-notepad.png"))
        // Hold the fictional picker open, then fail it without touching ScreenCaptureKit.
        let pickerClock = ManualClock(), pickerCapture = SimulatedCapture(animatesLevels: false)
        var preview = AppEnvironment.preview(recordings: [], preferences: preferences, capture: .simulated { pickerCapture }, clock: { pickerClock.time })
        var answer: CheckedContinuation<CGImage?, Error>?
        preview.user.windowScreenshot = { try await withCheckedThrowingContinuation { answer = $0 } }
        let picking = AppModel(environment: preview)
        picking.startCapture()
        settle { picking.activeCaptureID != nil }
        pickerClock.time = clock.time
        pickerCapture.emit(.levels(mic: 0.65, system: 0.35))
        settle { picking.elapsed == clock.time && picking.micLevel == 0.65 }
        picking.captureWindowNote()
        settle { answer != nil }
        renderOverlay("studio-overlay-picking.png", .horizontal, EndConfirmation(), using: picking)
        renderOverlay("studio-overlay-vertical-picking.png", .vertical, EndConfirmation(), using: picking)
        answer?.resume(throwing: NoteImageError.notAnImage)
        settle { picking.windowNoteStatus != .picking }
        renderOverlay("studio-overlay-failed.png", .horizontal, EndConfirmation(), using: picking)
        renderOverlay("studio-overlay-vertical-failed.png", .vertical, EndConfirmation(), using: picking)
        picking.stopCapture(reveal: false)
        // The examples supply a fictional window and keep its screenshot in memory.
        capture.emit(.levels(mic: 0.65, system: 0.35))
        settle { model.micLevel == 0.65 }
        model.captureWindowNote()
        settle { model.windowNoteStatus != .picking && model.windowNoteStatus != .saving }
        if model.windowNoteStatus == .added {
            renderOverlay("studio-overlay-image.png", .horizontal, EndConfirmation())
            renderOverlay("studio-overlay-vertical-image.png", .vertical, EndConfirmation())
            render(NotepadWindow().environmentObject(model), size: .init(width: 500, height: 900), to: directory.appendingPathComponent("studio-notepad-image.png"))
        }
        // AirPods connect and become the system default input: the capture only offers them.
        let airpods = MicrophoneDevice(uid: "preview.airpods", name: "AirPods de Camille", transport: .bluetooth) // l10n:ignore
        Task { await capture.offer(airpods) }
        settle { model.microphoneOffer != nil }
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 980), to: directory.appendingPathComponent("studio-capture-microphone-offer.png"))
        render(NotepadWindow().environmentObject(model), size: .init(width: 500, height: 650), to: directory.appendingPathComponent("studio-notepad-microphone-offer.png"))
        model.declineMicrophoneOffer()
        // A simulation never asks: the question is drawn on its own.
        let prompt = InactivityPrompt(silence: 300, stopsAt: Date().addingTimeInterval(102))
        render(InactivityCallout(prompt: prompt).padding(24).background(Studio.background).environmentObject(model), size: .init(width: 620, height: 170),
               to: directory.appendingPathComponent("studio-capture-inactivity.png"))
        let ended = InactivityPrompt(silence: 60, stopsAt: Date().addingTimeInterval(102), app: "Gather")
        render(InactivityCallout(prompt: ended).padding(24).background(Studio.background).environmentObject(model), size: .init(width: 620, height: 170),
               to: directory.appendingPathComponent("studio-capture-conversation-ended.png"))
        renderSpeakerEditor(preferences: preferences, into: directory)
        render(MenuContentView().environmentObject(model), size: .init(width: 340, height: 350), to: directory.appendingPathComponent("studio-menu.png"))
        model.calendar.enabled = true
        model.calendar.calendars = [.init(id: "preview", title: "Travail", account: "Google")] // l10n:ignore
        model.calendar.selectedCalendars = ["preview"]
        let upcomingCount = 1
        model.calendar.status = String(localized: "\(upcomingCount) réunion(s) dans les 7 prochains jours")
        model.calendar.upcoming = [.init(id: "preview-meeting", title: "Point produit", start: Date().addingTimeInterval(600), end: Date().addingTimeInterval(2400), calendarTitle: "Travail", meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")), .init(id: "preview-room", title: "Atelier en salle", start: Date().addingTimeInterval(4200), end: Date().addingTimeInterval(6000), calendarTitle: "Travail")] // l10n:ignore
        model.ignoredConversationApps = ["com.apple.Safari"]
        model.showSettings = true; model.settingsCategory = .calendar
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 1250), to: directory.appendingPathComponent("studio-settings-meetings.png"))
        model.usesFloatingAlerts = true
        render(RootView().environmentObject(model), size: .init(width: 1080, height: 1250), to: directory.appendingPathComponent("studio-settings-meetings-floating.png"))
        model.usesFloatingAlerts = false; model.showSettings = false
        render(UpcomingMeetingsView(calendar: model.calendar).environmentObject(model), size: .init(width: 780, height: 210), to: directory.appendingPathComponent("studio-calendar-upcoming.png"))
        model.calendar.enabled = false; model.calendar.upcoming = []; model.calendar.calendars = []
        model.showSettings = true
        // Synthetic disk usage: no file is measured.
        // Fixed dates, as for the erased example: the image does not change from one day to the next.
        let retainedAudio: [AudioUsage.Retained] = [
            .init(id: UUID(), title: "Point produit · octobre", date: Date(timeIntervalSince1970: 1_791_590_400), bytes: 1_840_000_000, hold: .voicesToName(2)), // l10n:ignore
            .init(id: UUID(), title: "Entretien découverte", date: Date(timeIntervalSince1970: 1_792_108_800), bytes: 720_000_000, hold: .noTranscript), // l10n:ignore
            .init(id: UUID(), title: "Note rapide", date: Date(timeIntervalSince1970: 1_792_540_800), bytes: 370_000_000, hold: .emptyTranscript), // l10n:ignore
            .init(id: UUID(), title: "Revue de sprint", date: Date(timeIntervalSince1970: 1_792_627_200), bytes: 540_000_000, hold: .scheduled)] // l10n:ignore
        model.audioUsage = AudioUsage(total: 33_700_000_000, sessions: 212, bands: [
            .init(rank: 0, title: String(localized: "7 derniers jours"), bytes: 2_100_000_000), .init(rank: 1, title: String(localized: "8 à 30 jours"), bytes: 6_800_000_000),
            .init(rank: 2, title: String(localized: "31 à 90 jours"), bytes: 9_300_000_000), .init(rank: 3, title: String(localized: "Plus de 90 jours"), bytes: 15_500_000_000)],
            retained: retainedAudio)
        for category in SettingsCategory.allCases {
            model.settingsCategory = category
            render(RootView().environmentObject(model), size: .init(width: 1080, height: 790), to: directory.appendingPathComponent("studio-settings-\(category.id == SettingsCategory.general.id ? "general" : String(describing: category)).png"))
        }
        render(RetainedAudioRow(items: retainedAudio, expanded: true)
            .environmentObject(model).padding(24), size: .init(width: 720, height: 280), to: directory.appendingPathComponent("studio-settings-retained-audio.png"))
        renderVoicePeople(preferences: preferences, to: directory.appendingPathComponent("studio-settings-voice-people.png"))
        model.settingsCategory = .summary
        render(RootView().environmentObject(model), size: .init(width: 860, height: 660), to: directory.appendingPathComponent("studio-settings-compact.png"))
    }
    /// Synthetic voices as the post-processing leaves them: one suspected of holding two people, one
    /// merged into another, one too brief to name, one probable echo. Nothing is read or played.
    private static func renderVoiceProcessing(preferences: InMemorySettings, to url: URL) {
        let camille = Speaker(label: "Camille", confirmed: true, source: .system), mixed = Speaker(label: "Voix 2", source: .system) // l10n:ignore
        var merged = Speaker(label: "Voix 5", source: .system); merged.automatic = .merged // l10n:ignore
        var brief = Speaker(label: SummaryLanguage.current.otherVoice, source: .system); brief.automatic = .minor
        var echo = Speaker(label: "Voix 4"); echo.ignored = true; echo.automatic = .echo // l10n:ignore
        let moved = TranscriptSegment(start: 300, end: 374, speakerID: mixed.id, source: .system, text: "c")
        var absorbed = TranscriptSegment(start: 400, end: 460, speakerID: camille.id, source: .system, text: "d")
        absorbed.originalSpeakerID = merged.id
        var example = Recording(title: "Voix traitées", speakers: [camille, mixed, brief, echo], segments: [ // l10n:ignore
            .init(start: 0, end: 140, speakerID: camille.id, source: .system, text: "a"),
            .init(start: 150, end: 290, speakerID: mixed.id, source: .system, text: "b"), moved, absorbed,
            .init(start: 470, end: 476, speakerID: brief.id, source: .system, text: "e"),
            .init(start: 150, end: 162, speakerID: echo.id, source: .mic, text: "f")])
        example.absorbedSpeakers = [merged]
        example.splitProposals = [VoiceSplitProposal(speakerID: mixed.id, segmentIDs: [moved.id], similarity: 0.56)]
        example.audioChunks = [.init(source: .system, relativePath: "preview-system.caf", start: 0, duration: 480)]
        let model = AppModel(environment: .preview(examples: DemoContent.recordings() + [example], preferences: preferences, coordinator: WorkCoordinator()))
        model.selectedID = example.id
        render(VoiceTilesView(recording: example).environmentObject(model).padding(16), size: .init(width: 1040, height: 150), to: url)
    }
    /// Synthetic voices covering the three states. Audio chunks are references only; nothing is read or played.
    /// `queued`: an enrollment waits behind a transcription of another session.
    private static func renderVoiceTiles(preferences: InMemorySettings, to url: URL, queued: Bool = false) {
        let lea = VoicePerson(name: "Léa") // l10n:ignore
        var proposed = Speaker(label: "Léa", source: .system) // l10n:ignore
        proposed.proposedIdentity = VoiceMatch(personID: lea.id, score: 0.81, margin: 0.14, channel: .remote)
        let room = Speaker(label: "Voix 1"), named = Speaker(label: "Camille", confirmed: true, source: .system) // l10n:ignore
        var duplicate = Speaker(label: "Voix 4"); duplicate.ignored = true // l10n:ignore
        var example = Recording(title: "Voix synthétiques", speakers: [room, proposed, named, duplicate], segments: [ // l10n:ignore
            .init(start: 0, end: 48, speakerID: room.id, source: .mic, text: "a"),
            .init(start: 50, end: 61, speakerID: proposed.id, source: .system, text: "b"),
            .init(start: 62, end: 140, speakerID: named.id, source: .system, text: "c"),
            .init(start: 141, end: 150, speakerID: duplicate.id, source: .mic, text: "d")])
        example.audioChunks = [.init(source: .mic, relativePath: "preview-mic.caf", start: 0, duration: 150)]
        let coordinator = WorkCoordinator()
        let model = AppModel(environment: .preview(examples: DemoContent.recordings() + [example], preferences: preferences, coordinator: coordinator))
        model.people = [lea]; model.selectedID = example.id; model.playback.voiceID = room.id
        if queued {
            hold(.transcription(session: UUID()), on: coordinator)
            settle { model.processingID != nil }
            hold(.enrollment(session: example.id, person: lea.id), on: coordinator)
            settle { !model.queuedVoiceWork(of: example.id).isEmpty }
        }
        render(VoiceTilesView(recording: example).environmentObject(model).padding(16), size: .init(width: 1040, height: 110), to: url)
    }
    /// Remembered people with their samples per session. Synthetic: the keychain is never read.
    private static func renderVoicePeople(preferences: InMemorySettings, to url: URL) {
        var brice = VoicePerson(name: "Brice"); brice.enrollmentRequestedAt = Date(); brice.enrolledChannels = [.mic, .remote]
        var lea = VoicePerson(name: "Léa"); lea.enrollmentRequestedAt = Date(); lea.enrolledChannels = [.mic] // l10n:ignore
        var opposed = VoicePerson(name: "Jordan"); opposed.opposed = true
        let session = Recording(title: "Point produit", isDemo: true)
        let model = AppModel(environment: .preview(examples: DemoContent.recordings() + [session], preferences: preferences))
        model.people = [brice, lea, opposed]
        model.voiceContributions[brice.id] = [
            .init(recordingID: session.id, channel: .mic, count: 1, addedAt: Date()),
            .init(recordingID: session.id, channel: .remote, count: 1, addedAt: Date()),
            .init(recordingID: nil, channel: .mic, count: 3, addedAt: nil)]
        render(VStack(spacing: 0) { VoicePersonRow(person: brice, expanded: true); VoicePersonRow(person: lea); VoicePersonRow(person: opposed) }
            .environmentObject(model).padding(24), size: .init(width: 720, height: 300), to: url)
    }
    private static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Studio.background))
        host.appearance = NSApp.appearance; host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSApp.appearance; window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000)); window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.35)); host.layoutSubtreeIfNeeded(); host.display()
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            bitmap.size = size; host.cacheDisplay(in: host.bounds, to: bitmap)
            do { try bitmap.representation(using: .png, properties: [:])?.write(to: url) } catch { print(error) }
        }
        // Close the window and drop its view: a hidden host would keep observing the shared model and be
        // laid out again on every later change, until AppKit gives up on the update loop and crashes.
        window.orderOut(nil); window.contentView = nil; window.close()
    }
}
