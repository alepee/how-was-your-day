import AppKit
import Foundation
import AVFoundation
import ScreenCaptureKit
import HWYDCore

@MainActor enum InteractionChecks {
    private static func checkAppearancePreferences(directory: URL) throws {
        let suite = "HWYDAppearanceTests.\(UUID().uuidString)"
        guard let preferences = UserDefaults(suiteName: suite) else { throw CaptureFailure(message: "Missing isolated preferences") }
        defer { preferences.removePersistentDomain(forName: suite) }
        let defaults = UserDefaultsSettings(preferences)
        let model = AppModel(environment: try .synthetic(directory: directory, preferences: defaults))
        guard model.appearancePreference == .system else { throw CaptureFailure(message: "Appearance must default to system") }
        model.appearancePreference = .dark
        // A second model reads what the first saved, through a view that keeps its own changes in memory.
        let reopened = AppModel(environment: try .synthetic(directory: directory, preferences: VolatileSettings(over: defaults)))
        guard reopened.appearancePreference == .dark else { throw CaptureFailure(message: "Appearance did not survive reopening") }
        model.enterDemo(); model.appearancePreference = .light
        let preview = AppModel(environment: .preview())
        preview.appearancePreference = .system
        reopened.appearancePreference = .light
        guard preferences.string(forKey: "appearancePreference") == "dark" else { throw CaptureFailure(message: "Demo, preview or isolated test changed preferences") }
        model.leaveDemo(); model.appearancePreference = .system
        guard preferences.string(forKey: "appearancePreference") == "system", model.appearancePreference.appearance == nil, model.appearancePreference.colorScheme == nil else { throw CaptureFailure(message: "System appearance must clear overrides") }
        preferences.set("unknown-future-value", forKey: "appearancePreference")
        let fallback = AppModel(environment: .preview(preferences: VolatileSettings(over: defaults)))
        guard fallback.appearancePreference == .system else { throw CaptureFailure(message: "Invalid preference must follow system") }
        print("Appearance persistence, system fallback and demo/test isolation: PASS")
    }
    /// Synthetic ScreenCaptureKit attachments, including the first frame of a static window.
    private static func checkWindowFrames() throws {
        var pixels: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 64, 32, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess, let pixels else {
            throw CaptureFailure(message: "Cannot create synthetic window")
        }
        let format = try CMVideoFormatDescription(imageBuffer: pixels)
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(imageBuffer: pixels, formatDescription: format, sampleTiming: timing)
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
              let frame = attachments.first else { throw CaptureFailure(message: "Missing frame attachments") }
        for status in [SCFrameStatus.started, .complete, .idle, .blank, .suspended, .stopped] {
            frame[SCStreamFrameInfo.status] = status.rawValue
            let image = WindowScreenshot.frame(from: sample)
            guard (image != nil) == (status == .started || status == .complete) else { throw CaptureFailure(message: "Unexpected window frame for status \(status)") }
        }
    }
    private static func checkWindowNotes() async throws {
        try checkWindowFrames()
        let clock = ManualClock()
        var environment = AppEnvironment.preview(recordings: [], capture: .simulated { SimulatedCapture(animatesLevels: false) }, clock: { clock.seconds })
        var picker: CheckedContinuation<CGImage?, Error>?
        environment.user.windowScreenshot = { try await withCheckedThrowingContinuation { picker = $0 } }
        let model = AppModel(environment: environment)
        guard model.captureWindowNote() == nil else { throw CaptureFailure(message: "Window picker opened without a recording") }
        await model.startCapture().value
        guard let id = model.activeCaptureID, let frame = DemoContent.syntheticSlide() else { throw CaptureFailure(message: "Missing simulated recording or window") }
        func pillSizes() -> [NSSize] {
            [RecordingOverlayLayout.horizontal, .vertical].map { layout in
                model.recordingOverlay = layout
                return OverlayPanel(floating: RecordingOverlayView().environmentObject(model)) {}.fittingSize
            }
        }
        let idleSizes = pillSizes()
        func request() async throws -> (Task<Void, Never>, CheckedContinuation<CGImage?, Error>) {
            picker = nil
            guard let task = model.captureWindowNote(), model.captureWindowNote() == nil else { throw CaptureFailure(message: "Expected exactly one window picker") }
            try await waitUntil("Window picker did not open") { picker != nil }
            guard let picker, pillSizes() == idleSizes else { throw CaptureFailure(message: "Window selection resized the pill") }
            return (task, picker)
        }
        let (cancelled, cancel) = try await request()
        cancel.resume(returning: nil)
        await cancelled.value
        guard model.windowNoteStatus == .idle, model.activeCapture?.noteEntries.isEmpty == true else { throw CaptureFailure(message: "Cancelled screenshot changed notes") }
        let (aborted, stale) = try await request()
        model.cancelWindowNote()
        guard aborted.isCancelled, model.windowNoteStatus == .idle else { throw CaptureFailure(message: "Pill did not cancel the picker") }
        let (failed, fail) = try await request()
        stale.resume(returning: frame)
        await aborted.value
        guard model.windowNoteStatus == .picking, model.activeCapture?.noteEntries.isEmpty == true else { throw CaptureFailure(message: "Cancelled picker affected the next request") }
        fail.resume(throwing: NoteImageError.notAnImage)
        await failed.value
        guard case .failed = model.windowNoteStatus, model.activeCapture?.noteEntries.isEmpty == true else { throw CaptureFailure(message: "Failed screenshot changed notes") }
        guard pillSizes() == idleSizes else { throw CaptureFailure(message: "Window error resized the pill") }
        model.clearWindowNoteFeedback()
        guard model.windowNoteStatus == .idle else { throw CaptureFailure(message: "Window error did not close") }
        let (retryable, rejected) = try await request()
        rejected.resume(throwing: NoteImageError.notAnImage)
        await retryable.value
        let (taken, select) = try await request()
        clock.advance(by: .seconds(17))
        select.resume(returning: frame)
        await taken.value
        guard model.windowNoteStatus == .added, let entry = model.activeCapture?.noteEntries.first, entry.offset == 17,
              let image = entry.image, image.width == frame.width, image.height == frame.height,
              await model.noteImageData(image, in: id) != nil else { throw CaptureFailure(message: "Screenshot missing or timed before selection") }
        guard pillSizes() == idleSizes else { throw CaptureFailure(message: "Window confirmation resized the pill") }
        model.clearWindowNoteFeedback()
        let (late, answer) = try await request()
        await model.stopCapture(reveal: false).value
        await model.startCapture().value
        answer.resume(returning: frame)
        await late.value
        guard late.isCancelled, model.windowNoteStatus == .idle, model.activeCapture?.noteEntries.isEmpty == true,
              model.sessionLibrary.recording(id)?.noteEntries == [entry] else { throw CaptureFailure(message: "Late screenshot leaked across recordings") }
        await model.stopCapture(reveal: false).value
        print("Recording pill: one window, timed image, cancellation, failure, late selection discarded: PASS")
    }
    private static func checkRecordingOverlay(directory: URL) async throws {
        let preferences = InMemorySettings()
        let saved = AppModel(environment: try .synthetic(directory: directory, preferences: preferences))
        guard saved.recordingOverlay == .hidden else { throw CaptureFailure(message: "The recording overlay must start hidden") }
        saved.recordingOverlay = .vertical
        let reopened = AppModel(environment: try .synthetic(directory: directory, preferences: preferences))
        guard reopened.recordingOverlay == .vertical else { throw CaptureFailure(message: "The overlay setting did not survive reopening") }
        let model = AppModel(environment: .preview(capture: .simulated { SimulatedCapture(animatesLevels: false) }))
        var shown: [Bool] = []
        let watch = model.showsRecordingOverlay.sink { shown.append($0) }
        defer { watch.cancel() }
        model.startCapture()
        try await waitUntil("Overlay check: no capture") { model.activeCaptureID != nil }
        guard shown == [false] else { throw CaptureFailure(message: "The overlay showed while turned off: \(shown)") }
        model.recordingOverlay = .horizontal
        guard shown == [false, true] else { throw CaptureFailure(message: "The overlay did not show once turned on: \(shown)") }
        await model.stopCapture(reveal: false).value
        try await waitUntil("Overlay check: capture did not stop") { model.activeCaptureID == nil }
        guard shown == [false, true, false] else { throw CaptureFailure(message: "The overlay did not hide after the capture: \(shown)") }
        // A panel is placed from the size its content asks for: at zero, it would land past the screen's edge.
        for layout in [RecordingOverlayLayout.horizontal, .vertical] {
            model.recordingOverlay = layout
            let panel = OverlayPanel(floating: RecordingOverlayView().environmentObject(model)) {}, size = panel.fittingSize
            let margin = RecordingOverlayView.margin
            guard size.width > margin.leading + margin.trailing, size.height > margin.top + margin.bottom else { throw CaptureFailure(message: "The \(layout) pill has no size to be placed with: \(size)") }
        }
        print("Recording pill: both layouts give the panel their size: PASS")
        print("Recording overlay: hidden by default, shown only during a capture once a layout is picked, kept across launches: PASS")
        // Ending from the pill takes two presses within the window; the check moves the clock itself.
        let clock = ManualClock(), end = EndConfirmation(clock: clock)
        guard !end.press(), end.armed else { throw CaptureFailure(message: "A first press on End must only arm it") }
        guard end.press(), !end.armed else { throw CaptureFailure(message: "A second press within the window must end the session") }
        guard !end.press() else { throw CaptureFailure(message: "End must arm again after a confirmation") }
        clock.advance(by: EndConfirmation.window - .milliseconds(1))
        guard end.armed else { throw CaptureFailure(message: "End disarmed before its window") }
        clock.advance(by: .milliseconds(1))
        try await waitUntil("End must disarm once its window passes") { !end.armed }
        guard !end.press(), end.armed else { throw CaptureFailure(message: "A press after the window must arm End again, not end the session") }
        end.disarm()
        print("Recording pill: End arms on a first press, ends on a second within 4 s, disarms after: PASS")
        // A MacBook alone after its external screen, on the right, was unplugged.
        let laptop = NSRect(x: 0, y: 0, width: 1512, height: 949), external = NSRect(x: 1512, y: 0, width: 2560, height: 1410)
        let pill = NSSize(width: 291, height: 66), home = RecordingOverlayPlacement.home(pill, on: laptop)
        let margin = RecordingOverlayView.margin
        func place(_ origin: NSPoint, on screens: [NSRect]) -> NSRect { RecordingOverlayPlacement.frame(NSRect(origin: origin, size: pill), screens: screens, main: screens.first) }
        guard laptop.contains(home.insetBy(dx: margin.leading, dy: margin.bottom)) else { throw CaptureFailure(message: "The pill's home must lie on the screen") }
        guard place(NSPoint(x: 3699, y: 1344), on: [laptop]) == home else { throw CaptureFailure(message: "A pill left on an unplugged screen must come home") }
        guard place(NSPoint(x: 1512 + margin.leading, y: 400), on: [laptop]) == home else { throw CaptureFailure(message: "A pill whose shadow only touches a screen edge must come home") }
        guard place(NSPoint(x: 2000, y: 600), on: [laptop, external]).origin == NSPoint(x: 2000, y: 600) else { throw CaptureFailure(message: "A pill fully on a screen must stay put") }
        let straddling = place(NSPoint(x: 1300, y: 600), on: [laptop, external])
        guard straddling.maxX - margin.trailing <= laptop.maxX, straddling.minY == 600 else { throw CaptureFailure(message: "A pill across two screens must move onto the one it mostly lies on: \(straddling)") }
        print("Recording pill: kept on the screen it mostly lies on, back home when its screen is gone: PASS")
    }
    /// The root gives every synthetic mode in-memory preferences, no store of the user, no
    /// keychain, and a capture that never opens the microphone.
    private static func checkSyntheticEnvironments(directory: URL) async throws {
        for mode in [LaunchMode.snapshot(directory), .uiTest(directory), .asrTest(directory), .selfTest(directory, seconds: 2), .preview] {
            let environment = AppEnvironment.launch(mode)
            guard mode.isSynthetic, environment.preferences is InMemorySettings, !environment.usesSystem, environment.user.store == nil,
                  environment.secrets is InMemorySecretVault, environment.user.audio == nil, environment.user.capture.isSimulated, environment.examples().capture.isSimulated,
                  (try environment.user.capture.make()) is SimulatedCapture,
                  // Listing inputs reads the hardware: only the installed app does.
                  !(environment.user.capture.microphones is CoreAudioMicrophones), !(environment.examples().capture.microphones is CoreAudioMicrophones),
                  // Nor do they look at which applications use the microphone.
                  environment.audioActivity is FixedAudioActivity else {
                throw CaptureFailure(message: "A synthetic mode reached the user's preferences, data or microphone: \(mode)")
            }
        }
        let checks = try AppEnvironment.synthetic(directory: directory)
        guard checks.preferences is InMemorySettings, !checks.usesSystem, !checks.user.capture.isSimulated,
              !(checks.user.capture.microphones is CoreAudioMicrophones), checks.audioActivity is FixedAudioActivity,
              checks.secrets is InMemorySecretVault, checks.helpers.secrets == .memory, checks.examples().audio == nil,
              (try? checks.user.capture.make()) == nil, checks.examples().transcription.refusal == .examples,
              checks.examples().summarizer(SummaryConfiguration()).refusal == .examples else {
            throw CaptureFailure(message: "The checks' environment can record or process the examples")
        }
        print("Synthetic environments: in-memory preferences, no user store, no keychain, no microphone, no device listing: PASS")
    }
    /// The summarizer a check puts in place of the configured one, through the environment.
    @MainActor private final class SummarizerSlot { var fixture: (any Summarizer)? }
    /// Returns once `condition` holds. `seconds` only limits a failure: it never decides success.
    static func waitUntil(_ failure: String, seconds: Double = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { throw CaptureFailure(message: failure) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    /// Runs an action the user would pick in a notice.
    private static func perform(_ action: UserNotice.Action) {
        if case .perform(let run) = action.effect { run() }
    }
    /// Stands in for a provider: records what it was given, then fails or waits to be cancelled.
    private struct FixtureSummarizer: Summarizer {
        struct Failure: LocalizedError { var errorDescription: String? { "fixture provider" } } // l10n:ignore
        let run: @Sendable (Recording) async throws -> Void
        var availability: SummaryAvailability { .ready }
        var disclosure: SummaryDisclosure { SummaryDisclosure(label: "fixture", detail: "fixture") } // l10n:ignore
        func summarize(_ recording: Recording, progress: @escaping @Sendable (SummaryProgress) async -> Void) async throws -> SummaryProvenance {
            try await run(recording); throw Failure()
        }
    }
    private actor Probe { var given: String?; var stored: String?; func record(_ given: String, _ stored: String?) { self.given = given; self.stored = stored } }
    /// Waits until the model's requests are decided and its work is done, at most `seconds`.
    private static func waitIdle(_ model: AppModel, seconds: Double, _ failure: String) async throws {
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await model.idle(); return !Task.isCancelled }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard finished else { throw CaptureFailure(message: failure) }
    }
    private static func waitForSummary(_ model: AppModel) async throws {
        try await waitIdle(model, seconds: 10, "Summary did not finish")
    }
    /// Holds a job until the check releases it.
    /// The in-memory voice memory, whose recognition waits for a gate: it holds a voice job.
    private struct HeldVoiceMemory: VoiceMemory {
        let memory: InMemoryVoiceMemory, gate: Gate
        func enroll(speakerID: UUID, in recording: Recording, as personID: UUID) async throws -> VoiceMatches {
            try await memory.enroll(speakerID: speakerID, in: recording, as: personID)
        }
        func identify(in recording: Recording) async throws -> VoiceMatches { await gate.wait(); return try await memory.identify(in: recording) }
        func forget(personID: UUID) async throws { try await memory.forget(personID: personID) }
        func forget(personID: UUID, source recordingID: UUID?) async throws { try await memory.forget(personID: personID, source: recordingID) }
        func sources(personID: UUID) async throws -> [VoiceContribution] { try await memory.sources(personID: personID) }
    }
    private actor Gate {
        private var open = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async { if !open { await withCheckedContinuation { waiters.append($0) } } }
        func release() { open = true; waiters.forEach { $0.resume() }; waiters = [] }
    }
    private actor TranscriptionScript {
        var fails = false
        var gate = Gate()
        func failing(_ value: Bool) { fails = value }
        func hold() -> Gate { gate = Gate(); return gate }
    }
    /// The guide under the player follows a run step by step, stays on a ready transcript until the
    /// user leaves the session, and says a failure or a cancellation on the page, not in a toast.
    private static func checkPostRecordingGuide(directory: URL) async throws {
        let notices = RecordingNotifier(), script = TranscriptionScript()
        let held = await script.hold()
        let service = InMemoryTranscriptionService(steps: [.init(step: .cleanup), .init(step: .transcription, fraction: 0.5)]) { request in
            await script.gate.wait()
            // As the helper does: a cancelled run stops instead of answering.
            try Task.checkCancellation()
            if await script.fails { throw PipelineFailure(message: "Le helper a échoué.") } // l10n:ignore
            return TranscriptionResult(request: request, segments: [.init(start: 1, end: 2, speakerID: nil, source: .mic, text: "Bonjour")]) // l10n:ignore
        }
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices, transcription: service))
        await model.load()
        var session = Recording(title: "Après la réunion", startedAt: Date().addingTimeInterval(-600), duration: 30) // l10n:ignore
        session.audioChunks = [AudioChunk(source: .mic, relativePath: "audio/guide/mic-000000.caf", start: 0, duration: 30)]
        session.endedAt = Date().addingTimeInterval(-60)
        let other = Recording(title: "Autre", startedAt: Date().addingTimeInterval(-3600)) // l10n:ignore
        for item in [session, other] { model.sessionLibrary.insert(item) }
        await model.flush()
        func current() -> Recording { model.recordings.first { $0.id == session.id }! }
        model.select(current())
        model.transcribe(session.id)
        try await waitUntil("The guide does not follow the transcription step") {
            model.postRecordingGuide(for: current())?.headline == .processing(.transcription, fraction: 0.5)
        }
        guard model.sessionMark(for: current()) == .working(0.5) else { throw CaptureFailure(message: "Sidebar mark: \(String(describing: model.sessionMark(for: current())))") }
        await held.release()
        try await waitUntil("A ready transcript is not followed") {
            if case .transcriptReady? = model.postRecordingGuide(for: current())?.headline { return true } else { return false }
        }
        guard notices.notices.isEmpty else { throw CaptureFailure(message: "A toast repeats the guide: \(notices.messages)") }
        model.select(model.recordings.first { $0.id == other.id }!); model.select(current())
        guard model.postRecordingGuide(for: current()) == nil else { throw CaptureFailure(message: "The guide lingers after leaving the session") }
        // A failure stays on the page with its cause.
        await script.failing(true)
        await script.hold().release()
        model.transcribe(session.id)
        try await waitUntil("A failure is not shown under the player") {
            model.postRecordingGuide(for: current())?.headline == .failed(detail: "Le helper a échoué.") // l10n:ignore
        }
        guard model.sessionMark(for: current()) == .failed, notices.notices.isEmpty else { throw CaptureFailure(message: "Failure: mark or toast \(notices.messages)") }
        // A cancellation is said on the page, with the way to start again.
        await script.failing(false)
        let cancelled = await script.hold()
        model.transcribe(session.id)
        try await waitUntil("The run does not start again") { model.processingID == session.id }
        model.cancelTranscription(session.id)
        // The cancellation reaches the coordinator before the held run may end: otherwise a run that
        // finishes first leaves a ready transcript.
        await model.requestsDecided()
        await cancelled.release()
        await model.idle()
        guard model.postRecordingGuide(for: current())?.headline == .cancelled, notices.notices.isEmpty else {
            throw CaptureFailure(message: "Cancellation: \(String(describing: model.postRecordingGuide(for: current())?.headline)) \(notices.messages)")
        }
        print("Post-recording guide: steps and share followed, ready transcript kept until the session is left, failure and cancellation on the page: PASS")
    }
    private static func checkSummaryLifecycle(directory: URL) async throws {
        let slot = SummarizerSlot(), notices = RecordingNotifier()
        let agentless = SummarizerEnvironment(dataDirectory: directory, mcpExecutable: HelperLocator.app.mcp)
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices,
                                                         summarizer: { slot.fixture ?? SummarizerFactory.make($0, environment: agentless) }))
        await model.load()
        let recording = Recording(title: "Summary lifecycle fixture", notes: "Before")
        model.sessionLibrary.insert(recording); model.selectedID = recording.id
        // The summarizer owns its conditions: off, then without an agent command, are refused before any run.
        model.summarySettings.enabled = false
        guard model.summaryAvailability == .unavailable(.disabled) else { throw CaptureFailure(message: "Disabled summary must be unavailable") }
        model.summarySettings.enabled = true
        model.summarySettings.agentCommand = ""
        guard model.summaryAvailability == .unavailable(.agentCommandMissing) else {
            throw CaptureFailure(message: "A summary without an agent command must be unavailable")
        }
        guard case .refused(.unavailable) = await model.requestSummary(recording.id), model.summaryID == nil,
              notices.notices.contains(where: { $0.style == .error && $0.actions.first?.title == String(localized: "Réglages") }) else {
            throw CaptureFailure(message: "Unavailable summary did not explain why")
        }
        notices.clear()
        // Pending edits reach the store before the provider runs.
        let probe = Probe()
        let store = model.store
        slot.fixture = FixtureSummarizer { given in
            let stored = try await store?.recording(given.id).notes
            await probe.record(given.notes, stored)
        }
        model.update(recording.id) { $0.notes = "Pending edit" }
        model.generateSummary()
        try await waitForSummary(model)
        let given = await probe.given, stored = await probe.stored
        guard model.summaryID == nil, !model.hasUnsavedChanges, notices.notices.contains(where: { $0.style == .error }), given == "Pending edit", stored == "Pending edit",
              let persisted = try await model.store?.recording(recording.id), persisted.notes == "Pending edit",
              persisted.revision == model.recordings.first?.revision else {
            throw CaptureFailure(message: "Summary did not flush pending edits before the provider ran")
        }
        notices.clear()
        slot.fixture = FixtureSummarizer { _ in try await Task.sleep(for: .seconds(30)) }
        // The sidebar and library context menus summarize a session that is not open.
        model.selectedID = nil
        model.generateSummary(recording.id)
        try await waitUntil("Summary did not start for an unselected session") { model.summaryID == recording.id }
        model.enterDemo()
        guard !model.isDemoMode, model.recordings.first?.id == recording.id else {
            model.cancelSummary()
            throw CaptureFailure(message: "Demo replaced recordings during summary generation")
        }
        model.cancelSummary()
        try await waitForSummary(model)
        guard model.summaryID == nil, !notices.notices.contains(where: { $0.style == .error }),
              notices.messages.last == String(localized: "Synthèse annulée.") else {
            throw CaptureFailure(message: "Cancelled summary surfaced as a provider error")
        }
        print("Summary availability, pending-edit flush, unselected target, demo exclusion and cancellation: PASS")
    }
    @MainActor private final class Counter { var value = 0; func add() { value += 1 } }
    /// Automatic summaries: a fixture summarizer stands in for the provider, so no model, network or
    /// microphone is used. The setting lives in this model's in-memory preferences.
    private static func checkAutomaticSummary(directory: URL) async throws {
        let slot = SummarizerSlot(), notices = RecordingNotifier()
        let agentless = SummarizerEnvironment(dataDirectory: directory, mcpExecutable: HelperLocator.app.mcp)
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices,
                                                         summarizer: { slot.fixture ?? SummarizerFactory.make($0, environment: agentless) },
                                                         automaticSummaryDelay: .zero))
        await model.load()
        guard let trigger = model.automaticSummary, !model.summarySettings.automatic else { throw CaptureFailure(message: "Automatic summary must be off by default") }
        let runs = Counter()
        slot.fixture = FixtureSummarizer { _ in await runs.add() }
        // Saves the edits, has the trigger look at the saved sessions, then waits until what it
        // requested is decided and done. What it decides is a function of the sessions, so a check
        // that nothing ran holds without waiting for time to pass.
        func settle() async throws {
            await model.flush()
            trigger.sessionsChanged()
            try await waitUntil("Automatic summary trigger did not fire") { trigger.waitingSessions.isEmpty }
            try await waitIdle(model, seconds: 10, "Automatic summary did not finish")
        }
        func session(_ title: String, startedAt: Date = Date(), voice: Speaker) -> Recording {
            Recording(title: title, startedAt: startedAt, speakers: [voice], segments: [.init(start: 0, end: 1, speakerID: voice.id, source: .mic, text: "Bonjour")]) // l10n:ignore
        }
        model.summarySettings.enabled = true
        let early = Speaker(label: "Alice", confirmed: true) // l10n:ignore
        model.sessionLibrary.insert(session("Before the setting", startedAt: Date().addingTimeInterval(-60), voice: early))
        try await settle()
        model.summarySettings.automatic = true
        let voice = Speaker(label: "Voix 1") // l10n:ignore
        let item = session("Automatic summary fixture", voice: voice)
        model.sessionLibrary.insert(item)
        try await settle()
        guard runs.value == 0 else { throw CaptureFailure(message: "Automatic summary ran before every voice was resolved, or for a session recorded before the setting") }
        model.update(item.id) { try? $0.renameSpeaker(voice.id, to: "Alice") } // l10n:ignore
        // The library's save alone starts it.
        try await waitUntil("Automatic summary did not start once the session was ready") { runs.value == 1 }
        try await settle()
        guard runs.value == 1,
              notices.notices.contains(where: { $0.message == String(localized: "Synthèse automatique lancée : \(item.title)") && $0.actions.first?.title == String(localized: "Annuler") }) else {
            throw CaptureFailure(message: "Automatic summary did not start, or was not announced with a cancel action, once the session was ready")
        }
        notices.clear()
        model.update(item.id) { $0.notes = "Edit after a failed run" }
        try await settle()
        guard runs.value == 1 else { throw CaptureFailure(message: "Automatic summary retried an unchanged transcript") }
        // Busy: the request waits its turn behind other work instead of being refused.
        let gate = Gate()
        await model.coordinator.request(.voice(session: nil)) { await gate.wait() }
        model.update(item.id) { try? $0.renameSpeaker(voice.id, to: "Alice B.") } // l10n:ignore
        do { try await waitUntil("Automatic summary was not queued behind running work") { model.work.isQueued(.summary(session: item.id)) } }
        catch { await gate.release(); throw error }
        await gate.release()
        try await settle()
        guard runs.value == 2 else { throw CaptureFailure(message: "Queued automatic summary did not run") }
        notices.clear()
        // Unavailable: the summarizer refuses, and the automatic request says nothing.
        slot.fixture = nil
        model.summarySettings.agentCommand = ""
        model.update(item.id) { try? $0.renameSpeaker(voice.id, to: "Alice C.") } // l10n:ignore
        try await settle()
        guard notices.notices.isEmpty, model.summaryID == nil else { throw CaptureFailure(message: "A refused automatic summary was reported") }
        // Turned off while queued: the waiting run is dropped.
        slot.fixture = FixtureSummarizer { _ in await runs.add() }
        let busy = Gate()
        await model.coordinator.request(.voice(session: nil)) { await busy.wait() }
        model.update(item.id) { try? $0.renameSpeaker(voice.id, to: "Alice D.") } // l10n:ignore
        do {
            try await waitUntil("Automatic summary was not queued before the setting was turned off") { model.work.isQueued(.summary(session: item.id)) }
            model.summarySettings.automatic = false
            try await waitUntil("Turning the setting off kept the queued automatic summary") { !model.work.isQueued(.summary(session: item.id)) }
        } catch { await busy.release(); throw error }
        // A request already handed over when the setting went off checks it again when it runs.
        await model.requestSummary(item.id, automatic: true)
        guard model.work.isQueued(.summary(session: item.id)) else { await busy.release(); throw CaptureFailure(message: "Automatic request was not queued behind running work") }
        await busy.release()
        try await settle()
        guard runs.value == 2, notices.notices.isEmpty else { throw CaptureFailure(message: "Automatic summary ran after the setting was turned off") }
        // Off: nothing starts.
        model.update(item.id) { try? $0.renameSpeaker(voice.id, to: "Alice E.") } // l10n:ignore
        try await settle()
        guard runs.value == 2 else { throw CaptureFailure(message: "Automatic summary ran while the setting was off") }
        print("Automatic summary: off by default, resolved voices, once per transcript, queued when busy, silent when unavailable, dropped when turned off: PASS")
    }
    /// Synthetic placeholder files stand in for audio and derived files; no microphone.
    private static func checkSessionDeletion(directory: URL) async throws {
        let notices = RecordingNotifier()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices))
        await model.load()
        guard let store = model.store else { throw CaptureFailure(message: "Deletion check needs a store") }
        func write(_ relative: String) throws {
            let url = directory.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("synthetic".utf8).write(to: url)
        }
        func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: directory.appendingPathComponent(relative).path) }
        var deleted = Recording(title: "Deletion fixture", state: .sealed)
        let audio = "audio/" + deleted.id.uuidString.lowercased()
        deleted.audioChunks = [.init(source: .mic, relativePath: audio + "/mic-000000.caf", start: 0, duration: 1),
                               .init(source: .system, relativePath: audio + "/system-000000.caf", start: 0, duration: 1)]
        for chunk in deleted.audioChunks { try write(chunk.relativePath) }
        try write("cache/summaries/\(deleted.id.uuidString)/evidence.json")
        deleted = try await store.save(deleted)
        let kept = try await store.save(Recording(title: "Kept fixture", state: .sealed))
        let earlier = "audio/\(UUID().uuidString.lowercased())"
        try write(earlier + "/mic-000000.caf")
        let quiet = Date.now.addingTimeInterval(-2 * SessionFiles.orphanQuietPeriod)
        for path in [earlier + "/mic-000000.caf", earlier] {
            try FileManager.default.setAttributes([.modificationDate: quiet], ofItemAtPath: directory.appendingPathComponent(path).path)
        }
        // A capture that is starting has a folder but no row yet.
        let starting = "audio/\(UUID().uuidString.lowercased())/mic-000000.partial.caf"
        try write(starting)
        await model.load()
        let sweepDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while exists(earlier), ContinuousClock.now < sweepDeadline { try await Task.sleep(for: .milliseconds(10)) }
        guard !exists(earlier) else { throw CaptureFailure(message: "Launch kept the audio of a session deleted earlier") }
        guard exists(starting) else { throw CaptureFailure(message: "Launch sweep removed the folder of a starting capture") }
        model.deleteCandidate = model.recordings.first { $0.id == deleted.id }
        model.deleteConfirmed()
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while model.recordings.contains(where: { $0.id == deleted.id }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let remaining = try await store.all()
        guard !exists(audio), !exists("cache/summaries/" + deleted.id.uuidString),
              !notices.notices.contains(where: { $0.style == .error }),
              remaining.map(\.id) == [kept.id], model.recordings.map(\.id) == [kept.id] else {
            throw CaptureFailure(message: "Deleting a session left its files or rows behind")
        }
        print("Session deletion removes audio and derived files, launch sweep of earlier deletions: PASS")
    }
    /// Audio retention on a synthetic store: a pass erases expired audio and keeps the waveform, holds back a session
    /// without transcript or with voices to name, and leaves recent audio; a shorter delay waits for confirmation; the
    /// user's own erasure is immediate. Synthetic placeholder files only.
    static func checkAudioRetention(directory: URL) async throws {
        let notices = RecordingNotifier()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices))
        await model.load()
        guard let store = model.store, model.audioRetention == .oneMonth else { throw CaptureFailure(message: "Retention check needs a store and the 30-day default") }
        func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: directory.appendingPathComponent(relative).path) }
        let you = Speaker(label: "Vous", confirmed: true), unknown = Speaker(label: "Voix 1") // l10n:ignore
        func fixture(_ title: String, endedDaysAgo days: Double, speaker: Speaker = you, transcribed: Bool = true) async throws -> Recording {
            var item = Recording(title: title, startedAt: Date.now.addingTimeInterval(-days * 86400 - 60), duration: 60, state: .sealed, speakers: [speaker],
                                 segments: transcribed ? [.init(start: 0, end: 5, speakerID: speaker.id, source: .mic, text: "Synthétique")] : []) // l10n:ignore
            item.endedAt = Date.now.addingTimeInterval(-days * 86400)
            // One second of a synthetic tone, and no waveform cached yet: erasing computes it first.
            let path = "audio/\(item.id.uuidString.lowercased())/mic-000000.caf"
            let url = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
            buffer.frameLength = 16000
            for frame in 0..<16000 { buffer.floatChannelData![0][frame] = Float(sin(Double(frame) * 0.2) * 0.5) }
            try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
            item.duration = 1
            item.audioChunks = [.init(source: .mic, relativePath: path, start: 0, duration: 1)]
            return try await store.save(item)
        }
        let expired = try await fixture("Expirée", endedDaysAgo: 40), naming = try await fixture("Voix à nommer", endedDaysAgo: 40, speaker: unknown) // l10n:ignore
        let untranscribed = try await fixture("Sans transcript", endedDaysAgo: 40, transcribed: false) // l10n:ignore
        var silent = try await fixture("Sans parole", endedDaysAgo: 40, transcribed: false) // l10n:ignore
        silent.transcriptState = .ready; silent = try await store.save(silent)
        let recent = try await fixture("Récente", endedDaysAgo: 10) // l10n:ignore
        await model.sessionLibrary.checkForChanges()
        await model.runAudioRetention()
        func erased(_ item: Recording) async throws -> Bool { try await store.recording(item.id).audioErasedAt != nil }
        let folder = { (item: Recording) in "audio/" + item.id.uuidString.lowercased() }
        let envelopes = await WaveformReader().cached(chunks: expired.audioChunks, audio: store.audio)
        guard try await erased(expired), !exists(folder(expired)), envelopes[.mic]?.peaks.contains(where: { $0 > 0.1 }) == true,
              try await !erased(naming), try await !erased(untranscribed), try await !erased(silent), try await !erased(recent), exists(folder(recent)),
              model.recordings.first(where: { $0.id == expired.id })?.hasAudio == false else {
            throw CaptureFailure(message: "The retention pass erased the wrong audio, or kept the waveform of none")
        }
        let retainedByID = Dictionary(uniqueKeysWithValues: (model.audioUsage?.retained ?? []).map { ($0.id, $0) })
        guard retainedByID.count == 3,
              retainedByID[naming.id]?.hold == .voicesToName(1), (retainedByID[naming.id]?.bytes ?? 0) > 0,
              retainedByID[untranscribed.id]?.hold == .noTranscript,
              retainedByID[silent.id]?.hold == .emptyTranscript else {
            throw CaptureFailure(message: "Retained audio list did not report the held sessions past the delay: \(retainedByID)")
        }
        model.showSettings = true
        model.openSession(naming.id)
        guard !model.showSettings, model.selectedID == naming.id else {
            throw CaptureFailure(message: "Opening a retained session did not reveal it")
        }
        model.requestAudioRetention(.oneWeek)
        guard model.retentionChange?.sessions == 1, model.audioRetention == .oneMonth else { throw CaptureFailure(message: "A shorter delay did not ask before erasing") }
        model.retentionChange = nil
        model.requestEraseAudio(id: untranscribed.id)
        model.eraseAudioConfirmed()
        await model.idle()
        guard try await erased(untranscribed), !exists(folder(untranscribed)),
              model.audioUsage?.retained.contains(where: { $0.id == untranscribed.id }) == false else {
            throw CaptureFailure(message: "Erasing a retained session's audio did not update the retained list")
        }
        model.requestEraseAudio(try fixtureSession(model, recent.id))
        model.eraseAudioConfirmed()
        await model.idle()
        guard try await erased(recent), !exists(folder(recent)), !notices.notices.contains(where: { $0.style == .error }) else {
            throw CaptureFailure(message: "Erasing a session's audio on request failed")
        }
        print("Audio retention: expired audio erased with its waveform kept, held sessions listed and erasable, shorter delay confirmed, erasure on request: PASS")
    }
    private static func fixtureSession(_ model: AppModel, _ id: UUID) throws -> Recording {
        guard let item = model.recordings.first(where: { $0.id == id }) else { throw CaptureFailure(message: "Missing fixture session") }
        return item
    }
    static func runTranscription(directory: URL) async throws {
        let notices = RecordingNotifier()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices))
        // Synthetic checks read no user preference: voice separation starts off.
        guard !model.diarizationEnabled else { throw CaptureFailure(message: "A test model read the user's preferences") }
        await model.load()
        var recording = Recording(title: "ASR synthétique", notes: "Avant traitement") // l10n:ignore
        // A capture records each chunk's exact length; the synthetic voice's length varies with the system voice.
        let sample = try AVAudioFile(forReading: directory.appendingPathComponent("sample.caf"))
        let duration = Double(sample.length) / sample.processingFormat.sampleRate
        recording.audioChunks = [
            .init(source: .mic, relativePath: "sample.caf", start: 0, duration: duration),
            .init(source: .system, relativePath: "sample.caf", start: 300, duration: duration)]
        model.sessionLibrary.insert(recording)
        await model.flush()
        model.transcribe(recording.id)
        model.update(recording.id) { $0.notes = "Note écrite pendant la transcription" } // l10n:ignore
        do { try await waitIdle(model, seconds: 90, "ASR timeout") } catch { model.cancelProcessing(); throw error }
        if let error = notices.notices.last(where: { $0.style == .error }) { throw CaptureFailure(message: error.message) }
        let saved = try await SessionStore(directory: directory).all()
        guard let item = saved.first(where: { $0.id == recording.id }),
              item.transcriptState == .ready, item.transcriptVersion == 1,
              item.notes == "Note écrite pendant la transcription", // l10n:ignore
              item.segments.contains(where: { $0.source == .mic && $0.text.localizedStandardContains("prototype") }),
              item.segments.contains(where: { $0.source == .system && $0.start >= 300 }),
              item.segments.allSatisfy({ !($0.words ?? []).isEmpty && $0.speakerID == nil }),
              item.transcription?.locale == "fr-FR"
        else { throw CaptureFailure(message: "ASR output or notes preservation failed") }
        model.transcribe(recording.id)
        model.cancelProcessing()
        await model.idle()
        guard let cancelled = model.recordings.first(where: { $0.id == recording.id }),
              cancelled.transcriptState == .failed, cancelled.segments == item.segments,
              cancelled.notes == item.notes else { throw CaptureFailure(message: "Cancellation lost previous transcript") }
        notices.clear()
        model.transcribe(recording.id)
        try await waitIdle(model, seconds: 90, "ASR retry timeout")
        guard model.recordings.first(where: { $0.id == recording.id })?.transcriptVersion == 2,
              !notices.notices.contains(where: { $0.style == .error }) else { throw CaptureFailure(message: "Retry after cancellation failed") }
        print("Real Apple ASR through bundled helper: tracks, timestamps, persistence, concurrent notes, cancellation and retry: PASS")
    }
    /// Agent summaries through the bundled `hwyd-mcp`: a scripted ACP agent connects to the real
    /// helper despite an existing read-only `hwyd` server, gets a rejection it can read, then an acceptance.
    private static func checkAgentSummary(directory: URL) async throws {
        let model = AppModel(environment: try .synthetic(directory: directory))
        await model.load()
        let camille = Speaker(label: "Camille", confirmed: true)
        var recording = Recording(title: "Agent fixture", speakers: [camille])
        recording.segments = [TranscriptSegment(start: 0, end: 4, speakerID: camille.id, source: .mic, text: "On valide le lancement."), // l10n:ignore
                              TranscriptSegment(start: 4, end: 8, speakerID: camille.id, source: .mic, text: "Je rédigerai l'annonce.")] // l10n:ignore
        model.sessionLibrary.insert(recording); model.selectedID = recording.id
        await model.flush()
        guard let stored = try await model.store?.recording(recording.id) else { throw CaptureFailure(message: "Agent fixture not stored") }
        let script = directory.appendingPathComponent("agent.py")
        try """
        import json, os, subprocess, sys
        def send(obj): sys.stdout.write(json.dumps(obj) + "\\n"); sys.stdout.flush()
        server = None
        for line in sys.stdin:
            msg = json.loads(line); m = msg.get("method")
            if m == "initialize": send({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1, "agentInfo": {"name": "scripted", "version": "1"}}})
            elif m == "session/new":
                requested = msg["params"]["mcpServers"][0]
                # Codex keeps the server from its configuration on a name collision.
                servers = {"hwyd": {"command": requested["command"], "args": ["--store", os.getcwd()]}}
                server = servers.setdefault(requested["name"], requested)
                server_name = requested["name"]
                send({"jsonrpc": "2.0", "id": msg["id"], "result": {"sessionId": "s"}})
            elif m == "session/prompt":
                assert json.dumps(server_name) in msg["params"]["prompt"][0]["text"], "Prompt does not name the requested server"
                mcp = subprocess.Popen([server["command"], *server["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
                number = [0]
                def rpc(method, params):
                    number[0] += 1
                    mcp.stdin.write(json.dumps({"jsonrpc": "2.0", "id": number[0], "method": method, "params": params}) + "\\n"); mcp.stdin.flush()
                    while True:
                        reply = json.loads(mcp.stdout.readline())
                        if reply.get("id") == number[0]: return reply
                rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "scripted", "version": "1"}})
                mcp.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\\n"); mcp.stdin.flush()
                tools = [t["name"] for t in rpc("tools/list", {})["result"]["tools"]]
                assert tools == ["submit_summary"], tools
                bad = {"overview": "Lancement validé.", "decisions": [], "action_items": [], "details": [{"title": "Lancement", "text": "Validé.", "evidence_segment_ids": ["S9"]}]}  # l10n:ignore
                rejected = rpc("tools/call", {"name": "submit_summary", "arguments": {"summary": bad}})["result"]
                assert rejected.get("isError") and "S9" in rejected["content"][0]["text"], rejected
                good = {"overview": "Camille valide le lancement.", "decisions": [{"text": "Le lancement est validé.", "evidence_segment_ids": ["S1"]}],  # l10n:ignore
                        "action_items": [{"text": "Rédiger l'annonce.", "assignee_name": "Camille", "evidence_segment_ids": ["S2"]}],  # l10n:ignore
                        "details": [{"title": "Lancement", "text": "Le lancement est validé ; Camille rédigera l'annonce.", "evidence_segment_ids": ["S1", "S2"]}],  # l10n:ignore
                        "context": [{"title": "Projet", "text": "Prolonge une décision antérieure.", "sources": ["notes/projet.md"]}]}  # l10n:ignore
                accepted = rpc("tools/call", {"name": "submit_summary", "arguments": {"summary": good}})["result"]
                assert not accepted.get("isError"), accepted
                mcp.stdin.close(); mcp.wait(timeout=10)
                send({"jsonrpc": "2.0", "id": msg["id"], "result": {"stopReason": "end_turn"}})
        """.write(to: script, atomically: true, encoding: .utf8)
        let helper = model.helpers.mcp
        let result = try await ACPSummaryAgent.run(stored, command: "python3 " + script.path, workingDirectory: directory,
                                                   mcpExecutable: helper, storeDirectory: directory)
        guard result.structured.action_items.first?.evidence_segment_ids == [stored.segments[1].id],
              result.structured.context?.first?.sources == ["notes/projet.md"], result.model == "scripted 1" else {
            throw CaptureFailure(message: "Agent summary was not handed off through hwyd-mcp")
        }
        print("ACP agent summary through bundled hwyd-mcp: restricted tools, readable rejection, accepted handoff: PASS")
    }
    /// A model opened on a test directory refuses a real capture, even outside demo mode: only the
    /// installed app opens the microphone.
    /// « Donner accès » opens the agent's own confirmation; the state follows what the agent reports,
    /// and the configuration for other agents names the bundled helper.
    private static func checkAgentAccess(directory: URL) async throws {
        let notices = RecordingNotifier()
        var environment = try AppEnvironment.synthetic(directory: directory, notifier: notices)
        let desktop = FixedAgentAccess(id: "claude-desktop", name: "Claude Desktop", state: .available, confirmsInAgent: true)
        let codex = FixedAgentAccess(id: "codex", name: "Codex", state: .outdated)
        let absent = FixedAgentAccess(id: "absent", name: "Absent", state: .agentMissing)
        environment.agentAccess = [desktop, codex, absent]
        let model = AppModel(environment: environment)
        await model.refreshAgentAccess().value
        guard model.agentAccessStates == ["claude-desktop": .available, "codex": .outdated, "absent": .agentMissing] else { throw CaptureFailure(message: "Agent access states not read") }
        // Claude Desktop finishes in its own window: the row waits for its confirmation.
        await model.grantAgentAccess("claude-desktop")?.value
        guard desktop.grants == 1, model.agentAccessPending == ["claude-desktop"], model.agentAccessWorking.isEmpty else { throw CaptureFailure(message: "Access not asked") }
        // Confirmed in the agent, seen when HWYD becomes active again.
        desktop.current = .granted
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await waitUntil("Granted access not seen") { model.agentAccessStates["claude-desktop"] == .granted && model.agentAccessPending.isEmpty }
        // A command line agent is repaired at once and says so.
        codex.current = .granted
        await model.grantAgentAccess("codex")?.value
        guard codex.grants == 1, model.agentAccessStates["codex"] == .granted, !model.agentAccessPending.contains("codex"),
              notices.messages.last?.hasPrefix("Codex") == true else { throw CaptureFailure(message: "Repair not done") }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("hwyd-check-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        model.copyMCPConfiguration(to: pasteboard)
        guard let copied = pasteboard.string(forType: .string), copied.contains(model.helpers.mcp.path) else { throw CaptureFailure(message: "MCP configuration not copied") }
        print("Agent access: states, Claude Desktop confirmed on activation, command line agent repaired, configuration for other agents: PASS")
    }
    private static func checkNoMicrophone(directory: URL) async throws {
        let notices = RecordingNotifier()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices))
        await model.startCapture(reveal: false).value
        guard !model.isDemoMode, model.activeCaptureID == nil, !model.isStarting, model.recordings.isEmpty,
              notices.messages.last == "This model never opens the microphone." else { // l10n:ignore
            throw CaptureFailure(message: "A test model started a real capture")
        }
        print("No real capture outside the installed app: PASS")
    }
    /// The setup screen offers the remembered microphone, the capture records it, an offered microphone is
    /// accepted from the capture screen, one that disappears gives way to the default input, and every
    /// switch is a boundary of the session. No device is opened: the capture is a double.
    private static func checkMicrophoneSwitch(directory: URL) async throws {
        let notices = RecordingNotifier(), preferences = InMemorySettings()
        let builtIn = MicrophoneDevice(uid: "builtin", name: "Micro du Mac", transport: .builtIn) // l10n:ignore
        let usb = MicrophoneDevice(uid: "usb", name: "Yeti", transport: .usb) // l10n:ignore
        let airpods = MicrophoneDevice(uid: "airpods", name: "AirPods", transport: .bluetooth) // l10n:ignore
        let list = MicrophoneList(devices: [builtIn, usb], defaultInput: "builtin")
        let device = SimulatedCapture(animatesLevels: false, simulated: false, microphones: list)
        preferences.set("usb", for: .microphone)
        let model = AppModel(environment: try .synthetic(directory: directory, preferences: preferences, notifier: notices,
                                                         capture: CaptureSource(isSimulated: false, microphones: FixedMicrophones(list)) { device }))
        await model.load()
        model.requestNewSession()
        guard model.setupMicrophone == "usb" else { throw CaptureFailure(message: "Setup microphone: \(String(describing: model.setupMicrophone))") }
        await model.startCapture(kind: .meeting, microphone: model.newSessionMicrophone).value
        guard let id = model.activeCaptureID, model.captureMicrophone == usb, model.sessionLibrary.recording(id)?.microphone == "Yeti" else { // l10n:ignore
            throw CaptureFailure(message: "Capture microphone: \(String(describing: model.captureMicrophone))")
        }
        await device.offer(airpods)
        try await waitUntil("microphone offer shown") { model.microphoneOffer?.device == airpods }
        model.acceptMicrophoneOffer()
        try await waitUntil("offer accepted") { model.captureMicrophone == airpods && model.microphoneOffer == nil }
        guard preferences.value(.microphone) == "airpods" else { throw CaptureFailure(message: "Accepted microphone not remembered") }
        await device.remove("airpods")
        try await waitUntil("forced switch") { model.captureMicrophone == builtIn }
        guard model.activeCaptureID == id, notices.messages.contains(where: { $0.contains("AirPods") }) else { throw CaptureFailure(message: "Forced switch notice: \(notices.messages)") }
        await model.stopCapture().value
        let reasons = model.sessionLibrary.recording(id)?.boundaries?.map(\.reason) ?? []
        guard reasons == [.accepted, .forced] else { throw CaptureFailure(message: "Microphone boundaries: \(reasons)") }
        print("Microphone choice: remembered at setup, offer accepted, forced switch with notice, one boundary per switch: PASS")
    }

    /// Recording resumes in a sealed session through a double that stands for a real capture and
    /// opens no device: earlier chunks are kept, new ones follow them, one resume is recorded, the
    /// session's waiting transcription is cancelled, then requested again at the end. A capture that
    /// cannot start leaves the transcription waiting; a running one cancelled by a resume ends silently.
    private static func checkSessionResume(directory: URL) async throws {
        let notices = RecordingNotifier(), coordinator = WorkCoordinator()
        let id = UUID(), folder = "audio/" + id.uuidString.lowercased()
        let earlier = [AudioSource.mic, .system].map { AudioChunk(source: $0, relativePath: "\(folder)/\($0.rawValue)-000000.caf", start: 0, duration: 5) }
        func pair(_ sequence: Int) -> [AudioChunk] {
            [AudioSource.mic, .system].map { AudioChunk(source: $0, relativePath: String(format: "%@/%@-%06d.caf", folder, $0.rawValue, sequence), start: 0, duration: 3) }
        }
        let added = pair(1), devices = Devices()
        let valve = Valve()
        let service = InMemoryTranscriptionService { request in
            await valve.pass()
            return TranscriptionResult(request: request, segments: [.init(start: 1, end: 2, speakerID: nil, source: .mic, text: "Avant"), // l10n:ignore
                                                              .init(start: 6, end: 7, speakerID: nil, source: .mic, text: "Après")]) // l10n:ignore
        }
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices, transcription: service, coordinator: coordinator,
                                                         capture: CaptureSource(isSimulated: false, microphones: FixedMicrophones()) { devices.make(pair) }))
        await model.load()
        var sealed = Recording(id: id, title: "Reprise", startedAt: Date().addingTimeInterval(-900), duration: 5.2, // l10n:ignore
                               segments: [.init(start: 1, end: 2, speakerID: nil, source: .mic, text: "Avant corrigé")]) // l10n:ignore
        sealed.audioChunks = earlier; sealed.endedAt = Date().addingTimeInterval(-600)
        sealed.noteEntries = [NoteEntry(offset: 2, text: "avant")] // l10n:ignore
        var late = Recording(title: "Hier", startedAt: Date().addingTimeInterval(-26 * 3600), duration: 60) // l10n:ignore
        late.endedAt = Date().addingTimeInterval(-25 * 3600)
        let example = Recording(title: "Exemple", isDemo: true), other = Recording(title: "Autre", startedAt: Date().addingTimeInterval(-60)) // l10n:ignore
        for item in [sealed, late, example, other] { model.sessionLibrary.insert(item) }
        await model.flush()
        guard model.resumeRefusal(for: late) == .tooLate, model.resumeRefusal(for: example) == .example, model.resumeRefusal(for: sealed) == nil else {
            throw CaptureFailure(message: "Resume eligibility: \(String(describing: model.resumeRefusal(for: late))), \(String(describing: model.resumeRefusal(for: sealed)))")
        }
        // A summary of the session runs: refused, nothing starts.
        let summary = Gate()
        _ = await coordinator.request(.summary(session: id)) { await summary.wait() }
        try await waitUntil("Held summary not shown") { model.work.running == .summary(session: id) }
        guard model.resumeRefusal(for: sealed) == .busy(.summary(session: id)) else { throw CaptureFailure(message: "A summary did not refuse the resume") }
        await model.resumeRecording(id, reveal: false).value
        guard model.activeCaptureID == nil, devices.made.isEmpty,
              notices.messages.last == ResumeRefusal.busy(.summary(session: id)).localizedDescription else { throw CaptureFailure(message: "Resumed during a summary") }
        await summary.release(); await model.idle()
        // Other work runs and the session's transcription waits behind it.
        let blocker = Gate()
        _ = await coordinator.request(.voice(session: nil)) { await blocker.wait() }
        guard await model.requestTranscription(id) == .queued(behind: WorkBusy(job: .voice(session: nil))) else { throw CaptureFailure(message: "Transcription not queued") }
        try await waitUntil("Queued transcription not shown") { model.work.isQueued(.transcription(session: id)) }
        // The capture cannot start (microphone denied): the session and its transcription stay as they were.
        devices.fails = true
        await model.resumeRecording(id, reveal: false).value
        devices.fails = false
        guard model.activeCaptureID == nil, model.work.isQueued(.transcription(session: id)), notices.messages.last == "denied",
              let unchanged = model.recordings.first(where: { $0.id == id }), unchanged.state == .sealed, unchanged.boundaries == nil else {
            throw CaptureFailure(message: "A failed start changed the session or dropped its transcription")
        }
        // The session has a transcript: the user confirms first.
        model.requestResume(model.recordings.first { $0.id == id }!)
        guard model.resumeCandidate?.id == id, model.activeCaptureID == nil else { throw CaptureFailure(message: "Resume did not ask for confirmation") }
        await model.resumeConfirmed().value
        let from = await devices.made.last?.startedFrom
        guard model.activeCaptureID == id, from == CaptureContinuation(offset: 5.2, firstSequence: 1),
              let recording = model.recordings.first(where: { $0.id == id }), recording.state == .recording,
              recording.boundaries?.map(\.offset) == [5.2], recording.boundaries?.first?.reason == .resumed, recording.audioChunks == earlier, model.elapsed >= 5.2,
              !model.work.isQueued(.transcription(session: id)) else {
            throw CaptureFailure(message: "Resume did not start after the earlier audio, or left the transcription waiting")
        }
        guard model.resumeRefusal(for: model.recordings.first { $0.id == other.id }!) == .captureRunning,
              await model.requestSummary(id) != .accepted else { throw CaptureFailure(message: "Work or a second capture allowed during a resume") }
        model.addTimestamp()
        await model.stopCapture(reveal: false).value
        guard model.work.isQueued(.transcription(session: id)) else { throw CaptureFailure(message: "Transcription not requested again at the end") }
        await blocker.release()
        try await waitIdle(model, seconds: 5, "Transcription after a resume did not finish")
        let stored = try await SessionStore(directory: directory).recording(id)
        let requests = await service.requests
        guard stored.state == .sealed, stored.endedAt != nil, stored.boundaries?.count == 1,
              stored.audioChunks.prefix(2).elementsEqual(earlier), stored.audioChunks.dropFirst(2).map(\.relativePath) == added.map(\.relativePath),
              stored.audioChunks.dropFirst(2).allSatisfy({ $0.start == 5.2 }), stored.duration >= 5.2,
              stored.noteEntries.count == 2, stored.noteEntries.last!.offset >= 5.2,
              requests.count == 1, requests[0].chunks == stored.audioChunks, stored.segments.map(\.text) == ["Avant", "Après"], // l10n:ignore
              RecordingText.artifact(stored, "transcript").contains(SessionResume.exportLabel(stored.boundaries![0])) else {
            throw CaptureFailure(message: "Resumed session not stored as expected: \(stored.audioChunks.map { "\($0.relativePath)@\($0.start)" }), \(requests.count) transcription(s)")
        }
        // A running transcription is cancelled by a second resume; the capture stops before it ends.
        notices.clear()
        await valve.close()
        model.transcribe(id)
        try await waitUntil("Transcription not running") { model.processingID == id }
        model.resumeCandidate = stored
        await model.resumeConfirmed().value
        guard model.activeCaptureID == id else { throw CaptureFailure(message: "Second resume did not start") }
        await model.stopCapture(reveal: false).value
        guard model.work.isQueued(.transcription(session: id)) else { throw CaptureFailure(message: "Stop during a cancelled run did not queue the transcription") }
        await valve.open()
        try await waitIdle(model, seconds: 5, "Transcription after a second resume did not finish")
        let again = try await SessionStore(directory: directory).recording(id)
        guard await service.requests.count == 3, again.transcriptState == .ready, again.boundaries?.count == 2,
              again.audioChunks.count == 6, again.transcriptVersion > stored.transcriptVersion,
              !notices.notices.contains(where: { $0.style == .error }) else {
            throw CaptureFailure(message: "Cancelled run not silent or transcription lost: \(notices.messages), \(again.transcriptState)")
        }
        print("Session resume: refusals, confirmation, failed start, earlier audio kept, new chunks after it, transcription cancelled then requested again: PASS")
    }
    /// Captures that stand for real ones and open no device, numbered like a writer would.
    @MainActor private final class Devices {
        struct Denied: LocalizedError { var errorDescription: String? { "denied" } }
        var fails = false
        private(set) var made: [SimulatedCapture] = []
        func make(_ pair: (Int) -> [AudioChunk]) -> SimulatedCapture {
            if fails { return SimulatedCapture(animatesLevels: false, simulated: false, startFailure: Denied()) }
            let device = SimulatedCapture(animatesLevels: false, simulated: false, audio: CapturedAudio(chunks: pair(made.count + 1)), microphone: "Micro synthétique") // l10n:ignore
            made.append(device)
            return device
        }
    }
    /// Holds a transcription while closed.
    private actor Valve {
        private var closed = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func pass() async { if closed { await withCheckedContinuation { waiters.append($0) } } }
        func close() { closed = true }
        func open() { closed = false; waiters.forEach { $0.resume() }; waiters = [] }
    }
    /// A click on a proposal while meetings are under way asks which one: the choice records it,
    /// « Sans événement » records without one, and leaving the card records nothing.
    private static func checkProposedMeetingChoice() async throws {
        let model = AppModel(environment: .preview())
        let now = Date()
        let meetings = ["Point produit", "Revue"].map { CalendarContext(id: $0, title: $0, start: now.addingTimeInterval(-600), end: now.addingTimeInterval(3000), calendarTitle: "Travail") } // l10n:ignore
        let ended = CalendarContext(id: "ended", title: "Atelier", start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-3600), calendarTitle: "Travail") // l10n:ignore
        model.calendar.upcoming = meetings
        model.chooseProposedMeeting(among: meetings)
        guard model.proposedMeetings == meetings, model.activeCaptureID == nil else { throw CaptureFailure(message: "A click must ask which meeting before recording") }
        model.library()
        guard model.proposedMeetings == nil, model.activeCaptureID == nil else { throw CaptureFailure(message: "Leaving the meeting choice must record nothing") }
        model.chooseProposedMeeting(among: meetings + [ended])
        await model.recordProposedConversation(meeting: ended, reveal: true).value
        guard model.activeCaptureID == nil, model.proposedMeetings == meetings else {
            throw CaptureFailure(message: "A meeting no longer under way must not be recorded: the choice is offered again")
        }
        await model.recordProposedConversation(meeting: meetings[1], reveal: true).value
        guard let chosen = model.activeCapture, chosen.kind == .meeting, chosen.title == "Revue", model.proposedMeetings == nil else { // l10n:ignore
            throw CaptureFailure(message: "The chosen meeting must name the session")
        }
        await model.stopCapture().value
        model.newSessionKind = .exchange
        model.chooseProposedMeeting(among: meetings)
        await model.recordProposedConversation(meeting: nil, reveal: true).value
        guard let plain = model.activeCapture, plain.kind == .exchange, model.proposedMeetings == nil else {
            throw CaptureFailure(message: "Recording without a meeting must keep the last kind")
        }
        await model.stopCapture().value
        print("Proposed conversation: meeting chosen, ended meeting refused, recorded without a meeting, choice left: PASS")
    }
    /// The floating proposal offers the meetings under way as buttons and routes each answer: a
    /// meeting by its identifier, a click on the card among the meetings under way at the click, an
    /// older proposal answers nothing. Unanswered, it leaves after its lifetime and declines, as
    /// closing it does; the conversation ending withdraws it.
    private static func checkConversationAnswers() async throws {
        final class Log { var lines: [String] = []; var underWay: [CalendarContext] = []; var time: TimeInterval = 100 }
        let log = Log(), activity = FixedAudioActivity(), clock = ManualClock()
        let detector = ConversationDetector(activity: activity, policy: ConversationStartPolicy(settle: 8, release: 60), now: { log.time })
        let center = FloatingAlertCenter(clock: clock, lifetime: FloatingAlertLifetime(seconds: 60))
        let alerts = ConversationAlerts(alerts: center)
        alerts.follow(detector) { log.underWay }
            record: { meeting, reveal in log.lines.append("record \(meeting?.id ?? "-") \(reveal)") }
            choose: { log.lines.append("choose \($0.map(\.id).joined(separator: ","))") }
            ignore: { log.lines.append("ignore \($0.id)") }
        let start = Date(timeIntervalSince1970: 0)
        let product = CalendarContext(id: "product", title: "Point produit", start: start, end: start, calendarTitle: "Travail") // l10n:ignore
        let review = CalendarContext(id: "review", title: "Revue", start: start, end: start, calendarTitle: "Travail") // l10n:ignore
        func propose(_ app: String) -> UUID? {
            let reading = [AppAudioActivity(app: ConversationApp(id: app, name: app), readsMicrophone: true, playsAudio: true)]
            activity.report(reading); log.time += 8; activity.report(reading)
            return detector.proposal?.id
        }
        func shown() -> [String] { center.alerts.first?.actions.map(\.id) ?? [] }
        log.underWay = [product, review]
        let first = propose("first")
        guard shown() == [ConversationAnswer.recordAction(product), ConversationAnswer.recordAction(review), "record", "decline", "ignore"] else {
            throw CaptureFailure(message: "The proposal must offer the meetings under way: \(shown())")
        }
        alerts.answer(ConversationAnswer.recordAction(review), proposal: UUID())
        center.answer(ConversationAlerts.alertID, ConversationAnswer.recordAction(review))
        guard center.alerts.isEmpty, detector.proposal == nil, first != nil else { throw CaptureFailure(message: "An answer must take the proposal away") }
        log.underWay = [review]
        _ = propose("second")
        log.underWay = [product]
        center.answer(ConversationAlerts.alertID, ConversationAnswer.click)
        log.underWay = []
        _ = propose("third")
        guard shown() == ["record", "decline", "ignore"] else { throw CaptureFailure(message: "Without a meeting the proposal records plainly: \(shown())") }
        center.answer(ConversationAlerts.alertID, ConversationAnswer.click)
        _ = propose("fourth")
        center.answer(ConversationAlerts.alertID, "ignore")
        guard log.lines == ["record review false", "choose product", "record - true", "ignore fourth"] else {
            throw CaptureFailure(message: "Proposal answers were routed wrongly: \(log.lines)")
        }
        activity.report([]); log.time += 60; activity.report([])
        _ = propose("fifth")
        clock.advance(by: .seconds(59))
        guard center.alerts.count == 1 else { throw CaptureFailure(message: "The proposal left before its lifetime") }
        clock.advance(by: .seconds(1))
        try await waitUntil("An unanswered proposal must leave after its lifetime and decline, so that another app can be proposed") { center.alerts.isEmpty && detector.proposal == nil }
        activity.report([]); log.time += 60; activity.report([])
        _ = propose("sixth")
        center.answer(ConversationAlerts.alertID, ConversationAnswer.dismiss)
        guard center.alerts.isEmpty, detector.proposal == nil else { throw CaptureFailure(message: "Closing the proposal must decline it") }
        activity.report([]); log.time += 60; activity.report([])
        _ = propose("seventh")
        activity.report([]); log.time += 60; activity.report([])
        guard detector.proposal == nil, center.alerts.isEmpty else { throw CaptureFailure(message: "The conversation ending must withdraw its proposal") }
        guard log.lines.count == 4 else { throw CaptureFailure(message: "Expiry, close and withdrawal must record nothing: \(log.lines)") }
        center.lifetime = FloatingAlertLifetime(seconds: 0)
        _ = propose("eighth")
        center.lifetime = FloatingAlertLifetime(seconds: 30)
        center.show(UserAlert(id: "short", title: "", message: "", answer: { _ in }))
        clock.advance(by: .seconds(3600))
        try await waitUntil("An alert kept until answered must stay while a timed one leaves") { center.alerts.map(\.id) == [ConversationAlerts.alertID] }
        print("Floating proposal: meetings offered, answers routed, older proposal ignored, expiry and close decline, withdrawn at the end, kept until answered: PASS")
    }
    /// Calendar reminders show in the floating panel once each, from their time until a minute after
    /// the start: an online meeting joins and records or only records, a room meeting records, a
    /// click shows HWYD; a meeting cancelled or over takes its reminder away.
    private static func checkCalendarReminders() async throws {
        var log: [String] = []
        let center = FloatingAlertCenter(clock: ManualClock(), lifetime: FloatingAlertLifetime(seconds: 0))
        let reminders = CalendarReminders(alerts: center) { log.append("activate \($0) \($1)") } open: { log.append("open") }
        let now = Date(timeIntervalSince1970: 10_000)
        let online = CalendarContext(id: "online", title: "Point produit", start: now.addingTimeInterval(240), end: now.addingTimeInterval(2000), calendarTitle: "Travail", meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")) // l10n:ignore
        let room = CalendarContext(id: "room", title: "Atelier", start: now.addingTimeInterval(120), end: now.addingTimeInterval(2000), calendarTitle: "Travail") // l10n:ignore
        let later = CalendarContext(id: "later", title: "Revue", start: now.addingTimeInterval(1200), end: now.addingTimeInterval(3000), calendarTitle: "Travail") // l10n:ignore
        reminders.update([online, room, later], minutes: 5, now: now)
        guard center.alerts.map(\.id) == ["calendar.reminder.online", "calendar.reminder.room"] else {
            throw CaptureFailure(message: "Due reminders must show once each: \(center.alerts.map(\.id))")
        }
        guard center.alerts[0].actions.map(\.id) == ["join-record", "record"], center.alerts[1].actions.map(\.id) == ["record"] else {
            throw CaptureFailure(message: "An online meeting joins or records, a room meeting records")
        }
        center.answer("calendar.reminder.online", "close")
        reminders.update([online, room, later], minutes: 5, now: now.addingTimeInterval(30))
        guard center.alerts.map(\.id) == ["calendar.reminder.room"] else { throw CaptureFailure(message: "A closed reminder must not come back") }
        reminders.update([online, later], minutes: 5, now: now.addingTimeInterval(60))
        guard center.alerts.isEmpty else { throw CaptureFailure(message: "A cancelled meeting must take its reminder away") }
        reminders.update([online, room, later], minutes: 5, now: now.addingTimeInterval(900))
        guard center.alerts.map(\.id) == ["calendar.reminder.later"] else { throw CaptureFailure(message: "The next reminder must show at its time: \(center.alerts.map(\.id))") }
        center.answer("calendar.reminder.later", "record")
        reminders.showTest()
        center.answer(CalendarReminders.testID, "open")
        guard log == ["activate later false", "open"] else { throw CaptureFailure(message: "Reminder answers were routed wrongly: \(log)") }
        reminders.update([later], minutes: 5, now: now.addingTimeInterval(900))
        reminders.hide()
        guard center.alerts.isEmpty else { throw CaptureFailure(message: "Turning reminders off must take them away") }
        reminders.update([later], minutes: 5, now: now.addingTimeInterval(930))
        guard center.alerts.isEmpty else { throw CaptureFailure(message: "Turning reminders back on must not bring back one already shown") }
        let clock = ManualClock(), timed = FloatingAlertCenter(clock: clock, lifetime: FloatingAlertLifetime(seconds: 30))
        let expiring = CalendarReminders(alerts: timed) { _, _ in } open: {}
        expiring.update([room], minutes: 5, now: now)
        clock.advance(by: .seconds(30))
        try await waitUntil("An unanswered reminder must leave after its lifetime") { timed.alerts.isEmpty }
        expiring.update([room], minutes: 5, now: now.addingTimeInterval(30))
        guard timed.alerts.isEmpty else { throw CaptureFailure(message: "An expired reminder must not come back") }
        print("Calendar reminders: due once each, join or record, click shows HWYD, cancelled withdrawn, test reminder, hidden without replay, expired for good: PASS")
    }
    /// The setup screen never records by itself, and toasts stack, deduplicate and expire.
    private static func checkNewSessionAndToasts() async throws {
        let model = AppModel(environment: .preview())
        model.requestNewSession()
        guard model.showNewSession, model.activeCaptureID == nil else { throw CaptureFailure(message: "New session must open its setup screen without recording") }
        model.newSessionKind = .exchange
        await model.startCapture(kind: model.newSessionKind, title: "  ").value
        guard let active = model.activeCapture, active.kind == .exchange, active.title.hasPrefix(SessionKind.exchange.label), active.title != SessionKind.exchange.label, !model.showNewSession else {
            throw CaptureFailure(message: "Kind and default name were not applied")
        }
        await model.stopCapture().value
        await model.startCapture(kind: .voiceMemo, title: "Idée produit").value // l10n:ignore
        guard model.activeCapture?.title == "Idée produit", model.activeCapture?.kind == .voiceMemo else { throw CaptureFailure(message: "Typed name was not applied") } // l10n:ignore
        await model.stopCapture().value
        model.requestNewSession(); model.newSessionKind = .meeting
        await model.startNewSession().value
        guard let meeting = model.activeCapture, meeting.kind == .meeting, !meeting.consentAnnounced, meeting.consentAnnouncedAt == nil else {
            throw CaptureFailure(message: "Starting a meeting should record audio without declaring consent")
        }
        await model.stopCapture().value

        // A fresh model: its toasts hold none of the capture notices above. Their time is the check's.
        let toastClock = ManualClock()
        var toastEnvironment = AppEnvironment.preview()
        toastEnvironment.toasts = ToastCenter(clock: toastClock)
        let shown = AppModel(environment: toastEnvironment)
        let toasts = shown.toastCenter
        shown.notifier.notify(.info("Premier")); shown.notifier.notify(.info("Premier"))
        shown.notifier.notify(.error("Décision", actions: [.perform("Réessayer") {}])) // l10n:ignore
        guard toasts.toasts.count == 2, toasts.toasts.last?.staysOnScreen == true, toasts.toasts.last?.message == "Décision" else { throw CaptureFailure(message: "Toasts did not deduplicate or keep their actions") } // l10n:ignore
        for index in 0..<5 { shown.notifier.notify(.info("Message \(index)")) }
        guard toasts.toasts.count == 4, toasts.toasts.contains(where: { $0.message == "Décision" }) else { throw CaptureFailure(message: "Overflow must drop transient toasts before decisions") } // l10n:ignore
        toastClock.advance(by: .seconds(4))
        guard toasts.toasts.count == 4 else { throw CaptureFailure(message: "Transient toasts left before their lifetime") }
        toastClock.advance(by: .seconds(1))
        try await waitUntil("Transient toasts must expire, decisions must stay") { toasts.toasts.map(\.message) == ["Décision"] } // l10n:ignore
        // A navigating action is handed to the model, which opens the destination.
        let target = shown.recordings[0]
        shown.showSettings = true
        shown.notifier.notify(.success("Prête", actions: [.navigate("Afficher", to: .session(target.id, .notes))])) // l10n:ignore
        guard let ready = toasts.toasts.last else { throw CaptureFailure(message: "Missing navigation toast") }
        toasts.run(ready.actions[0], of: ready)
        guard !shown.showSettings, shown.selectedID == target.id, shown.activeTab == .notes, toasts.toasts.map(\.message) == ["Décision"] else { // l10n:ignore
            throw CaptureFailure(message: "Navigation intent did not open the session tab")
        }
        print("New session setup without recording, kind and name, toast stacking, expiry and decisions: PASS")
    }
    /// The model drives transcription, models and voice memory through their ports: in-memory
    /// doubles here, no helper and no keychain. A correction never reaches voice memory.
    private static func checkPipelinePorts(directory: URL) async throws {
        let memory = InMemoryVoiceMemory(), catalog = InMemorySpeechModelCatalog(installed: ["fr-FR"], supported: ["fr-FR"])
        let voices = [Speaker(label: "Voix 1"), Speaker(label: "Voix 2")] // l10n:ignore
        let service = InMemoryTranscriptionService { request in
            var segment = TranscriptSegment(start: 0, end: 2, speakerID: voices[0].id, source: .mic, text: "Bonjour") // l10n:ignore
            segment.words = [.init(text: "Bonjour", start: 0, end: 2)] // l10n:ignore
            var other = TranscriptSegment(start: 2, end: 4, speakerID: voices[1].id, source: .mic, text: "Salut") // l10n:ignore
            other.words = [.init(text: "Salut", start: 2, end: 4)] // l10n:ignore
            var result = TranscriptionResult(request: request, segments: [segment, other])
            result.speakers = voices; result.diarizationEngine = "fixture" // l10n:ignore
            return result
        }
        let notices = RecordingNotifier(), gate = Gate()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices, transcription: service,
                                                         voiceMemory: HeldVoiceMemory(memory: memory, gate: gate), speechModels: catalog))
        await model.load()
        func idle() async throws { try await waitIdle(model, seconds: 5, "Pipeline port did not finish") }
        guard !model.diarizerReady else { throw CaptureFailure(message: "Diarizer must start missing") }
        model.installDiarizer(); try await idle()
        guard model.diarizerReady, model.diarizationEnabled else { throw CaptureFailure(message: "Diarizer readiness must come from the catalog") }
        var recording = Recording(title: "Ports") // l10n:ignore
        recording.audioChunks = [.init(source: .mic, relativePath: "none.caf", start: 0, duration: 2)]
        model.sessionLibrary.insert(recording); model.selectedID = recording.id
        await model.flush()
        model.transcribe(recording.id); try await idle()
        let requests = await service.requests
        guard requests.count == 1, requests[0].locale == "fr-FR", requests[0].diarize == true,
              model.selected?.segments.map(\.text) == ["Bonjour", "Salut"] else { throw CaptureFailure(message: "Transcription port not used") } // l10n:ignore
        guard let first = model.selected?.speakers.first, let second = model.selected?.speakers.last else { throw CaptureFailure(message: "Missing voices") }
        let known = VoicePerson(name: "Camille")
        model.linkSpeaker(second.id, to: known)
        guard await memory.samples.isEmpty, model.selected?.speakers.last?.personID == known.id else { throw CaptureFailure(message: "A correction reached voice memory") }
        model.rememberSpeaker(name: " Léa ", speakerID: first.id); try await idle() // l10n:ignore
        let samples = await memory.samples
        guard samples.count == 1, samples[0].speakerID == first.id, let lea = model.people.first(where: { $0.name == "Léa" }), lea.enrollmentRequestedAt != nil, // l10n:ignore
              model.selected?.speakers.first?.personID == lea.id, model.selected?.speakers.first?.confirmed == true else {
            throw CaptureFailure(message: "Enrollment did not go through EnrollVoice")
        }
        model.forgetVoice(of: lea); try await idle()
        guard await memory.samples.isEmpty else { throw CaptureFailure(message: "Forget did not reach voice memory") }
        print("Pipeline ports: diarizer readiness, transcription request, correction without enrollment, enrollment and erasure: PASS")

        // One heavy job at a time: a voice job on a session blocks its deletion, a transcription
        // waits its turn, other work asked by the user waits too and says behind what.
        notices.clear()
        var queued = Recording(title: "File d’attente") // l10n:ignore
        queued.audioChunks = recording.audioChunks
        model.sessionLibrary.insert(queued)
        guard await model.requestIdentification(of: recording.id) == .accepted, model.voiceBusy, !model.workAvailability.isReady else {
            throw CaptureFailure(message: "Voice job did not start")
        }
        model.deleteCandidate = model.selected; model.deleteConfirmed()
        let busy = WorkBusy(job: .voice(session: recording.id))
        // What the end of a capture says about it is CaptureSession's, covered by its unit tests.
        guard await model.requestTranscription(queued.id) == .queued(behind: busy),
              model.work.isQueued(.transcription(session: queued.id)) else {
            throw CaptureFailure(message: "Transcription was not queued")
        }
        // Other work asked by the user waits its turn too, and says behind what.
        guard await model.requestDiarizer() == .queued(behind: busy),
              notices.messages.contains(UserNotice.queued(behind: busy).message) else {
            throw CaptureFailure(message: "Queued request was silent")
        }
        await gate.release()
        try await idle()
        guard model.recordings.contains(where: { $0.id == recording.id }),
              notices.messages.contains(WorkRefusal.sessionInUse.localizedDescription) else {
            throw CaptureFailure(message: "A session was deleted while a voice job ran on it")
        }
        guard await service.requests.count == 2, model.recordings.first(where: { $0.id == queued.id })?.segments.isEmpty == false, !model.work.isBusy, !model.isBusy else {
            throw CaptureFailure(message: "Queued transcription did not run after the voice job")
        }
        print("Work coordinator: deletion blocked by a voice job, transcription and user requests queued with reason, idle: PASS")
    }
    private static func checkSummaryEvidencePlayback(directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let notices = RecordingNotifier()
        let model = AppModel(environment: try .synthetic(directory: directory, notifier: notices))
        model.useOfflinePlaybackForTesting()
        await model.load()
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        func writeChunk(_ name: String, _ source: AudioSource, duration: Double) throws -> AudioChunk {
            let folder = directory.appendingPathComponent("audio/ev", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = try AVAudioFile(forWriting: folder.appendingPathComponent(name), settings: format.settings)
            let frames = AVAudioFrameCount(duration * 16_000)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            buffer.frameLength = frames
            for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = 0.1 }
            try file.write(from: buffer)
            return AudioChunk(source: source, relativePath: "audio/ev/\(name)", start: 0, duration: duration)
        }
        let seg1 = TranscriptSegment(start: 0.2, end: 0.8, speakerID: nil, source: .mic, text: "Premier passage") // l10n:ignore
        let seg2 = TranscriptSegment(start: 1.2, end: 1.6, speakerID: nil, source: .system, text: "Passage proche") // l10n:ignore
        let seg3 = TranscriptSegment(start: 3.0, end: 3.5, speakerID: nil, source: .system, text: "Passage suivant") // l10n:ignore
        let chunks = try [writeChunk("mic.caf", .mic, duration: 4), writeChunk("sys.caf", .system, duration: 4)]
        var item = Recording(title: "Preuves synthèse", duration: 4, segments: [seg1, seg2, seg3]) // l10n:ignore
        item.audioChunks = chunks
        model.sessionLibrary.insert(item)
        model.select(item)

        // Hover preview merges close passages and ignores stale mouse-exit from another key.
        model.setEvidencePreview(key: "decision-0", recording: item, segments: [seg1, seg2, seg3], active: true)
        guard model.playback.evidencePreview?.spans.count == 2 else { throw CaptureFailure(message: "Evidence preview did not merge close passages") }
        model.setEvidencePreview(key: "action-0", recording: item, segments: [seg3], active: true)
        model.setEvidencePreview(key: "decision-0", recording: item, segments: [seg1, seg2, seg3], active: false)
        guard model.playback.evidencePreview?.key == "action-0" else { throw CaptureFailure(message: "Stale hover exit cleared a newer evidence preview") }
        model.setEvidencePreview(key: "action-0", recording: item, segments: [seg3], active: false)
        guard model.playback.evidencePreview == nil else { throw CaptureFailure(message: "Evidence preview did not clear on exit") }

        // Clicking starts evidence playback; jumping moves to passage 2; second click stops.
        model.toggleEvidencePlayback(key: "decision-0", segments: [seg1, seg2, seg3])
        guard model.isPlaying, let active = model.playback.evidence,
              active.key == "decision-0", active.playlist.entries.count == 2, active.currentIndex == 0,
              abs(model.playbackTime - 0.2) < 0.05 else {
            throw CaptureFailure(message: "Evidence playback did not start on the first passage")
        }
        model.jumpToEvidencePassage(at: 1)
        guard model.isPlaying, let jumped = model.playback.evidence,
              jumped.key == "decision-0", jumped.startIndex == 1, jumped.currentIndex == 1,
              abs(model.playbackTime - 3.0) < 0.05 else {
            throw CaptureFailure(message: "Jumping to an evidence band did not move playback to passage 2")
        }
        model.toggleEvidencePlayback(key: "decision-0", segments: [seg1, seg2, seg3])
        guard !model.isPlaying, model.playback.evidence == nil else { throw CaptureFailure(message: "Second click on active evidence did not stop playback") }

        // Seeking exits evidence mode and continues linear playback.
        model.toggleEvidencePlayback(key: "decision-0", segments: [seg1, seg2, seg3])
        model.seekPlayback(to: 1.5)
        guard model.isPlaying, model.playback.evidence == nil, abs(model.playbackTime - 1.5) < 0.05 else {
            throw CaptureFailure(message: "Seeking during evidence playback did not switch back to normal playback")
        }
        model.stopPlayback()

        // Erased audio refuses evidence playback cleanly with an info notice.
        notices.clear()
        model.update(item.id) { $0.audioErasedAt = Date() }
        model.toggleEvidencePlayback(key: "decision-0", segments: [seg1])
        guard !model.isPlaying, model.playback.evidence == nil, !notices.notices.isEmpty else {
            throw CaptureFailure(message: "Evidence playback did not handle erased audio cleanly")
        }
        print("Summary evidence playback: merged spans, hover preview, jump to passage, toggle stop, seek exit and erased audio: PASS")
    }

    static func run(directory: URL) async throws {
        try await checkPipelinePorts(directory: directory.appendingPathComponent("pipeline-ports-test"))
        try await PlaybackChecks.run(directory: directory.appendingPathComponent("playback"))
        try checkAppearancePreferences(directory: directory.appendingPathComponent("appearance-test"))
        try await checkSummaryLifecycle(directory: directory.appendingPathComponent("summary-lifecycle-test"))
        try await checkAutomaticSummary(directory: directory.appendingPathComponent("automatic-summary-test"))
        try await checkAgentSummary(directory: directory.appendingPathComponent("agent-summary-test"))
        try await checkSessionDeletion(directory: directory.appendingPathComponent("deletion-test"))
        try await checkAudioRetention(directory: directory.appendingPathComponent("retention-test"))
        try await checkNewSessionAndToasts()
        try await checkProposedMeetingChoice()
        try await checkConversationAnswers()
        try await checkCalendarReminders()
        try await checkSessionResume(directory: directory.appendingPathComponent("resume-test"))
        try await checkPostRecordingGuide(directory: directory.appendingPathComponent("post-recording-test"))
        try await checkMicrophoneSwitch(directory: directory.appendingPathComponent("microphone-test"))
        try await checkNoMicrophone(directory: directory.appendingPathComponent("no-microphone-test"))
        try await checkAgentAccess(directory: directory.appendingPathComponent("agent-access-test"))
        try await checkSyntheticEnvironments(directory: directory.appendingPathComponent("environments-test"))
        try await checkWindowNotes()
        try await ImageTextChecks.run(directory: directory.appendingPathComponent("image-text-test"))
        try await checkRecordingOverlay(directory: directory.appendingPathComponent("overlay-test"))
        let notices = RecordingNotifier(), coordinator = WorkCoordinator()
        // The capture clock is the check's: the timer moves only when the check advances it.
        let captureClock = ManualClock()
        var environment = try AppEnvironment.synthetic(directory: directory, notifier: notices, coordinator: coordinator)
        environment.clock = { captureClock.seconds }
        let model = AppModel(environment: environment)
        // Synthetic checks read no user preference: voice separation starts off.
        guard !model.diarizationEnabled else { throw CaptureFailure(message: "A test model read the user's preferences") }
        await model.load()
        let session = Recording(title: "Test UI persistant", notes: "Avant édition") // l10n:ignore
        model.sessionLibrary.insert(session)
        model.update(session.id) { $0.notes = "Note enregistrée depuis le modèle UI" } // l10n:ignore
        await model.flush()
        guard !model.hasUnsavedChanges else { throw CaptureFailure(message: "UI notes not saved") }
        let reopened = try SessionStore(directory: directory)
        let persisted = try await reopened.all()
        guard persisted.first?.notes == "Note enregistrée depuis le modèle UI" else { throw CaptureFailure(message: "UI persistence failed") } // l10n:ignore
        // Another process commits (as hwyd-mcp does) while an edit is pending: both are kept.
        var external = try await reopened.recording(session.id)
        external.title = "Titre écrit par un autre processus" // l10n:ignore
        try await reopened.save(external)
        model.update(session.id) { $0.notes += "\nNote locale en attente" } // l10n:ignore
        await model.sessionLibrary.checkForChanges()
        await model.flush()
        let merged = try await reopened.recording(session.id)
        guard model.recordings.first(where: { $0.id == session.id }) == merged,
              merged.title == external.title, merged.notes == "Note enregistrée depuis le modèle UI\nNote locale en attente", !model.hasUnsavedChanges else { // l10n:ignore
            throw CaptureFailure(message: "A commit from another process was lost or overwrote a pending edit")
        }
        // The demo does not open while a request is handed to the work queue, as the launch request for audio compaction may be.
        try await waitUntil("Missing demo") { if !model.isDemoMode { model.enterDemo() }; return model.isDemoMode }
        guard let example = model.recordings.first, let unknown = example.speakers.first(where: { !$0.confirmed }) else { throw CaptureFailure(message: "Missing demo") }
        model.select(example); model.beginSpeakerEdit(unknown); model.speakerName = "Léa"; model.confirmSpeaker() // l10n:ignore
        guard model.selected?.speakers.first(where: { $0.id == unknown.id })?.label == "Léa", model.selected?.summary != nil, model.selected?.summaryIsStale == true else { throw CaptureFailure(message: "UI rename failed or removed the summary") } // l10n:ignore
        // Typing a known person's name, whatever its case and accents, links the voice to that person.
        let knownPeople = model.people, zoe = VoicePerson(name: "Inès Vidal") // l10n:ignore
        model.people = knownPeople + [zoe]
        // « Confirmer » on a tile answers the proposal in one click, without the naming sheet; a demo never memorizes.
        model.editingSpeakerID = nil
        model.confirmProposal(unknown.id, as: zoe, speech: 60)
        guard model.editingSpeakerID == nil, let confirmed = model.selected?.speakers.first(where: { $0.id == unknown.id }),
              confirmed.personID == zoe.id, confirmed.confirmed, !confirmed.memorized else {
            throw CaptureFailure(message: "Confirming a proposal from its tile did not link the voice in one click")
        }
        model.beginSpeakerEdit(unknown); model.speakerName = "Léa"; model.confirmSpeaker() // l10n:ignore
        model.beginSpeakerEdit(unknown); model.speakerName = " ines VIDAL "; model.confirmSpeaker() // l10n:ignore
        guard let linked = model.selected?.speakers.first(where: { $0.id == unknown.id }), linked.personID == zoe.id, linked.label == zoe.name, linked.confirmed else {
            throw CaptureFailure(message: "A known person's name did not link the voice to that person")
        }
        model.people = knownPeople
        model.beginSpeakerEdit(unknown); model.speakerName = "Léa"; model.confirmSpeaker() // l10n:ignore
        guard let beforeCorrection = model.selected,
              let passage = beforeCorrection.segments.first(where: { $0.speakerID != nil }) else {
            throw CaptureFailure(message: "Missing correction fixture")
        }
        model.assignSpeaker(nil, to: passage.id, recordingID: beforeCorrection.id)
        guard let corrected = model.selected,
              corrected.segments.first(where: { $0.id == passage.id })?.speakerID == nil,
              corrected.transcriptVersion == beforeCorrection.transcriptVersion + 1,
              corrected.speakers == beforeCorrection.speakers else {
            throw CaptureFailure(message: "Segment correction changed cluster profiles")
        }
        // A transcription of the session runs, held by its job: corrections wait for it.
        let held = Gate()
        _ = await coordinator.request(.transcription(session: beforeCorrection.id)) { await held.wait() }
        try await waitUntil("Held transcription not shown") { model.processingID == beforeCorrection.id }
        model.assignSpeaker(passage.speakerID, to: passage.id, recordingID: beforeCorrection.id)
        guard model.selected == corrected else { throw CaptureFailure(message: "Correction allowed during processing") }
        await held.release(); await model.idle()
        model.assignSpeaker(passage.speakerID, to: passage.id, recordingID: beforeCorrection.id)
        guard model.selected?.segments == beforeCorrection.segments else { throw CaptureFailure(message: "Segment restoration failed") }
        // Regrouping two voices from the tiles is a transcript correction, never an enrollment.
        let peopleBefore = model.people
        guard let camille = model.selected?.speakers.first(where: { $0.label == "Camille" }), let beforeMerge = model.selected else { throw CaptureFailure(message: "Missing merge fixture") }
        model.mergeSpeaker(unknown.id, into: camille.id)
        guard let merged = model.selected, !merged.speakers.contains(where: { $0.id == unknown.id }),
              !merged.segments.contains(where: { $0.speakerID == unknown.id }), model.people == peopleBefore, !model.voiceBusy else {
            throw CaptureFailure(message: "Tile merge failed or triggered enrollment")
        }
        // The merge offers « Annuler » in a toast that still leaves on its own, and can be separated later.
        guard let undo = notices.notices.last(where: { $0.actions.first?.title == String(localized: "Annuler") }), !undo.waitsForUser,
              merged.separableVoices(of: camille.id).map(\.id) == [unknown.id] else { throw CaptureFailure(message: "Merge cannot be undone") }
        perform(undo.actions[0])
        guard let restored = model.selected, restored.segments == beforeMerge.segments, restored.speakers == beforeMerge.speakers,
              restored.transcriptVersion == merged.transcriptVersion + 1 else { throw CaptureFailure(message: "Merge undo failed") }
        // A correction marks a current summary stale; undoing it makes the summary current again.
        model.update(restored.id) { $0.summaryProvenance?.transcriptVersion = $0.transcriptVersion }
        guard model.selected?.summaryIsStale == false else { throw CaptureFailure(message: "Summary fixture is not current") }
        notices.clear()
        model.mergeSpeaker(unknown.id, into: camille.id)
        guard model.selected?.summaryIsStale == true,
              let undoCurrent = notices.notices.last(where: { $0.actions.first?.title == String(localized: "Annuler") }) else {
            throw CaptureFailure(message: "A voice correction did not mark the summary stale")
        }
        perform(undoCurrent.actions[0])
        guard let back = model.selected, back.segments == beforeMerge.segments, !back.summaryIsStale else {
            throw CaptureFailure(message: "Undoing a voice correction left the summary stale")
        }
        model.mergeSpeaker(unknown.id, into: camille.id)
        model.separateSpeaker(unknown.id, from: camille.id)
        guard let separated = model.selected, separated.segments == beforeMerge.segments,
              Set(separated.speakers.map(\.id)) == Set(beforeMerge.speakers.map(\.id)), separated.absorbedSpeakers == nil else {
            throw CaptureFailure(message: "Separating a merged voice failed")
        }
        model.mergeSpeaker(unknown.id, into: camille.id)
        // Splitting a voice that held two people in turn: a new voice, its name editor, no enrollment, undoable.
        notices.clear()
        guard let beforeVoiceSplit = model.selected,
              let pivot = beforeVoiceSplit.segments.first(where: { beforeVoiceSplit.voiceSplit(at: $0.id)?.before.isEmpty == false }) else {
            throw CaptureFailure(message: "Missing voice split fixture")
        }
        model.splitSpeaker(at: pivot.id, keepingIdentity: .before)
        guard let voiceSplit = model.selected, voiceSplit.speakers.count == beforeVoiceSplit.speakers.count + 1,
              let created = model.editingSpeakerID, voiceSplit.segments.first(where: { $0.id == pivot.id })?.speakerID == created,
              voiceSplit.speakers.first(where: { $0.id == pivot.speakerID }) == beforeVoiceSplit.speakers.first(where: { $0.id == pivot.speakerID }),
              model.people == peopleBefore, !model.voiceBusy else {
            throw CaptureFailure(message: "Voice split failed, kept no name editor or triggered enrollment")
        }
        model.editingSpeakerID = nil
        guard let undoSplit = notices.notices.last(where: { $0.actions.first?.title == String(localized: "Annuler") }) else { throw CaptureFailure(message: "Voice split cannot be undone") }
        perform(undoSplit.actions[0])
        guard model.selected?.segments == beforeVoiceSplit.segments, model.selected?.speakers == beforeVoiceSplit.speakers else {
            throw CaptureFailure(message: "Voice split undo failed")
        }
        notices.clear()
        var splitExample = TranscriptSegment(start: 0, end: 2, speakerID: nil, source: .mic, text: "Oui. Bonjour")
        splitExample.words = [.init(text: "Oui.", start: 0, end: 1), .init(text: " Bonjour", start: 1, end: 2)]
        let splitRecording = Recording(title: "Découpage synthétique", segments: [splitExample], isDemo: true) // l10n:ignore
        model.sessionLibrary.insert(splitRecording)
        guard model.splitSegment(splitExample, beforeWord: 1, recordingID: splitRecording.id),
              model.recordings.first(where: { $0.id == splitRecording.id })?.segments.count == 2 else {
            throw CaptureFailure(message: "UI split failed")
        }
        guard !model.splitSegment(splitExample, beforeWord: 1, recordingID: splitRecording.id) else {
            throw CaptureFailure(message: "Stale split accepted")
        }
        notices.clear()
        await model.startCapture().value
        guard let active = model.activeCapture else { throw CaptureFailure(message: "Demo capture did not start") }
        captureClock.advance(by: .seconds(2))
        try await waitUntil("Demo capture timer or levels failed") { model.elapsed == 2 && model.micLevel > 0 }
        await model.toggleCapturePause().value
        guard model.isCapturePaused, model.elapsed == 2, model.micLevel == 0 else { throw CaptureFailure(message: "Pause did not freeze the capture clock or silence the levels") }
        captureClock.advance(by: .seconds(5))
        guard model.captureSession.elapsed == 2, model.elapsed == 2 else { throw CaptureFailure(message: "Paused capture clock moved") }
        await model.toggleCapturePause().value
        captureClock.advance(by: .seconds(3))
        try await waitUntil("Resumed capture clock did not count on from where it paused") { !model.isCapturePaused && model.elapsed == 5 }
        model.update(active.id) { $0.notes = "Note pendant la session" } // l10n:ignore
        model.addTimestamp()
        await model.stopCapture().value
        guard model.selected?.notes == "Note pendant la session", model.selected?.noteEntries.count == 1, model.activeTab == .notes else { throw CaptureFailure(message: "Capture handoff failed") } // l10n:ignore
        try await checkSummaryEvidencePlayback(directory: directory.appendingPathComponent("evidence-playback-test"))
        let afterDemo = try await reopened.all()
        guard afterDemo.count == 1 else { throw CaptureFailure(message: "Demo leaked into store") }
        FileHandle.standardOutput.write(Data("UI persistence, merge with another process, speaker correction, merge undo and separation, voice split, capture timer, notes handoff and demo isolation: PASS\n".utf8))
    }
}
