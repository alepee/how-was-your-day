import AppKit
import Foundation
import HWYDCore

/// The process-wide objects, built once from the launch mode read at start. Nothing else reads
/// the command line.
@MainActor enum AppRoot {
    static let mode = LaunchMode(arguments: CommandLine.arguments)
    static let model = AppModel(environment: .launch(mode))
    static let updater = AppUpdater()
}

/// What records into a set of sessions and what processes them. The root makes the capture for
/// each start from it; the examples get a simulation.
struct CaptureSource {
    /// Simulated audio: never transcribed, the session is an example.
    let isSimulated: Bool
    /// The inputs the setup screen offers before a capture starts.
    let microphones: any MicrophoneCatalog
    let make: @MainActor () throws -> any AudioCapture

    /// Core Audio, writing where `audio` says, and its input devices. Only the installed app's own data uses it.
    @MainActor static func coreAudio(_ audio: any AudioLocator, microphones: any MicrophoneCatalog) -> CaptureSource {
        CaptureSource(isSimulated: false, microphones: microphones) { CoreAudioCapture(audio: audio) }
    }
    /// Fictional inputs and audio: no device is opened, not even listed.
    @MainActor static func simulated(microphones: any MicrophoneCatalog = FixedMicrophones(), _ make: @escaping @MainActor () -> any AudioCapture = { SimulatedCapture() }) -> CaptureSource {
        CaptureSource(isSimulated: true, microphones: microphones, make: make)
    }
    /// Refuses every start with the reason: no store, or a model that must never open the microphone.
    @MainActor static func unavailable(_ reason: String) -> CaptureSource {
        CaptureSource(isSimulated: false, microphones: FixedMicrophones(MicrophoneList())) { throw CaptureFailure(message: reason) }
    }
}

/// One set of sessions with the adapters that serve it: the user's own sessions, or the examples.
/// The model shows one workspace at a time and holds no mode flag: what differs between the two
/// lives in these adapters.
@MainActor struct Workspace {
    var library: SessionLibrary
    /// The store under the library: people and integration settings. Nil for the examples,
    /// previews, and when the store cannot be opened.
    var store: SessionStore?
    /// Where the sessions' audio lives, for playback and waveforms. Nil when they hold none.
    var audio: (any AudioLocator)?
    var capture: CaptureSource
    var transcription: any TranscriptionService
    var voiceMemory: any VoiceMemory
    var speechModels: any SpeechModelCatalog
    /// The summarizer for the current summary settings.
    var summarizer: @MainActor (SummaryConfiguration) -> any Summarizer
    /// Where preference changes go while this workspace shows.
    var settings: SettingsStore
    /// Where images added to the notes are kept. In memory unless the store is open.
    var noteImages: any NoteImageStore = InMemoryNoteImageStore()
    /// The text displayed in those images. Nothing is read unless the store is open.
    var imageTexts = NoteImageTexts()
    /// Only the installed user's workspace opens the system window picker.
    var windowScreenshot: @MainActor () async throws -> CGImage? = { DemoContent.syntheticSlide() }
    /// Presentation only: the banner, the « Simulation » labels, and summary settings that are
    /// neither saved nor checked against the keychain or the network.
    var isExamples = false

    /// The examples: fictional sessions in memory, a simulated capture, services that refuse
    /// with `WorkRefusal.examples`, preferences read and never written. The summary tab still
    /// shows the configured summarizer.
    static func examples(_ recordings: [Recording] = DemoContent.recordings(), over preferences: SettingsStore, capture: CaptureSource = .simulated(),
                         summarizer: @escaping @MainActor (SummaryConfiguration) -> any Summarizer) -> Workspace {
        var sessions = recordings
        var audio: DataDirectoryAudio?
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["HWYD_DEV_CONSENT_AUDIO"] {
            let locator = DataDirectoryAudio(directory: URL(fileURLWithPath: path, isDirectory: true))
            let example = DemoContent.recordingConsentExample()
            if example.audioChunks.allSatisfy({ chunk in
                guard let url = try? locator.url(for: chunk) else { return false }
                return FileManager.default.fileExists(atPath: url.path)
            }) {
                sessions.append(example)
                audio = locator
            }
        }
        #endif
        return Workspace(library: SessionLibrary(volatile: sessions), store: nil, audio: audio, capture: capture,
                  transcription: ExamplePipeline(), voiceMemory: ExamplePipeline(), speechModels: ExamplePipeline(),
                  summarizer: { RefusingSummarizer(showing: summarizer($0)) },
                  settings: VolatileSettings(over: preferences), isExamples: true)
    }
}

