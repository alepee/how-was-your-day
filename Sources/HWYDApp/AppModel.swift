import AppKit
import AVFoundation
import Combine
import Foundation
import HWYDCore

@MainActor
final class AppModel: ObservableObject {
    /// The adapters this model was built with, chosen once by the composition root.
    private let environment: AppEnvironment
    /// The sessions shown and the adapters that serve them: the user's, or the examples.
    /// The model checks no mode: refusals, persistence and capture are the workspace's adapters'.
    @Published private(set) var workspace: Workspace
    /// The sessions shown. Its edits, saves, merges with other writers and stale checks are its own.
    var sessionLibrary: SessionLibrary { workspace.library }
    /// What the library shows, pending edits included.
    var recordings: [Recording] { sessionLibrary.recordings }
    @Published var selectedID: UUID? { didSet { if oldValue != selectedID { trimSessionID = nil }; proposedMeetings = nil } }
    @Published var search = ""
    @Published var kindFilter: SessionKind?
    @Published private(set) var editingTimeline: UUID?
    @Published var reviewingTrimSuggestion = false
    @Published var trimSessionID: UUID?
    @Published var trimStart = 0.0
    @Published var trimEnd = 0.0
    @Published var restoreCandidate: Recording?
    private var trimMaintenance: Task<Void, Never>?

    func trimDeadline(for item: Recording, now: Date = .now) -> Date {
        let deadline = item.trimExpiresAt ?? now.addingTimeInterval(24 * 3600)
        return min(deadline, AudioRetentionPolicy.expiry(of: item, retention: audioRetention) ?? deadline)
    }

    func beginTrim(_ item: Recording, suggestion: RecordingTrim? = nil) {
        guard !work.jobs(for: item.id).contains(where: { $0.kind == .voice }) else { return }
        if selectedID != item.id { select(item) }
        activeTab = .transcript
        reviewingTrimSuggestion = suggestion != nil
        trimStart = suggestion?.start ?? 0
        trimEnd = suggestion?.end ?? item.duration
        trimSessionID = item.id
    }

    func applyTrim(_ item: Recording, selection: RecordingTrim?) {
        guard let store, editingTimeline == nil else { return }
        editingTimeline = item.id
        let library = sessionLibrary
        let accepting = reviewingTrimSuggestion && item.summaryProvenance?.structured.suggestedTrim == selection
        stopPlayback()
        trimSessionID = nil
        enqueue { [self] in
            defer { editingTimeline = nil }
            do {
                guard !work.jobs(for: item.id).contains(where: { $0.kind == .voice }) else { return }
                let cancelled = try await coordinator.endProcessingForTrim(item.id)
                await library.flush()
                guard let latest = library.recording(item.id), latest.segments == item.segments,
                      latest.audioChunks == item.audioChunks, !library.hasUnsavedChanges else { throw StoreError.conflict }
                // Compaction steps aside: it rewrites chunk files and takes the lock a purge needs.
                try await withBackgroundWorkHeld {
                    if let selection {
                        _ = try await store.trim(latest, selection: selection, acceptingSuggestion: accepting, retention: audioRetention, now: Date())
                    } else {
                        _ = try await store.restoreTrim(latest, now: Date())
                    }
                }
                await library.checkForChanges()
                // A restore brings back original chunk files, which may predate their compaction.
                compactChunks = []
                scheduleTrimMaintenance()
                refreshAudioUsageIfNeeded()
                if selectedID == item.id { seekPlayback(to: 0) }
                if let selected = library.recording(item.id), selected.trimExpiresAt != nil, selection != nil {
                    let expiry = trimDeadline(for: selected)
                    notifier.notify(UserNotice(style: .info, message: String(localized: "Enregistrement raccourci, les parties retirées seront effacées \(TrimCopy.deadline(expiry))."),
                                               actions: [.perform(String(localized: "Rétablir")) { [weak self] in self?.select(selected); self?.restoreCandidate = selected }]))
                }
                if selection == nil, library.recording(item.id)?.missingTranscriptRanges?.isEmpty == false { transcribe(item.id) }
                if selection != nil {
                    let stillNeedsTranscript = latest.missingTranscriptRanges == nil || library.recording(item.id)?.missingTranscriptRanges != nil
                    if stillNeedsTranscript && cancelled.contains(.transcription(session: item.id)) { transcribe(item.id) }
                    else if (latest.summary != nil && !accepting) || cancelled.contains(.summary(session: item.id)) { generateSummary(item.id) }
                }
            } catch { notifier.notify(.error(error.localizedDescription)) }
        }
    }

    private func scheduleTrimMaintenance() {
        trimMaintenance?.cancel()
        guard let store else { return }
        let library = sessionLibrary
        let sweep = library.fileSweep
        trimMaintenance = Task { [weak self] in
            // A purge takes `pipeline.lock`, which the launch sweep of leftover files needs and does not wait for.
            await sweep?.value
            var retry = false
            while !Task.isCancelled {
                do {
                    if retry { try await Task.sleep(for: .seconds(60)) }
                    guard try await self?.withBackgroundWorkHeld({ try await store.purgeExpiredTrims(now: Date()) }) != nil else { return }
                    await library.checkForChanges()
                    self?.refreshAudioUsageIfNeeded()
                    retry = false
                    guard let next = try await store.nextTrimDeadline() else { return }
                    try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                } catch is CancellationError { return }
                catch {
                    if !retry, !(error is StoreError) { self?.notifier.notify(.error(error.localizedDescription)) }
                    retry = true
                }
            }
        }
    }