/// The composition root of one `AppModel`: every adapter it uses, chosen once. `launch(_:)`
/// builds it for the running process; previews, snapshots and synthetic checks build theirs with
/// doubles, and never the user's preferences, keychain, microphone or data.
@MainActor struct AppEnvironment {
    var dataDirectory: URL
    /// Preferences read at start, and where the recording shortcut is saved.
    var preferences: SettingsStore
    var helpers: HelperLocator
    /// Shows notices as toasts in the window.
    var toasts = ToastCenter()
    /// Where flows report; the toasts unless a check records the notices.
    var notifier: (any UserNotifier)?
    var coordinator = WorkCoordinator()
    var agentDiscovery: any AgentDiscovery = FixedAgentDiscovery()
    /// Lists the models of the chosen agent. Fixed unless the installed app, so no agent starts.
    var agentModels: any AgentModelCatalog = FixedAgentModelCatalog()
    /// Which other applications use the microphone. Core Audio's processes only for the installed app.
    var audioActivity: any AudioActivity = FixedAudioActivity()
    /// The agents HWYD can give read access to its sessions. Fixed states unless the installed app.
    var agentAccess: [any AgentAccess] = [FixedAgentAccess(id: "claude-desktop", name: "Claude Desktop", state: .available, confirmsInAgent: true, describe: ClaudeDesktopAccess.describe)]
    /// Where earlier versions kept the hosted summary providers' API keys, deleted once on upgrade.
    /// The keychain only for the installed app; every other environment gets one in memory, so no
    /// preview, example or check can reach the user's keychain.
    var secrets: any SecretVault = InMemorySecretVault()
    /// The installed app: preferences, calendar. Off for previews and checks.
    var usesSystem = false
    var appliesAppearance = false
    /// How long a ready session stays unchanged before its automatic summary is requested.
    var automaticSummaryDelay: Duration = .seconds(10)
    /// Monotonic time of the capture clock, in seconds.
    var clock: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The user's sessions, or what stands for them.
    var user: Workspace
    /// Whether the window opens on the examples.
    var startsWithExamples = false
    /// Said to the user once the model exists.
    var startupError: String?
    /// Languages shown before the catalog answers; previews only, which never ask it.
    var initialLocales: SpeechLocales?
    /// What records while the examples show.
    var exampleCapture: CaptureSource = .simulated()
    /// The example sessions; snapshots add or leave out some.
    var exampleRecordings: @MainActor () -> [Recording] = { DemoContent.recordings() }

    /// The examples the user can open from the settings, over these preferences.
    func examples() -> Workspace { Workspace.examples(exampleRecordings(), over: preferences, capture: exampleCapture, summarizer: user.summarizer) }

    static var applicationSupport: URL {
        #if DEBUG
        // A development build can run on its own data, so its migrations never reach the installed
        // app's store (CONTRIBUTING.md § Try a development build).
        if let directory = ProcessInfo.processInfo.environment["HWYD_DEV_DATA_DIRECTORY"], directory.hasPrefix("/") {
            return URL(fileURLWithPath: directory, isDirectory: true)
        }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HWYD")
    }

    /// The process's model. Synthetic modes get a preview: their checks build their own models.
    static func launch(_ mode: LaunchMode) -> AppEnvironment {
        #if DEBUG
        if mode == .app(examples: true), ProcessInfo.processInfo.environment["HWYD_DEV_CONSENT_AUDIO"] != nil {
            return preview()
        }
        #endif
        if case .app(let examples) = mode { return installed(examples: examples) }
        return preview()
    }

    /// The installed app on the user's data. `examples` opens it on the examples (`--demo`); the
    /// user can leave them for their own sessions.
    static func installed(examples: Bool) -> AppEnvironment {
        let directory = applicationSupport, preferences = UserDefaultsSettings(), helpers = HelperLocator.app, secrets = KeychainVault()
        let summarizer = summarizers(directory: directory, helpers: helpers)
        var user = Workspace(library: SessionLibrary(volatile: []), store: nil, audio: nil, capture: .unavailable(WorkRefusal.storeUnavailable.localizedDescription),
                             transcription: HelperTranscriptionService(helpers: helpers, store: directory),
                             voiceMemory: HelperVoiceMemory(helpers: helpers, store: directory),
                             speechModels: HelperSpeechModelCatalog(helpers: helpers, store: directory),
                             summarizer: summarizer, settings: preferences)
        var startupError: String?
        do {
            let store = try SessionStore(directory: directory)
            user.store = store; user.audio = store.audio; user.library = library(over: store, sweepsFiles: true)
            user.noteImages = FolderNoteImageStore(directory: store.directory)
            user.imageTexts = NoteImageTexts(store: store, images: user.noteImages, reader: BoundedImageTextReader(VisionImageTextReader()))
            user.summarizer = summarizers(directory: directory, helpers: helpers, imageTexts: user.imageTexts)
            user.windowScreenshot = { try await WindowScreenshot().take() }
            user.capture = .coreAudio(store.audio, microphones: CoreAudioMicrophones())
        } catch { startupError = String(localized: "Impossible d’ouvrir les données locales : \(error.localizedDescription)") }
        return AppEnvironment(dataDirectory: directory, preferences: preferences, helpers: helpers, agentDiscovery: LoginShellAgentDiscovery(), agentModels: ACPAgentModelCatalog(),
                              audioActivity: CoreAudioActivity(), agentAccess: agentAccess(helpers: helpers), secrets: secrets, usesSystem: true, appliesAppearance: true, user: user, startsWithExamples: examples, startupError: startupError)
    }

    /// Claude Desktop, then the command line agents, configured to run the app's `hwyd-mcp`.
    static func agentAccess(helpers: HelperLocator) -> [any AgentAccess] {
        var helper = helpers.mcp
        #if DEBUG
        if ProcessInfo.processInfo.environment["HWYD_DEV_AGENT_ACCESS_AS_INSTALLED"] == "1" {
            helper = ClaudeDesktopAccess.installedApp.appendingPathComponent("Contents/Helpers/hwyd-mcp")
        }
        #endif
        let commands = LoginShellCommands()
        return [claudeDesktop()] + CLIAgentAccess.Agent.all.map { CLIAgentAccess($0, commands: commands, helper: helper) }
    }