    @Published var activeTab: DetailTab = .transcript {
        didSet { if oldValue != activeTab { trimSessionID = nil }; if activeTab == .summary, let id = selectedID { unseenSummaries.remove(id) } }
    }
    @Published var showSettings = false { didSet { if showSettings { trimSessionID = nil; showNewSession = false; proposedMeetings = nil } } }
    @Published var settingsCategory: SettingsCategory = .general
    /// Shows what the notifier reports as toasts. Observed by the toast stack, not through this model.
    let toastCenter: ToastCenter
    /// Where flows report errors and notices; the toast center in the app.
    let notifier: any UserNotifier
    /// The setup screen shown before a capture starts: kind and optional name.
    @Published var showNewSession = false
    /// The meetings under way a clicked proposal asks to choose from; nil once answered or left.
    @Published var proposedMeetings: [CalendarContext]?
    @Published var newSessionKind: SessionKind = .exchange {
        didSet { workspace.settings.set(newSessionKind, for: .newSessionKind) }
    }
    @Published var newSessionTitle = ""
    /// The examples show: banner and « Simulation » labels. Presentation only.
    var isDemoMode: Bool { workspace.isExamples }
    /// The library has not finished its first load.
    var isLoading: Bool { !sessionLibrary.isReady }
    /// Runs the capture: its clock, pause, end and what follows it. The properties below show its state.
    private(set) lazy var captureSession = CaptureSession(notifier: notifier, transcribe: { [weak self] id in
        await self?.enqueued { [weak self] in await self?.requestTranscription(id) ?? .refused(.unavailable("")) } ?? .refused(.unavailable(""))
    }, now: environment.clock, settings: { [weak self] in self?.workspace.settings })
    @Published private(set) var activeCaptureID: UUID? {
        didSet {
            updateBusy()
            // Images are not read during a recording, for a summary neither.
            workspace.imageTexts.isPaused = activeCaptureID != nil
            if activeCaptureID == nil, oldValue != nil { requestImageReading() }
        }
    }
    @Published private(set) var elapsed: Double = 0
    /// The active capture is paused: no audio is captured and the clock is frozen.
    @Published private(set) var isCapturePaused = false
    @Published private(set) var micLevel: Float = 0
    @Published private(set) var systemLevel: Float = 0
    @Published var isStarting = false
    private var shownCapturePhase: CapturePhase = .idle
    private var captureChanges: [AnyCancellable] = []
    /// Moves the session clock shown while a capture runs.
    private var captureClock: Timer?
    /// Playback ticks live outside `objectWillChange`: only views reading them are invalidated.
    let playback = PlaybackState()
    var isPlaying: Bool { get { playback.isPlaying } set { playback.isPlaying = newValue } }
    var playbackTime: Double { get { playback.time } set { playback.time = newValue } }
    @Published var mutedTracks: Set<AudioSource> = []
    @Published var trackEnvelopes: [AudioSource: TrackEnvelope] = [:]
    @Published var waveformLoading = false
    @Published var waveformError: String?
    let waveformReader = WaveformReader()
    @Published var editingSpeakerID: UUID?
    @Published var speakerName = ""
    @Published var deleteCandidate: Recording?
    /// How long audio is kept, as the settings show it. Changed through `requestAudioRetention`.
    @Published var audioRetention: AudioRetention = .oneMonth
    /// A shorter delay that would erase audio at once, waiting for the user's confirmation.
    @Published var retentionChange: RetentionChange?
    /// A session whose audio the user asked to erase, waiting for confirmation.
    @Published var eraseAudioCandidate: Recording?
    /// The disk space audio takes, nil until measured.
    @Published var audioUsage: AudioUsage?
    var audioUsageRevision = 0
    /// The disk scan in flight. A newer measurement cancels it: at most one scan reads the audio folder.
    var audioUsageScan: Task<AudioUsage?, Never>?
    /// A refresh is already queued on the main actor: further requests in the same burst join it.
    var audioUsageRefreshQueued = false
    var retentionPass: Task<Void, Never>?
    /// Chunks compaction found compressed, by relative path, so a run that resumes after other work skips them at once.
    var compactChunks: Set<String> = []
    /// Session whose recording resumes once the user confirms that its transcript will be made again.
    @Published var resumeCandidate: Recording?
    /// Sessions whose transcription a resume cancelled: the run that ends is silent, whenever it ends.
    private var transcriptionsCancelledByResume: Set<UUID> = []
    @Published var exportDirectory = ""
    /// Where each agent stands with HWYD's read-only MCP server, by agent id. Read when shown and
    /// whenever the app becomes active, for instance back from the agent's own confirmation.
    @Published private(set) var agentAccessStates: [String: AgentAccessState] = [:]
    /// Agents whose access was asked here and not confirmed in the agent yet.
    @Published private(set) var agentAccessPending: Set<String> = []
    /// Agents being configured right now (their tool runs).
    @Published private(set) var agentAccessWorking: Set<String> = []
    private var agentAccessRefresh: Task<Void, Never>?
    private var activation: AnyCancellable?
    @Published var people: [VoicePerson] = []
    /// What each session added to a person's voice print, loaded on demand in the settings.
    @Published var voiceContributions: [UUID: [VoiceContribution]] = [:]
    /// Voice prints of known people, served by the pipeline helper in the app.
    var voiceMemory: any VoiceMemory { workspace.voiceMemory }
    /// Provider, model, key and agent settings of the summary. Its changes are republished by this model.
    let summarySettings: SummarySettings
    private var summarySettingsChanges: AnyCancellable?
    /// Requests a session's summary once it is ready, when the user turned it on. Only for the
    /// stored library: previews, demo mode and snapshots have none.
    private(set) var automaticSummary: AutomaticSummaryTrigger?
    private var automaticSummarySetting: AnyCancellable?
    /// Sessions whose automatic summary waits or runs.
    private var automaticSummaryJobs: Set<UUID> = []
    @Published var summaryProgress: SummaryProgress?
    /// The step of each running transcription, as the helper reports it.
    @Published private(set) var transcriptionProgress: [UUID: TranscriptionProgress] = [:]
    /// Transcriptions cancelled or failed in this run of the app, with the step they were at.
    @Published private(set) var transcriptionStops: [UUID: PostRecordingGuide.Transcription] = [:]
    /// Transcripts made in this run of the app, followed under the player until the user leaves the session.
    @Published private(set) var freshTranscripts: Set<UUID> = []
    /// Summaries made in this run of the app and not opened yet: the summary tab marks them.
    @Published private(set) var unseenSummaries: Set<UUID> = []
    @Published var diarizationEnabled = false {
        didSet { workspace.settings.set(diarizationEnabled, for: .diarizationEnabled) }
    }
    /// Transcribes sessions: the pipeline helper, a double, or the examples' refusal.
    var transcription: any TranscriptionService { workspace.transcription }
    /// Installed and installable speech languages and voice models.
    var speechModels: any SpeechModelCatalog { workspace.speechModels }
    /// Runs transcription, voice jobs, model installs and summaries one at a time. The model
    /// requests work and shows the coordinator's state; it keeps no busy flag of its own.
    let coordinator: WorkCoordinator
    /// The coordinator's latest state, as the views show it.
    @Published private(set) var work = WorkSnapshot()
    /// A capture or some heavy work is in progress: the updater waits. Changes only when that
    /// answer flips.
    @Published private(set) var isBusy = false
    private var workBusy = false { didSet { updateBusy() } }
    /// Triggers run their request in the order they were made: a cancel never overtakes the
    /// request it cancels, and `idle()` knows when every request so far is decided.
    private var requestChain: Task<Void, Never>?
    private var pendingRequests = 0
    /// Session whose language should be chosen again, from a detection notice.
    @Published var languageChoiceID: UUID?
    /// System-wide shortcut that starts or ends a recording. Nil when the user cleared it.
    @Published var recordingShortcut: RecordingShortcut? = .standard {
        didSet {
            guard oldValue != recordingShortcut else { return }
            // Empty data records that the user cleared the shortcut.
            // System-wide, so saved even while the examples show.
            preferences.set(recordingShortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), for: .recordingShortcut)
            registerRecordingShortcut()
        }
    }
    /// The shortcut is taken by another application or the system.
    @Published var recordingShortcutUnavailable = false
    /// Off for previews and test runs, which must not take a system-wide shortcut.
    private var shortcutEnabled = false
    func enableRecordingShortcut() { shortcutEnabled = true; registerRecordingShortcut() }
    func reloadRecordingShortcut() { registerRecordingShortcut() }
    private func registerRecordingShortcut() {
        guard shortcutEnabled else { return }
        recordingShortcutUnavailable = !GlobalHotKey.shared.register(recordingShortcut) { [weak self] in self?.toggleRecordingFromShortcut() }
    }
    /// The user accepted to record the conversation another application holds: a session starts as
    /// with the shortcut, or as the calendar's `meeting`, even one already recorded. A meeting no
    /// longer under way is not recorded: the choice is offered again. The window stays where it is
    /// unless the answer brought HWYD forward.
    @discardableResult
    func recordProposedConversation(meeting: CalendarContext? = nil, reveal: Bool) -> Task<Void, Never> {
        proposedMeetings = nil
        guard activeCaptureID == nil, !isStarting else { return Task {} }
        // The calendar as it is now: the meeting may have been renamed or its participants changed
        // since the proposal showed.
        let current = meeting.flatMap { meeting in meetingsUnderWay().first { $0.id == meeting.id } }
        if let meeting, current == nil {
            notifier.notify(.info(String(localized: "« \(meeting.title) » n’est plus en cours.")))
            chooseProposedMeeting(among: meetingsUnderWay()); return Task {}
        }
        return startCapture(meeting: current, kind: meeting == nil ? newSessionKind : nil, reveal: reveal)
    }
    /// The proposal was clicked while `meetings` are under way: HWYD asks which one to record.
    func chooseProposedMeeting(among meetings: [CalendarContext]) {
        guard activeCaptureID == nil, !isStarting else { showWindow?(); return }
        showSettings = false; showNewSession = false; selectedID = nil
        proposedMeetings = meetings
        showWindow?()
    }
    private func meetingsUnderWay() -> [CalendarContext] { MeetingRules.inProgress(calendar.upcoming, now: .now) }
    /// Never proposes `app` again; the list is corrected in the settings.
    func ignoreConversationApp(_ app: ConversationApp) {
        if !ignoredConversationApps.contains(app.id) { ignoredConversationApps.append(app.id) }
    }
    /// Never among the examples.
    private func updateConversationDetection() {
        conversations.ignored = Set(ignoredConversationApps)
        conversations.isEnabled = conversationDetection && !isDemoMode
        conversations.followsCalls = endOfCallStop && !isDemoMode
    }
    /// Starts a session with the last chosen kind and the default language, or ends the running one.
    /// The window stays where it is: the shortcut is meant to be used from another application.
    func toggleRecordingFromShortcut() {
        if activeCaptureID != nil { stopCapture(reveal: false) }
        else if !isStarting { startCapture(kind: newSessionKind, reveal: false) }
    }
    /// Language chosen on the setup screen for the next session.
    @Published var newSessionLanguage = SpeechLanguage.automatic
    /// UID of the microphone chosen on the setup screen; nil follows the system default input.
    @Published var newSessionMicrophone: String?
    @discardableResult
    func startNewSession() -> Task<Void, Never> {
        startCapture(kind: newSessionKind, title: newSessionTitle, language: newSessionLanguage, microphone: newSessionMicrophone)
    }
    /// The inputs the setup screen offers, from the workspace's capture.
    @Published private(set) var setupMicrophones = MicrophoneList()
    private var setupMicrophoneChanges: AnyCancellable?
    /// The running capture's microphone, the inputs it sees, and a microphone the system proposed.
    @Published private(set) var captureMicrophone: MicrophoneDevice?
    @Published private(set) var captureMicrophones = MicrophoneList()
    @Published private(set) var microphoneOffer: MicrophoneOffer?
    @Published private(set) var isSwitchingMicrophone = false
    /// Nobody spoke for a while: the capture asks « Vous avez fini ? » until an answer or its stop.
    @Published private(set) var inactivityPrompt: InactivityPrompt?
    /// A capture in which nobody speaks for a while asks whether the user is done, then stops.
    @Published var inactivityStop = true {
        didSet { workspace.settings.set(inactivityStop, for: .inactivityStop) }
    }
    /// A capture whose call seems over asks whether the user is done, then stops.
    @Published var endOfCallStop = true {
        didSet { workspace.settings.set(endOfCallStop, for: .endOfCallStop); updateConversationDetection() }
    }
    /// Proposes recording when another application holds the microphone.
    @Published var conversationDetection = true {
        didSet { workspace.settings.set(conversationDetection, for: .conversationDetection); updateConversationDetection() }
    }
    /// Identifiers of the applications whose conversations are never proposed.
    @Published var ignoredConversationApps: [String] = [] {
        didSet { workspace.settings.set(ignoredConversationApps, for: .ignoredConversationApps); updateConversationDetection() }
    }
    /// Offers, reminders and questions show in a floating alert instead of macOS notifications.
    @Published var usesFloatingAlerts = false {
        didSet { alerts.usesFloating = usesFloatingAlerts; workspace.settings.set(usesFloatingAlerts, for: .floatingAlerts) }
    }
    @Published var floatingAlertLifetime = FloatingAlertLifetime(seconds: SettingKey<Int>.floatingAlertSeconds.defaultValue) {
        didSet { floatingAlerts.lifetime = floatingAlertLifetime; workspace.settings.set(floatingAlertLifetime.seconds, for: .floatingAlertSeconds) }
    }
    @Published var recordingOverlay = RecordingOverlayLayout.hidden {
        didSet { workspace.settings.set(recordingOverlay, for: .recordingOverlay) }
    }
    private(set) lazy var showsRecordingOverlay: AnyPublisher<Bool, Never> =
        $activeCaptureID.combineLatest($recordingOverlay).map { capture, layout in layout != .hidden && capture != nil }.removeDuplicates().eraseToAnyPublisher()
    /// One locale per language, as reported by Apple Speech on this Mac.
    @Published var installedSpeechLocales: [String] = []
    @Published var supportedSpeechLocales: [String] = []
    /// Languages offered for a session: automatic detection, then the installed languages.
    var sessionLanguageChoices: [String] { [SpeechLanguage.automatic] + installedSpeechLocales }
    /// Reads the installed languages and the voice models again.
    func refreshSpeechLanguages() {
        let speechModels = speechModels
        guard speechModels.refusal == nil else { return }
        Task {
            diarizerReady = await speechModels.diarizerReady()
            if let locales = try? await speechModels.locales() { showSpeechLocales(locales) }
        }
    }
    private func showSpeechLocales(_ locales: SpeechLocales) {
        installedSpeechLocales = SpeechLanguage.oneLocalePerLanguage(locales.installed)
        supportedSpeechLocales = SpeechLanguage.oneLocalePerLanguage(locales.supported)
            .sorted { SpeechLanguage.displayName($0).localizedCompare(SpeechLanguage.displayName($1)) == .orderedAscending }
    }
    /// Opens the session and its reprocessing choices, wherever the user is.
    func chooseLanguage(for id: UUID) {
        guard recordings.contains(where: { $0.id == id }) else { return }
        showSettings = false; showNewSession = false; selectedID = id; activeTab = .transcript
        languageChoiceID = id; showWindow?()
    }
    /// Offers to install a language detection recognized, or to choose one when nothing fits.
    private func reportLanguageFindings(_ detections: [LanguageDetection], id: UUID) {
        let label = { (source: AudioSource) in source == .mic ? String(localized: "la piste Micro") : String(localized: "la piste Système") }
        if let suggestion = detections.first(where: { $0.suggestedLocale != nil }), let locale = suggestion.suggestedLocale {
            let other = SpeechLanguage.confusable[SpeechLanguage.languageCode(of: locale)]
            let name = SpeechLanguage.displayName(locale) + (other.map { String(localized: " (ou \(SpeechLanguage.displayName($0)))") } ?? "")
            notifier.notify(.info(String(localized: "La langue de \(label(suggestion.source)) semble être : \(name). Ce modèle n’est pas installé."), actions: [
                .perform(String(localized: "Installer et retranscrire")) { [weak self] in self?.installSpeechModel(locale) { [weak self] in self?.transcribe(id, language: SpeechLanguage.automatic) } },
                .navigate(String(localized: "Choisir la langue"), to: .languageChoice(id))], sticky: true))
        } else if let unknown = detections.first(where: { $0.unrecognized == true }) {
            notifier.notify(.info(String(localized: "La langue de \(label(unknown.source)) n’a pas été reconnue parmi les langues installées."), actions: [
                .navigate(String(localized: "Choisir la langue"), to: .languageChoice(id))], sticky: true))
        }
    }
    /// The voice separation models are on disk, as the pipeline helper reports.
    @Published private(set) var diarizerReady = false
    /// Whether heavy work can start now, for the controls that request it.
    var workAvailability: Availability<Never> { work.availability }
    /// The session being transcribed.
    var processingID: UUID? { if case .transcription(let id)? = work.running { id } else { nil } }
    /// The session being summarized.
    var summaryID: UUID? { if case .summary(let id)? = work.running { id } else { nil } }
    var voiceBusy: Bool { work.running?.kind == .voice }
    /// Language installing right now, shown next to its row.
    var installingSpeechLocale: String? { if case .speechModel(let locale)? = work.running { locale } else { nil } }
    var isInstallingDiarizer: Bool { work.running == .diarizer }
    /// Some edit has not reached the store yet, or its save failed.
    var hasUnsavedChanges: Bool { sessionLibrary.hasUnsavedChanges }
    @Published var appearancePreference: AppearancePreference = .system {
        didSet {
            workspace.settings.set(appearancePreference.rawValue, for: .appearance)
            if appliesAppearance { NSApp.appearance = appearancePreference.appearance }
        }
    }
    /// Language of the interface and of what HWYD writes. Takes effect at the next launch: macOS
    /// reads the per-app language list then, and the helpers receive the resolved language.
    @Published var appLanguage: AppLanguage = .system {
        didSet { if appLanguage != oldValue { workspace.settings.set(appLanguage.appleLanguages, for: .appleLanguages) } }
    }
    /// The choice this process started with: the interface and outputs follow it until relaunch.
    private(set) var launchLanguage: AppLanguage = .system
    var languageNeedsRelaunch: Bool { appLanguage != launchLanguage }
    /// Quits and opens the app again once this process has ended, so the new language applies.
    /// Quitting goes through the usual path: a running capture ends and edits are saved first.
    func relaunchForLanguage() {
        guard !isBusy else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        do { try task.run(); NSApp.terminate(nil) } catch { notifier.notify(.error(error.localizedDescription)) }
    }
    /// Preferences read at start: the user's for the installed app, in memory for previews, tests
    /// and synthetic checks. Changes go to the workspace's settings.
    private var preferences: SettingsStore { environment.preferences }
    private var appliesAppearance: Bool { environment.appliesAppearance }
    let calendar: CalendarIntegration
    /// System notifications, for the installed app only.
    let systemNotifications: SystemNotifications
    /// Offers of a new microphone and forced switches, as system notifications.
    let microphoneAlerts: MicrophoneAlerts
    /// « Vous avez fini ? » and the stop that follows, as system notifications.
    let inactivityAlerts: InactivityAlerts
    /// Sees the conversations other applications seem to hold; it proposes, it never records.
    let conversations: ConversationDetector
    /// The proposal to record such a conversation, as a floating alert.
    let conversationAlerts: ConversationAlerts
    /// Alerts shown over every app while the user is in a call.
    let floatingAlerts: FloatingAlertCenter
    /// Where every offer, reminder and question shows: macOS notifications or the floating alert.
    let alerts: AlertChannel
    /// The guided tour, over the preferences read at start.
    let onboarding: OnboardingGuide
    private var onboardingChanges: AnyCancellable?
    /// Paths to `hwyd-pipeline` and `hwyd-mcp`.
    var helpers: HelperLocator { environment.helpers }
    var dataDirectory: URL { environment.dataDirectory }
    /// The store of the sessions shown; nil for the examples and previews.
    var store: SessionStore? { workspace.store }
    /// The audio of the sessions shown; nil for the examples and previews, which hold none.
    var audio: (any AudioLocator)? { workspace.audio }
    var showWindow: (() -> Void)?
    var openNotepad: (() -> Void)?
    /// Moves the playhead while something plays.
    private var playbackClock: Timer?
    let player = SessionPlayback()

    init(environment: AppEnvironment) {
        self.environment = environment
        toastCenter = environment.toasts; notifier = environment.notifier ?? environment.toasts
        let preferences = environment.preferences
        workspace = environment.startsWithExamples ? environment.examples() : environment.user
        if environment.startsWithExamples { people = DemoContent.people() }
        systemNotifications = SystemNotifications(allowed: environment.usesSystem)
        floatingAlerts = FloatingAlertCenter(lifetime: FloatingAlertLifetime(seconds: preferences.value(.floatingAlertSeconds)))
        alerts = AlertChannel(native: NativeAlerts(notifications: systemNotifications), floating: floatingAlerts,
                              usesFloating: preferences.value(.floatingAlerts))
        microphoneAlerts = MicrophoneAlerts(alerts: alerts)
        inactivityAlerts = InactivityAlerts(alerts: alerts)
        conversations = ConversationDetector(activity: environment.audioActivity, enabled: false, now: environment.clock)
        conversationAlerts = ConversationAlerts(alerts: alerts)
        calendar = CalendarIntegration(settings: preferences, allowed: environment.usesSystem, alerts: alerts)
        onboarding = OnboardingGuide(settings: preferences)
        coordinator = environment.coordinator
        // Previews, demos and tests never touch the keychain nor start a process to find agents.
        summarySettings = SummarySettings(store: preferences, usesSystem: environment.usesSystem, notifier: notifier, discovery: environment.agentDiscovery,
                                          modelCatalog: environment.agentModels, secrets: environment.secrets)
        newSessionKind = preferences.value(.newSessionKind)
        diarizationEnabled = preferences.value(.diarizationEnabled)
        inactivityStop = preferences.value(.inactivityStop)
        endOfCallStop = preferences.value(.endOfCallStop)
        audioRetention = preferences.value(.audioRetention)
        conversationDetection = preferences.value(.conversationDetection)
        ignoredConversationApps = preferences.value(.ignoredConversationApps)
        recordingOverlay = preferences.value(.recordingOverlay)
        floatingAlertLifetime = FloatingAlertLifetime(seconds: preferences.value(.floatingAlertSeconds))
        usesFloatingAlerts = preferences.value(.floatingAlerts)
        if let data = preferences.value(.recordingShortcut) {
            recordingShortcut = data.isEmpty ? nil : (try? JSONDecoder().decode(RecordingShortcut.self, from: data)) ?? .standard
        }
        appearancePreference = AppearancePreference(rawValue: preferences.value(.appearance) ?? "") ?? .system
        launchLanguage = AppLanguage(appleLanguages: preferences.value(.appleLanguages)); appLanguage = launchLanguage
        if appliesAppearance { NSApp.appearance = appearancePreference.appearance }
        if let locales = environment.initialLocales { installedSpeechLocales = locales.installed; supportedSpeechLocales = locales.supported }
        if let error = environment.startupError { notifier.notify(.error(error)) }
        summarySettings.isDemo = workspace.isExamples
        updateConversationDetection()
        toastCenter.navigate = { [weak self] intent in self?.navigate(to: intent) }
        summarySettingsChanges = summarySettings.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        onboardingChanges = onboarding.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
        activation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAgentAccess() }
        }
        let coordinator = coordinator
        if environment.user.store != nil {
            // Only the user's own sessions, never the examples. The delay keeps the « Annuler »
            // offered after a voice correction usable.
            let library = environment.user.library
            let trigger = AutomaticSummaryTrigger(delay: environment.automaticSummaryDelay, enabledSince: summarySettings.automaticSince,
                                                  sessions: { [weak library] in library?.recordings ?? [] },
                                                  request: { [weak self] id in self?.enqueue { [weak self] in await self?.requestSummary(id, automatic: true) } })
            automaticSummary = trigger
            automaticSummarySetting = summarySettings.$automaticSince.sink { [weak self] since in
                MainActor.assumeIsolated {
                    // Only on a change: the publisher also sends the current value when subscribed.
                    let turnedOff = since == nil && trigger.enabledSince != nil
                    trigger.enabledSince = since
                    if turnedOff { self?.dropQueuedAutomaticSummaries() }
                }
            }
        }
        Task { [weak self] in
            for await snapshot in await coordinator.snapshots() { self?.show(snapshot) }
        }
        Task { [weak self] in
            for await busy in await coordinator.busyChanges() { self?.workBusy = busy }
        }
        captureChanges = [
            captureSession.$phase.sink { [weak self] in self?.showCapture($0) },
            captureSession.$levels.sink { [weak self] in self?.micLevel = $0.mic; self?.systemLevel = $0.system },
            captureSession.$microphone.sink { [weak self] in self?.captureMicrophone = $0 },
            captureSession.$microphones.sink { [weak self] in self?.captureMicrophones = $0 },
            captureSession.$offer.sink { [weak self] in self?.microphoneOffer = $0 },
            captureSession.$isSwitchingMicrophone.sink { [weak self] in self?.isSwitchingMicrophone = $0 },
            captureSession.$inactivity.sink { [weak self] in self?.inactivityPrompt = $0 },
            captureSession.$phase.sink { [weak self] in self?.conversations.isCapturing = $0 != .idle },
            conversations.$looked.sink { [weak self] in self?.captureSession.observe($0) }
        ]
        microphoneAlerts.follow(captureSession) { [weak self] in self?.showWindow?() }
        inactivityAlerts.follow(captureSession) { [weak self] in self?.showWindow?() }
        conversationAlerts.follow(conversations) { [weak self] in self?.meetingsUnderWay() ?? [] }
            record: { [weak self] in self?.recordProposedConversation(meeting: $0, reveal: $1) }
            choose: { [weak self] in self?.chooseProposedMeeting(among: $0) }
            ignore: { [weak self] in self?.ignoreConversationApp($0) }
        followSetupMicrophones()
        captureSession.onEnd = { [weak self] in self?.showCaptureEnd($0) }
        if environment.user.store != nil {
            let changes = environment.user.library.changes
            Task { [weak self] in
                for await change in changes { self?.report(change) }
            }
        }
    }
    /// Tells the user what the library could not do on its own.
    private func report(_ change: LibraryChange) {
        switch change {
        case .saved, .external, .rebased: automaticSummary?.sessionsChanged(); requestImageReading()
        default: break
        }
        switch change {
        case .saveFailed(let reason):
            notifier.notify(.error(String(localized: "Les dernières modifications ne sont pas enregistrées : \(reason)"),
                                   actions: [.perform(String(localized: "Réessayer")) { [weak self] in self?.retrySave() }]))
        case .exportDeferred(let reason): notifier.notify(.info(String(localized: "Export différé : \(reason)")))
        case .filesLeft(let files): reportLeftoverFiles(files)
        case .fileSweepFailed(let reason): notifier.notify(.error(reason))
        case .rebased(let id, let conflicts) where !conflicts.isEmpty:
            let title = recordings.first { $0.id == id }?.title ?? ""
            notifier.notify(.info(String(localized: "« \(title) » a aussi été modifiée par un autre outil. Vos modifications ont été gardées.")))
        case .removedElsewhere(_, let title):
            notifier.notify(.info(String(localized: "« \(title) » a été supprimée par un autre outil. Vos modifications en attente sont abandonnées.")))
        case .saved, .external, .rebased: break
        }
    }
    /// Loads the sessions of the store shown, if any: the examples and previews have nothing to load.
    func load() async {
        guard let store else { return }
        let library = sessionLibrary
        refreshSpeechLanguages()
        do {
            let count = try await library.load()
            scheduleTrimMaintenance()
            people = try await store.people()
            exportDirectory = try await store.exportDirectory()?.path ?? ""
            // A transcription the app quit during cannot resume.
            for item in recordings where item.transcriptState == .pending {
                update(item.id) { $0.transcriptState = .failed }
            }
            if count > 0 { notifier.notify(.info(String(localized: "\(count) session(s) interrompue(s) retrouvée(s). Vos notes sont conservées."))) }
            onboarding.presentOnLaunch(hasSessions: !recordings.isEmpty)
            automaticSummary?.adoptCurrentSessions()
            startAudioRetention()
            await workspace.imageTexts.load(for: recordings)
            requestImageReading()
        } catch { notifier.notify(.error(error.localizedDescription)) }
    }
    var selected: Recording? { recordings.first { $0.id == selectedID } }
    var activeCapture: Recording? { recordings.first { $0.id == activeCaptureID } }
    var filteredRecordings: [Recording] {
        recordings.filter { item in
            (kindFilter == nil || item.kind == kindFilter) && (search.isEmpty || item.searchableText.localizedStandardContains(search) || workspace.imageTexts.matches(search, in: item))
        }.sorted { $0.startedAt > $1.startedAt }
    }
    var todayRecordings: [Recording] { filteredRecordings.filter { Calendar.current.isDateInToday($0.startedAt) } }
    var olderRecordings: [Recording] { filteredRecordings.filter { !Calendar.current.isDateInToday($0.startedAt) } }
    func select(_ item: Recording) { trimSessionID = nil; leaveFreshTranscript(); showSettings = false; showNewSession = false; stopPlayback(); playback.evidencePreview = nil; selectedID = item.id; activeTab = .defaultTab(for: item); playbackTime = 0; playback.activeSegmentIDs = []; mutedTracks = []; trackEnvelopes = [:] }
    func library() { leaveFreshTranscript(); showSettings = false; showNewSession = false; stopPlayback(); playback.evidencePreview = nil; selectedID = nil; search = "" }
    /// Shows the examples, with the adapters the root gives them. Nothing runs or waits meanwhile.
    func enterDemo() {
        guard activeCaptureID == nil, !work.isBusy, pendingRequests == 0, !hasUnsavedChanges else { return }
        calendar.suspend()
        stopPlayback(); selectedID = nil; use(environment.examples())
    }
    /// Back to the user's sessions; a simulated capture is dropped with the examples.
    func leaveDemo() {
        stopPlayback(); activeCaptureID = nil; selectedID = nil; use(environment.user)
        Task { await captureSession.discard(); await load(); calendar.start() }
    }
    private func use(_ next: Workspace) {
        retentionPass?.cancel(); retentionPass = nil
        // Compaction rewrites the files of the store being left: it stops at its next chunk. So does the reading of its images.
        enqueue { [coordinator] in await coordinator.cancel { $0.isBackground } }
        audioUsageScan?.cancel(); audioUsageScan = nil
        audioUsageRevision += 1; audioUsage = nil
        compactChunks = []
        workspace = next
        // The examples know fictional people only; the user's come back with `load()`.
        people = next.isExamples ? DemoContent.people() : []
        voiceContributions = [:]
        updateConversationDetection()
        followSetupMicrophones()
        // Summary settings changed among the examples are neither saved nor checked against the keychain.
        summarySettings.isDemo = next.isExamples
    }
    /// Edits the session now; the library saves it shortly after.
    func update(_ id: UUID, _ edit: (inout Recording) -> Void) { sessionLibrary.edit(id, edit) }
    /// Saves pending edits now.
    func flush() async { await sessionLibrary.flush() }
    func retrySave() { Task { await sessionLibrary.flush() } }
    func addTimestamp() {
        guard let id = activeCaptureID else { return }
        let offset = captureSession.sessionID == id ? captureSession.elapsed : elapsed
        update(id) { $0.noteEntries.append(.init(offset: offset)) }
    }
    enum WindowNoteStatus: Equatable { case idle, picking, saving, added, failed(String) }
    @Published private(set) var windowNoteStatus = WindowNoteStatus.idle
    private var windowNoteTask: Task<Void, Never>?

    /// A cancelled picker adds nothing, even if its answer arrives during a later recording.
    @discardableResult func captureWindowNote() -> Task<Void, Never>? {
        guard let id = activeCaptureID, shownCapturePhase != .stopping(id), windowNoteStatus != .picking, windowNoteStatus != .saving else { return nil }
        windowNoteTask?.cancel()
        windowNoteStatus = .picking
        windowNoteTask = Task { [workspace] in
            do {
                let frame = try await workspace.windowScreenshot()
                guard !Task.isCancelled, activeCaptureID == id else { return }
                guard let frame else { windowNoteStatus = .idle; return }
                windowNoteStatus = .saving
                let offset = captureSession.elapsed
                // Once selected, the image belongs to this session. Queue its write ahead
                // of any deletion, even when recording stops during encoding.
                let outcome = await enqueued { [self] () -> WindowNoteStatus in
                    do {
                        let data = try await WindowScreenshot.png(frame)
                        try await saveNoteImage(data, in: workspace, id: id, offset: offset)
                        return .added
                    } catch { return .failed(String(localized: "Image non ajoutée : \(error.localizedDescription)")) }
                }
                // After a stop the pill is gone, but a failed save still needs reporting.
                if Task.isCancelled || recordingOverlay == .hidden {
                    if case .failed(let reason) = outcome { notifier.notify(.error(reason)) }
                    if Task.isCancelled { return }
                }
                windowNoteStatus = outcome
            } catch {
                guard !Task.isCancelled else { return }
                windowNoteStatus = .failed(String(localized: "La fenêtre n’a pas pu être capturée."))
            }
        }
        return windowNoteTask
    }
    func cancelWindowNote() {
        guard windowNoteStatus == .picking else { return }
        windowNoteTask?.cancel()
        windowNoteStatus = .idle
    }
    func clearWindowNoteFeedback() {
        switch windowNoteStatus {
        case .added, .failed: windowNoteStatus = .idle
        default: break
        }
    }

    /// The image types a paste or a drop can add to the notes.
    static let noteImageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]
    /// Adds the image on `pasteboard` to the notes of the capture, at the current time. Returns false, touching nothing,
    /// when there is no capture or the pasteboard holds text: a copied text that comes with an image stays a text paste.
    @discardableResult func pasteNoteImage(from pasteboard: NSPasteboard = .general) -> Bool {
        guard activeCaptureID != nil, pasteboard.string(forType: .string) == nil,
              let type = pasteboard.availableType(from: Self.noteImageTypes), let data = pasteboard.data(forType: type) else { return false }
        addNoteImage(data)
        return true
    }
    /// Keeps `data` as an image of the capture, timed when it was given rather than when it was saved.
    func addNoteImage(_ data: Data) {
        guard let id = activeCaptureID else { return }
        let offset = captureSession.sessionID == id ? captureSession.elapsed : elapsed
        enqueue { [self, workspace] in
            do { try await saveNoteImage(data, in: workspace, id: id, offset: offset) }
            catch { notifier.notify(.error(String(localized: "Image non ajoutée : \(error.localizedDescription)"))) }
        }
    }
    private func saveNoteImage(_ data: Data, in workspace: Workspace, id: UUID, offset: TimeInterval) async throws {
        guard workspace.library.recording(id) != nil else { throw StoreError.notFound }
        let image = try await workspace.noteImages.add(data, to: id)
        guard workspace.library.edit(id, { $0.noteEntries.append(.init(offset: offset, image: image)) }) else { throw StoreError.notFound }
    }
    /// The PNG of an image of session `id`.
    func noteImageData(_ image: NoteImage, in id: UUID) async -> Data? { await workspace.noteImages.data(of: image, in: id) }
    /// Removes the entry from the notes. The file stays with the session, as earlier versions of the notes still show it.
    func removeNoteEntry(_ entryID: UUID, from id: UUID) { update(id) { $0.noteEntries.removeAll { $0.id == entryID } } }
    func beginSpeakerEdit(_ speaker: Speaker) { editingSpeakerID = speaker.id; speakerName = speaker.confirmed || speaker.proposedIdentity != nil ? speaker.label : "" }
    /// Names the voice if needed, then adds a sample of it to the person's voice print. The
    /// channel follows the voice's track. Only an explicit request from the user leads here.
    func rememberSpeaker(name: String, speakerID: UUID, personID: UUID? = nil) {
        guard !isDemoMode, let id = selectedID, !voiceEditingLocked, var item = selected,
              let speaker = item.speakers.first(where: { $0.id == speakerID }) else { return }
        let targetID = personID ?? speaker.personID
        let person: VoicePerson
        do {
            if let targetID, let target = people.first(where: { $0.id == targetID }), target.name == name {
                if target.opposed { throw EnrollmentRefusal.opposed(target) }
                person = target
                if !speaker.confirmed || speaker.personID != target.id { try item.linkSpeaker(speakerID, to: target) }
            } else {
                guard personID == nil else { return }
                person = try EnrollVoice.person(named: name, for: speaker, among: people)
                if !speaker.confirmed || speaker.label != person.name { try item.renameSpeaker(speakerID, to: person.name) }
            }
        } catch let refusal as EnrollmentRefusal {
            notifier.notify(.enrollmentRefused(refusal)); return
        } catch {
            notifier.notify(.error(error.localizedDescription)); return
        }
        if item.transcriptVersion != selected?.transcriptVersion { update(id) { $0 = item }; refreshAudioUsageIfNeeded() }
        editingSpeakerID = nil
        // Without audio the voice is only named: nothing is left to learn it from.
        if item.audioErasedAt == nil { enrollVoice(speakerID, named: person.name, as: person, in: id) }
    }
    func confirmSpeaker(personID: UUID? = nil) {
        guard selectedID != processingID, let speakerID = editingSpeakerID else { return }
        // The name of a known person links the voice to that person (a proposal is then
        // confirmed); a new name only renames.
        let typed = speakerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let person = personID.flatMap { id in people.first { $0.id == id } } ?? PeopleSearch.exact(typed, in: people)
        let name = person?.name ?? typed
        let applied = editVoices({ _ in String(localized: "Voix nommée \(name) dans toute cette session.") }) { item in
            if let person { try item.linkSpeaker(speakerID, to: person) } else { try item.renameSpeaker(speakerID, to: name) }
        }
        if applied { editingSpeakerID = nil }
    }
    func assignSpeaker(_ speakerID: UUID?, to segmentID: UUID, recordingID: UUID) {
        guard recordingID != processingID,
              var item = recordings.first(where: { $0.id == recordingID }), item.state != .recording else { return }
        do {
            let previousVersion = item.transcriptVersion
            try item.assignSpeaker(speakerID, to: segmentID)
            guard item.transcriptVersion != previousVersion else { return }
            update(recordingID) { $0 = item }
            refreshAudioUsageIfNeeded()
            notifier.notify(.info(String(localized: "Attribution corrigée pour ce passage uniquement.")))
        } catch { notifier.notify(.error(error.localizedDescription)) }
    }
    @discardableResult
    func splitSegment(_ segment: TranscriptSegment, beforeWord index: Int, recordingID: UUID) -> Bool {
        guard recordingID != processingID,
              var item = recordings.first(where: { $0.id == recordingID }), item.state != .recording else { return false }
        do {
            guard item.segments.first(where: { $0.id == segment.id }) == segment else { throw StoreError.conflict }
            try item.splitSegment(segment.id, beforeWord: index)
            update(recordingID) { $0 = item }
            notifier.notify(.info(String(localized: "Passage découpé. Vous pouvez corriger la voix de chaque partie.")))
            return true
        } catch { notifier.notify(.error(error.localizedDescription)); return false }
    }
    /// Records the event; `openLink` also opens its video link first.
    func joinMeeting(_ event: CalendarContext, openLink: Bool = true) {
        showWindow?()
        // A meeting is recorded for real: never into a simulation.
        guard !workspace.capture.isSimulated, activeCaptureID == nil, !isStarting else {
            notifier.notify(.info(String(localized: "Une capture est déjà en cours."))); return
        }
        if let existing = recordings.first(where: { $0.calendarContext?.id == event.id }) {
            select(existing); notifier.notify(.info(String(localized: "Cette réunion possède déjà une session."))); return
        }
        if openLink, let url = event.meetingURL { NSWorkspace.shared.open(url) }
        startCapture(meeting: event)
    }
    /// Pauses or resumes the active capture without ending the session.
    /// Paused time is left out of the recording timeline, so notes stay aligned with the audio.
    @discardableResult
    func toggleCapturePause() -> Task<Void, Never> {
        Task {
            if captureSession.isPaused { await captureSession.resume() } else { await captureSession.pause() }
            if captureSession.sessionID != nil { elapsed = captureSession.elapsed }
        }
    }
    // MARK: Navigation

    /// Takes the user where a notice's action points. A session deleted since is ignored.
    func navigate(to intent: NavigationIntent) {
        switch intent {
        case .session(let id, let artifact):
            guard let item = recordings.first(where: { $0.id == id }) else { return }
            select(item)
            switch artifact {
            case .notes: activeTab = .notes
            case .summary: activeTab = .summary
            case .transcript: activeTab = .transcript
            case nil: break
            }
        case .languageChoice(let id): chooseLanguage(for: id)
        case .summarySettings: settingsCategory = .summary; showSettings = true
        }
    }

    // MARK: Capture

    /// Opens the setup screen, or the running capture if there is one.
    func requestNewSession() {
        if let active = activeCapture { select(active); showWindow?(); return }
        showSettings = false; stopPlayback(); selectedID = nil
        newSessionTitle = ""; newSessionLanguage = SpeechLanguage.automatic
        newSessionMicrophone = captureSession.preferredMicrophone(in: workspace.capture.microphones.current)
        showNewSession = true
        refreshSpeechLanguages(); showWindow?()
    }
    /// Starts recording. A calendar meeting provides its title and preselects the meeting kind; otherwise
    /// the setup screen does, and an empty name falls back to the kind and time.
    @discardableResult
    func startCapture(meeting: CalendarContext? = nil, kind: SessionKind? = nil, title: String? = nil, language: String? = nil,
                      microphone: String? = nil, consentAnnouncedAt: Date? = nil, reveal: Bool = true) -> Task<Void, Never> {
        guard activeCaptureID == nil, !isStarting else { if reveal { showWindow?() }; return Task {} }
        // Without the setup screen (shortcut, calendar), the session records the remembered microphone, if present.
        let request = CaptureRequest(kind: kind, title: title, meeting: meeting, language: language, microphone: microphone,
                                     consentAnnouncedAt: consentAnnouncedAt)
        showSettings = false; showNewSession = false
        stopPlayback(); isStarting = true
        let workspace = workspace
        return Task {
            defer { isStarting = captureSession.isStarting }
            do {
                // The root chose the capture: Core Audio for the installed app's own data only.
                let capture = try workspace.capture.make()
                guard try await captureSession.start(request, with: capture, in: workspace.library) != nil else { return }
                if reveal { showWindow?() }
            } catch { notifier.notify(.error(error.localizedDescription)); if !reveal { showWindow?() } }
        }
    }
    /// Ends the capture. `reveal` brings the window forward on the notes; the shortcut, used from
    /// another application, leaves it where it is.
    @discardableResult
    func stopCapture(reveal: Bool = true) -> Task<Void, Never> {
        Task {
            if await captureSession.stop() != nil, reveal { showWindow?() }
        }
    }
    /// Why recording cannot resume in `item` now, nil when it can. The rule is `SessionResume`'s;
    /// this model gives it the capture's state and the work on the session.
    func resumeRefusal(for item: Recording) -> ResumeRefusal? {
        if workspace.capture.isSimulated { return .example }
        return SessionResume.refusal(for: item, now: Date(), captureIdle: activeCaptureID == nil && !isStarting, jobs: work.jobs(for: item.id))
    }
    /// Resumes recording in `item`, after a confirmation when it has a transcript: the transcript is
    /// made again from the whole session, so its corrections are lost.
    func requestResume(_ item: Recording) {
        if let refusal = resumeRefusal(for: item) { notifier.notify(.info(refusal.localizedDescription)); return }
        if item.segments.isEmpty && item.trimExpiresAt == nil { resumeRecording(item.id) } else { resumeCandidate = item }
    }
    @discardableResult
    func resumeConfirmed() -> Task<Void, Never> {
        guard let item = resumeCandidate else { return Task {} }
        resumeCandidate = nil
        return resumeRecording(item.id)
    }
    /// Recording continues in a session that ended, through the same capture as a new session.
    /// The session's transcription, running or waiting, is cancelled: it is requested again at the end.
    @discardableResult
    func resumeRecording(_ id: UUID, reveal: Bool = true) -> Task<Void, Never> {
        guard activeCaptureID == nil, !isStarting else { if reveal { showWindow?() }; return Task {} }
        showSettings = false; showNewSession = false
        stopPlayback(); isStarting = true
        let workspace = workspace
        return Task {
            defer { isStarting = captureSession.isStarting }
            // In the request order, so no job on the session can be requested between the check and the start.
            let started = await enqueued { [weak self] in await self?.continueRecording(id, in: workspace) ?? false }
            if started, reveal { showWindow?() }
        }
    }
    private func continueRecording(_ id: UUID, in workspace: Workspace) async -> Bool {
        guard let item = workspace.library.recording(id) else { notifier.notify(.refusal(.sessionNotFound)); return false }
        let jobs = await coordinator.snapshot.jobs(for: id)
        let refusal = workspace.capture.isSimulated ? .example
            : SessionResume.refusal(for: item, now: Date(), captureIdle: captureSession.phase == .idle, jobs: jobs)
        if let refusal { notifier.notify(.info(refusal.localizedDescription)); return false }
        do {
            // The root chose the capture: Core Audio for the installed app's own data only.
            let capture = try workspace.capture.make()
            guard try await captureSession.continueRecording(id, with: capture, in: workspace.library) else { return false }
        } catch { notifier.notify(.error(error.localizedDescription)); return false }
        if item.trimExpiresAt != nil { scheduleTrimMaintenance() }
        // Only once recording runs: a capture that cannot start leaves the session and its
        // transcription as they were. The session is recording now, so a run that ends meanwhile
        // is not applied, and its cancellation stays silent (`runTranscription`).
        if await coordinator.snapshot.jobs(for: id).contains(.transcription(session: id)) {
            transcriptionsCancelledByResume.insert(id)
            await coordinator.cancel(.transcription(session: id))
            show(await coordinator.snapshot)
        }
        return true
    }
    private func followSetupMicrophones() {
        setupMicrophoneChanges = workspace.capture.microphones.changes.sink { [weak self] list in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setupMicrophones = list
                // A chosen microphone that was unplugged falls back to the default input; without
                // a choice, the session's preferred one shows as soon as it is listed.
                if list.device(self.newSessionMicrophone) == nil { self.newSessionMicrophone = self.captureSession.preferredMicrophone(in: list) }
            }
        }
    }
    /// The main window shows the running capture (RootView), where a microphone offer is answered.
    var showsCaptureScreen: Bool { !showSettings && !showNewSession && activeCaptureID != nil && selectedID == activeCaptureID }
    /// The microphone the setup screen shows as selected: the one chosen, else the default input.
    var setupMicrophone: String? { newSessionMicrophone ?? setupMicrophones.defaultInput }
    /// Records another microphone from now on; remembered for the next sessions.
    func chooseMicrophone(_ uid: String) { Task { await captureSession.chooseMicrophone(uid) } }
    func acceptMicrophoneOffer() { Task { await captureSession.acceptOffer() } }
    func declineMicrophoneOffer() { captureSession.declineOffer() }
    /// « Pas encore »: the capture goes on, and the time without speech is counted again.
    func keepRecording() { captureSession.keepRecording() }
    /// The Mac is going to sleep: the session ends with what was recorded.
    func systemWillSleep() { Task { await captureSession.systemWillSleep() } }
    /// Mirrors the capture's phase in the published state the views read.
    private func showCapture(_ phase: CapturePhase) {
        // A resumed session's clock starts at its recorded time.
        if shownCapturePhase == .starting, case .recording(let id) = phase { selectedID = id; elapsed = captureSession.elapsed }
        switch phase {
        case .idle, .starting, .stopping:
            windowNoteTask?.cancel()
            windowNoteTask = nil
            windowNoteStatus = .idle
        case .recording, .paused: break
        }
        shownCapturePhase = phase
        activeCaptureID = phase.sessionID
        isCapturePaused = if case .paused = phase { true } else { false }
        if phase == .starting { isStarting = true }
        if phase.sessionID == nil { captureClock?.invalidate(); captureClock = nil }
        else if captureClock == nil { captureClock = repeating { [weak self] in self?.tickCapture() } }
    }
    /// Shows the notes of the session that just ended. A capture that ended on its own (sleep, a
    /// fault) or failed to seal brings the window forward; one the user stopped is revealed by
    /// `stopCapture(reveal:)`.
    private func showCaptureEnd(_ ending: CaptureEnding) {
        selectedID = ending.sessionID; activeTab = .notes
        refreshAudioUsageIfNeeded()
        switch ending.cause {
        case .inactivity(let silence): inactivityAlerts.stopped(InactivityText.stopped(after: silence))
        case .conversationEnded(let app): inactivityAlerts.stopped(InactivityText.stopped(callIn: app))
        default: break
        }
        if ending.cause != .requested || ending.finalizationError != nil { showWindow?() }
    }
    // MARK: Heavy work

    /// Stops the running transcription, installation or voice job, and drops waiting transcriptions.
    func cancelProcessing() { enqueue { [coordinator] in await coordinator.cancel { $0.kind != .summary } } }
    /// Stops or drops this session's transcription.
    /// The session left is no longer followed under its player: a ready transcript or a
    /// cancellation was seen. A failure stays until the transcription runs again.
    private func leaveFreshTranscript() {
        guard let id = selectedID else { return }
        freshTranscripts.remove(id)
        if case .cancelled? = transcriptionStops[id] { transcriptionStops[id] = nil }
    }
    /// Snapshots only: shows a run's step, a stop or a fresh transcript, with nothing running.
    func showPostRecording(_ id: UUID, progress: TranscriptionProgress? = nil, stop: PostRecordingGuide.Transcription? = nil, fresh: Bool = false) {
        transcriptionProgress[id] = progress; transcriptionStops[id] = stop
        if fresh { freshTranscripts.insert(id) }
    }
    /// Stops following a ready transcript under the player.
    func dismissPostRecordingGuide(_ id: UUID) { freshTranscripts.remove(id) }
    /// The guide under the player once a recording ends, nil when there is nothing to follow.
    func postRecordingGuide(for item: Recording) -> PostRecordingGuide? {
        PostRecordingGuide(recording: item, transcription: transcriptionActivity(of: item.id), summary: summaryActivity(of: item.id),
                           fresh: freshTranscripts.contains(item.id), separatesVoices: diarizationEnabled, voiceWork: voiceWork(of: item.id))
    }
    /// The voice work running on a session now: the voices being memorized, or a recognition.
    func voiceWork(of id: UUID) -> PostRecordingGuide.VoiceWork? {
        guard let running = work.running, running.sessionID == id else { return nil }
        switch running {
        case .voice: return .recognizing
        case .enrollment(_, let person):
            let waiting = work.queued.filter { if case .enrollment(id, _) = $0 { true } else { false } }.count
            let count = 1 + waiting
            return .memorizing(person: count == 1 ? people.first { $0.id == person }?.name : nil, count: count)
        default: return nil
        }
    }
    private func transcriptionActivity(of id: UUID) -> PostRecordingGuide.Transcription {
        let job = WorkJob.transcription(session: id)
        if work.isRunning(job) { return .running(transcriptionProgress[id]) }
        if work.isQueued(job) {
            // The session processed first: the running job's, or the first waiting before this one.
            let first = work.running?.sessionID ?? work.queued.prefix { $0 != job }.first?.sessionID
            return .queued(behind: first.flatMap { first in recordings.first { $0.id == first }?.title }, sessionID: first)
        }
        return transcriptionStops[id] ?? .idle
    }
    private func summaryActivity(of id: UUID) -> PostRecordingGuide.Summary {
        if summaryID == id { return .running }
        if work.isQueued(.summary(session: id)) { return .queued }
        let summarizer = summarizer
        guard summarizer.refusal == nil, summarizer.availability.canRequest else { return .unavailable }
        return summarySettings.automatic ? .automatic : .onRequest
    }
    /// The mark of a session in the sidebar: what runs, waits or is left to do on it.
    func sessionMark(for item: Recording) -> SessionMark? {
        switch transcriptionActivity(of: item.id) {
        case .running(let progress): return .working(progress?.step == .transcription ? progress?.fraction : nil)
        case .queued: return .waiting
        case .failed: return .failed
        case .cancelled, .idle: break
        }
        if item.transcriptState == .failed { return .failed }
        if summaryID == item.id || voiceWork(of: item.id) != nil { return .working(nil) }
        if work.isQueued(.summary(session: item.id)) { return .waiting }
        let pending = item.voiceOverview.filter { $0.state == .unidentified || $0.state == .proposed }.count
        return item.transcriptState == .ready && pending > 0 && !item.isDemo ? .voicesToName(pending) : nil
    }
    func cancelTranscription(_ id: UUID) {
        // Said at once; a running job confirms it as it stops (`runTranscription`).
        transcriptionStops[id] = .cancelled(at: transcriptionProgress[id]?.step)
        enqueue { [coordinator] in await coordinator.cancel(.transcription(session: id)) }
    }
    /// Returns once every request made so far reached the coordinator; work may still run.
    func requestsDecided() async {
        while true {
            let chain = requestChain
            await chain?.value
            if requestChain == chain || Task.isCancelled { break }
        }
    }
    /// Returns once every request made so far is decided and no work runs or waits.
    func idle() async {
        while true {
            let chain = requestChain
            await chain?.value
            await coordinator.idle()
            if requestChain == chain || Task.isCancelled { break }
        }
        show(await coordinator.snapshot)
    }
    private func show(_ snapshot: WorkSnapshot) {
        if snapshot.revision > work.revision { work = snapshot }
    }
    private func updateBusy() {
        let busy = activeCaptureID != nil || workBusy
        if busy != isBusy { isBusy = busy }
    }
    /// Runs a trigger's request after the ones made before it and returns its result.
    func enqueued<T: Sendable>(_ body: @escaping @MainActor () async -> T) async -> T {
        await withCheckedContinuation { continuation in
            enqueue { continuation.resume(returning: await body()) }
        }
    }
    /// Runs a trigger's request after the ones made before it.
    func enqueue(_ body: @escaping @MainActor () async -> Void) {
        let previous = requestChain
        pendingRequests += 1
        requestChain = Task {
            await previous?.value
            await body()
            pendingRequests -= 1
        }
    }
    /// Hands a job to the coordinator. Every job runs or waits its turn; the user hears why a job
    /// they asked for waits, or why it was refused. `automatic` requests stay silent: nobody asked
    /// for them, and the controls they would have used already show their state.
    @discardableResult
    private func request(_ job: WorkJob, automatic: Bool = false, _ run: @escaping @MainActor @Sendable () async -> Void) async -> WorkDecision {
        let decision = await coordinator.request(job) { await run() }
        show(await coordinator.snapshot)
        guard !automatic else { return decision }
        switch decision {
        case .refused(let refusal): notifier.notify(.refusal(refusal))
        // A transcription shows its wait in the session itself.
        // Background work steps aside at once: the job is not said to wait for it.
        case .queued(let busy) where job.kind != .transcription && !busy.job.isBackground: notifier.notify(.queued(behind: busy))
        case .queued, .accepted: break
        }
        return decision
    }
    /// A request the session or the service cannot serve, said to the user.
    private func refuse(_ refusal: WorkRefusal) -> WorkDecision {
        notifier.notify(.refusal(refusal))
        return .refused(refusal)
    }

    func installSpeechModel(_ locale: String, then completion: (@MainActor @Sendable () -> Void)? = nil) {
        enqueue { [weak self] in await self?.requestSpeechModel(locale, then: completion) }
    }
    /// Installs a language. `completion` runs after a successful install; the work it requests
    /// waits for the install to end.
    @discardableResult
    func requestSpeechModel(_ locale: String, then completion: (@MainActor @Sendable () -> Void)? = nil) async -> WorkDecision {
        let speechModels = speechModels
        if let refusal = speechModels.refusal { return refuse(refusal) }
        return await request(.speechModel(locale: locale)) { [weak self] in
            guard let self else { return }
            do {
                try await speechModels.install(locale: locale)
                notifier.notify(.info(String(localized: "Langue installée : \(SpeechLanguage.displayName(locale)). La transcription reste locale.")))
                completion?()
            } catch { notifier.notify(.error(error.localizedDescription)) }
            refreshSpeechLanguages()
        }
    }
    func installDiarizer() { enqueue { [weak self] in await self?.requestDiarizer() } }
    @discardableResult
    func requestDiarizer() async -> WorkDecision {
        let speechModels = speechModels
        if let refusal = speechModels.refusal { return refuse(refusal) }
        return await request(.diarizer) { [weak self] in
            guard let self else { return }
            do {
                try await speechModels.installDiarizer()
                diarizerReady = await speechModels.diarizerReady()
                diarizationEnabled = true
                notifier.notify(.info(String(localized: "Séparation des voix activée pour les prochains traitements.")))
            } catch { notifier.notify(.error(String(localized: "Installation des voix : \(error.localizedDescription)"))) }
        }
    }
    /// `language` replaces the session's language for this run and becomes its new choice.
    func transcribe(_ id: UUID, language: String? = nil) {
        enqueue { [weak self] in await self?.requestTranscription(id, language: language) }
    }
    /// Starts the transcription, or queues it behind the work in progress.
    @discardableResult
    func requestTranscription(_ id: UUID, language: String? = nil) async -> WorkDecision {
        let workspace = workspace
        if let refusal = workspace.transcription.refusal { return refuse(refusal) }
        guard let item = workspace.library.recording(id), item.state != .recording, item.hasAudio else { return refuse(.noAudio) }
        return await request(.transcription(session: id)) { [weak self] in await self?.runTranscription(id, language: language, in: workspace) }
    }
    /// The session is read when its turn comes: edits made while it waited are kept.
    private func runTranscription(_ id: UUID, language: String?, in workspace: Workspace) async {
        let library = workspace.library
        guard let item = library.recording(id), item.state != .recording, item.hasAudio else { return }
        let originalVersion = item.transcriptVersion, originalState = item.transcriptState
        // A run that starts is not the one a resume cancelled: that one ended before it.
        transcriptionsCancelledByResume.remove(id)
        transcriptionStops[id] = nil; freshTranscripts.remove(id)
        defer { transcriptionProgress[id] = nil }
        library.edit(id) { $0.transcriptState = .pending }
        do {
            await library.flush()
            guard !library.hasUnsavedChanges else { throw PipelineFailure(message: String(localized: "Sauvegardez les modifications avant de transcrire.")) }
            // The languages the transcribing process can use, or the last ones read.
            let locales = (try? await workspace.speechModels.locales()) ?? SpeechLocales(installed: installedSpeechLocales, supported: supportedSpeechLocales)
            showSpeechLocales(locales)
            let ranges: [Range<Double>?] = item.missingTranscriptRanges?.map(Optional.some) ?? [nil]
            for range in ranges {
                var part = item
                if let range {
                    guard let audio = workspace.audio else { throw TranscriptionError.invalidAudio }
                    part.audioChunks = try await RecordingTrim.prepareMissingAudio(range, recording: item, audio: audio)
                    part.boundaries = nil
                }
                defer {
                    if range != nil, let audio = workspace.audio { RecordingTrim.removeTemporaryAudio(part.audioChunks, original: item, audio: audio) }
                }
                let version = range == nil ? originalVersion : library.recording(id)?.transcriptVersion ?? originalVersion
                let request = TranscriptionRequest(session: part, language: language, diarize: diarizationEnabled, locales: locales)
                let result = try await workspace.transcription.transcribe(request) { step in
                    Task { @MainActor [weak self] in
                        // A report read after the run ended is dropped.
                        guard let self, self.processingID == id, self.transcriptionProgress[id] != step else { return }
                        self.transcriptionProgress[id] = step
                    }
                }
                // People as they are now: someone erased or opposed during the transcription is not proposed.
                let everyone = (try? await workspace.store?.people()) ?? people
                do {
                    try await library.apply(id, ifStillAt: version) { latest in
                        if let range {
                            try latest.applyRecoveredTranscription(result, in: range, part: part, originalChunks: item.audioChunks)
                        } else { try latest.applyTranscription(result) }
                        latest.resolveProposals(among: everyone)
                        if let language { latest.speechLanguage = language }
                    }
                } catch is StaleResult { throw TranscriptionError.staleResult }
                catch is UnsavedResult { return } // The transcript stays pending; the save failure is shown.
                // A cancellation asked too late to stop the run is overtaken by its result.
                if let warning = result.identityWarning { notifier.notify(.info(String(localized: "Transcript disponible.") + " " + warning)) }
                if let detections = result.languageDetection { reportLanguageFindings(detections, id: id) }
                guard library.recording(id)?.missingTranscriptRanges == nil else { continue }
                transcriptionStops[id] = nil; freshTranscripts.insert(id)
                // The session shown says it under its player; a toast tells the user who is elsewhere.
                if selectedID != id || showSettings { notifier.notify(.info(result.segments.isEmpty ? String(localized: "Traitement terminé : aucune parole reconnue.") : (result.diarizationEngine == nil ? String(localized: "Transcript disponible. Les voix ne sont pas séparées.") : String(localized: "Transcript disponible. Les voix détectées peuvent être nommées dans cette session.")))) }

            }
        } catch {
            // Cancelled because recording resumed: the transcript stays as it was, and the whole
            // session is transcribed again once the capture stops.
            if transcriptionsCancelledByResume.remove(id) != nil || library.recording(id)?.state == .recording {
                library.edit(id) { $0.transcriptState = originalState }
                await library.flush(); return
            }
            library.edit(id) { $0.transcriptState = .failed }
            let step = transcriptionProgress[id]?.step
            if Task.isCancelled || error is CancellationError {
                // The user cancelled: the page says so, with the way to start again.
                transcriptionStops[id] = .cancelled(at: step)
            } else {
                transcriptionStops[id] = .failed(at: step, detail: error.localizedDescription)
                if selectedID != id || showSettings {
                    notifier.notify(.error(String(localized: "Transcription : \(error.localizedDescription)"),
                                           actions: [.perform(String(localized: "Réessayer")) { [weak self] in self?.transcribe(id, language: language) }]))
                }
            }
            await library.flush()
        }
    }
    /// A 200 ms timer on the main run loop. Common modes keep it running while the user scrolls or drags.
    private func repeating(_ tick: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in Task { @MainActor in tick() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
    /// The session clock counts recorded time; the capture reports levels and faults itself.
    private func tickCapture() {
        if captureSession.sessionID != nil { elapsed = captureSession.elapsed }
    }
    private func tickPlayback() {
        guard isPlaying else { return }
        playbackTime = player.position
        if var evidence = playback.evidence, let relative = player.playlistEntryIndex {
            let next = min(evidence.playlist.entries.count - 1, evidence.startIndex + relative)
            if next != evidence.currentIndex {
                evidence.currentIndex = next
                playback.evidence = evidence
            }
        }
        if player.finished || playbackTime >= (selected?.duration ?? 0) { stopPlayback() }
        updatePlaybackFocus()
    }
    /// Starts the playhead clock; `stopPlayback()` stops it.
    func startPlaybackClock() {
        if playbackClock == nil { playbackClock = repeating { [weak self] in self?.tickPlayback() } }
    }
    func isTrackAudible(_ source: AudioSource) -> Bool {
        playback.consentID != nil || !mutedTracks.contains(source)
    }
    func toggleMute(_ source: AudioSource) {
        if !mutedTracks.insert(source).inserted { mutedTracks.remove(source) }
        applyTrackMix()
    }
    private func applyTrackMix() {
        for source in [AudioSource.mic, .system] { player.setAudible(source, isTrackAudible(source)) }
    }
    func togglePlayback() {
        if playback.consentID != nil { play(at: player.position); return }
        if isPlaying { playbackTime = player.position; stopPlayback(); return }
        play(at: playbackTime >= (selected?.duration ?? 0) ? 0 : playbackTime)
    }
    func seekPlayback(to time: Double) {
        let resume = isPlaying && playback.consentID == nil
        stopPlayback(); playbackTime = min(max(0, time), selected?.duration ?? 0)
        if resume { play(at: playbackTime) } else { updatePlaybackFocus() }
    }
    /// One appearance per session, tracked locally alongside other UI preferences.
    func markConsentStampSeen(_ id: UUID) -> Bool {
        let stored = workspace.settings.value(.seenConsentStamps)
        guard !stored.contains(id.uuidString) else { return false }
        workspace.settings.set(stored + [id.uuidString], for: .seenConsentStamps)
        return true
    }
    func toggleRecordingConsentPlayback() {
        guard let item = selected else { return }
        if playback.consentID == item.id { playbackTime = player.position; stopPlayback(); return }
        guard let excerpt = item.recordingConsentExcerpt, item.hasRecordingConsentAudio else { return }
        play(at: excerpt.lowerBound, endingAt: excerpt.upperBound)
        if isPlaying { playback.consentID = item.id }
    }
    func play(at time: Double, endingAt: Double? = nil) {
        guard let item = selected, let audio, item.hasAudio else {
            notifier.notify(.info(String(localized: "Aucun fichier audio disponible pour cette session."))); return
        }
        stopPlayback()
        do {
            playbackTime = min(max(0, time), item.duration)
            try player.start(chunks: item.audioChunks, audio: audio, at: playbackTime, duration: endingAt ?? item.duration)
            if endingAt == nil { applyTrackMix() }
            isPlaying = true; playback.generation += 1; updatePlaybackFocus(); startPlaybackClock()
            refreshAudioUsageIfNeeded()
        } catch { notifier.notify(.error(String(localized: "Lecture impossible : \(error.localizedDescription)"))) }
    }
    static let evidenceMergeGap: Double = 1.0
    static let evidenceTrailingPadding: Double = 0.4
    static let evidencePauseGap: Double = 0.35

    /// Builds the merged playback playlist for a summary element's cited passages.
    static func evidencePlaylist(for segments: [TranscriptSegment], duration: Double) -> VoicePlaylist {
        VoicePlaylist(
            spans: segments.map { VoiceSpan(start: $0.start, end: $0.end) },
            gap: evidencePauseGap,
            mergeWithin: evidenceMergeGap,
            trailingPadding: evidenceTrailingPadding,
            maxEnd: duration > 0 ? duration : nil
        )
    }

    /// Plays the cited passages of a summary element across both tracks. A second click stops.
    func toggleEvidencePlayback(key: String, segments: [TranscriptSegment]) {
        if playback.evidence?.key == key, playback.evidence?.recordingID == selected?.id {
            playbackTime = player.position
            stopPlayback()
            return
        }
        guard let item = selected, let audio, item.hasAudio else {
            notifier.notify(.info(String(localized: "Aucun fichier audio disponible pour cette session."))); return
        }
        let playlist = Self.evidencePlaylist(for: segments, duration: item.duration)
        guard !playlist.entries.isEmpty else { return }
        startEvidencePlayback(key: key, recording: item, playlist: playlist, startingAt: 0, audio: audio)
    }

    /// Jumps to a specific passage of the currently playing evidence sequence and continues from there.
    func jumpToEvidencePassage(at index: Int) {
        guard let active = playback.evidence,
              let item = selected, item.id == active.recordingID,
              let audio, item.hasAudio,
              active.playlist.entries.indices.contains(index) else { return }
        startEvidencePlayback(key: active.key, recording: item, playlist: active.playlist, startingAt: index, audio: audio)
    }

    /// Shows or clears the waveform hover preview for a summary element's cited passages.
    func setEvidencePreview(key: String, recording: Recording, segments: [TranscriptSegment], active: Bool) {
        if active {
            let playlist = Self.evidencePlaylist(for: segments, duration: recording.duration)
            guard !playlist.entries.isEmpty else { return }
            playback.evidencePreview = EvidencePreview(key: key, recordingID: recording.id, spans: playlist.entries.map { VoiceSpan(start: $0.from, end: $0.to) })
        } else if playback.evidencePreview?.key == key {
            playback.evidencePreview = nil
        }
    }

    func clearEvidencePreview() {
        playback.evidencePreview = nil
    }

    private func startEvidencePlayback(key: String, recording item: Recording, playlist: VoicePlaylist, startingAt index: Int, audio: any AudioLocator) {
        let remaining = playlist.sliced(from: index)
        guard !remaining.entries.isEmpty else { return }
        stopPlayback()
        do {
            try player.start(playlist: remaining, sources: [.mic, .system], chunks: item.audioChunks, audio: audio)
            applyTrackMix()
            playbackTime = player.position
            isPlaying = true
            playback.evidence = EvidencePlayback(key: key, recordingID: item.id, playlist: playlist, startIndex: index, currentIndex: index)
            playback.generation += 1
            updatePlaybackFocus()
            startPlaybackClock()
            refreshAudioUsageIfNeeded()
        } catch {
            notifier.notify(.error(String(localized: "Lecture impossible : \(error.localizedDescription)")))
        }
    }

    func stopPlayback() {
        let wasPlaying = isPlaying
        player.stop(); isPlaying = false; playback.voiceID = nil; playback.consentID = nil; playback.evidence = nil
        playbackClock?.invalidate(); playbackClock = nil
        // Playback holds back a session's audio: the retained list says so only while it plays.
        if wasPlaying { refreshAudioUsageIfNeeded() }
    }
    func useOfflinePlaybackForTesting() {
        player.preferOffline = true
    }
    func loadWaveforms(for item: Recording) async {
        waveformError = nil
        guard let audio else { waveformLoading = false; return }
        trackEnvelopes = [:]
        guard !item.audioChunks.isEmpty else { waveformLoading = false; return }
        if item.audioErasedAt != nil {
            let envelopes = await waveformReader.cached(chunks: item.audioChunks, audio: audio)
            guard !Task.isCancelled, selectedID == item.id else { return }
            trackEnvelopes = envelopes; waveformLoading = false; return
        }
        waveformLoading = true
        do {
            let envelopes = try await waveformReader.read(chunks: item.audioChunks, audio: audio, duration: item.duration)
            guard !Task.isCancelled, selectedID == item.id else { return }
            trackEnvelopes = envelopes; waveformLoading = false
        } catch {
            guard !Task.isCancelled, selectedID == item.id else { return }
            waveformLoading = false; waveformError = String(localized: "Formes d’onde indisponibles")
        }
    }
    // MARK: Voice memory

    /// The voice memory use cases, or why they cannot run: the examples, then a missing store.
    private func voiceRequests() -> Result<(VoiceRequests, SessionLibrary), WorkRefusal> {
        let workspace = workspace
        if let refusal = workspace.voiceMemory.refusal { return .failure(refusal) }
        guard let store = workspace.store else { return .failure(.storeUnavailable) }
        return .success((VoiceRequests(people: store, memory: workspace.voiceMemory), workspace.library))
    }
    /// Requests a voice memory job and reports its failure.
    private func runVoiceRequest(_ job: WorkJob, _ body: @escaping @MainActor @Sendable (VoiceRequests, SessionLibrary) async throws -> VoiceResult) {
        enqueue { [weak self] in await self?.requestVoice(job, body) }
    }
    /// The voice memory adapter refuses first (the examples), then a missing store; otherwise the
    /// job runs or waits its turn. Its typed result becomes the notice. A job reads the session
    /// when it starts, so a request that waited sees the edits made meanwhile.
    @discardableResult
    private func requestVoice(_ job: WorkJob, _ body: @escaping @MainActor @Sendable (VoiceRequests, SessionLibrary) async throws -> VoiceResult) async -> WorkDecision {
        let (requests, library): (VoiceRequests, SessionLibrary)
        switch voiceRequests() {
        case .failure(let refusal): return refuse(refusal)
        case .success(let ready): (requests, library) = ready
        }
        if let session = job.sessionID, library.recording(session)?.state == .recording { return refuse(.unavailable(StoreError.capturing.localizedDescription)) }
        return await request(job) { [weak self] in await self?.perform(body, requests: requests, library: library) }
    }
    private func perform(_ body: @MainActor @Sendable (VoiceRequests, SessionLibrary) async throws -> VoiceResult, requests: VoiceRequests, library: SessionLibrary) async {
        do { show(try await body(requests, library)) }
        catch let refusal as EnrollmentRefusal { notifier.notify(.enrollmentRefused(refusal)); await reloadPeople(requests) }
        catch is CancellationError {}
        catch {
            notifier.notify(.error(String(localized: "Identité vocale : \(error.localizedDescription)")))
            // A request can fail after changing someone, as an opposition whose erasure failed.
            await reloadPeople(requests)
        }
    }
    private func reloadPeople(_ requests: VoiceRequests) async {
        if let people = try? await requests.people.people() { self.people = people }
    }
    private func show(_ result: VoiceResult) {
        people = result.people
        switch result.contributions {
        case .read(let personID, let sources)?: voiceContributions[personID] = sources
        case .cleared(let personID)?:
            voiceContributions[personID] = nil
            for item in recordings where item.speakers.contains(where: { $0.personID == personID && $0.memorized }) { update(item.id) { $0.forgetMemorized(personID: personID) } }
        case .withdrawn(let personID, let source)?:
            voiceContributions[personID]?.removeAll { $0.recordingID == source }
            if let source, recordings.contains(where: { $0.id == source }) { update(source) { $0.forgetMemorized(personID: personID) } }
        case nil: break
        }
        if let notice = UserNotice.voice(result.outcome) { notifier.notify(notice) }
    }
    /// Memorizes a voice of a session under `name`. The job waits its turn if other work runs, and
    /// reads the voice again when it starts.
    private func enrollVoice(_ speakerID: UUID, named name: String, as person: VoicePerson, in session: UUID) {
        let knownID = people.contains { $0.id == person.id } ? person.id : nil
        runVoiceRequest(.enrollment(session: session, person: person.id)) { requests, library in
            try await requests.enroll(named: name, speakerID: speakerID, session: session, library: library, matching: knownID)
        }
    }
    /// Proposes a known person for the unconfirmed voices of the selected session.
    func identifyVoices() {
        guard let id = selected?.id else { return }
        enqueue { [weak self] in await self?.requestIdentification(of: id) }
    }
    /// Proposes a known person for the session's unconfirmed voices, as they are when the job starts.
    @discardableResult
    func requestIdentification(of id: UUID) async -> WorkDecision {
        guard recordings.contains(where: { $0.id == id }) else { return refuse(.sessionNotFound) }
        return await requestVoice(.voice(session: id)) { requests, library in try await requests.identify(session: id, library: library) }
    }
    /// The voice jobs of a session that wait their turn.
    func queuedVoiceWork(of session: UUID) -> [WorkJob] { work.queued.filter { $0.kind == .voice && $0.sessionID == session } }
    /// Drops the voice jobs of a session that wait their turn; a running one goes on.
    func cancelQueuedVoiceWork(of session: UUID) {
        enqueue { [weak self, coordinator] in
            await coordinator.dropQueued { $0.kind == .voice && $0.sessionID == session }
            self?.show(await coordinator.snapshot)
        }
    }
    /// Reads what each session added to a person's voice print. A quick read: it waits for no job.
    func loadVoiceSources(of personID: UUID) {
        guard case .success(let (requests, library)) = voiceRequests() else { return }
        Task { [weak self] in await self?.perform({ requests, _ in try await requests.sources(of: personID) }, requests: requests, library: library) }
    }
    /// Erases a person's voice print. The name stays in sessions; the voice can be memorized again.
    func forgetVoice(of person: VoicePerson) {
        changeVoicePrint(of: person, .forget) { requests, _ in try await requests.forget(person) }
    }
    /// Records the person's opposition, then erases their voice print. Also retries an erasure
    /// that failed after an opposition.
    func opposeVoice(of person: VoicePerson) {
        changeVoicePrint(of: person, .oppose) { requests, _ in try await requests.oppose(person) }
    }
    /// Withdraws what one session added to a person's voice print.
    func withdrawVoiceSource(_ recordingID: UUID?, of person: VoicePerson) {
        changeVoicePrint(of: person, .withdraw(session: recordingID)) { requests, _ in try await requests.withdraw(recordingID, of: person) }
    }
    /// Ends an opposition. Any sample left by an interrupted erasure goes first, so recognition
    /// resumes only after a new enrollment.
    func liftOpposition(_ person: VoicePerson) {
        changeVoicePrint(of: person, .liftOpposition) { requests, _ in try await requests.liftOpposition(person) }
    }
    /// A voice print change runs on its own lane, beside a transcription, as soon as no voice job
    /// runs. The enrollments it overrides are cancelled first: erasing or opposing drops every
    /// enrollment of the person still to come, withdrawing a session drops the one of that session.
    private func changeVoicePrint(of person: VoicePerson, _ change: VoicePrintChange, _ body: @escaping @MainActor @Sendable (VoiceRequests, SessionLibrary) async throws -> VoiceResult) {
        enqueue { [weak self, coordinator] in
            let overridden: @Sendable (WorkJob) -> Bool = { job in
                guard case .enrollment(let session, let personID) = job, personID == person.id else { return false }
                switch change {
                case .forget, .oppose: return true
                case .withdraw(let source): return source == session
                case .liftOpposition: return false
                }
            }
            if !(await coordinator.cancel(where: overridden)).isEmpty { self?.notifier.notify(.enrollmentCancelled(name: person.name)) }
            await self?.requestVoice(.voicePrint(person: person.id, change: change), body)
        }
    }
    func chooseSummaryAgentDirectory() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.prompt = String(localized: "Utiliser ce dossier"); panel.message = String(localized: "L’agent démarre dans ce dossier et y trouve son contexte (instructions, mémoire, notes).")
        if panel.runModal() == .OK, let url = panel.url {
            summarySettings.agentDirectory = (url.path as NSString).abbreviatingWithTildeInPath; summarySettings.save()
        }
    }
    func cancelSummary() { enqueue { [coordinator] in await coordinator.cancel { $0.kind == .summary } } }
    func cancelSummary(of id: UUID) { enqueue { [coordinator] in await coordinator.cancel(.summary(session: id)) } }
    /// The summarizer for the current settings, from the workspace: it owns whether a summary can
    /// run and why not. Only the installed app's reads keys from the keychain.
    var summarizer: any Summarizer { workspace.summarizer(summarySettings.configuration) }
    /// The summarizer's own conditions, then whether other work keeps it waiting.
    var summaryAvailability: SummaryAvailability { summarizer.availability.combined(with: work.availability) }
    /// Where the configured summarizer writes its draft and what leaves the Mac, as the summary tab shows it.
    var summaryDisclosure: SummaryDisclosure { summarizer.disclosure }
    /// Opens the session's summary and runs it again.
    func retrySummary(_ id: UUID) {
        guard recordings.contains(where: { $0.id == id }) else { return }
        navigate(to: .session(id, .summary)); generateSummary()
    }
    /// Asks for the summary of `recordingID`, or of the open session when nil. A session context
    /// menu summarizes a session without opening it.
    func generateSummary(_ recordingID: UUID? = nil) {
        guard let id = recordingID ?? selected?.id else { return }
        enqueue { [weak self] in await self?.requestSummary(id) }
    }
    /// Asks for a summary. An `automatic` request comes from `AutomaticSummaryTrigger`: it waits
    /// behind other work, and a refusal (summary turned off, provider not configured) says nothing,
    /// since the summary tab already explains why under its Generate button.
    @discardableResult
    func requestSummary(_ recordingID: UUID, automatic: Bool = false) async -> WorkDecision {
        let summarizer = summarizer, library = sessionLibrary
        // An automatic request is refused silently: nobody asked for it.
        if let refusal = summarizer.refusal { return automatic ? .refused(refusal) : refuse(refusal) }
        guard store != nil, let item = library.recording(recordingID) else { return automatic ? .refused(.sessionNotFound) : refuse(.sessionNotFound) }
        // Recording resumed: the transcript is made again at the end.
        if item.state == .recording {
            let refusal = WorkRefusal.unavailable(StoreError.capturing.localizedDescription)
            return automatic ? .refused(refusal) : refuse(refusal)
        }
        if case .unavailable(let reason) = summarizer.availability {
            if !automatic {
                notifier.notify(.error(String(localized: "Synthèse : \(reason.localizedDescription)"), actions: [
                    .navigate(String(localized: "Réglages"), to: .summarySettings)]))
            }
            return .refused(.unavailable(reason.localizedDescription))
        }
        if automatic { automaticSummaryJobs.insert(recordingID) }
        let decision = await request(.summary(session: recordingID), automatic: automatic) { [weak self] in
            await self?.runSummary(recordingID, with: summarizer, in: library, automatic: automatic)
        }
        if automatic, case .refused = decision { automaticSummaryJobs.remove(recordingID) }
        return decision
    }
    /// Turning the automatic summary off drops the automatic runs still waiting; one already
    /// running goes on. Ordered after the requests in flight, so none is queued after the drop.
    private func dropQueuedAutomaticSummaries() {
        enqueue { [weak self] in
            guard let self else { return }
            let sessions = automaticSummaryJobs
            await coordinator.dropQueued { job in
                if case .summary(let id) = job { sessions.contains(id) } else { false }
            }
            show(await coordinator.snapshot)
        }
    }
    private func runSummary(_ recordingID: UUID, with summarizer: any Summarizer, in library: SessionLibrary, automatic: Bool) async {
        defer { summaryProgress = nil; if automatic { automaticSummaryJobs.remove(recordingID) } }
        do {
            // Capture the revision only after pending UI edits have reached the store.
            // Otherwise the normal autosave can make our own snapshot look stale.
            await library.flush()
            try Task.checkCancellation()
            guard !library.hasUnsavedChanges else { return } // flush already exposes the save error.
            guard let item = library.recording(recordingID) else { throw SummaryFailure.stale }
            if automatic {
                // Queued behind other work: the setting may have been turned off, the session may
                // have changed or got its summary meanwhile.
                guard summarySettings.automatic, item.isReadyForSummary else { return }
                notifier.notify(UserNotice(style: .info, message: String(localized: "Synthèse automatique lancée : \(item.title)"),
                                           actions: [.perform(String(localized: "Annuler")) { [weak self] in self?.cancelSummary(of: recordingID) }],
                                           optional: true))
            }
            var input = item
            if !summarySettings.suggestTrim || item.isDemo || !item.hasAudio { input.trimSuggestionDismissed = true }
            let result = try await summarizer.summarize(input) { value in
                await MainActor.run { self.summaryProgress = value }
            }
            try Task.checkCancellation()
            // Stale once the transcript or anything the summary read changed, here or in another process.
            do {
                try await library.apply(item.id, ifStillAt: item.transcriptVersion, where: { try SummaryPipeline.inputHash($0) == result.inputHash }) {
                    $0.summary = result.markdown; $0.summaryProvenance = result
                }
            } catch is StaleResult { throw SummaryFailure.stale }
            catch is UnsavedResult { return } // The summary stays pending; the save failure is shown.
            // A long run (agents take minutes) may finish while another screen is open.
            let showsSummary = selectedID == item.id && activeTab == .summary && !showSettings
            if !showsSummary { unseenSummaries.insert(item.id) }
            notifier.notify(.success(String(localized: "Synthèse prête : \(item.title)"),
                                     actions: showsSummary ? [] : [.navigate(String(localized: "Afficher"), to: .session(item.id, .summary))]))
            if let model = result.unavailableModel {
                notifier.notify(.info(String(localized: "L’agent ne propose plus le modèle « \(model) » : la synthèse a été rédigée avec son modèle par défaut. Choisissez-en un autre dans les réglages."),
                                      actions: [.navigate(String(localized: "Réglages"), to: .summarySettings)]))
            }
        } catch {
            if error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled {
                notifier.notify(.info(String(localized: "Synthèse annulée.")))
            } else if automatic, case SummaryFailure.stale = error {
                // The session changed while the run read it: requested again once ready and quiet.
                automaticSummary?.runWasStale(recordingID)
            } else {
                notifier.notify(.error(String(localized: "Synthèse : \(error.localizedDescription)"), actions: [
                    .perform(String(localized: "Réessayer")) { [weak self] in self?.retrySummary(recordingID) },
                    .navigate(String(localized: "Réglages"), to: .summarySettings)]))
            }
        }
    }
    var agentAccess: [any AgentAccess] { environment.agentAccess }
    /// Reads every agent's state again; a read already under way is replaced.
    @discardableResult func refreshAgentAccess() -> Task<Void, Never> {
        agentAccessRefresh?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            for agent in agentAccess {
                let state = await agent.state()
                if Task.isCancelled { return }
                if agentAccessStates[agent.id] != state { agentAccessStates[agent.id] = state }
                if state != .available { agentAccessPending.remove(agent.id) }
            }
        }
        agentAccessRefresh = task
        return task
    }
    /// Gives an agent access, or repairs it; the agent may ask the user to confirm on its side.
    @discardableResult func grantAgentAccess(_ id: String) -> Task<Void, Never>? {
        guard let agent = agentAccess.first(where: { $0.id == id }), !agentAccessWorking.contains(id) else { return nil }
        agentAccessWorking.insert(id)
        return Task { [weak self] in
            do {
                try await agent.grant()
                if agent.confirmsInAgent { self?.agentAccessPending.insert(id) }
                else { self?.notifier.notify(.success(String(localized: "\(agent.name) a accès à vos sessions. Ouvrez une nouvelle session pour qu’il les voie."))) }
            } catch { self?.notifier.notify(.error(error.localizedDescription)) }
            self?.agentAccessWorking.remove(id)
            await self?.refreshAgentAccess().value
        }
    }
    /// The MCP configuration for agents HWYD does not set up itself, on the pasteboard.
    func copyMCPConfiguration(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(MCPClientConfiguration.json(helper: helpers.mcp), forType: .string)
        notifier.notify(.info(String(localized: "Configuration MCP copiée.")))
    }
    func chooseExportDirectory() {
        guard let store else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.prompt = String(localized: "Utiliser ce dossier"); panel.message = String(localized: "Les sessions sauvegardées seront publiées ici en Markdown et JSON.")
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    try await store.setExportDirectory(url); exportDirectory = url.path
                    await flush()
                    try await sessionLibrary.publishExports()
                    notifier.notify(.info(String(localized: "Dossier de publication configuré.")))
                } catch { notifier.notify(.error(String(localized: "Export différé : \(error.localizedDescription)"))) }
            }
        }
    }
    func exportSelected() {
        guard let item = selected else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.prompt = String(localized: "Exporter ici"); panel.message = String(localized: "Choisissez le dossier de sortie pour cette session.")
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await flush()
                guard !hasUnsavedChanges else { return }
                do {
                    let current = recordings.first { $0.id == item.id } ?? item
                    try await FolderExportPublisher(directory: url, noteImages: store?.directory).publish(current); notifier.notify(.info(String(localized: "Session exportée en Markdown et JSON."))); NSWorkspace.shared.open(url)
                } catch { notifier.notify(.error(String(localized: "Export impossible : \(error.localizedDescription)"))) }
            }
        }
    }
    func deleteConfirmed() {
        guard let item = deleteCandidate, item.id != activeCaptureID else { return }
        deleteCandidate = nil
        // In the request order, so no job for this session can be requested between the check and the removal.
        enqueue { [weak self] in await self?.delete(item) }
    }
    /// Work running or waiting on the session blocks its deletion: a transcription, a summary or a voice job.
    private func delete(_ item: Recording) async {
        guard await coordinator.snapshot.jobs(for: item.id).isEmpty else { notifier.notify(.refusal(.sessionInUse)); return }
        do {
            // Compaction steps aside first: it may be writing into the session's folder.
            let removal = try await withBackgroundWorkHeld { try await sessionLibrary.remove(item.id) }
            let seen = workspace.settings.value(.seenConsentStamps)
            if seen.contains(item.id.uuidString) {
                workspace.settings.set(seen.filter { $0 != item.id.uuidString }, for: .seenConsentStamps)
            }
            if selectedID == item.id { selectedID = nil }
            refreshAudioUsageIfNeeded()
            if let files = removal.files, !files.isComplete { reportLeftoverFiles(files) }
        } catch { notifier.notify(.error(error.localizedDescription)) }
    }
    /// The session is gone; its remaining files are retried on next launch.
    private func reportLeftoverFiles(_ report: SessionFiles.Report) {
        notifier.notify(.error(String(localized: "\(report.failures.count) fichier(s) de la session n’ont pas pu être effacés. Nouvel essai au prochain lancement.")
            + " " + (report.failures.first.map { "\($0.path) : \($0.reason)" } ?? "")))
    }
}
/// What the sidebar marks on a session, beside its title.
enum SessionMark: Equatable {
    /// Processing runs; the fraction fills the ring during the transcription.
    case working(Double?)
    case waiting
    case voicesToName(Int)
    case failed
}
enum DetailTab: String, CaseIterable {
    case summary = "Synthèse", transcript = "Transcript", notes = "Notes" // l10n:ignore (rawValue, use title for display)
    /// The summary once one exists, the transcript otherwise.
    static func defaultTab(for item: Recording) -> DetailTab { item.summary == nil ? .transcript : .summary }
    var title: String {
        switch self {
        case .transcript: String(localized: "Transcript")
        case .notes: String(localized: "Notes")
        case .summary: String(localized: "Synthèse")
        }
    }
}