    /// Claude Desktop on this Mac, given access through the extension inside the running app.
    static func claudeDesktop() -> ClaudeDesktopAccess {
        let identifier = "com.anthropic.claudefordesktop"
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Claude", isDirectory: true)
        var appBundle = Bundle.main.bundleURL
        #if DEBUG
        // A development build gives access as if it were installed: the extension it opens runs
        // the hwyd-mcp of the app in /Applications, which must be there.
        if ProcessInfo.processInfo.environment["HWYD_DEV_AGENT_ACCESS_AS_INSTALLED"] == "1" { appBundle = ClaudeDesktopAccess.installedApp }
        #endif
        return ClaudeDesktopAccess(support: support, desktopInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil },
                                   appBundle: appBundle, bundle: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/hwyd.mcpb")) { bundle in
            guard let desktop = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { throw AgentAccessFailure(String(localized: "Claude Desktop est introuvable.")) }
            NSWorkspace.shared.open([bundle], withApplicationAt: desktop, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Volatile sessions for previews and snapshots: the examples (default), or `recordings` shown
    /// as the user's own. Nothing is saved; the capture is simulated; no helper runs.
    static func preview(recordings: [Recording]? = nil, examples: [Recording]? = nil, preferences: SettingsStore = InMemorySettings(),
                        capture: CaptureSource = .simulated(), coordinator: WorkCoordinator = WorkCoordinator(),
                        clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) -> AppEnvironment {
        let secrets = InMemorySecretVault()
        let summarizer = summarizers(directory: applicationSupport, helpers: .app)
        let user = Workspace(library: SessionLibrary(volatile: recordings ?? []), store: nil, audio: nil, capture: capture,
                             transcription: ExamplePipeline(), voiceMemory: ExamplePipeline(), speechModels: ExamplePipeline(),
                             summarizer: summarizer, settings: preferences)
        return AppEnvironment(dataDirectory: applicationSupport, preferences: preferences, helpers: .app, coordinator: coordinator,
                                         secrets: secrets, appliesAppearance: true, clock: clock, user: user, startsWithExamples: recordings == nil,
                                         initialLocales: SpeechLocales(installed: ["fr-FR", "en-US"], supported: ["de-DE", "en-US", "es-ES", "fr-FR"]),
                                         exampleCapture: capture, exampleRecordings: { examples ?? DemoContent.recordings() })
    }

    /// A store in `directory` for the synthetic checks (`--ui-test`, `--asr-test`). The pipeline is
    /// the bundled helper on that store unless a double is given; preferences are in memory unless
    /// a check gives its own; the microphone is never opened, and the keychain is never reached: the
    /// app's keys and the helper's voice prints are in memory. `capture` refuses every start unless a
    /// check gives a double that stands for a real capture (`SimulatedCapture(simulated: false)`).
    static func synthetic(directory: URL, preferences: SettingsStore = InMemorySettings(), notifier: (any UserNotifier)? = nil,
                          transcription: (any TranscriptionService)? = nil, voiceMemory: (any VoiceMemory)? = nil,
                          speechModels: (any SpeechModelCatalog)? = nil, imageTextReader: any ImageTextReader = FixedImageTextReader(),
                          summarizer: (@MainActor (SummaryConfiguration) -> any Summarizer)? = nil,
                          coordinator: WorkCoordinator = WorkCoordinator(), automaticSummaryDelay: Duration = .seconds(10),
                          capture: CaptureSource = .unavailable("This model never opens the microphone.")) throws -> AppEnvironment { // l10n:ignore
        let helpers = HelperLocator(helpersDirectory: HelperLocator.app.helpersDirectory, secrets: .memory), secrets = InMemorySecretVault()
        let store = try SessionStore(directory: directory)
        // A check sweeps the folder it was given, never the user's data folder.
        let ownsFolder = directory.standardizedFileURL.resolvingSymlinksInPath() != applicationSupport.standardizedFileURL.resolvingSymlinksInPath()
        let noteImages = FolderNoteImageStore(directory: store.directory)
        let imageTexts = NoteImageTexts(store: store, images: noteImages, reader: imageTextReader)
        let user = Workspace(library: library(over: store, sweepsFiles: ownsFolder), store: store, audio: store.audio,
                             capture: capture,
                             transcription: transcription ?? HelperTranscriptionService(helpers: helpers, store: directory),
                             voiceMemory: voiceMemory ?? HelperVoiceMemory(helpers: helpers, store: directory),
                             speechModels: speechModels ?? HelperSpeechModelCatalog(helpers: helpers, store: directory),
                             summarizer: summarizer ?? summarizers(directory: directory, helpers: helpers, imageTexts: imageTexts),
                             settings: preferences, noteImages: noteImages, imageTexts: imageTexts)
        return AppEnvironment(dataDirectory: directory, preferences: preferences, helpers: helpers, notifier: notifier,
                              coordinator: coordinator, secrets: secrets, automaticSummaryDelay: automaticSummaryDelay, user: user)
    }

    /// `sweepsFiles`: whether each load removes the files of sessions deleted earlier from the store's folder.
    private static func library(over store: SessionStore, sweepsFiles: Bool) -> SessionLibrary {
        // Asked at each publication, so a folder chosen later applies at once.
        SessionLibrary(repository: store, exportTarget: { try await store.exportDirectory().map { FolderExportPublisher(directory: $0, noteImages: store.directory) } }, sweepsFiles: sweepsFiles)
    }

    /// Summarizers for the settings of the moment.
    private static func summarizers(directory: URL, helpers: HelperLocator, imageTexts: NoteImageTexts? = nil) -> @MainActor (SummaryConfiguration) -> any Summarizer {
        let environment = SummarizerEnvironment(dataDirectory: directory, mcpExecutable: helpers.mcp,
                                                agentShellPath: { await UserShellPath.shared.value() },
                                                noteImageTexts: { await imageTexts?.readTexts(of: $0) ?? [:] })
        return { SummarizerFactory.make($0, environment: environment) }
    }
}

extension UserNotice {
    /// A request that was not taken, with its reason.
    static func refusal(_ refusal: WorkRefusal) -> UserNotice { .info(refusal.localizedDescription) }
    /// A job the user asked for waits behind the work in progress.
    static func queued(behind busy: WorkBusy) -> UserNotice {
        .info((busy.errorDescription ?? "") + " " + String(localized: "Votre demande démarrera ensuite."))
    }
    /// An erasure or an opposition dropped an enrollment that had not run yet.
    static func enrollmentCancelled(name: String) -> UserNotice {
        .info(String(localized: "Mémorisation de la voix de \(name) annulée : son empreinte est modifiée."))
    }

    /// What the user is told after a voice memory request; nil when the screen shows it already.
    static func voice(_ outcome: VoiceOutcome) -> UserNotice? {
        switch outcome {
        case .enrolled(let name, let proposed):
            let found = proposed == 0 ? nil : proposed == 1 ? String(localized: "Une autre voix ressemble à une personne connue, à confirmer.")
                : String(localized: "\(proposed) autres voix ressemblent à des personnes connues, à confirmer.")
            return .info([String(localized: "Voix de \(name) mémorisée."), found].compactMap { $0 }.joined(separator: " "))
        case .enrolledSessionChanged(let name): return .info(String(localized: "Voix de \(name) mémorisée."))
        case .enrollmentSkipped(let name): return .info(String(localized: "Voix de \(name) non mémorisée : elle a changé depuis la demande."))
        case .identified(let proposed): return .info(String(localized: "\(proposed) correspondance(s) proposée(s), à confirmer."))
        case .identificationSessionChanged: return .info(String(localized: "La session a changé pendant la reconnaissance. Aucune proposition appliquée."))
        case .sourcesRead: return nil
        case .forgotten(let name): return .info(String(localized: "Empreinte de \(name) effacée. Sa voix ne sera plus reconnue avant une nouvelle mémorisation."))
        case .opposed(let name): return .info(String(localized: "Empreintes de \(name) supprimées. Opposition enregistrée."))
        case .contributionWithdrawn(let name): return .info(String(localized: "Apport retiré de l’empreinte de \(name)."))
        case .oppositionLifted(let name): return .info(String(localized: "\(name) n’est plus exclue. Mémorisez sa voix depuis une session pour la reconnaître à nouveau."))
        }
    }

    /// Why a voice cannot be memorized under this name.
    static func enrollmentRefused(_ refusal: EnrollmentRefusal) -> UserNotice {
        switch refusal {
        case .invalidName: .error(String(localized: "Le nom doit contenir entre 1 et 120 caractères."))
        case .opposed(let person): .error(String(localized: "\(person.name) est exclue de la reconnaissance. Levez l’exclusion dans Réglages › Audio et voix."))
        }
    }
}
